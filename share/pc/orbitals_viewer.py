#!/usr/bin/env python3
"""Orbitals viewer for Windows, Linux and Mac: watch and play as player 2 of an Orbitals game running on a Mac on your local network.

    python3 orbitals_viewer.py                 # finds the Mac on the local network (needs the optional "zeroconf" package)
    python3 orbitals_viewer.py 192.168.1.20    # or give the Mac's address (shown in the game app's settings window)

Needs Python 3.9+ and:  pip install av pygame-ce numpy   (optional: pip install zeroconf, to find the Mac by itself)

Controls: any game controller (Xbox, PlayStation, Switch Pro, third-party...) through SDL's controller mapping; or the keyboard:
  arrow keys = left stick, X = A, Z = B, S = X, A = Y, Q = L, W = R, 1 = ZL, 2 = ZR, Enter = +, Backspace = -, I/J/K/L = right stick, D-pad = numpad 8/4/6/2.
  F11 or Alt+Enter = full screen, Esc = quit.
  Tab, or both stick clicks together = the other player's view: off, in a corner, full (with yours in the corner).

Video and sound come over UDP when the game app offers it (lost packets are asked for again; --tcp keeps everything on the one TCP connection).

Local network only: the viewer connects to private / link-local addresses (192.168.x, 10.x, 172.16-31.x, 169.254.x, fe80::, fd00::/8) and refuses any other.
The protocol is described in ../PROTOCOL.md.
"""
import argparse, ipaddress, json, os, socket, struct, sys, threading, time

PORT = 47800
BTN = dict(A=0, B=1, X=2, Y=3, LS=4, RS=5, L=6, R=7, ZL=8, ZR=9, PLUS=10, MINUS=11, LEFT=12, UP=13, RIGHT=14, DOWN=15)


def local_only(host):
    for fam, _, _, _, sa in socket.getaddrinfo(host, PORT, type=socket.SOCK_STREAM):
        ip = ipaddress.ip_address(sa[0].split('%')[0])
        if not (ip.is_private or ip.is_link_local or ip.is_loopback):
            sys.exit(f'{host} ({ip}) is not on the local network: this viewer only connects to local addresses')
        return sa[0]
    sys.exit(f'{host}: address not found')


def _udp_probe(timeout=2.5):
    """Find a host on the local subnet via UDP discovery probe (no zeroconf needed; bypasses mDNS multicast drops)."""
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        s.settimeout(0.35)
        probe = b'\xD5?\x00\x00' + os.urandom(4)
        targets = {'255.255.255.255'}
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as tmp:
                tmp.connect(('192.0.2.1', 80))
                local_ip = tmp.getsockname()[0]
            parts = local_ip.split('.')
            if len(parts) == 4:
                prefix = '.'.join(parts[:3])
                self_octet = int(parts[3])
                for i in range(1, 255):
                    if i != self_octet:
                        targets.add(f'{prefix}.{i}')
        except OSError:
            pass
        for t in targets:
            try:
                s.sendto(probe, (t, PORT))
            except OSError:
                pass
        t0 = time.time()
        while time.time() - t0 < timeout:
            try:
                data, (host, _) = s.recvfrom(256)
            except socket.timeout:
                continue
            if len(data) >= 10 and data[:2] == b'\xD5!':
                nlen = data[3]
                if 10 + nlen <= len(data):
                    port = struct.unpack('!H', data[8:10])[0]
                    name = data[10:10 + nlen].decode('utf-8', 'replace')
                    return name, host, port
    finally:
        s.close()
    return None


