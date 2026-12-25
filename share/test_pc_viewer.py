#!/usr/bin/env python3
"""Test of share/pc/orbitals_viewer.py against a fake host on this computer (no game): needs av, numpy.

Checks: every frame arrives byte for byte over UDP with 0 / 5 / 20 % of first sends dropped; packets lost for good skip to a key frame and never pass on a broken or
out-of-order frame; TCP only when the host offers no UDP; both streams decode; rumble, layout and sound arrive."""
import collections, json, os, random, socket, struct, sys, threading, time
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), 'pc'))
import orbitals_viewer as v
FAILS = 0


def check(name, ok, info=''):
    global FAILS
    FAILS += not ok; print(('PASS ' if ok else 'FAIL ') + name, info, flush=True)


class Host:
    """UDP side of the host: sends frames as packets, answers hellos and re-requests. drop: share of first sends; dead: sequence numbers never delivered."""
    def __init__(self, drop=0.0, dead=(), reorder=False):
        self.s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); self.s.bind(('127.0.0.1', 0)); self.port = self.s.getsockname()[1]
        self.peer = None; self.seq = 0; self.sent = collections.OrderedDict(); self.drop = drop; self.dead = set(dead); self.reorder = reorder
        self.keyreq = 0; self.reports = 0; self.badtoken = 0; self.rnd = random.Random(7); self.stop = False
        threading.Thread(target=self.rx, daemon=True).start()

    def rx(self):
        while not self.stop:
            try:
                b, a = self.s.recvfrom(4096)
            except OSError:
                return
            if b[4:8] != struct.pack('<I', 0xFEDCBA98):
                self.badtoken += 1; continue
            k = b[1:2]
            if k == b'H':
                self.peer = a; self.s.sendto(b'\xD5h\0\0' + b[4:8], a)
            elif k == b'N':
                n, = struct.unpack_from('<H', b, 2)
                for q in struct.unpack_from(f'<{n}I', b, 8):
                    if q in self.sent and q not in self.dead:
                        self.s.sendto(self.sent[q], a)
            elif k == b'K':
                self.keyreq += 1
            elif k == b'R':
                self.reports += len(b) == 28

    def frame(self, st, fid, key, data):
        n = max(1, (len(data) + 1175) // 1176); out = []
        for i in range(n):
            p = b'\xD5V' + bytes([(1 if key else 0) | (2 if st else 0), 0]) + struct.pack('<IIHHQ', self.seq, fid, i, n, fid * 33333) + data[i * 1176:(i + 1) * 1176]
            self.sent[self.seq] = p; out.append((self.seq, p)); self.seq += 1
        while len(self.sent) > 8192:
            self.sent.popitem(last=False)
        if self.reorder and len(out) > 2:
            out[0], out[1] = out[1], out[0]
        for q, p in out:
            if q not in self.dead and self.rnd.random() >= self.drop:
                self.s.sendto(p, self.peer)


def run_udp(name, drop, dead_frame=None, reorder=False, n=240):
    h = Host(drop, reorder=reorder); got = [[], []]; keys = []; aud = []
    u = v.UdpMedia('127.0.0.1', h.port, 0xFEDCBA98, lambda st, d: got[st].append(d), aud.append, lambda: keys.append(1))
    t0 = time.time()
    while not (u.acked and h.peer) and time.time() - t0 < 3:
        time.sleep(0.01)
    rnd = random.Random(3); src = [[], []]; want_key = False; seen = h.keyreq
    for f in range(n):
        for st in (0, 1):
            key = f % 60 == 0 or want_key
            d = struct.pack('<BIB', st, f, key) + rnd.randbytes(rnd.randint(200, 30000)); src[st].append(d)
            if dead_frame == f and st == 0:
                h.dead.update(range(h.seq, h.seq + 1))
            h.frame(st, f, key, d)
        want_key = h.keyreq > seen; seen = h.keyreq   # the host answers each request with a key frame
        h.s.sendto(b'\xD5A\0\0' + struct.pack('<Q', f) + b'\1\2' * 480, h.peer); time.sleep(0.008)
    h.drop = 0.0; [h.frame(st, n, True, b'end') for st in (0, 1)]   # a later packet reveals a loss at the very end, as in a running stream
    time.sleep(0.6); u.close(); [g.pop() for g in got if g and g[-1] == b'end']; h.stop = True; h.s.close()
    if dead_frame is None:
        check(name, got == src and u.total[2] == 0, f'frames {len(got[0])}+{len(got[1])} of {n}+{n}, asked again {u.total[3]}, recovered {u.total[4]}, lost {u.total[1]}, skipped {u.total[2]}')
    else:
        idx = [src[0].index(d) if d in src[0] else -1 for d in got[0]]; gap = [i for i in range(1, len(idx)) if idx[i] != idx[i - 1] + 1]
        ok = -1 not in idx and idx == sorted(idx) and len(gap) == 1 and idx[gap[0] - 1] == dead_frame - 1 and got[0][gap[0]][5] == 1 and got[1] == src[1] and keys and h.keyreq
        check(name, bool(ok), f'delivered {len(got[0])} of {n}, resumed at frame {idx[gap[0]] if gap else None} (key), other stream {len(got[1])} of {n}, skipped {u.total[2]}')
    check(name + ': sound, reports, token', len(aud) == n and set(map(len, aud)) == {960} and h.reports >= 5 and not h.badtoken, f'{len(aud)} sound packets, {h.reports} reports')


def encode(n, size, seed):
    import av, numpy as np
    c = av.CodecContext.create('libx264', 'w'); c.width, c.height = size; c.pix_fmt = 'yuv420p'; c.time_base = __import__('fractions').Fraction(1, 30)
    c.options = {'tune': 'zerolatency', 'preset': 'ultrafast', 'x264-params': 'annexb=1:repeat-headers=1:keyint=30'}; out = []
    for i in range(n):
        im = np.zeros((size[1], size[0], 3), 'uint8'); im[:, :, seed] = 200; im[:, (i * 8) % size[0]:(i * 8) % size[0] + 8] = 255
        for p in c.encode(av.VideoFrame.from_ndarray(im, format='rgb24')):
            out.append((bool(p.is_keyframe), bytes(p)))
    return out


def run_stream(name, udp, want_udp=True):
    vids = [encode(60, (640, 360), 0), encode(60, (320, 180), 1)]
    h = Host(0.05); l = socket.socket(); l.bind(('127.0.0.1', 0)); l.listen(1); c = socket.create_connection(l.getsockname()); srv, _ = l.accept()
    lock = threading.Lock(); st = v.Stream(c, lock, '127.0.0.1', 0, want_udp); threading.Thread(target=st.run, daemon=True).start()
    hello = {'v': 1, 'codec': 'h264'}
    if udp:
        hello.update(udp=h.port, udp_token=0xFEDCBA98)
    sl = threading.Lock(); v.send(srv, sl, 0x01, json.dumps(hello).encode()); time.sleep(0.5)
    over = bool(st.udp and st.udp.acked); late = 0
    for f in range(60):
        for s in (0, 1):
            key, d = vids[s][f]
            if over:
                h.frame(s, f, key, d)
            else:
                v.send(srv, sl, 0x02, bytes([(1 if key else 0) | (2 if s else 0)]) + struct.pack('<Q', f) + d)
        time.sleep(0.02); late += st.frames[0] < f   # a decoder that holds frames back would fall behind here
    v.send(srv, sl, 0x08, b'\x80'); v.send(srv, sl, 0x06, b'\0'); v.send(srv, sl, 0x03, bytes(8) + b'\1\2' * 960); v.send(srv, sl, 0x7f, b'new'); time.sleep(0.4)
    px = [st.frame[i][100, 5].tolist() if st.frame[i] is not None else None for i in (0, 1)]
    ok = over == (udp and want_udp) and st.frames == [60, 60] and st.size == [(640, 360), (320, 180)] and px[0][0] > 150 > px[0][1] and px[1][1] > 150 > px[1][0]
    check(name, ok, f'udp {over}, frames {st.frames}, sizes {st.size}, pixels {px}, error {st.err}')
    check(name + ': no frame held back', late <= 6, f'{late} of 60 frames late'); check(name + ': rumble, layout, sound, unknown message', st.rumble == 128 and st.split is False and len(st.audio) == 1920 and st.err is None)
    srv.close(); time.sleep(0.1); check(name + ': host gone is reported', bool(st.err), st.err)


def run_app():
    # the whole app without a window (SDL's dummy driver): VIEW requests, the partner's view, a clean end
    os.environ.update(SDL_VIDEODRIVER='dummy', SDL_AUDIODRIVER='dummy'); import contextlib, io
    vids = [encode(150, (640, 360), 0), encode(150, (320, 180), 1)]; h = Host(0.05); l = socket.socket(); l.bind(('127.0.0.1', 0)); l.listen(1); msgs = []; stop = []

    def host():
        srv, _ = l.accept(); sl = threading.Lock(); v.send(srv, sl, 0x01, json.dumps({'v': 1, 'udp': h.port, 'udp_token': 0xFEDCBA98}).encode())

        def rx():
            with contextlib.suppress(Exception):
                while True:
                    ln, = struct.unpack('<I', v.recv_exact(srv, 4)); m = v.recv_exact(srv, ln); msgs.append((m[0], m[1:]))
                    if m[0] == 0x13:
                        v.send(srv, sl, 0x04, m[1:9] + bytes(8))
        threading.Thread(target=rx, daemon=True).start()
        while not h.peer:
            time.sleep(0.01)
        with contextlib.suppress(OSError):
            for f in range(150):
                [h.frame(s, f, *vids[s][f]) for s in (0, 1)]; h.s.sendto(b'\xD5A\0\0' + bytes(8) + b'\1\2' * 480, h.peer); time.sleep(1 / 30)
    threading.Thread(target=host, daemon=True).start(); out = io.StringIO(); sys.argv = ['orbitals_viewer.py', '127.0.0.1', '--port', str(l.getsockname()[1]), '--secs', '5.5', '--stats', '--partner', 'corner']
    import pygame; shots = []; flip = pygame.display.flip
    pygame.display.flip = lambda: (flip(), shots.append((pygame.display.get_surface().get_at((40, 40))[:3], pygame.display.get_surface().get_at((1000, 600))[:3])))
    with contextlib.redirect_stdout(out):
        rc = v.main()
    views = [struct.unpack('<HHB', p) for t, p in msgs if t == 0x15]; mid = shots[len(shots) // 2]
    check('app: runs and ends cleanly', rc == 0, out.getvalue().strip().splitlines()[-1])
    check('app: asks for each view once, at its size', views == [(1280, 720, 0), (384, 216, 1)], views)
    check('app: own view full, partner in the corner', mid[0][0] > 150 > mid[0][1] and mid[1][1] > 150 > mid[1][0], mid)


def run_reconnect():
    # the whole app against a host that drops it, three ways, and then goes away for good
    os.environ.update(SDL_VIDEODRIVER='dummy', SDL_AUDIODRIVER='dummy'); import contextlib, io, reconnect_host as rh
    lines = []; h = rh.FakeHost(say=lambda *x, **k: lines.append(' '.join(map(str, x)))); res = []; th = threading.Thread(target=lambda: res.append(h.scenario())); th.start()
    out = io.StringIO(); sys.argv = ['orbitals_viewer.py', '127.0.0.1', '--port', str(h.port), '--secs', '40', '--stats']
    with contextlib.redirect_stdout(out):
        v.main()
    th.join(5); o = out.getvalue()
    for l in lines:
        if l[:4] in ('PASS', 'FAIL'):
            check('app: ' + l[5:], l[:4] == 'PASS')
    check('app: comes back 3 times, then gives up', o.count('reconnected') == 3 and o.count('disconnected: ') == 1 and o.rstrip().rfind('disconnected') > o.rfind('reconnected'), o.count('reconnected'))
    check('app: every new connection asks for its view', {c for c, t in h.seen if t == 0x15} >= {1, 2, 3, 4}, sorted({c for c, t in h.seen if t == 0x15}))


PARTS = {'clean': lambda: (run_udp('udp, no loss', 0.0), run_udp('udp, no loss, reordered', 0.0, reorder=True)),
         'loss': lambda: (run_udp('udp, 5 % dropped', 0.05), run_udp('udp, 20 % dropped', 0.20)),
         'dead': lambda: run_udp('udp, one packet never arrives', 0.0, dead_frame=80),
         'stream': lambda: (run_stream('stream over udp', True), run_stream('stream, older host (tcp)', False), run_stream('stream, --tcp', True, want_udp=False)),
         'app': run_app, 'reconnect': run_reconnect}
if len(sys.argv) > 1:   # one part
    PARTS[sys.argv[1]]()
else:   # all parts side by side, each its own process
    import subprocess
    ps = [subprocess.Popen([sys.executable, '-B', os.path.abspath(__file__), k], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True) for k in PARTS]
    for q in ps:
        print(q.communicate()[0], end=''); FAILS += q.returncode != 0
print('ALL PASS' if not FAILS else f'{FAILS} FAILED'); sys.exit(bool(FAILS))
