#!/usr/bin/env python3
"""Test of UdpMedia in Sources/LiteShare.swift (the iPhone lite receiver) on the Mac against test_pc_viewer.py's lossy fake host: python3 share/ios/test_udp.py
Every frame must arrive byte for byte with 0 / 5 / 20 % loss; a packet lost for good skips to a key frame. The cases run side by side."""
import hashlib, os, random, struct, subprocess, sys, tempfile, threading, time, types
H = os.path.dirname(os.path.abspath(__file__)); src = open(H + '/../test_pc_viewer.py').read()
ns = types.ModuleType('t'); ns.__file__ = H + '/../test_pc_viewer.py'; exec(compile(src[:src.index('def run_udp(')], 'host', 'exec'), ns.__dict__); Host = ns.Host
MAIN = '''
import CryptoKit
setvbuf(stdout, nil, _IOLBF, 0)
func hx(_ d: Data) -> String { SHA256.hash(data: d).prefix(8).map { String(format: "%02x", $0) }.joined() }
let u = UdpMedia(addr: CommandLine.arguments[1], port: UInt16(CommandLine.arguments[2])!, token: 0xFEDCBA98, onVideo: { print("V", $0, $1 ? 1 : 0, hx($2)) }, onAudio: { print("A", $0.count) }, askKey: { print("K") })!
while let l = readLine(), l != "q" {}
let t = u.total; u.close(); usleep(50000); print("T", t.map(String.init).joined(separator: " "))
'''


def case(exe, name, drop=0.0, dead=None, reorder=False, n=240):
    h = Host(drop, reorder=reorder); p = subprocess.Popen([exe, '127.0.0.1', str(h.port)], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    lines = []; r = threading.Thread(target=lambda: lines.extend(p.stdout)); r.start(); t0 = time.time()
    while not h.peer and time.time() - t0 < 5:
        time.sleep(0.01)
    time.sleep(0.2); rnd = random.Random(3); want = [[], []]; seen = h.keyreq; nk = False
    for f in range(n + 1):
        for st in (0, 1):
            key = f % 60 == 0 or nk or f == n; d = struct.pack('<BIB', st, f, key) + rnd.randbytes(rnd.randint(200, 30000))
            if f == n:
                h.drop = 0.0
            else:
                want[st].append((int(key), hashlib.sha256(d).digest()[:8].hex()))
            if dead == f and st == 0:
                h.dead.add(h.seq)
            h.frame(st, f, key, d)
        nk = h.keyreq > seen; seen = h.keyreq; h.s.sendto(b'\xD5A\0\0' + bytes(8) + b'\1\2' * 480, h.peer); time.sleep(0.008)
    time.sleep(0.6); p.stdin.write('q\n'); p.stdin.close(); r.join(10); p.wait(10); h.stop = True; h.s.close()
    got = [[], []]
    for l in lines:
        if l[0] == 'V':
            _, st, k, x = l.split(); got[int(st)].append((int(k), x))
    got = [g[:-1] for g in got]; tot = lines[-1].split()[1:]; aud = sum(l == 'A 960\n' for l in lines)
    if dead is None:
        ok = got == want and tot[2] == '0'
    else:
        ix = [want[0].index(g) if g in want[0] else -1 for g in got[0]]; gap = [i for i in range(1, len(ix)) if ix[i] != ix[i - 1] + 1]
        ok = -1 not in ix and len(gap) == 1 and ix[gap[0] - 1] == dead - 1 and got[0][gap[0]][0] == 1 and got[1] == want[1] and 'K\n' in lines and tot[2] == '1'
    ok = ok and aud == n + 1 and h.reports >= 5 and not h.badtoken
    print('PASS' if ok else 'FAIL', name, f'frames {len(got[0])}+{len(got[1])} of {n}+{n}, sound {aud}, packets/lost/skipped/asked/recovered {" ".join(tot)}'); return ok


s = open(H + '/Sources/LiteShare.swift').read(); body = s[s.index('// BEGIN UdpMedia'):s.index('// END UdpMedia')]
with tempfile.TemporaryDirectory() as d:
    open(d + '/main.swift', 'w').write('import Foundation\n' + body + MAIN); subprocess.run(['swiftc', '-O', '-o', d + '/t', d + '/main.swift'], check=True)
    res = []; cases = [dict(name='no loss'), dict(name='reordered', reorder=True), dict(name='5 % dropped', drop=0.05), dict(name='20 % dropped', drop=0.2), dict(name='one packet never arrives', dead=80)]
    ts = [threading.Thread(target=lambda c=c: res.append(case(d + '/t', **c))) for c in cases]; [t.start() for t in ts]; [t.join() for t in ts]
print('ALL PASS' if len(res) == len(cases) and all(res) else 'FAILED'); sys.exit(not (len(res) == len(cases) and all(res)))
