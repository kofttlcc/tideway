//go:build darwin && cgo

// Derived from github.com/sagernet/sing-tun internal/rawfile_darwin/rawfile.go.
// Copyright (C) 2022 nekohasekai. GPL-3.0-or-later; see ../LICENSE.
package rawfile

import (
 "errors"
 "io"
 "sync"
 "syscall"
 "unsafe"

 "golang.org/x/sys/unix"
 "local.tideway/nativeworker/internal/ownedtun/stopfd"
)

// Borrower must poison its original descriptor if the callback returns EBADF.
// It must never close, duplicate or promote the borrowed integer into a file.
type Borrower interface {WithDescriptor(func(int)error)error}
const SizeofIovec=unsafe.Sizeof(unix.Iovec{})
const MaxIovs=1024
func IovecFromBytes(bs []byte) unix.Iovec {v:=unix.Iovec{Base:&bs[0]};v.SetLen(len(bs));return v}
func bytesFromIovec(v unix.Iovec) []byte{return unsafe.Slice(v.Base,v.Len)}
func AppendIovecFromBytes(v []unix.Iovec,bs []byte,max int) []unix.Iovec {
 if len(bs)==0{return v}
 if len(v)<max{return append(v,IovecFromBytes(bs))}
 v[len(v)-1]=IovecFromBytes(append(bytesFromIovec(v[len(v)-1]),bs...));return v
}
type MsgHdrX struct {Msg unix.Msghdr;DataLen uint32}
const SizeofMsgHdrX=unsafe.Sizeof(MsgHdrX{})

func NonBlockingSendMMsg(owner Borrower,headers []MsgHdrX) (sent int,err error) {
 if len(headers)==0{return 0,nil}
 err=owner.WithDescriptor(func(fd int)error{
  n,_,e:=unix.RawSyscall6(unix.SYS_SENDMSG_X,uintptr(fd),uintptr(unsafe.Pointer(&headers[0])),uintptr(len(headers)),unix.MSG_DONTWAIT,0,0)
  if e!=0{return e}
  sent=int(n);if sent<0 || sent>len(headers){return errors.New("sendmsgXCountUnknown")}
  return nil
 });return
}
func NonBlockingWriteIovec(owner Borrower,vectors []unix.Iovec) error {
 if len(vectors)==0{return nil}
 if len(vectors)>MaxIovs{return unix.EINVAL}
 return owner.WithDescriptor(func(fd int)error{
  var expected uint64
  for _,v:=range vectors {if ^uint64(0)-expected<v.Len{return unix.EINVAL};expected+=v.Len}
  n,_,e:=unix.RawSyscall(unix.SYS_WRITEV,uintptr(fd),uintptr(unsafe.Pointer(&vectors[0])),uintptr(len(vectors)))
  if e!=0{return e};if uint64(n)!=expected{return io.ErrShortWrite};return nil
 })
}
func BlockingReadUntilStopped(poller *Poller,owner Borrower,p []byte,stopped func()bool)(n int,err error){
 if len(p)==0{return 0,nil}
 for {
  if stopped(){return -1,nil}
  err=owner.WithDescriptor(func(fd int)error{var e error;n,e=unix.Read(fd,p);return e})
  if err==nil{return n,nil}
  if errors.Is(err,unix.EINTR){continue}
  if !errors.Is(err,unix.EAGAIN) && !errors.Is(err,unix.EWOULDBLOCK){return 0,err}
  stop,e:=poller.Wait(stopped);if stop{return -1,e};if e!=nil && !errors.Is(e,unix.EINTR){return 0,e}
 }
}
func BlockingWriteUntilStopped(poller *Poller,owner Borrower,p []byte,stopped func()bool)(n int,err error){
 if len(p)==0{return 0,nil}
 for {
  if stopped(){return -1,nil}
  err=owner.WithDescriptor(func(fd int)error{var e error;n,e=unix.Write(fd,p);return e})
  if err==nil{return n,nil}
  if errors.Is(err,unix.EINTR){continue}
  if !errors.Is(err,unix.EAGAIN) && !errors.Is(err,unix.EWOULDBLOCK){return n,err}
  stop,e:=poller.Wait(stopped);if stop{return -1,e};if e!=nil && !errors.Is(e,unix.EINTR){return n,e}
 }
}
func BlockingReadvUntilStopped(poller *Poller,owner Borrower,vectors []unix.Iovec,stopped func()bool)(n int,err error){
 if len(vectors)==0{return 0,nil};if len(vectors)>MaxIovs{return 0,unix.EINVAL}
 for {
  if stopped(){return -1,nil}
  err=owner.WithDescriptor(func(fd int)error{
   v,_,e:=unix.RawSyscall(unix.SYS_READV,uintptr(fd),uintptr(unsafe.Pointer(&vectors[0])),uintptr(len(vectors)))
   if e!=0{return e};n=int(v);return nil
  })
  if err==nil{return n,nil};if errors.Is(err,unix.EINTR){continue}
  if !errors.Is(err,unix.EAGAIN) && !errors.Is(err,unix.EWOULDBLOCK){return 0,err}
  stop,e:=poller.Wait(stopped);if stop{return -1,e};if e!=nil && !errors.Is(e,unix.EINTR){return 0,e}
 }
}
func BlockingRecvMMsgUntilStopped(poller *Poller,owner Borrower,headers []MsgHdrX,stopped func()bool)(n int,err error){
 if len(headers)==0{return 0,nil}
 for {
  if stopped(){return -1,nil}
  err=owner.WithDescriptor(func(fd int)error{
   v,_,e:=unix.RawSyscall6(unix.SYS_RECVMSG_X,uintptr(fd),uintptr(unsafe.Pointer(&headers[0])),uintptr(len(headers)),unix.MSG_DONTWAIT,0,0)
   if e!=0{return e};n=int(v)
   if n<0 || n>len(headers){return errors.New("recvmsgXCountUnknown")};return nil
  })
  if err==nil{return n,nil};if errors.Is(err,unix.EINTR){continue}
  if !errors.Is(err,unix.EAGAIN) && !errors.Is(err,unix.EWOULDBLOCK){return 0,err}
  stop,e:=poller.Wait(stopped);if stop{return -1,e};if e!=nil && !errors.Is(e,unix.EINTR){return 0,e}
 }
}

