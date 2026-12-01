package tor

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"time"

	"github.com/cretz/bine/control"
	"github.com/cretz/bine/process"
)

// ManagedTor retains the original acquisitions even when startup or Close fails.
// It is deliberately separate from the legacy Tor API. Directories are retained.
type ManagedTor struct {
	mu sync.Mutex
	ctx context.Context
	cancel context.CancelFunc
	startDone chan struct{}
	closeOnce sync.Once
	closeDone chan struct{}
	closing bool
	ops sync.WaitGroup
	firstError error
	cleanupError error
	dataDir string
	dir *managedDirectory
	files []*managedFile
	process process.Process
	processStarted bool
	processUnknown bool
	waitDone chan struct{}
	waitError error
	controller *control.ManagedConn
	controlCloseOnce sync.Once
	controlDone chan struct{}
	allowHalt bool
	haltDone chan struct{}
	haltAcknowledged bool
	controlReceipt control.ManagedCloseReceipt
}

// DataDirRetained records that preparation succeeded and this owner never
// deleted the directory. It is not a fresh existence check or whole-client proof.
type ManagedCloseReceipt struct {
	ProcessStarted, ProcessJoined, ControlJoined, FilesClosed, DataDirRetained bool
	ProcessWaitError error
	Control control.ManagedCloseReceipt
	Files []ManagedFileReceipt
	FirstError, CleanupError error
}

type ManagedFileReceipt struct {
	Role, Path string
	CloseAttempted, CloseReturned bool
	FirstError, CleanupError error
}

type managedFile struct {
	mu sync.Mutex
	closer io.Closer
	once sync.Once
	done chan struct{}
	receipt ManagedFileReceipt
}

func (f *managedFile) fail(err error) {
	f.mu.Lock()
	if f.receipt.FirstError == nil { f.receipt.FirstError = err }
	f.mu.Unlock()
}

func (f *managedFile) beginClose() {
	f.once.Do(func() {
		f.mu.Lock()
		f.receipt.CloseAttempted = true
		f.mu.Unlock()
		go func() {
			err := f.closer.Close()
			f.mu.Lock()
			f.receipt.CleanupError = err
			f.receipt.CloseReturned = true
			f.mu.Unlock()
			close(f.done)
		}()
	})
}

func (f *managedFile) finish(ctx context.Context) error {
	f.beginClose()
	select {
	case <-f.done:
		f.mu.Lock()
		defer f.mu.Unlock()
		return f.receipt.CleanupError
	case <-ctx.Done(): return ctx.Err()
	}
}

func (t *ManagedTor) ownFile(role, path string, closer io.Closer) *managedFile {
	f := &managedFile{closer: closer, done: make(chan struct{}), receipt: ManagedFileReceipt{Role: role, Path: path}}
	t.mu.Lock()
	t.files = append(t.files, f)
	closing := t.closing
	t.mu.Unlock()
	if closing && role != "data-directory" { f.beginClose() }
	return f
}

func (t *ManagedTor) fail(err error) {
	if err == nil { return }
	t.mu.Lock()
	if t.firstError == nil { t.firstError = err }
	t.mu.Unlock()
}

func managedContext(ctx context.Context) context.Context {
	if ctx == nil { return context.Background() }
	return ctx
}

// StartManaged returns its owner on every partial failure. The caller must retain
// it and call Close even when err is nonnil. Cancellation is not a join receipt.
func StartManaged(ctx context.Context, conf *StartConf) (*ManagedTor, error) {
	ctx = managedContext(ctx)
	copyConf := StartConf{}
	if conf != nil { copyConf = *conf; copyConf.ExtraArgs = append([]string(nil), conf.ExtraArgs...) }
	ownedCtx, cancel := context.WithCancel(ctx)
	t := &ManagedTor{ctx: ownedCtx, cancel: cancel, startDone: make(chan struct{}), closeDone: make(chan struct{}), controlDone: make(chan struct{}), haltDone: make(chan struct{})}
	go func() {
		t.fail(t.start(&copyConf))
		close(t.startDone)
	}()
	select {
	case <-t.startDone:
		t.mu.Lock(); err := t.firstError; t.mu.Unlock()
		return t, err
	case <-ctx.Done():
		t.fail(ctx.Err())
		return t, ctx.Err()
	}
}

