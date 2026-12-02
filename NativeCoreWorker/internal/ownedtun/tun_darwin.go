//go:build darwin && cgo

// Derived from github.com/sagernet/sing-tun tun_darwin.go at
// v0.9.6-0.20260924001923-ddaa4ca25e3b. Copyright (C) 2022 nekohasekai.
// GPL-3.0-or-later; see LICENSE. This private adapter owns packet operations,
// not platform authority. No upstream dependency or public API is modified.
package ownedtun

import (
 "errors"
 "fmt"
 "io"
 "os"
 "sync"

 tun "github.com/sagernet/sing-tun"
 "github.com/sagernet/sing-tun/gtcpip/header"
 "github.com/sagernet/sing/common/buf"
 "golang.org/x/sys/unix"
 "local.tideway/nativeworker/internal/ownedtun/rawfile"
 "local.tideway/nativeworker/internal/ownedtun/stopfd"
)

var _ tun.DarwinTUN=(*NativeTun)(nil)
const PacketOffset=4

// The caller supplies the original granted owner, not Options.FileDescriptor.
// WithDescriptor must poison that original owner on callback EBADF and never
// close, duplicate, reopen or wrap a borrowed integer in os.File.
type DescriptorOwner interface {
 WithDescriptor(func(int)error)error
 CloseDescriptor()error
}
// Hooks are bound to the caller's original typed scope and full Options. Start
// includes the upstream InterfaceMonitor/route/DNS behavior when appropriate;
// EXP_ExternalConfiguration must suppress those owned platform effects there.
// Update receives the whole unfiltered Options value. CloseEffects joins the
// same original effect owners. Hooks must not call this adapter's Close inline.
type Hooks struct {
 Start func()error
 UpdateRouteOptions func(tun.Options)error
 CloseEffects func()error
}

type CloseReceipt struct {
 CloseStarted,OperationsJoined,CloseFinished bool
 EffectsAttempted,DescriptorAttempted bool
 InitError,FirstFailure,SignalError,EffectsError,DescriptorError,PollerError,PipeError error
 ReadPoller,WritePoller *rawfile.Receipt
 Pipes []stopfd.Receipt
}
type NativeTun struct {
 owner DescriptorOwner
 hooks Hooks
 options tun.Options // complete original value; never rebuilt from wire fields
 batchSize int
 sendMsgX bool
 iovecs,iovecsOutput []iovecBuffer
 msgHdrs,msgHdrsOutput []rawfile.MsgHdrX
 writeIovecs []unix.Iovec
 stop *stopfd.StopFD
 readPoller,writePoller *rawfile.Poller
 mu sync.Mutex
 readAccess,writeAccess,effectAccess sync.Mutex
 operations sync.WaitGroup
 stopping chan struct{}
 closeDone chan struct{}
 stopRequested,closing,closed,started bool
 receipt CloseReceipt
}
type iovecBuffer struct {mtu int;buffer *buf.Buffer;iovecs []unix.Iovec}
func newIovecBuffer(mtu int)iovecBuffer{return iovecBuffer{mtu:mtu,iovecs:make([]unix.Iovec,2)}}
func (b *iovecBuffer) nextIovecs()[]unix.Iovec{
 if b.iovecs[0].Len==0{head:=make([]byte,PacketOffset);b.iovecs[0].Base=&head[0];b.iovecs[0].SetLen(PacketOffset)}
 if b.buffer==nil{b.buffer=buf.NewSize(b.mtu);b.iovecs[1]=b.buffer.Iovec(b.buffer.Cap())}
 return b.iovecs
}
func (b *iovecBuffer) nextIovecsOutput(buffer *buf.Buffer)([]unix.Iovec,error){
 if buffer==nil || buffer.Len()<1{return nil,unix.EINVAL}
 switch header.IPVersion(buffer.Bytes()){
 case header.IPv4Version:b.iovecs[0]=packetHeaderVec4
 case header.IPv6Version:b.iovecs[0]=packetHeaderVec6
 default:return nil,unix.EAFNOSUPPORT
 }
 b.iovecs[1]=buffer.Iovec(buffer.Len());return b.iovecs,nil
}
var (
 packetHeader4=[]byte{0,0,0,unix.AF_INET}
 packetHeader6=[]byte{0,0,0,unix.AF_INET6}
 packetHeaderVec4=unix.Iovec{Base:&packetHeader4[0]}
 packetHeaderVec6=unix.Iovec{Base:&packetHeader6[0]}
)
func init(){packetHeaderVec4.SetLen(PacketOffset);packetHeaderVec6.SetLen(PacketOffset)}

