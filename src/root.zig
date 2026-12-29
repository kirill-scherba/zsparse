//! Package root: re-exports the zsparse library.

pub const index = @import("index.zig");
pub const zsparse = @import("zsparse.zig");

pub const Index = index.Index;
pub const Span = index.Span;
pub const buildIndexFromSlice = index.buildIndexFromSlice;
pub const copyLine = index.copyLine;
pub const buildIndex = zsparse.buildIndex;
pub const readLineAlloc = zsparse.readLineAlloc;
pub const readLineAllocFromSlice = zsparse.readLineAllocFromSlice;

test {
    _ = index;
    _ = zsparse;
}
