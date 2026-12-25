package main

import (
	"bytes"
	"encoding/hex"
	"net/netip"
	"os"
	"strconv"
	"sync"
	"testing"
	"time"
)

func TestFriendCode(t *testing.T) {
	fp, _ := hex.DecodeString("0123456789abcdef0011")
	c := friendCode(fp)
	back, ok := parseFriendCode(c)
	if !ok || !bytes.Equal(fp, back) {
		t.Fatal(c, back)
	}
	for _, bad := range []string{"", "ABCD", c + "0", "UUUU-UUUU-UUUU-UUUU"} {
		if _, ok := parseFriendCode(bad); ok {
			t.Fatal("accepted", bad)
		}
	}
}

func TestBencodeNeverPanics(t *testing.T) {
	good := bencode(nil, map[string]any{"t": "aa", "r": map[string]any{"id": string(make([]byte, 20)), "values": []string{"123456"}}})
	d := newDHT(nil, nil, nil)
	for i := range good {
		d.packet(good[:i], d.addrForTest(), time.Now())
		b := append([]byte{}, good...)
		b[i] ^= 0x55
		d.packet(b, d.addrForTest(), time.Now())
	}
	if v, rest, err := bdecode(good, 0); err != nil || len(rest) != 0 || len(v.(map[string]any)) != 2 {
		t.Fatal(v, rest, err)
	}
}

// TestAgainstHost needs a host of the C code (EXO_CODE, EXO_MEET, optional EXO_KEY): every frame must arrive whole
func TestAgainstHost(t *testing.T) {
	code := os.Getenv("EXO_CODE")
	if code == "" {
		t.Skip("no host given")
	}
	key := random(32)
	if f := os.Getenv("EXO_KEY"); f != "" {
		key, _ = os.ReadFile(f)
	}
	secs := 14
	if v, err := strconv.Atoi(os.Getenv("EXO_SECS")); err == nil {
		secs = v
	}
	var mu sync.Mutex
	kinds, bad, said := map[byte]int{}, 0, ""
	var first time.Time
	t0 := time.Now()
	l, err := openOnline(code, key, os.Getenv("EXO_MEET"), func(kind byte, parts ...[]byte) {
		b := bytes.Join(parts, nil)
		mu.Lock()
		defer mu.Unlock()
		kinds[kind]++
		if kind == 0xF0 {
			said += string(b)
		}
		if kind == 2 {
			if first.IsZero() {
				first = time.Now()
			}
			i := int(le.Uint64(b[1:])) / 33333
			for k := 9; k < len(b); k++ {
				if b[k] != byte(k*31+i+int(b[0]>>1&1)) {
					bad++
					break
				}
			}
		}
	})
	if err != nil {
		t.Fatal(err)
	}
	_ = l.send(0x15, []byte{0, 5, 0xd0, 2, 0})
	_ = l.send(0x14, []byte(`{"pan":0}`))
	_ = l.send(0x14, []byte(`{"fov":1.2}`))
	pad := make([]byte, 24)
	pad[0] = 1
	_ = l.send(0x11, pad)
	go func() { time.Sleep(time.Duration(secs) * time.Second); l.close() }()
	err = l.run()
	mu.Lock()
	defer mu.Unlock()
	t.Logf("first frame after %.1f s; messages %v; damaged %d; ended: %v; said %q", first.Sub(t0).Seconds(), kinds, bad, err, said)
	if os.Getenv("EXO_REFUSED") != "" {
		if kinds[2] != 0 {
			t.Fatal("this pair must not play")
		}
		return
	}
	if kinds[2] < 60 || bad > 0 || kinds[1] == 0 || kinds[4] == 0 {
		t.Fatal("not enough arrived")
	}
}

func (d *dht) addrForTest() (a netip.AddrPort) { return netip.MustParseAddrPort("127.0.0.1:1") }
