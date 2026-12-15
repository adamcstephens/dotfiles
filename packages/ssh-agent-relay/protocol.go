package main

import (
	"bytes"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"sync"
	"time"
)

// OpenSSH's AGENT_MAX_LEN bounds the body, excluding the uint32 length.
const maxAgentMessage = 256 << 10

var (
	listIdentities = []byte{0, 0, 0, 1, 11} // SSH_AGENTC_REQUEST_IDENTITIES
	agentFailure   = []byte{0, 0, 0, 1, 5}  // SSH_AGENT_FAILURE
	badFrame       = errors.New("invalid SSH agent frame length")
	noProvider     = errors.New("no responsive SSH agent")
)

type router struct {
	candidates func() []string

	probeTimeout, selectionTimeout time.Duration
	frameTimeout, approvalTimeout  time.Duration
	cooldown                       time.Duration

	mu            sync.Mutex
	retryAt       map[string]time.Time
	lastSelection string
}

func newRouter(candidates func() []string) *router {
	return &router{
		candidates:       candidates,
		probeTimeout:     500 * time.Millisecond,
		selectionTimeout: 2 * time.Second,
		frameTimeout:     5 * time.Second,
		approvalTimeout:  60 * time.Second,
		cooldown:         5 * time.Second,
		retryAt:          make(map[string]time.Time),
	}
}

// Read one whole wire frame including its header. For clients the deadline
// starts on the first byte, not while an otherwise healthy session is idle.
// Upstream reads instead inherit the absolute deadline for the exchange.
func readAgentFrame(c net.Conn, clientFrameTimeout time.Duration) ([]byte, error) {
	var header [4]byte
	rest := header[:]
	if clientFrameTimeout > 0 {
		if err := c.SetReadDeadline(time.Time{}); err != nil {
			return nil, err
		}
		if _, err := io.ReadFull(c, rest[:1]); err != nil {
			return nil, err
		}
		if err := c.SetReadDeadline(time.Now().Add(clientFrameTimeout)); err != nil {
			return nil, err
		}
		rest = rest[1:]
	}
	if _, err := io.ReadFull(c, rest); err != nil {
		return nil, err
	}
	n := binary.BigEndian.Uint32(header[:])
	if n == 0 || n > maxAgentMessage {
		return nil, badFrame
	}
	frame := make([]byte, 4+int(n))
	copy(frame, header[:])
	_, err := io.ReadFull(c, frame[4:])
	return frame, err
}

func exchange(c net.Conn, request []byte, deadline time.Time) ([]byte, error) {
	if err := c.SetDeadline(deadline); err != nil {
		return nil, err
	}
	if _, err := c.Write(request); err != nil {
		return nil, err
	}
	return readAgentFrame(c, 0)
}

func (r *router) coolingDown(path string, now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	return now.Before(r.retryAt[path])
}

func (r *router) backOff(path string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	now := time.Now()
	// Forwarded socket names come and go. Don't retain stale failures forever.
	for p, deadline := range r.retryAt {
		if !deadline.After(now) {
			delete(r.retryAt, p)
		}
	}
	r.retryAt[path] = now.Add(r.cooldown)
}

func (r *router) logSelection(path string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if path == r.lastSelection {
		return
	}
	if path == "" {
		infoLog.Printf("%v (previously %q)", noProvider, r.lastSelection)
	} else if r.lastSelection == "" {
		infoLog.Printf("selected provider %q", path)
	} else {
		infoLog.Printf("selected provider %q (previously %q)", path, r.lastSelection)
	}
	r.lastSelection = path
}

type selectedAgent struct {
	path string
	conn net.Conn
}

type identityList struct {
	frame                []byte
	firstKey, firstLabel []byte
}

