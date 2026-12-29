//! zsparse CLI: builds a line index of a file and prints lines or stats.

const std = @import("std");
const Io = std.Io;

const zsparse = @import("zsparse");

const usage =
    \\Usage: zsparse <file> [line [count]]
    \\       zsparse <file> --all
    \\       zsparse <file> --stats
    \\
    \\Builds a sparse line index of a text file.
    \\  (no extra args)   print "<lines> lines, <bytes> bytes"
    \\  --all             print every line
    \\  --stats           read every line through the index, print "lines=<N> bytes=<B>"
    \\  <line> [count]    print <count> lines starting at 1-based <line> (default 1)
    \\
;

const Mode = union(enum) {
    summary,
    all,
    stats,
    lines: struct { first: usize, count: usize },
};

const Parsed = struct {
    path: []const u8,
    mode: Mode,
};

const ParseError = error{ MissingArguments, InvalidArguments };

fn parseArgs(argv: []const []const u8) ParseError!Parsed {
    if (argv.len < 2 or argv.len > 4) return error.MissingArguments;
    const path = argv[1];
    if (argv.len == 2) return .{ .path = path, .mode = .summary };

    const second = argv[2];
    if (argv.len == 3) {
        if (std.mem.eql(u8, second, "--all")) return .{ .path = path, .mode = .all };
        if (std.mem.eql(u8, second, "--stats")) return .{ .path = path, .mode = .stats };
        const first = std.fmt.parseUnsigned(usize, second, 10) catch return error.InvalidArguments;
        if (first == 0) return error.InvalidArguments;
        return .{ .path = path, .mode = .{ .lines = .{ .first = first, .count = 1 } } };
    }

    const first = std.fmt.parseUnsigned(usize, second, 10) catch return error.InvalidArguments;
    const count = std.fmt.parseUnsigned(usize, argv[3], 10) catch return error.InvalidArguments;
    if (first == 0) return error.InvalidArguments;
    return .{ .path = path, .mode = .{ .lines = .{ .first = first, .count = count } } };
}

/// Copies line `line_idx` (without CR/LF) into a reusable buffer.
/// Returns null when the line index is out of range.
fn lineCopy(
    data: []const u8,
    idx: *const zsparse.Index,
    line_idx: usize,
    allocator: std.mem.Allocator,
    buf: *[]u8,
) !?[]u8 {
    const need = (try zsparse.copyLine(data, idx, line_idx, true, buf.*)) orelse return null;
    if (need <= buf.len) return buf.*[0..need];
    buf.* = try allocator.alloc(u8, need);
    const n = (try zsparse.copyLine(data, idx, line_idx, true, buf.*)).?;
    return buf.*[0..n];
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const argv = try init.minimal.args.toSlice(arena);

    if (argv.len >= 2 and (std.mem.eql(u8, argv[1], "--help") or std.mem.eql(u8, argv[1], "-h"))) {
        std.debug.print("{s}", .{usage});
        return;
    }

    const parsed = parseArgs(argv) catch |err| {
        std.debug.print("{s}", .{usage});
        return err;
    };

    const data = Io.Dir.cwd().readFileAlloc(io, parsed.path, arena, .unlimited) catch |err| {
        std.debug.print("zsparse: {s}: {s}\n", .{ parsed.path, @errorName(err) });
        return err;
    };

    var idx = try zsparse.buildIndexFromSlice(data, arena);
    defer idx.deinit(arena);

    var stdout_buffer: [64 * 1024]u8 = undefined;
    var stdout_file_writer: Io.File.Writer = .init(.stdout(), io, &stdout_buffer);
    const out = &stdout_file_writer.interface;

    var buf = try arena.alloc(u8, 4096);

    switch (parsed.mode) {
        .summary => try out.print("{d} lines, {d} bytes\n", .{ idx.lineCount(), data.len }),
        .all => {
            for (0..idx.lineCount()) |i| {
                const line = (try lineCopy(data, &idx, i, arena, &buf)).?;
                try out.writeAll(line);
                try out.writeAll("\n");
            }
        },
        .stats => {
            var total: u64 = 0;
            for (0..idx.lineCount()) |i| {
                const line = (try lineCopy(data, &idx, i, arena, &buf)).?;
                total += line.len;
            }
            try out.print("lines={d} bytes={d}\n", .{ idx.lineCount(), total });
        },
        .lines => |l| {
            var k: usize = 0;
            while (k < l.count) : (k += 1) {
                const line = (try lineCopy(data, &idx, l.first - 1 + k, arena, &buf)) orelse break;
                try out.writeAll(line);
                try out.writeAll("\n");
            }
        },
    }

    try out.flush();
}
