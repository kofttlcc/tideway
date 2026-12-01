package snell

import (
	"context"
	"io"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	snellprotocol "github.com/sagernet/sing-snell"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/json/badoption"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

type testRouter struct {
	routed atomic.Bool
	echo   bool
}

var _ adapter.Router = (*testRouter)(nil)

func (r *testRouter) Start(stage adapter.StartStage) error { return nil }
func (r *testRouter) Close() error                         { return nil }

func (r *testRouter) RouteConnection(ctx context.Context, conn net.Conn, metadata adapter.InboundContext) error {
	r.routed.Store(true)
	return nil
}

func (r *testRouter) RoutePacketConnection(ctx context.Context, conn N.PacketConn, metadata adapter.InboundContext) error {
	r.routed.Store(true)
	return nil
}

func (r *testRouter) RouteConnectionEx(ctx context.Context, conn net.Conn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	r.routed.Store(true)
	if r.echo {
		go func() {
			defer func() {
				if onClose != nil {
					onClose(nil)
				}
				conn.Close()
			}()
			_, _ = io.Copy(conn, conn)
		}()
	} else {
		conn.Close()
		if onClose != nil {
			onClose(nil)
		}
	}
}

func (r *testRouter) RoutePacketConnectionEx(ctx context.Context, conn N.PacketConn, metadata adapter.InboundContext, onClose N.CloseHandlerFunc) {
	r.routed.Store(true)
	if r.echo {
		go func() {
			defer func() {
				if onClose != nil {
					onClose(nil)
				}
				conn.Close()
			}()
			buffer := buf.NewPacket()
			defer buffer.Release()
			for {
				dest, err := conn.ReadPacket(buffer)
				if err != nil {
					return
				}
				reply := buf.NewSize(64 + buffer.Len() + 64)
				reply.Resize(64, 0)
				_, _ = reply.Write(buffer.Bytes())
				err = conn.WritePacket(reply, dest)
				if err != nil {
					return
				}
				buffer.Reset()
			}
		}()
	} else {
		conn.Close()
		if onClose != nil {
			onClose(nil)
		}
	}
}

func (r *testRouter) PreMatch(metadata adapter.InboundContext, firstPacket []byte) adapter.PreMatchResult {
	return adapter.PreMatchResult{}
}

func (r *testRouter) HijackDNSPacket(ctx context.Context, payload []byte, writer N.PacketWriter, metadata adapter.InboundContext) {
}

func (r *testRouter) RuleSet(tag string) (adapter.RuleSet, bool) { return nil, false }
func (r *testRouter) Rules() []adapter.Rule                      { return nil }
func (r *testRouter) NeedFindProcess() bool                      { return false }
func (r *testRouter) NeedFindNeighbor() bool                     { return false }
func (r *testRouter) NeighborResolver() adapter.NeighborResolver { return nil }
func (r *testRouter) AppendTracker(tracker adapter.ConnectionTracker) {}
func (r *testRouter) ResetNetwork()                              {}

func TestPSKValidation(t *testing.T) {
	ctx := context.Background()
	logger := log.NewNOPFactory().Logger()
	router := &testRouter{}

	// Test missing PSK in single-user mode
	_, err := NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			PSK: "",
		},
	})
	if err == nil || !strings.Contains(err.Error(), "missing psk") {
		t.Fatalf("expected missing psk error, got %v", err)
	}

	// Test short PSK (< 12 bytes)
	_, err = NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			PSK: "short-psk",
		},
	})
	if err == nil || !strings.Contains(err.Error(), "psk length must be between 12 and 255 bytes") {
		t.Fatalf("expected psk length error, got %v", err)
	}

	// Test long PSK (> 255 bytes)
	_, err = NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			PSK: strings.Repeat("a", 256),
		},
	})
	if err == nil || !strings.Contains(err.Error(), "psk length must be between 12 and 255 bytes") {
		t.Fatalf("expected psk length error, got %v", err)
	}

	// Test valid PSK (>= 12 bytes and <= 255 bytes)
	validInbound, err := NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			PSK: "valid-secret-psk-123",
		},
	})
	if err != nil {
		t.Fatalf("expected success with valid psk, got %v", err)
	}
	if validInbound == nil {
		t.Fatal("expected non-nil inbound")
	}
}

