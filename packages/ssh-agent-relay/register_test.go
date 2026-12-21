package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strconv"
	"testing"
	"time"
)

// Exercise the real CLI and its re-exec'd fd holder using the test binary.
func TestMain(m *testing.M) {
	if len(os.Args) > 1 && os.Args[1] == "register" {
		main()
		return
	}
	os.Exit(m.Run())
}

func TestRegisterOwner(t *testing.T) {
	dir := shortDir(t)
	t.Setenv("XDG_RUNTIME_DIR", dir)
	p := relayPaths(dir, dir, runtime.GOOS)
	l, err := net.ListenUnix("unix", &net.UnixAddr{Name: p.control, Net: "unix"})
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	provider := filepath.Join(dir, "forwarded")
	socketAt(t, provider)
	alias := filepath.Join(dir, "alias")
	if err := os.Symlink(provider, alias); err != nil {
		t.Fatal(err)
	}
	owner := exec.Command("sh", "-c", "read -r line")
	in, err := owner.StdinPipe()
	if err != nil {
		t.Fatal(err)
	}
	if err := owner.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { in.Close(); owner.Wait() }()
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, exe, "register", "--owner", strconv.Itoa(owner.Process.Pid), alias)
	cmd.WaitDelay = time.Second
	done := make(chan error, 1)
	go func() {
		out, err := cmd.CombinedOutput()
		if len(out) != 0 {
			t.Errorf("registration polluted caller's stream: %q", out)
		}
		done <- err
	}()
	l.SetDeadline(time.Now().Add(3 * time.Second))
	c, err := l.AcceptUnix()
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	// A cold connection is queued before the daemon creates its token.
	if err := os.WriteFile(p.control+".lock", []byte("secret"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Write([]byte{1}); err != nil {
		t.Fatal(err)
	}
	var reg registration
	line, err := bufio.NewReader(c).ReadBytes('\n')
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal(line, &reg); err != nil {
		t.Fatal(err)
	}
	real, err := filepath.EvalSymlinks(provider)
	if err != nil || reg.Path != real || reg.Token != "secret" {
		t.Fatalf("wrong registration: %+v, expected real socket %s", reg, real)
	}
	if _, err := c.Write([]byte{1}); err != nil {
		t.Fatal(err)
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	// The fire-and-forget caller is gone. Only the watched session matters.
	var b [1]byte
	c.SetReadDeadline(time.Now().Add(25 * time.Millisecond))
	if _, err := c.Read(b[:]); !errors.Is(err, os.ErrDeadlineExceeded) {
		t.Fatalf("lease vanished with the registration hook: %v", err)
	}
	in.Close()
	c.SetReadDeadline(time.Now().Add(2 * time.Second))
	if _, err := c.Read(b[:]); !errors.Is(err, io.EOF) {
		t.Fatalf("expected EOF on owner exit, got %v", err)
	}
}

func TestRegisterHolderExitsWithRelay(t *testing.T) {
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	defer w.Close()
	done := make(chan error, 1)
	go func() {
		done <- holdRegistration(os.Getpid(), int(r.Fd()), w.Close)
	}()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("holder outlived the relay")
	}
}

func TestRegisterSkipsManagedSockets(t *testing.T) {
	dir := shortDir(t)
	t.Setenv("XDG_RUNTIME_DIR", dir)
	t.Setenv("HOME", dir)
	p := relayPaths(dir, dir, runtime.GOOS)
	for _, path := range append(p.fallbacks, p.agent, filepath.Join(dir, "ssh-agent"), filepath.Join(dir, "gcr", "ssh"), filepath.Join(dir, "tuios", "agent-test.sock"), filepath.Join(dir, "com.apple.launchd.test", "Listeners")) {
		if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
			t.Fatal(err)
		}
		socketAt(t, path)
		alias := path + ".alias"
		if err := os.Symlink(path, alias); err != nil {
			t.Fatal(err)
		}
		// No control server exists. Dialling it would fail this test.
		if err := register([]string{alias}, p.control); err != nil {
			t.Errorf("registered alias for %s: %v", path, err)
		}
	}
	t.Setenv("NONO_CAP_FILE", "")
	if err := register([]string{filepath.Join(dir, "not-even-a-socket")}, p.control); err != nil {
		t.Errorf("sandbox attempted registration: %v", err)
	}
}