// Probe on the connection we will actually use. Only the identities probe may
// be retried against another agent; no client operation has been sent yet.
func (r *router) selectAgent() (selectedAgent, identityList, error) {
	deadline := time.Now().Add(r.selectionTimeout)
	for _, path := range r.candidates() {
		now := time.Now()
		if !now.Before(deadline) {
			break
		}
		if r.coolingDown(path, now) {
			continue
		}
		until := now.Add(r.probeTimeout)
		if deadline.Before(until) {
			until = deadline
		}
		dialer := net.Dialer{Deadline: until}
		conn, err := dialer.Dial("unix", path)
		if err == nil {
			frame, err := exchange(conn, listIdentities, until)
			if err == nil {
				if list, ok := decodeIdentities(frame); ok {
					r.logSelection(path)
					return selectedAgent{path, conn}, list, nil
				}
			}
			conn.Close()
		}
		r.backOff(path)
	}
	r.logSelection("")
	return selectedAgent{}, identityList{}, noProvider
}

func (r *router) reply(client net.Conn, frame []byte) error {
	if err := client.SetWriteDeadline(time.Now().Add(r.frameTimeout)); err != nil {
		return err
	}
	_, err := client.Write(frame)
	return err
}

func (r *router) serve(client net.Conn) {
	defer client.Close()
	request, err := readAgentFrame(client, r.frameTimeout)
	if err != nil {
		return
	}
	agent, list, err := r.selectAgent()
	if err != nil {
		r.reply(client, agentFailure)
		return
	}
	defer agent.conn.Close()

	// Coalesce a first identities request with the probe. Never cache it for
	// subsequent requests: keys and session-bind constraints can change.
	for {
		response := list.frame
		listing := bytes.Equal(request, listIdentities)
		if !listing || response == nil {
			timeout := r.approvalTimeout
			if listing {
				timeout = r.probeTimeout
			}
			response, err = exchange(agent.conn, request, time.Now().Add(timeout))
			if err != nil {
				var netErr net.Error
				if errors.As(err, &netErr) && netErr.Timeout() {
					r.backOff(agent.path)
				}
				r.reply(client, agentFailure)
				return // possibly dispatched; never replay, even after EOF
			}
		}
		list = identityList{}
		if r.reply(client, response) != nil {
			return
		}
		request, err = readAgentFrame(client, r.frameTimeout)
		if err != nil {
			return
		}
	}
}

// SSH strings are length-prefixed octets, not NUL-terminated text.
func sshString(src []byte) (value, rest []byte, ok bool) {
	if len(src) < 4 {
		return nil, nil, false
	}
	n := binary.BigEndian.Uint32(src[:4])
	src = src[4:]
	if uint64(n) > uint64(len(src)) {
		return nil, nil, false
	}
	return src[:n], src[n:], true
}

func decodeIdentities(frame []byte) (identityList, bool) {
	if len(frame) < 9 || frame[4] != 12 { // SSH_AGENT_IDENTITIES_ANSWER
		return identityList{}, false
	}
	count := binary.BigEndian.Uint32(frame[5:9])
	data := frame[9:]
	list := identityList{frame: frame}
	for i := uint32(0); i < count; i++ {
		key, tail, ok := sshString(data)
		if !ok || len(key) == 0 {
			return identityList{}, false
		}
		label, tail, ok := sshString(tail)
		if !ok {
			return identityList{}, false
		}
		if i == 0 {
			list.firstKey, list.firstLabel = key, label
		}
		data = tail
	}
	return list, len(data) == 0
}

func (r *router) firstKey() (string, error) {
	agent, list, err := r.selectAgent()
	if err != nil {
		return "", err
	}
	agent.conn.Close()
	if len(list.firstKey) == 0 {
		return "", errors.New("selected SSH agent has no keys")
	}
	alg, _, ok := sshString(list.firstKey)
	if !ok || len(alg) == 0 {
		return "", errors.New("missing SSH key algorithm")
	}
	for _, b := range alg {
		if b <= ' ' || b >= 0x7f || b == ',' {
			return "", errors.New("invalid SSH key algorithm")
		}
	}
	// Keep the key file a single public-key line, even for unusual labels.
	label := list.firstLabel
	if i := bytes.IndexAny(label, "\r\n\x00"); i >= 0 {
		label = label[:i]
	}
	sep := ""
	if len(label) > 0 {
		sep = " "
	}
	return string(alg) + " " + base64.StdEncoding.EncodeToString(list.firstKey) + sep + string(label), nil
}