func (t *ManagedTor) start(conf *StartConf) error {
	if err := managedPlatform(); err != nil { return err }
	if err := t.ctx.Err(); err != nil { return err }
	// Arbitrary debug writers can block or expose command arguments. This branch
	// refuses that option explicitly rather than silently changing its semantics.
	if conf.DebugWriter != nil { return errors.New("managed Tor does not support DebugWriter") }
	dataDir := conf.DataDir
	var err error
	if dataDir == "" {
		base := conf.TempDataDirBase
		if base == "" { base = "." }
		base, err = filepath.Abs(base)
		if err != nil { return err }
		dataDir, err = os.MkdirTemp(base, "data-dir-")
	} else { err = os.MkdirAll(dataDir, 0700) }
	if err != nil { return err }
	t.mu.Lock(); t.dataDir = dataDir; t.mu.Unlock()
	dir, err := t.openDirectory(dataDir)
	if dir != nil { t.mu.Lock(); t.dir = dir; t.mu.Unlock() }
	if err != nil { return err }
	if err = t.ctx.Err(); err != nil { return err }
	args := []string{"--DataDirectory", dataDir}
	if !conf.DisableCookieAuth { args = append(args, "--CookieAuthentication", "1") }
	if !conf.EnableNetwork { args = append(args, "--DisableNetwork", "1") }
	if !conf.NoHush { args = append(args, "--hush") }
	if !conf.NoAutoSocksPort { args = append(args, "--SocksPort", "auto") }
	if conf.GeoIPFileReader != nil {
		for _, v6 := range []bool{false, true} {
			if err = t.ctx.Err(); err != nil { return err }
			name, option := "geoip", "--GeoIPFile"
			if v6 { name, option = "geoip6", "--GeoIPv6File" }
			r, readErr := conf.GeoIPFileReader(v6)
			var reader *managedFile
			if r != nil { reader = t.ownFile("geoip-reader", name, r) }
			if readErr != nil {
				if reader != nil { reader.fail(readErr); _ = reader.finish(t.ctx) }
				return readErr
			}
			if reader == nil { continue }
			f, writer, openErr := t.openOwnedFile(name, true, false, "geoip-output")
			if openErr != nil { reader.fail(openErr); _ = reader.finish(t.ctx); return openErr }
			_, copyErr := io.Copy(f, r)
			writer.fail(copyErr); reader.fail(copyErr)
			writerErr := writer.finish(t.ctx)
			readerErr := reader.finish(t.ctx)
			if copyErr != nil { return copyErr }
			if writerErr != nil { return writerErr }
			if readerErr != nil { return readerErr }
			args = append(args, option, filepath.Join(dataDir, name))
		}
	}
	torrc := conf.TorrcFile
	if torrc == "" {
		torrc, err = t.emptyTemporary("torrc-", "torrc")
	} else if sameManagedPath(torrc, filepath.Join(dataDir, "torrc")) {
		err = t.ensureOwnedTorrc()
	}
	if err != nil { return err }
	args = append(args, "-f", torrc)
	portFile := ""
	if !conf.UseEmbeddedControlConn {
		if conf.ControlPort == 0 {
			portFile, err = t.emptyTemporary("control-port-", "control-port-create")
			if err != nil { return err }
			args = append(args, "--ControlPort", "auto", "--ControlPortWriteToFile", portFile)
		} else { args = append(args, "--ControlPort", strconv.Itoa(conf.ControlPort)) }
	}
	if err = t.ctx.Err(); err != nil { return err }
	creator := conf.ProcessCreator
	custom := creator != nil
	if creator == nil {
		path := conf.ExePath
		if path == "" { path = "tor" }
		creator = process.NewCreator(path)
	}
	args = append(args, conf.ExtraArgs...)
	p, err := creator.New(t.ctx, args...)
	if p != nil {
		t.mu.Lock(); t.process = p; t.processUnknown = custom && err != nil; t.mu.Unlock()
	}
	if err != nil { return err }
	if p == nil { return errors.New("Tor creator returned no process") }
	if conf.UseEmbeddedControlConn {
		conn, connErr := p.EmbeddedControlConn()
		if conn != nil { t.ownController(conn) }
		if connErr != nil { return connErr }
		if conn == nil { return errors.New("Tor embedded creator returned no control connection") }
	}
	if err = t.ctx.Err(); err != nil { return err }
	if err = p.Start(); err != nil {
		t.mu.Lock(); t.processUnknown = custom; t.mu.Unlock()
		return err
	}
	t.mu.Lock()
	t.processStarted = true
	t.waitDone = make(chan struct{})
	waitDone := t.waitDone
	t.mu.Unlock()
	go func() {
		waitErr := p.Wait() // Exactly one original Wait, never restarted by Close.
		t.mu.Lock(); t.waitError = waitErr; t.mu.Unlock()
		close(waitDone)
	}()
	if !conf.UseEmbeddedControlConn {
		port := conf.ControlPort
		if port == 0 {
			for i := 0; i < 10; i++ {
				var contents []byte
				contents, err = t.readOwned(filepath.Base(portFile), "control-port-read", 4096)
				if err != nil { return err }
				port, err = process.ControlPortFromFileContents(string(contents))
				if err == nil { break }
				if i < 9 {
					timer := time.NewTimer(200 * time.Millisecond)
					select { case <-timer.C: case <-t.ctx.Done(): timer.Stop(); return t.ctx.Err() }
				}
			}
			if err != nil { return err }
		}
		conn, dialErr := (&net.Dialer{}).DialContext(t.ctx, "tcp", "127.0.0.1:"+strconv.Itoa(port))
		if conn != nil { t.ownController(conn) }
		if dialErr != nil { return dialErr }
	}
	if !conf.DisableEagerAuth { return t.Controller().Authenticate(t.ctx, "", t.readCookie) }
	return t.ctx.Err()
}

