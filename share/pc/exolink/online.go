package main

import (
	"bytes"
	"context"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.org/x/crypto/blake2b"
	"golang.org/x/crypto/chacha20poly1305"
)

// Playing over the internet (share/SPEC_ONLINE_v1.md): two apps find each other through the BitTorrent DHT (dht.go), prove the room code or the friend's key to each other,
// and send the game's picture, sound and controller through one encrypted UDP connection. No server of ours takes part.

const publicMeetingPoints = "router.bittorrent.com:6881,dht.transmissionbt.com:6881,router.utorrent.com:6881,dht.libtorrent.org:25401"

func random(n int) []byte { b := make([]byte, n); _, _ = rand.Read(b); return b }
func hash20(s string) (o [20]byte) {
	h, _ := blake2b.New(20, nil)
	h.Write([]byte(s))
	copy(o[:], h.Sum(nil))
	return
}

// elligator is the Elligator 2 map onto Curve25519, as crypto_elligator_map of Monocypher
func elligator(hidden [32]byte) []byte {
	p := new(big.Int).Sub(new(big.Int).Lsh(big.NewInt(1), 255), big.NewInt(19))
	A := big.NewInt(486662)
	be := make([]byte, 32)
	for i, v := range hidden {
		be[31-i] = v
	}
	be[0] &= 0x3f
	mod := func(x *big.Int) *big.Int { return x.Mod(x, p) }
	r := new(big.Int).SetBytes(be)
	d := mod(new(big.Int).Add(big.NewInt(1), new(big.Int).Lsh(new(big.Int).Mul(r, r), 1)))
	w := mod(new(big.Int).Mul(new(big.Int).Neg(A), new(big.Int).ModInverse(d, p)))
	e := new(big.Int).Mul(w, w) // w^3 + A w^2 + w = w (w^2 + A w + 1)
	e.Add(e, new(big.Int).Mul(A, w)).Add(e, big.NewInt(1)).Mul(e, w)
	if big.Jacobi(mod(e), p) == -1 {
		w = mod(new(big.Int).Sub(new(big.Int).Neg(w), A))
	}
	w.FillBytes(be)
	out := make([]byte, 32)
	for i, v := range be {
		out[31-i] = v
	}
	return out
}

// ---- friend codes: 80 bits of the key's fingerprint in 16 characters
const b32 = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

func friendPrint(S []byte) []byte {
	h := sha256.Sum256(append([]byte("orbitals-friend-1"), S...))
	return h[:10]
}
func friendCode(fp []byte) string {
	n, s := new(big.Int).SetBytes(fp), ""
	for i := 0; i < 16; i++ {
		if i > 0 && i%4 == 0 {
			s += "-"
		}
		s += string(b32[new(big.Int).Rsh(n, uint(75-5*i)).Uint64()&31])
	}
	return s
}
func parseFriendCode(s string) ([]byte, bool) {
	n, k := new(big.Int), 0
	for _, c := range strings.ToUpper(s) {
		switch c {
		case '-', ' ':
			continue
		case 'I', 'L':
			c = '1'
		case 'O':
			c = '0'
		}
		v := strings.IndexRune(b32, c)
		if v < 0 {
			return nil, false
		}
		n.Or(n.Lsh(n, 5), big.NewInt(int64(v)))
		k++
	}
	if k != 16 {
		return nil, false
	}
	return n.FillBytes(make([]byte, 10)), true
}

// ---- the link
type choices struct {
	got, full, share, eff bool
	ch                    string
	reached               int
	two                   bool // knows 0xC6: both directions proven
}

var chapterIDs = []string{"SettlementInterior", "FirstArrival", "MusicHulk", "ColourHulk", "GravityHulk", "PumpHulk", "CargoShip", "ShipGraveyard", "FactoryTrench", "SecretGardens", "TogenBossFight", "HangOut"}

func chapterIndex(s string) int {
	for i, c := range chapterIDs {
		if c == s {
			return i
		}
	}
	return -1
}

