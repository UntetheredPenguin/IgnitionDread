// The builder's progress page: runs pipeline/build.sh, shows its steps and how far it is, asks its questions, keeps its log.
import SwiftUI
import Darwin

final class BuildRun: ObservableObject {
    enum Kind { case code, shaders, plain }
    struct Step { let name: String; let seconds: Double; let kind: Kind }   // seconds: about, on a fast Mac; only the shares matter
    static let gameSteps = [Step(name: "Check your game file", seconds: 5, kind: .plain), Step(name: "Unpack it", seconds: 45, kind: .plain),
                            Step(name: "Recompile the game", seconds: 320, kind: .code), Step(name: "Unpack the shaders", seconds: 45, kind: .shaders),
                            Step(name: "Translate the shaders", seconds: 600, kind: .shaders), Step(name: "Make the app", seconds: 220, kind: .plain)]
    @Published var title = "Getting ready"
    @Published var steps: [Step] = []
    @Published var at = 0
    @Published var line = ""
    @Published var detail = ""
    @Published var question: String?
    @Published var running = false
    @Published var failed = false
    @Published var done = false
    private(set) var log = "", stepStart = Date(), started = Date()
    private var part: Double?, process: Process?, master: FileHandle?, pending = "", activity: NSObjectProtocol?
    var kind: Kind { steps.indices.contains(at) && running ? steps[at].kind : .plain }

    /// 0...1 over all steps of this app. A step that tells no count moves on by the time it usually takes, and never reaches its end by itself
    func progress(_ now: Date) -> Double {
        if done { return 1 }
        guard steps.indices.contains(at) else { return 0 }
        let all = steps.reduce(0) { $0 + $1.seconds }, before = steps[..<at].reduce(0) { $0 + $1.seconds }
        let own = part ?? 0.95 * (1 - exp(-now.timeIntervalSince(stepStart) / (steps[at].seconds * 0.7)))
        return min(0.99, (before + steps[at].seconds * own) / all)
    }
    func minutesLeft(_ now: Date) -> Int? {
        let p = progress(now), t = now.timeIntervalSince(started)
        guard running, steps.count > 1, t > 40, p > 0.05 else { return nil }
        return max(1, Int((t * (1 - p) / p / 60).rounded(.up)))
    }

