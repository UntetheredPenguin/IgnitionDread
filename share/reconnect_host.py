#!/usr/bin/env python3
"""A fake game host that drops its client, to test the lite apps' reconnecting: python3 share/reconnect_host.py [port]   (needs av, numpy)
0-6 s streaming | connection reset, host still there -> must come back | 6 s | reset and refusing for 1.5 s -> must come back | 6 s | silent for 5 s, connection open ->
must notice and come back | 6 s | gone for good -> the client must return to its menu. Prints each connection with its time; exit 0 when all three came back."""
import json, os, socket, struct, sys, threading, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def encode(n, size=(640, 360)):
    import av, numpy as np, fractions
    c = av.CodecContext.create('libx264', 'w'); c.width, c.height = size; c.pix_fmt = 'yuv420p'; c.time_base = fractions.Fraction(1, 30)
    c.options = {'tune': 'zerolatency', 'preset': 'ultrafast', 'x264-params': 'annexb=1:repeat-headers=1:keyint=30'}; out = []
    for i in range(n):
        im = np.zeros((size[1], size[0], 3), 'uint8'); im[:, :, 1] = 90; im[:, (i * 8) % size[0]:(i * 8) % size[0] + 40] = 255
        out += [(bool(p.is_keyframe), bytes(p)) for p in c.encode(av.VideoFrame.from_ndarray(im, format='rgb24'))]
    return out


class FakeHost:
    def __init__(self, port=0, say=print):
        self.vid = encode(90); self.say = say; self.port = port; self.t0 = time.time(); self.conns = []; self.l = None; self.cur = None; self.mute = False; self.seen = []; self.listen()

    def listen(self):
        self.l = socket.socket(); self.l.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); self.l.bind(('', self.port)); self.port = self.l.getsockname()[1]; self.l.listen(4)
        threading.Thread(target=self.accept, args=(self.l,), daemon=True).start()

    def accept(self, l):
        while True:
            try:
                s, a = l.accept()
            except OSError:
                return
            self.conns.append(time.time()); self.say(f'{time.time() - self.t0:6.1f} s  client connected (#{len(self.conns)})', flush=True); self.cur = s; self.mute = False
            threading.Thread(target=self.rx, args=(s,), daemon=True).start(); threading.Thread(target=self.tx, args=(s,), daemon=True).start()

    def msg(self, s, t, p):
        s.sendall(struct.pack('<IB', 1 + len(p), t) + p)

    def rx(self, s):
        try:
            while True:
                b = b''
                while len(b) < 4:
                    c = s.recv(4 - len(b))
                    if not c:
                        return
                    b += c
                n, = struct.unpack('<I', b); m = b''
                while len(m) < n:
                    c = s.recv(n - len(m))
                    if not c:
                        return
                    m += c
                self.seen.append((len(self.conns), m[0]))
                if m[0] == 0x13 and not self.mute:
                    self.msg(s, 0x04, m[1:9] + bytes(8))
        except OSError:
            pass

    def tx(self, s):
        try:
            self.msg(s, 0x01, json.dumps(dict(v=1, game='Orbitals', codec='h264', width=640, height=360, fps=30)).encode()); f = 0
            while True:
                if not self.mute:
                    k, d = self.vid[f % 90]; self.msg(s, 0x02, bytes([k]) + struct.pack('<Q', f * 33333) + d); f += 1
                time.sleep(1 / 30)
        except OSError:
            pass

    def drop(self):
        self.cur.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack('ii', 1, 0)); self.cur.close()   # a reset, at once

    def unlisten(self):
        self.l.shutdown(socket.SHUT_RDWR) if sys.platform.startswith('linux') else None; self.l.close()

    def back(self, what, t, n, limit=9):
        while len(self.conns) <= n and time.time() - t < limit:
            time.sleep(0.05)
        ok = len(self.conns) > n; self.say(('PASS ' if ok else 'FAIL ') + what, f'back after {self.conns[n] - t:.1f} s' if ok else 'did not come back', flush=True); return ok

    def scenario(self, play=6):
        t = time.time()
        while not self.conns and time.time() - t < 60:
            time.sleep(0.05)
        if not self.conns:
            self.say('FAIL no client'); return False
        ok = True
        time.sleep(play); n = len(self.conns); self.drop(); ok &= self.back('connection reset', time.time(), n)
        time.sleep(play); n = len(self.conns); self.unlisten(); self.drop(); t = time.time(); time.sleep(1.5); self.listen(); ok &= self.back('reset, host away for 1.5 s', t, n)
        time.sleep(play); n = len(self.conns); self.mute = True; ok &= self.back('host silent', time.time(), n)
        time.sleep(play); n = len(self.conns); self.unlisten(); self.drop(); self.gone = time.time(); self.say(f'{self.gone - self.t0:6.1f} s  gone for good', flush=True); return ok


if __name__ == '__main__':
    h = FakeHost(int(sys.argv[1]) if len(sys.argv) > 1 else 47811); print('listening on', h.port, flush=True); sys.exit(not h.scenario())
