//go:build darwin && cgo

// Derived from github.com/sagernet/sing-tun internal/stopfd_darwin/stopfd.go.
// Copyright (C) 2022 nekohasekai. GPL-3.0-or-later; see ../LICENSE.
package stopfd

import (
 "errors"
 "fmt"
 "sync"
 "syscall"

 "golang.org/x/sys/unix"
 "local.tideway/nativeworker/internal/parent"
)

// Receipt records original pipe ownership. It never treats an integer lookup
// after EBADF/close as a replacement for the original descriptor.
type Receipt struct {
 Side string
 Acquired, Captured, Unknown, CloseAttempted, Closed bool
 Identity parent.ResourceIdentity
 CloseCalls int
 FirstError, CloseError error
}
type pipeOwner struct {
 mu sync.Mutex
 fd int
 state Receipt
}
func reserve(fd int, side string) *pipeOwner {
 return &pipeOwner{fd:fd,state:Receipt{Side:side,Acquired:true}}
}
func (o *pipeOwner) poison(err error) error {
 o.state.Unknown=true
 if o.state.FirstError==nil {o.state.FirstError=err}
 return o.state.FirstError
}
func (o *pipeOwner) acquire() error {
 o.mu.Lock();defer o.mu.Unlock()
 if o.state.Captured || o.state.Unknown || o.state.CloseAttempted {return errors.New("stopPipeAcquisitionConsumed")}
 identity,err:=parent.ObserveResource(o.fd)
 if err!=nil {return o.poison(err)}
 if identity.Mode!=unix.S_IFIFO || identity.Object==0 {return o.poison(errors.New("stopPipeIdentityUnknown"))}
 o.state.Identity=identity;o.state.Captured=true
 flags,err:=unix.FcntlInt(uintptr(o.fd),unix.F_GETFD,0)
 if err!=nil {if errors.Is(err,unix.EBADF){o.poison(err)};return err}
 if _,err=unix.FcntlInt(uintptr(o.fd),unix.F_SETFD,flags|unix.FD_CLOEXEC);err!=nil {if errors.Is(err,unix.EBADF){o.poison(err)};return err}
 if err=unix.SetNonblock(o.fd,true);err!=nil {if errors.Is(err,unix.EBADF){o.poison(err)};return err}
 if o.state.Side=="write" {
  // Public Darwin sys/fcntl.h F_SETNOSIGPIPE: an unexpected missing reader
  // must become the original EPIPE receipt, not a process-wide signal.
  const fSetNoSigPipe=73
  if _,err=unix.FcntlInt(uintptr(o.fd),fSetNoSigPipe,1);err!=nil {if errors.Is(err,unix.EBADF){o.poison(err)};return err}
 }
 return nil
}
func (o *pipeOwner) validate() error {
 if o.state.Unknown || o.state.CloseAttempted || !o.state.Captured {return errors.Join(errors.New("stopPipeRetiredOrUnknown"),o.state.FirstError,o.state.CloseError)}
 actual,err:=parent.ObserveResource(o.fd)
 if err!=nil{return o.poison(err)}
 if actual!=o.state.Identity{return o.poison(errors.New("stopPipeIdentityChanged"))}
 return nil
}
func (o *pipeOwner) use(body func(int)error) error {
 o.mu.Lock();defer o.mu.Unlock()
 if err:=o.validate();err!=nil{return err}
 err:=body(o.fd)
 if errors.Is(err,unix.EBADF){o.poison(err)}
 return err
}
func (o *pipeOwner) close() error {
 o.mu.Lock();defer o.mu.Unlock()
 if o.state.CloseAttempted{return errors.Join(o.state.FirstError,o.state.CloseError)}
 if err:=o.validate();err!=nil{return err}
 // Revoke before the first syscall, including close(EINTR). Never retry it.
 o.state.CloseAttempted=true;o.state.CloseCalls=1
 err:=unix.Close(o.fd);o.state.CloseError=err;o.state.Closed=err==nil
 if err!=nil{o.poison(err)}
 return errors.Join(o.state.FirstError,err)
}
func (o *pipeOwner) receipt() Receipt {o.mu.Lock();defer o.mu.Unlock();return o.state}

// New always returns the partial owner when a pipe has been acquired. No
// constructor closes a descriptor behind its caller or panics via common.Must1.
type StopFD struct {
 mu sync.Mutex
 read,write *pipeOwner
 stopped,signalAttempted bool
 signalError,acquisitionError error
}
func New() (*StopFD,error) {
 sf:=&StopFD{}
 // Cooperate with Go exec's fork barrier while installing CLOEXEC.
 syscall.ForkLock.RLock();defer syscall.ForkLock.RUnlock()
 fds:=[]int{-1,-1}
 if err:=unix.Pipe(fds);err!=nil{sf.acquisitionError=fmt.Errorf("stop pipe: %w",err);return sf,sf.acquisitionError}
 // Both original responsibilities exist before either observation can fail.
 sf.read=reserve(fds[0],"read");sf.write=reserve(fds[1],"write")
 first:=sf.read.acquire()
 second:=sf.write.acquire()
 sf.acquisitionError=errors.Join(first,second)
 return sf,sf.acquisitionError
}
func (sf *StopFD) WithReadDescriptor(body func(int)error) error {
 if sf==nil || sf.read==nil{return errors.New("stopPipeReadUnavailable")}
 return sf.read.use(body)
}
func (sf *StopFD) Stopped() bool {sf.mu.Lock();defer sf.mu.Unlock();return sf.stopped}
func (sf *StopFD) Stop() error {
 sf.mu.Lock();defer sf.mu.Unlock()
 sf.stopped=true
 if sf.signalAttempted{return sf.signalError}
 sf.signalAttempted=true
 if sf.write==nil{return sf.acquisitionError}
 sf.signalError=sf.write.use(func(fd int)error{
  n,err:=unix.Write(fd,[]byte{1})
  if err!=nil{return err}
  if n!=1{return fmt.Errorf("stop pipe signal short write: got %d, expected 1",n)}
  return nil
 })
 return sf.signalError
}
func (sf *StopFD) Close() error {
 // The adapter must have joined all its original operations first. Read end
 // and write end are each attempted once even when the other's close fails.
 var a,b error
 if sf.read!=nil{a=sf.read.close()}
 if sf.write!=nil{b=sf.write.close()}
 sf.mu.Lock();defer sf.mu.Unlock()
 return errors.Join(sf.acquisitionError,sf.signalError,a,b)
}
func (sf *StopFD) Receipts() []Receipt {
 var values []Receipt
 if sf.read!=nil{values=append(values,sf.read.receipt())}
 if sf.write!=nil{values=append(values,sf.write.receipt())}
 return values
}