func sameManagedPath(a, b string) bool {
	aa, ae := filepath.Abs(a)
	bb, be := filepath.Abs(b)
	return ae == nil && be == nil && aa == bb
}

func (t *ManagedTor) ownController(conn net.Conn) {
	c := control.NewManagedConn(conn)
	t.mu.Lock(); t.controller = c; closing := t.closing; t.mu.Unlock()
	if closing { t.beginControlClose(c) }
}

func (t *ManagedTor) beginControlClose(c *control.ManagedConn) {
	t.controlCloseOnce.Do(func() {
		go func() {
			t.mu.Lock(); allowHalt := t.allowHalt; t.mu.Unlock()
			if allowHalt {
				haltCtx, cancel := context.WithTimeout(t.ctx, 300*time.Millisecond)
				err := c.Signal(haltCtx, "HALT")
				cancel()
				t.mu.Lock()
				t.haltAcknowledged = err == nil
				t.cleanupError = errors.Join(t.cleanupError, err)
				t.mu.Unlock()
			}
			// The existing cleanup job can now bound process grace concurrently
			// with this original socket Close, even if raw Close itself blocks.
			close(t.haltDone)
			r, err := c.Close(context.Background())
			t.mu.Lock(); t.controlReceipt = r; t.cleanupError = errors.Join(t.cleanupError, err); t.mu.Unlock()
			close(t.controlDone)
		}()
	})
}

func (t *ManagedTor) Controller() *control.ManagedConn {
	t.mu.Lock(); defer t.mu.Unlock()
	return t.controller
}

func (t *ManagedTor) readCookie(path string) ([]byte, error) {
	t.mu.Lock(); dir := t.dataDir; t.mu.Unlock()
	if !sameManagedPath(path, filepath.Join(dir, "control_auth_cookie")) {
		return nil, errors.New("Tor cookie path is outside the original owned data directory")
	}
	b, err := t.readOwned("control_auth_cookie", "cookie", 32)
	if err != nil { return nil, err }
	return b, nil
}

func (t *ManagedTor) EnableNetwork(ctx context.Context, wait bool) (result error) {
	ctx = managedContext(ctx)
	t.mu.Lock()
	if t.closing { t.mu.Unlock(); return errors.New("managed Tor is closing") }
	c := t.controller
	t.ops.Add(1)
	t.mu.Unlock()
	defer t.ops.Done()
	defer func() { t.fail(result) }()
	if c == nil { return errors.New("Tor controller is unavailable") }
	vals, err := c.GetConf(ctx, "DisableNetwork")
	if err != nil { return err }
	if len(vals) == 0 || vals[0].Key != "DisableNetwork" || vals[0].Val != "1" { return nil }
	var sub *control.ManagedSubscription
	if wait {
		sub, err = c.Subscribe(ctx, control.EventCodeStatusClient)
		// The controller retains subscription ownership even on a paired error.
		if sub != nil {
			defer func() {
				t.fail(result)
				_, closeErr := sub.Close(ctx)
				if closeErr != nil { t.mu.Lock(); t.cleanupError = errors.Join(t.cleanupError, closeErr); t.mu.Unlock() }
				result = errors.Join(result, closeErr)
			}()
		}
		if err != nil { return err }
		if sub == nil { return errors.New("Tor bootstrap subscription is unavailable") }
	}
	if err = c.SetConf(ctx, control.KeyVals("DisableNetwork", "0")...); err != nil { return err }
	if !wait { return nil }
	for {
		select {
		case <-ctx.Done(): return ctx.Err()
		case <-t.ctx.Done(): return t.ctx.Err()
		case evt, ok := <-sub.Events():
			if !ok { return errors.New("Tor bootstrap event stream closed before completion") }
			if status, ok := evt.(*control.StatusEvent); ok && status.Action == "BOOTSTRAP" {
				if status.Severity == "NOTICE" && status.Arguments["PROGRESS"] == "100" { return nil }
				if status.Severity == "ERR" { return fmt.Errorf("Tor bootstrap failed: %v", status.Arguments["WARNING"]) }
			}
		}
	}
}

