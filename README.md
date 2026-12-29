# zsparse

A **sparse line index** in **Zig 0.17**, built and called three ways:

- native **Zig** CLI (`zig-out/bin/zsparse`),
- **Go** CLI through **cgo** and a static Zig library (`zsparse-go-cgo`),
- **Go** CLI through **wasm + wazero** (`zsparse-go-wasm`) — pure Go, no cgo.

The index is just an array of line-start offsets (`u64`) plus the buffer
size: build it once in one pass, then jump to any line in O(1). Study
project about embedding Zig in Go without losing `CGO_ENABLED=0` builds.

![zsparse — свиток строк с линейкой и закладками](docs/zsparse.png)

## What it does

```
$ zsparse file.log
1234 lines, 56789 bytes

$ zsparse file.log 42
line forty two

$ zsparse file.log 10 3
line ten
line eleven
line twelve

$ zsparse file.log --stats
lines=1234 bytes=56123
```

CLI of all three binaries is identical:

| arguments | output |
|---|---|
| `<file>` | `<lines> lines, <bytes> bytes` |
| `<file> <line> [count]` | print `count` lines starting at 1-based `<line>` (default 1); out-of-range lines are skipped |
| `<file> --all` | print every line with `\n` |
| `<file> --stats` | index the file, copy every line through the API, print `lines=<N> bytes=<B>` |

Lines are stripped of trailing CR/LF when printed / counted.

## Layout

```
src/index.zig     pure core: Index, buildIndexFromSlice, copyLine (no I/O)
src/zsparse.zig   file layer: buildIndex(io, file), readLineAlloc
src/root.zig      package module root (re-exports)
src/main.zig      Zig CLI
src/c_abi.zig     C ABI: build, build_fd, line_count, copy_line, free -> libzsparse.a
src/wasm.zig      wasm ABI: alloc, build, line_count, copy_line, free -> zsparse.wasm
go/cgo/           Go CLI linking libzsparse.a with cgo
go/wasm/          Go CLI running zsparse.wasm on wazero (//go:embed)
scripts/build.sh  build everything (zig + wasm + both Go binaries)
tests/cli.sh      black-box tests: three binaries must agree
bench/bench.py    benchmark + output verification
docs/             Memory Bank: CONTEXT.md, DESIGN.md, STATUS.md
```

```mermaid
flowchart LR
    core[src/index.zig<br/>Index + copyLine]
    zs[src/zsparse.zig<br/>file layer] --> core
    cli[src/main.zig<br/>zsparse CLI] --> zs
    cabi[src/c_abi.zig] --> core
    wasm[src/wasm.zig] --> core
    cabi -- static lib --> lib[libzsparse.a]
    lib -- cgo --> gocgo[go/cgo -> zsparse-go-cgo]
    wasm -- wasm32-freestanding --> w[zsparse.wasm]
    w -- wazero --> gowasm[go/wasm -> zsparse-go-wasm]
```

## Build and test

Requires **Zig 0.17.1**; for the Go utilities: Go 1.24+ and a C compiler
(for cgo). `wazero` is the only Go dependency.

```sh
zig build                                      # CLI + libzsparse.a + zsparse.wasm
zig build test                                 # Zig unit tests

sh scripts/build.sh                            # everything, ReleaseSafe + strip
sh tests/cli.sh                                # CLI tests (builds first)
python3 bench/bench.py --lines 1000000 --repeat 3   # benchmark
```

Outputs in `zig-out/`:

| file | size |
|---|---|
| `bin/zsparse` | ~350 KB (stripped) |
| `bin/zsparse-go-cgo` | ~4 MB |
| `bin/zsparse-go-wasm` | ~7.5 MB (embeds wazero + wasm) |
| `bin/zsparse.wasm` | ~9 KB |
| `lib/libzsparse.a` | ~6 MB (includes compiler-rt) |

## Benchmarks

1 000 000 lines, 53.0 MB, best of 3 runs, warm page cache, Ryzen 9 3900.
Every binary reads the whole file into memory, builds the index and
prints the result; `stats` and `all` copy every line through the API
(one call per line).

| scenario | zig | go + cgo | go + wasm (wazero) |
|---|---|---|---|
| `summary` (read + index) | 27.2 ms | 30.5 ms | 162.3 ms |
| `stats` (index + copy 1M lines) | 37.0 ms | 82.4 ms | 253.4 ms |
| `line 500000` | 26.3 ms | 29.9 ms | 161.7 ms |
| `all` (print to /dev/null) | 45.9 ms | 94.9 ms | 270.6 ms |

Observations:

- **cgo** adds ~1 ms startup and ~55 ns per line call; one big call
  (index build) costs almost nothing over native.
- **wasm/wazero** adds ~8 ms startup (compile + instantiate) and copying
  the file into linear memory; per-line calls add ~90 ns.
- For a single long-running job on a big buffer both are fine; for a
  CLI that lives 5 ms, wasm's startup is noticeable. Numbers and
  breakdown in `docs/DESIGN.md`.

## C ABI

```c
int     zsparse_index_build(const uint8_t *data, size_t len, void **out_index);
int     zsparse_index_build_fd(int fd, void **out_index);
size_t  zsparse_index_line_count(const void *handle);
ssize_t zsparse_index_copy_line(const void *handle, const uint8_t *data, size_t data_len,
                                size_t line_idx, int strip_crlf, uint8_t *out, size_t out_cap);
void    zsparse_index_free(void *handle);
```

`copy_line` returns the stripped line length; if `out_cap` is too small
nothing is written and the required length is returned. Line out of
range -> `-1`. C ABI uses `std.heap.page_allocator`, no libc needed in
the Zig build; `bundle_compiler_rt = true` so the static library links
outside Zig.

## wasm ABI

Same model over `wasm32-freestanding`, pointers are offsets in linear
memory: `zsparse_wasm_alloc/free_buf`, `zsparse_wasm_build`,
`zsparse_wasm_line_count`, `zsparse_wasm_copy_line`, `zsparse_wasm_free`.
No imports: wazero instantiates the module without WASI.

## Release

`.github/workflows/release.yml` runs on a `vX.Y.Z` tag (and
`workflow_dispatch`): installs Zig 0.17.1 and Go, runs Zig tests, builds
everything, runs `tests/cli.sh`, smoke-tests the three binaries,
packs `zsparse-x86_64-linux.tar.gz` + `SHA256SUMS` and publishes a
GitHub release.

```sh
git tag v0.1.0 && git push origin v0.1.0
```

## Docs

- [docs/CONTEXT.md](docs/CONTEXT.md) — what the project is, files, build, links
- [docs/DESIGN.md](docs/DESIGN.md) — architecture, ABI decisions, benchmarks
- [docs/STATUS.md](docs/STATUS.md) — progress, issues, next steps