type Receipt struct {
 Acquired,Unknown,CloseAttempted,Closed bool
 CloseCalls int
 FirstError,CloseError error
}
const pollerWakeIdent uint64 = 1

// kq never escapes this owner. There is no claim that fstat of a kqueue gives
// a unique kernel object. Original allocation + exclusive borrow/close barrier
// is its authority; any EBADF permanently revokes it without a fresh lookup.
type Poller struct {
	mu                   sync.RWMutex
	kq                   int
	stop                 *stopfd.StopFD
	stopHint, targetHint uint64
	direction            int16
	receipt              Receipt
}

func NewPoller(stop *stopfd.StopFD, owner Borrower, write bool) (*Poller, error) {
	p := &Poller{kq: -1, stop: stop, direction: unix.EVFILT_READ}
	if write {
		p.direction = unix.EVFILT_WRITE
	}
	if stop == nil || owner == nil {
		return p, errors.New("pollerOriginalOwnerMissing")
	}
	syscall.ForkLock.RLock()
	kq, err := unix.Kqueue()
	if err == nil {
		p.kq = kq
		p.receipt.Acquired = true
		flags, e := unix.FcntlInt(uintptr(kq), unix.F_GETFD, 0)
		err = e
		if err == nil {
			_, err = unix.FcntlInt(uintptr(kq), unix.F_SETFD, flags|unix.FD_CLOEXEC)
		}
	}
	syscall.ForkLock.RUnlock()
	if err != nil {
		p.record(err)
		return p, err
	}
	err = stop.WithReadDescriptor(func(stopFD int) error {
		return owner.WithDescriptor(func(fd int) error {
			// Registration observes only borrowed original integers. Hints below are
			// event correlation; subsequent TUN I/O reacquires the real owner's barrier.
			p.stopHint = uint64(stopFD)
			p.targetHint = uint64(fd)
			return p.use(func(kq int) error {
				events := []unix.Kevent_t{
					{Ident: p.stopHint, Filter: unix.EVFILT_READ, Flags: unix.EV_ADD | unix.EV_ENABLE},
					{Ident: p.targetHint, Filter: p.direction, Flags: unix.EV_ADD | unix.EV_ENABLE},
					{Ident: pollerWakeIdent, Filter: unix.EVFILT_USER, Flags: unix.EV_ADD | unix.EV_CLEAR},
				}
				_, e := unix.Kevent(kq, events, nil, nil)
				return e
			})
		})
	})
	if err != nil {
		p.record(err)
	}
	return p, err
}