// Even a failed constructor returns the same partial object. Its caller must
// retain it and call Close; the first failure and every acquired local FD stay
// attached. Creating/connecting/addressing the TUN belongs to typed tunOpen.
func New(options tun.Options,owner DescriptorOwner,hooks Hooks)(*NativeTun,error){
 t:=&NativeTun{owner:owner,hooks:hooks,options:options,sendMsgX:options.EXP_SendMsgX,stopping:make(chan struct{}),closeDone:make(chan struct{})}
 fail:=func(err error)(*NativeTun,error){t.receipt.InitError=err;return t,err}
 if owner==nil || hooks.Start==nil || hooks.UpdateRouteOptions==nil || hooks.CloseEffects==nil{return fail(errors.New("ownedTunOriginalOwnerOrHooksMissing"))}
 if options.MTU==0 || uint64(options.MTU)>uint64(^uint(0)>>1)-PacketOffset{return fail(errors.New("ownedTunInvalidMTU"))}
 t.batchSize=(512*1024)/int(options.MTU)+1
 var err error
 t.stop,err=stopfd.New();if err!=nil{return fail(err)}
 // Preserve upstream data-plane options. This is not MTU/address/route setup.
 err=owner.WithDescriptor(func(fd int)error{return configure(fd,options.EXP_MultiPendingPackets,t.batchSize)})
 if err!=nil{return fail(err)}
 t.readPoller,err=rawfile.NewPoller(t.stop,owner,false);if err!=nil{return fail(err)}
 // Plain Write keeps os.File's blocking-on-EAGAIN behavior using a separate
 // owned write poller; BatchWrite retains the upstream nonblocking contract.
 t.writePoller,err=rawfile.NewPoller(t.stop,owner,true);if err!=nil{return fail(err)}
 t.iovecs=make([]iovecBuffer,t.batchSize);t.iovecsOutput=make([]iovecBuffer,t.batchSize)
 t.msgHdrs=make([]rawfile.MsgHdrX,t.batchSize);t.msgHdrsOutput=make([]rawfile.MsgHdrX,t.batchSize)
 for i:=range t.batchSize{t.iovecs[i]=newIovecBuffer(int(options.MTU));t.iovecsOutput[i]=newIovecBuffer(int(options.MTU))}
 t.writeIovecs=make([]unix.Iovec,0,16)
 return t,nil
}
func configure(fd int,multiPendingPackets bool,batchSize int)error{
 if err:=unix.SetNonblock(fd,true);err!=nil{return fmt.Errorf("SetNonblock: %w",err)}
 if multiPendingPackets{
  const utunOptMaxPendingPackets=16
  if err:=unix.SetsockoptInt(fd,2,utunOptMaxPendingPackets,batchSize);err!=nil{return fmt.Errorf("UTUN_OPT_MAX_PENDING_PACKETS: %w",err)}
 }
 return nil
}
func (t *NativeTun) stopped()bool{select{case <-t.stopping:return true;default:return false}}
func (t *NativeTun) stopLocked(){if !t.stopRequested{t.stopRequested=true;close(t.stopping)}}
func (t *NativeTun) enter()error{
 t.mu.Lock();defer t.mu.Unlock()
 if t.closing || t.closed || t.stopRequested{return errors.Join(os.ErrClosed,t.receipt.InitError,t.receipt.FirstFailure)}
 if t.receipt.InitError!=nil{return t.receipt.InitError}
 if t.receipt.FirstFailure!=nil{return t.receipt.FirstFailure}
 // Add and the Close gate share one mutex. Wait cannot race a later Add.
 t.operations.Add(1);return nil
}
func (t *NativeTun) failure(err error)error{
 if err==nil{return nil}
 t.mu.Lock();defer t.mu.Unlock()
 if t.closing && errors.Is(err,os.ErrClosed){return err}
 if t.receipt.FirstFailure==nil{t.receipt.FirstFailure=err}
 t.stopLocked();return err
}
func (t *NativeTun) Name()(name string,err error){
 if err=t.enter();err!=nil{return};defer t.operations.Done()
 err=t.owner.WithDescriptor(func(fd int)error{var e error;name,e=unix.GetsockoptString(fd,2,2);return e})
 if err!=nil{err=t.failure(err)};return
}
func (t *NativeTun) Start()error{
 if err:=t.enter();err!=nil{return err};defer t.operations.Done()
 t.effectAccess.Lock();defer t.effectAccess.Unlock()
 if t.stopped(){return os.ErrClosed}
 if t.started{return t.failure(errors.New("ownedTunStartAlreadyAttempted"))}
 t.started=true
 return t.failure(t.hooks.Start())
}
func (t *NativeTun) UpdateRouteOptions(options tun.Options)error{
 if err:=t.enter();err!=nil{return err};defer t.operations.Done()
 t.effectAccess.Lock();defer t.effectAccess.Unlock()
 if t.stopped(){return os.ErrClosed}
 // As upstream, route updates replace the entire Options value; they do not
 // resize the constructor's packet buffers or mutate its socket options.
 t.mu.Lock();t.options=options;t.mu.Unlock()
 return t.failure(t.hooks.UpdateRouteOptions(options))
}
func isTransientPacketIOError(err error)bool{
 return errors.Is(err,unix.EAGAIN) || errors.Is(err,unix.EWOULDBLOCK) || errors.Is(err,unix.EINTR) || errors.Is(err,unix.ENOBUFS) || errors.Is(err,unix.ENOMEM)
}
func (t *NativeTun) packetFailure(err error)error{
 if err==nil || isTransientPacketIOError(err){return err}
 return t.failure(err)
}
func (t *NativeTun) Read(p []byte)(n int,err error){
 return t.readUntil(p,nil)
}
func (t *NativeTun) readUntil(p []byte,stopExtra func()bool)(n int,err error){
 if err=t.enter();err!=nil{return};defer t.operations.Done()
 t.readAccess.Lock();defer t.readAccess.Unlock()
 stopped:=t.stopped
 if stopExtra!=nil{stopped=func()bool{return t.stopped() || stopExtra()}}
 n,err=rawfile.BlockingReadUntilStopped(t.readPoller,t.owner,p,stopped)
 if n<0{n=0;if err==nil{return 0,os.ErrClosed}}
 if err==nil && n==0 && len(p)>0{err=io.EOF}
 if err!=nil{err=t.packetFailure(err)};return
}
func (t *NativeTun) Write(p []byte)(n int,err error){
 if err=t.enter();err!=nil{return};defer t.operations.Done()
 t.writeAccess.Lock();defer t.writeAccess.Unlock()
 n,err=rawfile.BlockingWriteUntilStopped(t.writePoller,t.owner,p,t.stopped)
 if n<0{n=0;if err==nil{return 0,os.ErrClosed}}
 if err==nil && n!=len(p){err=io.ErrShortWrite}
 if err!=nil{err=t.packetFailure(err)};return
}
func (t *NativeTun) wakeReadPoller() {
	if t.readPoller != nil {
		_ = t.readPoller.Wake()
	}
}

