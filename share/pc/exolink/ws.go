package main

import (
	"bufio"
	"crypto/sha1"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"
)

// A small WebSocket server (RFC 6455): only what our own page needs, on this computer only.
type wsConn struct {
	c  net.Conn
	r  *bufio.Reader
	mu sync.Mutex
}

func wsAccept(w http.ResponseWriter, r *http.Request) (*wsConn, error) {
	key := r.Header.Get("Sec-WebSocket-Key")
	h, ok := w.(http.Hijacker)
	if !strings.EqualFold(r.Header.Get("Upgrade"), "websocket") || key == "" || !ok {
		http.Error(w, "websocket only", 400)
		return nil, errors.New("not a websocket")
	}
	c, rw, err := h.Hijack()
	if err != nil {
		return nil, err
	}
	s := sha1.Sum([]byte(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"))
	_, err = c.Write([]byte("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: " + base64.StdEncoding.EncodeToString(s[:]) + "\r\n\r\n"))
	if err != nil {
		c.Close()
		return nil, err
	}
	return &wsConn{c: c, r: rw.Reader}, nil
}

func (w *wsConn) write(op byte, parts ...[]byte) error {
	n := 0
	for _, p := range parts {
		n += len(p)
	}
	b := make([]byte, 0, 10+n)
	b = append(b, 0x80|op)
	switch {
	case n < 126:
		b = append(b, byte(n))
	case n < 65536:
		b = append(b, 126, byte(n>>8), byte(n))
	default:
		b = append(b, 127)
		b = binary.BigEndian.AppendUint64(b, uint64(n))
	}
	for _, p := range parts {
		b = append(b, p...)
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	_ = w.c.SetWriteDeadline(time.Now().Add(5 * time.Second))
	_, err := w.c.Write(b)
	return err
}

// closeWith tells the page why (at most 120 bytes).
func (w *wsConn) closeWith(why string) {
	if len(why) > 120 {
		why = why[:120]
	}
	_ = w.write(8, []byte{0x0f, 0xa0}, []byte(why)) // code 4000
	time.Sleep(50 * time.Millisecond)
	w.c.Close()
}

func (w *wsConn) read() ([]byte, error) {
	for {
		var h [2]byte
		if _, err := io.ReadFull(w.r, h[:]); err != nil {
			return nil, err
		}
		n := uint64(h[1] & 127)
		if n == 126 {
			var x [2]byte
			if _, err := io.ReadFull(w.r, x[:]); err != nil {
				return nil, err
			}
			n = uint64(binary.BigEndian.Uint16(x[:]))
		}
		if h[0]&0x80 == 0 || h[1]&0x80 == 0 || n > 65535 { // the page sends short, whole, masked messages
			return nil, errors.New("unexpected websocket frame")
		}
		var mask [4]byte
		if _, err := io.ReadFull(w.r, mask[:]); err != nil {
			return nil, err
		}
		b := make([]byte, n)
		if _, err := io.ReadFull(w.r, b); err != nil {
			return nil, err
		}
		for i := range b {
			b[i] ^= mask[i&3]
		}
		switch h[0] & 15 {
		case 1, 2:
			return b, nil
		case 8:
			return nil, io.EOF
		case 9:
			if err := w.write(10, b); err != nil {
				return nil, err
			}
		}
	}
}