type onlineLink struct {
	s     *net.UDPConn
	start time.Time
	out   func(kind byte, parts ...[]byte)
	media *media
	mu    sync.Mutex // everything below
	d     *dht
	open  bool // tests at home: only the given meeting point, any address

	quick           bool
	chapter         string
	friend          []byte           // the friend's fingerprint
	fs              *ecdh.PrivateKey // this app's lasting key (friends)
	FS              []byte
	y               *ecdh.PrivateKey
	Y, sid, peerY   []byte
	tag             []byte
	tx, rx          cipher.AEAD
	ctr, top, win   uint64
	keyed, up, gone bool
	seek            bool // silent: looking for the other player at a new address (a phone that left the Wi-Fi)
	oneWay          bool // heard again, but the other player does not hear this app yet
	seekAt, asked   time.Time
	why             string // the reason the page shows
	peer            netip.AddrPort
	cand            []netip.AddrPort
	banned          map[netip.AddrPort]bool
	tries           int
	lastAuth        time.Time
	lastNew, upAt   time.Time
	looked, looking time.Time
	pausedTill      time.Time
	them            choices
	judged          bool
	heard           bool              // the game's own HELLO reached the page (or a stand-in for it)
	last            map[string][]byte // messages that are said again: nothing is sent twice by the link itself
	settings        map[string]any
}

// openOnline starts looking for the other player. code: four words, "friend:<friend code>" or "quick:<chapter>"
func openOnline(code string, key []byte, boots string, out func(byte, ...[]byte)) (*onlineLink, error) {
	l := &onlineLink{start: time.Now(), out: out, chapter: "any", banned: map[netip.AddrPort]bool{}, last: map[string][]byte{}, settings: map[string]any{}, tag: random(8), open: boots != ""}
	var err error
	if l.y, err = ecdh.X25519().NewPrivateKey(random(32)); err != nil {
		return nil, err
	}
	var keys func() [][20]byte
	secret := ""
	switch {
	case strings.HasPrefix(code, "friend:"):
		fp, ok := parseFriendCode(code[7:])
		if !ok {
			return nil, errors.New("This is not a friend code. It has 16 characters: XXXX-XXXX-XXXX-XXXX")
		}
		if l.fs, err = ecdh.X25519().NewPrivateKey(key); err != nil {
			return nil, errors.New("Your own friend code could not be read")
		}
		l.friend, l.FS, l.Y = fp, l.fs.PublicKey().Bytes(), l.y.PublicKey().Bytes()
		a, b := friendPrint(l.FS), fp
		if bytes.Equal(a, b) {
			return nil, errors.New("This is your own friend code. Ask your friend for theirs")
		}
		if bytes.Compare(a, b) > 0 {
			a, b = b, a
		}
		keys = func() [][20]byte {
			day := time.Now().Unix() / 86400
			f := func(n int64) [20]byte {
				return hash20(fmt.Sprintf("orbitals-friend-1|%s|%s|%d", hex.EncodeToString(a), hex.EncodeToString(b), n))
			}
			return [][20]byte{f(day), f(day - 1)}
		}
	case strings.HasPrefix(code, "quick:"):
		l.quick, secret = true, "quick"
		if c := code[6:]; chapterIndex(c) >= 0 {
			l.chapter = c
		}
		keys = func() [][20]byte {
			q, o := time.Now().Unix()/900, [][20]byte{}
			for _, tag := range []string{"gameshare|" + l.chapter, "lite|" + l.chapter} {
				o = append(o, hash20(fmt.Sprintf("orbitals-quick-1|%s|%d", tag, q)), hash20(fmt.Sprintf("orbitals-quick-1|%s|%d", tag, q-1)))
			}
			return o
		}
	default:
		w := strings.FieldsFunc(strings.ToLower(code), func(r rune) bool { return r == '-' || r == ' ' })
		if len(w) != 4 {
			return nil, errors.New("A room code has four words, for example kato-mire-subo-lane")
		}
		secret = strings.Join(w, "")
		k := hash20("orbitals-room-1|" + w[0] + "-" + w[1])
		keys = func() [][20]byte { return [][20]byte{k} }
	}
	if l.friend == nil {
		sid := blake2b.Sum256([]byte("orbitals-link-1"))
		l.sid = sid[:]
		h := blake2b.Sum256(append(append([]byte("orbitals-cpace-1"), l.sid...), secret...))
		g, err := ecdh.X25519().NewPublicKey(elligator(h))
		if err == nil {
			l.Y, err = l.y.ECDH(g)
		}
		if err != nil {
			return nil, err
		}
	}
	if l.s, err = net.ListenUDP("udp", nil); err != nil {
		return nil, errors.New("This computer allows no network connection for ExoLink")
	}
	_ = l.s.SetReadBuffer(4 << 20)
	l.d = newDHT(func(b []byte, to netip.AddrPort) { _, _ = l.s.WriteToUDPAddrPort(b, to) }, l.candidate, keys)
	l.media = &media{online: l, next: [2]int64{-1, -1}, max: [2]int64{-1, -1}, highest: -1, missing: map[uint32]*lostPacket{}}
	l.media.asm[0], l.media.asm[1] = map[uint32]*frameParts{}, map[uint32]*frameParts{}
	if boots == "" {
		boots = publicMeetingPoints
	}
	go func() {
		for { // until at least one is known: the computer may be offline at first, or its name service slow
			known := 0
			for _, b := range strings.Split(boots, ",") {
				host, port, err := net.SplitHostPort(b)
				n, err2 := strconv.ParseUint(port, 10, 16)
				if err != nil || err2 != nil {
					continue
				}
				c, stop := context.WithTimeout(context.Background(), 8*time.Second)
				ips, _ := net.DefaultResolver.LookupNetIP(c, "ip", host)
				stop()
				l.mu.Lock()
				for _, ip := range ips {
					l.d.boots = append(l.d.boots, netip.AddrPortFrom(ip.Unmap(), uint16(n)))
					known++
				}
				l.mu.Unlock()
			}
			l.mu.Lock()
			gone := l.gone
			l.mu.Unlock()
			if known > 0 || gone {
				return
			}
			note("meeting point: no address found yet, trying again")
			time.Sleep(3 * time.Second)
		}
	}()
	return l, nil
}

