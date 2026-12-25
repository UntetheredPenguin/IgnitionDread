import CryptoKit
import Foundation

/// "Check for updates": asks this project's release page, only when it is pressed, whether there is a newer version. These two apps are made on the player's own computer, so they cannot replace
/// themselves: the button then opens the release page. update.json is signed; the signature is checked before it is read (the ExoLink and Android apps use the same file)
enum UpdateCheck {
    static let page = URL(string: "https://github.com/UntetheredPenguin/IgnitionDread/releases/latest")!
    private static let pub = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEXR7i+rM8IJ04OQ9LnAjIcokyFu5wX6WFKTDJyIgsEdAaqdVCcx686voi8whMueoHF+ryBiATC3VAiCiAwhGIgw=="
    struct Info: Decodable { let version: String; let notes: String? }
    enum Answer { case newest, newer(Info), failed(String) }
    static func parse(_ json: Data, _ sig: Data) -> Info? {
        guard let k = Data(base64Encoded: pub), let key = try? P256.Signing.PublicKey(derRepresentation: k), let t = String(data: sig, encoding: .ascii),
              let d = Data(base64Encoded: t.trimmingCharacters(in: .whitespacesAndNewlines)), let g = try? P256.Signing.ECDSASignature(derRepresentation: d), key.isValidSignature(g, for: json),
              let i = try? JSONDecoder().decode(Info.self, from: json), i.version.range(of: #"^\d{1,4}(\.\d{1,4}){1,3}$"#, options: .regularExpression) != nil else { return nil }
        return i
    }
    static func newer(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }
    @MainActor static func ask(current: String) async -> Answer {
        let c = URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest = 15; c.httpAdditionalHeaders = ["User-Agent": "ExoLink"]; let s = URLSession(configuration: c)
        func get(_ n: String) async -> Data? {
            guard let (d, r) = try? await s.data(from: page.appendingPathComponent("download").appendingPathComponent(n)), (r as? HTTPURLResponse)?.statusCode == 200, d.count < 65536 else { return nil }
            return d
        }
        guard let j = await get("update.json"), let g = await get("update.json.sig") else { return .failed("The release page could not be reached. Please check your internet connection and try again.") }
        guard let i = parse(j, g) else { return .failed("The answer could not be verified. Please try again later.") }
        return newer(i.version, current) ? .newer(i) : .newest
    }
}
