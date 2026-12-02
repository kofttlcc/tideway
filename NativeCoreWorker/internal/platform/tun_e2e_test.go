//go:build darwin && cgo && with_gvisor && with_clash_api

package platform

import (
	"bytes"
	"context"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strconv"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	gHdr "github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/link/channel"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/daemon"
	"github.com/sagernet/sing-box/include"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-tun"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/filemanager"
	"golang.org/x/sys/unix"
	"google.golang.org/grpc"
	"google.golang.org/grpc/credentials/insecure"
)

type memGVisorDarwinTun struct {
	name   string
	mtu    uint32
	ep     *channel.Endpoint
	ctx    context.Context
	cancel context.CancelFunc
	outCh  chan []byte
	once   sync.Once
}

var (
	_ tun.DarwinTUN = (*memGVisorDarwinTun)(nil)
	_ tun.GVisorTun = (*memGVisorDarwinTun)(nil)
)

func newMemGVisorDarwinTun(name string, mtu uint32) *memGVisorDarwinTun {
	if mtu == 0 {
		mtu = 1500
	}
	ctx, cancel := context.WithCancel(context.Background())
	return &memGVisorDarwinTun{
		name:   name,
		mtu:    mtu,
		ep:     channel.New(256, mtu, ""),
		ctx:    ctx,
		cancel: cancel,
		outCh:  make(chan []byte, 256),
	}
}

func (m *memGVisorDarwinTun) Name() (string, error) { return m.name, nil }

func (m *memGVisorDarwinTun) Start() error {
	go func() {
		for {
			pkt := m.ep.ReadContext(m.ctx)
			if pkt == nil {
				return
			}
			m.emitPacket(pkt)
			pkt.DecRef()
		}
	}()
	return nil
}

func (m *memGVisorDarwinTun) emitPacket(pkt *stack.PacketBuffer) {
	if pkt == nil {
		return
	}
	var joined []byte
	for _, s := range pkt.AsSlices() {
		joined = append(joined, s...)
	}
	if len(joined) == 0 {
		return
	}
	select {
	case m.outCh <- joined:
	default:
	}
}

func (m *memGVisorDarwinTun) Close() error {
	m.once.Do(func() {
		m.cancel()
		m.ep.Close()
	})
	return nil
}

func (m *memGVisorDarwinTun) Read(p []byte) (int, error) {
	<-m.ctx.Done()
	return 0, io.EOF
}

func (m *memGVisorDarwinTun) Write(p []byte) (int, error) { return len(p), nil }

func (m *memGVisorDarwinTun) BatchRead() ([]*buf.Buffer, error) {
	<-m.ctx.Done()
	return nil, io.EOF
}

func (m *memGVisorDarwinTun) BatchWrite(buffers []*buf.Buffer) error { return nil }

func (m *memGVisorDarwinTun) UpdateRouteOptions(tun.Options) error { return nil }

func (m *memGVisorDarwinTun) WritePacket(pkt *stack.PacketBuffer) (int, error) {
	if pkt == nil {
		return 0, nil
	}
	size := pkt.Size()
	m.emitPacket(pkt)
	return size, nil
}

func (m *memGVisorDarwinTun) NewEndpoint() (stack.LinkEndpoint, stack.NICOptions, error) {
	return m.ep, stack.NICOptions{}, nil
}

func (m *memGVisorDarwinTun) injectIPv4(raw []byte) {
	pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{
		Payload: buffer.MakeWithData(raw),
	})
	m.ep.InjectInbound(gHdr.IPv4ProtocolNumber, pkt)
	pkt.DecRef()
}

func buildIPv4TCPPacket(srcIP, dstIP netip.Addr, srcPort, dstPort uint16, seq, ack uint32, flags gHdr.TCPFlags, payload []byte) []byte {
	ipLen := gHdr.IPv4MinimumSize
	tcpLen := gHdr.TCPMinimumSize
	totalLen := ipLen + tcpLen + len(payload)
	pkt := make([]byte, totalLen)

	ip := gHdr.IPv4(pkt[:ipLen])
	srcAddr := tcpip.AddrFrom4(srcIP.As4())
	dstAddr := tcpip.AddrFrom4(dstIP.As4())
	ip.Encode(&gHdr.IPv4Fields{
		TotalLength: uint16(totalLen),
		TTL:         64,
		Protocol:    uint8(gHdr.TCPProtocolNumber),
		SrcAddr:     srcAddr,
		DstAddr:     dstAddr,
	})
	ip.SetChecksum(^ip.CalculateChecksum())

	tcp := gHdr.TCP(pkt[ipLen : ipLen+tcpLen])
	tcp.Encode(&gHdr.TCPFields{
		SrcPort:    srcPort,
		DstPort:    dstPort,
		SeqNum:     seq,
		AckNum:     ack,
		DataOffset: uint8(tcpLen),
		Flags:      flags,
		WindowSize: 65535,
	})
	copy(pkt[ipLen+tcpLen:], payload)
	payloadSum := checksum.Checksum(payload, 0)
	partial := checksum.Combine(
		gHdr.PseudoHeaderChecksum(gHdr.TCPProtocolNumber, srcAddr, dstAddr, uint16(tcpLen+len(payload))),
		payloadSum,
	)
	tcp.SetChecksum(^tcp.CalculateChecksum(partial))
	return pkt
}

