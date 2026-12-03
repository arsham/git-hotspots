//! Bind inspection settings, Git commands and live file stats to one checkout.
const std = @import("std");
const builtin = @import("builtin");
const git_runner = @import("git_runner.zig");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Context = struct {
    command_dir: []const u8,
    root: []const u8,
    git_dir: []const u8,
    common_dir_arg: []const u8,
    common_dir: []const u8,
    command_id: Identity,
    root_id: Identity,
    git_id: Identity,
    common_id: Identity,

    pub fn discover(a: Allocator, io: Io, repo_path: []const u8) !Context {
        // Git treats -C with an empty argument as staying in the current directory.
        const command_dir = Io.Dir.cwd().realPathFileAlloc(io, if (repo_path.len == 0) "." else repo_path, a) catch |err| switch (err) {
            error.OutOfMemory, error.Canceled => return err,
            else => return error.NotGitRepository,
        };
        const bare = git_runner.runGitOk(a, io, command_dir, &.{ "rev-parse", "--is-bare-repository" }) catch |err| switch (err) {
            error.GitFailed => return error.NotGitRepository,
            else => return err,
        };
        if (std.mem.eql(u8, bare, "true\n")) return error.BareRepository;
        const top = git_runner.runGitOk(a, io, command_dir, &.{ "rev-parse", "--show-toplevel" }) catch |err| switch (err) {
            error.GitFailed => return error.NotGitRepository,
            else => return err,
        };
        // Only the last LF is the delimiter; the path can itself contain LF.
        const root = std.mem.cutSuffix(u8, top, "\n") orelse return error.NotGitRepository;
        const output = try git_runner.runGitOk(a, io, command_dir, &.{ "rev-parse", "--absolute-git-dir" });
        const git_dir = std.mem.cutSuffix(u8, output, "\n") orelse return error.NotGitRepository;
        if (!std.fs.path.isAbsolute(root) or !std.fs.path.isAbsolute(git_dir)) return error.NotGitRepository;
        const common_out = try git_runner.runGitOk(a, io, command_dir, &.{ "rev-parse", "--git-common-dir" });
        const common_arg = std.mem.cutSuffix(u8, common_out, "\n") orelse return error.NotGitRepository;
        var dir = try Io.Dir.openDirAbsolute(io, command_dir, .{});
        defer dir.close(io);
        const common_dir = try dir.realPathFileAlloc(io, common_arg, a);
        return .{
            .command_dir = command_dir,
            .root = root,
            .git_dir = git_dir,
            .common_dir_arg = common_arg,
            .common_dir = common_dir,
            .command_id = try Identity.read(io, command_dir),
            .root_id = try Identity.read(io, root),
            .git_id = try Identity.read(io, git_dir),
            .common_id = try Identity.read(io, common_dir),
        };
    }

    pub fn verify(self: Context, a: Allocator, io: Io) !void {
        const output = git_runner.runGitOk(a, io, self.command_dir, &.{ "rev-parse", "--show-toplevel", "--absolute-git-dir", "--git-common-dir" }) catch |err| switch (err) {
            error.GitFailed => return error.RepositoryChanged,
            else => return err,
        };
        defer a.free(output);
        // Compare known path bytes, not split lines (a path can contain LF).
        var remaining = output;
        for ([_][]const u8{ self.root, self.git_dir, self.common_dir_arg }) |path| {
            if (remaining.len <= path.len or !std.mem.startsWith(u8, remaining, path) or remaining[path.len] != '\n')
                return error.RepositoryChanged;
            remaining = remaining[path.len + 1 ..];
        }
        if (remaining.len != 0 or !self.command_id.matches(io, self.command_dir) or !self.root_id.matches(io, self.root) or !self.git_id.matches(io, self.git_dir))
            return error.RepositoryChanged;
        // A common-dir argument may itself be a symlink, even if the printed
        // path and per-worktree git-dir didn't change.
        var dir = Io.Dir.openDirAbsolute(io, self.command_dir, .{}) catch return error.RepositoryChanged;
        defer dir.close(io);
        var common = dir.openDir(io, self.common_dir_arg, .{}) catch return error.RepositoryChanged;
        defer common.close(io);
        if (!std.meta.eql(Identity.forDir(io, common) catch return error.RepositoryChanged, self.common_id)) return error.RepositoryChanged;
    }

    pub fn isPlainCheckout(self: Context) bool {
        return std.mem.eql(u8, self.command_dir, self.root) and
            std.mem.eql(u8, self.git_dir, self.common_dir) and
            std.mem.eql(u8, std.fs.path.basename(self.git_dir), ".git") and
            std.mem.eql(u8, std.fs.path.dirname(self.git_dir) orelse "", self.root);
    }
};

const Identity = struct {
    inode: u128,
    device: u64 = 0,

    fn read(io: Io, path: []const u8) !Identity {
        var dir = try Io.Dir.openDirAbsolute(io, path, .{});
        defer dir.close(io);
        return forDir(io, dir);
    }

    fn forDir(io: Io, dir: Io.Dir) !Identity {
        if (builtin.os.tag == .linux) {
            const linux = std.os.linux;
            var stat: linux.Statx = undefined;
            if (linux.errno(linux.statx(dir.handle, "", linux.AT.EMPTY_PATH, .{ .INO = true }, &stat)) == .SUCCESS and stat.mask.INO) {
                return .{ .inode = stat.ino, .device = (@as(u64, stat.dev_major) << 32) | stat.dev_minor };
            }
        }
        return .{ .inode = @intCast((try dir.stat(io)).inode) };
    }

    fn matches(self: Identity, io: Io, path: []const u8) bool {
        const current = read(io, path) catch return false;
        return std.meta.eql(current, self);
    }
};
