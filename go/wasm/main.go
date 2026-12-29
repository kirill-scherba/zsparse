// Command zsparse-go-wasm is the Go CLI backed by the Zig wasm module via wazero.
//
// Build: go build -o ../../zig-out/bin/zsparse-go-wasm .
// Requires zsparse.wasm next to this file (copy zig-out/bin/zsparse.wasm here).
package main

import (
	"bufio"
	"context"
	_ "embed"
	"fmt"
	"os"
	"strconv"

	"github.com/tetratelabs/wazero"
)

//go:embed zsparse.wasm
var wasmBytes []byte

const usage = `Usage: zsparse <file> [line [count]]
       zsparse <file> --all
       zsparse <file> --stats

Builds a sparse line index of a text file.
  (no extra args)   print "<lines> lines, <bytes> bytes"
  --all             print every line
  --stats           read every line through the index, print "lines=<N> bytes=<B>"
  <line> [count]    print <count> lines starting at 1-based <line> (default 1)
`

type mode int

const (
	modeSummary mode = iota
	modeAll
	modeStats
	modeLines
)

type parsed struct {
	path  string
	mode  mode
	first int
	count int
}

func parseArgs(args []string) (parsed, error) {
	if len(args) < 2 || len(args) > 4 {
		return parsed{}, fmt.Errorf("invalid arguments")
	}
	p := parsed{path: args[1], mode: modeSummary, first: 1, count: 1}
	if len(args) == 2 {
		return p, nil
	}
	switch args[2] {
	case "--all":
		if len(args) != 3 {
			return parsed{}, fmt.Errorf("invalid arguments")
		}
		p.mode = modeAll
		return p, nil
	case "--stats":
		if len(args) != 3 {
			return parsed{}, fmt.Errorf("invalid arguments")
		}
		p.mode = modeStats
		return p, nil
	}
	first, err := strconv.Atoi(args[2])
	if err != nil || first < 1 {
		return parsed{}, fmt.Errorf("invalid arguments")
	}
	p.mode = modeLines
	p.first = first
	if len(args) == 4 {
		count, err := strconv.Atoi(args[3])
		if err != nil || count < 0 {
			return parsed{}, fmt.Errorf("invalid arguments")
		}
		p.count = count
	}
	return p, nil
}

type wasmIndex struct {
	ctx      context.Context
	mem      interface {
		Read(offset, byteCount uint32) ([]byte, bool)
		Write(offset uint32, data []byte) bool
	}
	fnAlloc    func(context.Context, ...uint64) ([]uint64, error)
	fnFreeBuf  func(context.Context, ...uint64) ([]uint64, error)
	fnBuild    func(context.Context, ...uint64) ([]uint64, error)
	fnCount    func(context.Context, ...uint64) ([]uint64, error)
	fnCopyLine func(context.Context, ...uint64) ([]uint64, error)
	fnFree     func(context.Context, ...uint64) ([]uint64, error)

	handle  uint32
	dataPtr uint32
	dlen    uint32
	outPtr  uint32
	outCap  uint32
}

func (w *wasmIndex) alloc(n uint32) uint32 {
	res, err := w.fnAlloc(w.ctx, uint64(n))
	if err != nil {
		fail(err)
	}
	if len(res) == 0 || uint32(res[0]) == 0 {
		fail(fmt.Errorf("wasm: out of memory (%d bytes)", n))
	}
	return uint32(res[0])
}

func (w *wasmIndex) freeBuf(ptr, n uint32) {
	if ptr != 0 {
		if _, err := w.fnFreeBuf(w.ctx, uint64(ptr), uint64(n)); err != nil {
			fail(err)
		}
	}
}

func (w *wasmIndex) close() {
	if w.handle != 0 {
		w.fnFree(w.ctx, uint64(w.handle))
	}
	w.freeBuf(w.dataPtr, w.dlen)
	w.freeBuf(w.outPtr, w.outCap)
}