func buildIPv4UDPPacket(srcIP, dstIP netip.Addr, srcPort, dstPort uint16, payload []byte) []byte {
	ipLen := gHdr.IPv4MinimumSize
	udpLen := gHdr.UDPMinimumSize + len(payload)
	totalLen := ipLen + udpLen
	pkt := make([]byte, totalLen)

	ip := gHdr.IPv4(pkt[:ipLen])
	srcAddr := tcpip.AddrFrom4(srcIP.As4())
	dstAddr := tcpip.AddrFrom4(dstIP.As4())
	ip.Encode(&gHdr.IPv4Fields{
		TotalLength: uint16(totalLen),
		TTL:         64,
		Protocol:    uint8(gHdr.UDPProtocolNumber),
		SrcAddr:     srcAddr,
		DstAddr:     dstAddr,
	})
	ip.SetChecksum(^ip.CalculateChecksum())

	udp := gHdr.UDP(pkt[ipLen : ipLen+gHdr.UDPMinimumSize])
	udp.Encode(&gHdr.UDPFields{
		SrcPort: srcPort,
		DstPort: dstPort,
		Length:  uint16(udpLen),
	})
	copy(pkt[ipLen+gHdr.UDPMinimumSize:], payload)
	payloadSum := checksum.Checksum(payload, 0)
	partial := checksum.Combine(
		gHdr.PseudoHeaderChecksum(gHdr.UDPProtocolNumber, srcAddr, dstAddr, uint16(udpLen)),
		payloadSum,
	)
	sum := ^udp.CalculateChecksum(partial)
	if sum == 0 {
		sum = 0xffff
	}
	udp.SetChecksum(sum)
	return pkt
}

func firstUsableGlobalUnicastIPv4() (netip.Addr, bool) {
	ifaces, err := net.Interfaces()
	if err != nil {
		return netip.Addr{}, false
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			var ip net.IP
			switch v := a.(type) {
			case *net.IPNet:
				ip = v.IP
			case *net.IPAddr:
				ip = v.IP
			}
			if ip == nil {
				continue
			}
			if addr, ok := netip.AddrFromSlice(ip.To4()); ok && addr.Is4() && addr.IsGlobalUnicast() {
				return addr, true
			}
		}
	}
	return netip.Addr{}, false
}

