// Orbitals Share for iPhone / iPad: the connection (share/PROTOCOL.md), the picture (H.264 into AVSampleBufferDisplayLayer) and the sound (raw PCM into an AVAudioSourceNode).
import GameController
import Foundation
import UIKit
import Network
import AVFoundation
import CoreMedia
import VideoToolbox

/// Switch button bits and sticks, as share/PROTOCOL.md (nxnative dm_input.h).
struct PadState: Equatable {
    static let A: UInt64 = 1 << 0, B: UInt64 = 1 << 1, X: UInt64 = 1 << 2, Y: UInt64 = 1 << 3
    static let LS: UInt64 = 1 << 4, RS: UInt64 = 1 << 5, L: UInt64 = 1 << 6, R: UInt64 = 1 << 7
    static let ZL: UInt64 = 1 << 8, ZR: UInt64 = 1 << 9, PLUS: UInt64 = 1 << 10, MINUS: UInt64 = 1 << 11
    static let LEFT: UInt64 = 1 << 12, UP: UInt64 = 1 << 13, RIGHT: UInt64 = 1 << 14, DOWN: UInt64 = 1 << 15
    var buttons: UInt64 = 0
    var lx: Int32 = 0, ly: Int32 = 0, rx: Int32 = 0, ry: Int32 = 0

    static func axis(_ v: Float) -> Int32 { Int32((max(-1, min(1, v)) * 32767).rounded()) }
    var idle: Bool { buttons == 0 && abs(lx) < 2000 && abs(ly) < 2000 && abs(rx) < 2000 && abs(ry) < 2000 }

    /// Both sources at once: buttons together, each stick from whichever is pushed further.
    static func merge(_ a: PadState, _ b: PadState) -> PadState {
        var o = PadState(); o.buttons = a.buttons | b.buttons
        let la = Int64(a.lx) * Int64(a.lx) + Int64(a.ly) * Int64(a.ly), lb = Int64(b.lx) * Int64(b.lx) + Int64(b.ly) * Int64(b.ly)
        (o.lx, o.ly) = la >= lb ? (a.lx, a.ly) : (b.lx, b.ly)
        let ra = Int64(a.rx) * Int64(a.rx) + Int64(a.ry) * Int64(a.ry), rb = Int64(b.rx) * Int64(b.rx) + Int64(b.ry) * Int64(b.ry)
        (o.rx, o.ry) = ra >= rb ? (a.rx, a.ry) : (b.rx, b.ry)
        return o
    }
}