func (l *onlineLink) candidate(a netip.AddrPort) { // the meeting point found an address
	ip := a.Addr()
	if a.Port() == 0 || !ip.IsValid() || ip.IsUnspecified() || ip.IsMulticast() || !l.open && (ip.IsLoopback() || ip.IsPrivate()) {
		return
	}
	for _, c := range l.cand {
		if c == a {
			return
		}
	}
	if len(l.cand) >= 48 { // (old addresses make room for new ones)
		l.cand = l.cand[1:]
	}
	l.cand = append(l.cand, a)
	note("meeting point: a possible other player")
	l.hello()
}

func (l *onlineLink) hello() {
	b := append([]byte("ORH1"), l.Y...)
	if l.friend != nil {
		b = append(append([]byte("ORF1"), l.Y...), l.FS...)
	}
	b = append(b, l.tag...)
	if l.peer.IsValid() {
		_, _ = l.s.WriteToUDPAddrPort(b, l.peer)
	}
	if !l.up || l.seek {
		for _, c := range l.cand {
			if c != l.peer && !l.banned[c] {
				_, _ = l.s.WriteToUDPAddrPort(b, c)
			}
		}
	}
}

func (l *onlineLink) seal(msg []byte) {
	if !l.keyed || len(msg) > 2048 {
		return
	}
	l.ctr++
	nonce := make([]byte, 24)
	le.PutUint64(nonce, l.ctr)
	c := l.tx.Seal(nil, nonce, msg, []byte{0xD1}) // ciphertext, then the 16 bytes of the MAC; on the wire the MAC comes first
	b := append([]byte{0xD1}, nonce[:8]...)
	b = append(append(b, c[len(msg):]...), c[:len(msg)]...)
	_, _ = l.s.WriteToUDPAddrPort(b, l.peer)
	if l.seek && (len(msg) == 1 || msg[0] == 0xC6) {
		for _, c := range l.cand {
			if c != l.peer && !l.banned[c] {
				_, _ = l.s.WriteToUDPAddrPort(b, c)
			}
		}
	}
}

