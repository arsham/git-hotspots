// These facts are checked against the installed schemas, help and manual by
// tools/check-settings-facts.py. Runtime parsing uses the same identifiers.
pub const Setting = struct {
    name: []const u8,
    kind: []const u8,
    default_json: []const u8,
    sources: []const u8,
    env: []const u8,
};
pub const limit = Setting{ .name = "limit", .kind = "integer", .default_json = "10", .sources = "user,project,environment,cli", .env = "GIT_HOTSPOTS_LIMIT" };
pub const exclude = Setting{ .name = "exclude-prefix", .kind = "array", .default_json = "[]", .sources = "user,project,environment,cli", .env = "GIT_HOTSPOTS_EXCLUDE_PREFIX" };
pub const modules = Setting{ .name = "modules", .kind = "object", .default_json = "absent", .sources = "project", .env = "" };
pub const schema = Setting{ .name = "$schema", .kind = "string", .default_json = "absent", .sources = "user,project", .env = "" };
pub const default_limit: usize = 10;
// The schema describes the 64-bit ceiling; runtime uses the target's usize.
pub const schema_limit_max: u64 = 18446744073709551615;
