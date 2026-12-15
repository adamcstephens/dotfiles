package main

import (
	"bufio"
	"crypto/subtle"
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"time"
)

type provider struct{ path string }

type registration struct {
	Token string `json:"token"`
	Path  string `json:"path"`
}

func sendRegistration(c net.Conn, controlPath, providerPath string) error {
	// A socket-activated connection can precede creation of this daemon's token.
	if err := readRegistrationAck(c); err != nil {
		return err
	}
	token, err := os.ReadFile(controlPath + ".lock")
	if err != nil {
		return err
	}
	return json.NewEncoder(c).Encode(registration{Token: string(token), Path: providerPath})
}

type registry struct {
	paths   paths
	token   string
	mu      sync.Mutex
	live    []*provider
	changed chan struct{}
}

func newRegistry(p paths, token string) *registry {
	return &registry{paths: p, token: token, changed: make(chan struct{}, 1)}
}

func (r *registry) notify() {
	select {
	case r.changed <- struct{}{}:
	default:
	}
}

func (r *registry) register(c net.Conn) {
	var req registration
	c.SetDeadline(time.Now().Add(time.Second))
	if _, err := c.Write([]byte{1}); err != nil {
		return
	}
	line, err := bufio.NewReaderSize(c, 4096).ReadSlice('\n')
	if err != nil || json.Unmarshal(line, &req) != nil ||
		subtle.ConstantTimeCompare([]byte(req.Token), []byte(r.token)) != 1 ||
		!filepath.IsAbs(req.Path) || !r.usable(req.Path, true) {
		return
	}
	p := &provider{req.Path}
	r.mu.Lock()
	r.live = append(r.live, p)
	infoLog.Info("provider registered", "path", p.path)
	r.mu.Unlock()
	r.notify()
	defer func() {
		r.mu.Lock()
		i := slices.Index(r.live, p)
		r.live = slices.Delete(r.live, i, i+1)
		infoLog.Info("provider disconnected", "path", p.path)
		r.mu.Unlock()
		r.notify()
	}()
	if _, err := c.Write([]byte{1}); err != nil {
		return
	}
	c.SetDeadline(time.Time{})
	var b [1]byte
	c.Read(b[:])
}

func (r *registry) usable(path string, registered bool) bool {
	info, err := os.Stat(path)
	if err != nil || info.Mode()&os.ModeSocket == 0 {
		return false
	}
	for _, own := range []string{r.paths.agent, r.paths.control} {
		if same, err := os.Stat(own); err == nil && os.SameFile(info, same) {
			return false
		}
	}
	if registered {
		if localOnlySocket(path) {
			return false
		}
		for _, fallback := range r.paths.fallbacks {
			if same, err := os.Stat(fallback); err == nil && os.SameFile(info, same) {
				return false
			}
		}
	}
	return true
}

func (r *registry) candidates() []string {
	r.mu.Lock()
	paths := make([]string, 0, len(r.live)+len(r.paths.fallbacks))
	for _, p := range slices.Backward(r.live) {
		if !slices.Contains(paths, p.path) {
			paths = append(paths, p.path)
		}
	}
	r.mu.Unlock()
	// A TUIOS session link can change target after registration.
	paths = slices.DeleteFunc(paths, func(p string) bool { return !r.usable(p, true) })
	for _, path := range r.paths.fallbacks {
		if r.usable(path, false) {
			paths = append(paths, path)
		}
	}
	return paths
}
