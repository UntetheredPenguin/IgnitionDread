// Problem reports (the launcher's Tools, LauncherTools.swift): what the masking takes out of a log or a system description before anything goes into a report. The player checks
// the preview before a ZIP is made, and nothing is sent: a report only ever goes where the player attaches it. Ideas from the PC port's report page; our own code.
// Taken out: the home folder and the account name (paths), the person's full name, this Mac's names, e-mail addresses, IPv4 and IPv6 addresses (public and local), network
// hardware (MAC) addresses, identifiers shaped like UUIDs, this Mac's serial number, a device serial after adb's -s, and values after words such as password, token, key or pin
import Foundation

enum ReportMask {
    struct Context {
        var home = NSHomeDirectory()
        #if os(macOS)
        var user = NSUserName()
        var fullName = NSFullUserName()
        var hostNames: [String] = ReportMask.names(ProcessInfo.processInfo.hostName, Host.current().localizedName ?? "")
        var serial: String? = ReportMask.macSerial()
        #else   // iPhone / iPad: apps are not told the owner's name or the serial number; the host name can carry the device's
        var user = ""
        var fullName = ""
        var hostNames: [String] = ReportMask.names(ProcessInfo.processInfo.hostName, "").filter { !$0.lowercased().hasPrefix("localhost") }
        var serial: String?
        #endif
    }

    /// This Mac's names as logs write them: the host name with and without .local, the computer name, and that name as Bonjour turns it into a host name (spaces to -, no ')
    static func names(_ host: String, _ computer: String) -> [String] {
        var n = [host, computer]
        if host.hasSuffix(".local") { n.append(String(host.dropLast(6))) }
        let h = computer.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: " ", with: "-")
        if !h.isEmpty { n.append(h) }
        return n.filter { $0.count >= 3 }.sorted { $0.count > $1.count }   // the longest first: a name that contains another is replaced whole
    }

    static func mask(_ text: String, _ c: Context = Context()) -> String {
        var t = text
        if c.home.count > 1 { t = t.replacingOccurrences(of: c.home, with: "~") }
        t = re(t, #"/[U]sers/[^/\s"']+"#, "/Users/[user]")   // [U]: the builder export's own path filter must not rewrite this pattern
        for n in c.hostNames + [c.fullName] where n.count >= 3 { t = t.replacingOccurrences(of: n, with: "[computer]", options: .caseInsensitive) }
        if let s = c.serial, s.count >= 6 { t = t.replacingOccurrences(of: s, with: "[serial]") }
        t = re(t, #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, "[email]")
        // each part of the person's name on its own (a first name in a Bonjour or device name); whole words only
        for part in c.fullName.split(separator: " ") where part.count >= 3 { t = re(t, "(?i)\\b" + NSRegularExpression.escapedPattern(for: String(part)) + "\\b", "[name]") }
        t = re(t, #"(?i)\b(adb\s+-s\s+)\S+"#, "$1[device]")
        t = re(t, #"(?i)\b(password|passwd|token|secret|api[_-]?key|key|pin)(\s*[=:]\s*)\S+"#, "$1$2[hidden]")
        t = re(t, #"\b[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b"#, "[id]")
        t = re(t, #"\b(?:[0-9a-fA-F]{2}[:-]){5}[0-9a-fA-F]{2}\b"#, "[mac]")
        // online play: a room code (four words of consonant-vowel pairs) lets anybody join, a friend code (16 characters) names a player
        t = re(t, #"\b(?:[bcdfghjklmnpqrstvwxz][aeiouy]){2}(?:-(?:[bcdfghjklmnpqrstvwxz][aeiouy]){2}){3}\b"#, "[room code]")
        t = re(t, #"\b[0-9A-HJKMNP-TV-Z]{4}(?:-[0-9A-HJKMNP-TV-Z]{4}){3}\b"#, "[friend code]")
        t = re(t, #"(?<![\w.])(?:(?:25[0-5]|2[0-4]\d|1?\d?\d)\.){3}(?:25[0-5]|2[0-4]\d|1?\d?\d)(?![\w.])"#, "[ip]")
        // IPv6: a run of hex groups with '::', or at least five groups (times such as 23:12:05 have three)
        t = re(t, #"(?<![\w:])(?:[0-9a-fA-F]{0,4}:){2,7}[0-9a-fA-F]{0,4}(?![\w:])"#) { m in
            let groups = m.split(separator: ":", omittingEmptySubsequences: false)
            return m.contains("::") || groups.count >= 5 ? "[ipv6]" : m
        }
        // Loopback addresses carry nothing about the player: shown again as themselves
        return t
    }

    static func re(_ s: String, _ pattern: String, _ template: String) -> String {
        guard let r = try? NSRegularExpression(pattern: pattern) else { return s }
        return r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: template)
    }
    static func re(_ s: String, _ pattern: String, _ f: (String) -> String) -> String {
        guard let r = try? NSRegularExpression(pattern: pattern) else { return s }
        var out = "", last = s.startIndex
        for m in r.matches(in: s, range: NSRange(s.startIndex..., in: s)) {
            guard let rg = Range(m.range, in: s) else { continue }
            out += s[last..<rg.lowerBound]; out += f(String(s[rg])); last = rg.upperBound
        }
        return out + s[last...]
    }

    #if os(macOS)
    /// This Mac's serial number (IOPlatformSerialNumber through ioreg), to take it out of reports; nil when it cannot be read
    static func macSerial() -> String? {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg"); p.arguments = ["-rd1", "-c", "IOPlatformExpertDevice"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let d = pipe.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        guard let s = String(data: d, encoding: .utf8), let r = s.range(of: #""IOPlatformSerialNumber" = "([^"]+)""#, options: .regularExpression) else { return nil }
        return s[r].split(separator: "\"").dropFirst(3).first.map(String.init)
    }
    #endif
}
