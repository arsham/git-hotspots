//! Tentative Linux-only producer for large, ordinary file inspections. Git
//! still computes all diffs. Nothing reaches the parser until every batch and
//! the repository recheck succeeds.
const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const linux = std.os.linux;
const Allocator = std.mem.Allocator;
const git_log = @import("git_log.zig");

const batch_commits = 256;
const min_commits = 1024;
const max_commits = (git_log.Bounds{}).max_commits;
const batch_args = git_log.file_log_args ++ [_][]const u8{ "--no-ext-diff", "--no-textconv", "--no-walk=unsorted" };
const max_workers = 4;
const batch_bytes = 512 * 1024;
const total_bytes = 4 * 1024 * 1024;
const stderr_bytes = 4096;
const probe_ms = 600;

pub const Collected = struct {
    batches: std.ArrayList([]u8) = .empty,

    pub fn deinit(self: *Collected, allocator: Allocator) void {
        for (self.batches.items) |batch| allocator.free(batch);
        self.batches.deinit(allocator);
    }
};

pub fn collect(allocator: Allocator, io: Io, root: []const u8, head: []const u8, head_ts: i64, env: *const std.process.Environ.Map) !?Collected {
    if (builtin.os.tag != .linux) return null;
    if (!supportedEnvironment(env) or !isObjectId(head)) return null;
    const workers = availableWorkers(io) catch return null;
    if (workers < 2) return null;
    const started = Io.Clock.Timestamp.now(io, .awake);
    const deadline = started.addDuration(.{ .raw = .fromSeconds(8), .clock = .awake });
    const context: Capture = .{ .allocator = allocator, .io = io, .root = root, .deadline = deadline };

    const discovery = (context.probe().discover(head) catch |err| switch (err) {
        // No batch has started; use the already verified serial context.
        error.Deadline => return null,
        else => return err,
    }) orelse return null;
    defer allocator.free(discovery.config);
    const walk = discovery.walk;
    defer allocator.free(walk);
    const count = walk.len / 41;

    var collected: Collected = .{};
    errdefer collected.deinit(allocator);
    var remaining: usize = total_bytes;
    var start: usize = 0;
    while (start < count) {
        var args: [max_workers][batch_args.len + batch_commits + 1][]const u8 = undefined;
        var commands: [max_workers][]const []const u8 = undefined;
        const active = @min(workers, std.math.divCeil(usize, count - start, batch_commits) catch unreachable);
        for (0..active) |worker| {
            @memcpy(args[worker][0..batch_args.len], &batch_args);
            const first = start + worker * batch_commits;
            const end = @min(count, first + batch_commits);
            for (first..end) |i| args[worker][batch_args.len + i - first] = walk[i * 41 ..][0..40];
            const separator = batch_args.len + end - first;
            args[worker][separator] = "--";
            commands[worker] = args[worker][0 .. separator + 1];
        }
        var outputs: [max_workers]std.ArrayList(u8) = @splat(.empty);
        defer for (outputs[0..active]) |*out| out.deinit(allocator);
        try context.run(commands[0..active], outputs[0..active], batch_bytes, &remaining);
        for (outputs[0..active]) |*out| {
            const end = @min(count, start + batch_commits);
            if (!orderedHeaders(out.items, walk[start * 41 .. end * 41])) return error.UnexpectedBatch;
            try collected.batches.ensureUnusedCapacity(allocator, 1);
            collected.batches.appendAssumeCapacity(try out.toOwnedSlice(allocator));
            start = end;
        }
    }
    const recheck = context.probe();
    const final_config = try recheck.one(&.{ "config", "--null", "--list" }, 64 * 1024);
    defer allocator.free(final_config);
    if (!std.mem.eql(u8, discovery.config, final_config) or !try recheck.supportedGraph() or !try recheck.supportedAttributes()) return error.InputChanged;
    const final_time = try recheck.one(&.{ "show", "-s", "--format=%ct", head, "--" }, 128);
    defer allocator.free(final_time);
    if (try std.fmt.parseInt(i64, std.mem.trimEnd(u8, final_time, "\n"), 10) != head_ts) return error.InputChanged;
    const status = try recheck.one(&.{ "status", "--porcelain" }, 4096);
    defer allocator.free(status);
    if (status.len != 0) return error.InputChanged;
    const final_head = try recheck.one(&.{ "rev-parse", "HEAD" }, 128);
    defer allocator.free(final_head);
    if (!std.mem.eql(u8, head, std.mem.trimEnd(u8, final_head, "\n"))) return error.InputChanged;
    return collected;
}