func TestTUNInboundGVisorTCPAndDualStackUDPProcessAttributionAndSubscribeConnections(t *testing.T) {
	if os.Geteuid() == 0 {
		t.Skip("live non-root owner attribution test requires non-root euid")
	}
	if os.Getuid() != os.Geteuid() {
		t.Skip("setuid execution unsupported for direct non-root owner lookup")
	}

	localIP, ok := firstUsableGlobalUnicastIPv4()
	if !ok {
		t.Skip("no active non-loopback global-unicast IPv4 interface available")
	}
	execPath, err := os.Executable()
	if err != nil {
		t.Fatalf("os.Executable: %v", err)
	}
	if resolved, err := filepath.EvalSymlinks(execPath); err == nil {
		execPath = resolved
	}

	// 1. Local TCP echo server + real connected client socket on localIP (looped inside macOS lo0).
	tcpLn, err := net.Listen("tcp4", net.JoinHostPort(localIP.String(), "0"))
	if err != nil {
		t.Fatalf("Listen tcp4 on %s: %v", localIP, err)
	}
	defer tcpLn.Close()
	tcpSrvPort := uint16(tcpLn.Addr().(*net.TCPAddr).Port)
	go func() {
		for {
			c, e := tcpLn.Accept()
			if e != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = io.Copy(conn, conn)
			}(c)
		}
	}()

	realTCPClient, err := net.Dial("tcp4", tcpLn.Addr().String())
	if err != nil {
		t.Fatalf("Dial tcp4 echo server: %v", err)
	}
	defer realTCPClient.Close()
	tcpCliPort := uint16(realTCPClient.LocalAddr().(*net.TCPAddr).Port)

	// 2. Local UDP echo server + real unconnected dual-stack AF_INET6 (IPV6_V6ONLY=0) UDP socket after sendto(::ffff:127.0.0.1).
	udpEchoSrv, err := net.ListenPacket("udp4", net.JoinHostPort(localIP.String(), "0"))
	if err != nil {
		t.Fatalf("ListenPacket udp4 echo server: %v", err)
	}
	defer udpEchoSrv.Close()
	udpSrvPort := uint16(udpEchoSrv.LocalAddr().(*net.UDPAddr).Port)
	go func() {
		buf := make([]byte, 2048)
		for {
			n, addr, e := udpEchoSrv.ReadFrom(buf)
			if e != nil {
				return
			}
			_, _ = udpEchoSrv.WriteTo(buf[:n], addr)
		}
	}()

	udpSink, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("ListenPacket udp4 sink: %v", err)
	}
	defer udpSink.Close()
	sinkPort := udpSink.LocalAddr().(*net.UDPAddr).Port

	dualUDPFd, err := unix.Socket(unix.AF_INET6, unix.SOCK_DGRAM, unix.IPPROTO_UDP)
	if err != nil {
		t.Fatalf("Socket dual UDP: %v", err)
	}
	defer unix.Close(dualUDPFd)
	if err := unix.SetsockoptInt(dualUDPFd, unix.IPPROTO_IPV6, unix.IPV6_V6ONLY, 0); err != nil {
		t.Fatalf("IPV6_V6ONLY=0: %v", err)
	}
	if err := unix.Bind(dualUDPFd, &unix.SockaddrInet6{}); err != nil {
		t.Fatalf("Bind(::) dual UDP: %v", err)
	}
	mapped := localIP.As4()
	if err := unix.Sendto(dualUDPFd, []byte("init"), 0, &unix.SockaddrInet6{
		Port: sinkPort,
		Addr: [16]byte{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xff, 0xff, mapped[0], mapped[1], mapped[2], mapped[3]},
	}); err != nil {
		t.Fatalf("Sendto dual UDP: %v", err)
	}
	dualSA, err := unix.Getsockname(dualUDPFd)
	if err != nil {
		t.Fatalf("Getsockname dual UDP: %v", err)
	}
	udpCliPort := uint16(dualSA.(*unix.SockaddrInet6).Port)

	// 3. Pick a free local port for sing-box APIService (gRPC SubscribeConnections).
	apiProbeLn, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("Listen api probe: %v", err)
	}
	apiPort := apiProbeLn.Addr().(*net.TCPAddr).Port
	_ = apiProbeLn.Close()

	// 4. Construct DarwinHost + Platform with synthetic gVisor TUN injected into host.effects.raw.
	id := testPlatformIdentity()
	host, err := NewDarwinHostForSession(id, nil, nil)
	if err != nil {
		t.Fatalf("NewDarwinHostForSession: %v", err)
	}
	var memTun *memGVisorDarwinTun
	host.effects.raw = func(opts *tun.Options) (tun.Tun, error) {
		memTun = newMemGVisorDarwinTun(opts.Name, opts.MTU)
		return memTun, nil
	}

	myAddrsVal, err := host.Handle(context.Background(), Request{Identity: id, Method: MyInterfaceAddress}, nil)
	if err != nil {
		t.Fatalf("MyInterfaceAddress: %v", err)
	}
	hasLocalIP := false
	for _, a := range myAddrsVal.([]netip.Addr) {
		if a == localIP {
			hasLocalIP = true
			break
		}
	}
	if !hasLocalIP {
		t.Fatalf("expected DarwinHost MyInterfaceAddress to contain %s", localIP)
	}

	plat, err := New(id, host)
	if err != nil {
		_ = host.Close()
		t.Fatalf("platform.New: %v", err)
	}
	defer func() { _ = plat.Close(context.Background()) }()

	workDir := t.TempDir()
	liveCtx, liveCancel := context.WithCancel(context.Background())
	defer liveCancel()

	ctxCore := service.ContextWithDefaultRegistry(include.Context(liveCtx))
	ctxCore = service.ContextWith[adapter.PlatformInterface](ctxCore, plat)
	ctxCore = filemanager.WithDefault(ctxCore, workDir, "", os.Getuid(), os.Getgid())

	rawConfig := []byte(fmt.Sprintf(`{
		"log": {"level": "error"},
		"services": [
			{"type": "api", "tag": "tideway-api", "listen": "127.0.0.1", "listen_port": %d}
		],
		"experimental": {
			"clash_api": {"default_mode": "Global"}
		},
		"inbounds": [
			{
				"type": "tun",
				"tag": "tun-in",
				"interface_name": "utun99",
				"address": ["198.18.0.1/24"],
				"mtu": 1500,
				"auto_route": false,
				"stack": "gvisor"
			}
		],
		"outbounds": [
			{"type": "direct", "tag": "DIRECT"},
			{"type": "direct", "tag": "direct-out"},
			{"type": "selector", "tag": "Proxy", "outbounds": ["direct-out"], "default": "direct-out"}
		],
		"route": {
			"find_process": true,
			"auto_detect_interface": false,
			"final": "Proxy",
			"rules": [
				{"action": "sniff"},
				{"clash_mode": "Direct", "action": "route", "outbound": "DIRECT"},
				{"clash_mode": "Global", "action": "route", "outbound": "Proxy"}
			]
		}
	}`, apiPort))

	opts, err := json.UnmarshalExtendedContext[option.Options](ctxCore, rawConfig)
	if err != nil {
		t.Fatalf("UnmarshalExtendedContext: %v", err)
	}
	instance, err := box.New(box.Options{Options: opts, Context: ctxCore})
	if err != nil {
		t.Fatalf("box.New: %v", err)
	}
	defer instance.Close()
	if err := instance.Start(); err != nil {
		t.Fatalf("instance.Start: %v", err)
	}
	if memTun == nil {
		t.Fatal("expected memGVisorDarwinTun to be opened by tun.Inbound")
	}
	if !instance.Router().NeedFindProcess() {
		t.Fatal("expected Router.NeedFindProcess() to be true with find_process: true and no process rules")
	}

	// 5. Subscribe to APIService gRPC SubscribeConnections stream BEFORE driving traffic.
	subCtx, subCancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer subCancel()
	conn, err := grpc.NewClient(net.JoinHostPort("127.0.0.1", strconv.Itoa(apiPort)), grpc.WithTransportCredentials(insecure.NewCredentials()))
	if err != nil {
		t.Fatalf("grpc.NewClient: %v", err)
	}
	defer conn.Close()
	client := daemon.NewStartedServiceClient(conn)
	stream, err := client.SubscribeConnections(subCtx, &daemon.SubscribeConnectionsRequest{
		Interval: int64(25 * time.Millisecond),
	})
	if err != nil {
		t.Fatalf("SubscribeConnections: %v", err)
	}

	type observedConn struct {
		net         string
		inbound     string
		inboundType string
		outbound    string
		processID   uint32
		userID      int32
		processPath string
	}
	observedCh := make(chan observedConn, 64)
	go func() {
		for {
			evs, recvErr := stream.Recv()
			if recvErr != nil {
				return
			}
			for _, ev := range evs.GetEvents() {
				c := ev.GetConnection()
				if c == nil {
					continue
				}
				var pid uint32
				var uid int32 = -1
				var ppath string
				if c.GetProcessInfo() != nil {
					pid = c.GetProcessInfo().GetProcessId()
					uid = c.GetProcessInfo().GetUserId()
					ppath = c.GetProcessInfo().GetProcessPath()
				}
				observedCh <- observedConn{
					net:         c.GetNetwork(),
					inbound:     c.GetInbound(),
					inboundType: c.GetInboundType(),
					outbound:    c.GetOutbound(),
					processID:   pid,
					userID:      uid,
					processPath: ppath,
				}
			}
		}
	}()

	// 6. Drive TCP 3-way handshake + echo payload through TUN ("type": "tun", stack: "gvisor").
	const clientISN uint32 = 0x10203040
	memTun.injectIPv4(buildIPv4TCPPacket(localIP, localIP, tcpCliPort, tcpSrvPort, clientISN, 0, gHdr.TCPFlagSyn, nil))

	var serverSeq uint32
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		select {
		case raw := <-memTun.outCh:
			ip := gHdr.IPv4(raw)
			if ip.Protocol() != uint8(gHdr.TCPProtocolNumber) {
				continue
			}
			tcp := gHdr.TCP(raw[ip.HeaderLength():])
			if tcp.SourcePort() == tcpSrvPort && tcp.DestinationPort() == tcpCliPort && tcp.Flags().Contains(gHdr.TCPFlagSyn|gHdr.TCPFlagAck) {
				serverSeq = tcp.SequenceNumber()
				goto synAcked
			}
		case <-time.After(20 * time.Millisecond):
		}
	}
	t.Fatal("timed out waiting for gVisor SYN-ACK from TUN")

