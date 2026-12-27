package main

import (
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"sync"
	"time"
)

// The connection to the game (share/PROTOCOL.md): messages over TCP, picture and sound over UDP with resends. The rules are those of the Android app's UdpLink.java.
const gamePort = 47800

var le = binary.LittleEndian

type foundGame struct {
	Name string `json:"name"`
	Host string `json:"host"`
	Port int    `json:"port"`
}

func localIP(ip net.IP) bool { return ip.IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast() }

// localHost gives the address of a name or address typed by the player; only addresses in the home network are allowed
func localHost(host string) (net.IP, error) {
	ips, err := net.LookupIP(host)
	if err != nil || len(ips) == 0 {
		return nil, fmt.Errorf("%s was not found", host)
	}
	for _, ip := range ips {
		if localIP(ip) {
			return ip, nil
		}
	}
	return nil, errors.New("this address is not in your home network")
}

// findGames asks every address of the home network, for about a second
func findGames(wait time.Duration) []foundGame {
	out := []foundGame{}
	s, err := net.ListenUDP("udp4", nil)
	if err != nil {
		return out
	}
	defer s.Close()
	probe := []byte{0xD5, '?', 0, 0, 'E', 'X', 'O', '1'}
	ask := func() {
		_, _ = s.WriteToUDP(probe, &net.UDPAddr{IP: net.IPv4bcast, Port: gamePort})
		ifs, _ := net.InterfaceAddrs()
		for _, a := range ifs {
			n, ok := a.(*net.IPNet)
			if !ok || n.IP.To4() == nil || !n.IP.IsPrivate() {
				continue
			}
			ip := n.IP.To4()
			for i := 1; i < 255; i++ {
				_, _ = s.WriteToUDP(probe, &net.UDPAddr{IP: net.IPv4(ip[0], ip[1], ip[2], byte(i)), Port: gamePort})
			}
		}
	}
	ask()
	seen, buf, end, again := map[string]bool{}, make([]byte, 512), time.Now().Add(wait), time.Now().Add(wait/2)
	for time.Now().Before(end) {
		if !again.IsZero() && time.Now().After(again) {
			again = time.Time{}
			ask()
		}
		_ = s.SetReadDeadline(time.Now().Add(100 * time.Millisecond))
		n, from, err := s.ReadFromUDP(buf)
		if err != nil || n < 10 || buf[0] != 0xD5 || buf[1] != '!' || n < 10+int(buf[3]) || !localIP(from.IP) || seen[from.IP.String()] {
			continue
		}
		seen[from.IP.String()] = true
		out = append(out, foundGame{string(buf[10 : 10+int(buf[3])]), from.IP.String(), int(binary.BigEndian.Uint16(buf[8:10]))})
	}
	return out
}

type link struct {
	tcp net.Conn
	mu  sync.Mutex
	out func(kind byte, parts ...[]byte) // to the page
	udp *media
	rtt time.Duration
}

func dialGame(ip net.IP, port int, out func(byte, ...[]byte)) (*link, error) {
	c, err := net.DialTimeout("tcp", net.JoinHostPort(ip.String(), fmt.Sprint(port)), 4*time.Second)
	if err != nil {
		return nil, err
	}
	l := &link{tcp: c, out: out, rtt: 20 * time.Millisecond}
	return l, l.send(0x10, []byte("ExoLink on a computer"))
}

func (l *link) send(kind byte, body []byte) error {
	b := make([]byte, 5+len(body))
	le.PutUint32(b, uint32(1+len(body)))
	b[4] = kind
	copy(b[5:], body)
	l.mu.Lock()
	defer l.mu.Unlock()
	_ = l.tcp.SetWriteDeadline(time.Now().Add(3 * time.Second))
	_, err := l.tcp.Write(b)
	return err
}

func (l *link) close() {
	l.tcp.Close()
	if l.udp != nil {
		l.udp.close()
	}
}