func TestSnellV6UnsafeRawWrongPSKRejected(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	logger := log.NewNOPFactory().Logger()
	router := &testRouter{echo: true}
	correctPSK := "correct-secret-psk-12345"

	inboundAdapter, err := NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     common.Ptr(badoption.Addr(netip.MustParseAddr("127.0.0.1"))),
				ListenPort: 0,
			},
			PSK: correctPSK,
		},
	})
	if err != nil {
		t.Fatalf("failed to create inbound: %v", err)
	}
	defer inboundAdapter.Close()

	err = inboundAdapter.Start(adapter.StartStateStart)
	if err != nil {
		t.Fatalf("failed to start inbound: %v", err)
	}

	inbound := inboundAdapter.(*Inbound)
	port := uint16(inbound.listener.TCPListener().Addr().(*net.TCPAddr).Port)
	dest := M.ParseSocksaddr("1.1.1.1:80")

	// 1. Client with WRONG PSK must be rejected and must not echo traffic or route connection
	t.Run("WrongPSK", func(t *testing.T) {
		router.routed.Store(false)
		wrongOutbound, err := NewOutbound(ctx, router, logger, "snell-out-wrong", option.SnellOutboundOptions{
			Version: 6,
			V6Options: option.SnellV6Options{
				Mode: "unsafe-raw",
			},
			AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
				ServerOptions: option.ServerOptions{
					Server:     "127.0.0.1",
					ServerPort: port,
				},
				PSK: "wrong-secret-psk-99999",
			},
		})
		if err != nil {
			t.Fatalf("failed to create wrong outbound: %v", err)
		}
		defer common.Close(wrongOutbound)

		conn, err := wrongOutbound.DialContext(ctx, "tcp", dest)
		if err == nil {
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(1 * time.Second))
			_, _ = conn.Write([]byte("unauthorized traffic"))
			buf := make([]byte, 100)
			n, readErr := conn.Read(buf)
			if readErr == nil && n > 0 {
				t.Fatalf("security violation: wrong PSK was able to read echoed traffic: %s", string(buf[:n]))
			}
		}

		time.Sleep(100 * time.Millisecond)
		if router.routed.Load() {
			t.Fatal("security violation: wrong PSK connection was routed by router!")
		}
	})

	// 2. Unauthenticated Raw TCP connection without valid PSK
	t.Run("UnauthenticatedRawTCP", func(t *testing.T) {
		router.routed.Store(false)
		rawConn, err := net.Dial("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(int(port))))
		if err != nil {
			t.Fatalf("failed to dial raw TCP: %v", err)
		}
		defer rawConn.Close()

		// Craft Snell v6 unsafe-raw connect request with no ClientID (unauthenticated)
		// Byte 0: version (0x01)
		// Byte 1: CommandConnect (0x01)
		// Byte 2: ClientID length = 0
		// Bytes 3..: Destination address (IPv4 1.1.1.1:80)
		req := []byte{
			snellprotocol.RequestVersion,
			snellprotocol.CommandConnect,
			0, // ClientID length = 0
			snellprotocol.AddressTypeIPv4,
			1, 1, 1, 1,
			0, 80,
		}
		// Wrap in unsafe-raw record header (7 bytes) + payload
		payloadLen := len(req) + len("malicious payload")
		record := make([]byte, 7+payloadLen)
		record[5] = byte(payloadLen >> 8)
		record[6] = byte(payloadLen)
		copy(record[7:], req)
		copy(record[7+len(req):], []byte("malicious payload"))

		_ = rawConn.SetDeadline(time.Now().Add(1 * time.Second))
		_, err = rawConn.Write(record)
		if err == nil {
			resp := make([]byte, 100)
			n, rErr := rawConn.Read(resp)
			if rErr == nil && n > 0 {
				t.Fatalf("security violation: unauthenticated raw TCP received response: %v", resp[:n])
			}
		}

		time.Sleep(100 * time.Millisecond)
		if router.routed.Load() {
			t.Fatal("security violation: unauthenticated raw TCP was routed by router!")
		}
	})

	// 3. Client with CORRECT PSK must connect and communicate successfully
	t.Run("CorrectPSK", func(t *testing.T) {
		router.routed.Store(false)
		correctOutbound, err := NewOutbound(ctx, router, logger, "snell-out-correct", option.SnellOutboundOptions{
			Version: 6,
			V6Options: option.SnellV6Options{
				Mode: "unsafe-raw",
			},
			AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
				ServerOptions: option.ServerOptions{
					Server:     "127.0.0.1",
					ServerPort: port,
				},
				PSK: correctPSK,
			},
		})
		if err != nil {
			t.Fatalf("failed to create correct outbound: %v", err)
		}
		defer common.Close(correctOutbound)

		conn, err := correctOutbound.DialContext(ctx, "tcp", dest)
		if err != nil {
			t.Fatalf("failed to dial with correct PSK: %v", err)
		}
		defer conn.Close()

		_ = conn.SetDeadline(time.Now().Add(2 * time.Second))
		testMessage := "ping-authenticated-traffic"
		_, err = conn.Write([]byte(testMessage))
		if err != nil {
			t.Fatalf("failed to write data: %v", err)
		}

		resp := make([]byte, len(testMessage))
		_, err = io.ReadFull(conn, resp)
		if err != nil {
			t.Fatalf("failed to read echoed data: %v", err)
		}
		if string(resp) != testMessage {
			t.Fatalf("unexpected echoed message: got %q, want %q", string(resp), testMessage)
		}

		if !router.routed.Load() {
			t.Fatal("expected connection to be routed by router")
		}
	})
}