    func start(command: String) {
        guard !running else { return }
        reset(); running = true
        #if BUILD_TEST
        let command = ProcessInfo.processInfo.environment["BUILD_TEST_COMMAND"] ?? command
        #endif
        if let f = ProcessInfo.processInfo.environment["PCSTYLE_BUILD_REPLAY"] { return replay(f) }   // tests: the log of an earlier build
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], reason: "Building")
        var m: Int32 = 0, s: Int32 = 0
        guard openpty(&m, &s, nil, nil, nil) == 0 else { log = "The build could not be started on this Mac."; return finish(1) }
        var size = winsize(ws_row: 40, ws_col: 200, ws_xpixel: 0, ws_ypixel: 0); _ = ioctl(m, TIOCSWINSZ, &size)
        let p = Process(), end = FileHandle(fileDescriptor: s, closeOnDealloc: true), mine = FileHandle(fileDescriptor: m, closeOnDealloc: true)
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = ["-lc", command]   // a login shell, so that Homebrew's tools are found as in Terminal
        p.standardInput = end; p.standardOutput = end; p.standardError = end
        mine.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil } else { let t = String(decoding: d, as: UTF8.self); DispatchQueue.main.async { self?.take(t) } }
        }
        p.terminationHandler = { [weak self] p in DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.finish(p.terminationStatus) } }
        do { try p.run() } catch { log = error.localizedDescription; return finish(1) }
        try? end.close(); process = p; master = mine
    }
    private func reset() { title = "Getting ready"; steps = [Step(name: "Get ready", seconds: 60, kind: .plain)]; at = 0; line = ""; detail = ""; question = nil; failed = false; done = false; log = ""; pending = ""; part = nil; started = Date(); stepStart = started }
    func answer(_ yes: Bool) { question = nil; pending = ""; try? master?.write(contentsOf: Data((yes ? "y\n" : "n\n").utf8)) }
    func stop() {
        guard let p = process, p.isRunning else { return }
        let g = getpgid(p.processIdentifier); if g > 0 && g != getpgrp() { kill(-g, SIGTERM) } else { p.terminate() }
    }
    private func finish(_ code: Int32) {
        guard running else { return }
        if !pending.isEmpty { one(pending); pending = "" }
        running = false; question = nil; failed = code != 0; done = code == 0; master?.readabilityHandler = nil; master = nil; process = nil
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        title = done ? "Your files are ready" : "The build failed"
    }

    private func take(_ t: String) {
        pending += t.replacingOccurrences(of: "\r\n", with: "\n")
        while let i = pending.firstIndex(where: { $0 == "\n" || $0 == "\r" }) { let l = String(pending[..<i]); pending = String(pending[pending.index(after: i)...]); one(l) }
        if pending.hasSuffix("[y/N] ") { question = String(pending.dropLast(6)).trimmingCharacters(in: .whitespaces); log += pending + "\n" }
    }
    private func go(_ i: Int) { if i != at { at = i; stepStart = Date(); part = nil } }
    private func one(_ raw: String) {
        let l = raw.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        guard !l.isEmpty else { return }
        log += l + "\n"; if log.utf8.count > 3_000_000 { log = String(log.suffix(2_000_000)) }
        if l.hasPrefix("== ") {
            let s = String(l.dropFirst(3)); line = s; detail = ""
            if s.hasPrefix("Building the ") { title = "Building your " + s.dropFirst(13).replacingOccurrences(of: "iPhone/iPad", with: "iPhone"); steps = Self.gameSteps; at = 0; part = nil; started = Date(); stepStart = started }
            else if s.hasPrefix("Preparing the game for Android") { title = "Preparing Android"; steps = [Step(name: "Recompile the game", seconds: 2500, kind: .code), Step(name: "Translate the shaders", seconds: 2700, kind: .shaders)]; at = 0; part = nil; started = Date(); stepStart = started; line = "" }
            else if s.hasPrefix("ExoLink") || s.hasPrefix("Sending") || ["Looking for", "Downloading version", "Preparing version", "Checking the new", "Update ready", "Moving Orbitals", "Starting Orbitals"].contains(where: s.hasPrefix) { title = s; steps = [Step(name: s, seconds: 60, kind: .plain)]; at = 0; part = nil; started = Date(); stepStart = started }
            return
        }
        let m = l.replacingOccurrences(of: "^\\[[0-9:]{8}\\] ", with: "", options: .regularExpression)
        var body = m
        if let r = m.range(of: "^(✓ )?\\[[0-9]+/[0-9]+\\] ", options: .regularExpression) {
            body = String(m[r.upperBound...]); let n = body.lowercased()
            if steps.count == 6 {
                let i = n.hasPrefix("check") || n.hasPrefix("unpack") ? 1 : n.hasPrefix("rewrite") ? 2 : n.hasPrefix("ue shader") || n.hasPrefix("shader split") ? 3 : n.hasPrefix("mac shaders") || n.hasPrefix("ios shaders") ? 4 : 5
                if i >= at { go(i) }
            }
        } else if m.hasPrefix("stage: ") { body = String(m.dropFirst(7)); if steps.count == 2 && body.contains("shader") { go(1) } }
        else if steps.count > 1 { return }   // notes, paths: only in the details
        line = steps.indices.contains(at) ? steps[at].name : ""
        let need = steps.indices.contains(at) ? Int((steps[at].seconds / 60).rounded(.up)) : 0
        detail = need > 1 ? "This step usually takes about \(need) minutes." : ""
        if let r = body.range(of: "[0-9][0-9,]* ?(/|of) ?[0-9][0-9,]*", options: .regularExpression) {
            let v = body[r].replacingOccurrences(of: ",", with: "").components(separatedBy: CharacterSet(charactersIn: "0123456789").inverted).filter { !$0.isEmpty }.compactMap(Double.init)
            if v.count == 2, v[1] >= 100, v[0] <= v[1], !m.hasPrefix("✓") { part = v[0] / v[1]; detail = "\(Int(v[0]).formatted(.number.locale(Locale(identifier: "en_US")))) of \(Int(v[1]).formatted(.number.locale(Locale(identifier: "en_US"))))" }
        }
    }
    private func replay(_ path: String) {
        let all = ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n", omittingEmptySubsequences: false).map(String.init), stop = Int(ProcessInfo.processInfo.environment["PCSTYLE_BUILD_REPLAY_TO"] ?? "") ?? all.count
        started = Date().addingTimeInterval(-300)
        for l in all.prefix(stop) { take(l + "\n") }
        if let q = ProcessInfo.processInfo.environment["PCSTYLE_BUILD_REPLAY_ASK"] { take(q + " [y/N] ") }
        started = Date().addingTimeInterval(-300); if stop >= all.count { finish(ProcessInfo.processInfo.environment["PCSTYLE_BUILD_REPLAY_EXIT"].flatMap(Int32.init) ?? 0) }
    }

    /// The log without names, folders and addresses, on the desktop. Nothing is sent
    func saveReport() -> URL? {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let t = "IgnitionDread Builder, bug report\nmacOS \(v.majorVersion).\(v.minorVersion).\(v.patchVersion), \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB memory\nStopped at: \(line)\n\n" + String(log.suffix(200_000))
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/IgnitionDread build report.txt")
        do { try ReportMask.mask(t).write(to: u, atomically: true, encoding: .utf8); return u } catch { return nil }
    }
}