enum Prefs {
    static let d = UserDefaults.standard
    static var touchMode: String { get { d.string(forKey: "touch") ?? "auto" } set { d.set(newValue, forKey: "touch") } }   // auto, on, off
    /// (27 Dec 2026) auto: a PlayStation pad's cross and an Xbox pad's A confirm, a Nintendo pad follows its letters; place: the right button confirms; letter: the lower one. An older "swap" stays "letter"
    static var padLayout: String { get { d.string(forKey: "pad_layout") ?? (d.bool(forKey: "nintendo") ? "letter" : "auto") } set { d.set(newValue, forKey: "pad_layout") } }
    /// the newest version a host has named (HELLO "app"), when it is newer than this app's; nil: none
    static var newerHost: String? { guard let v = d.string(forKey: "host_version"), UpdateCheck.newer(v, own) else { return nil }; return v }
    static func sawHost(_ v: String) { if v.range(of: #"^\d{1,4}(\.\d{1,4}){1,3}$"#, options: .regularExpression) != nil { d.set(v, forKey: "host_version") } }
    static let own: String = getenv("DM_PROJECT_VERSION").map { String(cString: $0).replacingOccurrences(of: "v", with: "") } ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"   // (in the game app its marketing version is the game's)
    static func byLetter(_ c: GCController?) -> Bool {   // the button GameController names A is the game's A (a Nintendo pad's names are the letters on it)
        let k = c?.productCategory ?? ""; if k == "Switch Pro Controller" || k.contains("Joy-Con") { return true }
        return padLayout != "place"
    }
    static var opacity: Double { get { d.object(forKey: "opacity") as? Double ?? 0.45 } set { d.set(newValue, forKey: "opacity") } }
    static var lastHost: String { get { d.string(forKey: "last_host") ?? "" } set { d.set(newValue, forKey: "last_host") } }
    /// Player 2's field of view setting, sent on connecting (nil: the host's default).
    static var fov: Double? { get { d.object(forKey: "fov") as? Double } set { if let v = newValue { d.set(v, forKey: "fov") } else { d.removeObject(forKey: "fov") } } }
    /// Rumble from the game (RUMBLE 0x08) on a controller with haptics, and its strength (views plan 1, as the Android lite app)
    static var hud: Bool { get { d.object(forKey: "hud") as? Bool ?? true } set { d.set(newValue, forKey: "hud") } }   // the fps / ms / player line
    static var rumble: Bool { get { d.object(forKey: "rumble") as? Bool ?? true } set { d.set(newValue, forKey: "rumble") } }
    static var camSpeed: Int { get { d.object(forKey: "cam_speed") as? Int ?? 72 } set { d.set(newValue, forKey: "cam_speed") } }   // the camera stick on the screen, 30..100 %
    static var rumbleGain: Double { get { d.object(forKey: "rumble_gain") as? Double ?? 1 } set { d.set(newValue, forKey: "rumble_gain") } }
}

protocol ShareConnectionDelegate: AnyObject {
    func shareHello(width: Int, height: Int)
    func shareVideo(key: Bool, data: Data)
    /// Stream 1 (VIDEO flags bit 1): the other player's view, sent after a VIEW for stream 1
    func shareVideo1(key: Bool, data: Data)
    /// RUMBLE (0x08): u8 strength 0..255 of this player's controller
    func shareRumble(_ v: Int)
    /// LAYOUT (0x06): 1 while the game shows two views, 0 while one picture (the other view idles)
    func shareLayout(split: Bool)
    func shareAudio(pcm: Data)
    func sharePong(rttMs: Double)
    func shareClosed(_ why: String)
    func shareReady()
    /// INFO: the host's view of this player's settings (JSON, PROTOCOL.md).
    func shareInfo(_ o: [String: Any])
    func shareNotice(kind: Int, seconds: Int, title: String, text: String)
}

extension ShareConnectionDelegate {   // (stage 1 of the iOS lite port, 1 Dec: defaults until the stream screen handles them)
    func shareVideo1(key: Bool, data: Data) {}
    func shareRumble(_ v: Int) {}
    func shareLayout(split: Bool) {}
}

// BEGIN UdpMedia (share/ios/test_udp.sh compiles this part on its own)
/// UDP media (share/PROTOCOL.md): puts the packets of a frame together, asks for lost ones again, skips a frame that cannot be completed in time. The same rules as the
/// Android app's UdpLink.java. onVideo(stream, key, access unit), onAudio(pcm) and askKey are called on this object's thread.
final class UdpMedia {
    private struct Frame { var parts: [Data?]; var got = 0; let key: Bool; let t0: Double }
    private struct Miss { var t: Double; var tries = 0; let born: Double }
    private static let hdr = 24, giveUp = 0.120, missDrop = 0.400
    private let fd: Int32, token: UInt32
    private let onVideo: (Int, Bool, Data) -> Void, onAudio: (Data) -> Void, askKey: () -> Void
    private let lock = NSLock()
    private var closing = false, rttS = 0.020
    private var frames: [[UInt32: Frame]] = [[:], [:]], next: [Int64] = [-1, -1], maxFid: [Int64] = [-1, -1], blocked: [Double] = [0, 0]
    private var highest: Int64 = -1, missing: [Int64: Miss] = [:], lastKey = 0.0
    private var rep = [UInt32](repeating: 0, count: 5)   // packets, lost for good, frames skipped, asked again, recovered
    private(set) var total = [UInt64](repeating: 0, count: 5)
    private(set) var acked = false

    /// addr: the TCP connection's peer (numeric, IPv4 or IPv6 with its scope); nil when the socket cannot be made
    init?(addr: String, port: UInt16, token: UInt32, onVideo: @escaping (Int, Bool, Data) -> Void, onAudio: @escaping (Data) -> Void, askKey: @escaping () -> Void) {
        var h = addrinfo(); h.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV; h.ai_socktype = SOCK_DGRAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(addr, String(port), &h, &res) == 0, let ai = res else { return nil }
        defer { freeaddrinfo(res) }
        let f = socket(ai.pointee.ai_family, SOCK_DGRAM, 0)
        guard f >= 0 else { return nil }
        var buf: Int32 = 4 << 20; if setsockopt(f, SOL_SOCKET, SO_RCVBUF, &buf, 4) != 0 { buf = 1 << 20; setsockopt(f, SOL_SOCKET, SO_RCVBUF, &buf, 4) }
        var cls: Int32 = NET_SERVICE_TYPE_VI; setsockopt(f, SOL_SOCKET, SO_NET_SERVICE_TYPE, &cls, 4)   // Wi-Fi's video queue where honoured
        var tv = timeval(tv_sec: 0, tv_usec: 4000); setsockopt(f, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard connect(f, ai.pointee.ai_addr, ai.pointee.ai_addrlen) == 0 else { Darwin.close(f); return nil }
        fd = f; self.token = token; self.onVideo = onVideo; self.onAudio = onAudio; self.askKey = askKey
        let t = Thread { [self] in loop() }   // holds this object until close()
        t.qualityOfService = .userInteractive; t.name = "share-udp"; t.start()
    }

    /// The thread ends within a few ms and closes the socket itself (never while it still reads from it).
    func close() { lock.lock(); closing = true; lock.unlock() }
    func setRtt(_ s: Double) { lock.lock(); rttS = max(0.001, s); lock.unlock() }

    private static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    private func count(_ i: Int, _ n: Int = 1) { rep[i] &+= UInt32(n); total[i] &+= UInt64(n) }

    private func tx(_ kind: Character, _ words: ArraySlice<UInt32> = [], n: Int = 0) {
        var d = Data(capacity: 8 + words.count * 4)
        d.append(contentsOf: [0xD5, kind.asciiValue!, UInt8(n & 0xff), UInt8(n >> 8)])
        for w in [token] + words { withUnsafeBytes(of: w.littleEndian) { d.append(contentsOf: $0) } }
        _ = d.withUnsafeBytes { Darwin.send(fd, $0.baseAddress, d.count, 0) }
    }

    private func nack(_ seqs: [Int64]) {
        let s = seqs.map { UInt32(truncatingIfNeeded: $0) }
        for i in stride(from: 0, to: s.count, by: 256) { let part = s[i..<min(i + 256, s.count)]; tx("N", part, n: part.count); count(3, part.count) }
    }

    private func loop() {
        var buf = [UInt8](repeating: 0, count: 2048), hello = 0.0, report = Self.now(), rtt = 0.020
        while true {
            lock.lock(); let end = closing; rtt = rttS; lock.unlock()
            if end { break }
            var t = Self.now()
            if t - hello >= (acked ? 1.0 : 0.2) { hello = t; tx("H") }
            let n = recv(fd, &buf, buf.count, 0), e = errno
            t = Self.now()
            if n > 0 { buf.withUnsafeBytes { packet(UnsafeRawBufferPointer(rebasing: $0[0..<n]), t) } }
            else if n < 0 && e != EAGAIN && e != EINTR { usleep(5000) }   // e.g. "port unreachable" while the host restarts its socket
            housekeeping(t, rtt)
            if t - report >= 0.25 { report = t; tx("R", rep[...]); rep = [UInt32](repeating: 0, count: 5) }
        }
        Darwin.close(fd)
    }

    private func packet(_ b: UnsafeRawBufferPointer, _ now: Double) {
        guard b.count >= 4, b[0] == 0xD5 else { return }
        func le32(_ o: Int) -> UInt32 { UInt32(littleEndian: b.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
        func le16(_ o: Int) -> Int { Int(UInt16(littleEndian: b.loadUnaligned(fromByteOffset: o, as: UInt16.self))) }
        if b[1] == 0x68 { acked = true; return }                                        // 'h': the host answered
        if b[1] == 0x41 { if b.count > 12 { onAudio(Data(b[12...])) }; return }          // 'A'
        guard b[1] == 0x56, b.count >= Self.hdr else { return }                          // 'V'
        let key = b[2] & 1 != 0, st = b[2] & 2 != 0 ? 1 : 0, seq = Int64(le32(4)), fid = le32(8), idx = le16(12), cnt = le16(14)
        count(0)
        if highest < 0 || highest - seq > 100_000 { highest = seq; missing.removeAll() }   // first packet, or the host restarted its counter
        else if seq > highest {
            if seq > highest + 1 {
                let ask = Array(max(highest + 1, seq - 512)..<seq)
                for q in ask { missing[q] = Miss(t: now, born: now) }
                nack(ask)
            }
            highest = seq
        } else if missing.removeValue(forKey: seq) != nil { count(4) }
        guard idx < cnt, next[st] < 0 || Int64(fid) >= next[st] else { return }
        maxFid[st] = max(maxFid[st], Int64(fid))
        if next[st] >= 0, Int64(fid) > next[st], blocked[st] == 0 { blocked[st] = now }
        var f = frames[st].removeValue(forKey: fid) ?? Frame(parts: Array(repeating: nil, count: cnt), key: key, t0: now)   // taken out and put back: no copy of its parts
        if f.parts.count == cnt, f.parts[idx] == nil { f.parts[idx] = Data(b[Self.hdr...]); f.got += 1 }
        frames[st][fid] = f
        deliver(st, now)
    }

    private func deliver(_ st: Int, _ now: Double) {
        if next[st] < 0 {   // waiting for a key frame: the oldest complete one
            guard let k = frames[st].filter({ $0.value.key && $0.value.got == $0.value.parts.count }).keys.min() else { return }
            next[st] = Int64(k); frames[st] = frames[st].filter { $0.key >= k }
        }
        while let f = frames[st][UInt32(truncatingIfNeeded: next[st])], f.got == f.parts.count {
            frames[st].removeValue(forKey: UInt32(truncatingIfNeeded: next[st])); next[st] += 1
            blocked[st] = maxFid[st] >= next[st] ? now : 0
            var d = Data(capacity: f.parts.reduce(0) { $0 + $1!.count }); for p in f.parts { d.append(p!) }
            onVideo(st, f.key, d)
        }
    }

    private func housekeeping(_ now: Double, _ rtt: Double) {
        if !missing.isEmpty {
            let retry = max(0.015, rtt * 1.5); var ask: [Int64] = []
            for (q, m) in missing {
                if now - m.born > Self.missDrop { missing.removeValue(forKey: q); count(1) }
                else if m.tries < 3, now - m.t >= retry { missing[q]!.t = now; missing[q]!.tries += 1; ask.append(q) }
            }
            if !ask.isEmpty { nack(ask.sorted()) }
        }
        for st in 0..<2 {
            if next[st] >= 0, maxFid[st] >= next[st] {
                let f = frames[st][UInt32(truncatingIfNeeded: next[st])]
                if (blocked[st] != 0 && now - blocked[st] > Self.giveUp) || (f != nil && now - f!.t0 > Self.giveUp * 3) {
                    count(2); next[st] = -1; blocked[st] = 0; lastKey = now; tx("K"); askKey(); deliver(st, now)
                }
            }
            if frames[st].count > 90 { frames[st] = frames[st].filter { now - $0.value.t0 <= 1 } }
            if next[st] < 0, maxFid[st] >= 0, now - lastKey > 0.3 { lastKey = now; tx("K") }
        }
    }
}
// END UdpMedia

final class ShareConnection {
    weak var delegate: ShareConnectionDelegate?
    private let conn: NWConnection?
    private var fd: Int32 = -1   // the online link's socket (LiteLink.open): the same framed protocol, read by a thread
    private let q = DispatchQueue(label: "share.net", qos: .userInteractive)
    private var closed = false
    private var opusSeen = 0, opusBad = 0, opusLoud = 0
    private var opus: OpusDecoder?   // on the link's reading thread only
    private var udp: UdpMedia?   // on q: made at HELLO when the host offers it (not over the online link, which carries its own)

    /// Private, link-local or loopback addresses only (10/8, 172.16/12, 192.168/16, 169.254/16, 127/8; fe80::/10, fd00::/8, ::1)
    static func isLocal(_ ep: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = ep else { return true }   // a Bonjour service: resolved on the local network
        switch host {
        case .ipv4(let a):
            let b = [UInt8](a.rawValue)
            return b[0] == 10 || (b[0] == 172 && (b[1] & 0xf0) == 16) || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) || b[0] == 127
        case .ipv6(let a):
            let b = [UInt8](a.rawValue)
            return a.isLoopback || a.isLinkLocal || b[0] == 0xfd || (a.asIPv4.map { isLocal(.hostPort(host: .ipv4($0), port: 0)) } ?? false)
        default: return false
        }
    }

    init(endpoint: NWEndpoint) {
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        let params = NWParameters(tls: nil, tcp: tcp); params.serviceClass = .interactiveVideo
        conn = NWConnection(to: endpoint, using: params)
    }

    /// Online GameShare: the link's end of a socket pair (hle_sharelink.c share_link_open), already up
    init(fd: Int32) { conn = nil; self.fd = fd }

    func start() {
        if fd >= 0 {
            send(0x10, Data("iOS \(UIDeviceName.name)".utf8)); delegate?.shareReady()
            let f = fd
            Thread.detachNewThread { [weak self] in
                func readAll(_ n: Int) -> Data? {
                    var d = Data(count: n), got = 0
                    while got < n { let k = d.withUnsafeMutableBytes { read(f, $0.baseAddress! + got, n - got) }; if k <= 0 { return nil }; got += k }
                    return d
                }
                while let h = readAll(4) {
                    let len = Int(h.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
                    guard len >= 1, len <= 64 << 20, let b = readAll(len) else { break }
                    guard let self, !self.closed else { return }
                    self.handle(b)
                }
                self?.finish("the online link closed")
            }
            return
        }
        guard let conn else { return }
        conn.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                if let ep = self.conn?.currentPath?.remoteEndpoint, !Self.isLocal(ep) { self.finish("not on the local network"); return }   // the stream never crosses the internet
                self.send(0x10, Data("iOS \(UIDeviceName.name)".utf8))
                self.delegate?.shareReady()
                self.readHeader()
            case .failed(let e): self.finish("\(e)")
            case .waiting(let e): self.finish("waiting: \(e)")
            case .cancelled: self.finish("closed")
            default: break
            }
        }
        conn.start(queue: q)
    }

    private func finish(_ why: String) {
        if closed { return }
        closed = true; conn?.cancel(); closeFd(); stopUdp(); delegate?.shareClosed(why)
    }

    func close() { closed = true; conn?.cancel(); closeFd(); stopUdp() }
    deinit { udp?.close() }
    private func stopUdp() { q.async { self.udp?.close(); self.udp = nil } }

    /// UDP media: the host sends video and sound there from the first answered hello on; everything else stays on TCP. An older host offers none.
    private func startUdp(_ hello: [String: Any]) {
        guard udp == nil, !closed, let conn, let port = (hello["udp"] as? NSNumber)?.uint16Value, port > 0, let token = (hello["udp_token"] as? NSNumber)?.uint32Value,
              case let .hostPort(host, _)? = conn.currentPath?.remoteEndpoint else { return }
        let addr: String
        switch host { case .ipv4(let a): addr = "\(a)"; case .ipv6(let a): addr = "\(a)"; default: return }   // with the interface scope ("fe80::1%en0")
        let own = { [weak self] (f: @escaping (ShareConnection) -> Void) in self?.q.async { if let self, !self.closed { f(self) } } }   // the delegate hears everything on q, as over TCP
        udp = UdpMedia(addr: addr, port: port, token: token,
                       onVideo: { st, key, d in own { if st == 1 { $0.delegate?.shareVideo1(key: key, data: d) } else { $0.delegate?.shareVideo(key: key, data: d) } } },
                       onAudio: { pcm in own { $0.delegate?.shareAudio(pcm: pcm) } }, askKey: { [weak self] in self?.requestKeyFrame() })
        if udp == nil { fputs("lite: no UDP, everything over TCP\n", stderr) }
    }
    private func closeFd() { q.async { if self.fd >= 0 { shutdown(self.fd, SHUT_RDWR); Darwin.close(self.fd); self.fd = -1 } } }

    private func readHeader() {
        conn?.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] d, _, done, err in
            guard let self, !self.closed else { return }
            if let err { self.finish("\(err)"); return }
            guard let d, d.count == 4 else { self.finish(done ? "host closed" : "short read"); return }
            let len = Int(d.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }.littleEndian)
            guard len >= 1, len <= 64 << 20 else { self.finish("bad length \(len)"); return }
            self.readBody(len)
        }
    }