def find_host(timeout=6.0):
    res = _udp_probe(min(2.5, timeout))
    if res:
        name, addr, port = res
        print(f'found {name} at {addr}:{port}')
        return addr, port
    try:
        from zeroconf import ServiceBrowser, Zeroconf
    except ImportError:
        sys.exit('no Orbitals game found on the local network: give the host\'s address (python3 orbitals_viewer.py 192.168.x.y), or "pip install zeroconf"')
    found = []

    class L:
        def add_service(self, zc, t, name):
            info = zc.get_service_info(t, name)
            if info and info.parsed_addresses():
                found.append((name, info.parsed_addresses()[0], info.port))

        def update_service(self, *a): pass
        def remove_service(self, *a): pass
    zc = Zeroconf(); ServiceBrowser(zc, '_dmshare._tcp.local.', L())
    t0 = time.time()
    while not found and time.time() - t0 < max(1.0, timeout - 2.5):
        time.sleep(0.1)
    zc.close()
    if not found:
        sys.exit('no Orbitals game found on the local network: is sharing on in the game app, and is this computer on the same network?')
    name, addr, port = found[0]
    print(f'found {name.split(".")[0]} at {addr}:{port}')
    return addr, port


def send(s, lock, t, payload=b''):
    with lock:
        s.sendall(struct.pack('<IB', 1 + len(payload), t) + payload)


def recv_exact(s, n):
    b = bytearray()
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError('the game closed the connection')
        b += c
    return bytes(b)