func (t *NativeTun) BatchRead() ([]*buf.Buffer, error) {
	return t.batchReadUntil(nil)
}

func (t *NativeTun) batchReadUntil(stopExtra func() bool) ([]*buf.Buffer, error) {
	if err := t.enter(); err != nil {
		return nil, err
	}
	defer t.operations.Done()
	t.readAccess.Lock()
	defer t.readAccess.Unlock()
	stopped := t.stopped
	if stopExtra != nil {
		stopped = func() bool { return t.stopped() || stopExtra() }
	}
	if stopped() {
		return nil, os.ErrClosed
	}
	for i := 0; i < t.batchSize; i++ {
		vectors := t.iovecs[i].nextIovecs()
		// Preserve full zeroing required by older Darwin recvmsg_x kernels.
		t.msgHdrs[i] = rawfile.MsgHdrX{}
		t.msgHdrs[i].Msg.Iov = &vectors[0]
		t.msgHdrs[i].Msg.Iovlen = 2
	}
	n, err := rawfile.BlockingRecvMMsgUntilStopped(t.readPoller, t.owner, t.msgHdrs, stopped)
	if err != nil {
		return nil, t.packetFailure(err)
	}
	if n < 0 {
		return nil, os.ErrClosed
	}
	if n == 0 {
		return nil, nil
	}
	if n > len(t.msgHdrs) {
		return nil, t.failure(errors.New("ownedTunBatchReadCountUnknown"))
	}
	// Validate every result before transferring any buffer ownership to caller.
	for i := 0; i < n; i++ {
		length := int(t.msgHdrs[i].DataLen)
		if length < PacketOffset || length-PacketOffset > t.iovecs[i].buffer.Cap() || t.msgHdrs[i].Msg.Flags&unix.MSG_TRUNC != 0 {
			return nil, t.failure(errors.New("ownedTunTruncatedPacket"))
		}
	}
	buffers := make([]*buf.Buffer, 0, n)
	for i := 0; i < n; i++ {
		buffer := t.iovecs[i].buffer
		t.iovecs[i].buffer = nil
		buffer.Truncate(int(t.msgHdrs[i].DataLen) - PacketOffset)
		buffers = append(buffers, buffer)
	}
	return buffers, nil
}
func (t *NativeTun) BatchWrite(buffers []*buf.Buffer)error{
 if err:=t.enter();err!=nil{return err};defer t.operations.Done()
 t.writeAccess.Lock();defer t.writeAccess.Unlock()
 sendMsgX:=t.sendMsgX // constructor option, as in upstream; route updates do not reconfigure packet I/O
 for len(buffers)>0{
  if t.stopped(){return os.ErrClosed}
  chunk:=buffers;if len(chunk)>t.batchSize{chunk=chunk[:t.batchSize]};buffers=buffers[len(chunk):]
  if err:=t.batchWriteChunk(chunk,sendMsgX);err!=nil{return t.packetFailure(err)}
 }
 return nil
}
func (t *NativeTun) batchWriteChunk(buffers []*buf.Buffer,sendMsgX bool)error{
 for i,buffer:=range buffers{
  vectors,err:=t.iovecsOutput[i].nextIovecsOutput(buffer);if err!=nil{return err}
  if sendMsgX{t.msgHdrsOutput[i]=rawfile.MsgHdrX{};t.msgHdrsOutput[i].Msg.Iov=&vectors[0];t.msgHdrsOutput[i].Msg.Iovlen=2}
 }
 if !sendMsgX{
  for i:=range buffers{if t.stopped(){return os.ErrClosed};if err:=rawfile.NonBlockingWriteIovec(t.owner,t.iovecsOutput[i].iovecs);err!=nil{return err}}
 }else{
  sent:=0
  for sent<len(buffers){
   if t.stopped(){return os.ErrClosed}
   n,err:=rawfile.NonBlockingSendMMsg(t.owner,t.msgHdrsOutput[sent:len(buffers)]);if err!=nil{return err}
   if n==0{return io.ErrNoProgress};sent+=n
  }
 }
 return nil
}
func (t *NativeTun) TXChecksumOffload()bool{return false}