    private func readBody(_ len: Int) {
        conn?.receive(minimumIncompleteLength: len, maximumLength: len) { [weak self] d, _, done, err in
            guard let self, !self.closed else { return }
            if let err { self.finish("\(err)"); return }
            guard let d, d.count == len else { self.finish(done ? "host closed" : "short read"); return }
            self.handle(d)
            self.readHeader()
        }
    }

    private func handle(_ m: Data) {
        let type = m[m.startIndex]
        let p = m.dropFirst()
        switch type {
        case 0x01:
            if let o = try? JSONSerialization.jsonObject(with: Data(p)) as? [String: Any] {
                startUdp(o)
                if let v = o["app"] as? String { Prefs.sawHost(v) }
                delegate?.shareHello(width: o["width"] as? Int ?? 1920, height: o["height"] as? Int ?? 1080)
            }
        case 0x02:
            guard p.count > 9 else { return }
            let f = p[p.startIndex]
            if f & 2 != 0 { delegate?.shareVideo1(key: f & 1 != 0, data: Data(p.dropFirst(9))) } else { delegate?.shareVideo(key: f & 1 != 0, data: Data(p.dropFirst(9))) }
        case 0x06:
            if p.count >= 1 { delegate?.shareLayout(split: p[p.startIndex] != 0) }
        case 0x08:
            if p.count >= 1 { delegate?.shareRumble(Int(p[p.startIndex])) }
        case 0x03:
            guard p.count > 8 else { return }
            delegate?.shareAudio(pcm: Data(p.dropFirst(8)))
        case 0x07:   // the online link: one Opus packet of 10 ms
            guard p.count > 8 else { return }
            if opus == nil { opus = OpusDecoder() }
            let pcm = opus?.decode(Data(p.dropFirst(8))); if let pcm { delegate?.shareAudio(pcm: pcm) }
            opusSeen += 1; if pcm == nil { opusBad += 1 } else if opusSeen % 500 == 0 { opusLoud = pcm!.withUnsafeBytes { $0.bindMemory(to: Int16.self).reduce(0) { max($0, abs(Int($1))) } } }
            if opusSeen % 500 == 0 { fputs("lite: sound over the internet: \(opusSeen) packets, \(opusBad) not decoded, peak \(opusLoud)\n", stderr) }   // every 5 s
        case 0x04:
            guard p.count >= 8 else { return }
            let sent = Data(p.prefix(8)).withUnsafeBytes { $0.loadUnaligned(as: UInt64.self) }.littleEndian
            udp?.setRtt(Double(nowUs() &- sent) / 1e6)
            delegate?.sharePong(rttMs: Double(nowUs() &- sent) / 1000)
        case 0x09:   // NOTICE (0.0.26): a card the host shows over the game
            guard p.count >= 2 else { return }
            let b = [UInt8](p), s = String(decoding: b[2...], as: UTF8.self).split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            delegate?.shareNotice(kind: Int(b[0]), seconds: Int(b[1]), title: s.first ?? "", text: s.count > 1 ? s[1] : "")
        case 0x05:
            if let o = try? JSONSerialization.jsonObject(with: Data(p)) as? [String: Any] { delegate?.shareInfo(o) }
        default: break
        }
    }

