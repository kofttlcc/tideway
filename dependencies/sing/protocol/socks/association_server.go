package socks

import (
	"net"
	"net/netip"
	"os"
	"sync"
	"time"

	M "github.com/sagernet/sing/common/metadata"
)

// associationServerConn fixes the UDP sender for one TCP-owned association.
// It exposes only net.Conn: raw packet and batch fast paths must not bypass
// the source check performed before SOCKS payload decoding.
type associationServerConn struct {
	conn     net.PacketConn
	clientIP netip.Addr
	readMu   sync.Mutex
	peerMu   sync.RWMutex
	peer     netip.AddrPort
}

var _ net.Conn = (*associationServerConn)(nil)

func newAssociationServerConn(conn net.PacketConn, clientIP netip.Addr) *associationServerConn {
	return &associationServerConn{conn: conn, clientIP: clientIP.Unmap()}
}

func (c *associationServerConn) Read(p []byte) (int, error) {
	c.readMu.Lock()
	defer c.readMu.Unlock()
	for {
		n, addr, err := c.conn.ReadFrom(p)
		if err != nil {
			return 0, err
		}
		peer := M.SocksaddrFromNet(addr).Unwrap().AddrPort()
		if !peer.IsValid() || peer.Port() == 0 || peer.Addr() != c.clientIP {
			continue
		}
		c.peerMu.Lock()
		if !c.peer.IsValid() {
			c.peer = peer
		}
		accepted := c.peer == peer
		c.peerMu.Unlock()
		if accepted {
			return n, nil
		}
	}
}

func (c *associationServerConn) Write(p []byte) (int, error) {
	c.peerMu.RLock()
	peer := c.peer
	c.peerMu.RUnlock()
	if !peer.IsValid() {
		return 0, os.ErrInvalid
	}
	return c.conn.WriteTo(p, net.UDPAddrFromAddrPort(peer))
}

func (c *associationServerConn) RemoteAddr() net.Addr {
	c.peerMu.RLock()
	defer c.peerMu.RUnlock()
	return M.SocksaddrFromNetIP(c.peer)
}

func (c *associationServerConn) LocalAddr() net.Addr               { return c.conn.LocalAddr() }
func (c *associationServerConn) Close() error                      { return c.conn.Close() }
func (c *associationServerConn) SetDeadline(t time.Time) error     { return c.conn.SetDeadline(t) }
func (c *associationServerConn) SetReadDeadline(t time.Time) error { return c.conn.SetReadDeadline(t) }
func (c *associationServerConn) SetWriteDeadline(t time.Time) error {
	return c.conn.SetWriteDeadline(t)
}
