//! C ABI for linking zsparse into other languages (for example Go via cgo).
//!
//! Build: `zig build` produces `zig-out/lib/libzsparse.a`.
//!
//! Functions return 0 on success and a negative status on failure.
//! `zsparse_index_copy_line` returns the stripped line length, or -1 when the
//! line index is out of range; when `out_cap` is too small nothing is written
//! and the required length is returned (retry with a larger buffer).

const std = @import("std");
const Io = std.Io;

const core = @import("index.zig");
const zsparse = @import("zsparse.zig");

const alloc = std.heap.page_allocator;

const Box = struct {
    index: core.Index,
};

pub const CIndex = opaque {};

fn boxFromHandle(handle: ?*const CIndex) ?*const Box {
    const raw = handle orelse return null;
    return @ptrCast(@alignCast(raw));
}

export fn zsparse_index_build(data: ?[*]const u8, len: usize, out_index: *?*CIndex) c_int {
    const slice: []const u8 = if (len == 0)
        &[_]u8{}
    else
        (data orelse return -1)[0..len];

    var idx = core.buildIndexFromSlice(slice, alloc) catch return -2;
    const box = alloc.create(Box) catch {
        idx.deinit(alloc);
        return -2;
    };
    box.* = .{ .index = idx };
    out_index.* = @ptrCast(box);
    return 0;
}

export fn zsparse_index_build_fd(fd: std.posix.fd_t, out_index: *?*CIndex) c_int {
    const file = Io.File{ .handle = fd, .flags = .{ .nonblocking = false } };
    var idx = zsparse.buildIndex(Io.Threaded.global_single_threaded.io(), file, alloc) catch return -1;
    const box = alloc.create(Box) catch {
        idx.deinit(alloc);
        return -2;
    };
    box.* = .{ .index = idx };
    out_index.* = @ptrCast(box);
    return 0;
}

export fn zsparse_index_line_count(handle: ?*const CIndex) usize {
    const box = boxFromHandle(handle) orelse return 0;
    return box.index.lineCount();
}

export fn zsparse_index_copy_line(
    handle: ?*const CIndex,
    data: ?[*]const u8,
    data_len: usize,
    line_idx: usize,
    strip_crlf: c_int,
    out: ?[*]u8,
    out_cap: usize,
) isize {
    const box = boxFromHandle(handle) orelse return -1;
    const slice: []const u8 = if (data_len == 0)
        &[_]u8{}
    else
        (data orelse return -1)[0..data_len];
    const out_slice: []u8 = if (out_cap == 0)
        &[_]u8{}
    else
        (out orelse return -1)[0..out_cap];

    const n = core.copyLine(slice, &box.index, line_idx, strip_crlf != 0, out_slice) catch return -1;
    return if (n) |v| @intCast(v) else -1;
}

export fn zsparse_index_free(handle: ?*CIndex) void {
    const raw = handle orelse return;
    const box: *Box = @ptrCast(@alignCast(raw));
    box.index.deinit(alloc);
    alloc.destroy(box);
}