func TestSnellV6DefaultModeWrongPSKRejected(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	logger := log.NewNOPFactory().Logger()
	router := &testRouter{echo: true}
	correctPSK := "correct-secret-psk-12345"

	inboundAdapter, err := NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "default",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     common.Ptr(badoption.Addr(netip.MustParseAddr("127.0.0.1"))),
				ListenPort: 0,
			},
			PSK: correctPSK,
		},
	})
	if err != nil {
		t.Fatalf("failed to create inbound: %v", err)
	}
	defer inboundAdapter.Close()

	err = inboundAdapter.Start(adapter.StartStateStart)
	if err != nil {
		t.Fatalf("failed to start inbound: %v", err)
	}

	inbound := inboundAdapter.(*Inbound)
	port := uint16(inbound.listener.TCPListener().Addr().(*net.TCPAddr).Port)
	dest := M.ParseSocksaddr("1.1.1.1:80")

	// Client with WRONG PSK in default mode
	router.routed.Store(false)
	wrongOutbound, err := NewOutbound(ctx, router, logger, "snell-out-wrong", option.SnellOutboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "default",
		},
		AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
			ServerOptions: option.ServerOptions{
				Server:     "127.0.0.1",
				ServerPort: port,
			},
			PSK: "wrong-secret-psk-99999",
		},
	})
	if err != nil {
		t.Fatalf("failed to create wrong outbound: %v", err)
	}
	defer common.Close(wrongOutbound)

	conn, err := wrongOutbound.DialContext(ctx, "tcp", dest)
	if err == nil {
		defer conn.Close()
		_ = conn.SetDeadline(time.Now().Add(1 * time.Second))
		_, _ = conn.Write([]byte("unauthorized traffic"))
		buf := make([]byte, 100)
		n, readErr := conn.Read(buf)
		if readErr == nil && n > 0 {
			t.Fatalf("security violation: wrong PSK was able to read echoed traffic: %s", string(buf[:n]))
		}
	}

	time.Sleep(100 * time.Millisecond)
	if router.routed.Load() {
		t.Fatal("security violation: wrong PSK connection was routed in default mode!")
	}
}