// line copies line idx (without CR/LF) out of wasm memory.
// The second result is false when idx is out of range.
func (w *wasmIndex) line(idx int) ([]byte, bool) {
	for {
		res, err := w.fnCopyLine(w.ctx,
			uint64(w.handle), uint64(w.dataPtr), uint64(w.dlen),
			uint64(idx), 1, uint64(w.outPtr), uint64(w.outCap))
		if err != nil {
			fail(err)
		}
		n := int32(uint32(res[0]))
		if n < 0 {
			return nil, false
		}
		if uint32(n) > w.outCap {
			w.freeBuf(w.outPtr, w.outCap)
			w.outCap = uint32(n)
			w.outPtr = w.alloc(w.outCap)
			continue
		}
		b, ok := w.mem.Read(w.outPtr, uint32(n))
		if !ok {
			fail(fmt.Errorf("wasm: memory read out of bounds"))
		}
		return b, true
	}
}

func fail(err error) {
	fmt.Fprintf(os.Stderr, "zsparse: %v\n", err)
	os.Exit(1)
}

func main() {
	if len(os.Args) >= 2 && (os.Args[1] == "--help" || os.Args[1] == "-h") {
		fmt.Fprint(os.Stderr, usage)
		return
	}
	p, err := parseArgs(os.Args)
	if err != nil {
		fmt.Fprint(os.Stderr, usage)
		os.Exit(2)
	}

	data, err := os.ReadFile(p.path)
	if err != nil {
		fmt.Fprintf(os.Stderr, "zsparse: %s: %v\n", p.path, err)
		os.Exit(1)
	}

	ctx := context.Background()
	rt := wazero.NewRuntime(ctx)
	defer rt.Close(ctx)
	mod, err := rt.Instantiate(ctx, wasmBytes)
	if err != nil {
		fail(err)
	}

	w := &wasmIndex{ctx: ctx, mem: mod.Memory()}
	w.fnAlloc = mod.ExportedFunction("zsparse_wasm_alloc").Call
	w.fnFreeBuf = mod.ExportedFunction("zsparse_wasm_free_buf").Call
	w.fnBuild = mod.ExportedFunction("zsparse_wasm_build").Call
	w.fnCount = mod.ExportedFunction("zsparse_wasm_line_count").Call
	w.fnCopyLine = mod.ExportedFunction("zsparse_wasm_copy_line").Call
	w.fnFree = mod.ExportedFunction("zsparse_wasm_free").Call

	w.dlen = uint32(len(data))
	if w.dlen > 0 {
		w.dataPtr = w.alloc(w.dlen)
		if !w.mem.Write(w.dataPtr, data) {
			fail(fmt.Errorf("wasm: memory write out of bounds"))
		}
	}

	res, err := w.fnBuild(ctx, uint64(w.dataPtr), uint64(w.dlen))
	if err != nil {
		fail(err)
	}
	w.handle = uint32(res[0])
	if w.handle == 0 {
		fail(fmt.Errorf("wasm: build index failed"))
	}
	defer w.close()

	w.outCap = 64 * 1024
	w.outPtr = w.alloc(w.outCap)

	countRes, err := w.fnCount(ctx, uint64(w.handle))
	if err != nil {
		fail(err)
	}
	n := int(uint32(countRes[0]))

	out := bufio.NewWriterSize(os.Stdout, 64*1024)
	switch p.mode {
	case modeSummary:
		fmt.Fprintf(out, "%d lines, %d bytes\n", n, len(data))
	case modeAll:
		for i := 0; i < n; i++ {
			line, ok := w.line(i)
			if !ok {
				break
			}
			out.Write(line)
			out.WriteByte('\n')
		}
	case modeStats:
		total := 0
		for i := 0; i < n; i++ {
			line, ok := w.line(i)
			if !ok {
				break
			}
			total += len(line)
		}
		fmt.Fprintf(out, "lines=%d bytes=%d\n", n, total)
	case modeLines:
		for k := 0; k < p.count; k++ {
			line, ok := w.line(p.first - 1 + k)
			if !ok {
				break
			}
			out.Write(line)
			out.WriteByte('\n')
		}
	}
	if err := out.Flush(); err != nil {
		fmt.Fprintf(os.Stderr, "zsparse: %v\n", err)
		os.Exit(1)
	}
}
