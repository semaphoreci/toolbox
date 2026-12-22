package archive

import (
	"log"
	"os"

	"github.com/semaphoreci/toolbox/cache-cli/pkg/metrics"
)

type Archiver interface {
	Compress(dst, src string) error
	Decompress(src string) (string, error)
}

type ArchiverOptions struct {
	// IgnoreCollisions skips extracting entries whose paths already exist, keeping the local copy.
	IgnoreCollisions bool
}

func NewArchiver(metricsManager metrics.MetricsManager) Archiver {
	return NewArchiverWithOptions(metricsManager, ArchiverOptions{})
}

func NewArchiverWithOptions(metricsManager metrics.MetricsManager, opts ArchiverOptions) Archiver {
	method := os.Getenv("SEMAPHORE_CACHE_ARCHIVE_METHOD")
	switch method {
	case "native":
		return NewNativeArchiverWithOptions(metricsManager, false, opts)
	case "native-parallel":
		return NewNativeArchiverWithOptions(metricsManager, true, opts)
	default:
		compression, err := configuredCompression()
		if err != nil || compression != compressionZstd || zstdBinaryAvailable() {
			// Either
			// 1. we failed to check compression (because it is invalid), or
			// 2. the configured compression is not zstd, or
			// 3. the zstd binary is available
			// regardless, we can use the shell archiver safely.
			return NewShellOutArchiverWithOptions(metricsManager, opts)
		} else {
			log.Printf("Falling back to native archiver as zstd binary is not available")
			return NewNativeArchiverWithOptions(metricsManager, false, opts)
		}
	}
}
