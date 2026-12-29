//! Core line index over an in-memory byte slice.
//!
//! Pure Zig with no I/O: the native file layer, the C ABI and the wasm
//! module all build on this file.

const std = @import("std");

pub const Span = struct {
    start: u64,
    end: u64,
};

pub const Index = struct {
    offsets: []u64,
    size: u64,

    pub fn deinit(self: *Index, allocator: std.mem.Allocator) void {
        allocator.free(self.offsets);
        self.offsets = &.{};
        self.size = 0;
    }

    pub fn lineCount(self: *const Index) usize {
        return self.offsets.len;
    }

    /// Returns [start, end) in bytes (including the newline, if there is one).
    pub fn span(self: *const Index, line_idx: usize) ?Span {
        if (line_idx >= self.offsets.len) return null;
        const start = self.offsets[line_idx];
        const end = if (line_idx + 1 < self.offsets.len)
            self.offsets[line_idx + 1]
        else
            self.size;
        return .{ .start = start, .end = end };
    }
};

/// Builds a line index from an in-memory buffer.
///
/// Every line start is recorded in `offsets`; the index does not copy the
/// data itself.
pub fn buildIndexFromSlice(data: []const u8, allocator: std.mem.Allocator) !Index {
    var offsets: std.ArrayList(u64) = .empty;
    errdefer offsets.deinit(allocator);

    var pos: usize = 0;
    while (pos < data.len) {
        try offsets.append(allocator, pos);
        if (std.mem.findScalarPos(u8, data, pos, '\n')) |nl| {
            pos = nl + 1;
        } else break;
    }

    return .{
        .offsets = try offsets.toOwnedSlice(allocator),
        .size = data.len,
    };
}

/// Copies line `line_idx` into `out`, stripping trailing CR/LF when requested.
///
/// Returns the line length, or `null` when the line index is out of range.
/// If the stripped line does not fit into `out`, nothing is written and the
/// required length is returned so the caller can retry with a larger buffer.
pub fn copyLine(
    data: []const u8,
    index: *const Index,
    line_idx: usize,
    strip_crlf: bool,
    out: []u8,
) !?usize {
    const s = index.span(line_idx) orelse return null;
    if (s.end < s.start or s.end > data.len) return error.CorruptIndex;
    const start: usize = @intCast(s.start);
    var end: usize = @intCast(s.end);
    if (strip_crlf) {
        if (end > start and data[end - 1] == '\n') end -= 1;
        if (end > start and data[end - 1] == '\r') end -= 1;
    }
    const len = end - start;
    if (len <= out.len) @memcpy(out[0..len], data[start..end]);
    return len;
}

test "build index and spans" {
    const data = "first\nsecond line\r\nthird\n";
    var idx = try buildIndexFromSlice(data, std.testing.allocator);
    defer idx.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 3), idx.lineCount());
    try std.testing.expectEqual(Span{ .start = 0, .end = 6 }, idx.span(0).?);
    try std.testing.expectEqual(Span{ .start = 6, .end = 19 }, idx.span(1).?);
    try std.testing.expectEqual(Span{ .start = 19, .end = 25 }, idx.span(2).?);
    try std.testing.expect(idx.span(3) == null);
}

test "copy line strips CRLF" {
    const data = "first\nsecond line\r\nthird\n";
    var idx = try buildIndexFromSlice(data, std.testing.allocator);
    defer idx.deinit(std.testing.allocator);

    var buf: [64]u8 = undefined;
    const n = (try copyLine(data, &idx, 1, true, &buf)).?;
    try std.testing.expectEqualStrings("second line", buf[0..n]);

    // Required length is reported even when the buffer is too small.
    const need = (try copyLine(data, &idx, 1, true, &[_]u8{})).?;
    try std.testing.expectEqual(@as(usize, 11), need);
    try std.testing.expect(try copyLine(data, &idx, 3, true, &buf) == null);
}

test "empty and unterminated buffers" {
    var empty = try buildIndexFromSlice("", std.testing.allocator);
    defer empty.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 0), empty.lineCount());

    var nonl = try buildIndexFromSlice("a\nb", std.testing.allocator);
    defer nonl.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(usize, 2), nonl.lineCount());
    try std.testing.expectEqual(Span{ .start = 2, .end = 3 }, nonl.span(1).?);
}
