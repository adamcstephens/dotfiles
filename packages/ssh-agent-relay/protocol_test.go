package main

import (
	"bytes"
	"encoding/base64"
	"encoding/binary"
	"io"
	"net"
	"os"
	"path/filepath"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

func testPacket(kind byte, body []byte) []byte {
	p := binary.BigEndian.AppendUint32(nil, uint32(1+len(body)))
	return append(append(p, kind), body...)
}

func testString(s []byte) []byte {
	return append(binary.BigEndian.AppendUint32(nil, uint32(len(s))), s...)
}

type testIdentity struct{ blob, label []byte }

func identityPacket(keys ...testIdentity) []byte {
	body := binary.BigEndian.AppendUint32(nil, uint32(len(keys)))
	for _, key := range keys {
		body = append(body, testString(key.blob)...)
		body = append(body, testString(key.label)...)
	}
	return testPacket(12, body)
}

func testEd25519(tag byte) []byte {
	return append(testString([]byte("ssh-ed25519")), testString(bytes.Repeat([]byte{tag}, 32))...)
}

// Use short socket names: Darwin's sockaddr_un can't fit long test names.
func protocolSocket(t *testing.T, handle func(net.Conn)) string {
	t.Helper()
	dir, err := os.MkdirTemp("", "ag")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	path := filepath.Join(dir, "s")
	l, err := net.Listen("unix", path)
	if err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	wg.Add(1)
	go func() {
		defer wg.Done()
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			wg.Add(1)
			go func() {
				defer wg.Done()
				defer c.Close()
				c.SetDeadline(time.Now().Add(3 * time.Second))
				handle(c)
			}()
		}
	}()
	t.Cleanup(func() { l.Close(); wg.Wait() })
	return path
}

func replyWith(handle func([]byte) []byte) func(net.Conn) {
	return func(c net.Conn) {
		for {
			req, err := readAgentFrame(c, 0)
			if err != nil {
				return
			}
			resp := handle(req)
			if resp == nil {
				return
			}
			if _, err := c.Write(resp); err != nil {
				return
			}
		}
	}
}

func relayClient(t *testing.T, r *router) net.Conn {
	t.Helper()
	client, server := net.Pipe()
	done := make(chan struct{})
	go func() { r.serve(server); close(done) }()
	t.Cleanup(func() { client.Close(); <-done })
	client.SetDeadline(time.Now().Add(3 * time.Second))
	return client
}

func assertExchange(t *testing.T, c net.Conn, req, want []byte) {
	t.Helper()
	if _, err := c.Write(req); err != nil {
		t.Fatal(err)
	}
	assertReply(t, c, want)
}

func assertReply(t *testing.T, c net.Conn, want []byte) {
	t.Helper()
	got, err := readAgentFrame(c, 0)
	if err != nil || !bytes.Equal(got, want) {
		t.Fatalf("reply = %x, %v; want %x", got, err, want)
	}
}

func TestRouterSkipsWedgedProviderTemporarily(t *testing.T) {
	var probes atomic.Int32
	var recovered atomic.Bool
	key := testEd25519(7)
	preferred := identityPacket(testIdentity{key, []byte("recovered")})
	wedge := protocolSocket(t, func(c net.Conn) {
		req, err := readAgentFrame(c, 0)
		if err != nil || !bytes.Equal(req, listIdentities) {
			t.Errorf("expected identities probe; got %x, %v", req, err)
			return
		}
		probes.Add(1)
		if recovered.Load() {
			c.Write(preferred)
			return
		}
		// Accept the connection and probe, but give no response.
		if n, _ := io.Copy(io.Discard, c); n != 0 {
			t.Errorf("sent %d original request bytes to wedged provider", n)
		}
	})
	sign := testPacket(13, []byte{0, 1, 2})
	signed := testPacket(14, []byte{3, 4, 0})
	fallback := protocolSocket(t, replyWith(func(req []byte) []byte {
		switch {
		case bytes.Equal(req, listIdentities):
			return identityPacket()
		case bytes.Equal(req, sign):
			return signed
		default:
			t.Errorf("unexpected frame %x", req)
			return nil
		}
	}))
	r := newRouter(func() []string { return []string{wedge, fallback} })
	r.probeTimeout, r.cooldown = 60*time.Millisecond, 150*time.Millisecond
	assertExchange(t, relayClient(t, r), sign, signed)
	recovered.Store(true)
	assertExchange(t, relayClient(t, r), sign, signed)
	if n := probes.Load(); n != 1 {
		t.Fatalf("probes during cooldown = %d", n)
	}
	time.Sleep(r.cooldown)
	assertExchange(t, relayClient(t, r), listIdentities, preferred)
}

