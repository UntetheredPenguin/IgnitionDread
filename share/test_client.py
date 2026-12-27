#!/usr/bin/env python3
"""Orbitals Share test client (share/PROTOCOL.md): connects, records the stream for a few seconds and reports what arrived.

    share/test_client.py [host] [--port 47800] [--secs 10] [--out DIR] [--hold A,B ...]

Writes DIR/video.h264 (Annex B, playable with ffplay) and DIR/audio.wav, prints message counts, key frames, bitrate, frame rate, ping
round trips, and audio level. --hold presses the named buttons as player 2 for the whole run (A B X Y L R ZL ZR PLUS MINUS UP DOWN LEFT RIGHT LS RS).
"""
import argparse, json, os, socket, struct, sys, threading, time, wave

BTN = dict(A=0, B=1, X=2, Y=3, LS=4, RS=5, L=6, R=7, ZL=8, ZR=9, PLUS=10, MINUS=11, LEFT=12, UP=13, RIGHT=14, DOWN=15)


def send(s, t, payload=b''):
    s.sendall(struct.pack('<IB', 1 + len(payload), t) + payload)


def recv_exact(s, n):
    b = bytearray()
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError('host closed the connection')
        b += c
    return bytes(b)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('host', nargs='?', default='127.0.0.1')
    ap.add_argument('--port', type=int, default=47800)
    ap.add_argument('--secs', type=float, default=10)
    ap.add_argument('--out', default='.')
    ap.add_argument('--hold', default='')
    ap.add_argument('--wait', type=float, default=120, help='keep retrying the connection this long')
    ap.add_argument('--fov', default='', help='SETTINGS to send: k@seconds,... (k a number or null), e.g. 1.5@20,null@30; INFO replies are printed')
    ap.add_argument('--pad', action='store_true', help='as player 1\'s controller with two screens (the Thor): gamepad + tvown, both streams asked for; stream 1 goes to video1.h264')
    ap.add_argument('--views', choices=['own', 'other', 'split', 'equal'], help='as ExoLink on one screen: its own player large and the other small, after L3 the other one large, or side by side (equal: the same sizes from an app before 0.0.25, which does not say so); both streams are recorded')
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    buttons = 0
    for n in filter(None, a.hold.upper().split(',')):
        buttons |= 1 << BTN[n]
    deadline = time.time() + a.wait
    while True:   # the host may still be starting (a first launch after a rebuild takes over a minute)
        try:
            s = socket.create_connection((a.host, a.port), timeout=5); break
        except (ConnectionRefusedError, socket.timeout):
            if time.time() > deadline: raise
            time.sleep(1)
    print('connected')
    s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    send(s, 0x10, b'test_client.py')
    if a.pad:
        send(s, 0x14, json.dumps({'gamepad': 1, 'tvown': 1}).encode())
        send(s, 0x15, struct.pack('<HHB', 1920, 1080, 0)); send(s, 0x15, struct.pack('<HHB', 1240, 1080, 1))
    if a.views:
        big, small = (1920, 1080), (632, 356)
        half = (960, 1080)
        for sid, (w, h) in enumerate({'own': (big, small), 'other': (small, big)}.get(a.views, (half, half))):
            send(s, 0x15, struct.pack('<HHB', w, h, sid) if a.views == 'equal' else struct.pack('<HHBB', w, h, sid, a.views == 'split'))
    vf = open(os.path.join(a.out, 'video.h264'), 'wb'); vf1 = open(os.path.join(a.out, 'video1.h264'), 'wb'); n1 = [0, None]
    wf = wave.open(os.path.join(a.out, 'audio.wav'), 'wb'); wf.setnchannels(2); wf.setsampwidth(2); wf.setframerate(48000)
    stats = dict(video=0, keys=0, vbytes=0, audio=0, peak=0, rtt=[])
    hello = None
    stop = time.time() + a.secs   # from the connection on

    fovs = []
    for item in filter(None, a.fov.split(',')):
        k, at = item.split('@'); fovs.append((time.time() + float(at), k))

    def pad_loop():
        while time.time() < stop:
            while fovs and time.time() >= fovs[0][0]:
                k = fovs.pop(0)[1]; send(s, 0x14, json.dumps({'fov': None if k == 'null' else float(k)}).encode()); print('SETTINGS fov', k, flush=True)
            try:
                send(s, 0x11, struct.pack('<Qiiii', buttons, 0, 0, 0, 0))
                send(s, 0x13, struct.pack('<Q', time.monotonic_ns() // 1000))
            except OSError:
                return
            time.sleep(0.1)
        try:
            send(s, 0x11, struct.pack('<Qiiii', 0, 0, 0, 0, 0))
        except OSError:
            pass
    threading.Thread(target=pad_loop, daemon=True).start()
    first_video = None
    try:
        while time.time() < stop:
            (ln,) = struct.unpack('<I', recv_exact(s, 4))
            m = recv_exact(s, ln); t, p = m[0], m[1:]
            if t == 0x01:
                hello = json.loads(p); print('HELLO', hello)
            elif t == 0x02:
                key = p[0] & 1
                if p[0] & 2:
                    n1[0] += 1; n1[1] = n1[1] or time.time(); vf1.write(p[9:]); continue
                if first_video is None:
                    first_video = time.time(); print('first video message: key frame' if key else 'first video message: NOT a key frame')
                stats['video'] += 1; stats['keys'] += key; stats['vbytes'] += len(p) - 9; vf.write(p[9:])
            elif t == 0x03:
                pcm = p[8:]; stats['audio'] += 1; wf.writeframes(pcm)
                if pcm:
                    stats['peak'] = max(stats['peak'], max(abs(v) for (v,) in struct.iter_unpack('<h', pcm)))
            elif t == 0x05:
                print('INFO', p.decode(), flush=True)
            elif t == 0x08 and p:
                print('RUMBLE', p[0], flush=True)
            elif t == 0x04:
                (sent,) = struct.unpack('<Q', p[:8]); stats['rtt'].append((time.monotonic_ns() // 1000 - sent) / 1000)
    except (EOFError, socket.timeout) as e:
        print('stopped:', e)
    s.close(); vf.close(); vf1.close(); wf.close()
    if n1[0]:
        print(f"second screen: {n1[0]} frames ({n1[0] / max(time.time() - n1[1], .1):.1f} fps)")
    span = time.time() - (first_video or time.time()) or 1
    rtt = sorted(stats['rtt'])
    print(f"video: {stats['video']} frames ({stats['video'] / span:.1f} fps), {stats['keys']} key frames, {stats['vbytes'] * 8 / span / 1e6:.1f} Mbit/s")
    print(f"audio: {stats['audio']} chunks ({stats['audio'] / max(a.secs, 1) * 10:.0f} ms per s), peak {stats['peak']}")
    if rtt:
        print(f"round trip: p50 {rtt[len(rtt) // 2]:.1f} ms, max {rtt[-1]:.1f} ms")
    return 0 if hello and stats['video'] and stats['keys'] else 1


if __name__ == '__main__':
    sys.exit(main())
