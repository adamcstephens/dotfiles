package main

import "syscall"

func holdRegistration(owner, control int, ready func() error) error {
	kq, err := syscall.Kqueue()
	if err != nil {
		return err
	}
	defer syscall.Close(kq)
	changes := []syscall.Kevent_t{
		{Ident: uint64(owner), Filter: syscall.EVFILT_PROC, Flags: syscall.EV_ADD, Fflags: syscall.NOTE_EXIT},
		{Ident: uint64(control), Filter: syscall.EVFILT_READ, Flags: syscall.EV_ADD},
	}
	if _, err := syscall.Kevent(kq, changes, nil, nil); err != nil {
		return err
	}
	if err := ready(); err != nil {
		return err
	}
	var events [1]syscall.Kevent_t
	for {
		_, err := syscall.Kevent(kq, nil, events[:], nil)
		if err != syscall.EINTR {
			return err
		}
	}
}
