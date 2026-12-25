// The native app only: the Lite mode's online link (online GameShare: room code, friends, Quick Match) through the host's own C files that this app links
// (ldn_link.c, ldn_rendezvous.c, hle_sharelink.c, Monocypher), as the Android lite's libsharelink.so. The game is not running: its network ignores the link's messages.
import Foundation

@_silgen_name("dm_link_start") private func c_link_start() -> Int32
@_silgen_name("dm_link_up") private func c_link_up() -> Int32
@_silgen_name("share_link_open") private func c_link_open(_ role: Int32) -> Int32
@_silgen_name("crypto_x25519_public_key") private func c_x25519_pub(_ pub: UnsafeMutablePointer<UInt8>, _ sec: UnsafePointer<UInt8>)
@_silgen_name("dm_friend_fp") private func c_friend_fp(_ S: UnsafePointer<UInt8>, _ fp: UnsafeMutablePointer<UInt8>)
@_silgen_name("dm_friend_code") private func c_friend_code(_ fp: UnsafePointer<UInt8>, _ out: UnsafeMutablePointer<CChar>)

enum LiteLinkNative {
    static func install() {
        LiteLink.start = { kv in
            for s in kv { if let eq = s.firstIndex(of: "=") { setenv(String(s[..<eq]), String(s[s.index(after: eq)...]), 1) } }
            return c_link_start()
        }
        LiteLink.up = { c_link_up() != 0 }
        LiteLink.open = { c_link_open(0) }
        LiteLink.friendCode = { key in
            guard key.count == 32 else { return nil }
            var S = [UInt8](repeating: 0, count: 32), fp = [UInt8](repeating: 0, count: 10), out = [CChar](repeating: 0, count: 20)
            key.withUnsafeBytes { c_x25519_pub(&S, $0.bindMemory(to: UInt8.self).baseAddress!) }
            c_friend_fp(S, &fp); c_friend_code(fp, &out)
            return String(cString: out)
        }
    }
}
