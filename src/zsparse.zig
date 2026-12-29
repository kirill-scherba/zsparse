//! zsparse — sparse line index (module root).
//!
//! File-based API on top of the pure core in `index.zig`.

const std = @import("std");
const Io = std.Io;

pub const core = @import("index.zig");
pub const Index = core.Index;
pub const Span = core.Span;
pub const buildIndexFromSlice = core.buildIndexFromSlice;
pub const copyLine = core.copyLine;

/// Builds a line index by reading the file in 64 KiB chunks.
///
/// Positional reads (pread) are used, so the file offset is untouched.
pub fn buildIndex(io: Io, file: Io.File, allocator: std.mem.Allocator) !Index {
    const stat = try file.stat(io);
    const file_size = stat.size;

    var offsets: std.ArrayList(u64) = .empty;
    errdefer offsets.deinit(allocator);

    var buf: [64 * 1024]u8 = undefined;
    var pos: u64 = 0;
    var at_line_start = true;

    while (true) {
        const n = try file.readPositional(io, &.{&buf}, pos);
        if (n == 0) break;

        for (buf[0..n], 0..) |byte, i| {
            if (at_line_start) {
                try offsets.append(allocator, pos + i);
                at_line_start = false;
            }
            if (byte == '\n') {
                at_line_start = true;
            }
        }
        pos += n;
    }

    return .{
        .offsets = try offsets.toOwnedSlice(allocator),
        .size = file_size,
    };
}

/// Reads one line of the file into a newly allocated buffer.
///
/// Returns `null` when `line_idx` is out of range.
pub fn readLineAlloc(
    io: Io,
    file: Io.File,
    index: *const Index,
    line_idx: usize,
    allocator: std.mem.Allocator,
    strip_crlf: bool,
) !?[]u8 {
    const s = index.span(line_idx) orelse return null;
    if (s.end < s.start) return error.CorruptIndex;

    const raw_len: usize = @intCast(s.end - s.start);
    const raw = try allocator.alloc(u8, raw_len);
    errdefer allocator.free(raw);

    if (raw_len > 0 and try file.readPositionalAll(io, raw, s.start) < raw_len)
        return error.UnexpectedEof;

    var actual_len = raw_len;
    if (strip_crlf) {
        if (actual_len > 0 and raw[actual_len - 1] == '\n') actual_len -= 1;
        if (actual_len > 0 and raw[actual_len - 1] == '\r') actual_len -= 1;
    }

    if (actual_len < raw_len) {
        return try allocator.realloc(raw, actual_len);
    }
    return raw;
}

/// Reads one line from an in-memory buffer into a newly allocated slice.
///
/// Returns `null` when `line_idx` is out of range.
pub fn readLineAllocFromSlice(
    data: []const u8,
    index: *const Index,
    line_idx: usize,
    allocator: std.mem.Allocator,
    strip_crlf: bool,
) !?[]u8 {
    const s = index.span(line_idx) orelse return null;
    if (s.end < s.start or s.end > data.len) return error.CorruptIndex;
    const start: usize = @intCast(s.start);
    var end: usize = @intCast(s.end);
    if (strip_crlf) {
        if (end > start and data[end - 1] == '\n') end -= 1;
        if (end > start and data[end - 1] == '\r') end -= 1;
    }
    return try allocator.dupe(u8, data[start..end]);
}

test "file index and line read" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const content = "first\nsecond line\r\nthird\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "test.log", .data = content });

    const file = try tmp.dir.openFile(io, "test.log", .{ .mode = .read_only });
    defer file.close(io);

    var idx = try buildIndex(io, file, std.testing.allocator);
    defer idx.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 3), idx.lineCount());

    const l1 = (try readLineAlloc(io, file, &idx, 1, std.testing.allocator, true)).?;
    defer std.testing.allocator.free(l1);
    try std.testing.expectEqualStrings("second line", l1);
    try std.testing.expect(try readLineAlloc(io, file, &idx, 3, std.testing.allocator, true) == null);
}

test "slice line read" {
    const data = "alpha\nbeta\r\n";
    var idx = try buildIndexFromSlice(data, std.testing.allocator);
    defer idx.deinit(std.testing.allocator);

    const line = (try readLineAllocFromSlice(data, &idx, 1, std.testing.allocator, true)).?;
    defer std.testing.allocator.free(line);
    try std.testing.expectEqualStrings("beta", line);
    try std.testing.expect(try readLineAllocFromSlice(data, &idx, 2, std.testing.allocator, true) == null);
}
