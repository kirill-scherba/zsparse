#!/usr/bin/env python3
"""Benchmark the three zsparse utilities: Zig native, Go+cgo and Go+wasm.

Generates a deterministic text corpus, verifies that all three binaries
produce identical output, then measures wall time per scenario (best of
--repeat runs).
"""

import argparse
import os
import subprocess
import sys
import tempfile
import time

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
DEFAULT_BINS = [
    ("zig", os.path.join(ROOT, "zig-out/bin/zsparse")),
    ("go-cgo", os.path.join(ROOT, "zig-out/bin/zsparse-go-cgo")),
    ("go-wasm", os.path.join(ROOT, "zig-out/bin/zsparse-go-wasm")),
]


def make_corpus(path, lines):
    if os.path.exists(path) and os.path.getsize(path) > 0:
        return
    word = "the quick brown fox jumps over the lazy dog"
    with open(path, "w") as f:
        chunk = []
        for i in range(lines):
            chunk.append(f"{i:08d} {word}\n")
            if len(chunk) >= 10000:
                f.write("".join(chunk))
                chunk.clear()
        if chunk:
            f.write("".join(chunk))


def run_scenario(binaries, corpus, args, line_count, repeat, stdout_quiet):
    outputs = {}
    times = {name: [] for name, _ in binaries}

    def cmd(binary):
        return [binary, corpus, *args]

    # correctness: all binaries must print the same thing
    for name, binary in binaries:
        res = subprocess.run(cmd(binary), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if res.returncode != 0:
            sys.exit(f"{name} failed: {res.stderr.decode()}")
        outputs[name] = res.stdout
    first = next(iter(outputs.values()))
    for name, out in outputs.items():
        if out != first:
            sys.exit(f"output mismatch: {name} differs from the first binary")

    for _ in range(repeat):
        for name, binary in binaries:
            t0 = time.perf_counter()
            res = subprocess.run(
                cmd(binary),
                stdout=subprocess.DEVNULL if stdout_quiet else subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            dt = time.perf_counter() - t0
            if res.returncode != 0:
                sys.exit(f"{name} failed: {res.stderr.decode()}")
            times[name].append(dt)
    return {name: min(v) for name, v in times.items()}, outputs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--lines", type=int, default=1_000_000)
    ap.add_argument("--repeat", type=int, default=3)
    ap.add_argument("--binaries", help="comma separated name=path list")
    args = ap.parse_args()

    if args.binaries:
        binaries = [tuple(x.split("=", 1)) for x in args.binaries.split(",")]
    else:
        binaries = DEFAULT_BINS
    for name, binary in binaries:
        if not os.path.exists(binary):
            sys.exit(f"missing binary {name}: {binary} (run scripts/build.sh)")

    tmpdir = tempfile.mkdtemp(prefix="zsparse-bench-")
    corpus = os.path.join(tmpdir, "corpus.txt")
    t0 = time.perf_counter()
    make_corpus(corpus, args.lines)
    size = os.path.getsize(corpus)
    print(
        f"corpus: {args.lines} lines, {size / 1e6:.1f} MB "
        f"(generated in {time.perf_counter() - t0:.2f}s)"
    )
    mid = args.lines // 2

    scenarios = [
        ("summary", [], False),
        ("stats", ["--stats"], False),
        ("line", [str(mid)], False),
        ("all", ["--all"], True),
    ]

    print()
    print(f"{'scenario':<14}" + "".join(f"{name:>12}" for name, _ in binaries))
    print("-" * (14 + 12 * len(binaries)))
    results = {}
    for title, extra, quiet in scenarios:
        best, _ = run_scenario(binaries, corpus, extra, args.lines, args.repeat, quiet)
        results[title] = best
        row = f"{title:<14}"
        for name, _ in binaries:
            row += f"{best[name] * 1000:>10.1f}ms"
        print(row)

    print()
    print("markdown:")
    print("| scenario | " + " | ".join(name for name, _ in binaries) + " |")
    print("|---|" + "---|" * len(binaries))
    for title, _, _ in scenarios:
        cells = " | ".join(f"{results[title][name] * 1000:.1f} ms" for name, _ in binaries)
        print(f"| {title} | {cells} |")

    os.remove(corpus)
    os.rmdir(tmpdir)


if __name__ == "__main__":
    main()