func (t *NativeTun) Close()error{
 t.mu.Lock()
 if t.closing{done:=t.closeDone;t.mu.Unlock();<-done;return t.closeError()}
 t.closing=true;t.receipt.CloseStarted=true;t.stopLocked();t.mu.Unlock()
 var signalError error
 if t.stop!=nil{signalError=t.stop.Stop()}
 t.mu.Lock();t.receipt.SignalError=signalError;t.mu.Unlock()
 // This exact Wait observes all accepted operations returning, including
 // borrowers, hooks and the original blocking readers; no timeout substitutes.
 t.operations.Wait()
 t.mu.Lock();t.receipt.OperationsJoined=true;t.receipt.EffectsAttempted=t.hooks.CloseEffects!=nil;t.mu.Unlock()
 var effectsError,descriptorError,readError,writeError,pipeError error
 if t.hooks.CloseEffects!=nil{effectsError=t.hooks.CloseEffects()}
 t.mu.Lock();t.receipt.EffectsError=effectsError;t.receipt.DescriptorAttempted=t.owner!=nil;t.mu.Unlock()
 if t.owner!=nil{descriptorError=t.owner.CloseDescriptor()}
 if t.readPoller!=nil{readError=t.readPoller.Close()}
 if t.writePoller!=nil{writeError=t.writePoller.Close()}
 if t.stop!=nil{pipeError=t.stop.Close()}
 // Only buffers not already returned to a caller belong to this adapter.
 for i:=range t.iovecs{if t.iovecs[i].buffer!=nil{t.iovecs[i].buffer.Release();t.iovecs[i].buffer=nil}}
 t.mu.Lock()
 t.receipt.DescriptorError=descriptorError;t.receipt.PollerError=errors.Join(readError,writeError);t.receipt.PipeError=pipeError
 t.receipt.CloseFinished=true;t.closed=true;close(t.closeDone);t.mu.Unlock()
 return t.closeError()
}
func (t *NativeTun) closeError()error{
 t.mu.Lock();defer t.mu.Unlock()
 return errors.Join(t.receipt.InitError,t.receipt.FirstFailure,t.receipt.SignalError,t.receipt.EffectsError,t.receipt.DescriptorError,t.receipt.PollerError,t.receipt.PipeError)
}
func (t *NativeTun) Snapshot()CloseReceipt{
 t.mu.Lock();value:=t.receipt;t.mu.Unlock()
 if t.readPoller!=nil{r:=t.readPoller.Receipt();value.ReadPoller=&r}
 if t.writePoller!=nil{r:=t.writePoller.Receipt();value.WritePoller=&r}
 if t.stop!=nil{value.Pipes=t.stop.Receipts()}
 return value
}
