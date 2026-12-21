package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"syscall"
	"time"
)

// register [--owner PID] SOCKET. --owner waits for registration before
// returning, then keeps the lease until that exact process or the relay exits.
func register(args []string, controlPath string) error {
	if _, sandbox := os.LookupEnv("NONO_CAP_FILE"); sandbox {
		return nil
	}
	var owner int
	if len(args) >= 2 && (args[0] == "--owner" || args[0] == "--hold") {
		pid, err := strconv.Atoi(args[1])
		if err != nil || pid <= 1 {
			return errors.New("register: expected a session PID greater than 1")
		}
		if args[0] == "--hold" {
			if len(args) != 2 {
				return errors.New("invalid registration holder arguments")
			}
			// Internal child: the acknowledged control connection is fd 3.
			return holdRegistration(pid, 3, func() error {
				_, err := os.Stdout.Write([]byte{1})
				return err
			})
		}
		owner, args = pid, args[2:]
	}
	if len(args) != 1 || !filepath.IsAbs(args[0]) {
		return errors.New("usage: ssh-agent-relay register [--owner PID] /absolute/provider/socket")
	}
	path := args[0]
	if tuiosProxy(path) || localOnlySocket(path) {
		return nil
	}
	// This lease belongs to the client, not to a future target of its alias.
	path, err := filepath.EvalSymlinks(path)
	if err != nil {
		return err
	}
	info, err := os.Stat(path)
	if err != nil {
		return err
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	managed := relayPaths(home, os.Getenv("XDG_RUNTIME_DIR"), runtime.GOOS)
	for _, s := range append(managed.fallbacks, managed.agent, controlPath) {
		if other, err := os.Stat(s); err == nil && os.SameFile(info, other) {
			return nil
		}
	}

	deadline := time.Now().Add(2 * time.Second)
	dialer := net.Dialer{Deadline: deadline}
	c, err := dialer.Dial("unix", controlPath)
	if runtime.GOOS == "linux" && errors.Is(err, os.ErrNotExist) {
		ctx, cancel := context.WithDeadline(context.Background(), deadline)
		defer cancel()
		if err := exec.CommandContext(ctx, "systemctl", "--user", "start", "ssh-agent-relay.socket").Run(); err != nil {
			return fmt.Errorf("starting ssh-agent-relay.socket: %w", err)
		}
		c, err = dialer.Dial("unix", controlPath)
	}
	if err != nil {
		return err
	}
	defer c.Close()
	if err := c.SetDeadline(deadline); err != nil {
		return err
	}
	if err := sendRegistration(c, controlPath, path); err != nil {
		return err
	}
	if err := readRegistrationAck(c); err != nil {
		return err
	}
	if err := c.SetDeadline(time.Time{}); err != nil {
		return err
	}
	if owner == 0 {
		var b [1]byte
		_, err := c.Read(b[:])
		if errors.Is(err, io.EOF) {
			return nil
		}
		return err
	}
	f, err := c.(*net.UnixConn).File()
	if err != nil {
		return err
	}
	defer f.Close()
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	child := exec.Command(exe, "register", "--hold", strconv.Itoa(owner))
	child.ExtraFiles = []*os.File{f}
	child.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	ready, err := child.StdoutPipe()
	if err != nil {
		return err
	}
	defer ready.Close()
	if err := child.Start(); err != nil {
		return err
	}
	// No terminal descriptors, shell jobs, inherited SSH stdio, or PID file.
	// Don't return until its kernel exit watch is installed.
	if err := readRegistrationAck(ready); err != nil {
		_ = child.Wait()
		return fmt.Errorf("watching session %d: %w", owner, err)
	}
	return child.Process.Release()
}

func readRegistrationAck(r io.Reader) error {
	var ack [1]byte
	if _, err := io.ReadFull(r, ack[:]); err != nil {
		return err
	}
	if ack[0] != 1 {
		return errors.New("invalid registration acknowledgement")
	}
	return nil
}

// TUIOS follows a mutable agent link in its panes. Register the real SSH
// transport instead; the link may move to another client or our own relay.
func tuiosProxy(path string) bool {
	isProxy := func(path string) bool {
		dir := filepath.Dir(path)
		return strings.HasSuffix(path, ".sock") && (filepath.Base(dir) == "tuios" ||
			strings.HasPrefix(filepath.Base(dir), "tuios-") ||
			(os.Getenv("TUIOS_SOCKET") != "" && dir == filepath.Dir(os.Getenv("TUIOS_SOCKET"))))
	}
	if isProxy(path) {
		return true
	}
	real, err := filepath.EvalSymlinks(path)
	return err == nil && isProxy(real)
}

// These login agents are not forwarded providers. Check the resolved path as
// well: TUIOS may point its link at the daemon's own socket on detach.
func localOnlySocket(path string) bool {
	real, err := filepath.EvalSymlinks(path)
	if err != nil {
		return false
	}
	if filepath.Base(real) == "Listeners" && strings.HasPrefix(filepath.Base(filepath.Dir(real)), "com.apple.launchd.") {
		return true
	}
	if dir := os.Getenv("XDG_RUNTIME_DIR"); dir != "" {
		for _, local := range []string{filepath.Join(dir, "ssh-agent"), filepath.Join(dir, "gcr", "ssh")} {
			if real == local || path == local {
				return true
			}
			if resolved, err := filepath.EvalSymlinks(local); err == nil && real == resolved {
				return true
			}
		}
	}
	return false
}