synAcked:
	memTun.injectIPv4(buildIPv4TCPPacket(localIP, localIP, tcpCliPort, tcpSrvPort, clientISN+1, serverSeq+1, gHdr.TCPFlagAck, nil))
	tcpPayload := []byte("PING-TUN-TCP")
	memTun.injectIPv4(buildIPv4TCPPacket(localIP, localIP, tcpCliPort, tcpSrvPort, clientISN+1, serverSeq+1, gHdr.TCPFlagPsh|gHdr.TCPFlagAck, tcpPayload))

	var tcpEchoBuf []byte
	for time.Now().Before(deadline) {
		select {
		case raw := <-memTun.outCh:
			ip := gHdr.IPv4(raw)
			if ip.Protocol() != uint8(gHdr.TCPProtocolNumber) {
				continue
			}
			ihl := int(ip.HeaderLength())
			tot := int(ip.TotalLength())
			if tot > len(raw) || tot <= ihl+gHdr.TCPMinimumSize {
				continue
			}
			tcp := gHdr.TCP(raw[ihl:tot])
			if tcp.SourcePort() == tcpSrvPort && tcp.DestinationPort() == tcpCliPort {
				dataOff := int(tcp.DataOffset())
				if ihl+dataOff < tot {
					tcpEchoBuf = append(tcpEchoBuf, raw[ihl+dataOff:tot]...)
					memTun.injectIPv4(buildIPv4TCPPacket(localIP, localIP, tcpCliPort, tcpSrvPort, clientISN+1+uint32(len(tcpPayload)), tcp.SequenceNumber()+uint32(tot-ihl-dataOff), gHdr.TCPFlagAck, nil))
					if bytes.Contains(tcpEchoBuf, tcpPayload) {
						goto tcpEchoed
					}
				}
			}
		case <-time.After(20 * time.Millisecond):
		}
	}
	t.Fatalf("timed out waiting for echoed TCP payload via TUN; got=%q", string(tcpEchoBuf))

