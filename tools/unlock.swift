// swift tools/unlock.swift <game.nup> <file.locked> <result>: opens a ready-made app of share/prebuilt with your own game file.
// The same as lite-builder/src/unlock.go: the key comes from the checksum of a small program file in the .nup.
import CryptoKit
import Foundation
func stop(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
let a = CommandLine.arguments
guard a.count == 4, let f = FileHandle(forReadingAtPath: a[1]), let head = try? f.read(upToCount: 128), head.count == 128, head.prefix(4) == Data([0x4E, 0x55, 0x50, 1]) else { stop("This is not a .nup game file.") }
func num(_ d: Data, _ at: Int, _ n: Int) -> Int { guard at >= 0, at + n <= d.count else { stop("The game file's list is damaged.") }; return (0..<n).reversed().reduce(0) { ($0 << 8 | Int(d[d.startIndex + at + $1])) & 0x7fffffffffff } }
let size = num(head, 16, 8); guard size < 64 << 20, let toc = try? f.read(upToCount: size), toc.count == size, Data(SHA256.hash(data: toc)) == head.subdata(in: 24..<56) else { stop("The game file is damaged: copy it again.") }
let packages = num(toc, 4, 4), dirs = num(toc, 8, 8), files = num(toc, 16, 8), pool = num(toc, 24, 8), first = 48 + packages * 64 + dirs * 24
guard files < size / 80 + 1, dirs < size / 24 + 1, packages < size / 64 + 1 else { stop("The game file's list is damaged.") }
var keys: [SymmetricKey] = []
for i in 0..<files {
    let r = first + i * 80, o = pool + num(toc, r, 4), n = num(toc, r + 4, 4)
    if n == 7, o + n <= size, toc.subdata(in: o..<(o + n)) == Data("subsdk0".utf8) {
        keys.append(SymmetricKey(data: HMAC<SHA256>.authenticationCode(for: toc.subdata(in: (r + 32)..<(r + 64)), using: SymmetricKey(data: Data("Orbitals ExoLink, ready-made app, version 1".utf8)))))
    }
}
guard let b = FileManager.default.contents(atPath: a[2]), b.count > 80, b.prefix(6) == Data("EXOL1\n".utf8) else { stop("The ready-made app is missing or damaged: unpack the whole ZIP again.") }
let slots = Int(b[6]), body = 7 + slots * 60, magic = b.prefix(6)
for s in 0..<slots { for k in keys where body + 28 < b.count {
    let p = 7 + s * 60
    guard let box = try? AES.GCM.SealedBox(combined: b.subdata(in: p..<(p + 60))), let key = try? AES.GCM.open(box, using: k, authenticating: magic) else { continue }
    guard let all = try? AES.GCM.SealedBox(combined: b.subdata(in: body..<b.count)), let app = try? AES.GCM.open(all, using: SymmetricKey(data: key), authenticating: magic) else { stop("The ready-made app is damaged: unpack the whole ZIP again.") }
    do { try app.write(to: URL(fileURLWithPath: a[3])) } catch { stop(error.localizedDescription) }
    exit(0)
} }
stop("This game file does not open the ready-made app: it is another game, or a version this builder does not know yet.")