    private func nowUs() -> UInt64 { DispatchTime.now().uptimeNanoseconds / 1000 }

    private func send(_ type: UInt8, _ payload: Data) {
        var d = Data(capacity: 5 + payload.count)
        var l = UInt32(1 + payload.count).littleEndian
        withUnsafeBytes(of: &l) { d.append(contentsOf: $0) }
        d.append(type); d.append(payload)
        if conn == nil {   // the link's socket: written in order on the queue
            q.async { guard self.fd >= 0 else { return }; d.withUnsafeBytes { b in var o = 0; while o < b.count { let k = write(self.fd, b.baseAddress! + o, b.count - o); if k <= 0 { return }; o += k } } }
            return
        }
        conn?.send(content: d, completion: .contentProcessed { _ in })
    }

    func sendPad(_ s: PadState) {
        var d = Data(capacity: 24)
        func put<T: FixedWidthInteger>(_ v: T) { var x = v.littleEndian; withUnsafeBytes(of: &x) { d.append(contentsOf: $0) } }
        put(s.buttons); put(s.lx); put(s.ly); put(s.rx); put(s.ry)
        send(0x11, d)
    }
    func requestKeyFrame() { send(0x12, Data()) }
    /// SETTINGS: {"fov":1.2}, or {"fov":null} for the host's default.
    func sendFov(_ k: Double?) { send(0x14, Data((k.map { String(format: "{\"fov\":%.2f}", locale: Locale(identifier: "en_US_POSIX"), $0) } ?? "{\"fov\":null}").utf8)) }
    func ping() { var t = nowUs().littleEndian; send(0x13, withUnsafeBytes(of: &t) { Data($0) }) }
    /// SETTINGS (0x14) with any JSON object, e.g. {"gamepad":1,"tvown":0} or {"padview":1}
    func sendSettings(_ json: String) { send(0x14, Data(json.utf8)) }
    /// VIEW (0x15): u16 w, h of this device's area for the stream, u8 stream (0 own view, 1 the other player's; 0 x 0 stops stream 1), u8 flags (bit 0: both are shown side by side)
    func sendView(_ w: Int, _ h: Int, stream: Int, split: Bool) {
        var d = Data(); var ww = UInt16(clamping: w).littleEndian, hh = UInt16(clamping: h).littleEndian
        withUnsafeBytes(of: &ww) { d.append(contentsOf: $0) }; withUnsafeBytes(of: &hh) { d.append(contentsOf: $0) }; d.append(UInt8(stream)); d.append(split ? 1 : 0)
        send(0x15, d)
    }
    /// C_HELLO (0x10): this client's name, for the host's log
    func sendClientHello(_ name: String) { send(0x10, Data(name.utf8)) }
}