func (p *Poller) record(err error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.recordLocked(err)
}

func (p *Poller) recordLocked(err error) {
	if err == nil {
		return
	}
	if p.receipt.FirstError == nil {
		p.receipt.FirstError = err
	}
	if errors.Is(err, unix.EBADF) {
		p.receipt.Unknown = true
	}
}

func (p *Poller) use(body func(int) error) error {
	p.mu.RLock()
	if !p.receipt.Acquired || p.receipt.CloseAttempted || p.receipt.Unknown {
		err := errors.Join(errors.New("pollerRetiredOrUnknown"), p.receipt.FirstError, p.receipt.CloseError)
		p.mu.RUnlock()
		return err
	}
	kq := p.kq
	err := body(kq)
	p.mu.RUnlock()
	if errors.Is(err, unix.EBADF) {
		p.record(err)
	}
	return err
}

// Wake triggers the EVFILT_USER event to interrupt a blocked Wait immediately
// without polling timers or writing to stopFD.
func (p *Poller) Wake() error {
	if p == nil {
		return nil
	}
	return p.use(func(kq int) error {
		trigger := []unix.Kevent_t{{
			Ident:  pollerWakeIdent,
			Filter: unix.EVFILT_USER,
			Fflags: unix.NOTE_TRIGGER,
		}}
		_, e := unix.Kevent(kq, trigger, nil, nil)
		return e
	})
}

func (p *Poller) Wait(stopped func() bool) (stop bool, err error) {
	if stopped() || p.stop.Stopped() {
		return true, nil
	}
	var events [3]unix.Kevent_t
	var count int
	err = p.use(func(kq int) error {
		// Block indefinitely with nil timeout (0 Hz idle wakeup); stopFD
		// EVFILT_READ and Wake() EVFILT_USER both interrupt Kevent immediately.
		var e error
		count, e = unix.Kevent(kq, nil, events[:], nil)
		return e
	})
	if err != nil {
		return false, err
	}
	var eventError error
	var signaled bool
	for i := 0; i < count; i++ {
		event := events[i]
		if event.Ident == p.stopHint && event.Filter == unix.EVFILT_READ {
			signaled = true
			if event.Flags&unix.EV_ERROR != 0 {
				if event.Data != 0 {
					eventError = errors.Join(eventError, unix.Errno(event.Data))
				} else {
					eventError = errors.Join(eventError, unix.EIO)
				}
			}
			if event.Flags&unix.EV_EOF != 0 {
				eventError = errors.Join(eventError, unix.EPIPE)
			}
		}
		if event.Ident == p.targetHint && event.Filter == p.direction {
			if event.Flags&unix.EV_ERROR != 0 {
				if event.Data != 0 {
					eventError = errors.Join(eventError, unix.Errno(event.Data))
				} else {
					eventError = errors.Join(eventError, unix.ECONNRESET)
				}
			}
			if event.Flags&unix.EV_EOF != 0 {
				eventError = errors.Join(eventError, unix.ECONNRESET)
			}
		}
	}
	// A simultaneous stop event must not erase a real event error from the
	// same original Kevent call.
	return signaled || stopped() || p.stop.Stopped(), eventError
}

func (p *Poller) Close() error {
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.receipt.CloseAttempted || p.receipt.Unknown {
		return errors.Join(p.receipt.FirstError, p.receipt.CloseError)
	}
	if !p.receipt.Acquired {
		return p.receipt.FirstError
	}
	p.receipt.CloseAttempted = true
	p.receipt.CloseCalls = 1
	err := unix.Close(p.kq)
	p.receipt.CloseError = err
	p.receipt.Closed = err == nil
	if err != nil {
		p.receipt.Unknown = true
		p.recordLocked(err)
	}
	return errors.Join(p.receipt.FirstError, err)
}

func (p *Poller) Receipt() Receipt {
	p.mu.RLock()
	defer p.mu.RUnlock()
	return p.receipt
}
