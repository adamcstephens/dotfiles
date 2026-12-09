package main

import (
	"os"
	"syscall"
)

func holdRegistration(owner, control int, ready func() error) error {
	p, err := os.FindProcess(owner)
	if err != nil {
		return err
	}
	defer p.Release()
	ep, err := syscall.EpollCreate1(syscall.EPOLL_CLOEXEC)
	if err != nil {
		return err
	}
	defer syscall.Close(ep)
	// A pidfd stays attached to this process, even if its PID is reused.
	// Keep its handle through the wait: epoll drops closed descriptors.
	var watchErr error
	err = p.WithHandle(func(pidfd uintptr) {
		for _, fd := range []int{int(pidfd), control} {
			if watchErr = syscall.EpollCtl(ep, syscall.EPOLL_CTL_ADD, fd, &syscall.EpollEvent{Events: syscall.EPOLLIN}); watchErr != nil {
				return
			}
		}
		if watchErr = ready(); watchErr != nil {
			return
		}
		var events [1]syscall.EpollEvent
		for {
			if _, watchErr = syscall.EpollWait(ep, events[:], -1); watchErr != syscall.EINTR {
				return
			}
		}
	})
	if err != nil {
		return err
	}
	return watchErr
}