fn availableWorkers(io: Io) !usize {
    var workers = @min(max_workers, try std.Thread.getCpuCount());
    if (workers < 2) return workers;
    var buffer: [4096]u8 = undefined;
    const content = try Io.Dir.cwd().readFile(io, "/proc/self/cgroup", &buffer);
    if (content.len == buffer.len) return error.UnknownCpuCapacity;
    var lines = std.mem.tokenizeScalar(u8, content, '\n');
    while (lines.next()) |line| {
        if (!std.mem.startsWith(u8, line, "0::/")) return error.UnknownCpuCapacity;
        var suffix = std.mem.trimEnd(u8, line[3..], "/");
        while (true) {
            var path_buffer: [4096]u8 = undefined;
            const path = try std.fmt.bufPrint(&path_buffer, "/sys/fs/cgroup{s}/cpu.max", .{suffix});
            var quota_buffer: [128]u8 = undefined;
            if (Io.Dir.cwd().readFile(io, path, &quota_buffer)) |quota| {
                var fields = std.mem.tokenizeAny(u8, quota, " \n");
                const capacity = fields.next() orelse return error.UnknownCpuCapacity;
                if (!std.mem.eql(u8, capacity, "max")) {
                    const micros = try std.fmt.parseInt(usize, capacity, 10);
                    const period = try std.fmt.parseInt(usize, fields.next() orelse return error.UnknownCpuCapacity, 10);
                    if (period == 0) return error.UnknownCpuCapacity;
                    workers = @min(workers, micros / period);
                }
            } else |err| switch (err) {
                error.FileNotFound => {}, // The controller can be unset here but set higher up.
                else => return err,
            }
            const slash = std.mem.lastIndexOfScalar(u8, suffix, '/') orelse break;
            suffix = suffix[0..slash];
        }
    }
    return workers;
}

fn isObjectId(value: []const u8) bool {
    if (value.len != 40) return false;
    for (value) |c| if (!std.ascii.isHex(c)) return false;
    return true;
}

fn orderedHeaders(output: []const u8, walk: []const u8) bool {
    if (output.len == 0 or output[output.len - 1] != '\n') return false;
    var remaining = walk;
    var lines = std.mem.splitScalar(u8, output, '\n');
    while (lines.next()) |line| {
        const tab = std.mem.indexOfScalar(u8, line, '\t') orelse continue;
        if (!isObjectId(line[0..tab]) or std.mem.indexOfScalar(u8, line[tab + 1 ..], '\t') != null) continue;
        if (remaining.len == 0 or !std.mem.eql(u8, line[0..tab], remaining[0..40])) return false;
        _ = std.fmt.parseInt(i64, line[tab + 1 ..], 10) catch return false;
        remaining = remaining[41..];
    }
    return remaining.len == 0;
}

fn supportedEnvironment(env: *const std.process.Environ.Map) bool {
    var it = env.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        if (!std.mem.startsWith(u8, key, "GIT_")) continue;
        const allowed = [_][]const u8{
            "GIT_ALLOW_PROTOCOL",  "GIT_OPTIONAL_LOCKS", "GIT_NO_LAZY_FETCH", "GIT_NO_REPLACE_OBJECTS",
            "GIT_CONFIG_NOSYSTEM", "GIT_CONFIG_SYSTEM",  "GIT_CONFIG_GLOBAL", "GIT_CONFIG_COUNT",
        };
        for (allowed) |name| {
            if (std.mem.eql(u8, key, name)) break;
        } else {
            // These settings are included in the effective config checked below.
            if (!std.mem.startsWith(u8, key, "GIT_CONFIG_KEY_") and !std.mem.startsWith(u8, key, "GIT_CONFIG_VALUE_")) return false;
        }
    }
    return true;
}