func (l *onlineLink) derive(E, S []byte) bool {
	pub := func(b []byte) *ecdh.PublicKey { p, _ := ecdh.X25519().NewPublicKey(b); return p }
	lo := bytes.Compare(l.Y, E) < 0
	var K, tr []byte
	order := func(a, b []byte) []byte {
		if lo {
			return append(append([]byte{}, a...), b...)
		}
		return append(append([]byte{}, b...), a...)
	}
	if l.friend == nil {
		k, err := l.y.ECDH(pub(E)) // (an error: a point of low order)
		if err != nil {
			return false
		}
		K, tr = k, append(append([]byte{}, l.sid...), order(l.Y, E)...)
	} else {
		lo = bytes.Compare(l.FS, S) < 0
		a, e1 := l.y.ECDH(pub(E))
		b, e2 := l.fs.ECDH(pub(S))
		es, e3 := l.y.ECDH(pub(S)) // this app's passing key with the friend's lasting key
		se, e4 := l.fs.ECDH(pub(E))
		if e1 != nil || e2 != nil || e3 != nil || e4 != nil {
			return false
		}
		h := blake2b.Sum256(append(append(a, b...), order(es, se)...))
		K = h[:]
		tr = append([]byte("orbitals-friend-kx-1"), order(append(append([]byte{}, l.FS...), l.Y...), append(append([]byte{}, S...), E...))...)
	}
	h, _ := blake2b.New512(K)
	h.Write(tr)
	okm := h.Sum(nil)
	mine, theirs := okm[:32], okm[32:]
	if !lo {
		mine, theirs = theirs, mine
	}
	l.tx, _ = chacha20poly1305.NewX(mine)
	l.rx, _ = chacha20poly1305.NewX(theirs)
	l.peerY, l.keyed, l.up, l.ctr, l.top, l.win = append([]byte{}, E...), true, false, 0, 0, 0
	return true
}

func (l *onlineLink) fresh(c uint64) bool { // no packet counts twice
	if c > l.top {
		if d := c - l.top; d >= 64 {
			l.win = 0
		} else {
			l.win <<= d
		}
		l.win |= 1
		l.top = c
		return true
	}
	d := l.top - c
	if d >= 64 || l.win>>d&1 == 1 {
		return false
	}
	l.win |= 1 << d
	return true
}

// keepPlace: how long a silent partner cannot be replaced. In Quick Match anybody may say hello; a room or friend code proves who it is
func (l *onlineLink) keepPlace() time.Duration {
	if l.quick {
		return 45 * time.Second
	}
	return 5 * time.Second
}

// hear: 0xC6 <bits>: 1 "I hear you", 2 "I am asking". A changed network can carry packets one way only, so the search ends when the other player says that it hears this app
func (l *onlineLink) hear(now time.Time, asking bool) {
	m := []byte{0xC6, 0}
	if now.Sub(l.lastAuth) < 2*time.Second {
		m[1] = 1
	}
	if asking {
		m[1] |= 2
	}
	l.asked = now
	l.seal(m)
}

// look: nothing heard for a while. This app announces and searches again and sends sealed packets to every address known; the one that answers is the new way (the keys stay)
func (l *onlineLink) look(now time.Time) {
	if !l.seek {
		l.seek, l.oneWay, l.seekAt = true, false, now
		for _, s := range l.d.searches {
			s.next = now
		}
		note("online: silent, looking for the other player at a new address")
		l.say("Connection interrupted. Reconnecting\u2026")
	}
	l.d.tick(now)
	if now.Sub(l.looked) >= 500*time.Millisecond {
		l.looked = now
		l.seal([]byte{'K'})
		l.hear(now, true)
		if !l.quick || now.Sub(l.lastAuth) > l.keepPlace() {
			l.hello()
		}
	}
}

func (l *onlineLink) gotHello(b []byte, from netip.AddrPort, now time.Time) {
	E, S := b[4:36], []byte(nil)
	if l.friend != nil {
		if len(b) != 76 || string(b[:4]) != "ORF1" {
			return
		}
		if S = b[36:68]; !bytes.Equal(friendPrint(S), l.friend) {
			return
		}
	} else if len(b) != 44 || string(b[:4]) != "ORH1" {
		return
	}
	switch {
	case bytes.Equal(E, l.Y): // our own
	case l.keyed && bytes.Equal(E, l.peerY): // the other side has not heard us yet
		if !l.up {
			l.hello()
			l.seal([]byte{'K'})
		}
	case l.up && now.Sub(l.lastAuth) < l.keepPlace(): // only a silent link may be replaced
	case l.tries >= 30:
		l.stop("Too many devices used a wrong room code. Please make a new code.")
	case now.Sub(l.lastNew) >= time.Second || !l.keyed:
		l.lastNew = now
		l.tries++
		old := l.peer
		if l.peer = from; !l.derive(E, S) {
			l.peer = old
			return
		}
		l.hello()
		l.seal([]byte{'K'})
	}
}

