package main

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"syscall"
	"time"
)

var (
	infoLog  = slog.New(slog.NewTextHandler(os.Stdout, nil))
	errorLog = slog.New(slog.NewTextHandler(os.Stderr, nil))
)

type paths struct {
	agent, control, signingKey string
	fallbacks                  []string
}

func relayPaths(home, run, platform string) paths {
	ssh := filepath.Join(home, ".ssh")
	dir := run
	if dir == "" {
		dir = ssh
	}
	p := paths{agent: filepath.Join(dir, "ssh-auth.sock"), control: filepath.Join(dir, "ssh-agent-relay.control"), signingKey: filepath.Join(ssh, "signing-key.pub")}
	if platform == "darwin" {
		p.fallbacks = []string{filepath.Join(ssh, "openssh-agent.sock")}
	} else if run != "" {
		p.fallbacks = []string{filepath.Join(run, "ssh-tpm-agent"), filepath.Join(run, "yubikey-agent/yubikey-agent.sock")}
	}
	return p
}

func run(args []string) error {
	home, err := os.UserHomeDir()
	if err != nil {
		return err
	}
	p := relayPaths(home, os.Getenv("XDG_RUNTIME_DIR"), runtime.GOOS)
	if len(args) == 1 && args[0] == "serve" {
		syscall.Umask(0077)
		ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
		defer cancel()
		return serve(ctx, p)
	}
	if len(args) >= 1 && args[0] == "register" {
		return register(args[1:], p.control)
	}
	return errors.New("usage: ssh-agent-relay serve | register [options]")
}

func main() {
	if err := run(os.Args[1:]); err != nil {
		errorLog.Error("ssh-agent-relay failed", "error", err)
		os.Exit(1)
	}
}

func listen(path string, migrateAlias bool) (*net.UnixListener, error) {
	info, err := os.Lstat(path)
	if err == nil {
		switch {
		case migrateAlias && info.Mode()&os.ModeSymlink != 0:
			// Replace the old public symlink, never its agent.
		case info.Mode()&os.ModeSocket != 0:
			conn, err := net.DialTimeout("unix", path, time.Second)
			if err == nil {
				conn.Close()
				return nil, fmt.Errorf("socket already in use: %s", path)
			}
			if !errors.Is(err, syscall.ECONNREFUSED) {
				return nil, err
			}
		default:
			return nil, fmt.Errorf("not replacing %s: not a socket", path)
		}
		if err := os.Remove(path); err != nil {
			return nil, err
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	return net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
}

func systemdListener(fd uintptr, path string) (*net.UnixListener, error) {
	f := os.NewFile(fd, path)
	defer f.Close()
	l, err := net.FileListener(f)
	if err != nil {
		return nil, err
	}
	// Never serve the registration protocol on the public agent socket.
	u, ok := l.(*net.UnixListener)
	if !ok || u.Addr().Network() != "unix" || u.Addr().String() != path {
		l.Close()
		return nil, fmt.Errorf("unexpected listener on fd %d: want %s", fd, path)
	}
	return u, nil
}

func serve(ctx context.Context, p paths) error {
	if err := os.MkdirAll(filepath.Dir(p.signingKey), 0700); err != nil {
		return err
	}
	lock, err := os.OpenFile(p.control+".lock", os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return err
	}
	defer lock.Close()
	if err := syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB); err != nil {
		return fmt.Errorf("locking %s: %w", lock.Name(), err)
	}
	// A socket grant alone must not let a sandbox choose the user's signer.
	token := rand.Text()
	if _, err := lock.WriteAt([]byte(token), 0); err != nil {
		return err
	}
	if err := lock.Truncate(int64(len(token))); err != nil {
		return err
	}
	open := func(_ uintptr, path string) (*net.UnixListener, error) {
		return listen(path, path == p.agent)
	}
	if runtime.GOOS == "linux" {
		if os.Getenv("LISTEN_PID") != strconv.Itoa(os.Getpid()) || os.Getenv("LISTEN_FDS") != "2" {
			return errors.New("expected two listeners from ssh-agent-relay.socket")
		}
		open = systemdListener
	}
	control, err := open(4, p.control)
	if err != nil {
		return err
	}
	defer control.Close()
	agent, err := open(3, p.agent)
	if err != nil {
		return err
	}
	defer agent.Close()
	infoLog.Info("listening", "agent", p.agent, "control", p.control)
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	providers := newRegistry(p, token)
	r := newRouter(providers.candidates)
	done := make(chan error, 2)
	go func() { done <- accept(ctx, control, providers.register) }()
	go func() { done <- accept(ctx, agent, r.serve) }()
	go refreshSigningKey(ctx, p.signingKey, providers.changed, r.firstKey)
	select {
	case err := <-done:
		return err
	case <-ctx.Done():
		return nil
	}
}

func accept(ctx context.Context, listener *net.UnixListener, handle func(net.Conn)) error {
	for {
		conn, err := listener.AcceptUnix()
		if err != nil {
			return err
		}
		go func() {
			stop := context.AfterFunc(ctx, func() { conn.Close() })
			defer stop()
			defer conn.Close()
			handle(conn)
		}()
	}
}
