# STATUS.md — zsparse

## Current phase

Initial complete setup (29.12.2026): `zig init` project, Zig CLI, C ABI
library, wasm module, two Go CLIs (cgo and wazero), tests, benchmark,
README with illustration, Memory Bank, release workflow.
Committed as `710a57c`, pushed to `kirill-scherba/zsparse`, tagged
`v0.1.0`; CI build + release succeeded (release assets published).

## Milestones

| date | what | state |
|---|---|---|
| 2026-12-29 | fixed draft `zsparse.zig` for Zig 0.17 `std.Io` API | done |
| 2026-12-29 | `zig init`: build.zig, build.zig.zon, src/{index,zsparse,main,c_abi,wasm,root}.zig | done |
| 2026-12-29 | Zig CLI + static `libzsparse.a` + `zsparse.wasm` (8.9 KB) | done |
| 2026-12-29 | `go/cgo` and `go/wasm` CLIs with identical CLI contract | done |
| 2026-12-29 | `scripts/build.sh`, `tests/cli.sh`, `bench/bench.py` | done |
| 2026-12-29 | README + `docs/zsparse.png` + Memory Bank | done |
| 2026-12-29 | `.github/workflows/release.yml` (tag build + release) | done |
| 2026-12-29 | commit `710a57c`, tag `v0.1.0`, GitHub repo `kirill-scherba/zsparse`, CI release published | done |

## Verification

- `zig build test` — passes (index, file layer, slice layer).
- `sh tests/cli.sh` — passed on the three binaries (summary, stats, all,
  line range, out-of-range, empty file, `--help`, byte equality of `--all`).
- `python3 bench/bench.py --lines 1000000 --repeat 3` — outputs equal,
  timings recorded in `docs/DESIGN.md`.
- `zig build -Doptimize=ReleaseSafe -Dstrip=true`:
  `zsparse` 355 KB, `zsparse.wasm` 8972 B, `libzsparse.a` 6.1 MB;
  Go binaries: `zsparse-go-cgo` 4.0 MB, `zsparse-go-wasm` 7.5 MB.

## Known issues / limits

- Wasm module compiled with `-Doptimize=ReleaseSafe -Dstrip=true`; rebuild
  required before `go build` in `go/wasm` (script does it).
- Benchmark is wall-clock subprocess timing (startup included); wasm
  numbers dominated by linear-memory copy on 53 MB.
- cgo CLI links static library from `zig-out/lib/` by relative `${SRCDIR}`
  path; works from this repo layout only.

## Next steps (ideas)

1. Push to GitHub `kirill-scherba/zsparse`, tag `v0.1.0` → CI release.
2. Batch API (`copy_lines` / offsets pointer export) to show wasm/cgo
   without per-line calls; compare in benchmark.
3. mmap-based path in Zig CLI for huge files; streamed line access.
4. Pack offsets to `u32` or varint for small files (halves memory).
5. Go `purego` variant (dlopen of shared lib) as a fourth column.
6. `zig build wasm` copy step directly into `go/wasm/` (or Go `go:generate`).