class UdpMedia:
    """UDP media (../PROTOCOL.md): puts the packets of a frame together, asks for lost ones again, skips a frame that cannot be completed in time.

    The same rules as the Android app's UdpLink.java. on_video(stream, access_unit) and on_audio(pcm) are called on this object's thread."""
    HDR, GIVE_UP, MISS_DROP = 24, 0.120, 0.400

    def __init__(self, addr, port, token, on_video, on_audio, ask_key):
        self.token = struct.pack('<I', token & 0xffffffff)
        self.on_video, self.on_audio, self.ask_key = on_video, on_audio, ask_key
        fam = socket.AF_INET6 if ':' in addr else socket.AF_INET
        self.s = socket.socket(fam, socket.SOCK_DGRAM)
        try:
            self.s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 4 << 20)
        except OSError:
            pass   # the system's own limit stays
        self.s.connect((addr, port)); self.s.settimeout(0.004)
        self.acked = self.closed = False; self.rtt = 0.020
        self.asm = [{}, {}]              # per stream: frame id -> [parts, received, key, first seen]
        self.next = [-1, -1]; self.max_fid = [-1, -1]; self.blocked = [0.0, 0.0]; self.highest = -1; self.missing = {}   # missing: seq -> [last asked, tries, born]
        self.last_key = 0.0; self.rep = [0] * 5; self.total = [0] * 5     # packets, lost for good, frames skipped, asked again, recovered
        threading.Thread(target=self._loop, daemon=True).start()

    def close(self):
        self.closed = True; self.s.close()

    def _count(self, i, n=1):
        self.rep[i] += n; self.total[i] += n

    def _tx(self, kind, body=b'', n=0):
        try:
            self.s.send(b'\xD5' + kind + struct.pack('<H', n) + self.token + body)
        except OSError:
            pass

    def _nack(self, seqs):
        for i in range(0, len(seqs), 256):
            part = seqs[i:i + 256]
            self._tx(b'N', struct.pack(f'<{len(part)}I', *part), len(part)); self._count(3, len(part))

    def _loop(self):
        hello = 0.0; report = time.monotonic()
        while not self.closed:
            now = time.monotonic()
            if now - hello >= (1.0 if self.acked else 0.2):
                hello = now; self._tx(b'H')
            try:
                b = self.s.recv(2048)
                now = time.monotonic(); self._packet(b, now)
            except socket.timeout:
                now = time.monotonic()
            except OSError:   # e.g. "port unreachable" while the host restarts its socket
                if self.closed:
                    return
                time.sleep(0.005); now = time.monotonic()
            self._housekeeping(now)
            if now - report >= 0.25:
                report = now; self._tx(b'R', struct.pack('<5I', *self.rep)); self.rep = [0] * 5

    def _packet(self, b, now):
        if len(b) < 4 or b[0] != 0xD5:
            return
        if b[1] == 0x68:   # 'h': the host answered
            self.acked = True; return
        if b[1] == 0x41:   # 'A'
            if len(b) > 12:
                self.on_audio(b[12:])
            return
        if b[1] != 0x56 or len(b) < self.HDR:   # 'V'
            return
        flags = b[2]; seq, fid, idx, count = struct.unpack_from('<IIHH', b, 4); st = 1 if flags & 2 else 0
        self._count(0)
        if self.highest < 0 or self.highest - seq > 100000:   # first packet, or the host restarted its counter
            self.highest = seq; self.missing.clear()
        elif seq > self.highest:
            if seq > self.highest + 1:
                ask = list(range(max(self.highest + 1, seq - 512), seq))
                for q in ask:
                    self.missing[q] = [now, 0, now]
                self._nack(ask)
            self.highest = seq
        elif self.missing.pop(seq, None):
            self._count(4)
        if count < 1 or idx >= count or (self.next[st] >= 0 and fid < self.next[st]):
            return
        a = self.asm[st].setdefault(fid, [[None] * count, 0, bool(flags & 1), now])
        self.max_fid[st] = max(self.max_fid[st], fid)
        if self.next[st] >= 0 and fid > self.next[st] and not self.blocked[st]:
            self.blocked[st] = now
        if len(a[0]) != count or a[0][idx] is not None:
            return
        a[0][idx] = b[self.HDR:]; a[1] += 1
        self._deliver(st, now)

    def _deliver(self, st, now):
        m = self.asm[st]
        if self.next[st] < 0:   # waiting for a key frame: the oldest complete one
            keys = [f for f, a in m.items() if a[2] and a[1] == len(a[0])]
            if not keys:
                return
            self.next[st] = min(keys)
            for f in [f for f in m if f < self.next[st]]:
                del m[f]
        while True:
            a = m.get(self.next[st])
            if a is None or a[1] != len(a[0]):
                return
            del m[self.next[st]]; self.next[st] += 1
            self.blocked[st] = now if self.max_fid[st] >= self.next[st] else 0.0
            self.on_video(st, b''.join(a[0]))

    def _housekeeping(self, now):
        ask = []; retry = max(0.015, self.rtt * 1.5)
        for q, m in list(self.missing.items()):
            if now - m[2] > self.MISS_DROP:
                del self.missing[q]; self._count(1)
            elif m[1] < 3 and now - m[0] >= retry:
                m[0] = now; m[1] += 1; ask.append(q)
        if ask:
            self._nack(ask)
        for st in (0, 1):
            if self.next[st] >= 0 and self.max_fid[st] >= self.next[st]:
                a = self.asm[st].get(self.next[st])
                if (self.blocked[st] and now - self.blocked[st] > self.GIVE_UP) or (a and now - a[3] > self.GIVE_UP * 3):
                    self._count(2); self.next[st] = -1; self.blocked[st] = 0.0
                    self.last_key = now; self._tx(b'K'); self.ask_key(); self._deliver(st, now)
            if len(self.asm[st]) > 90:
                self.asm[st] = {f: a for f, a in self.asm[st].items() if now - a[3] <= 1.0}
            if self.next[st] < 0 and self.max_fid[st] >= 0 and now - self.last_key > 0.3:
                self.last_key = now; self._tx(b'K')