// run reads the game's messages until the connection ends
func (l *link) run(ip net.IP) error {
	defer l.close()
	quit := make(chan struct{})
	defer close(quit)
	start := time.Now()
	go func() {
		for {
			var b [8]byte
			le.PutUint64(b[:], uint64(time.Since(start).Microseconds()))
			if l.send(0x13, b[:]) != nil {
				return
			}
			select {
			case <-quit:
				return
			case <-time.After(time.Second):
			}
		}
	}()
	h := make([]byte, 4)
	for {
		_ = l.tcp.SetReadDeadline(time.Now().Add(3 * time.Second)) // (every second a PING is answered)
		if _, err := io.ReadFull(l.tcp, h); err != nil {
			return err
		}
		n := le.Uint32(h)
		if n == 0 || n > 64<<20 {
			return errors.New("the game sent something unexpected")
		}
		m := make([]byte, n)
		if _, err := io.ReadFull(l.tcp, m); err != nil {
			return err
		}
		switch {
		case m[0] == 0x04 && len(m) >= 9:
			l.rtt = time.Since(start) - time.Duration(le.Uint64(m[1:]))*time.Microsecond
			var b [8]byte
			le.PutUint64(b[:], uint64(l.rtt.Microseconds()))
			l.out(0x04, b[:])
			if l.udp != nil {
				l.udp.setRTT(l.rtt)
			}
		case m[0] == 0x01:
			var o struct {
				UDP   int     `json:"udp"`
				Token *uint32 `json:"udp_token"`
			}
			if json.Unmarshal(m[1:], &o) == nil && o.UDP > 0 && o.Token != nil && l.udp == nil {
				u, err := newMedia(ip, o.UDP, *o.Token, l)
				if err == nil {
					l.udp = u
				}
			}
			l.out(m[0], m[1:])
		default:
			l.out(m[0], m[1:])
		}
	}
}

type frameParts struct {
	part [][]byte
	got  int
	key  bool
	pts  uint64
	born time.Time
}
type lostPacket struct {
	asked, born time.Time
	tries       int
}
type media struct {
	online        *onlineLink // set: the packets come and go through the online link (online.go)
	s             *net.UDPConn
	l             *link
	token         uint32
	mu            sync.Mutex
	acked, closed bool
	rtt           time.Duration
	asm           [2]map[uint32]*frameParts
	next, max     [2]int64
	blocked       [2]time.Time
	highest       int64
	missing       map[uint32]*lostPacket
	lastKey       time.Time
	reported      time.Time
	keyWait       time.Duration // online: key frame requests back off while no picture completes
	base, prev    int32         // online: the smallest clock difference seen, the way without a queue
	baseAt        time.Time
	delays, timed uint32
	winAt         time.Time
	winGot, winNo int
	heavy         bool      // over 30 % missing in the last half second: nothing is asked again
	rep           [5]uint32 // packets, lost for good, frames skipped, asked again, recovered
}

const giveUp, missDrop = 120 * time.Millisecond, 400 * time.Millisecond

func newMedia(ip net.IP, port int, token uint32, l *link) (*media, error) {
	s, err := net.DialUDP("udp", nil, &net.UDPAddr{IP: ip, Port: port})
	if err != nil {
		return nil, err
	}
	_ = s.SetReadBuffer(4 << 20)
	m := &media{s: s, l: l, token: token, rtt: l.rtt, next: [2]int64{-1, -1}, max: [2]int64{-1, -1}, highest: -1, missing: map[uint32]*lostPacket{}}
	m.asm[0], m.asm[1] = map[uint32]*frameParts{}, map[uint32]*frameParts{}
	go m.loop()
	return m, nil
}
func (m *media) setRTT(d time.Duration) { m.mu.Lock(); m.rtt = max(d, time.Millisecond); m.mu.Unlock() }
func (m *media) close()                 { m.mu.Lock(); m.closed = true; m.mu.Unlock(); m.s.Close() }
func (m *media) giveUp() time.Duration {
	if m.online != nil { // a request needs a round trip: two and a half of them, or every repeat comes too late (0.0.26)
		return min(max(m.rtt*5/2+40*time.Millisecond, 150*time.Millisecond), 700*time.Millisecond)
	}
	return giveUp
}
func (m *media) emit(kind byte, parts ...[]byte) {
	if m.online != nil {
		m.online.out(kind, parts...)
	} else {
		m.l.out(kind, parts...)
	}
}

