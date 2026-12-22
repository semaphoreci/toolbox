package archive

import (
	"archive/tar"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"

	"github.com/klauspost/compress/zstd"
	"github.com/semaphoreci/toolbox/cache-cli/pkg/metrics"
	log "github.com/sirupsen/logrus"
)

type ShellOutArchiver struct {
	metricsManager metrics.MetricsManager
	opts           ArchiverOptions
}

func NewShellOutArchiver(metricsManager metrics.MetricsManager) *ShellOutArchiver {
	return NewShellOutArchiverWithOptions(metricsManager, ArchiverOptions{})
}

func NewShellOutArchiverWithOptions(metricsManager metrics.MetricsManager, opts ArchiverOptions) *ShellOutArchiver {
	return &ShellOutArchiver{metricsManager: metricsManager, opts: opts}
}

func (a *ShellOutArchiver) Compress(dst, src string) error {
	if _, err := os.Stat(src); err != nil {
		return fmt.Errorf("error finding '%s': %v", src, err)
	}

	format, err := configuredCompression()
	if err != nil {
		return err
	}

	cmd := a.compressionCommand(dst, src, format)
	output, err := cmd.CombinedOutput()
	if err != nil {
		return fmt.Errorf("error compressing %s: %s, %v", src, output, err)
	}

	return nil
}

func (a *ShellOutArchiver) Decompress(src string) (string, error) {
	// Only GNU tar can skip existing paths without failing or rewriting their metadata.
	if a.opts.IgnoreCollisions && !isGNUTar() {
		restorationPath, err := NewNativeArchiverWithOptions(a.metricsManager, true, a.opts).Decompress(src)
		return filepath.FromSlash(restorationPath), err
	}

	restorationPath, format, err := a.findRestorationPath(src)
	if err != nil {
		if metricErr := a.metricsManager.LogEvent(metrics.CacheEvent{Command: metrics.CommandRestore, Corrupt: true}); metricErr != nil {
			log.Errorf("Error publishing corruption metric: %v", metricErr)
		}

		return "", fmt.Errorf("error finding restoration path: %v", err)
	}

	output, err := a.runDecompressionCommand(restorationPath, src, format)
	if err != nil {
		if metricErr := a.metricsManager.LogEvent(metrics.CacheEvent{Command: metrics.CommandRestore, Corrupt: true}); metricErr != nil {
			log.Errorf("Error publishing corruption metric: %v", metricErr)
		}

		return "", fmt.Errorf("error executing decompression command: %s, %v", string(output), err)
	}

	return restorationPath, nil
}

func (a *ShellOutArchiver) compressionCommand(dst, src string, format compression) *exec.Cmd {
	args := []string{"-c", "-f", dst}
	if filepath.IsAbs(src) {
		args = append(args, "-P")
	}

	if format == compressionZstd {
		args = append(args, "--use-compress-program=zstd -T0")
	} else {
		args = append(args, "-z")
	}

	args = append(args, src)
	return exec.Command("tar", args...) // #nosec G204 -- command is literal "tar"; dst/src are cache paths, not user-controlled commands
}

func (a *ShellOutArchiver) runDecompressionCommand(dst, tempFile string, format compression) ([]byte, error) {
	args := []string{"-x", "-C", "."}
	if filepath.IsAbs(dst) {
		args = append(args, "-P")
	}
	if a.opts.IgnoreCollisions {
		args = append(args, "--skip-old-files")
	}

	switch format {
	case compressionZstd:
		untarCmd := exec.Command("tar", args...) // #nosec G204 -- command is literal "tar"

		// Zstd needs to have the zstd binary available for decompression, but
		// if not, we can fall back to the internal implementation.
		if zstdBinaryAvailable() {
			// Not all tar implementations support the --use-compress-program
			// option, so pipe it in for compatibility
			decompressCmd := exec.Command("zstd", "-c", "-d", "-T0", tempFile) // #nosec G204 -- command is literal "zstd"; tempFile is internal temp path

			r, w := io.Pipe()
			untarCmd.Stdin = r
			decompressCmd.Stdout = w

			err := decompressCmd.Start()
			if err != nil {
				return nil, fmt.Errorf("error starting zstd command: %v", err)
			}

			decompressCmdErr := make(chan error, 1)

			go func() {
				defer w.Close()
				decompressCmdErr <- decompressCmd.Wait()
			}()
			output, err := untarCmd.CombinedOutput()
			r.Close() // Close the reader to signal EOF to the zstd command

			if err != nil {
				decompressCmd.Process.Kill()
				_ = <-decompressCmdErr
				return output, fmt.Errorf("error running tar command: %s, %v", string(output), err)
			}
			if decompressErr := <-decompressCmdErr; decompressErr != nil {
				return output, fmt.Errorf("error running zstd command: %v", decompressErr)
			}
			return output, nil
		} else {
			file, err := os.Open(tempFile)
			if err != nil {
				return nil, fmt.Errorf("error opening temp file: %s, %v", tempFile, err)
			}
			defer file.Close()
			zstReader, err := zstd.NewReader(file)
			if err != nil {
				return nil, fmt.Errorf("error creating zstd reader: %v", err)
			}
			defer zstReader.Close()
			untarCmd.Stdin = zstReader

			return untarCmd.CombinedOutput()
		}
	case compressionGzip:
		args = append(args, "-f", tempFile)
		return exec.Command("tar", args...).CombinedOutput() // #nosec G204 -- command is literal "tar"; tempFile is internal temp path
	default:
		return nil, fmt.Errorf("Unsupported compression format: %v", format)
	}
}

var isGNUTar = sync.OnceValue(func() bool {
	output, err := exec.Command("tar", "--version").Output()
	if err != nil {
		log.Warnf("Could not determine tar version, assuming non-GNU tar: %v", err)
		return false
	}

	return strings.Contains(string(output), "GNU tar")
})

func (a *ShellOutArchiver) findRestorationPath(src string) (string, compression, error) {
	// #nosec
	file, err := os.Open(src)
	if err != nil {
		log.Errorf("error opening %s: %v", src, err)
		return "", "", err
	}

	// #nosec
	defer file.Close()

	reader, format, err := newCompressionReader(file, true)
	if err != nil {
		log.Errorf("error creating decompression reader: %v", err)
		return "", "", err
	}

	tr := tar.NewReader(reader)
	header, err := tr.Next()
	if err == io.EOF {
		log.Warning("No files in archive.")
		_ = reader.Close()
		return "", format, nil
	}

	if err != nil {
		_ = reader.Close()
		return "", format, fmt.Errorf("error reading archive %s: %v", src, err)
	}

	return filepath.FromSlash(header.Name), format, reader.Close()
}