enum UIDeviceName { static var name: String { UIDevice.current.model } }

/// Annex B H.264 into CMSampleBuffers for an AVSampleBufferDisplayLayer: the format from the key frame's SPS / PPS, the rest as AVCC (4-byte lengths).
final class H264Feeder {
    private(set) var format: CMVideoFormatDescription?

    private static func nals(_ d: Data) -> [Data] {
        var out: [Data] = []
        d.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            let p = b.bindMemory(to: UInt8.self); let n = p.count
            var i = 0, start = -1
            while i + 3 <= n {
                if p[i] == 0 && p[i + 1] == 0 && (p[i + 2] == 1 || (i + 3 < n && p[i + 2] == 0 && p[i + 3] == 1)) {
                    let sc = p[i + 2] == 1 ? 3 : 4
                    if start >= 0 { out.append(Data(p[start..<i])) }
                    i += sc; start = i
                } else { i += 1 }
            }
            if start >= 0 && start < n { out.append(Data(p[start..<n])) }
        }
        return out
    }

    func sample(_ annexB: Data, key: Bool) -> CMSampleBuffer? {
        let units = H264Feeder.nals(annexB)
        var sps: Data?, pps: Data?, body = Data()
        for u in units where !u.isEmpty {
            switch u[u.startIndex] & 0x1f {
            case 7: sps = u
            case 8: pps = u
            default:
                var l = UInt32(u.count).bigEndian
                withUnsafeBytes(of: &l) { body.append(contentsOf: $0) }; body.append(u)
            }
        }
        if let sps, let pps {
            var fd: CMFormatDescription?
            sps.withUnsafeBytes { s in pps.withUnsafeBytes { p in
                let ptrs = [s.bindMemory(to: UInt8.self).baseAddress!, p.bindMemory(to: UInt8.self).baseAddress!]
                let sizes = [sps.count, pps.count]
                _ = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: 2, parameterSetPointers: ptrs,
                                                                        parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &fd)
            } }
            if let fd { format = fd }
        }
        guard let format, !body.isEmpty else { return nil }
        var bb: CMBlockBuffer?
        let len = body.count
        guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: len, blockAllocator: nil, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: len, flags: 0, blockBufferOut: &bb) == noErr, let bb else { return nil }
        body.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: bb, offsetIntoDestination: 0, dataLength: len) }
        var sb: CMSampleBuffer?; var size = len
        guard CMSampleBufferCreateReady(allocator: nil, dataBuffer: bb, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil,
                                        sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sb) == noErr, let sb else { return nil }
        if let at = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(at) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(at, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
            if !key { CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_NotSync).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()) }
        }
        return sb
    }
}