class Stream:
    """Network thread: reads messages, decodes video (PyAV) into the latest frame, queues audio."""

    def __init__(self, s, lock, addr=None, port=PORT, udp=True):
        import av
        self.av, self.s, self.lock = av, s, lock
        self.addr, self.port, self.want_udp, self.udp = addr, port, udp, None
        self.codecs = [None, None]
        self.frame = [None, None]; self.size = [None, None]; self.fresh = [False, False]; self.frames = [0, 0]
        self.audio = bytearray(); self.alock = threading.Lock(); self.vlock = threading.Lock()
        self.hello = None; self.err = None; self.rtt = 0.0; self.rumble = None; self.split = True; self.last_rx = time.monotonic()

    def ask_key(self):
        try:
            send(self.s, self.lock, 0x12)
        except OSError:
            pass

    def on_video(self, st, data):
        self.last_rx = time.monotonic()
        try:
            with self.vlock:   # the network thread and the UDP thread may both bring frames while the host changes over
                c = self.codecs[st]
                if c is None:
                    c = self.codecs[st] = self.av.CodecContext.create('h264', 'r')
                    c.thread_type = 'NONE'   # lowest latency: no frame threading
                    c.flags |= self.av.codec.context.Flags.low_delay
                for fr in c.decode(self.av.Packet(data)):   # one whole access unit: no parser, which would hold each frame back until the next one
                    self.frame[st] = fr.to_ndarray(format='rgb24'); self.size[st] = (fr.width, fr.height); self.fresh[st] = True; self.frames[st] += 1
        except Exception:   # noqa: BLE001 (a damaged frame)
            self.ask_key()   # decoder error: ask for a key frame

    def on_audio(self, pcm):
        with self.alock:
            self.audio += pcm
            if len(self.audio) > 23040:   # more than 120 ms behind: keep the newest 60 ms
                del self.audio[:len(self.audio) - 11520]

    def _start_udp(self):
        h = self.hello or {}
        if self.want_udp and self.addr and not self.udp and h.get('udp') and h.get('udp_token') is not None:
            try:
                self.udp = UdpMedia(self.addr, int(h['udp']), int(h['udp_token']), self.on_video, self.on_audio, self.ask_key)
            except OSError as e:
                print(f'no UDP ({e}): everything over TCP')

    def run(self):
        try:
            while True:
                (ln,) = struct.unpack('<I', recv_exact(self.s, 4))
                if ln == 0 or ln > (64 << 20):
                    raise EOFError('bad message length')
                m = recv_exact(self.s, ln); t, p = m[0], m[1:]; self.last_rx = time.monotonic()
                if t == 0x01:
                    self.hello = json.loads(p); self._start_udp()
                elif t == 0x02 and len(p) > 9:
                    self.on_video(1 if p[0] & 2 else 0, p[9:])
                elif t == 0x03:
                    self.on_audio(p[8:])
                elif t == 0x04:
                    (sent,) = struct.unpack('<Q', p[:8]); self.rtt = (time.monotonic_ns() // 1000 - sent) / 1000
                    if self.udp:
                        self.udp.rtt = max(0.001, self.rtt / 1000)
                elif t == 0x06 and p:
                    self.split = p[0] != 0   # False: one picture for both (menus, films)
                elif t == 0x08 and p:
                    self.rumble = p[0]
        except Exception as e:   # noqa: BLE001 (any failure ends the stream)
            self.err = str(e)
        if self.udp:
            self.udp.close()


def open_stream(addr, port, name, udp, timeout):
    s = socket.create_connection((addr, port), timeout=timeout); s.settimeout(None)
    s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    lock = threading.Lock(); send(s, lock, 0x10, name.encode()[:64])
    st = Stream(s, lock, addr, port, udp); threading.Thread(target=st.run, daemon=True).start()
    return st


class Reconnect:
    """A dropped connection (a Wi-Fi disturbance) is tried again for 15 s; given up earlier when the host refuses for 3 s (its game has ended). The same rules as the other lite apps."""
    WINDOW, REFUSED = 15.0, 3.0

    def __init__(self, connect):
        self.connect, self.stream, self.failed, self.stop = connect, None, None, False
        threading.Thread(target=self._run, daemon=True).start()

    def _run(self):
        t0 = time.monotonic(); refused = None; err = ''
        while not self.stop and time.monotonic() - t0 < self.WINDOW:
            try:
                self.stream = self.connect(); return
            except OSError as e:
                now = time.monotonic(); err = str(e)
                refused = (refused or now) if isinstance(e, ConnectionRefusedError) else None
                if refused and now - refused >= self.REFUSED:
                    break
            time.sleep(0.5)
        self.failed = err or 'no answer'


def main():
    ap = argparse.ArgumentParser(description='Orbitals viewer: play as player 2 of a game running on a Mac on your local network')
    ap.add_argument('host', nargs='?', help="the Mac's address (default: find it on the local network)")
    ap.add_argument('--port', type=int, default=PORT)
    ap.add_argument('--name', default='PC viewer', help='the name the game app shows for this viewer')
    ap.add_argument('--fullscreen', action='store_true')
    ap.add_argument('--stats', action='store_true', help='print the frame rate, decoded size and round trip every 5 s')
    ap.add_argument('--tcp', action='store_true', help='keep video and sound on the TCP connection (no UDP)')
    ap.add_argument('--partner', choices=('off', 'corner', 'full'), default='off', help="the other player's view at the start (Tab changes it)")
    ap.add_argument('--secs', type=float, default=0, help='quit after this many seconds (0: run until closed)')
    a = ap.parse_args()
    try:
        import numpy  # noqa: F401
        import pygame
    except ImportError:
        sys.exit('missing packages: pip install av pygame-ce numpy')
    if a.host:
        addr, port = local_only(a.host), a.port
    else:
        addr, port = find_host()
        local_only(addr)
    print(f'connecting to {addr}:{port} ...')
    st = open_stream(addr, port, a.name, not a.tcp, 10); s, lock = st.s, st.lock
    rec = None; reconnected = 0.0; lost = None   # lost: why it was given up

    pygame.mixer.pre_init(48000, -16, 2, 512)
    pygame.init()
    pygame.display.set_caption('Orbitals viewer')
    flags = pygame.RESIZABLE | (pygame.FULLSCREEN if a.fullscreen else 0)
    screen = pygame.display.set_mode((1280, 720), flags)
    try:
        from pygame._sdl2 import controller as gc
        gc.init()
    except Exception:   # noqa: BLE001 (older pygame: joystick fallback below)
        gc = None
    pads = []
    chan = pygame.mixer.Channel(0) if pygame.mixer.get_init() else None
    keys = {pygame.K_x: 'A', pygame.K_z: 'B', pygame.K_s: 'X', pygame.K_a: 'Y', pygame.K_q: 'L', pygame.K_w: 'R', pygame.K_1: 'ZL', pygame.K_2: 'ZR',
            pygame.K_RETURN: 'PLUS', pygame.K_BACKSPACE: 'MINUS', pygame.K_KP8: 'UP', pygame.K_KP2: 'DOWN', pygame.K_KP4: 'LEFT', pygame.K_KP6: 'RIGHT'}
    gcb = {}
    if gc:   # SDL game controller buttons (positional: SDL's "A" is the bottom button = Switch B)
        gcb = {pygame.CONTROLLER_BUTTON_A: 'B', pygame.CONTROLLER_BUTTON_B: 'A', pygame.CONTROLLER_BUTTON_X: 'Y', pygame.CONTROLLER_BUTTON_Y: 'X',
               pygame.CONTROLLER_BUTTON_LEFTSHOULDER: 'L', pygame.CONTROLLER_BUTTON_RIGHTSHOULDER: 'R', pygame.CONTROLLER_BUTTON_START: 'PLUS',
               pygame.CONTROLLER_BUTTON_BACK: 'MINUS', pygame.CONTROLLER_BUTTON_LEFTSTICK: 'LS', pygame.CONTROLLER_BUTTON_RIGHTSTICK: 'RS',
               pygame.CONTROLLER_BUTTON_DPAD_UP: 'UP', pygame.CONTROLLER_BUTTON_DPAD_DOWN: 'DOWN', pygame.CONTROLLER_BUTTON_DPAD_LEFT: 'LEFT',
               pygame.CONTROLLER_BUTTON_DPAD_RIGHT: 'RIGHT'}
    last_sent = None; last_t = 0.0; last_ping = 0.0; clock = pygame.time.Clock(); font = pygame.font.Font(None, 28)
    t_start = time.monotonic(); t_stat = t_start; f_stat = [0, 0]
    mode = ('off', 'corner', 'full').index(a.partner); asked = {}; surfs = [None, None]; combo = False; resized = 0.0; last_size = None

    def corner(W, H):
        return max(64, W * 3 // 10), max(64, H * 3 // 10)

    def view(sid, w, h):   # VIEW: the size a stream is shown at, sent only when it changes (stream 1 at 0 x 0: stop it)
        if asked.get(sid) != (w, h):
            asked[sid] = (w, h); send(s, lock, 0x15, struct.pack('<HHB', min(w, 65535), min(h, 65535), sid))
    while True:
        now = time.monotonic()
        if rec:
            if rec.stream:
                new = rec.stream; new.frames = list(st.frames); st, s, lock = new, new.s, new.lock; rec = None; reconnected = now
                asked.clear(); last_sent = None; print('reconnected', flush=True)
            elif rec.failed:
                lost = rec.failed; rec = None; print('disconnected: ' + lost, flush=True)
        elif not lost and (st.err or (st.hello and now - st.last_rx > 3)):
            why = st.err or 'no answer'; print('connection lost: ' + why, flush=True)
            for f in (lambda: s.shutdown(socket.SHUT_RDWR), s.close):
                try:
                    f()
                except OSError:
                    pass
            if st.hello and now - reconnected > 5:   # lost at once after coming back: another device took this place
                rec = Reconnect(lambda: open_stream(addr, port, a.name, not a.tcp, 3))
            else:
                lost = why
        if a.stats and time.monotonic() - t_stat >= 5:
            dt = time.monotonic() - t_stat; u = st.udp
            print(f'{(st.frames[0] - f_stat[0]) / dt:.1f} fps decoded, picture {st.size[0]}, other view {(st.frames[1] - f_stat[1]) / dt:.1f} fps {st.size[1]}, round trip {st.rtt:.1f} ms, '
                  + ('udp: {} packets, {} lost for good, {} frames skipped, {} asked again, {} recovered'.format(*u.total) if u and u.acked else 'tcp') + (f', error: {st.err}' if st.err else ''), flush=True)
            t_stat = time.monotonic(); f_stat = list(st.frames)
        if a.secs and time.monotonic() - t_start > a.secs:
            s.close(); pygame.quit(); return 0 if st.frames[0] else 1
        if gc and len(pads) != gc.get_count():
            pads = [gc.Controller(i) for i in range(gc.get_count()) if gc.is_controller(i)]
        for e in pygame.event.get():
            if e.type == pygame.QUIT or (e.type == pygame.KEYDOWN and e.key == pygame.K_ESCAPE):
                try:
                    send(s, lock, 0x11, struct.pack('<Qiiii', 0, 0, 0, 0, 0)); s.close()
                except OSError:
                    pass   # already disconnected
                if rec:
                    rec.stop = True
                pygame.quit(); return 0
            if e.type == pygame.KEYDOWN and (e.key == pygame.K_F11 or (e.key == pygame.K_RETURN and e.mod & pygame.KMOD_ALT)):
                pygame.display.toggle_fullscreen()
            if e.type == pygame.KEYDOWN and e.key == pygame.K_TAB and not e.mod & pygame.KMOD_ALT and st.split:   # (not while the game shows its own full picture)
                mode = (mode + 1) % 3
        b = 0; lx = ly = rx = ry = 0
        k = pygame.key.get_pressed()
        for key, n in keys.items():
            if k[key]:
                b |= 1 << BTN[n]
        lx += 32767 * (k[pygame.K_RIGHT] - k[pygame.K_LEFT]); ly += 32767 * (k[pygame.K_UP] - k[pygame.K_DOWN])
        rx += 32767 * (k[pygame.K_l] - k[pygame.K_j]); ry += 32767 * (k[pygame.K_i] - k[pygame.K_k])
        for p in pads:
            for sdlb, n in gcb.items():
                if p.get_button(sdlb):
                    b |= 1 << BTN[n]
            if p.get_axis(pygame.CONTROLLER_AXIS_TRIGGERLEFT) > 16000: b |= 1 << BTN['ZL']
            if p.get_axis(pygame.CONTROLLER_AXIS_TRIGGERRIGHT) > 16000: b |= 1 << BTN['ZR']
            dz = lambda v: 0 if abs(v) < 4000 else v   # noqa: E731
            lx += dz(p.get_axis(pygame.CONTROLLER_AXIS_LEFTX)); ly -= dz(p.get_axis(pygame.CONTROLLER_AXIS_LEFTY))
            rx += dz(p.get_axis(pygame.CONTROLLER_AXIS_RIGHTX)); ry -= dz(p.get_axis(pygame.CONTROLLER_AXIS_RIGHTY))
        both = b & (1 << BTN['LS']) and b & (1 << BTN['RS'])
        if both and not combo and st.split:
            mode = (mode + 1) % 3
        combo = bool(both)
        if combo:
            b &= ~(1 << BTN['LS'] | 1 << BTN['RS'])   # the game does not see the view switch
        c = lambda v: max(-32767, min(32767, v))   # noqa: E731
        state = (b, c(lx), c(ly), c(rx), c(ry)); now = time.monotonic()
        try:
            if state != last_sent or (any(state) and now - last_t > 0.09):
                send(s, lock, 0x11, struct.pack('<Qiiii', *state)); last_sent, last_t = state, now
            if now - last_ping > 1:
                send(s, lock, 0x13, struct.pack('<Q', time.monotonic_ns() // 1000)); last_ping = now
            W, H = screen.get_size()
            if (W, H) != last_size:
                last_size = (W, H); resized = now
            if st.hello and now - resized > 0.3:   # a window being dragged asks once, when it stays
                cw, ch = corner(W, H)
                view(0, *((cw, ch) if mode == 2 else (W, H)))
                if mode or asked.get(1):
                    view(1, *((0, 0) if mode == 0 else (cw, ch) if mode == 1 else (W, H)))
        except OSError as e:
            st.err = st.err or str(e)
        if chan:
            with st.alock:
                pcm = b''
                if len(st.audio) >= 3840 and (not chan.get_busy() or chan.get_queue() is None):   # 20 ms or more, and room for it
                    pcm = bytes(st.audio); st.audio = bytearray()
            if pcm:
                snd = pygame.mixer.Sound(buffer=pcm)
                chan.queue(snd) if chan.get_busy() else chan.play(snd)
        if st.rumble is not None:
            v, st.rumble = st.rumble / 255, None
            for p in pads:
                try:
                    p.rumble(v, v, 2000) if v else p.stop_rumble()
                except Exception:   # noqa: BLE001 (a controller without rumble)
                    pass
        for i in (0, 1):
            if st.fresh[i]:
                st.fresh[i] = False
                with st.vlock:
                    fr, size = st.frame[i], st.size[i]
                surfs[i] = pygame.image.frombuffer(fr.tobytes(), size, 'RGB')
        screen.fill((0, 0, 0))
        W, H = screen.get_size(); m = mode if surfs[1] and st.split else 0   # one shared picture: full, no corner
        big, small = (surfs[1], surfs[0]) if m == 2 else (surfs[0], surfs[1] if m else None)

        def fit(sf, w, h):
            sc = min(w / sf.get_width(), h / sf.get_height()); size = (max(1, int(sf.get_width() * sc)), max(1, int(sf.get_height() * sc)))
            return sf if size == sf.get_size() else pygame.transform.smoothscale(sf, size)
        if big:
            img = fit(big, W, H); screen.blit(img, ((W - img.get_width()) // 2, (H - img.get_height()) // 2))
            if small:
                img = fit(small, *corner(W, H)); x, y = W - img.get_width() - 16, H - img.get_height() - 16
                pygame.draw.rect(screen, (255, 255, 255), (x - 2, y - 2, img.get_width() + 4, img.get_height() + 4)); screen.blit(img, (x, y))
        else:
            screen.blit(font.render('waiting for the picture...', True, (200, 200, 200)), (20, 20))
        if rec or lost:
            screen.blit(font.render('Connection lost, reconnecting...' if rec else 'Disconnected: ' + lost, True, (255, 120, 120)), (20, 50))
        pygame.display.flip(); clock.tick(120)


if __name__ == '__main__':
    sys.exit(main())