// Close gives a fully started, uncanceled controller a bounded HALT attempt.
// Every path directly closes the original socket; failed HALT or expired process
// grace cancels the original process. Timeout never substitutes for a join.
func (t *ManagedTor) Close(ctx context.Context) (ManagedCloseReceipt, error) {
	ctx = managedContext(ctx)
	t.closeOnce.Do(func() {
		t.mu.Lock()
		t.closing = true
		c := t.controller
		startedReturned := false
		select { case <-t.startDone: startedReturned = true; default: }
		t.allowHalt = startedReturned && c != nil && t.ctx.Err() == nil
		allowHalt := t.allowHalt
		files := append([]*managedFile(nil), t.files...)
		t.mu.Unlock()
		if !allowHalt { t.cancel() }
		for _, f := range files { if f.receipt.Role != "data-directory" { f.beginClose() } }
		if c != nil { t.beginControlClose(c) }
		go t.finishClose()
	})
	select {
	case <-t.closeDone:
		r := t.receipt()
		return r, errors.Join(r.FirstError, r.CleanupError)
	case <-ctx.Done():
		r := t.receipt()
		return r, errors.Join(r.FirstError, r.CleanupError, ctx.Err())
	}
}

func (t *ManagedTor) finishClose() {
	<-t.startDone
	t.mu.Lock(); c := t.controller; waitDone := t.waitDone; files := append([]*managedFile(nil), t.files...); t.mu.Unlock()
	if c != nil {
		t.beginControlClose(c)
		<-t.haltDone
		t.mu.Lock(); acknowledged := t.haltAcknowledged; t.mu.Unlock()
		if acknowledged && waitDone != nil {
			timer := time.NewTimer(300*time.Millisecond)
			select {
			case <-waitDone: timer.Stop()
			case <-t.ctx.Done(): timer.Stop()
			case <-timer.C:
				select {
				case <-waitDone:
				default:
					t.mu.Lock(); t.cleanupError = errors.Join(t.cleanupError, errors.New("Tor process did not return from original Wait within HALT grace")); t.mu.Unlock()
				}
			}
		}
		// Releasing the original context is safe after the original Wait; if
		// not joined, it is the fallback stop, never evidence of completion.
		t.cancel()
		<-t.controlDone
	} else { t.cancel() }
	t.ops.Wait()
	for _, f := range files { f.beginClose() }
	for _, f := range files { <-f.done }
	if waitDone != nil { <-waitDone }
	close(t.closeDone)
}

func (t *ManagedTor) receipt() ManagedCloseReceipt {
	t.mu.Lock()
	defer t.mu.Unlock()
	r := ManagedCloseReceipt{ProcessStarted: t.processStarted, DataDirRetained: t.dataDir != "", ProcessWaitError: t.waitError, Control: t.controlReceipt, FirstError: t.firstError, CleanupError: t.cleanupError}
	startedReturned := false
	select { case <-t.startDone: startedReturned = true; default: }
	waitJoined, controlJoined := false, false
	if t.waitDone != nil { select { case <-t.waitDone: waitJoined = true; default: } }
	select { case <-t.controlDone: controlJoined = true; default: }
	r.ProcessJoined = startedReturned && !t.processUnknown && (!t.processStarted || waitJoined)
	r.ControlJoined = startedReturned && (t.controller == nil || (controlJoined && r.Control.ReaderJoined && r.Control.WriterJoined && r.Control.SubscriptionsJoined && r.Control.SocketClosed))
	r.FilesClosed = startedReturned
	for _, f := range t.files {
		f.mu.Lock(); fr := f.receipt; f.mu.Unlock()
		r.Files = append(r.Files, fr)
		fileJoined := false
		select { case <-f.done: fileJoined = true; default: }
		r.FilesClosed = r.FilesClosed && fileJoined
		r.CleanupError = errors.Join(r.CleanupError, fr.CleanupError)
	}
	if t.processUnknown { r.CleanupError = errors.Join(r.CleanupError, errors.New("custom Tor process state is unknown after creator/start failure")) }
	r.CleanupError = errors.Join(r.CleanupError, t.waitError)
	return r
}
