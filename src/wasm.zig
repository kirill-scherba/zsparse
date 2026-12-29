//! wasm ABI for running zsparse inside Go via wazero (pure Go, no cgo).
//!
//! Built for wasm32-freestanding (`zig build wasm` -> zig-out/bin/zsparse.wasm).
//! All pointers are offsets in the module's linear memory. The host copies
//! the file contents into wasm memory, builds the index and copies lines out.
//!
//! `zsparse_wasm_copy_line` returns the stripped line length, or -1 when the
//! line index is out of range. When `out_cap` is too small nothing is written
//! and the required length is returned (retry with a larger buffer).

const std = @import("std");

pub const std_options: std.Options = .{
    .page_size_min = 64 * 1024,
    .page_size_max = 64 * 1024,
};

const core = @import("index.zig");

const alloc = std.heap.wasm_allocator;

const Box = struct {
    index: core.Index,
};

export fn zsparse_wasm_alloc(len: usize) ?[*]u8 {
    const buf = alloc.alloc(u8, len) catch return null;
    return buf.ptr;
}

export fn zsparse_wasm_free_buf(ptr: [*]u8, len: usize) void {
    alloc.free(ptr[0..len]);
}

export fn zsparse_wasm_build(ptr: ?[*]const u8, len: usize) ?*Box {
    const slice: []const u8 = if (len == 0)
        &[_]u8{}
    else
        (ptr orelse return null)[0..len];

    var idx = core.buildIndexFromSlice(slice, alloc) catch return null;
    const box = alloc.create(Box) catch {
        idx.deinit(alloc);
        return null;
    };
    box.* = .{ .index = idx };
    return box;
}

export fn zsparse_wasm_line_count(box: ?*const Box) usize {
    const b = box orelse return 0;
    return b.index.lineCount();
}

export fn zsparse_wasm_copy_line(
    box: ?*const Box,
    data: ?[*]const u8,
    data_len: usize,
    line_idx: usize,
    strip_crlf: c_int,
    out: ?[*]u8,
    out_cap: usize,
) isize {
    const b = box orelse return -1;
    const slice: []const u8 = if (data_len == 0)
        &[_]u8{}
    else
        (data orelse return -1)[0..data_len];
    const out_slice: []u8 = if (out_cap == 0)
        &[_]u8{}
    else
        (out orelse return -1)[0..out_cap];

    const n = core.copyLine(slice, &b.index, line_idx, strip_crlf != 0, out_slice) catch return -1;
    return if (n) |v| @intCast(v) else -1;
}

export fn zsparse_wasm_free(box: ?*Box) void {
    const b = box orelse return;
    b.index.deinit(alloc);
    alloc.destroy(b);
}
