# DESIGN.md — zsparse

## Overview

`zsparse` builds a sparse line index of a file: a single pass finds every
`\n` and records the byte offset of the next line start, giving an
`offsets: []u64` array. Line `i` is then `[offsets[i], offsets[i+1])`, or
`[offsets[last], size)`; no second copy of the file is needed.

The same Zig core is exposed three ways:

```
src/index.zig  (pure: Index, buildIndexFromSlice, copyLine)
   ├─ src/zsparse.zig (std.Io file layer) ← src/main.zig (Zig CLI)
   ├─ src/c_abi.zig   → libzsparse.a      ← go/cgo   (cgo)
   └─ src/wasm.zig    → zsparse.wasm      ← go/wasm  (wazero)
```

## Files

| file | contents |
|---|---|
| `src/index.zig` | `Index{offsets, size}`, `Span{start,end}`, `buildIndexFromSlice` (findScalarPos loop + ArrayList), `copyLine` (bounds-checked copy with optional CR/LF strip) |
| `src/zsparse.zig` | `buildIndex(io, file, allocator)` reading 64 KiB chunks with `readPositional` (pread), `readLineAlloc`, `readLineAllocFromSlice` |
| `src/root.zig` | module root: re-exports |
| `src/main.zig` | CLI: parse args, `readFileAlloc`, build slice index, 64 KiB buffered stdout |
| `src/c_abi.zig` | C ABI exports; uses `std.heap.page_allocator`; boxes `Index` in a struct behind `opaque` handle |
| `src/wasm.zig` | wasm32-freestanding exports on `std.heap.wasm_allocator`; `std_options` sets page size 64 KiB; no imports |
| `go/cgo/main.go` | cgo CLI: one `zsparse_index_build` call per file, one `zsparse_index_copy_line` call per line, 64 KiB `bufio.Writer` |
| `go/wasm/main.go` | wazero CLI: `//go:embed zsparse.wasm`; allocates data/out buffers in linear memory via exported alloc; one wasm call per line |
| `scripts/build.sh` | `zig build -Doptimize=ReleaseSafe -Dstrip=true`, copy wasm, build both Go binaries |
| `tests/cli.sh` | fixtures: no trailing newline, CRLF, blank line, empty file, out-of-range; checks all three output strings and `--all` byte equality |
| `bench/bench.py` | generates 1M-line corpus, verifies identical output, min-of-3 wall time for 4 scenarios |

## Key decisions

1. **Memory-first core.** `index.zig` knows nothing about files or `std.Io`
   so it compiles unchanged to native, C static library and wasm32-freestanding.
   The file layer (`zsparse.zig`) is only used by native/C ABI code.
2. **`copyLine` contract for FFI.** Returns required length; copies only if
   it fits (`len <= out.len`), returns `null`/`-1` for out-of-range. Thus a
   caller with a small reusable buffer retries once on grow — no per-line
   allocation, no hidden malloc/free crossing the boundary.
3. **C ABI without libc.** `std.heap.page_allocator` avoids requiring `-lc`
   for the Zig build; `lib.bundle_compiler_rt = true` in `build.zig` so Go's
   linker resolves `__zig_probe_stack` in ReleaseSafe (hit during the
   prototype: `undefined reference to __zig_probe_stack`).
4. **wasm ABI with no imports.** `wasm32-freestanding`, `entry = .disabled`,
   `rdynamic = true`. `std.heap.wasm_allocator` (BrkAllocator) works in
   wasm linear memory; needs `std_options.page_size_min/max = 64 KiB`
   because freestanding has no OS page size defaults. wazero instantiates
   it without WASI.
5. **wasm memory model in Go.** Data and an out buffer are allocated via
   exported `zsparse_wasm_alloc`, copied with `mem.Write`, read back with
   `mem.Read`. Output buffer starts at 64 KiB and grows on demand.
6. **One CLI for all three binaries** so `tests/cli.sh` and `bench.py` can
   compare outputs byte-for-byte; `--stats` measures index + per-line API
   without stdout noise; `--all` adds output.
7. **Release packaging** follows `zstudy/zgrep`: Zig 0.17.1 pinned by sha256,
   ReleaseSafe + `-Dstrip=true`, `zig build test`, `sh tests/cli.sh`, smoke
   test, tar.gz with `bin/` and `lib/` + `SHA256SUMS`, `gh release create`.

## Benchmarks (29.12.2026)

1 000 000 lines, 53.0 MB, Ryzen 9 3900, warm page cache, min of 3 runs,
`bench/bench.py --lines 1000000 --repeat 3`:

| scenario | zig | go + cgo | go + wasm (wazero) |
|---|---|---|---|
| `summary` (read + index) | 27.2 ms | 30.5 ms | 162.3 ms |
| `stats` (index + copy 1M lines) | 37.0 ms | 82.4 ms | 253.4 ms |
| `line 500000` | 26.3 ms | 29.9 ms | 161.7 ms |
| `all` (stdout -> /dev/null) | 45.9 ms | 94.9 ms | 270.6 ms |

Tiny file (`a\nb\n`): zig 0.4 ms, cgo 1.6 ms, wasm 8.1 ms — wazero
compile/instantiate is the fixed cost.

Breakdown:

- **cgo**: index build cost ~native + ~1 ms process start; per-line copy
  call ~55 ns (1M calls => 37.0 -> 82.4 ms). `copy_line` one big call is
  nearly free; crossing per line is the visible cost.
- **wasm**: ~8 ms startup on tiny files; on 53 MB the extra ~135 ms is
  mostly allocating/copying data into linear memory + wasm-side index
  over linear memory and allocating the 8 MB offsets array; per-line call
  ~90 ns (162.3 -> 253.4 ms).

## Known limitations

- Index is `u64` offsets: 8 bytes per line (8 MB for 1M lines), no packing.
- `buildIndex` file layer scans byte-by-byte in 64 KiB chunks; the slice
  version uses `findScalarPos` (vector scan). CLI uses the slice path.
- wasm memory is never shrunk; a 53 MB file occupies ~53 MB + 8 MB offsets
  + buffers inside wasm memory.
- `zsparse_index_build_fd` uses `Io.Threaded.global_single_threaded`; not
  meant for concurrent calls from several C threads.
- CLI reads whole file into memory; no streaming/mmap and no line-range
  streaming for huge files.
- Go wasm binary is ~7.5 MB (embeds wazero runtime) and needs
  `go/wasm/zsparse.wasm` present at build time (script/CI copy it).
