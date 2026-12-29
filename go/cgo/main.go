// Command zsparse-go-cgo is the Go CLI backed by the Zig library via cgo.
//
// Build: CGO_ENABLED=1 go build -o ../../zig-out/bin/zsparse-go-cgo .
// Requires zig-out/lib/libzsparse.a (run `zig build` in the repository root).
package main

/*
#cgo LDFLAGS: ${SRCDIR}/../../zig-out/lib/libzsparse.a
#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>

int zsparse_index_build(const uint8_t *data, size_t len, void **out_index);
int zsparse_index_build_fd(int fd, void **out_index);
size_t zsparse_index_line_count(const void *handle);
ssize_t zsparse_index_copy_line(const void *handle, const uint8_t *data, size_t data_len,
                                size_t line_idx, int strip_crlf, uint8_t *out, size_t out_cap);
void zsparse_index_free(void *handle);
*/
import "C"

import (
	"bufio"
	"fmt"
	"os"
	"strconv"
	"unsafe"
)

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

func dataPtr(data []byte) *C.uint8_t {
	if len(data) == 0 {
		return nil
	}
	return (*C.uint8_t)(unsafe.Pointer(&data[0]))
}

type lineReader struct {
	handle unsafe.Pointer
	data   *C.uint8_t
	dlen   int
	buf    []byte
}

// line copies line idx (without CR/LF) into a reusable buffer.
// The second result is false when idx is out of range.
func (r *lineReader) line(idx int) ([]byte, bool) {
	for {
		var outPtr *C.uint8_t
		if len(r.buf) > 0 {
			outPtr = (*C.uint8_t)(unsafe.Pointer(&r.buf[0]))
		}
		n := C.zsparse_index_copy_line(r.handle, r.data, C.size_t(r.dlen), C.size_t(idx), 1,
			outPtr, C.size_t(len(r.buf)))
		if n < 0 {
			return nil, false
		}
		if int(n) > len(r.buf) {
			r.buf = make([]byte, int(n))
			continue
		}
		return r.buf[:int(n)], true
	}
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

	var handle unsafe.Pointer
	rc := C.zsparse_index_build(dataPtr(data), C.size_t(len(data)), &handle)
	if rc != 0 {
		fmt.Fprintf(os.Stderr, "zsparse: build index failed: %d\n", int(rc))
		os.Exit(1)
	}
	defer C.zsparse_index_free(handle)

	n := int(C.zsparse_index_line_count(handle))
	reader := &lineReader{handle: handle, data: dataPtr(data), dlen: len(data), buf: make([]byte, 4096)}
	out := bufio.NewWriterSize(os.Stdout, 64*1024)

	switch p.mode {
	case modeSummary:
		fmt.Fprintf(out, "%d lines, %d bytes\n", n, len(data))
	case modeAll:
		for i := 0; i < n; i++ {
			line, ok := reader.line(i)
			if !ok {
				break
			}
			out.Write(line)
			out.WriteByte('\n')
		}
	case modeStats:
		total := 0
		for i := 0; i < n; i++ {
			line, ok := reader.line(i)
			if !ok {
				break
			}
			total += len(line)
		}
		fmt.Fprintf(out, "lines=%d bytes=%d\n", n, total)
	case modeLines:
		for k := 0; k < p.count; k++ {
			line, ok := reader.line(p.first - 1 + k)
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