/// The eclipse fills up; code or shader pixels fall into it. Its colours stay where they are in our icon
struct EclipseProgress: View {
    let value: Double, kind: BuildRun.Kind, moving: Bool, time: Double, under: String
    private static let words = ["mov w3, #60", "sub x4, x4, x1", "fmadd d2, d0, d1, d2", "ldrb w5, [x2], #1", "orr w6, w6, #0x8", "b.ne next", "tbz w7, #3, skip", "ucvtf s4, w3", "str q1, [x20, #32]", "eor x8, x8, x5", "blr x16", "cmp w3, w12"]
    static func rim(_ c: CGPoint, _ R: CGFloat) -> GraphicsContext.Shading {
        .linearGradient(Gradient(stops: [.init(color: Look.hex(0x2380FF), location: 0), .init(color: Look.hex(0x2F8BFF), location: 0.36), .init(color: Look.white, location: 0.5), .init(color: Look.hex(0xFF3347), location: 0.64), .init(color: Look.hex(0xFF2438), location: 1)]),
                        startPoint: CGPoint(x: c.x - 0.915 * R, y: c.y + 0.568 * R), endPoint: CGPoint(x: c.x + 0.915 * R, y: c.y - 0.568 * R))
    }
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width * 0.62, y: size.height * 0.5), R = min(size.height * 0.36, size.width * 0.27)
            if moving && kind != .plain { for i in 0..<(kind == .code ? 12 : 70) {
                let seed = Double((i * 7919 + 13) % 997) / 997, t = (time * (kind == .code ? 0.16 : 0.28) + seed).truncatingRemainder(dividingBy: 1), e = t * t
                if kind == .code {
                    let y0 = c.y + (Double((i * 5) % 12) - 5.5) * R * 0.22, x = c.x - R * 2.2 + (R * 1.5) * e, y = y0 + (c.y - y0) * e
                    ctx.opacity = min(1, t * 5) * (1 - e) * 0.9
                    ctx.draw(Text(Self.words[i]).font(.system(size: 14 - 5 * e, design: .monospaced)).foregroundStyle(Look.blue), at: CGPoint(x: x, y: y), anchor: .leading)
                } else {
                    let r = R * (1 + 1.1 * (1 - e)), a = Double((i * 2741) % 991) / 991 * 2 * .pi + e * 2.4, z = 8 - 4 * e
                    ctx.opacity = min(1, t * 5)
                    ctx.fill(Path(CGRect(x: c.x + cos(a) * r - z / 2, y: c.y + sin(a) * r - z / 2, width: z, height: z)), with: .color(Color(hue: Double((i * 37) % 100) / 100, saturation: 0.6, brightness: 1)))
                }
            } }
            ctx.opacity = 1
            let ring = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R)), rim = Self.rim(c, R), end = -90 + max(0.5, value * 360)
            ctx.fill(ring, with: .color(Look.ink)); ctx.stroke(ring, with: .color(Look.hex(0x1D2A55)), lineWidth: 8)
            let arc = Path { $0.addArc(center: c, radius: R, startAngle: .degrees(-90), endAngle: .degrees(end), clockwise: false) }
            ctx.drawLayer { l in l.addFilter(.blur(radius: 14)); l.opacity = 0.6; l.stroke(arc, with: rim, lineWidth: 18) }
            ctx.stroke(arc, with: rim, lineWidth: 8)
            if value < 1 {
                let a = end * .pi / 180, d = CGRect(x: c.x + cos(a) * R - 10, y: c.y + sin(a) * R - 10, width: 20, height: 20)
                ctx.drawLayer { l in l.addFilter(.blur(radius: 9)); l.fill(Path(ellipseIn: d.insetBy(dx: -5, dy: -5)), with: rim) }
                ctx.fill(Path(ellipseIn: d), with: .color(.white))
            }
        }.accessibilityHidden(true)
        .overlay { GeometryReader { g in
            Text("\(Int(value * 100)) %").font(Look.logo(min(56, g.size.height * 0.12))).foregroundStyle(Look.white).position(x: g.size.width * 0.62, y: g.size.height * (under.isEmpty ? 0.5 : 0.47))
            Text(under).font(Look.text(16, "SemiBold")).foregroundStyle(Look.dim).position(x: g.size.width * 0.62, y: g.size.height * 0.58)
        } }
    }
}

