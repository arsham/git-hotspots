//! A detached, unregistered Git metadata directory for read-only history.
const std = @import("std");
const builtin = @import("builtin");
const Context = @import("repo_context.zig").Context;
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const MetadataContext = struct {
    path: []const u8,
    parent: Io.Dir,
    dir: Io.Dir,

    pub fn init(a: Allocator, io: Io, repo: Context, tmp: []const u8) !MetadataContext {
        if (!@hasDecl(Io.Dir.Permissions, "fromMode") or !std.fs.path.isAbsolute(tmp)) return error.UnsafeGitTemp;
        const real = try Io.Dir.cwd().realPathFileAlloc(io, tmp, a);
        for ([_][]const u8{ repo.root, repo.git_dir, repo.common_dir }) |input| {
            const canonical = try Io.Dir.cwd().realPathFileAlloc(io, input, a);
            if (inside(real, canonical)) return error.UnsafeGitTemp;
        }

        var parent = try Io.Dir.openDirAbsolute(io, real, .{ .follow_symlinks = false });
        errdefer parent.close(io);
        if (!safeParent(parent)) return error.UnsafeGitTemp;

        var entropy: [16]u8 = undefined;
        try io.randomSecure(&entropy);
        var name_buf: ["git-hotspots-".len + entropy.len * 2]u8 = undefined;
        const unique = try std.fmt.bufPrint(&name_buf, "git-hotspots-{s}", .{std.fmt.bytesToHex(entropy, .lower)});
        const path = try std.fs.path.join(a, &.{ real, unique });
        try parent.createDir(io, unique, .fromMode(0o700));
        errdefer parent.deleteDir(io, unique) catch {};
        var dir = try parent.openDir(io, unique, .{ .follow_symlinks = false });
        errdefer dir.close(io);
        errdefer removeFiles(dir, io);

        // The private HEAD is detached and cannot select any real revision.
        // Explicit pins are mandatory. No config.worktree, index, or object
        // files are copied here. The trailing /. protects path whitespace
        // from Git's commondir delimiter trimming.
        const common = try std.fmt.allocPrint(a, "{s}/.\n", .{repo.common_dir});
        const private = Io.Dir.CreateFileOptions{ .permissions = .fromMode(0o600), .exclusive = true };
        try dir.writeFile(io, .{ .sub_path = "commondir", .data = common, .flags = private });
        try dir.writeFile(io, .{ .sub_path = "HEAD", .data = "0000000000000000000000000000000000000000\n", .flags = private });
        return .{ .path = path, .parent = parent, .dir = dir };
    }

    pub fn deinit(self: MetadataContext, io: Io) void {
        removeFiles(self.dir, io);
        self.dir.close(io);
        self.parent.deleteDir(io, std.fs.path.basename(self.path)) catch {};
        self.parent.close(io);
    }
};

fn removeFiles(dir: Io.Dir, io: Io) void {
    dir.deleteFile(io, "HEAD") catch {};
    dir.deleteFile(io, "commondir") catch {};
}

fn safeParent(parent: Io.Dir) bool {
    const ownership = if (builtin.os.tag == .linux) info: {
        const linux = std.os.linux;
        var stat: linux.Statx = undefined;
        if (linux.errno(linux.statx(parent.handle, "", linux.AT.EMPTY_PATH, .{ .UID = true, .MODE = true }, &stat)) != .SUCCESS or !stat.mask.UID or !stat.mask.MODE) return false;
        break :info .{ .uid = stat.uid, .mode = @as(u32, stat.mode) };
    } else if (@TypeOf(std.c.fstat) != void) info: {
        var stat: std.c.Stat = undefined;
        if (std.c.fstat(parent.handle, &stat) != 0) return false;
        break :info .{ .uid = stat.uid, .mode = @as(u32, stat.mode) };
    } else return false;
    return (ownership.uid == std.c.geteuid() and ownership.mode & 0o022 == 0) or
        (ownership.uid == 0 and ownership.mode & 0o1000 != 0);
}

fn inside(path: []const u8, directory: []const u8) bool {
    return std.mem.startsWith(u8, path, directory) and
        (path.len == directory.len or std.fs.path.isSep(directory[directory.len - 1]) or std.fs.path.isSep(path[directory.len]));
}