/// AUDIO_OPUS (0x07, PROTOCOL.md): one 10 ms packet, 48 kHz stereo, into s16 PCM, with the system's own decoder
final class OpusDecoder {
    private let conv: AVAudioConverter, inFmt: AVAudioFormat, outFmt: AVAudioFormat
    init?() {
        var d = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatOpus, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: 480, mBytesPerFrame: 0, mChannelsPerFrame: 2, mBitsPerChannel: 0, mReserved: 0)
        guard let i = AVAudioFormat(streamDescription: &d), let o = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 48000, channels: 2, interleaved: true), let c = AVAudioConverter(from: i, to: o) else { fputs("[RED] sound: no Opus decoder\n", stderr); return nil }
        conv = c; inFmt = i; outFmt = o
    }
    func decode(_ packet: Data) -> Data? {
        guard !packet.isEmpty, packet.count <= 2000, let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: 480) else { return nil }
        let b = AVAudioCompressedBuffer(format: inFmt, packetCapacity: 1, maximumPacketSize: packet.count)
        packet.copyBytes(to: b.data.assumingMemoryBound(to: UInt8.self), count: packet.count); b.byteLength = UInt32(packet.count); b.packetCount = 1
        b.packetDescriptions?.pointee = AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(packet.count))
        var given = false, err: NSError?
        conv.convert(to: out, error: &err) { _, st in if given { st.pointee = .noDataNow; return nil }; given = true; st.pointee = .haveData; return b }
        guard err == nil, out.frameLength > 0, let p = out.int16ChannelData else { return nil }
        return Data(bytes: p[0], count: Int(out.frameLength) * 4)
    }
}

