//go:build darwin

package platform

import (
	"context"
	"errors"
	"github.com/sagernet/sing-box/adapter"
	"golang.org/x/sys/unix"
	"os"
	"os/exec"
	"strings"
	"sync"
	"syscall"
	"time"
)

// This producer cannot execute a shell interpreter or arbitrary command. It
// owns one fixed, root-owned system SFTP server and exact spawned child only.
// Tests inject the producer and never execute a runtime shell/SFTP session.
type boundedSFTP struct {
	mu        sync.Mutex
	cmd       *exec.Cmd
	master    *os.File
	done      chan struct{}
	err       error
	status    int32
	closed    bool
	closeErr  error
	closeDone chan struct{}
	reaped    bool
}

func sftpRequest(req ShellRequest) (string, []string, error) {
	path, e := sftpDiscovery()
	if e != nil {
		return "", nil, e
	}
	if req.Command != path || req.User == nil || req.Term != "" || req.Rows != 0 || req.Cols != 0 {
		return "", nil, errors.New("onlyFixedNonPTYSystemSFTPAllowed")
	}
	actual, e := nativeUser(req.User.Username)
	if e != nil {
		return "", nil, e
	}
	a, _ := effectDigest(actual)
	b, _ := effectDigest(req.User)
	if a != b {
		return "", nil, errors.New("shellUserKernelLookupMismatch")
	}
	// Root execution requires the separate kernel-bound requester producer;
	// ordinary producer cannot accept a root-selected wire/native username.
	if os.Geteuid() == 0 || req.User.Uid != os.Geteuid() {
		return "", nil, ErrPermission
	}
	if len(req.Env) > 64 {
		return "", nil, ErrCapacity
	}
	environment := []string{"PATH=/usr/bin:/bin", "LANG=C", "HOME=" + req.User.HomeDir}
	seen := map[string]bool{"PATH": true, "LANG": true, "HOME": true}
	for _, value := range req.Env {
		key, text, ok := strings.Cut(value, "=")
		if !ok || len(value) > 4096 || strings.ContainsRune(value, 0) || !containsShellEnv(key) || seen[key] {
			return "", nil, errors.New("shellEnvironmentRejected")
		}
		seen[key] = true
		environment = append(environment, key+"="+text)
	}
	var st unix.Stat_t
	if e = unix.Lstat(path, &st); e != nil || st.Mode&unix.S_IFMT != unix.S_IFREG || st.Uid != 0 || st.Mode&0022 != 0 {
		return "", nil, errors.New("systemSFTPAssetTrustUnavailable")
	}
	return path, environment, nil
}
func containsShellEnv(s string) bool {
	switch s {
	case "SSH_CLIENT", "SSH_CONNECTION", "USER", "LOGNAME":
		return true
	}
	return false
}
func openBoundedSFTP(ctx context.Context, req ShellRequest) (adapter.ShellSession, error) {
	path, environment, e := sftpRequest(req)
	if e != nil {
		return nil, e
	}
	if e = ctx.Err(); e != nil {
		return nil, e
	}
	fds, e := unix.Socketpair(unix.AF_UNIX, unix.SOCK_STREAM, 0)
	if e != nil {
		return nil, e
	}
	for _, fd := range fds {
		unix.CloseOnExec(fd)
	}
	master, child := os.NewFile(uintptr(fds[0]), "owned-sftp-master"), os.NewFile(uintptr(fds[1]), "owned-sftp-child")
	cmd := exec.Command(path)
	cmd.Env = environment
	cmd.Dir = req.User.HomeDir
	cmd.Stdin = child
	cmd.Stdout = child
	cmd.Stderr = child
	if os.Geteuid() == 0 {
		groups := make([]uint32, len(req.User.Groups))
		for i, g := range req.User.Groups {
			if g < 0 {
				master.Close()
				child.Close()
				return nil, ErrUnknown
			}
			groups[i] = uint32(g)
		}
		cmd.SysProcAttr = &syscall.SysProcAttr{Credential: &syscall.Credential{Uid: uint32(req.User.Uid), Gid: uint32(req.User.Gid), Groups: groups}}
	}
	if e = cmd.Start(); e != nil {
		master.Close()
		child.Close()
		return nil, e
	}
	if e = child.Close(); e != nil {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
		master.Close()
		return nil, e
	}
	s := &boundedSFTP{cmd: cmd, master: master, done: make(chan struct{}), closeDone: make(chan struct{})}
	go s.reapOwned()
	return s, nil
}