func TestRouterDoesNotReplayAfterDispatchTimeout(t *testing.T) {
	sign := testPacket(13, []byte{9, 0, 8, 7})
	var signCount, fallbackCalls atomic.Int32
	first := protocolSocket(t, func(c net.Conn) {
		req, err := readAgentFrame(c, 0)
		if err != nil || !bytes.Equal(req, listIdentities) {
			t.Errorf("missing initial probe: %x, %v", req, err)
			return
		}
		c.Write(identityPacket())
		req, err = readAgentFrame(c, 0)
		if err != nil || !bytes.Equal(req, sign) {
			t.Errorf("missing sign request: %x, %v", req, err)
			return
		}
		signCount.Add(1)
		// A byte every few milliseconds must not restart the approval clock.
		for _, b := range testPacket(14, make([]byte, 160)) {
			if _, err := c.Write([]byte{b}); err != nil {
				return
			}
			time.Sleep(8 * time.Millisecond)
		}
	})
	fallback := protocolSocket(t, replyWith(func(req []byte) []byte {
		fallbackCalls.Add(1)
		if !bytes.Equal(req, listIdentities) {
			t.Errorf("replayed request %x on fallback", req)
		}
		return identityPacket()
	}))
	r := newRouter(func() []string { return []string{first, fallback} })
	r.approvalTimeout = 100 * time.Millisecond
	c := relayClient(t, r)
	start := time.Now()
	assertExchange(t, c, sign, agentFailure)
	if elapsed := time.Since(start); elapsed > time.Second {
		t.Fatalf("trickle extended signing deadline: %s", elapsed)
	}
	if _, err := readAgentFrame(c, 0); err != io.EOF {
		t.Fatalf("connection not closed on timeout: %v", err)
	}
	if signCount.Load() != 1 || fallbackCalls.Load() != 0 {
		t.Fatalf("signs=%d fallback calls=%d", signCount.Load(), fallbackCalls.Load())
	}
	assertExchange(t, relayClient(t, r), listIdentities, identityPacket())
	if n := fallbackCalls.Load(); n != 1 {
		t.Fatalf("fresh connection did not skip timed-out signer: calls=%d", n)
	}
}

func TestRouterPinsSessionBindAndAllowsConcurrentClients(t *testing.T) {
	bind := testPacket(27, append(testString([]byte("session-bind@openssh.com")), 255, 0, 7, 3))
	sign := testPacket(13, []byte("opaque\x00payload"))
	approval := make(chan struct{})
	var allow sync.Once
	release := func() { allow.Do(func() { close(approval) }) }
	defer release()
	pending := make(chan struct{})
	success := testPacket(6, nil)
	signature := testPacket(14, []byte{255, 0, 45})
	keysA := identityPacket()
	a := protocolSocket(t, func(c net.Conn) {
		bound := false // session-bind belongs to this specific connection
		replyWith(func(req []byte) []byte {
			switch {
			case bytes.Equal(req, listIdentities):
				return keysA
			case bytes.Equal(req, bind):
				bound = true
				return success
			case bytes.Equal(req, sign) && bound:
				close(pending)
				<-approval
				return signature
			default:
				t.Errorf("unexpected request on A: %x (bound=%v)", req, bound)
				return nil
			}
		})(c)
	})
	keysB := identityPacket(testIdentity{testEd25519(2), nil})
	drop := testPacket(200, []byte{3, 0, 17}) // unknown extension remains opaque
	b := protocolSocket(t, replyWith(func(req []byte) []byte {
		if bytes.Equal(req, listIdentities) {
			return keysB
		}
		if !bytes.Equal(req, drop) {
			t.Errorf("unexpected request on B: %x", req)
		}
		return nil // provider disconnects with the request in flight
	}))
	var candidates atomic.Value
	candidates.Store([]string{a})
	r := newRouter(func() []string { return candidates.Load().([]string) })
	onA := relayClient(t, r)
	assertExchange(t, onA, bind, success)
	candidates.Store([]string{b}) // registration changed after session-bind
	if _, err := onA.Write(sign); err != nil {
		t.Fatal(err)
	}
	select {
	case <-pending:
	case <-time.After(time.Second):
		t.Fatal("bound signing request was not sent to A")
	}
	onB := relayClient(t, r)
	assertExchange(t, onB, listIdentities, keysB)
	release()
	assertReply(t, onA, signature)
	candidates.Store([]string{a})
	assertExchange(t, onB, drop, agentFailure) // don't reconnect B to A
	assertExchange(t, relayClient(t, r), listIdentities, keysA)
}

func TestRouterBoundsWholeSelection(t *testing.T) {
	var probes atomic.Int32
	var paths []string
	for range 5 {
		paths = append(paths, protocolSocket(t, func(c net.Conn) {
			if _, err := readAgentFrame(c, 0); err == nil {
				probes.Add(1)
				io.Copy(io.Discard, c)
			}
		}))
	}
	r := newRouter(func() []string { return paths })
	r.probeTimeout, r.selectionTimeout = 150*time.Millisecond, 225*time.Millisecond
	start := time.Now()
	assertExchange(t, relayClient(t, r), listIdentities, agentFailure)
	if elapsed := time.Since(start); elapsed > 600*time.Millisecond {
		t.Fatalf("selection exceeded shared deadline: %s", elapsed)
	}
	if n := probes.Load(); n < 1 || n > 2 {
		t.Fatalf("made %d probes despite shared deadline", n)
	}
}