// report: how the connection does, four times a second (the game changes its bit rate by it)
func (m *media) report(now time.Time) {
	if now.Sub(m.reported) < 250*time.Millisecond {
		return
	}
	m.reported = now
	v := m.rep[:]
	if m.online != nil {
		late := uint32(0) // how much longer than at best the packets travelled, + 1; the game slows its video down by it
		if m.timed > 0 {
			late = m.delays/m.timed + 1
		}
		m.delays, m.timed = 0, 0
		v = []uint32{m.rep[0], m.rep[3], m.rep[1], m.rep[2], late}
	}
	b := make([]byte, 0, 20)
	for _, x := range v {
		b = le.AppendUint32(b, x)
	}
	m.tx('R', 0, b)
	m.rep = [5]uint32{}
}
func (m *media) tx(kind byte, n int, body []byte) {
	if m.online != nil {
		b := []byte{0xD5, kind, 1, 0}
		if kind == 'N' {
			b = append(b, byte(n), byte(n>>8), 0, 0)
		}
		m.online.seal(append(b, body...))
		return
	}
	b := make([]byte, 8+len(body))
	b[0], b[1] = 0xD5, kind
	le.PutUint16(b[2:], uint16(n))
	le.PutUint32(b[4:], m.token)
	copy(b[8:], body)
	_, _ = m.s.Write(b)
}
func (m *media) nack(q []uint32) {
	for len(q) > 0 {
		n := min(256, len(q))
		b := make([]byte, 0, 4*n)
		for _, s := range q[:n] {
			b = le.AppendUint32(b, s)
		}
		m.tx('N', n, b)
		m.rep[3] += uint32(n)
		q = q[n:]
	}
}
func (m *media) loop() {
	var hello time.Time
	buf := make([]byte, 2048)
	for {
		m.mu.Lock()
		now := time.Now()
		if m.closed {
			m.mu.Unlock()
			return
		}
		every := time.Second
		if !m.acked {
			every = 200 * time.Millisecond
		}
		if now.Sub(hello) >= every {
			hello = now
			m.tx('H', 0, nil)
		}
		m.report(now)
		m.mu.Unlock()
		_ = m.s.SetReadDeadline(time.Now().Add(4 * time.Millisecond))
		n, err := m.s.Read(buf)
		m.mu.Lock()
		if err == nil {
			m.packet(buf[:n], time.Now())
		} else if ne, ok := err.(net.Error); !ok || !ne.Timeout() {
			m.mu.Unlock()
			time.Sleep(5 * time.Millisecond)
			m.mu.Lock()
		}
		m.housekeeping(time.Now())
		m.mu.Unlock()
	}
}
func (m *media) packet(b []byte, now time.Time) {
	if len(b) < 4 || b[0] != 0xD5 {
		return
	}
	switch b[1] {
	case 'h':
		m.acked = true
		return
	case 'A':
		if len(b) > 12 {
			m.l.out(0x03, b[4:])
		}
		return
	}
	if b[1] != 'V' || len(b) < 24 {
		return
	}
	flags, seq, fid := b[2], le.Uint32(b[4:]), le.Uint32(b[8:])
	if m.online != nil {
		flags = b[3] // (byte 2 says which side the packet is for)
	}
	idx, count := int(le.Uint16(b[12:])), int(le.Uint16(b[14:]))
	st := int(flags>>1) & 1
	m.rep[0]++
	if m.online != nil {
		m.watch(le.Uint32(b[16:]), int64(seq)-m.highest-1, now)
	}
	switch {
	case m.highest < 0 || m.highest-int64(seq) > 100000: // the first packet, or the game started its counter again
		m.highest = int64(seq)
		m.missing = map[uint32]*lostPacket{}
	case int64(seq) > m.highest:
		var ask []uint32
		for q := max(m.highest+1, int64(seq)-512); q < int64(seq); q++ {
			m.missing[uint32(q)] = &lostPacket{asked: now, born: now}
			ask = append(ask, uint32(q))
		}
		if !m.heavy {
			m.nack(ask)
		}
		m.highest = int64(seq)
	default:
		if p, ok := m.missing[seq]; ok {
			if q := now.Sub(p.born); m.online != nil && p.tries == 0 && q > 0 { // request to answer
				if m.rtt == 0 {
					m.rtt = q
				}
				m.rtt = (m.rtt*7 + q) / 8
			}
			delete(m.missing, seq)
			m.rep[4]++
		}
	}
	if count < 1 || count > 8192 || idx >= count || m.next[st] >= 0 && int64(fid) < m.next[st] {
		return
	}
	a := m.asm[st][fid]
	if a == nil {
		a = &frameParts{part: make([][]byte, count), key: flags&1 != 0, pts: le.Uint64(b[16:]), born: now}
		m.asm[st][fid] = a
	}
	m.max[st] = max(m.max[st], int64(fid))
	if m.next[st] >= 0 && int64(fid) > m.next[st] && m.blocked[st].IsZero() {
		m.blocked[st] = now
	}
	if len(a.part) != count || a.part[idx] != nil {
		return
	}
	a.part[idx] = append(make([]byte, 0, len(b)-24), b[24:]...)
	a.got++
	m.deliver(st, now)
}
func (m *media) deliver(st int, now time.Time) {
	if m.next[st] < 0 { // waiting for a key frame: the oldest complete one
		for f, a := range m.asm[st] {
			if a.key && a.got == len(a.part) && (m.next[st] < 0 || int64(f) < m.next[st]) {
				m.next[st] = int64(f)
			}
		}
		if m.next[st] < 0 {
			return
		}
		for f := range m.asm[st] {
			if int64(f) < m.next[st] {
				delete(m.asm[st], f)
			}
		}
	}
	for {
		a := m.asm[st][uint32(m.next[st])]
		if a == nil || a.got != len(a.part) {
			return
		}
		delete(m.asm[st], uint32(m.next[st]))
		m.next[st]++
		m.keyWait = 0
		m.blocked[st] = time.Time{}
		if m.max[st] >= m.next[st] {
			m.blocked[st] = now
		}
		if m.online != nil { // the parts are the whole message, its flags and time included
			m.emit(0x02, a.part...)
			continue
		}
		h := make([]byte, 9)
		h[0] = byte(st << 1)
		if a.key {
			h[0] |= 1
		}
		le.PutUint64(h[1:], a.pts)
		m.emit(0x02, append([][]byte{h}, a.part...)...)
	}
}