func (l *onlineLink) gotData(b []byte, from netip.AddrPort, now time.Time) {
	nonce := make([]byte, 24)
	copy(nonce, b[1:9])
	m, err := l.rx.Open(nil, nonce, append(append([]byte{}, b[25:]...), b[9:25]...), b[:1])
	if err != nil || !l.fresh(le.Uint64(b[1:9])) || len(m) == 0 {
		return
	}
	hears := -1
	if m[0] == 0xC6 && len(m) == 2 {
		hears = int(m[1])
	}
	if l.seek && l.up && l.them.two && !(hears > 0 && hears&1 != 0) {
		if !l.oneWay {
			l.oneWay, l.looked = true, time.Time{}
			note("online: the other player is heard again; waiting until they hear this app")
		}
	} else if l.seek {
		l.seek = false
		note("online: the other player answers again after %.1f s", now.Sub(l.seekAt).Seconds()+2.5)
		if l.up && l.pausedTill.IsZero() {
			l.say("Connected again")
		}
	}
	l.lastAuth, l.peer = now, from
	if !l.up {
		l.up, l.tries, l.upAt, l.them, l.judged = true, 0, now, choices{}, false
		note("online: connected to the other player")
	}
	switch {
	case m[0] == 0xC1:
		l.judge(string(m[1:]))
	case hears >= 0:
		if hears&2 != 0 && !l.seek && now.Sub(l.asked) > 100*time.Millisecond {
			l.hear(now, false)
		}
	case m[0] == 0xC3: // the other device is in the background for a while
		f := fields(string(m[1:]))
		if f["paused"] == "1" {
			s, _ := strconv.Atoi(f["hold"])
			if l.pausedTill.IsZero() {
				l.say("The other player has paused. Please wait\u2026")
			}
			l.pausedTill = now.Add(time.Duration(min(max(s, 15), 120)) * time.Second)
		} else if f["paused"] == "0" && !l.pausedTill.IsZero() {
			l.pausedTill = time.Time{}
			l.say("The other player is back")
		}
	case m[0] == 0xD5 && len(m) >= 4 && m[2] == 0:
		if m[1] == 'V' {
			l.media.mu.Lock()
			l.media.packet(m, now)
			l.media.mu.Unlock()
		} else if m[1] == 'C' && len(m) >= 5 {
			if m[4] == 0x01 {
				l.heard = true
			}
			if m[4] == 0x04 {
				l.out(0x04, l.pong(m[5:]))
			} else {
				l.out(m[4], m[5:])
			}
		} else {
			return
		}
		if !l.heard { // the game's first message was lost: the page needs one to begin
			l.heard = true
			l.out(0x01, []byte("{}"))
		}
	}
}

func fields(s string) map[string]string {
	o := map[string]string{}
	for _, f := range strings.Fields(s) {
		if k, v, ok := strings.Cut(f, "="); ok {
			o[k] = v
		}
	}
	return o
}

// judge: this app has no game, so the other player must run one and share it; in Quick Match the chapter must fit as well
func (l *onlineLink) judge(s string) {
	if l.judged {
		return
	}
	f := fields(s)
	l.judged = true
	l.them = choices{got: true, full: f["full"] != "0", share: f["share"] == "1", eff: f["eff"] == "1", ch: f["ch"], two: f["two"] == "1"}
	l.them.reached, _ = strconv.Atoi(f["reached"])
	why := ""
	mine, theirs := chapterIndex(l.chapter), chapterIndex(l.them.ch)
	switch {
	case !l.them.full:
		why = "The other player uses ExoLink too. One of you needs the game."
	case !l.them.share || l.them.eff:
		why = "Ask the other player to switch on \"Share my picture online\"."
	case mine >= 0 && (theirs >= 0 && theirs != mine || l.them.reached <= mine):
		why = "The other player has not reached this chapter."
	}
	if why == "" {
		return
	}
	note("online: this pair cannot play: %s", why)
	if !l.quick {
		l.stop(why)
		return
	}
	l.banned[l.peer] = true
	l.up, l.keyed, l.peer = false, false, netip.AddrPort{}
}

func (l *onlineLink) say(s string) { l.out(0xF0, []byte(s)) } // (a message of this program to its page)
func (l *onlineLink) stop(why string) {
	if !l.gone {
		l.gone, l.why = true, why
	}
}
func (l *onlineLink) close() { l.mu.Lock(); l.stop(""); l.mu.Unlock(); l.s.Close() }