func TestRouterEmptyAgentIsResponsiveAndListingStaysFresh(t *testing.T) {
	var lists atomic.Int32
	updated := identityPacket(testIdentity{testEd25519(4), []byte("new key")})
	first := protocolSocket(t, replyWith(func(req []byte) []byte {
		if !bytes.Equal(req, listIdentities) {
			t.Errorf("unexpected request: %x", req)
		}
		if lists.Add(1) >= 3 {
			return updated
		}
		return identityPacket()
	}))
	second := protocolSocket(t, func(net.Conn) { t.Error("fell back from responsive empty agent") })
	r := newRouter(func() []string { return []string{first, second} })
	r.frameTimeout, r.probeTimeout = 60*time.Millisecond, 100*time.Millisecond
	if key, err := r.firstKey(); err == nil || key != "" {
		t.Fatalf("empty agent yielded %q, %v", key, err)
	}
	c := relayClient(t, r)
	assertExchange(t, c, listIdentities, identityPacket())
	time.Sleep(2 * r.probeTimeout) // past both the probe and client frame deadlines
	assertExchange(t, c, listIdentities, updated)
	if lists.Load() != 3 {
		t.Fatalf("expected one identities query per operation, got %d", lists.Load())
	}
}

func TestRouterRejectsBadOrUnfinishedClientFrames(t *testing.T) {
	var selections atomic.Int32
	r := newRouter(func() []string { selections.Add(1); return nil })
	r.frameTimeout = 60 * time.Millisecond
	for _, header := range [][]byte{{0, 0, 0, 0}, {0, 4, 0, 1}, {0xff, 0xff, 0xff, 0xff}} {
		c := relayClient(t, r)
		if _, err := c.Write(header); err != nil {
			t.Fatal(err)
		}
		if _, err := readAgentFrame(c, 0); err != io.EOF {
			t.Fatalf("invalid header %x: %v", header, err)
		}
	}
	c := relayClient(t, r)
	done := make(chan struct{})
	go func() {
		defer close(done)
		for _, b := range testPacket(13, make([]byte, 160)) {
			if _, err := c.Write([]byte{b}); err != nil {
				return
			}
			time.Sleep(8 * time.Millisecond)
		}
	}()
	start := time.Now()
	if _, err := readAgentFrame(c, 0); err != io.EOF {
		t.Fatalf("trickling client should be closed: %v", err)
	}
	<-done
	if elapsed := time.Since(start); elapsed > time.Second {
		t.Fatalf("trickle extended client deadline: %s", elapsed)
	}
	if n := selections.Load(); n != 0 {
		t.Fatalf("selected upstream %d times without a complete valid client frame", n)
	}
}

func TestRouterFirstKey(t *testing.T) {
	key := testEd25519(0)
	line := "ssh-ed25519 " + base64.StdEncoding.EncodeToString(key)
	for _, tc := range []struct {
		name, label, want string
	}{
		{"with label", "alice on laptop", line + " alice on laptop"},
		{"without label", "", line},
		{"single line", "first\r\nextra key", line + " first"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			list := identityPacket(testIdentity{key, []byte(tc.label)}, testIdentity{testEd25519(2), []byte("unused")})
			path := protocolSocket(t, replyWith(func([]byte) []byte { return list }))
			r := newRouter(func() []string { return []string{path} })
			if got, err := r.firstKey(); err != nil || got != tc.want {
				t.Fatalf("firstKey = %q, %v; want %q", got, err, tc.want)
			}
		})
	}
}

func TestRouterFirstKeyRejectsMalformedIdentities(t *testing.T) {
	for name, packet := range map[string][]byte{
		"wrong message":      agentFailure,
		"short count":        testPacket(12, []byte{0, 0, 0}),
		"impossible count":   testPacket(12, []byte{255, 255, 255, 255}),
		"oversize string":    testPacket(12, []byte{0, 0, 0, 1, 255, 255, 255, 255}),
		"missing comment":    testPacket(12, append([]byte{0, 0, 0, 1}, testString(testEd25519(0))...)),
		"trailing data":      testPacket(12, []byte{0, 0, 0, 0, 17}),
		"bad algorithm size": identityPacket(testIdentity{[]byte{0, 0, 1, 0, 6}, nil}),
		"bad algorithm name": identityPacket(testIdentity{testString([]byte("ssh-ed\n25519")), nil}),
	} {
		t.Run(name, func(t *testing.T) {
			path := protocolSocket(t, replyWith(func([]byte) []byte { return packet }))
			r := newRouter(func() []string { return []string{path} })
			if got, err := r.firstKey(); err == nil || got != "" {
				t.Fatalf("malformed identities yielded %q, %v", got, err)
			}
		})
	}
}
