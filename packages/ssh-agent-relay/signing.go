package main

import (
	"context"
	"os"
	"strings"
	"syscall"
	"time"
)

func refreshSigningKey(ctx context.Context, path string, changed <-chan struct{}, firstKey func() (string, error)) {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	current, _ := os.ReadFile(path)
	last := strings.TrimSuffix(string(current), "\n")
	for {
		key, err := firstKey()
		if ctx.Err() != nil {
			return
		}
		if err == nil && key != "" && key != last {
			if err := writeSigningKey(path, key); err != nil {
				errorLog.Error("failed to update signing key", "path", path, "error", err)
			} else {
				last = key
				infoLog.Info("signing key updated", "path", path)
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-changed:
		case <-ticker.C:
		}
	}
}

func writeSigningKey(path, key string) error {
	// Linux sandbox grants follow the inode. Don't replace it or truncate before writing.
	f, err := os.OpenFile(path, os.O_CREATE|os.O_WRONLY|syscall.O_NOFOLLOW, 0600)
	if err != nil {
		return err
	}
	n, err := f.WriteString(key + "\n")
	if err == nil {
		err = f.Truncate(int64(n))
	}
	closeErr := f.Close()
	if err != nil {
		return err
	}
	return closeErr
}