/// 48 kHz stereo s16 from the host into the output through a small ring (about 30 ms of lead, at most 150 ms; older sound is dropped).
final class SharePlayer {
    private let engine = AVAudioEngine()
    private var ring = [Float](repeating: 0, count: 48000 * 2)
    private var w = 0, r = 0
    private let lock = NSLock()
    private var started = false

    func start() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
        try? s.setPreferredIOBufferDuration(0.005)
        try? s.setActive(true)
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let src = AVAudioSourceNode(format: fmt) { [weak self] _, _, frames, abl -> OSStatus in
            guard let self else { return noErr }
            let bufs = UnsafeMutableAudioBufferListPointer(abl)
            let L = bufs[0].mData!.assumingMemoryBound(to: Float.self), R = bufs[1].mData!.assumingMemoryBound(to: Float.self)
            self.lock.lock()
            let cap = self.ring.count / 2
            for f in 0..<Int(frames) {
                if self.r < self.w { L[f] = self.ring[(self.r % cap) * 2]; R[f] = self.ring[(self.r % cap) * 2 + 1]; self.r += 1 } else { L[f] = 0; R[f] = 0 }
            }
            self.lock.unlock()
            return noErr
        }
        engine.attach(src)
        engine.connect(src, to: engine.mainMixerNode, format: fmt)
        if let v = getenv("DM_AUDIO_VOLUME").flatMap({ Float(String(cString: $0)) }) { engine.mainMixerNode.outputVolume = max(0, min(1, v / 100)) }   // tests: muted (0), as the game's DM_AUDIO_VOLUME
        try? engine.start()
        started = true
    }

    func push(_ pcm: Data) {
        let n = pcm.count / 4
        lock.lock()
        let cap = ring.count / 2
        pcm.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
            let s = b.bindMemory(to: Int16.self)
            for f in 0..<n {
                ring[(w % cap) * 2] = Float(Int16(littleEndian: s[f * 2])) / 32768
                ring[(w % cap) * 2 + 1] = Float(Int16(littleEndian: s[f * 2 + 1])) / 32768
                w += 1
            }
        }
        if w - r > 48000 * 15 / 100 { r = w - 48000 * 3 / 100 }   // fell behind: keep 30 ms
        lock.unlock()
    }

    func stop() { if started { engine.stop() } }
}
