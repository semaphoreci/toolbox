package archive

import (
	"compress/gzip"
	"fmt"
	"io"
	"os"
	"os/exec"
	"runtime"

	"github.com/klauspost/compress/zstd"
	"github.com/klauspost/pgzip"
)

type compression string

const (
	compressionGzip compression = "gzip"
	compressionZstd compression = "zstd"
)

func configuredCompression() (compression, error) {
	switch value := os.Getenv("SEMAPHORE_CACHE_COMPRESSION"); value {
	case "", string(compressionGzip):
		return compressionGzip, nil
	case string(compressionZstd):
		return compressionZstd, nil
	default:
		return "", fmt.Errorf("unsupported SEMAPHORE_CACHE_COMPRESSION %q: expected gzip or zstd", value)
	}
}

func newCompressionWriter(dst io.Writer, parallel bool) (io.WriteCloser, error) {
	format, err := configuredCompression()
	if err != nil {
		return nil, err
	}

	if format == compressionZstd {
		concurrency := 1
		if parallel {
			concurrency = runtime.GOMAXPROCS(0)
		}
		return zstd.NewWriter(dst, zstd.WithEncoderConcurrency(concurrency))
	}

	if parallel {
		return pgzip.NewWriter(dst), nil
	}
	return gzip.NewWriter(dst), nil
}

func newCompressionReader(src *os.File, parallel bool) (io.ReadCloser, compression, error) {
	var magic [4]byte
	if _, err := src.ReadAt(magic[:], 0); err != nil {
		return nil, "", fmt.Errorf("error reading compression header: %w", err)
	}

	if magic == [4]byte{0x28, 0xb5, 0x2f, 0xfd} {
		concurrency := 1
		if parallel {
			concurrency = runtime.GOMAXPROCS(0)
		}
		reader, err := zstd.NewReader(src, zstd.WithDecoderConcurrency(concurrency))
		if err != nil {
			return nil, compressionZstd, err
		}
		return reader.IOReadCloser(), compressionZstd, nil
	}

	if parallel {
		reader, err := pgzip.NewReader(src)
		return reader, compressionGzip, err
	}
	reader, err := gzip.NewReader(src)
	return reader, compressionGzip, err
}

func zstdBinaryAvailable() bool {
	// Check if the zstd binary is available in the system PATH.
	_, err := exec.LookPath("zstd")
	return err == nil
}

func shellCompressionSupported(algorithm compression) bool {
	switch algorithm {
	case compressionGzip, compressionZstd:
		return true
	default:
		return false
	}
}