// watch: the delay and the losses of the online connection. sent: the other side's clock in ms (0: an older app or a repeat)
func (m *media) watch(sent uint32, gap int64, now time.Time) {
	if sent != 0 {
		d := int32(uint32(now.UnixMilli()) - sent)
		if m.baseAt.IsZero() {
			m.base, m.prev, m.baseAt = d, d, now
		} else if now.Sub(m.baseAt) > 10*time.Second {
			m.base, m.prev, m.baseAt = m.prev, d, now
		}
		if d-m.prev < 0 {
			m.prev = d
		}
		if d-m.base < 0 {
			m.base = d
		}
		m.delays += uint32(d - m.base)
		m.timed++
	}
	m.winGot++
	if m.highest >= 0 && gap > 0 {
		m.winNo += int(min(gap, 512))
	}
	if now.Sub(m.winAt) >= 500*time.Millisecond {
		m.heavy = m.winGot+m.winNo >= 20 && m.winNo*10 > (m.winGot+m.winNo)*3
		m.winAt, m.winGot, m.winNo = now, 0, 0
	}
}
func (m *media) housekeeping(now time.Time) {
	var ask []uint32
	drop := missDrop
	retry := max(15*time.Millisecond, m.rtt*3/2)
	if m.online != nil {
		retry = max(40*time.Millisecond, m.rtt*5/4+15*time.Millisecond)
		drop = max(missDrop, m.giveUp())
	}
	for q, p := range m.missing {
		if now.Sub(p.born) > drop {
			delete(m.missing, q)
			m.rep[1]++
		} else if !m.heavy && p.tries < 3 && now.Sub(p.asked) >= retry {
			p.asked = now
			p.tries++
			ask = append(ask, q)
		}
	}
	m.nack(ask)
	for st := 0; st < 2; st++ {
		if m.next[st] >= 0 && m.max[st] >= m.next[st] {
			a := m.asm[st][uint32(m.next[st])]
			if !m.blocked[st].IsZero() && now.Sub(m.blocked[st]) > m.giveUp() || a != nil && now.Sub(a.born) > 3*m.giveUp() {
				m.rep[2]++
				m.next[st], m.blocked[st] = -1, time.Time{}
				m.lastKey = now
				m.tx('K', 0, nil)
				m.deliver(st, now)
			}
		}
		if len(m.asm[st]) > 90 {
			for f, a := range m.asm[st] {
				if now.Sub(a.born) > time.Second {
					delete(m.asm[st], f)
				}
			}
		}
		if m.next[st] < 0 && m.max[st] >= 0 && now.Sub(m.lastKey) > max(m.keyWait, 300*time.Millisecond) {
			m.lastKey = now
			if m.online != nil {
				m.keyWait = min(2*max(m.keyWait, 300*time.Millisecond), 2400*time.Millisecond)
			}
			m.tx('K', 0, nil)
		}
	}
}