tcpEchoed:
	// 7. Drive UDP packet matching unconnected dual-stack AF_INET6 socket through TUN.
	udpPayload := []byte("PING-TUN-UDP")
	memTun.injectIPv4(buildIPv4UDPPacket(localIP, localIP, udpCliPort, udpSrvPort, udpPayload))

	udpEchoed := false
	udpDeadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(udpDeadline) {
		select {
		case raw := <-memTun.outCh:
			ip := gHdr.IPv4(raw)
			if ip.Protocol() != uint8(gHdr.UDPProtocolNumber) {
				continue
			}
			ihl := int(ip.HeaderLength())
			tot := int(ip.TotalLength())
			if tot > len(raw) || tot < ihl+gHdr.UDPMinimumSize {
				continue
			}
			udp := gHdr.UDP(raw[ihl:tot])
			if udp.SourcePort() == udpSrvPort && udp.DestinationPort() == udpCliPort {
				body := raw[ihl+gHdr.UDPMinimumSize : tot]
				if bytes.Equal(body, udpPayload) {
					udpEchoed = true
					goto udpDone
				}
			}
		case <-time.After(20 * time.Millisecond):
		}
	}
udpDone:
	if !udpEchoed {
		t.Fatal("timed out waiting for echoed UDP payload via TUN")
	}

	// 8. Verify SubscribeConnections received BOTH TCP and UDP TUN events with real ProcessInfo.
	var sawTCP, sawUDP bool
	streamDeadline := time.Now().Add(5 * time.Second)
	for !(sawTCP && sawUDP) && time.Now().Before(streamDeadline) {
		select {
		case ev := <-observedCh:
			if ev.inbound != "tun-in" || ev.inboundType != "tun" {
				continue
			}
			normPath := ev.processPath
			if resolved, e := filepath.EvalSymlinks(normPath); e == nil {
				normPath = resolved
			}
			if normPath != execPath || ev.processID != uint32(os.Getpid()) || ev.userID != int32(os.Geteuid()) {
				t.Fatalf("unexpected ProcessInfo streamed for %s: %+v (want pid=%d uid=%d path=%q)", ev.net, ev, os.Getpid(), os.Geteuid(), execPath)
			}
			if ev.outbound != "direct-out" {
				t.Fatalf("expected outbound direct-out via Proxy selector, got %+v", ev)
			}
			switch ev.net {
			case "tcp":
				sawTCP = true
			case "udp":
				sawUDP = true
			}
		case <-time.After(20 * time.Millisecond):
		}
	}
	if !sawTCP || !sawUDP {
		t.Fatalf("missing streamed SubscribeConnections events with ProcessInfo: sawTCP=%v sawUDP=%v", sawTCP, sawUDP)
	}
}
