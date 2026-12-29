# CONTEXT.md — zsparse

## Project

**zsparse** — a sparse line index in Zig 0.17: scans a file once and
stores the offset of every line start (`[]u64`), so any line can be
fetched in O(1). Study project comparing three ways to ship the same
Zig core:

1. native Zig CLI;
2. Go CLI through cgo + static Zig library;
3. Go CLI through wasm + wazero (pure Go, no cgo).

## Repository

- **Local path:** `~/go/src/github.com/kirill-scherba/zstudy/zsparse`
- **GitHub:** `kirill-scherba/zsparse` (to be created; workflow ready)
- **Language:** Zig 0.17.1; Go 1.24+ for the embedding utilities
- **Module:** `zsparse` (root `src/root.zig`), CLI `src/main.zig`

## Build

| command | what |
|---|---|
| `zig build` | CLI `zig-out/bin/zsparse`, `lib/libzsparse.a`, `bin/zsparse.wasm` |
| `zig build -Doptimize=ReleaseSafe -Dstrip=true` | same, release and stripped |
| `zig build test` | Zig unit tests (index, file layer) |
| `zig build wasm` | only the wasm module |
| `sh scripts/build.sh` | Zig release + copies wasm to `go/wasm/` + builds both Go CLIs |
| `sh tests/cli.sh` | builds and runs black-box CLI tests (all three binaries) |
| `python3 bench/bench.py --lines 1000000 --repeat 3` | benchmark + output verification |

## Files

| file | role |
|---|---|
| `src/index.zig` | pure core: `Index{offsets, size}`, `Span`, `buildIndexFromSlice`, `copyLine`; unit tests |
| `src/zsparse.zig` | file layer over `std.Io`: `buildIndex(io, file, alloc)`, `readLineAlloc`, `readLineAllocFromSlice` |
| `src/root.zig` | package module root: re-exports core and file layer; tests |
| `src/main.zig` | Zig CLI: summary / `--all` / `--stats` / `<line> [count]` |
| `src/c_abi.zig` | C ABI exports -> static lib `libzsparse.a` (page_allocator, no libc) |
| `src/wasm.zig` | wasm ABI exports -> `zsparse.wasm` (wasm_allocator, freestanding) |
| `go/cgo/` | `zsparse-go-cgo`: Go module linking `libzsparse.a` via cgo |
| `go/wasm/` | `zsparse-go-wasm`: Go module embedding `zsparse.wasm`, wazero v1.12.0 |
| `scripts/build.sh` | builds Zig release, copies wasm, builds both Go binaries |
| `tests/cli.sh` | black-box CLI tests, all three binaries must produce identical output |
| `bench/bench.py` | generates corpus (1M lines), checks equality, times 4 scenarios |
| `.github/workflows/release.yml` | tag-triggered CI: tests, all builds, archive + release |
| `docs/` | this Memory Bank; `docs/zsparse.png` README illustration |
| `build.zig` / `build.zig.zon` | from `zig init`; exe + static lib + wasm step + tests; `-Dstrip` |

## Naming conventions

- `camelCase` functions, `PascalCase` types, flat `src/`.
- All code comments and docs in English.
- Go binaries and Zig CLI share one CLI contract (see README table).
- ABI functions: `zsparse_index_*` (C), `zsparse_wasm_*` (wasm).

## External systems

- GitHub Actions (ubuntu-24.04), Zig 0.17.1 by pinned URL+sha256, Go stable.
- Release assets: `zsparse-x86_64-linux.tar.gz`, `SHA256SUMS` on tag `vX.Y.Z`.
- Go dependency: `github.com/tetratelabs/wazero v1.12.0` (go/wasm only).
- No runtime network; no database.

## Related projects

| project | relevance |
|---|---|
| `zstudy/zgrep` | sibling study; source of build/release-workflow/tests patterns |
| `vision-mcp` | generated `docs/zsparse.png` (openrouter image credits exhausted) |

## Rules

- Don't commit/push/tag without Kirill's word (he reviews the working tree).
- `zig build test` and `sh tests/cli.sh` must pass before a release tag.
- `go/wasm/zsparse.wasm` is generated (gitignored) — CI copies it after `zig build`.
- No machine-specific paths or secrets in the repo.
