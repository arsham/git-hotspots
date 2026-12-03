//! Trust boundaries for local operator files; worktree paths are never evidence.
const std = @import("std");
const Context = @import("repo_context.zig").Context;
const Command = @import("git_runner.zig").Command;
const Allocator = std.mem.Allocator;
const Io = std.Io;
const eql = std.mem.eql;

pub const Policy = struct {
    // Canonical roots followed by the named repository's Git metadata roots.
    protected: []const []const u8,
    worktree_count: usize,

    pub fn init(a: Allocator, io: Io, repo: Context) !Policy {
        const git: Command = .{ .dir = repo.command_dir, .env = &repo.env };
        const result = try git.runBounded(a, io, &.{ "worktree", "list", "--porcelain", "-z" }, 128 * 1024);
        defer a.free(result.stdout);
        defer a.free(result.stderr);
        if (!result.term.success() or result.stderr.len != 0) return error.UnverifiedWorktrees;
        const root = try Io.Dir.cwd().realPathFileAlloc(io, repo.root, a);
        if (!inside(repo.command_dir, root)) return error.UnverifiedWorktrees;

        var paths: std.ArrayList([]const u8) = .empty;
        var records = std.mem.splitSequence(u8, result.stdout, "\x00\x00");
        var found = false;
        var record_count: usize = 0;
        var listed_metadata_as_primary = false;
        const git_dir = try Io.Dir.cwd().realPathFileAlloc(io, repo.git_dir, a);
        while (records.next()) |record| {
            if (record.len == 0 and records.index == null) break;
            const first = std.mem.sliceTo(record, 0);
            const path = std.mem.cutPrefix(u8, first, "worktree ") orelse return error.UnverifiedWorktrees;
            if (record_count >= 512 or !std.fs.path.isAbsolute(path)) return error.UnverifiedWorktrees;
            record_count += 1;
            const real = try Io.Dir.cwd().realPathFileAlloc(io, path, a);
            if (eql(u8, real, repo.common_dir)) {
                if (record_count != 1) return error.WorktreeInsideGitMetadata;
                listed_metadata_as_primary = true;
                continue;
            }
            try paths.append(a, real);
            found = found or eql(u8, real, root);
        }
        if (!std.mem.endsWith(u8, result.stdout, "\x00\x00")) return error.UnverifiedWorktrees;
        if (listed_metadata_as_primary) {
            // Git lists the metadata location as the primary checkout for a
            // gitfile with a separate Git directory. Only a caller in that
            // primary checkout can establish the missing reverse binding.
            if (!eql(u8, git_dir, repo.common_dir) or found) return error.UnverifiedWorktrees;
            try paths.append(a, root);
        } else if (!found) return error.UnverifiedWorktrees;
        for (paths.items) |worktree| {
            if (inside(worktree, repo.common_dir) or inside(worktree, git_dir)) return error.WorktreeInsideGitMetadata;
        }
        const worktree_count = paths.items.len;
        try paths.append(a, git_dir);
        try paths.append(a, repo.common_dir);
        return .{ .protected = try paths.toOwnedSlice(a), .worktree_count = worktree_count };
    }

    pub fn overlaps(self: Policy, path: []const u8) bool {
        for (self.protected) |root| {
            if (inside(path, root) or inside(root, path)) return true;
        }
        return false;
    }

    pub fn contains(self: Policy, path: []const u8) bool {
        for (self.protected) |root| if (inside(path, root)) return true;
        return false;
    }

    pub fn verifyGitConfig(self: Policy, a: Allocator, io: Io, git: Command) !void {
        const result = try git.runBounded(a, io, &.{ "config", "--includes", "--show-origin", "--null", "--list" }, 256 * 1024);
        defer a.free(result.stdout);
        defer a.free(result.stderr);
        if (!result.term.success() or result.stderr.len != 0) return error.UnverifiedGitPolicy;
        var fields = std.mem.splitScalar(u8, result.stdout, 0);
        var last_origin: []const u8 = "";
        var order_file: ?[]const u8 = null;
        while (fields.next()) |origin| {
            if (origin.len == 0 and fields.index == null) break;
            const setting = fields.next() orelse return error.UnverifiedGitPolicy;
            if (fields.index == null) return error.UnverifiedGitPolicy;
            if (!eql(u8, origin, last_origin) or origin.len == 0) {
                if (std.mem.cutPrefix(u8, origin, "file:")) |path| {
                    try self.checkGitFile(a, io, git.dir, path, false);
                } else if (!eql(u8, origin, "command line:")) return error.UnverifiedGitPolicy;
                last_origin = origin;
            }
            if (std.mem.cutPrefix(u8, setting, "diff.orderfile\n")) |path| order_file = path;
        }
        if (order_file) |path| try self.checkGitFile(a, io, git.dir, path, false);
        try self.checkGitFile(a, io, git.dir, "info/attributes", true);
    }

    fn checkGitFile(self: Policy, a: Allocator, io: Io, cwd: []const u8, path: []const u8, may_be_absent: bool) !void {
        if (path.len == 0) return error.UnverifiedGitPolicy;
        const absolute = if (std.fs.path.isAbsolute(path)) path else try std.fs.path.join(a, &.{ cwd, path });
        defer if (!std.fs.path.isAbsolute(path)) a.free(absolute);
        const real = self.resolveFile(a, io, absolute) catch |err| switch (err) {
            error.FileNotFound => if (may_be_absent) return else return error.UnverifiedGitPolicy,
            error.OutOfMemory, error.Canceled => return err,
            else => return error.UnverifiedGitPolicy,
        };
        defer a.free(real);
        // Actual Git metadata is permitted; an info/config symlink into a
        // checkout is not metadata merely because of its spelling.
        const metadata = self.protected[self.worktree_count..];
        for (metadata) |root| {
            if (inside(real, root) and inside(absolute, root)) return;
        }
        for (self.protected[0..self.worktree_count]) |root| {
            if (inside(real, root) or inside(absolute, root)) return error.CheckoutGitPolicy;
        }
    }

    pub fn userFile(self: Policy, a: Allocator, io: Io, path: []const u8) !?[]const u8 {
        if (self.contains(path)) return error.CheckoutUserSettings;
        const real = self.resolveFile(a, io, path) catch |err| switch (err) {
            error.FileNotFound => return null,
            else => return err,
        };
        errdefer a.free(real);
        if (self.contains(real)) return error.CheckoutUserSettings;
        return real;
    }

    fn resolveFile(self: Policy, a: Allocator, io: Io, path: []const u8) ![]const u8 {
        // Verify prefixes without following their last components. These
        // checks assume stable local paths, not protection from replacement.
        if (!std.fs.path.isAbsolute(path)) return error.UnresolvedConfiguration;
        const dir = Io.Dir.cwd();
        var components = std.fs.path.componentIterator(path);
        while (components.next()) |component| {
            if (eql(u8, component.name, "..")) return error.UnresolvedConfiguration;
            const stat = try dir.statFile(io, component.path, .{ .follow_symlinks = false });
            if (stat.kind != .sym_link) continue;
            if (components.peekNext() == null or self.contains(component.path)) return error.UnresolvedConfiguration;

            // Without earlier links or parent traversal, the link's parent
            // also establishes whether its prefix entered a protected root.
            const parent_path = std.fs.path.dirname(component.path) orelse return error.UnresolvedConfiguration;
            const parent = try dir.realPathFileAlloc(io, parent_path, a);
            defer a.free(parent);
            if (self.contains(parent)) return error.UnresolvedConfiguration;
            var link_buf: [Io.Dir.max_path_bytes]u8 = undefined;
            const len = dir.readLink(io, component.path, &link_buf) catch |err| switch (err) {
                error.FileNotFound => return error.UnresolvedConfiguration,
                else => return err,
            };
            if (len == 0 or len == link_buf.len) return error.UnresolvedConfiguration;
            const link = link_buf[0..len];
            const target = if (std.fs.path.isAbsolute(link)) link else try std.fs.path.join(a, &.{ parent, link });
            defer if (!std.fs.path.isAbsolute(link)) a.free(target);
            return self.resolveOutsideAlias(a, io, target, path[component.path.len..]);
        }
        return dir.realPathFileAlloc(io, path, a);
    }

    fn resolveOutsideAlias(self: Policy, a: Allocator, io: Io, target: []const u8, suffix: []const u8) ![]u8 {
        const dir = Io.Dir.cwd();
        var path_buf: [Io.Dir.max_path_bytes]u8 = undefined;
        var actual_buf: [Io.Dir.max_path_bytes]u8 = undefined;
        var target_it = std.fs.path.componentIterator(target);
        const root = target_it.root() orelse return error.UnresolvedConfiguration;
        if (root.len > path_buf.len or self.contains(root)) return error.UnresolvedConfiguration;
        @memcpy(path_buf[0..root.len], root);
        var len = root.len;
        var suffix_it = std.fs.path.componentIterator(suffix);
        for ([_]*std.fs.path.NativeComponentIterator{ &target_it, &suffix_it }, 0..) |parts, index| {
            while (parts.next()) |component| {
                const name = component.name;
                if (eql(u8, name, ".")) continue;
                if (eql(u8, name, "..")) {
                    if (index != 0) return error.UnresolvedConfiguration;
                    len = (std.fs.path.dirname(path_buf[0..len]) orelse return error.UnresolvedConfiguration).len;
                    if (self.contains(path_buf[0..len])) return error.UnresolvedConfiguration;
                    continue;
                }
                const sep = if (std.fs.path.isSep(path_buf[len - 1])) "" else std.fs.path.sep_str;
                const tail = std.fmt.bufPrint(path_buf[len..], "{s}{s}", .{ sep, name }) catch return error.UnresolvedConfiguration;
                len += tail.len;
                if (self.contains(path_buf[0..len])) return error.UnresolvedConfiguration;
                const stat = dir.statFile(io, path_buf[0..len], .{ .follow_symlinks = false }) catch |err| switch (err) {
                    error.FileNotFound => if (index == 0) return error.UnresolvedConfiguration else return err,
                    else => return err,
                };
                if (stat.kind == .sym_link or ((index == 0 or parts.peekNext() != null) and stat.kind != .directory)) return error.UnresolvedConfiguration;
                len = try dir.realPathFile(io, path_buf[0..len], &actual_buf);
                if (self.contains(actual_buf[0..len])) return error.UnresolvedConfiguration;
                @memcpy(path_buf[0..len], actual_buf[0..len]);
            }
            // The link must name a directory wholly outside protected roots.
            // The final file cannot obtain the direct Git metadata exception.
            if (index == 0 and self.overlaps(path_buf[0..len])) return error.UnresolvedConfiguration;
        }
        return a.dupe(u8, path_buf[0..len]);
    }
};

fn inside(path: []const u8, directory: []const u8) bool {
    return std.mem.startsWith(u8, path, directory) and
        (path.len == directory.len or std.fs.path.isSep(directory[directory.len - 1]) or std.fs.path.isSep(path[directory.len]));
}