fn supportedConfig(config: []const u8) bool {
    var entries = std.mem.tokenizeScalar(u8, config, 0);
    while (entries.next()) |entry| {
        const sep = std.mem.indexOfScalar(u8, entry, '\n') orelse return false;
        const key = entry[0..sep];
        const value = entry[sep + 1 ..];
        const allowed = [_][]const u8{
            "core.filemode", "core.logallrefupdates", "core.hookspath", "core.quotepath",
            "gc.auto",       "user.name",             "user.email",     "init.defaultbranch",
        };
        for (allowed) |name| {
            if (std.mem.eql(u8, key, name)) break;
        } else {
            if (std.mem.eql(u8, key, "core.repositoryformatversion") and std.mem.eql(u8, value, "0")) continue;
            if (std.mem.eql(u8, key, "core.bare") and std.mem.eql(u8, value, "false")) continue;
            if (std.mem.startsWith(u8, key, "remote.") and (std.mem.endsWith(u8, key, ".url") or std.mem.endsWith(u8, key, ".fetch"))) continue;
            if (std.mem.startsWith(u8, key, "branch.") and (std.mem.endsWith(u8, key, ".remote") or std.mem.endsWith(u8, key, ".merge"))) continue;
            return false;
        }
    }
    return true;
}

const Capture = struct {
    allocator: Allocator,
    io: Io,
    root: []const u8,
    deadline: Io.Clock.Timestamp,

    fn probe(self: Capture) Capture {
        var shorter = self;
        const limit = Io.Clock.Timestamp.now(self.io, .awake).addDuration(.{ .raw = .fromMilliseconds(probe_ms), .clock = .awake });
        if (limit.durationTo(self.deadline).raw.toNanoseconds() > 0) shorter.deadline = limit;
        return shorter;
    }

    fn discover(self: Capture, head: []const u8) !?struct { config: []u8, walk: []u8 } {
        const config = try self.one(&.{ "config", "--null", "--list" }, 64 * 1024);
        var keep = false;
        defer if (!keep) self.allocator.free(config);
        if (!supportedConfig(config) or !try self.supportedGraph()) return null;

        // Use the commit walk as the size probe before enumerating worktree paths.
        const walk = try self.one(&.{ "log", "--format=%H", "--no-patch", head, "--" }, max_commits * 41);
        defer if (!keep) self.allocator.free(walk);
        if (walk.len < min_commits * 41) return null;
        if (walk.len % 41 != 0) return error.InvalidWalk;
        for (0..walk.len / 41) |i| {
            if (!isObjectId(walk[i * 41 ..][0..40]) or walk[i * 41 + 40] != '\n') return error.InvalidWalk;
        }
        if (!try self.supportedAttributes()) return null;
        keep = true;
        return .{ .config = config, .walk = walk };
    }

    fn supportedGraph(self: Capture) !bool {
        var root_dir = try Io.Dir.openDirAbsolute(self.io, self.root, .{});
        defer root_dir.close(self.io);
        var git_dir = root_dir.openDir(self.io, ".git", .{ .follow_symlinks = false }) catch return false;
        defer git_dir.close(self.io);
        for ([_][]const u8{ "shallow", "commondir", "info/grafts", "info/attributes", "objects/info/alternates", "objects/info/http-alternates" }) |path| {
            git_dir.access(self.io, path, .{}) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return false,
            };
            return false;
        }
        var objects = git_dir.openDir(self.io, "objects", .{ .follow_symlinks = false }) catch return false;
        defer objects.close(self.io);
        var pack = objects.openDir(self.io, "pack", .{ .follow_symlinks = false, .iterate = true }) catch return false;
        defer pack.close(self.io);
        var it = pack.iterate();
        while (try it.next(self.io)) |entry| {
            if (Io.Clock.Timestamp.now(self.io, .awake).durationTo(self.deadline).raw.toNanoseconds() <= 0) return error.Deadline;
            if (std.mem.endsWith(u8, entry.name, ".promisor") or entry.kind == .sym_link) return false;
        }
        const refs = try self.one(&.{ "for-each-ref", "--format=%(refname)", "refs/replace" }, 4096);
        defer self.allocator.free(refs);
        return refs.len == 0;
    }

    fn supportedAttributes(self: Capture) !bool {
        // Cheap external attribute checks precede enumeration of the worktree.
        for ([_][]const u8{ "GIT_ATTR_SYSTEM", "GIT_ATTR_GLOBAL" }) |variable| {
            const result = try self.one(&.{ "var", variable }, 4096);
            defer self.allocator.free(result);
            const path = std.mem.trimEnd(u8, result, "\n");
            if (path.len == 0) continue;
            if (!std.fs.path.isAbsolute(path)) return false;
            Io.Dir.accessAbsolute(self.io, path, .{}) catch |err| switch (err) {
                error.FileNotFound => continue,
                else => return false,
            };
            return false;
        }
        const attrs = try self.one(&.{ "ls-files", "--cached", "--others", "--", ":(glob)**/.gitattributes" }, 4096);
        defer self.allocator.free(attrs);
        return attrs.len == 0;
    }

    fn one(self: Capture, args: []const []const u8, limit: usize) ![]u8 {
        var output: std.ArrayList(u8) = .empty;
        defer output.deinit(self.allocator);
        var remaining = limit;
        try self.run(&.{args}, (&output)[0..1], limit, &remaining);
        return output.toOwnedSlice(self.allocator);
    }

    fn run(self: Capture, commands: []const []const []const u8, output: []std.ArrayList(u8), per_child: usize, remaining: *usize) !void {
        var children: [max_workers]std.process.Child = undefined;
        var fds: [max_workers * 3]linux.pollfd = undefined;
        var pidfds: [max_workers]linux.fd_t = undefined;
        var spawned: usize = 0;
        var handles: usize = 0;
        defer {
            for (pidfds[0..handles]) |fd| _ = linux.close(fd);
            // Signal every group before waiting for any one worker to reap.
            for (children[0..spawned]) |child| {
                if (child.id) |pid| _ = linux.kill(-pid, .KILL);
            }
            for (children[0..spawned]) |*child| child.kill(self.io);
        }
        var err_count: [max_workers]usize = @splat(0);
        for (commands, 0..) |args, i| {
            const prefix = [_][]const u8{ "git", "--no-lazy-fetch", "--no-optional-locks", "-c", "core.quotePath=false", "-C", self.root };
            var argv: [prefix.len + batch_args.len + batch_commits + 1][]const u8 = undefined;
            @memcpy(argv[0..prefix.len], &prefix);
            @memcpy(argv[prefix.len..][0..args.len], args);
            children[i] = try std.process.spawn(self.io, .{
                .argv = argv[0 .. prefix.len + args.len],
                .stdin = .ignore,
                .stdout = .pipe,
                .stderr = .pipe,
                .pgid = 0,
            });
            spawned += 1;
            const fd = linux.pidfd_open(children[i].id.?, 0);
            if (linux.errno(fd) != .SUCCESS) return error.NoPidFd;
            pidfds[i] = @intCast(fd);
            handles += 1;
            fds[i * 3] = .{ .fd = children[i].stdout.?.handle, .events = linux.POLL.IN, .revents = 0 };
            fds[i * 3 + 1] = .{ .fd = children[i].stderr.?.handle, .events = linux.POLL.IN, .revents = 0 };
            fds[i * 3 + 2] = .{ .fd = pidfds[i], .events = linux.POLL.IN, .revents = 0 };
        }
        // Poll the process as well as its pipes: closing stdout/stderr does
        // not allow a stalled child to turn the final wait into an unbounded one.
        const live_fds = fds[0 .. spawned * 3];
        var pending = live_fds.len;
        var buffer: [32 * 1024]u8 = undefined;
        while (pending != 0) {
            const ms = Io.Clock.Timestamp.now(self.io, .awake).durationTo(self.deadline).raw.toMilliseconds();
            if (ms <= 0) return error.Deadline;
            const ready = linux.poll(live_fds.ptr, live_fds.len, @intCast(ms));
            switch (linux.errno(ready)) {
                .INTR => continue,
                .SUCCESS => if (ready == 0) return error.Deadline,
                else => return error.PollFailed,
            }
            for (live_fds, 0..) |*fd, i| {
                if (fd.revents == 0) continue;
                if (i % 3 == 2) {
                    if (fd.revents & linux.POLL.IN == 0) return error.PollFailed;
                    fd.fd = -1;
                    pending -= 1;
                    continue;
                }
                const n = linux.read(fd.fd, &buffer, buffer.len);
                switch (linux.errno(n)) {
                    .INTR, .AGAIN => continue,
                    .SUCCESS => {},
                    else => return error.ReadFailed,
                }
                if (n == 0) {
                    fd.fd = -1;
                    pending -= 1;
                } else if (i % 3 == 1) {
                    err_count[i / 3] += n;
                    if (err_count[i / 3] > stderr_bytes) return error.StreamTooLong;
                } else {
                    const out = &output[i / 3];
                    if (n > remaining.* or n > per_child - out.items.len) return error.StreamTooLong;
                    remaining.* -= n;
                    try out.appendSlice(self.allocator, buffer[0..n]);
                }
            }
        }
        for (children[0..spawned], err_count[0..spawned]) |*child, stderr_len| {
            if (!(try child.wait(self.io)).success() or stderr_len != 0) return error.GitFailed;
        }
    }
};
