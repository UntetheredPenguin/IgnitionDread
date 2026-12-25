package main

import (
	"bytes"
	"crypto/rand"
	"errors"
	"net/netip"
	"sort"
	"strconv"
	"time"
)

// The meeting point (SPEC_ONLINE_v1.md, section 2): the BitTorrent DHT (BEP 5, IPv6: BEP 32), as a read-only client (BEP 43) on the link's own socket.
// Each round looks for the nodes nearest to a key, asks them who else announced it, and announces this app there.

// ---- bencoding: string = []byte, integer = int64, list = []any, dictionary = map[string]any
var errBencode = errors.New("bad bencoding")

func bdecode(b []byte, depth int) (any, []byte, error) {
	if len(b) == 0 || depth > 8 {
		return nil, nil, errBencode
	}
	switch c := b[0]; {
	case c == 'i':
		e := bytes.IndexByte(b, 'e')
		if e < 0 || e > 21 {
			return nil, nil, errBencode
		}
		v, err := strconv.ParseInt(string(b[1:e]), 10, 64)
		return v, b[e+1:], err
	case c == 'l':
		out := []any{}
		for b = b[1:]; len(b) > 0 && b[0] != 'e'; {
			v, rest, err := bdecode(b, depth+1)
			if err != nil {
				return nil, nil, err
			}
			out, b = append(out, v), rest
		}
		if len(b) == 0 {
			return nil, nil, errBencode
		}
		return out, b[1:], nil
	case c == 'd':
		out := map[string]any{}
		for b = b[1:]; len(b) > 0 && b[0] != 'e'; {
			k, rest, err := bdecode(b, depth+1)
			if err != nil {
				return nil, nil, err
			}
			ks, ok := k.([]byte)
			if !ok {
				return nil, nil, errBencode
			}
			v, rest, err := bdecode(rest, depth+1)
			if err != nil {
				return nil, nil, err
			}
			out[string(ks)], b = v, rest
		}
		if len(b) == 0 {
			return nil, nil, errBencode
		}
		return out, b[1:], nil
	case c >= '0' && c <= '9':
		k := bytes.IndexByte(b, ':')
		if k < 0 || k > 5 {
			return nil, nil, errBencode
		}
		n, err := strconv.Atoi(string(b[:k]))
		if err != nil || n > len(b)-k-1 {
			return nil, nil, errBencode
		}
		return b[k+1 : k+1+n], b[k+1+n:], nil
	}
	return nil, nil, errBencode
}

func bencode(out []byte, v any) []byte {
	switch x := v.(type) {
	case int:
		return append(strconv.AppendInt(append(out, 'i'), int64(x), 10), 'e')
	case string:
		return append(append(strconv.AppendInt(out, int64(len(x)), 10), ':'), x...)
	case []byte:
		return bencode(out, string(x))
	case []string:
		out = append(out, 'l')
		for _, s := range x {
			out = bencode(out, s)
		}
		return append(out, 'e')
	case map[string]any:
		ks := make([]string, 0, len(x))
		for k := range x {
			ks = append(ks, k)
		}
		sort.Strings(ks)
		out = append(out, 'd')
		for _, k := range ks {
			out = bencode(bencode(out, k), x[k])
		}
		return append(out, 'e')
	}
	panic("bencode")
}

// ---- searching
const dhtWait, dhtTries, dhtNear, dhtAtOnce = 2 * time.Second, 2, 8, 4

type dhtNode struct {
	id    [20]byte
	addr  netip.AddrPort
	boot  bool // a first address: its id is not known yet
	asked time.Time
	tries int
	done  bool // it answered
	token []byte
}
type dhtSearch struct {
	key   [20]byte
	v6    bool
	nodes []*dhtNode // nearest first
	next  time.Time  // when the next round begins (while none runs)
	runs  bool
}
type dhtAsk struct {
	s *dhtSearch
	n *dhtNode
	t time.Time
}
type dht struct {
	id       [20]byte
	send     func([]byte, netip.AddrPort)
	found    func(netip.AddrPort)
	keys     func() [][20]byte // the keys of this moment (some change with the time)
	boots    []netip.AddrPort
	searches []*dhtSearch
	asks     map[string]dhtAsk
	tid      uint16
	rounds   int
}

func newDHT(send func([]byte, netip.AddrPort), found func(netip.AddrPort), keys func() [][20]byte) *dht {
	d := &dht{send: send, found: found, keys: keys, asks: map[string]dhtAsk{}}
	_, _ = rand.Read(d.id[:])
	return d
}

func nearer(key, a, b [20]byte) bool {
	for i := range key {
		if x, y := a[i]^key[i], b[i]^key[i]; x != y {
			return x < y
		}
	}
	return false
}

func (s *dhtSearch) add(n *dhtNode) {
	for _, o := range s.nodes {
		if o.addr == n.addr || !n.boot && !o.boot && o.id == n.id {
			return
		}
	}
	s.nodes = append(s.nodes, n)
	s.sort()
}
func (s *dhtSearch) sort() {
	sort.SliceStable(s.nodes, func(i, j int) bool {
		a, b := s.nodes[i], s.nodes[j]
		if a.boot != b.boot {
			return a.boot
		}
		return nearer(s.key, a.id, b.id)
	})
	if len(s.nodes) > 64 {
		s.nodes = s.nodes[:64]
	}
}

