package platform

import (
	"errors"
	"os"
	"sync"

	"golang.org/x/sys/unix"
)

type BorrowedFD struct{ FD int }
type FDIdentity struct {
	Dev   uint64 `json:"dev"`
	Inode uint64 `json:"inode"`
	Mode  uint32 `json:"mode"`
}

func inspectFD(fd int) (FDIdentity, error) {
	var st unix.Stat_t
	if err := unix.Fstat(fd, &st); err != nil {
		return FDIdentity{}, err
	}
	return FDIdentity{uint64(st.Dev), st.Ino, uint32(st.Mode)}, nil
}

type FDReceipt struct {
	Token         string     `json:"token"`
	Owner         Identity   `json:"owner"`
	Kind          string     `json:"kind"`
	Original      FDIdentity `json:"original"`
	Duplicate     FDIdentity `json:"duplicate"`
	Disposition   string     `json:"disposition"`
	CloseAttempts int        `json:"closeAttempts"`
	Closed        bool       `json:"closed"`
	CloseError    string     `json:"closeError,omitempty"`
}
type Lease struct {
	mu   sync.Mutex
	file *os.File
	r    FDReceipt
	err  error
}

func Duplicate(id Identity, kind string, f *os.File) (*Lease, error) {
	if err := id.Validate(); err != nil {
		return nil, err
	}
	if f == nil {
		return nil, ErrUnknown
	}
	switch kind {
	case "tun-fixture", "shell-master", "bridge-session", "monitor-pipe", "transferred-fixture":
	default:
		return nil, ErrUnknown
	}
	original, e := inspectFD(int(f.Fd()))
	if e != nil {
		return nil, e
	}
	fd, e := unix.Dup(int(f.Fd()))
	if e != nil {
		return nil, e
	}
	unix.CloseOnExec(fd)
	dup, e := inspectFD(fd)
	if e != nil || dup != original {
		_ = unix.Close(fd)
		return nil, errors.New("duplicateIdentityMismatch")
	}
	return &Lease{file: os.NewFile(uintptr(fd), kind), r: FDReceipt{Token: NewToken(), Owner: id, Kind: kind, Original: original, Duplicate: dup, Disposition: "duplicateOwnedByAdapter; originalRetainedByProducer"}}, nil
}
func (l *Lease) FD() (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.r.Closed || l.r.CloseAttempts > 0 {
		return -1, ErrClosed
	}
	actual, e := inspectFD(int(l.file.Fd()))
	if e != nil || actual != l.r.Duplicate {
		return -1, ErrUnknown
	}
	return int(l.file.Fd()), nil
}
func (l *Lease) File() *os.File { l.mu.Lock(); defer l.mu.Unlock(); return l.file }
func (l *Lease) Close() error {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.r.CloseAttempts > 0 {
		return l.err
	}
	l.r.CloseAttempts++
	l.err = l.file.Close()
	l.r.Closed = l.err == nil
	if l.err != nil {
		l.r.CloseError = "fdCloseFailed"
	}
	return l.err
}
func (l *Lease) Receipt() FDReceipt { l.mu.Lock(); defer l.mu.Unlock(); return l.r }

type Ledger struct {
	mu     sync.Mutex
	id     Identity
	leases map[string]*Lease
}

func NewLedger(id Identity) *Ledger { return &Ledger{id: id, leases: make(map[string]*Lease)} }
func (l *Ledger) Add(lease *Lease) error {
	if lease == nil {
		return ErrUnknown
	}
	r := lease.Receipt()
	l.mu.Lock()
	defer l.mu.Unlock()
	if r.Owner != l.id {
		return ErrStale
	}
	if _, ok := l.leases[r.Token]; ok {
		return ErrUnknown
	}
	l.leases[r.Token] = lease
	return nil
}
func (l *Ledger) Resolve(token, kind string, id Identity) (*Lease, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if id != l.id {
		return nil, ErrStale
	}
	x, ok := l.leases[token]
	if !ok || x.Receipt().Kind != kind {
		return nil, ErrUnknown
	}
	if _, err := x.FD(); err != nil {
		return nil, err
	}
	return x, nil
}
func (l *Ledger) Close() error {
	l.mu.Lock()
	defer l.mu.Unlock()
	var es []error
	for _, v := range l.leases {
		if e := v.Close(); e != nil {
			es = append(es, e)
		}
	}
	return errors.Join(es...)
}
func (l *Ledger) Receipts() []FDReceipt {
	l.mu.Lock()
	defer l.mu.Unlock()
	rs := make([]FDReceipt, 0, len(l.leases))
	for _, v := range l.leases {
		rs = append(rs, v.Receipt())
	}
	return rs
}