// One mutex arbitrates waitpid and signals. The child is never reaped between
// identity ownership and kill; an unreaped child PID cannot be reused. No other
// goroutine calls cmd.Wait/Process.Wait. File streams use no exec copy goroutine.
func (s *boundedSFTP) reapOwned() {
	ticker := time.NewTicker(10 * time.Millisecond)
	defer ticker.Stop()
	for {
		s.mu.Lock()
		var status unix.WaitStatus
		pid, e := unix.Wait4(s.cmd.Process.Pid, &status, unix.WNOHANG, nil)
		if pid == s.cmd.Process.Pid || e != nil {
			if e != nil {
				s.err = errors.Join(e, ErrProducerCleanupUnknown)
				s.status = -1
			} else {
				s.reaped = true
				if status.Exited() {
					s.status = int32(status.ExitStatus())
				} else {
					s.status = -int32(status.Signal())
				}
			}
			_ = s.cmd.Process.Release()
			close(s.done)
			s.mu.Unlock()
			return
		}
		s.mu.Unlock()
		<-ticker.C
	}
}
func (s *boundedSFTP) signalLocked(signal unix.Signal) error {
	select {
	case <-s.done:
		if !s.reaped {
			return ErrProducerCleanupUnknown
		}
		return ErrClosed
	default:
	}
	if signal != unix.SIGTERM && signal != unix.SIGKILL {
		return ErrUnknown
	}
	return unix.Kill(s.cmd.Process.Pid, signal)
}

func (s *boundedSFTP) MasterFD() int32 {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.closed {
		return -1
	}
	return int32(s.master.Fd())
}
func (s *boundedSFTP) Resize(rows, cols int32) error { return errors.New("boundedSFTPHasNoPTY") }
func (s *boundedSFTP) Signal(signal int32) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.signalLocked(unix.Signal(signal))
}
func (s *boundedSFTP) WaitExit() (int32, error) {
	select {
	case <-s.done:
		s.mu.Lock()
		defer s.mu.Unlock()
		return s.status, s.err
	case <-time.After(10 * time.Second):
		return -1, ErrProducerCleanupUnknown
	}
}
func (s *boundedSFTP) Close() error {
	s.mu.Lock()
	if s.closed {
		done := s.closeDone
		s.mu.Unlock()
		<-done
		s.mu.Lock()
		defer s.mu.Unlock()
		return s.closeErr
	}
	s.closed = true
	masterErr := s.master.Close()
	signalErr := s.signalLocked(unix.SIGTERM)
	if errors.Is(signalErr, ErrClosed) {
		signalErr = nil
	}
	s.mu.Unlock()
	select {
	case <-s.done:
	case <-time.After(2 * time.Second):
		s.mu.Lock()
		killErr := s.signalLocked(unix.SIGKILL)
		if !errors.Is(killErr, ErrClosed) {
			signalErr = errors.Join(signalErr, killErr)
		}
		s.mu.Unlock()
		select {
		case <-s.done:
		case <-time.After(2 * time.Second):
			signalErr = errors.Join(signalErr, ErrProducerCleanupUnknown)
		}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.reaped {
		signalErr = errors.Join(signalErr, ErrProducerCleanupUnknown)
	}
	s.closeErr = errors.Join(masterErr, signalErr, s.err)
	close(s.closeDone)
	return s.closeErr
}

var _ adapter.ShellSession = (*boundedSFTP)(nil)