struct BuildPage: View {
    @ObservedObject var run: BuildRun; let folder: String, back: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var showLog = false
    @State private var note = ""
    @State private var askStop = false
    private func small(_ t: String, _ f: @escaping () -> Void) -> some View { Button(action: f) { Text(t).font(Look.text(15, "SemiBold")).foregroundStyle(Look.head).padding(.horizontal, 16).padding(.vertical, 8).overlay(Rectangle().stroke(Look.rim, lineWidth: 1)) }.buttonStyle(.plain) }
    var body: some View {
        ZStack {
            Sky(at: CGPoint(x: 0.5, y: 1.9), strength: 0)
            VStack(alignment: .leading, spacing: 0) {
                Text(run.title.uppercased()).font(Look.label(28)).foregroundStyle(Look.white).padding(.horizontal, 26).padding(.vertical, 6).slanted(Look.accent)
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(run.steps.indices, id: \.self) { i in
                            let now = i == run.at && !run.done, ok = i < run.at || run.done
                            HStack { Text(run.steps[i].name); Spacer(); if ok { Text("✓") } else if now && run.failed { Text("stopped") } }
                                .font(Look.text(16, "SemiBold")).foregroundStyle(now ? Look.white : ok ? Look.head : Look.dim)
                                .padding(.leading, 26).padding(.trailing, 18).padding(.vertical, 9)
                                .slanted(now ? Look.sel : .clear, edge: now ? Look.blue : nil)
                        }
                    }.frame(width: 310).padding(.top, 34)
                    if showLog {
                        ScrollViewReader { s in ScrollView { Text(run.log.suffix(20_000)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Look.dim).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(12); Color.clear.frame(height: 1).id("end") }
                            .background(Look.ink.opacity(0.8)).onAppear { s.scrollTo("end") }.onChange(of: run.detail) { s.scrollTo("end") } }.padding(.leading, 26).padding(.top, 34)
                    } else {
                        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !run.running)) { t in
                            VStack(spacing: 0) {
                                EclipseProgress(value: run.progress(t.date), kind: run.kind, moving: run.running && !still, time: t.date.timeIntervalSinceReferenceDate,
                                    under: run.done ? "Done" : run.failed ? "Stopped" : run.minutesLeft(t.date).map { "about \($0) minute\($0 == 1 ? "" : "s") left" } ?? "")
                            }
                        }
                    }
                }.frame(maxHeight: .infinity)
                if let q = run.question {
                    HStack(spacing: 14) { Text(q).font(Look.text(16, "SemiBold")).foregroundStyle(Look.white); Spacer(); small("No") { run.answer(false) }; BigButton(title: "Yes") { run.answer(true) } }
                        .padding(16).background(Look.sel).padding(.bottom, 14)
                }
                Rectangle().fill(LinearGradient(colors: [Look.blue, Look.rim.opacity(0.4), Look.accent], startPoint: .leading, endPoint: .trailing)).frame(height: 1)
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(run.done ? "Everything has been saved in your folder" : run.failed ? "The build stopped at: \(run.line)" : run.line.isEmpty ? "Getting ready" : run.line).font(Look.label(20)).foregroundStyle(Look.white)
                        Text(!note.isEmpty ? note : run.failed ? "If you start again, the build continues where it stopped. If it fails twice, generate a bug report and attach it to an Issue." : run.done ? "Nothing was sent anywhere." : run.detail).font(Look.text(14)).foregroundStyle(Look.dim).lineLimit(2)
                    }
                    Spacer()
                    small(showLog ? "Hide details" : "Show details") { showLog.toggle() }
                    if run.running { small("Stop") { askStop = true } }
                    if run.failed { small("Generate a bug report") { if let u = run.saveReport() { note = "The report is on your desktop. Your name and folders have been removed, but please read it before you share it."; NSWorkspace.shared.activateFileViewerSelecting([u]) } else { note = "The report could not be saved on your desktop." } } }
                    if run.done { BigButton(title: "Show in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: folder)) } }
                    if !run.running { small("Back", back) }
                }.padding(.top, 14)
            }.padding(.horizontal, 40).padding(.top, 34).padding(.bottom, 26)
        }
        .alert("Stop the build?", isPresented: $askStop) { Button("Stop", role: .destructive) { run.stop() }; Button("Go on", role: .cancel) { } } message: { Text("Finished steps are kept, and the next build continues from there.") }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in run.stop() }
    }
}
