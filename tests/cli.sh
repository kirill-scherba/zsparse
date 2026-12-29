#!/bin/sh
# Black-box CLI tests: the three utilities must behave identically.
set -eu
cd "$(dirname "$0")/.."

sh scripts/build.sh

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# no trailing newline, CRLF, empty line in the middle
printf 'first\nsecond line\r\n\nfourth' > "$TMP/a.txt"
printf 'one\ntwo\nthree\n' > "$TMP/b.txt"
: > "$TMP/empty.txt"

BINS="zig-out/bin/zsparse zig-out/bin/zsparse-go-cgo zig-out/bin/zsparse-go-wasm"

check_all() {
    desc=$1
    expected=$2
    shift 2
    for bin in $BINS; do
        got=$("$bin" "$@") || { echo "FAIL: $bin $* exited nonzero"; exit 1; }
        if [ "$got" != "$expected" ]; then
            echo "FAIL: $desc ($bin)"
            echo "  expected: $(printf '%s' "$expected" | od -c | head -3)"
            echo "  got:      $(printf '%s' "$got" | od -c | head -3)"
            exit 1
        fi
    done
}

lines_a=$(printf 'first\nsecond line\n\nfourth')
check_all "summary a" "4 lines, 26 bytes" "$TMP/a.txt"
check_all "stats a" "lines=4 bytes=22" "$TMP/a.txt" --stats
check_all "all a" "$lines_a" "$TMP/a.txt" --all
check_all "line 1 a" "first" "$TMP/a.txt" 1
check_all "line 2 count 2 a" "$(printf 'second line\n')" "$TMP/a.txt" 2 1
check_all "line 10 out of range" "" "$TMP/a.txt" 10

check_all "summary b" "3 lines, 14 bytes" "$TMP/b.txt"
check_all "stats b" "lines=3 bytes=11" "$TMP/b.txt" --stats
check_all "line 2 b" "two" "$TMP/b.txt" 2 1

check_all "summary empty" "0 lines, 0 bytes" "$TMP/empty.txt"
check_all "stats empty" "lines=0 bytes=0" "$TMP/empty.txt" --stats
check_all "all empty" "" "$TMP/empty.txt" --all

# --help must succeed on every binary
for bin in $BINS; do
    if ! "$bin" --help >/dev/null 2>&1; then
        echo "FAIL: $bin --help exited nonzero"
        exit 1
    fi
done

# identical --all output between implementations
for bin in $BINS; do
    "$bin" "$TMP/a.txt" --all > "$TMP/out.$(basename "$bin")"
done
for bin in $BINS; do
    cmp -s "$TMP/out.zsparse" "$TMP/out.$(basename "$bin")" || {
        echo "FAIL: --all output differs between zsparse and $bin"
        exit 1
    }
done

echo "all CLI tests passed"