func (d *dht) query(s *dhtSearch, n *dhtNode, q string, a map[string]any, now time.Time) {
	d.tid++
	t := string([]byte{byte(d.tid >> 8), byte(d.tid)})
	a["id"] = d.id[:]
	if q == "get_peers" {
		d.asks[t] = dhtAsk{s, n, now}
	}
	d.send(bencode(nil, map[string]any{"t": t, "y": "q", "q": q, "a": a, "ro": 1}), n.addr)
}

// tick runs about ten times a second while the other player is being looked for
func (d *dht) tick(now time.Time) {
	for t, a := range d.asks {
		if now.Sub(a.t) > 3*dhtWait {
			delete(d.asks, t)
		}
	}
	keys := d.keys()
	keep := d.searches[:0]
	for _, s := range d.searches { // a key whose time is over
		for _, k := range keys {
			if k == s.key {
				keep = append(keep, s)
				break
			}
		}
	}
	d.searches = keep
	for _, k := range keys {
		for _, v6 := range []bool{false, true} {
			have := false
			for _, s := range d.searches {
				have = have || s.key == k && s.v6 == v6
			}
			if !have {
				d.searches = append(d.searches, &dhtSearch{key: k, v6: v6, next: now})
			}
		}
	}
	for _, s := range d.searches {
		if s.runs {
			d.step(s, now)
		} else if !now.Before(s.next) {
			d.begin(s)
		}
	}
}

func (d *dht) begin(s *dhtSearch) { // the nodes that answered last time are asked again, then the first addresses
	old := s.nodes
	s.nodes = nil
	good := 0
	for _, n := range old {
		if n.done && good < 2*dhtNear {
			s.nodes = append(s.nodes, &dhtNode{id: n.id, addr: n.addr})
			good++
		}
	}
	if good < dhtNear {
		for _, b := range d.boots {
			if b.Addr().Is4() != s.v6 {
				s.add(&dhtNode{addr: b, boot: true})
			}
		}
	}
	s.runs = len(s.nodes) > 0
}

func (d *dht) step(s *dhtSearch, now time.Time) {
	out, near, open := 0, 0, false
	alive := s.nodes[:0]
	for _, n := range s.nodes {
		if n.done || n.tries < dhtTries || now.Sub(n.asked) < dhtWait {
			alive = append(alive, n)
			if !n.done && n.tries > 0 && now.Sub(n.asked) < dhtWait {
				out++
			}
		}
	}
	s.nodes = alive
	for _, n := range s.nodes {
		if near == dhtNear {
			break
		}
		if !n.boot {
			near++
		}
		if n.done {
			continue
		}
		open = true
		if out < dhtAtOnce && now.Sub(n.asked) >= dhtWait && n.tries < dhtTries {
			n.asked = now
			n.tries++
			out++
			a := map[string]any{"info_hash": s.key[:]}
			if s.v6 {
				a["want"] = []string{"n6"}
			} else {
				a["want"] = []string{"n4"}
			}
			d.query(s, n, "get_peers", a, now)
		}
	}
	if open {
		return
	}
	told := 0
	for _, n := range s.nodes {
		if n.done && n.token != nil && told < dhtNear {
			told++
			d.query(s, n, "announce_peer", map[string]any{"info_hash": s.key[:], "implied_port": 1, "port": 1, "token": n.token}, now)
		}
	}
	s.runs = false
	s.next = now.Add(5 * time.Second)
	if d.rounds++; d.rounds <= 4 {
		note("meeting point: a search round ended, announced at %d places", told)
	}
}

func compactAddr(b []byte) netip.AddrPort {
	a, _ := netip.AddrFromSlice(b[:len(b)-2])
	return netip.AddrPortFrom(a.Unmap(), uint16(b[len(b)-2])<<8|uint16(b[len(b)-1]))
}

func (d *dht) packet(b []byte, from netip.AddrPort, now time.Time) {
	v, _, err := bdecode(b, 0)
	m, ok := v.(map[string]any)
	if err != nil || !ok {
		return
	}
	t, _ := m["t"].([]byte)
	r, _ := m["r"].(map[string]any)
	a, ok := d.asks[string(t)]
	if !ok || a.n.addr != from {
		return
	}
	delete(d.asks, string(t))
	id, _ := r["id"].([]byte)
	if len(id) != 20 { // an error message: this node does not help
		a.n.tries = dhtTries
		a.n.asked = now.Add(-dhtWait)
		return
	}
	copy(a.n.id[:], id)
	a.n.boot, a.n.done = false, true
	if tok, ok := r["token"].([]byte); ok && len(tok) < 200 {
		a.n.token = append([]byte(nil), tok...)
	}
	a.s.sort()
	if vals, ok := r["values"].([]any); ok {
		for _, x := range vals {
			if p, ok := x.([]byte); ok && (len(p) == 6 || len(p) == 18) {
				d.found(compactAddr(p))
			}
		}
	}
	name, size := "nodes", 26
	if a.s.v6 {
		name, size = "nodes6", 38
	}
	list, _ := r[name].([]byte)
	for k := 0; len(list) >= size && k < 32; k++ {
		n := &dhtNode{addr: compactAddr(list[20:size])}
		copy(n.id[:], list[:20])
		if n.addr.Port() != 0 && n.id != d.id {
			a.s.add(n)
		}
		list = list[size:]
	}
}