func TestSnellV6UnsafeRawMultiUser(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	logger := log.NewNOPFactory().Logger()
	router := &testRouter{echo: true}
	serverPSK := "server-secret-psk-12345"
	validUserKey := "valid-user-key-12345"
	wrongUserKey := "wrong-user-key-99999"

	inboundAdapter, err := NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     common.Ptr(badoption.Addr(netip.MustParseAddr("127.0.0.1"))),
				ListenPort: 0,
			},
			PSK: serverPSK,
			Users: []option.SnellUser{
				{
					Name:    "user1",
					UserKey: validUserKey,
				},
			},
		},
	})
	if err != nil {
		t.Fatalf("failed to create multi-user inbound: %v", err)
	}
	defer inboundAdapter.Close()

	err = inboundAdapter.Start(adapter.StartStateStart)
	if err != nil {
		t.Fatalf("failed to start inbound: %v", err)
	}

	inbound := inboundAdapter.(*Inbound)
	port := uint16(inbound.listener.TCPListener().Addr().(*net.TCPAddr).Port)
	dest := M.ParseSocksaddr("1.1.1.1:80")

	// 1. Wrong user key
	t.Run("WrongUserKey", func(t *testing.T) {
		router.routed.Store(false)
		wrongOutbound, err := NewOutbound(ctx, router, logger, "snell-out-wrong-user", option.SnellOutboundOptions{
			Version: 6,
			V6Options: option.SnellV6Options{
				Mode: "unsafe-raw",
			},
			AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
				ServerOptions: option.ServerOptions{
					Server:     "127.0.0.1",
					ServerPort: port,
				},
				PSK:     serverPSK,
				UserKey: wrongUserKey,
			},
		})
		if err != nil {
			t.Fatalf("failed to create wrong user outbound: %v", err)
		}
		defer common.Close(wrongOutbound)

		conn, err := wrongOutbound.DialContext(ctx, "tcp", dest)
		if err == nil {
			defer conn.Close()
			_ = conn.SetDeadline(time.Now().Add(1 * time.Second))
			_, _ = conn.Write([]byte("unauthorized traffic"))
			buf := make([]byte, 100)
			n, readErr := conn.Read(buf)
			if readErr == nil && n > 0 {
				t.Fatalf("security violation: wrong user key was able to read echoed traffic: %s", string(buf[:n]))
			}
		}

		time.Sleep(100 * time.Millisecond)
		if router.routed.Load() {
			t.Fatal("security violation: wrong user key connection was routed!")
		}
	})

	// 2. Valid user key
	t.Run("ValidUserKey", func(t *testing.T) {
		router.routed.Store(false)
		validOutbound, err := NewOutbound(ctx, router, logger, "snell-out-valid-user", option.SnellOutboundOptions{
			Version: 6,
			V6Options: option.SnellV6Options{
				Mode: "unsafe-raw",
			},
			AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
				ServerOptions: option.ServerOptions{
					Server:     "127.0.0.1",
					ServerPort: port,
				},
				PSK:     serverPSK,
				UserKey: validUserKey,
			},
		})
		if err != nil {
			t.Fatalf("failed to create valid user outbound: %v", err)
		}
		defer common.Close(validOutbound)

		conn, err := validOutbound.DialContext(ctx, "tcp", dest)
		if err != nil {
			t.Fatalf("failed to dial with valid user key: %v", err)
		}
		defer conn.Close()

		_ = conn.SetDeadline(time.Now().Add(2 * time.Second))
		testMessage := "ping-valid-user-traffic"
		_, err = conn.Write([]byte(testMessage))
		if err != nil {
			t.Fatalf("failed to write data: %v", err)
		}

		resp := make([]byte, len(testMessage))
		_, err = io.ReadFull(conn, resp)
		if err != nil {
			t.Fatalf("failed to read echoed data: %v", err)
		}
		if string(resp) != testMessage {
			t.Fatalf("unexpected echoed message: got %q, want %q", string(resp), testMessage)
		}

		if !router.routed.Load() {
			t.Fatal("expected connection to be routed for valid user")
		}
	})
}