// send: a message of the page to the game. What a lost packet would leave wrong is kept and said again (repeat)
func (l *onlineLink) send(kind byte, body []byte) error {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.gone {
		return errors.New("closed")
	}
	switch {
	case kind == 0x11:
		l.last["pad"] = append([]byte{kind}, body...)
	case kind == 0x15 && (len(body) == 5 || len(body) == 6):
		l.last["view"+string('0'+rune(body[4]&1))] = append([]byte{kind}, body...)
	case kind == 0x14:
		var o map[string]any
		if json.Unmarshal(body, &o) == nil {
			for k, v := range o {
				l.settings[k] = v
			}
			b, _ := json.Marshal(l.settings)
			l.last["settings"] = append([]byte{kind}, b...)
		}
	}
	l.control(append([]byte{kind}, body...))
	return nil
}
func (l *onlineLink) control(m []byte) {
	if l.up {
		l.seal(append([]byte{0xD5, 'C', 1, 0}, m...))
	}
}

func (l *onlineLink) run() error {
	defer l.s.Close()
	start := l.start
	var hello, keep, tick, pad time.Time
	buf := make([]byte, 4096)
	for {
		_ = l.s.SetReadDeadline(time.Now().Add(5 * time.Millisecond))
		n, from, err := l.s.ReadFromUDPAddrPort(buf)
		now := time.Now()
		l.mu.Lock()
		if err == nil && n > 0 {
			from = netip.AddrPortFrom(from.Addr().Unmap(), from.Port())
			switch b := buf[:n]; {
			case b[0] == 'd':
				l.d.packet(b, from, now)
			case (n == 44 || n == 76) && b[0] == 'O' && !l.banned[from]:
				l.gotHello(b, from, now)
			case b[0] == 0xD1 && n >= 26 && l.keyed:
				l.gotData(b, from, now)
			}
		} else if ne, ok := err.(net.Error); err != nil && (!ok || !ne.Timeout()) && !l.gone {
			l.mu.Unlock()
			time.Sleep(5 * time.Millisecond)
			l.mu.Lock()
		}
		if !l.up {
			l.seek = false
			if now.Sub(tick) >= 100*time.Millisecond {
				tick = now
				l.d.tick(now)
			}
			if now.Sub(hello) >= 250*time.Millisecond {
				hello = now
				l.hello()
			}
			if now.Sub(start) > 5*time.Minute {
				l.stop("No one was found. Check the code, and that the other player has started the game.")
			}
		} else {
			if now.Sub(keep) >= time.Second {
				keep = now
				l.seal([]byte{'K'})
				if now.Sub(l.upAt) < 10*time.Second {
					l.seal([]byte("\xc1v1 full=0 share=0 eff=0 ch=" + l.chapter + " reached=0 step=0 max=0 cp=- two=1"))
				}
				if !l.heard {
					l.control(append([]byte{0x10}, "ExoLink on a computer"...))
				}
				for _, k := range []string{"view0", "view1", "settings"} {
					if m := l.last[k]; m != nil {
						l.control(m)
					}
				}
				var p [9]byte
				p[0] = 0x13
				le.PutUint64(p[1:], uint64(now.Sub(start).Microseconds()))
				l.control(p[:])
			}
			if m := l.last["pad"]; m != nil && now.Sub(pad) >= 100*time.Millisecond {
				pad = now
				l.control(m)
			}
			l.media.mu.Lock()
			l.media.housekeeping(now)
			l.media.report(now)
			l.media.mu.Unlock()
			if (l.seek || now.Sub(l.lastAuth) > 2500*time.Millisecond) && now.Sub(l.looking) >= 100*time.Millisecond {
				l.looking = now
				l.look(now)
			}
			if !l.pausedTill.IsZero() && now.After(l.pausedTill) {
				l.pausedTill = time.Time{}
			}
			if l.pausedTill.IsZero() && (now.Sub(l.lastAuth) > 60*time.Second || l.seek && now.Sub(l.seekAt) > 60*time.Second) {
				l.stop("The connection to the other player was lost.")
			}
		}
		gone, why := l.gone, l.why
		l.mu.Unlock()
		if gone {
			return errors.New(why)
		}
	}
}

// pong: the round trip in microseconds, as the local connection hands it to the page
func (l *onlineLink) pong(body []byte) []byte {
	var b [8]byte
	if len(body) >= 8 {
		le.PutUint64(b[:], uint64(time.Since(l.start).Microseconds())-le.Uint64(body))
	}
	return b[:]
}
