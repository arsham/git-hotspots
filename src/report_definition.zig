const std = @import("std");
const model = @import("model.zig");
const fmt = @import("report_format.zig");

pub fn render(writer: anytype, evidence: model.DefinitionAt, markdown: bool) !void {
    if (markdown) try writer.writeAll("## Definition at position\n\n") else try writer.writeAll("\nDefinition at position\n");
    try writer.writeAll("- Path: ");
    try renderPath(writer, evidence.path, markdown);
    try writer.print("\n- Position: {d}:{d}\n- Coordinates: {s}\n- Basis: {s}\n- Commit: {s}\n- Blob: {s}\n- Snapshot SHA-256: {s}\n", .{
        evidence.position.line,                evidence.position.column,                                          evidence.coordinates, evidence.basis, evidence.commit_id,
        evidence.blob_id orelse "unavailable", if (evidence.snapshot_sha256) |hash| hash[0..] else "unavailable",
    });
    const quote = if (markdown) "`" else "";
    try writer.print("- Syntax ({s}): {s}{s}{s}\n- Occurrence:", .{ evidence.syntax.source, quote, @tagName(evidence.syntax.status), quote });
    if (evidence.syntax.occurrence) |range| try renderRange(writer, range) else try writer.writeAll(" none");
    try writer.print("\n- Syntax candidates ({d}{s}):", .{ evidence.syntax.candidates.len, if (evidence.syntax.truncated) ", truncated" else "" });
    for (evidence.syntax.candidates) |range| try renderRange(writer, range);
    try writer.print("\n- Local LSP ({s}): {s}{s}{s}\n- Same-document ranges ({d}{s}):", .{
        evidence.lsp.source,                               quote, @tagName(evidence.lsp.status), quote, evidence.lsp.ranges.len,
        if (evidence.lsp.truncated) ", truncated" else "",
    });
    for (evidence.lsp.ranges) |range| try renderRange(writer, range);
    try writer.print("\n- Foreign locations discarded: {s}\n- Comparison: {s}{s}{s}\n", .{
        if (evidence.lsp.discarded_foreign) "yes" else "no", quote, @tagName(evidence.comparison), quote,
    });
    for (evidence.caveats) |caveat| {
        try writer.writeAll("- ");
        if (markdown) try fmt.markdownText(writer, caveat) else try writer.writeAll(caveat);
        try writer.writeByte('\n');
    }
    if (markdown) try writer.writeByte('\n');
}

fn renderPath(writer: anytype, path: []const u8, markdown: bool) !void {
    var rest = path;
    while (rest.len != 0) {
        const len = std.unicode.utf8ByteSequenceLength(rest[0]) catch 1;
        const decoded = if (len <= rest.len) std.unicode.utf8Decode(rest[0..len]) catch null else null;
        const count = if (decoded != null) len else 1;
        const codepoint = decoded orelse rest[0];
        switch (codepoint) {
            0...0x1f, 0x7f...0x9f, '<', '>', '&' => try writer.print("\\x{x:0>2}", .{codepoint}),
            else => if (markdown) try fmt.markdownText(writer, rest[0..count]) else try writer.writeAll(rest[0..count]),
        }
        rest = rest[count..];
    }
}

fn renderRange(writer: anytype, range: model.DefinitionRange) !void {
    try writer.print(" {d}:{d}-{d}:{d}", .{ range.start.line, range.start.column, range.end.line, range.end.column });
}
