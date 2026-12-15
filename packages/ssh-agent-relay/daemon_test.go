package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"maps"
	"net"
	"os"
	"path/filepath"
	"slices"
	"testing"
	"time"
)

func shortDir(t *testing.T) string {
	t.Helper()
	// macOS limits the whole Unix socket path to 103 bytes.
	dir, err := os.MkdirTemp("/tmp", "sar-")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	return dir
}

func socketAt(t *testing.T, path string) {
	t.Helper()
	l, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
}

func lease(t *testing.T, r *registry, path string, wantAccepted bool) func() {
	t.Helper()
	client, server := net.Pipe()
	done := make(chan struct{})
	go func() {
		r.register(server)
		server.Close()
		close(done)
	}()
	if err := readRegistrationAck(client); err != nil {
		t.Fatal(err)
	}
	request, err := json.Marshal(registration{Token: "test-token", Path: path})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client.Write(request); err != nil {
		t.Fatal(err)
	}
	if _, err := client.Write([]byte{'\n'}); err != nil {
		t.Fatal(err)
	}
	var ack [1]byte
	_, err = io.ReadFull(client, ack[:])
	if (err == nil && ack[0] == 1) != wantAccepted {
		t.Fatalf("registration of %s: ack=%v err=%v", path, ack, err)
	}
	closeLease := func() { client.Close(); <-done }
	t.Cleanup(closeLease)
	return closeLease
}

func TestProviderLogs(t *testing.T) {
	var logs bytes.Buffer
	original := infoLog
	defer func() { infoLog = original }()
	infoLog = slog.New(slog.NewJSONHandler(&logs, nil))

	handle := replyWith(func([]byte) []byte { return identityPacket() })
	socket, fallback := protocolSocket(t, handle), protocolSocket(t, handle)
	providers := newRegistry(paths{fallbacks: []string{fallback}}, "test-token")
	r := newRouter(providers.candidates)
	closeLease := lease(t, providers, socket, true)
	probe := func() {
		t.Helper()
		agent, _, err := r.selectAgent()
		if err != nil {
			t.Fatal(err)
		}
		agent.conn.Close()
	}
	probe()
	probe()
	closeLease()
	probe()
	if err := os.Remove(fallback); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		r.selectAgent()
	}
	events := json.NewDecoder(&logs)
	for _, want := range []map[string]string{
		{"msg": "provider registered", "path": socket},
		{"msg": "provider selected", "path": socket},
		{"msg": "provider disconnected", "path": socket},
		{"msg": "provider changed", "from": socket, "to": fallback},
		{"msg": noProvider.Error(), "previous": fallback},
	} {
		var got map[string]string
		if err := events.Decode(&got); err != nil {
			t.Fatal(err)
		}
		delete(got, "time")
		want["level"] = "INFO"
		if !maps.Equal(got, want) {
			t.Errorf("got %v, want %v", got, want)
		}
	}
	if events.More() {
		t.Error("unexpected extra provider events")
	}
}

func TestConnectionScopedProviders(t *testing.T) {
	dir := shortDir(t)
	p := relayPaths(dir, dir, "linux")
	socketAt(t, p.agent)
	socketAt(t, p.control)
	if err := os.MkdirAll(filepath.Dir(p.fallbacks[1]), 0700); err != nil {
		t.Fatal(err)
	}
	for _, path := range p.fallbacks {
		socketAt(t, path)
	}
	r := newRegistry(p, "test-token")
	a, b := filepath.Join(dir, "a"), filepath.Join(dir, "b")
	socketAt(t, a)
	socketAt(t, b)
	want := func(forwarded ...string) {
		t.Helper()
		expected := append(forwarded, p.fallbacks...)
		if got := r.candidates(); !slices.Equal(got, expected) {
			t.Fatalf("got %v, want %v", got, expected)
		}
	}
	closeA := lease(t, r, a, true)
	closeB := lease(t, r, b, true)
	want(b, a)
	closeA()
	want(b)
	closeA = lease(t, r, a, true)
	want(a, b)
	closeA()
	want(b)
	secondB := lease(t, r, b, true)
	closeB()
	want(b)
	secondB()
	want()

	link := filepath.Join(dir, "session-agent")
	if err := os.Symlink(a, link); err != nil {
		t.Fatal(err)
	}
	lease(t, r, link, true)
	want(link)
	if err := os.Remove(link); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(p.agent, link); err != nil {
		t.Fatal(err)
	}
	want()
	for _, path := range []string{p.agent, link, p.control, p.fallbacks[0], "relative", filepath.Join(dir, "gone")} {
		lease(t, r, path, false)
	}
	lease(t, newRegistry(p, "some-other-token"), a, false)
}

func TestSocketCutover(t *testing.T) {
	dir := shortDir(t)
	p := relayPaths(dir, "", "darwin")
	if err := os.Mkdir(filepath.Dir(p.agent), 0700); err != nil {
		t.Fatal(err)
	}
	target := p.fallbacks[0]
	socketAt(t, target)
	if err := os.Symlink(target, p.agent); err != nil {
		t.Fatal(err)
	}
	l, err := listen(p.agent, true)
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	info, err := os.Lstat(p.agent)
	if err != nil || info.Mode()&os.ModeSocket == 0 {
		t.Fatalf("expected a real socket: %v, %v", info, err)
	}
	if other, err := listen(p.agent, true); err == nil {
		other.Close()
		t.Fatal("replaced a live socket")
	}
	if _, err := os.Stat(target); err != nil {
		t.Fatalf("migration touched the original provider: %v", err)
	}
	l.SetUnlinkOnClose(false)
	l.Close()
	restarted, err := listen(p.agent, true)
	if err != nil {
		t.Fatalf("reclaim dead socket: %v", err)
	}
	restarted.Close()
	if err := os.WriteFile(p.agent, []byte("unrelated"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := listen(p.agent, true); err == nil {
		t.Fatal("replaced unrelated file")
	}
}

func TestSigningKeyRefresh(t *testing.T) {
	path := filepath.Join(t.TempDir(), "signing-key.pub")
	if err := os.WriteFile(path, []byte("ssh-ed25519 previous-key longer comment\n"), 0600); err != nil {
		t.Fatal(err)
	}
	granted, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	changed := make(chan struct{})
	type reply struct {
		key string
		err error
	}
	result := make(chan reply)
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		refreshSigningKey(ctx, path, changed, func() (string, error) {
			select {
			case v := <-result:
				return v.key, v.err
			case <-ctx.Done():
				return "", ctx.Err()
			}
		})
		close(done)
	}()
	defer func() { cancel(); <-done }()
	for _, v := range []struct {
		answer reply
		want   string
	}{
		{reply{"ssh-ed25519 key-a", nil}, "ssh-ed25519 key-a\n"},
		{reply{"", nil}, "ssh-ed25519 key-a\n"},
		{reply{"", errors.New("unreachable")}, "ssh-ed25519 key-a\n"},
		{reply{"ssh-ed25519 key-b", nil}, "ssh-ed25519 key-b\n"},
	} {
		result <- v.answer
		select {
		case changed <- struct{}{}:
		case <-time.After(time.Second):
			t.Fatal("refresh did not finish")
		}
		got, err := os.ReadFile(path)
		if err != nil || string(got) != v.want {
			t.Fatalf("got %q, %v; want %q", got, err, v.want)
		}
	}
	current, err := os.Stat(path)
	if err != nil || !os.SameFile(granted, current) {
		t.Fatal("updating the signing key invalidated its sandbox file grant")
	}
}
