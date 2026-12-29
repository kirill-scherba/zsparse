#!/bin/sh
# Builds everything: Zig CLI, static C ABI library, wasm module and both Go CLIs.
# Output: zig-out/bin/{zsparse,zsparse.wasm,zsparse-go-cgo,zsparse-go-wasm}
set -eu
cd "$(dirname "$0")/.."

zig build -Doptimize=ReleaseSafe -Dstrip=true
cp zig-out/bin/zsparse.wasm go/wasm/zsparse.wasm

(cd go/cgo && CGO_ENABLED=1 go build -o ../../zig-out/bin/zsparse-go-cgo .)
(cd go/wasm && go build -o ../../zig-out/bin/zsparse-go-wasm .)

echo "built: zig-out/bin/zsparse zsparse-go-cgo zsparse-go-wasm zsparse.wasm"