func TestSnellV6UnsafeRawUDP(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	logger := log.NewNOPFactory().Logger()
	router := &testRouter{echo: true}
	correctPSK := "correct-secret-psk-12345"

	inboundAdapter, err := NewInbound(ctx, router, logger, "snell-in", option.SnellInboundOptions{
		Version: 6,
		V6Options: option.SnellV6Options{
			Mode: "unsafe-raw",
		},
		AbstractSnellInboundOptions: option.AbstractSnellInboundOptions{
			ListenOptions: option.ListenOptions{
				Listen:     common.Ptr(badoption.Addr(netip.MustParseAddr("127.0.0.1"))),
				ListenPort: 0,
			},
			PSK: correctPSK,
		},
	})
	if err != nil {
		t.Fatalf("failed to create inbound: %v", err)
	}
	defer inboundAdapter.Close()

	err = inboundAdapter.Start(adapter.StartStateStart)
	if err != nil {
		t.Fatalf("failed to start inbound: %v", err)
	}

	inbound := inboundAdapter.(*Inbound)
	port := uint16(inbound.listener.TCPListener().Addr().(*net.TCPAddr).Port)
	dest := M.ParseSocksaddr("1.1.1.1:53")

	// 1. UDP with wrong PSK is rejected
	t.Run("WrongPSK", func(t *testing.T) {
		router.routed.Store(false)
		wrongOutbound, err := NewOutbound(ctx, router, logger, "snell-out-wrong-udp", option.SnellOutboundOptions{
			Version: 6,
			V6Options: option.SnellV6Options{
				Mode: "unsafe-raw",
			},
			AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
				ServerOptions: option.ServerOptions{
					Server:     "127.0.0.1",
					ServerPort: port,
				},
				PSK: "wrong-secret-psk-99999",
			},
		})
		if err != nil {
			t.Fatalf("failed to create wrong outbound: %v", err)
		}
		defer common.Close(wrongOutbound)

		packetConn, err := wrongOutbound.ListenPacket(ctx, dest)
		if err == nil {
			defer packetConn.Close()
			_ = packetConn.SetDeadline(time.Now().Add(1 * time.Second))
			_, _ = packetConn.WriteTo([]byte("unauthorized udp"), dest.UDPAddr())
			buf := make([]byte, 100)
			n, _, readErr := packetConn.ReadFrom(buf)
			if readErr == nil && n > 0 {
				t.Fatalf("security violation: wrong PSK received echoed UDP packet: %s", string(buf[:n]))
			}
		}

		time.Sleep(100 * time.Millisecond)
		if router.routed.Load() {
			t.Fatal("security violation: wrong PSK UDP packet connection was routed!")
		}
	})

	// 2. UDP with correct PSK succeeds
	t.Run("CorrectPSK", func(t *testing.T) {
		router.routed.Store(false)
		correctOutbound, err := NewOutbound(ctx, router, logger, "snell-out-correct-udp", option.SnellOutboundOptions{
			Version: 6,
			V6Options: option.SnellV6Options{
				Mode: "unsafe-raw",
			},
			AbstractSnellOutboundOptions: option.AbstractSnellOutboundOptions{
				ServerOptions: option.ServerOptions{
					Server:     "127.0.0.1",
					ServerPort: port,
				},
				PSK: correctPSK,
			},
		})
		if err != nil {
			t.Fatalf("failed to create correct outbound: %v", err)
		}
		defer common.Close(correctOutbound)

		packetConn, err := correctOutbound.ListenPacket(ctx, dest)
		if err != nil {
			t.Fatalf("failed to listen packet with correct PSK: %v", err)
		}
		defer packetConn.Close()

		_ = packetConn.SetDeadline(time.Now().Add(2 * time.Second))
		testMsg := "ping-udp-authenticated"
		_, err = packetConn.WriteTo([]byte(testMsg), dest.UDPAddr())
		if err != nil {
			t.Fatalf("failed to write UDP packet: %v", err)
		}

		resp := make([]byte, 100)
		n, _, err := packetConn.ReadFrom(resp)
		if err != nil {
			t.Fatalf("failed to read echoed UDP packet: %v", err)
		}
		if string(resp[:n]) != testMsg {
			t.Fatalf("unexpected echoed UDP message: got %q, want %q", string(resp[:n]), testMsg)
		}

		if !router.routed.Load() {
			t.Fatal("expected UDP packet connection to be routed")
		}
	})
}

