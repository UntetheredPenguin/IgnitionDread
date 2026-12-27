// Orbitals PC-style launcher and builder (lab TEST, 1 Dec 2026): our own code, written fresh in the PC port's format (a split title screen with large menu
// words; settings pages with tabs, ◀ value ▶ rows and a description panel). Nothing is copied from the PC port. One program, two apps:
//   "Orbitals Launcher (PC style).app": every setting of our launcher (the lab app's dm/launcher.json) + online play + tools; Play starts the lab app
//      (OrbitalsLab.app next to this app's folder) with DM_LAUNCHER=external: it applies the choices this app saved in its preferences domain.
//   "Orbitals Builder (PC style).app": a front end for a builder folder (PRIVATEBUILDER / BUILDER pipeline/build.sh): game file, targets (iPhone: Native + Lite
//      or Lite only), defaults; starts it only when Start is pressed (BuildProgress.swift).
import SwiftUI
import AppKit
import CoreText
import CryptoKit
import GameController
import Metal

let isBuilder = Bundle.main.bundleIdentifier?.hasSuffix(".builder") == true || CommandLine.arguments.contains("--builder")

@main struct PCStyleApp: App {
    init() { Look.registerFonts() }
    var body: some Scene {
        WindowGroup { Group { if isBuilder { BuilderRoot() } else { LauncherRoot() } }.frame(minWidth: 980, minHeight: 620).preferredColorScheme(.dark) }
            .windowStyle(.hiddenTitleBar)
    }
}

// MARK: - look (1 Dec user: layout C, the palette below, Barlow labels full width, Unbounded logo; fonts SIL OFL, bundled in Resources/fonts with their licences)
enum Look {   // (24 Dec, user) the colours of our icons: black space, one blue and one red light
    static func hex(_ v: UInt32) -> Color { Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    static let blue = hex(0x2F86FF), page = hex(0x070B1C), row = hex(0x111B3A), accent = hex(0xFF3345), head = hex(0x82BDFF)
    static let white = hex(0xEEF1FF), dim = hex(0x9FADD2), ink = hex(0x04060F), sel = hex(0x1B2C66), note = hex(0xFFB3AB), rim = hex(0x3A519C)
    static func label(_ s: CGFloat) -> Font { .custom("Barlow-ExtraBoldItalic", size: s) }   // menu words, headings, tabs
    static func text(_ s: CGFloat, _ w: String = "Regular") -> Font { .custom("Barlow-\(w)", size: s) }   // Regular, SemiBold, Bold
    static func logo(_ s: CGFloat) -> Font { .custom("Unbounded", size: s).weight(.heavy) }
    static let slant: CGFloat = 0.21
    static func registerFonts() {
        for u in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "fonts") ?? [] { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
    }
}

struct Para: Shape {   // a slanted row; edge: only its left part, with the same slant on both sides
    var edge: CGFloat? = nil
    func path(in r: CGRect) -> Path {
        let s = r.height * Look.slant, w = edge.map { $0 + s } ?? r.width
        return Path { p in
            p.move(to: CGPoint(x: s, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w - s, y: r.height)); p.addLine(to: CGPoint(x: 0, y: r.height)); p.closeSubpath()
        }
    }
}

struct ParaOpen: Shape {   // the outline of a row that has a bar: it starts and ends at the bar, not over it
    func path(in r: CGRect) -> Path {
        let s = r.height * Look.slant
        return Path { p in p.move(to: CGPoint(x: s + 6, y: 0)); p.addLine(to: CGPoint(x: r.width, y: 0)); p.addLine(to: CGPoint(x: r.width - s, y: r.height)); p.addLine(to: CGPoint(x: 6, y: r.height)) }
    }
}

extension View {
    func slanted(_ fill: Color, edge: Color? = nil, line: Color? = nil) -> some View {
        background {
            ZStack(alignment: .leading) {
                Para().fill(fill)
                if let edge { Para(edge: 6).fill(edge == Look.blue ? AnyShapeStyle(LinearGradient(colors: [Look.blue, Look.accent], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(edge)) }
                if let line { if edge == nil { Para().stroke(line, lineWidth: 1.5) } else { ParaOpen().stroke(line, lineWidth: 1) } }
            }
        }
    }
}

/// Black space with stars and our planet in eclipse: the background of every page. at: the planet's middle (parts of the window), r: its radius (part of the height)
struct Sky: View {
    var at = CGPoint(x: 0.92, y: 0.88), r: CGFloat = 0.215, strength = 0.3
    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = {
        var x: UInt64 = 7; func n() -> CGFloat { x = x * 16807 % 2147483647; return CGFloat(x) / 2147483647 }
        return (0..<70).map { i in (n(), n(), [0.8, 1.1, 1.6][i % 3], [0.35, 0.55, 0.85][i % 3]) }
    }()
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, all = Path(CGRect(origin: .zero, size: size))
            ctx.fill(all, with: .color(Look.hex(0x020308)))
            ctx.fill(all, with: .radialGradient(Gradient(stops: [.init(color: Look.hex(0x101B3F), location: 0), .init(color: Look.page, location: 0.58), .init(color: Look.hex(0x020308), location: 1)]), center: CGPoint(x: w * 0.62, y: h * 0.45), startRadius: 0, endRadius: max(w, h) * 0.95))
            for (sx, sy, sr, o) in Self.stars { ctx.fill(Path(ellipseIn: CGRect(x: sx * w - sr, y: sy * h - sr, width: 2 * sr, height: 2 * sr)), with: .color(Look.hex(0xCFE0FF).opacity(o))) }
            let c = CGPoint(x: w * at.x, y: h * at.y), R = h * r, ring = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
            let rim = GraphicsContext.Shading.linearGradient(Gradient(stops: [.init(color: Look.hex(0x2380FF), location: 0), .init(color: Look.hex(0x2F8BFF), location: 0.28), .init(color: Look.white, location: 0.48), .init(color: Look.hex(0xFF3347), location: 0.7), .init(color: Look.hex(0xFF2438), location: 1)]),
                                                             startPoint: CGPoint(x: c.x - R, y: c.y + R * 0.4), endPoint: CGPoint(x: c.x + R, y: c.y - R * 0.4))
            ctx.opacity = strength
            ctx.drawLayer { l in l.addFilter(.blur(radius: R * 0.14)); l.stroke(ring, with: rim, lineWidth: R * 0.11) }
            ctx.fill(ring, with: .color(Look.ink)); ctx.stroke(ring, with: rim, lineWidth: max(3, R * 0.04))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct Chip: View {
    let label: String, value: String, size: CGFloat; var bar = Look.blue
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(Look.text(size * 0.62)).foregroundStyle(Look.dim)
            Text(value).font(Look.label(size)).foregroundStyle(Look.white)
        }.padding(.leading, 11).overlay(alignment: .leading) { Rectangle().fill(bar).frame(width: 3) }
    }
}

struct TitleScreen: View {
    let badge: String, tagline: String, chips: [(String, String)], items: [(String, String, () -> Void)], footer: String; var name = "Orbitals"
    @State private var sel = 0
    @FocusState private var focused: Bool
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, u = min(w / 1100, h / 664)
            ZStack(alignment: .topLeading) {
                Sky(at: CGPoint(x: 0.765, y: 0.32), r: 0.222, strength: 1).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 6 * u) {
                    ForEach(items.indices, id: \.self) { i in
                        let on = sel == i
                        Button { sel = i; items[i].2() } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(items[i].0).font(Look.label(27 * u)).foregroundStyle(Look.white)
                                if !items[i].1.isEmpty { Text(items[i].1).font(Look.text(14.5 * u)).foregroundStyle(Look.dim) }
                            }
                            .padding(.leading, 28 * u).padding(.trailing, 18 * u).padding(.vertical, 9 * u).frame(width: 340 * u, alignment: .leading)
                            .background { if on { Para().fill(Look.sel.opacity(0.75)).overlay(Para(edge: 6).fill(LinearGradient(colors: [Look.blue, Look.accent], startPoint: .top, endPoint: .bottom))) } }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).onHover { if $0 { sel = i } }.accessibilityLabel(items[i].0)
                    }
                }.frame(height: h, alignment: .center).padding(.leading, 42 * u)
                VStack(alignment: .leading, spacing: 0) {
                    Spacer()
                    Text(name).font(Look.logo(54 * u)).foregroundStyle(Look.white).fixedSize()
                    Text(badge).font(Look.text(16 * u, "SemiBold")).foregroundStyle(Look.head).padding(.top, 6 * u)
                    Text(tagline).font(Look.text(16 * u)).foregroundStyle(Look.white).padding(.top, 6 * u)
                    HStack(alignment: .top, spacing: 36 * u) { ForEach(chips.indices, id: \.self) { i in Chip(label: chips[i].0, value: chips[i].1, size: 21 * u, bar: i % 2 == 0 ? Look.blue : Look.accent) } }.padding(.top, 20 * u)
                    Text(footer).font(Look.text(13 * u)).foregroundStyle(Look.dim).padding(.top, 20 * u)
                }.padding(.leading, 420 * u).padding(.bottom, 26 * u)
            }
        }
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress(.upArrow) { sel = (sel + items.count - 1) % items.count; return .handled }
        .onKeyPress(.downArrow) { sel = (sel + 1) % items.count; return .handled }
        .onKeyPress(.return) { items[sel].2(); return .handled }
    }
}

/// A settings page: a blue header (BACK, the page's slanted name) running through the stripe into the navy tab bar; rows on the left, the chosen row's description on the right
struct Page<Content: View>: View {
    let title: String, tabs: [String]; @Binding var tab: Int; let back: () -> Void; let detail: (String, String); var onTabsBinding: Binding<Bool>? = nil; var atTop: () -> Bool = { true }; var rowMove: ((Int) -> Void)? = nil; var rowStep: ((Int) -> Void)? = nil; var rowActivate: (() -> Void)? = nil; var keysActive: Bool = true; var scrollTo: String? = nil; @ViewBuilder let content: () -> Content
    @FocusState private var focused: Bool
    @State private var ownTabs = false
    private var onTabs: Bool { get { tabs.isEmpty ? false : (onTabsBinding?.wrappedValue ?? ownTabs) } nonmutating set { guard !tabs.isEmpty else { return }; if let b = onTabsBinding { b.wrappedValue = newValue } else { ownTabs = newValue } } }
    private func next(_ d: Int) -> KeyPress.Result { if tabs.isEmpty { return .handled }; tab = Swift.min(tabs.count - 1, Swift.max(0, tab + d)); return .handled }
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .leading) {
                Color.clear
                HStack(spacing: 18) {
                    Button(action: back) { HStack(spacing: 5) { Image(systemName: "arrowtriangle.left.fill").font(.system(size: 12)); Text("BACK").font(Look.label(18)) }.fixedSize() }
                        .buttonStyle(.plain).foregroundStyle(Look.white).keyboardShortcut(.escape, modifiers: [])
                    Text(title.uppercased()).font(Look.label(30)).foregroundStyle(Look.white).lineLimit(1).fixedSize().padding(.horizontal, 20).padding(.vertical, 2)
                        .slanted(Look.accent)
                    Spacer(minLength: 20)
                    if !tabs.isEmpty { HStack(spacing: tabs.count > 6 ? 5 : tabs.count > 5 ? 15 : 22) {
                        ForEach(tabs.indices, id: \.self) { i in
                            let on = tab == i
                            Button { tab = i } label: {
                                Text(tabs[i].uppercased()).font(Look.label(tabs.count > 6 ? 16 : tabs.count > 5 ? 17 : 19)).lineLimit(1).fixedSize().foregroundStyle(on ? Look.white : Look.white.opacity(0.5))
                                    .padding(.horizontal, tabs.count > 6 ? 6 : 10).padding(.vertical, 2)
                                    .slanted(on && onTabs ? Look.accent : .clear)
                                    .overlay(alignment: .bottom) { if on { LinearGradient(colors: [Look.blue, Look.accent], startPoint: .leading, endPoint: .trailing).frame(height: 3).offset(y: 6) } }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.trailing, 24) }
                }.padding(.leading, 24).padding(.top, 22)
            }.frame(height: 78)
            LinearGradient(colors: [Look.blue, Look.hex(0x24335F), Look.hex(0x24335F), Look.accent], startPoint: .leading, endPoint: .trailing).frame(height: 1).padding(.horizontal, 24).opacity(0.8)
            HStack(alignment: .top, spacing: 22) {
                ScrollViewReader { proxy in   // the list follows the cursor
                    ScrollView { VStack(alignment: .leading, spacing: 7) { Color.clear.frame(height: 0).id("top"); content() }.padding(.horizontal, 22).padding(.vertical, 14).frame(maxWidth: .infinity, alignment: .leading) }
                        .onChange(of: scrollTo) { _, t in withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(t ?? "top", anchor: nil) } }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(detail.0.uppercased()).font(Look.label(26)).foregroundStyle(Look.white).fixedSize(horizontal: false, vertical: true)
                    Text(detail.1).font(Look.text(14)).foregroundStyle(Look.white.opacity(0.78)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                }.frame(width: 290, alignment: .leading).padding(.leading, 18).padding(.top, 16)
                .overlay(alignment: .leading) { Rectangle().fill(Look.blue).frame(width: 4) }.padding(.trailing, 22).padding(.vertical, 14)
            }
        }.background { Sky().ignoresSafeArea() }
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onChange(of: keysActive) { _, active in if active { focused = true } }
        // keys, all here: ↑ from the top row reaches the tab bar (← → there, ↓ back); in the rows ↑ ↓ move, ← → change, Return/Space activate; Esc goes back
        .onKeyPress(.rightArrow) { guard keysActive else { return .ignored }; if onTabs { return next(1) }; rowStep?(1); return .handled }
        .onKeyPress(.leftArrow) { guard keysActive else { return .ignored }; if onTabs { return next(-1) }; rowStep?(-1); return .handled }
        .onKeyPress(.downArrow) { guard keysActive else { return .ignored }; if onTabs { if rowMove != nil { onTabs = false } } else { rowMove?(1) }; return .handled }
        .onKeyPress(.upArrow) { guard keysActive else { return .ignored }; if !onTabs { if atTop() && !tabs.isEmpty { onTabs = true } else { rowMove?(-1) } }; return .handled }
        .onKeyPress(.return) { guard keysActive else { return .ignored }; if !onTabs { rowActivate?() }; return .handled }
        .onKeyPress(.space) { guard keysActive else { return .ignored }; if !onTabs { rowActivate?() }; return .handled }
        .onKeyPress(.escape) { back(); return .handled }
        .onChange(of: tab) { _, _ in if onTabsBinding == nil { ownTabs = false } }
    }
}

struct Heading: View { let t: String; var body: some View { Text(t.uppercased()).font(Look.label(20)).foregroundStyle(Look.head).padding(.top, 12).padding(.leading, 2) } }

/// One slanted ◀ value ▶ row
struct ValueRow: View {
    let label: String, value: String, enabled: Bool, selected: Bool, onSelect: () -> Void, step: (Int) -> Void
    var body: some View {
        HStack(spacing: 14) {
            Text(label).font(Look.text(14, "SemiBold")).foregroundStyle(enabled ? Look.white : Look.white.opacity(0.4))
            Spacer(minLength: 8)
            Button { step(-1) } label: { Image(systemName: "arrowtriangle.left.fill").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(Look.head).disabled(!enabled)
            Text(value).font(Look.text(14, "Bold")).frame(minWidth: 170).foregroundStyle(selected ? Look.white : Look.head)
            Button { step(1) } label: { Image(systemName: "arrowtriangle.right.fill").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(Look.head).disabled(!enabled)
        }
        .padding(.leading, 26).padding(.trailing, 22).padding(.vertical, 10)
        .slanted(selected ? Look.sel : Look.row.opacity(0.8), edge: selected ? Look.blue : nil, line: selected ? Look.rim : nil)
        .contentShape(Rectangle()).onTapGesture(perform: onSelect).opacity(enabled ? 1 : 0.7)
        .accessibilityElement(children: .combine).accessibilityValue(value)
    }
}

/// A slanted row with actions at its right (Reset, Open, Choose)
struct ActionRow: View {
    let label: String, actions: [(String, () -> Void)]; var highlight = false; var selected = false; var onSelect: (() -> Void)? = nil
    init(label: String, action: String, selected: Bool = false, onSelect: (() -> Void)? = nil, run: @escaping () -> Void) {
        self.label = label; actions = [(action, run)]; self.selected = selected; self.onSelect = onSelect
    }
    init(label: String, actions: [(String, () -> Void)], highlight: Bool = false, selected: Bool = false, onSelect: (() -> Void)? = nil) {
        self.label = label; self.actions = actions; self.highlight = highlight; self.selected = selected; self.onSelect = onSelect
    }
    var body: some View {
        HStack(spacing: 22) {
            Text(label).font(Look.text(14, "SemiBold")).foregroundStyle(Look.white).lineLimit(1).truncationMode(.middle); Spacer()
            ForEach(actions.indices, id: \.self) { i in Button(action: actions[i].1) { Text(actions[i].0.uppercased()).font(Look.label(17)).foregroundStyle(selected ? Look.white : Look.head) }.buttonStyle(.plain) }
        }
        .padding(.leading, 26).padding(.trailing, 26).padding(.vertical, 10)
        .slanted(selected ? Look.sel : Look.row.opacity(0.8), edge: selected ? Look.blue : highlight ? Look.accent : nil, line: selected ? Look.rim : nil)
        .contentShape(Rectangle()).onTapGesture { onSelect?() }
    }
}

// MARK: - the launcher
struct Setting: Decodable { let env: String; let kind: String; let section: String; let label: String; let note: String?; let `default`: String?
    let options: [[String]]?; let on: String?; let off: String?; let min: Double?; let max: Double?; let step: Double?; let needs: String?; let level: String? }
struct SettingsFile: Decodable { let settings: [Setting] }

final class Game: ObservableObject {
    let app: URL?; let domain: String; let d: UserDefaults; let settings: [Setting]
    @Published var tick = 0
    init() {
        let here = Bundle.main.bundleURL.deletingLastPathComponent()
        let cands = [ProcessInfo.processInfo.environment["PCSTYLE_GAME_APP"].map { URL(fileURLWithPath: $0) },
                     here.appendingPathComponent("../Orbitals.app").standardized,
                     here.appendingPathComponent("Orbitals.app"),
                     here.appendingPathComponent("../OrbitalsLab.app").standardized,
                     here.appendingPathComponent("OrbitalsLab.app")].compactMap { $0 }
        app = cands.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/Resources/dm/launcher.json").path) }
        domain = app.flatMap { Bundle(url: $0)?.bundleIdentifier } ?? "org.orbitals.lowmem"
        d = UserDefaults(suiteName: domain) ?? .standard
        settings = app.flatMap { try? JSONDecoder().decode(SettingsFile.self, from: Data(contentsOf: $0.appendingPathComponent("Contents/Resources/dm/launcher.json"))).settings } ?? []
    }
    func value(_ s: Setting) -> String { d.string(forKey: "launcher.\(s.env)") ?? s.default ?? "" }
    func set(_ s: Setting, _ v: String) { d.set(v, forKey: "launcher.\(s.env)"); tick += 1 }
    func enabled(_ s: Setting, visited: Set<String> = []) -> Bool {
        guard !visited.contains(s.env) else { return true }
        guard let n = s.needs, let eq = n.firstIndex(of: "=") else { return true }
        let k = String(n[..<eq]), want = String(n[n.index(after: eq)...])
        guard let req = settings.first(where: { $0.env == k }) else { return true }
        var seen = visited; seen.insert(s.env)
        return value(req) == want && enabled(req, visited: seen)
    }
    func requirement(_ s: Setting, visited: Set<String> = []) -> String? {
        guard !visited.contains(s.env) else { return nil }
        guard let n = s.needs, let eq = n.firstIndex(of: "=") else { return nil }
        let k = String(n[..<eq]), want = String(n[n.index(after: eq)...])
        guard let req = settings.first(where: { $0.env == k }) else { return nil }
        var seen = visited; seen.insert(s.env)
        if let parent = requirement(req, visited: seen) { return parent }
        guard value(req) != want else { return nil }
        let wantShown: String
        switch req.kind {
        case "toggle": wantShown = want == (req.on ?? "1") ? "On" : "Off"
        default: wantShown = req.options?.first { $0.first == want }?.last ?? want
        }
        return "Requires \(req.label): \(wantShown)"
    }
    func shown(_ s: Setting) -> String {
        let v = value(s)
        switch s.kind {
        case "toggle": return v == (s.on ?? "1") ? "On" : "Off"
        case "range": return String(format: (s.step ?? 1) < 1 ? "%.1f" : "%.0f", Double(v) ?? 0)
        default: return s.options?.first { $0.first == v }?.last ?? v
        }
    }
    func step(_ s: Setting, _ dir: Int) {
        switch s.kind {
        case "toggle": set(s, value(s) == (s.on ?? "1") ? (s.off ?? "0") : (s.on ?? "1"))
        case "range": let st = s.step ?? 1, v = (Double(value(s)) ?? 0) + Double(dir) * st; set(s, String(format: "%g", Swift.max(s.min ?? 0, Swift.min(s.max ?? 100, (v / st).rounded() * st))))
        default: guard let o = s.options, !o.isEmpty else { return }; let i = o.firstIndex { $0.first == value(s) } ?? 0; set(s, o[(i + dir + o.count) % o.count][0])
        }
    }
    func resetAll() { reset(settings) }
    func reset(_ rows: [Setting]) { for s in rows { d.removeObject(forKey: "launcher.\(s.env)") }; tick += 1 }
    /// GAME: the game app with its game files
    var gameStatus: String { guard let app else { return "Not found" }; return ["Contents/Resources/romfs.img", "Contents/PlugIns/GameData.bundle/Contents/Resources/romfs.img"].contains { FileManager.default.fileExists(atPath: app.appendingPathComponent($0).path) } ? "Ready" : "Files missing" }
    /// SHADERS: graphics pipelines prepared ahead of play: the ones built with the app for this Mac's graphics chip, and the ones saved from earlier play (index files *.keys: "DMPSOIX2", u32 version, u32 count)
    lazy var shaderStatus: String = {
        func count(_ dir: URL, prefix: String?) -> Int {
            ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { u in u.pathExtension == "keys" && (prefix.map { u.lastPathComponent.hasPrefix($0) } ?? true) }
                .reduce(0) { n, u in guard let h = try? FileHandle(forReadingFrom: u), let b = try? h.read(upToCount: 16), b.count == 16, [Data("DMPSOIX2".utf8), Data("DMPSOIX3".utf8)].contains(b.prefix(8)) else { return n }
                    return n + (Int(b[12]) | Int(b[13]) << 8 | Int(b[14]) << 16 | Int(b[15]) << 24) }
        }
        let arch = MTLCreateSystemDefaultDevice()?.architecture.name ?? ""
        let dirs = app.map { a in ["Contents/PlugIns/PipelineArchive.bundle/Contents/Resources/pso", "Contents/Resources/pso"].map { a.appendingPathComponent($0).resolvingSymlinksInPath() } } ?? []
        let built = dirs.first { FileManager.default.fileExists(atPath: $0.path) }.map { count($0, prefix: arch.isEmpty ? nil : arch) } ?? 0
        let saved = count(supportFolder.appendingPathComponent("pso_archive"), prefix: nil), n = built + saved
        let f = NumberFormatter(); f.numberStyle = .decimal; f.groupingSeparator = " "
        return n == 0 ? "Prepared on first play" : "\(f.string(from: NSNumber(value: n)) ?? String(n)) ready"
    }()
    var supportFolder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/nxnative/040032B023CA4000") }
    static let olderLabEnvs: Set<String> = ["DM_PAD_PRESS_TO_JOIN", "DM_PAD_SWAP", "DM_SHARE_FULL", "DM_SHARE_LINK"]
    var isLabApp: Bool {
        app.flatMap { Bundle(url: $0)?.object(forInfoDictionaryKey: "DMLab") as? Bool } ?? (ProcessInfo.processInfo.environment["DM_LAB_UI"] == "1")
    }
    var showOlderLab: Bool {
        get { d.bool(forKey: "lab.showOlder") }
        set { d.set(newValue, forKey: "lab.showOlder"); tick += 1 }
    }
    func visibleSettings(tab: Int) -> [Setting] {
        let allowOlder = isLabApp && showOlderLab
        return settings.filter { tabOf($0) == tab && (allowOlder || (!Self.olderLabEnvs.contains($0.env) && $0.level != "hidden")) }
    }
    var activeSaveProfile: String {
        get { d.string(forKey: "saves.profile") ?? "Main" }
        set { d.set(newValue, forKey: "saves.profile"); tick += 1 }
    }
    func saveFolder(for profile: String? = nil) -> URL {
        let p = profile ?? activeSaveProfile
        if p == "Main" { return supportFolder }
        return supportFolder.appendingPathComponent("profiles/\(p)/save", isDirectory: true)
    }
    /// Play: the lab app with DM_LAUNCHER=external (it applies what this app saved); offline Play turns its online settings off for this run
    func play(online: Bool) {
        guard let app else { return }
        var args = ["-n", app.path, "--env", "DM_LAUNCHER=external"]
        if !online { args += ["--env", "DM_NET_LAN=0"] }
        let prof = activeSaveProfile
        if prof != "Main" {
            let dir = saveFolder(for: prof)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            args += ["--env", "DM_SAVE=\(dir.path)"]
        }
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = args; try? p.run()
    }
}

enum PCFriends {
    static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    static func identityFile(domain: String) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent(domain, isDirectory: true), f = dir.appendingPathComponent("online-identity.key")
        if FileManager.default.fileExists(atPath: f.path) { return f }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let key = Curve25519.KeyAgreement.PrivateKey().rawRepresentation
        guard FileManager.default.createFile(atPath: f.path, contents: key, attributes: [.posixPermissions: 0o600]) else { return nil }
        return f
    }
    static func myCode(domain: String) -> String {
        guard let f = identityFile(domain: domain), let raw = try? Data(contentsOf: f), raw.count == 32,
              let k = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) else { return "(no key)" }
        var d = Data("orbitals-friend-1".utf8); d.append(k.publicKey.rawRepresentation)
        return format(Array(SHA256.hash(data: d).prefix(10)))
    }
    static func format(_ fp: [UInt8]) -> String {
        var out = ""; for i in 0..<16 {
            var v = 0; for b in 0..<5 { let bb = i * 5 + b; v = v << 1 | Int(fp[bb >> 3] >> (7 - UInt8(bb & 7)) & 1) }
            if i > 0 && i % 4 == 0 { out.append("-") }; out.append(alphabet[v])
        }
        return out
    }
    static func normalise(_ s: String) -> String? {
        var c: [Character] = []
        for ch in s.uppercased() where ch != "-" && ch != " " {
            let x: Character = ch == "I" || ch == "L" ? "1" : ch == "O" ? "0" : ch
            guard alphabet.contains(x) else { return nil }; c.append(x)
        }
        guard c.count == 16 else { return nil }
        return stride(from: 0, to: 16, by: 4).map { String(c[$0..<$0 + 4]) }.joined(separator: "-")
    }
}

enum PCChapters {
    static let list: [(id: String, name: String, words: [String])] = [
        ("SettlementInterior", "The Settlement", ["Settlement"]),
        ("FirstArrival", "Asteroid Fields: first arrival", ["FirstArrival", "Push", "AsteroidFields", "Asteroid Fields", "DMC"]),
        ("MusicHulk", "The Music Hulk", ["Music"]),
        ("ColourHulk", "The Colour Hulk", ["Colour", "Color"]),
        ("GravityHulk", "The Gravity Hulk", ["Gravity"]),
        ("PumpHulk", "Frozen Depths: the Pump Hulk", ["Pump", "FrozenDepths", "Frozen Depths"]),
        ("CargoShip", "The Cargo Ship", ["Cargo"]),
        ("ShipGraveyard", "The Ship Graveyard", ["Graveyard", "ScrapYard", "TurretArena"]),
        ("FactoryTrench", "The Factory", ["Factory", "Trench", "Tower"]),
        ("SecretGardens", "The Secret Gardens", ["Secret", "LightAndDark"]),
        ("TogenBossFight", "Togen", ["Togen"]),
    ]
    static func highestCheckpoint(saveDir: URL) -> String? {
        for sub in ["save/ProfileSave", "ProfileSave"] {
            guard let d = FileManager.default.contents(atPath: saveDir.appendingPathComponent(sub).path) else { continue }
            let b = [UInt8](d), key = Array("HighestCheckpointName".utf8)
            guard let at = (0...(max(0, b.count - key.count))).first(where: { Array(b[$0..<$0 + key.count]) == key }) else { continue }
            var p = at + key.count
            while p + 4 < b.count && p < at + 200 {
                let n = Int(b[p]) | Int(b[p + 1]) << 8 | Int(b[p + 2]) << 16 | Int(b[p + 3]) << 24
                if n >= 2 && n < 200 && p + 4 + n <= b.count && b[p + 3 + n] == 0,
                   let t = String(bytes: b[(p + 4)..<(p + 3 + n)], encoding: .utf8),
                   t.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 127 }), !t.hasSuffix("Property") { return t }
                p += 1
            }
        }
        return nil
    }
    static func reached(_ cp: String?) -> Int {
        guard let cp else { return 1 }
        for i in stride(from: list.count - 1, through: 0, by: -1) where list[i].words.contains(where: { cp.contains($0) }) { return i + 1 }
        return 1
    }
}

enum PCSaves {
    static let parts = ["save", "save.work"]
    static func profiles(support: URL) -> [String] {
        let dir = support.appendingPathComponent("profiles")
        let found = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") && $0 != "Main" }
        return ["Main"] + found.sorted()
    }
    @discardableResult static func backup(support: URL, src: URL, name: String) -> URL? {
        let fm = FileManager.default
        let have = parts.filter { fm.fileExists(atPath: src.appendingPathComponent($0).path) }
        guard !have.isEmpty else { return nil }
        let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd HH.mm.ss"
        let dst = support.appendingPathComponent("backups/\(name) \(df.string(from: Date()))", isDirectory: true)
        do {
            try fm.createDirectory(at: dst, withIntermediateDirectories: true)
            for p in have { try fm.copyItem(at: src.appendingPathComponent(p), to: dst.appendingPathComponent(p)) }
            return dst
        } catch { return nil }
    }
}

enum PCReport {
    static func sysctl(_ name: String) -> String {
        var n = 0; guard sysctlbyname(name, nil, &n, nil, 0) == 0, n > 0 else { return "?" }
        var b = [CChar](repeating: 0, count: n); guard sysctlbyname(name, &b, &n, nil, 0) == 0 else { return "?" }
        return String(cString: b)
    }
    static func systemInfo(app: URL?) -> String {
        let pi = ProcessInfo.processInfo, b = app.flatMap { Bundle(url: $0) }
        let name = b?.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Orbitals"
        let ver = b?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let bld = b?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return """
        App: \(name) \(ver) (build \(bld))
        macOS: \(pi.operatingSystemVersionString)
        Mac: \(sysctl("hw.model")), \(sysctl("machdep.cpu.brand_string")), \(pi.processorCount) cores, \(pi.physicalMemory / 1_073_741_824) GB memory
        GPU: \(MTLCreateSystemDefaultDevice()?.name ?? "?")
        Displays: \(NSScreen.screens.map { "\(Int($0.frame.width))x\(Int($0.frame.height)) @\(Int($0.backingScaleFactor))x" }.joined(separator: ", "))
        """
    }
    static func files(kind: String, title: String, steps: String, seen: String, includeLastLog: Bool, includeSystem: Bool, includeSettings: Bool, game: Game) -> [(String, String)] {
        var out: [(String, String)] = []
        let sys = systemInfo(app: game.app)
        let issue = "## \(kind): \(title)\n\n**Steps to reproduce**\n\(steps)\n\n**What happened**\n\(seen)\n\n**System**\n\(sys)\n"
        out.append(("issue.md", ReportMask.mask(issue)))
        if includeSystem { out.append(("system/system_info.txt", ReportMask.mask(sys))) }
        if includeSettings {
            let rows = game.settings.map { "\($0.env)=\(game.value($0))" }.sorted().joined(separator: "\n")
            out.append(("config/settings.txt", ReportMask.mask(rows)))
        }
        let logs = NSHomeDirectory() + "/Library/Logs/nxnative"
        if includeLastLog {
            for (p, n) in [(logs + "/040032B023CA4000.prev.log", "logs/last_game.log"), (logs + "/040032B023CA4000.log", "logs/current.log")] {
                if let d = FileManager.default.contents(atPath: p), let s = String(data: d.suffix(8_000_000), encoding: .utf8) ?? String(data: d.suffix(8_000_000), encoding: .isoLatin1) {
                    out.append((n, ReportMask.mask(s)))
                }
            }
        }
        out.append(("README.txt", "A bug report made on this Mac by IgnitionDread Launcher. Paths, names, e-mail and network addresses and serial numbers have been masked. Nothing has been sent.\n"))
        return out
    }
    static func makeZip(_ files: [(String, String)], support: URL) throws -> URL {
        let df = DateFormatter(); df.dateFormat = "yyyyMMdd-HHmmss"
        let base = support.appendingPathComponent("reports", isDirectory: true)
        let name = "Orbitals-Report-\(df.string(from: Date()))"
        let dir = base.appendingPathComponent(name, isDirectory: true), fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for (rel, body) in files {
            let full = dir.appendingPathComponent(rel)
            try fm.createDirectory(at: full.deletingLastPathComponent(), withIntermediateDirectories: true)
            try body.write(to: full, atomically: true, encoding: .utf8)
        }
        let zip = base.appendingPathComponent(name + ".zip")
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); p.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", dir.path, zip.path]
        try p.run(); p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw NSError(domain: "PCReport", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: "ditto failed"]) }
        return zip
    }
}

/// The page of a setting follows its section in settings.tsv (Game, Picture, Two players, Sound, Controls, Performance), so a new label cannot move it
func tabOf(_ s: Setting) -> Int {
    if s.level == "basic" { return 0 }   // the few options most players need, on one page of their own
    switch s.section { case "Two players": return 2; case "Controls": return 3; case "Sound": return 4; case "Performance": return 5; case "Experimental": return 6; default: return 1 }
}

/// tests: --page settings | online | tools | build opens that page at once (screenshots without key presses)
let startPage: String = { let a = CommandLine.arguments; if let i = a.firstIndex(of: "--page"), i + 1 < a.count { return a[i + 1] }; return "home" }()

struct LauncherRoot: View {
    @StateObject private var game = Game()
    @State private var page = startPage
    var body: some View {
        switch page {
        case "settings": SettingsPage(game: game) { page = "home" }
        case "online": OnlinePage(game: game) { page = "home" }
        case "tools": ToolsPage(game: game) { page = "home" }
        default:
            TitleScreen(badge: "IgnitionDread · v0.0.26",
                tagline: game.app == nil ? "Put this launcher in the same folder as the game app, then open it again." : "A cooperative adventure in space, on your Mac",
                chips: [("Game", game.gameStatus), ("Shaders", game.shaderStatus)], items: [
                ("Play", "Start the game with these settings", { game.play(online: false) }),
                ("Play Online", "Friends, room codes or Quick Match", { page = "online" }),
                ("Settings", "Graphics, multiplayer, controls and more", { page = "settings" }),
                ("Tools", "Saves, backups and bug reports", { page = "tools" }),
                ("Quit", "", { NSApp.terminate(nil) })],
                footer: "IgnitionDread v0.0.26 by UntetheredPenguin. Your own copy, recompiled on your Mac.")
        }
    }
}

struct SettingsPage: View {
    @ObservedObject var game: Game; let back: () -> Void
    @State private var tab = startTab()
    @State private var sel = ""
    @State private var onTabs = false
    @State private var pads: [String] = SettingsPage.scanPads()
    static func scanPads() -> [String] {
        GCController.controllers().map { c in
            var s = c.vendorName ?? "Controller"
            if c.extendedGamepad == nil { s += " (not a full controller)" }
            if let b = c.battery, b.batteryState != .unknown { s += " · battery \(Int((b.batteryLevel * 100).rounded()))%" + (b.batteryState == .charging ? ", charging" : "") }
            return s
        }
    }
    private func detailText(for s: Setting?) -> String {
        if sel == "__rescanPads" { return "Searches for connected controllers. Controllers connected during play are also recognised automatically." }
        if sel == "__showOlderLab" { return "Lab builds can show older or retired options, such as one controller for two players. Other builds keep them hidden." }
        guard let s else { return "" }
        let base = (s.note ?? "").isEmpty ? "Changes are saved immediately and take effect when you press PLAY." : s.note!
        if let why = game.requirement(s) { return "\(base)\n\n\(why)." }
        return base
    }
    private func detailTitle(for s: Setting?) -> String {
        if sel == "__rescanPads" { return "Connected controllers" }
        if sel == "__showOlderLab" { return "Show older lab settings" }
        return s?.label ?? ""
    }
    var body: some View {
        let rows = game.visibleSettings(tab: tab)
        let ids = rows.map(\.env) + (tab == 3 ? ["__rescanPads"] : []) + (tab == 5 && game.isLabApp ? ["__showOlderLab"] : [])
        let curId = ids.contains(sel) ? sel : (ids.first ?? "")
        let cur = rows.first { $0.env == curId }
        Page(title: "Settings", tabs: ["Basics", "Graphics", "Two players", "Controls", "Sound", "Advanced", "Experimental"], tab: $tab, back: back,
             detail: (detailTitle(for: cur), detailText(for: cur)), onTabsBinding: $onTabs, atTop: { ids.first == curId },
             rowMove: { d in if let i = ids.firstIndex(of: curId), ids.indices.contains(i + d) { sel = ids[i + d] } },
             rowStep: { d in
                 if curId == "__showOlderLab" { game.showOlderLab.toggle(); return }
                 if let c = cur, game.enabled(c) { game.step(c, d) }
             },
             rowActivate: {
                 if curId == "__rescanPads" { pads = Self.scanPads() }
                 else if curId == "__showOlderLab" { game.showOlderLab.toggle() }
             },
             scrollTo: onTabs ? "top" : (ids.first == curId ? "top" : curId)) {
            Text(tab == 6 ? "These features work, but not always reliably, so they are off by default. We would be glad to hear how they work for you." : "Changes are saved immediately and take effect when you press Play. Use the arrow keys to move and change values, and Esc to go back.").font(Look.text(13)).foregroundStyle(Look.white.opacity(0.7))
            ForEach(rows, id: \.env) { s in
                ValueRow(label: s.label, value: game.shown(s), enabled: game.enabled(s), selected: !onTabs && curId == s.env, onSelect: { sel = s.env }, step: { sel = s.env; game.step(s, $0) }).id(s.env)
            }
            if tab == 3 {
                Heading(t: "Connected controllers")
                if pads.isEmpty { Text("No controller is connected. The keyboard controls player 1.").font(Look.text(13)).foregroundStyle(Look.white.opacity(0.75)) }
                ForEach(Array(pads.enumerated()), id: \.offset) { i, p in
                    Text("Controller \(i + 1): \(p)").font(Look.text(13, "SemiBold")).foregroundStyle(Look.white.opacity(0.9))
                }
                ActionRow(label: "Controllers", action: "Rescan", selected: !onTabs && curId == "__rescanPads", onSelect: { sel = "__rescanPads" }) { sel = "__rescanPads"; pads = Self.scanPads() }.id("__rescanPads")
            }
            if tab == 5 && game.isLabApp {
                Heading(t: "Lab")
                SwitchRow(label: "Show older lab settings", on: Binding(get: { game.showOlderLab }, set: { game.showOlderLab = $0 }), selected: !onTabs && curId == "__showOlderLab", onSelect: { sel = "__showOlderLab" }).id("__showOlderLab")
            }
            Heading(t: "Defaults")
            ActionRow(label: "Everything on this page", action: "Reset") { game.reset(rows) }
        }
        .onChange(of: tab) { _, _ in sel = "" }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in pads = Self.scanPads() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in pads = Self.scanPads() }
    }
}

/// Online play: the same keys as the launcher in the game app (online.*), which the lab app applies at Play (OnlineSettings.apply)
struct OnlinePage: View {
    @ObservedObject var game: Game; let back: () -> Void
    @State private var tab = startTab()
    @State private var sel = ""
    @State private var onTabs = false
    @State private var newName = ""
    @State private var newCode = ""
    @State private var join = ""
    @State private var problem = ""
    @State private var myCode = ""
    @State private var reachedN = 1
    @State private var tick = 0
    @FocusState private var editingField: String?
    var d: UserDefaults { game.d }
    var friends: [[String: String]] { d.array(forKey: "online.friends") as? [[String: String]] ?? [] }
    static func newCode() -> String { let c = Array("bdfgklmnprstvz"), v = Array("aeiou"); return (0..<4).map { _ in String([c.randomElement()!, v.randomElement()!, c.randomElement()!, v.randomElement()!]) }.joined(separator: "-") }
    var laterChapters: Bool { d.bool(forKey: "online.laterChapters") }
    var updateSave: Bool { d.object(forKey: "online.updateSave") as? Bool ?? true }
    var chapterOptions: [(String, String)] {
        let count = laterChapters ? PCChapters.list.count : reachedN
        return [("any", "Any chapter")] + PCChapters.list.prefix(count).enumerated().map { i, c in
            (c.id, i < reachedN ? c.name : "\(c.name) (later)")
        }
    }
    func flag(_ k: String, default def: Bool = false) -> Binding<Bool> {
        Binding(get: { d.object(forKey: k) as? Bool ?? def }, set: { d.set($0, forKey: k); tick += 1 })
    }
    // (25 Dec) sharing is on unless switched off. "Each device draws one player" needs it, so the two follow each other; its second row only filters Quick Match
    private var sharing: Bool { d.object(forKey: "online.allowShare") as? Bool ?? true }
    private var effRows: [String] { sharing ? ["drawBoth", "efficiencyAll"] : [] }
    private func setSharing(_ on: Bool) { d.set(on, forKey: "online.allowShare"); if !on { d.set(false, forKey: "online.efficiency") }; tick += 1 }
    private var rowIds: [String] {
        switch tab {
        case 0: return ["roomCode", "updateSave", "allowShare"] + effRows + ["sixty", "playOnline"]
        case 1: return ["joinField", "updateSave", "allowShare"] + effRows + ["sixty", "playOnline"]
        case 2: return ["myCode"] + friends.indices.map { "friend_\($0)" } + ["nameField", "codeField", "addFriend", "friendRole", "updateSave", "allowShare"] + effRows + ["sixty", "playOnline"]
        default: return ["chapter", "laterChapters", "updateSave", "allowShare"] + effRows + ["sixty", "playOnline"]
        }
    }
    private var curId: String { let ids = rowIds; return ids.contains(sel) ? sel : (ids.first ?? "") }
    private func refreshChapters() {
        reachedN = PCChapters.reached(PCChapters.highestCheckpoint(saveDir: game.saveFolder()))
        fixChapter()
    }
    private func fixChapter() {
        let cur = d.string(forKey: "online.chapter") ?? "any"
        let opts = chapterOptions
        if !opts.contains(where: { $0.0 == cur }) { d.set(PCChapters.list[max(0, reachedN - 1)].id, forKey: "online.chapter"); tick += 1 }
    }
    private func addFriend() {
        guard let c = PCFriends.normalise(newCode) else { problem = "A friend code has 16 letters and numbers (XXXX-XXXX-XXXX-XXXX)."; return }
        if c == myCode { problem = "That is your own friend code."; return }
        if friends.contains(where: { $0["code"] == c }) { problem = "That friend is already in your list."; return }
        var a = friends; a.append(["name": newName.isEmpty ? "Friend \(a.count + 1)" : newName, "code": c]); d.set(a, forKey: "online.friends")
        if (d.string(forKey: "online.friend") ?? "").isEmpty { d.set(c, forKey: "online.friend") }
        newName = ""; newCode = ""; problem = ""; tick += 1
    }
    private func stepRow(_ id: String, _ dir: Int) {
        switch id {
        case "myCode":
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(myCode, forType: .string)
        case "roomCode":
            if dir > 0 { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.string(forKey: "online.hostCode") ?? "", forType: .string) }
            else { d.set(Self.newCode(), forKey: "online.hostCode"); tick += 1 }
        case "friendRole":
            d.set((d.string(forKey: "online.friendRole") ?? "host") == "host" ? "join" : "host", forKey: "online.friendRole"); tick += 1
        case "chapter":
            let opts = chapterOptions, cur = d.string(forKey: "online.chapter") ?? "any"
            let i = opts.firstIndex { $0.0 == cur } ?? 0
            d.set(opts[(i + dir + opts.count) % opts.count].0, forKey: "online.chapter"); tick += 1
        case "laterChapters":
            d.set(!laterChapters, forKey: "online.laterChapters"); fixChapter(); tick += 1
        case "updateSave":
            d.set(!updateSave, forKey: "online.updateSave"); tick += 1
        case "allowShare": setSharing(!sharing)
        case "drawBoth": d.set(!d.bool(forKey: "online.drawBoth"), forKey: "online.drawBoth"); tick += 1
        case "efficiencyAll": d.set(!(d.object(forKey: "online.efficiencyAll") as? Bool ?? true), forKey: "online.efficiencyAll"); tick += 1
        case "sixty": d.set(!d.bool(forKey: "online.sixty"), forKey: "online.sixty"); tick += 1
        default: break
        }
    }
    private func activateRow(_ id: String) {
        let modes = ["host", "join", "friend", "quick"]
        if id == "myCode" { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(myCode, forType: .string); return }
        if id == "roomCode" { d.set(Self.newCode(), forKey: "online.hostCode"); tick += 1; return }
        if id == "joinField" || id == "nameField" || id == "codeField" { editingField = id; return }
        if id == "addFriend" { addFriend(); return }
        if id.hasPrefix("friend_"), let idx = Int(id.dropFirst(7)), friends.indices.contains(idx) { d.set(friends[idx]["code"], forKey: "online.friend"); tick += 1; return }
        if id == "playOnline" { d.set(modes[tab], forKey: "online.mode"); game.play(online: true); return }
        stepRow(id, 1)
    }
    var detail: (String, String) {
        let tabInfo = [("Host", "1. Give these four words to the other player, who chooses Join and types them.\n2. Press Play Online here.\n3. In the game, choose Play Online. The other player joins automatically."), ("Join", "1. Type the four words the other player gave you.\n2. Press Play Online here.\n3. In the game, choose Play Online, or wait in the main menu. You join the other player's game automatically."),
            ("Friends", "Exchange friend codes once, then choose your friend here. One of you hosts and the other joins. Both of you press Play Online here and then choose Play Online in the game."), ("Quick Match", "Plays with anyone looking for a game at the chosen chapter. Press Play Online here, then choose Play Online in the game. A message tells you when someone has been found.")][tab]
        if onTabs { return tabInfo }
        switch curId {
        case "myCode": return ("Your friend code", "Give this 16-character code to your friends so that they can add you on a Mac, iPhone or Android device.")
        case "laterChapters": return ("Show later chapters", "Lets you choose chapters that your save has not reached yet. You then join as the guest of a player who has reached them.")
        case "updateSave": return ("Update save at end of run", "When on, progress made online is kept, and you are asked before an older save is overwritten. When off, your previous save is restored after the game ends.")
        case "allowShare": return ("Share my picture online", "Sends your picture to the other player when their device needs it. This lets you play with people who only have ExoLink, or whose device draws only one player.")
        case "drawBoth": return ("Always draw both player viewports (sharper but resource intensive)", "Normally, the other player's view is the video from their device. This keeps your Mac cooler.\n\nWhen on, your Mac draws both views itself. The other player's view is then sharper and does not depend on the internet connection, but your Mac works harder.\n\nDuring play, D-pad right switches between the two.")
        case "efficiencyAll": return ("Allow matching with players who don't share their picture", "Your device then draws both views, which is more demanding: it gets warmer and may run less smoothly. This also applies to people who use ExoLink.\n\nSwitch this off if Quick Match should only find people who share. Friends and room codes always work.")
        case "sixty": return ("60 fps (experimental)", "Runs the game at 60 fps if both players switch this on. Otherwise, online games run at 30 fps.\n\nEach device draws only its own player's view and receives the other as video. If either device cannot keep up, both games change to 30 fps.")
        case "playOnline": return ("Play Online", "Starts the game in this online mode with your saved settings.")
        default: return tabInfo
        }
    }
    var body: some View {
        let modes = ["host", "join", "friend", "quick"], ids = rowIds, cur = curId
        Page(title: "Online", tabs: ["Host", "Join", "Friends", "Quick Match"], tab: $tab, back: { if editingField != nil { editingField = nil } else { back() } }, detail: detail,
             onTabsBinding: $onTabs, atTop: { ids.first == cur },
             rowMove: { d in if let i = ids.firstIndex(of: cur), ids.indices.contains(i + d) { sel = ids[i + d] } },
             rowStep: { d in stepRow(cur, d) }, rowActivate: { activateRow(cur) }, keysActive: editingField == nil,
             scrollTo: onTabs ? "top" : (ids.first == cur ? "top" : cur)) {
            switch tab {
            case 0:
                Heading(t: "Your room code")
                ActionRow(label: d.string(forKey: "online.hostCode") ?? "No code yet", actions: [("New code", { sel = "roomCode"; d.set(Self.newCode(), forKey: "online.hostCode"); tick += 1 }),
                    ("Copy", { sel = "roomCode"; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(d.string(forKey: "online.hostCode") ?? "", forType: .string) })],
                    selected: !onTabs && cur == "roomCode", onSelect: { sel = "roomCode" }).id("roomCode")
            case 1:
                Heading(t: "The other player's room code")
                FieldRow(placeholder: "Four words, like kato-mire-subo-lane", text: $join, selected: !onTabs && cur == "joinField", focus: $editingField, fieldId: "joinField", onSelect: { sel = "joinField" })
                    .onAppear { join = d.string(forKey: "online.joinCode") ?? "" }
                    .onChange(of: join) { _, v in d.set(v.lowercased().replacingOccurrences(of: " ", with: "-"), forKey: "online.joinCode") }
                    .id("joinField")
            case 2:
                Heading(t: "Your friend code")
                ActionRow(label: myCode.isEmpty ? "Loading..." : myCode, actions: [("Copy", { sel = "myCode"; NSPasteboard.general.clearContents(); NSPasteboard.general.setString(myCode, forType: .string) })],
                    selected: !onTabs && cur == "myCode", onSelect: { sel = "myCode" }).id("myCode")
                Heading(t: "Friends")
                if friends.isEmpty { Text("You have no friends yet. Add one below using their friend code.").font(Look.text(14)).foregroundStyle(Look.white.opacity(0.75)) }
                ForEach(friends.indices, id: \.self) { i in
                    let f = friends[i], chosen = d.string(forKey: "online.friend") == f["code"], fid = "friend_\(i)"
                    ActionRow(label: "\(f["name"] ?? "")   \(f["code"] ?? "")", actions: [(chosen ? "Chosen" : "Choose", { sel = fid; d.set(f["code"], forKey: "online.friend"); tick += 1 }),
                        ("Remove", { sel = fid; var a = friends; a.remove(at: i); d.set(a, forKey: "online.friends"); tick += 1 })], highlight: chosen, selected: !onTabs && cur == fid, onSelect: { sel = fid }).id(fid)
                }
                Heading(t: "Add a friend")
                FieldRow(placeholder: "Their name", text: $newName, selected: !onTabs && cur == "nameField", focus: $editingField, fieldId: "nameField", onSelect: { sel = "nameField" }).id("nameField")
                FieldRow(placeholder: "Their friend code, like XXXX-XXXX-XXXX-XXXX", text: $newCode, selected: !onTabs && cur == "codeField", focus: $editingField, fieldId: "codeField", onSelect: { sel = "codeField" }).id("codeField")
                ActionRow(label: problem.isEmpty ? "Saved on this Mac only" : problem, actions: [("Add friend", { sel = "addFriend"; addFriend() })],
                    selected: !onTabs && cur == "addFriend", onSelect: { sel = "addFriend" }).id("addFriend")
                Heading(t: "This time you")
                ChoiceRow(label: "Host or join", options: [("host", "Host"), ("join", "Join")], value: Binding(get: { d.string(forKey: "online.friendRole") ?? "host" }, set: { d.set($0, forKey: "online.friendRole"); tick += 1 }),
                    selected: !onTabs && cur == "friendRole", onSelect: { sel = "friendRole" }).id("friendRole")
            default:
                Heading(t: "Chapter")
                ChoiceRow(label: "Play at", options: chapterOptions, value: Binding(get: { d.string(forKey: "online.chapter") ?? "any" }, set: { d.set($0, forKey: "online.chapter"); tick += 1 }),
                    selected: !onTabs && cur == "chapter", onSelect: { sel = "chapter" }).id("chapter")
                SwitchRow(label: "Show later chapters", on: Binding(get: { laterChapters }, set: { d.set($0, forKey: "online.laterChapters"); fixChapter(); tick += 1 }),
                    selected: !onTabs && cur == "laterChapters", onSelect: { sel = "laterChapters" }).id("laterChapters")
            }
            Heading(t: "Save & Sharing")
            SwitchRow(label: "Update save at end of run", on: flag("online.updateSave", default: true), selected: !onTabs && cur == "updateSave", onSelect: { sel = "updateSave" }).id("updateSave")
            SwitchRow(label: "Share my picture online", on: Binding(get: { sharing }, set: { setSharing($0) }), selected: !onTabs && cur == "allowShare", onSelect: { sel = "allowShare" }).id("allowShare")
            if !sharing {
                Text("\u{26A0}\u{FE0E}  Without sharing, you can't play with people who use ExoLink, and Quick Match may find fewer players.").font(Look.text(14)).foregroundStyle(Look.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true).padding(.leading, 26).padding(.bottom, 4)
            }
            if sharing {
                SwitchRow(label: "Always draw both player viewports (sharper but resource intensive)", on: flag("online.drawBoth"), selected: !onTabs && cur == "drawBoth", onSelect: { sel = "drawBoth" }).id("drawBoth")
                SwitchRow(label: "Allow matching with players who don't share their picture", on: flag("online.efficiencyAll", default: true), selected: !onTabs && cur == "efficiencyAll", onSelect: { sel = "efficiencyAll" }).id("efficiencyAll").padding(.leading, 26)
            }
            SwitchRow(label: "60 fps (experimental)", on: flag("online.sixty"), selected: !onTabs && cur == "sixty", onSelect: { sel = "sixty" }).id("sixty")
            HStack { Spacer(); BigButton(title: "Play Online", selected: !onTabs && cur == "playOnline") { d.set(modes[tab], forKey: "online.mode"); game.play(online: true) } }.padding(.top, 14).id("playOnline")
        }
        .onAppear { if myCode.isEmpty { myCode = PCFriends.myCode(domain: game.domain) }; refreshChapters() }
        .onChange(of: tab) { _, _ in sel = ""; editingField = nil }
    }
}

struct ToolsPage: View {
    @ObservedObject var game: Game; let back: () -> Void
    @State private var tab = startTab()
    @State private var sel = ""
    @State private var onTabs = false
    @State private var profiles: [String] = []
    @State private var note = ""
    @State private var repKind = "Crash"
    @State private var repTitle = ""
    @State private var repSteps = ""
    @State private var repSeen = ""
    @State private var incLog = true
    @State private var incSys = true
    @State private var incSet = true
    @State private var reportNote = ""
    @FocusState private var editingField: String?

    private static let kinds = ["Crash", "Graphics", "Sound", "Controls", "Online play", "Saves", "Other"]
    private var rowIds: [String] {
        switch tab {
        case 0: return ["profile", "newProfile", "backup", "restore", "export", "openSave"]
        case 1: return ["repKind", "repTitle", "repSteps", "repSeen", "incLog", "incSys", "incSet", "previewZip", "makeZip"]
        default: return ["saves", "logs", "app", "sysinfo", "reset"]
        }
    }
    private var curId: String { let ids = rowIds; return ids.contains(sel) ? sel : (ids.first ?? "") }

    private var detail: (String, String) {
        if onTabs {
            return [("Saves", "Switch between save profiles, and back up, restore or export your saves."),
                    ("Bug Report", "Creates a bug report as a ZIP file on this Mac, with personal details masked. Nothing is sent."),
                    ("Folders & App", "Access logs, the app itself, system information and the settings reset.")][tab]
        }
        switch curId {
        case "profile": return ("Saves in use", "Each profile has its own save folder, while settings are shared.")
        case "newProfile": return ("New profile", "Creates a separate empty save profile for another player.")
        case "backup": return ("Back up save", "Copies your current save to the Backups folder.")
        case "restore": return ("Import or restore", "Restores a save folder or backup. Your current save is backed up first.")
        case "export": return ("Export save", "Copies your active profile's save to a folder you choose.")
        case "openSave": return ("Open save folder", "Opens the active profile's save folder in Finder.")
        case "previewZip": return ("Preview masked report", "Shows exactly what the ZIP will contain once paths, names, addresses and serial numbers have been masked.")
        case "makeZip": return ("Create report ZIP", "Saves the masked ZIP file and shows it in the Finder. Nothing is sent.")
        case "saves": return ("Saves and logs", "Opens the folder in which Orbitals keeps its saves, shader caches and reports.")
        case "logs": return ("Logs folder", "The game's original logs, which may contain your name and addresses. To share something, use Bug Report instead, which masks them.")
        case "app": return ("The game app", "Shows \(game.app?.lastPathComponent ?? "the game app") in Finder.")
        case "sysinfo": return ("System information", "Shows details of macOS, the processor and the display, without names or serial numbers, and lets you copy them.")
        case "reset": return ("Reset all settings", "Restores the default value of every launcher setting.")
        default: return ("Bug report", "Describe what happened, preview the masked report, then create the ZIP file.")
        }
    }

    private func reloadProfiles() {
        profiles = PCSaves.profiles(support: game.supportFolder)
        if !profiles.contains(game.activeSaveProfile) { game.activeSaveProfile = "Main" }
    }
    private func createProfile() {
        let a = NSAlert(); a.messageText = "New save profile"; a.informativeText = "Enter a name for the new profile:"
        let tf = NSTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24)); a.accessoryView = tf
        a.addButton(withTitle: "Create"); a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let name = tf.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty, name != "Main", !name.hasPrefix(".") else { note = "That profile name cannot be used."; return }
        let dir = game.saveFolder(for: name)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        reloadProfiles(); game.activeSaveProfile = name; note = "Created profile \(name)."
    }
    private func backupSave() {
        if let u = PCSaves.backup(support: game.supportFolder, src: game.saveFolder(), name: game.activeSaveProfile) {
            note = "Backed up to \(u.lastPathComponent)."
        } else { note = "Nothing to back up yet." }
    }
    private func restoreSave() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        p.prompt = "Restore"; p.message = "Choose a save folder or backup"
        p.directoryURL = game.supportFolder.appendingPathComponent("backups")
        guard p.runModal() == .OK, let src = p.url else { return }
        let fm = FileManager.default, dst = game.saveFolder()
        let have = PCSaves.parts.filter { fm.fileExists(atPath: src.appendingPathComponent($0).path) }
        guard !have.isEmpty else { note = "That folder has no save or save.work."; return }
        let kept = PCSaves.backup(support: game.supportFolder, src: dst, name: game.activeSaveProfile)
        try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        for part in PCSaves.parts {
            let dp = dst.appendingPathComponent(part), sp = src.appendingPathComponent(part)
            try? fm.removeItem(at: dp)
            if fm.fileExists(atPath: sp.path) { try? fm.copyItem(at: sp, to: dp) }
        }
        note = "Restored into \(game.activeSaveProfile)" + (kept.map { " (previous backed up to \($0.lastPathComponent))." } ?? ".")
    }
    private func exportSave() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false
        p.prompt = "Export Here"; p.message = "Choose where to export \(game.activeSaveProfile)"
        guard p.runModal() == .OK, let dir = p.url else { return }
        let fm = FileManager.default, src = game.saveFolder(), dst = dir.appendingPathComponent("Orbitals save \(game.activeSaveProfile)")
        try? fm.removeItem(at: dst); try? fm.createDirectory(at: dst, withIntermediateDirectories: true)
        var copied = 0
        for part in PCSaves.parts where fm.fileExists(atPath: src.appendingPathComponent(part).path) {
            if (try? fm.copyItem(at: src.appendingPathComponent(part), to: dst.appendingPathComponent(part))) != nil { copied += 1 }
        }
        note = copied > 0 ? "Exported to \(dst.lastPathComponent)." : "Nothing to export yet."
    }
    private func previewReport() {
        let files = PCReport.files(kind: repKind, title: repTitle, steps: repSteps, seen: repSeen, includeLastLog: incLog, includeSystem: incSys, includeSettings: incSet, game: game)
        let text = files.map { "── \($0.0)\n" + String($0.1.prefix(4000)) }.joined(separator: "\n\n")
        let a = NSAlert(); a.messageText = "Masked bug report preview"
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 280)); scroll.hasVerticalScroller = true
        let tv = NSTextView(frame: scroll.bounds); tv.isEditable = false; tv.font = .monospacedSystemFont(ofSize: 11, weight: .regular); tv.string = text
        scroll.documentView = tv; a.accessoryView = scroll; a.addButton(withTitle: "Close"); a.runModal()
    }
    private func makeReportZip() {
        let files = PCReport.files(kind: repKind, title: repTitle, steps: repSteps, seen: repSeen, includeLastLog: incLog, includeSystem: incSys, includeSettings: incSet, game: game)
        do {
            let zip = try PCReport.makeZip(files, support: game.supportFolder)
            NSWorkspace.shared.activateFileViewerSelecting([zip])
            reportNote = "Created \(zip.lastPathComponent) (shown in Finder)."
        } catch { reportNote = "Could not create ZIP: \(error.localizedDescription)" }
    }
    private func showSysInfo() {
        let info = PCReport.systemInfo(app: game.app)
        let a = NSAlert(); a.messageText = "System information"; a.informativeText = info
        a.addButton(withTitle: "Copy"); a.addButton(withTitle: "Close")
        if a.runModal() == .alertFirstButtonReturn { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(info, forType: .string) }
    }

    private func stepRow(_ id: String, _ dir: Int) {
        switch id {
        case "profile":
            let list = profiles.isEmpty ? ["Main"] : profiles
            let i = list.firstIndex(of: game.activeSaveProfile) ?? 0
            game.activeSaveProfile = list[(i + dir + list.count) % list.count]
        case "repKind":
            let i = Self.kinds.firstIndex(of: repKind) ?? 0
            repKind = Self.kinds[(i + dir + Self.kinds.count) % Self.kinds.count]
        case "incLog": incLog.toggle()
        case "incSys": incSys.toggle()
        case "incSet": incSet.toggle()
        default: break
        }
    }
    private func activateRow(_ id: String) {
        switch id {
        case "profile": stepRow(id, 1)
        case "newProfile": createProfile()
        case "backup": backupSave()
        case "restore": restoreSave()
        case "export": exportSave()
        case "openSave": let u = game.saveFolder(); try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true); NSWorkspace.shared.open(u)
        case "repTitle", "repSteps", "repSeen": editingField = id
        case "previewZip": previewReport()
        case "makeZip": makeReportZip()
        case "saves": NSWorkspace.shared.open(game.supportFolder)
        case "logs": NSWorkspace.shared.open(URL(fileURLWithPath: NSHomeDirectory() + "/Library/Logs/nxnative"))
        case "app": if let a = game.app { NSWorkspace.shared.activateFileViewerSelecting([a]) }
        case "sysinfo": showSysInfo()
        case "reset": game.resetAll()
        default: stepRow(id, 1)
        }
    }

    var body: some View {
        let ids = rowIds, cur = curId, profList = (profiles.isEmpty ? ["Main"] : profiles).map { ($0, $0) }
        Page(title: "Tools", tabs: ["Saves", "Bug Report", "Folders & App"], tab: $tab, back: { if editingField != nil { editingField = nil } else { back() } }, detail: detail,
             onTabsBinding: $onTabs, atTop: { ids.first == cur },
             rowMove: { d in if let i = ids.firstIndex(of: cur), ids.indices.contains(i + d) { sel = ids[i + d] } },
             rowStep: { d in stepRow(cur, d) }, rowActivate: { activateRow(cur) }, keysActive: editingField == nil,
             scrollTo: onTabs ? "top" : (ids.first == cur ? "top" : cur)) {
            switch tab {
            case 0:
                Heading(t: "Save profiles")
                ChoiceRow(label: "Saves in use", options: profList, value: Binding(get: { game.activeSaveProfile }, set: { game.activeSaveProfile = $0 }),
                          selected: !onTabs && cur == "profile", onSelect: { sel = "profile" }).id("profile")
                ActionRow(label: "New save profile", action: "Create", selected: !onTabs && cur == "newProfile", onSelect: { sel = "newProfile" }) { sel = "newProfile"; createProfile() }.id("newProfile")
                Heading(t: "Backups & transfer")
                ActionRow(label: "Back up current save", action: "Back up", selected: !onTabs && cur == "backup", onSelect: { sel = "backup" }) { sel = "backup"; backupSave() }.id("backup")
                ActionRow(label: "Import or restore save", action: "Choose", selected: !onTabs && cur == "restore", onSelect: { sel = "restore" }) { sel = "restore"; restoreSave() }.id("restore")
                ActionRow(label: "Export current save", action: "Export", selected: !onTabs && cur == "export", onSelect: { sel = "export" }) { sel = "export"; exportSave() }.id("export")
                ActionRow(label: "Active save folder", action: "Open", selected: !onTabs && cur == "openSave", onSelect: { sel = "openSave" }) { sel = "openSave"; activateRow("openSave") }.id("openSave")
                if !note.isEmpty { Text(note).font(Look.text(13)).foregroundStyle(Look.note).padding(.top, 4) }
            case 1:
                Heading(t: "Describe the issue")
                ChoiceRow(label: "Kind", options: Self.kinds.map { ($0, $0) }, value: $repKind, selected: !onTabs && cur == "repKind", onSelect: { sel = "repKind" }).id("repKind")
                FieldRow(placeholder: "Short title", text: $repTitle, selected: !onTabs && cur == "repTitle", focus: $editingField, fieldId: "repTitle", onSelect: { sel = "repTitle" }).id("repTitle")
                FieldRow(placeholder: "Steps to reproduce", text: $repSteps, selected: !onTabs && cur == "repSteps", focus: $editingField, fieldId: "repSteps", onSelect: { sel = "repSteps" }).id("repSteps")
                FieldRow(placeholder: "What happened", text: $repSeen, selected: !onTabs && cur == "repSeen", focus: $editingField, fieldId: "repSeen", onSelect: { sel = "repSeen" }).id("repSeen")
                Heading(t: "Include (masked)")
                SwitchRow(label: "Last game's log", on: $incLog, selected: !onTabs && cur == "incLog", onSelect: { sel = "incLog" }).id("incLog")
                SwitchRow(label: "System information", on: $incSys, selected: !onTabs && cur == "incSys", onSelect: { sel = "incSys" }).id("incSys")
                SwitchRow(label: "Launcher settings", on: $incSet, selected: !onTabs && cur == "incSet", onSelect: { sel = "incSet" }).id("incSet")
                ActionRow(label: "Check masked files first", action: "Preview", selected: !onTabs && cur == "previewZip", onSelect: { sel = "previewZip" }) { sel = "previewZip"; previewReport() }.id("previewZip")
                ActionRow(label: reportNote.isEmpty ? "Saves locally; nothing is sent" : reportNote, action: "Create ZIP", selected: !onTabs && cur == "makeZip", onSelect: { sel = "makeZip" }) { sel = "makeZip"; makeReportZip() }.id("makeZip")
            default:
                Heading(t: "Folders & App")
                ActionRow(label: "Saves and support files", action: "Open", selected: !onTabs && cur == "saves", onSelect: { sel = "saves" }) { sel = "saves"; activateRow("saves") }.id("saves")
                ActionRow(label: "Logs folder", action: "Open", selected: !onTabs && cur == "logs", onSelect: { sel = "logs" }) { sel = "logs"; activateRow("logs") }.id("logs")
                ActionRow(label: "The game app", action: "Show in Finder", selected: !onTabs && cur == "app", onSelect: { sel = "app" }) { sel = "app"; activateRow("app") }.id("app")
                ActionRow(label: "System information", action: "View", selected: !onTabs && cur == "sysinfo", onSelect: { sel = "sysinfo" }) { sel = "sysinfo"; showSysInfo() }.id("sysinfo")
                Heading(t: "Settings")
                ActionRow(label: "Every setting, on every page", action: "Reset", selected: !onTabs && cur == "reset", onSelect: { sel = "reset" }) { sel = "reset"; game.resetAll() }.id("reset")
            }
        }
        .onAppear { reloadProfiles() }
        .onChange(of: tab) { _, _ in sel = ""; editingField = nil }
    }
}

// MARK: - the builder (front end only: it starts a builder folder's pipeline/build.sh when Start is pressed)
struct BuilderRoot: View {
    @State private var page = startPage
    @StateObject private var run = BuildRun()
    @AppStorage("nup") private var nup = ""
    @AppStorage("outputFolder") private var outFolder = NSHomeDirectory() + "/Desktop/Orbitals"   // a folder to begin with: one step less for a beginner
    @AppStorage("t.mac") private var tMac = true
    @AppStorage("t.iosNative") private var tIosNative = false
    @AppStorage("t.iosLite") private var tIosLite = false
    @AppStorage("t.android") private var tAndroid = false
    @AppStorage("t.androidGame") private var tAndGame = false
    @AppStorage("t.androidSend") private var tAndSend = false
    @AppStorage("t.pc") private var tPC = false
    @AppStorage("o.window") private var oWindow = false
    @AppStorage("o.fps30") private var oFps = false
    @AppStorage("o.noshare") private var oNoShare = false
    @AppStorage("o.online") private var oOnline = true
    @State private var tab = startTab()
    @State private var sel = "nup"
    @State private var opened = Date.distantFuture   // when the page was first shown
    @State private var begun = false
    private var androidPart: Bool { builderDir.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("android-native/UPSTREAM").path) } ?? false }   // the full game on Android, prepared here
    private var buildIds: [String] { ["nup"] + (oneApp ? ["outMac"] : []) + ["out", "tMac", "tIosNative", "tIosLite"] + (androidPart ? ["tAndGame"] + (tAndGame ? ["tAndSend"] : []) : []) + ["tAndroid", "tPC", "oWindow", "oFps", "oNoShare", "oOnline", "start"] }
    private let igd = ProcessInfo.processInfo.environment["IGD_HOME"].map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("IgnitionDread")   // (tests: another folder, as in pipeline/oneapp.sh)
    private var oneApp: Bool { builderDir.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("pipeline/oneapp.sh").path) && $0.standardizedFileURL.path == igd.appendingPathComponent("Builder").standardizedFileURL.path } ?? false }   // installed in ~/IgnitionDread: the Mac app goes into Applications by itself
    /// what the game's launcher asked for when it opened this app (OneApp.swift): "build" or "update"; once
    private func request() {
        if !begun { begun = true; opened = Date(); if page == "home" && oneApp { page = "build" }
            // (27 Dec, user) the other apps go into the folder of our own, not into Applications (an old choice) or onto the desktop
            if oneApp, UserDefaults.standard.object(forKey: "outputFolder") == nil || outFolder.hasPrefix("/Applications") || outFolder.hasPrefix(NSHomeDirectory() + "/Applications") { outFolder = igd.appendingPathComponent("Apps").path } }   // installed: straight to the build page (27 Dec, user)
        let f = igd.appendingPathComponent("Saves/.request")
        guard let t = try? String(contentsOf: f, encoding: .utf8) else { return }
        let old = (try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { Date().timeIntervalSince($0) > 120 } ?? true
        try? FileManager.default.removeItem(at: f)
        guard !old, !run.running else { return }
        if t == "build" { page = "build" } else if t == "update", oneApp { page = "building"; run.start(command: "\(q(builderDir!.path))/pipeline/oneapp.sh update") }
    }
    var builderDir: URL? {
        let here = Bundle.main.bundleURL.deletingLastPathComponent()
        let cands = [ProcessInfo.processInfo.environment["PCSTYLE_BUILDER_DIR"].map { URL(fileURLWithPath: $0) },
                     here, igd.appendingPathComponent("Builder"), here.appendingPathComponent("../../PRIVATEBUILDER").standardized, here.appendingPathComponent("../../BUILDER").standardized].compactMap { $0 }
        return cands.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("pipeline/build.sh").path) }
    }
    var nupValid: Bool {
        guard !nup.isEmpty, let fh = FileHandle(forReadingAtPath: nup),
              let head = try? fh.read(upToCount: 8), head.count == 8 else { return false }
        return head.prefix(4) == Data([0x4E, 0x55, 0x50, 0x01]) && head[6] == 1 && head[7] == 0
    }
    var command: String {
        var a: [String] = []
        if tMac { a.append("--mac") }
        if tIosNative { a.append("--ios --ios-variant native+lite") }
        else if tIosLite { a.append("--ios --ios-variant lite") }
        if tAndGame && androidPart { a.append("--android-native"); if tAndSend { a.append("--android-send") } }
        if tAndroid { a.append("--android-lite") }
        if tPC { a.append("--viewer-pc") }
        if oWindow { a.append("--window") }; if oFps { a.append("--fps 30") }; if oNoShare { a.append("--no-share") }; if !oOnline { a.append("--no-online") }
        return "cd \(q(builderDir?.path ?? ".")) && ./pipeline/\(oneApp ? "oneapp.sh build" : "build.sh") --nup \(q(nup)) --out \(q(outFolder)) \(a.joined(separator: " "))"
    }
    var missing: String? {
        nup.isEmpty ? "Please choose your game file first."
            : !nupValid ? "This file is not a valid .nup game file."
            : outFolder.isEmpty && (!oneApp || others) ? "Please choose an output folder first."
            : builderDir == nil ? "Builder scripts (pipeline/build.sh) not found."
            : !(tMac || tIosNative || tIosLite || tAndroid || tPC || (tAndGame && androidPart)) ? "Please choose at least one app to build."
            : nil
    }
    func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    func choose(_ dir: Bool, _ done: (String) -> Void) {
        guard Date().timeIntervalSince(opened) > 1.5 else { return }   // (27 Dec, BUG-085) a click or key from before this window was there opened it 0.9 s after the start
        let p = NSOpenPanel(); p.canChooseDirectories = dir; p.canChooseFiles = !dir
        // (27 Dec, BUG-085) the window did not say what it wants
        p.message = dir ? "Choose the folder for the finished iPhone, Android, Windows and Linux apps. The Mac app does not need it." : "Choose your game file (.nup). Your old builder folder is not needed here."
        p.prompt = "Choose"; let now = dir ? outFolder : nup
        if !now.isEmpty { p.directoryURL = dir ? URL(fileURLWithPath: now) : URL(fileURLWithPath: now).deletingLastPathComponent() }
        if p.runModal() == .OK, let u = p.url { done(u.path) } }
    private var others: Bool { tIosNative || tIosLite || tAndroid || tPC || (tAndGame && androidPart) }
    /// where Orbitals is, or will be put (pipeline/oneapp.sh apps)
    private var macPlace: URL {
        let all = ["/Applications", NSHomeDirectory() + "/Applications"].map { URL(fileURLWithPath: $0) }
        return all.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("Orbitals.app").path) } ?? (FileManager.default.isWritableFile(atPath: "/Applications") ? all[0] : all[1])
    }
    private func short(_ p: String) -> String { (p as NSString).abbreviatingWithTildeInPath }
    /// Back (27 Dec, user): to the launcher's page "Build and update", which opened this one and closed; without an installed Orbitals this app ends
    private func leave() {
        guard oneApp else { page = "home"; return }
        let a = macPlace.appendingPathComponent("Orbitals.app")
        guard FileManager.default.fileExists(atPath: a.path) else { NSApp.terminate(nil); return }
        let c = NSWorkspace.OpenConfiguration(); c.arguments = ["--page", "update"]
        NSWorkspace.shared.openApplication(at: a, configuration: c) { _, e in DispatchQueue.main.async { if e == nil { NSApp.terminate(nil) } else { page = "home" } } }
    }
    private func startBuild() {
        guard missing == nil else { return }
        run.start(command: command); page = "building"
    }
    private func stepBuildRow(_ id: String) {
        switch id {
        case "tMac": tMac.toggle()
        case "tIosNative": tIosNative.toggle()
        case "tIosLite": tIosLite.toggle()
        case "tAndGame": tAndGame.toggle()
        case "tAndSend": tAndSend.toggle()
        case "tAndroid": tAndroid.toggle()
        case "tPC": tPC.toggle()
        case "oWindow": oWindow.toggle()
        case "oFps": oFps.toggle()
        case "oNoShare": oNoShare.toggle()
        case "oOnline": oOnline.toggle()
        default: break
        }
    }
    private func activateBuildRow(_ id: String) {   // Return or Space
        guard Date().timeIntervalSince(opened) > 1.5 else { return }   // (27 Dec, BUG-085) a key meant for the window before this one
        switch id {
        case "nup": choose(false) { nup = $0 }
        case "out": choose(true) { outFolder = $0 }
        case "start": startBuild()
        default: stepBuildRow(id)
        }
    }
    private var buildDetail: (String, String) {
        switch sel {
        case "nup": return ("Your game file", "Your own copy of Orbitals, a file ending in .nup. It is only read, never changed or sent anywhere.")
        case "outMac": return ("Output folder for the Mac app", "Orbitals always goes into your Applications folder, where updates replace it. This cannot be changed.")
        case "out": return oneApp ? ("Output folder for the other apps", "Apps for iPhone and other devices are saved here. The folder is created if it does not exist. You do not need it for the Mac app.") : ("Output folder", "The finished apps are saved here. The folder is created if it does not exist. Keep about 30 GB free on this disk while building.")
        case "tMac": return ("The game for this Mac", "The complete game as a Mac app. Building it takes about half an hour on a fast Mac." + (oneApp ? " The finished game then takes this app's place in Applications and opens by itself." : ""))
        case "tIosNative": return ("The game for iPhone or iPad", "The complete game, about 12 GB, for iOS 26 or later. It has been tested on an iPhone Air with a cooler; otherwise you will probably need an iPhone 17 Pro or better. It can also join a game running on a Mac. You sign and install it yourself with your own Apple ID, as the README explains.")
        case "tIosLite": return ("ExoLink app for iPhone or iPad", "A small app without the game itself. It serves as a second screen and controller for a game running on a Mac.")
        case "tAndGame": return ("The full game on Android", "Prepares your game on this Mac for phones and handhelds with a Snapdragon chip and 12 GB of memory. If you also build the Mac app, the shaders are prepared here; otherwise the device has to prepare them. The Android app itself is available on the project's Releases page.")
        case "tAndSend": return ("Send it over USB", "Copies the game and the prepared files, about 18 GB, to the connected device. You will be shown how to switch on USB debugging. When off, you copy the folder yourself.")
        case "tAndroid": return ("ExoLink app for Android", "A small app without the game itself. It serves as a second screen and controller for a game running on a Mac. Copy it to your phone or handheld and open it there.")
        case "tPC": return ("ExoLink for a PC", "A small program for Windows, Linux and Steam Deck that joins a game running in your home. You get one file for each system, and nothing has to be installed.")
        case "oOnline": return ("Online play", "Connects two players who each have their own copy of the game. When off, the apps are built without online play.")
        case "oWindow": return ("Start in a window", "When off, the game starts in full screen. You can change this in the game's launcher at any time.")
        case "oFps": return ("Start at 30 fps", "The game was made for 30 fps, and online play uses it. You can change this later.")
        case "oNoShare": return ("Start with sharing off", "Phones and handhelds cannot join until you switch sharing on in the game's launcher.")
        case "start": return ("Start build", missing ?? "Builds everything you have chosen. You can follow the progress and continue to use your Mac.")
        default: return ("Build options", "Choose which apps to build and their default settings. Use the arrow keys to move and change values, and Return to confirm.")
        }
    }
    var body: some View {
        pages.onAppear(perform: request).onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in request() }
            .onChange(of: run.done) { _, d in if d && oneApp && run.log.contains("== Orbitals is ready in") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { NSApp.terminate(nil) } } }   // the new Orbitals has opened
    }
    @ViewBuilder private var pages: some View {
        if page == "building" {
            BuildPage(run: run, folder: outFolder) { page = "build" }.onAppear { if !run.running && !run.done && !run.failed && ProcessInfo.processInfo.environment["PCSTYLE_BUILD_REPLAY"] != nil { run.start(command: "") }
                #if BUILD_TEST
                run.start(command: "")
                #endif
            }   // (tests)
        } else if page == "home" {
            TitleScreen(badge: "IgnitionDread · v0.0.26", tagline: "Build the game for your Mac, iPhone and other devices from your own copy",
                chips: [("Game file", nup.isEmpty ? "Not chosen" : (nupValid ? "Verified" : "Invalid")), ("Output", outFolder.isEmpty ? "Not chosen" : "Chosen")], items: [
                ("Build", "Choose your game file and what to build", { page = "build" }),
                ("Output", "Open the folder with the finished apps", {
                    if !outFolder.isEmpty { NSWorkspace.shared.open(URL(fileURLWithPath: outFolder)) }
                    else if let b = builderDir { NSWorkspace.shared.open(b.appendingPathComponent("out")) }
                }),
                ("Quit", "", { NSApp.terminate(nil) })], footer: "IgnitionDread v0.0.26 by UntetheredPenguin. Nothing is built until you press Start.", name: oneApp ? "Orbitals" : "Builder")
        } else {
            Page(title: "Build", tabs: [], tab: $tab, back: leave, detail: buildDetail, atTop: { buildIds.first == sel },
                 rowMove: { d in if let i = buildIds.firstIndex(of: sel), buildIds.indices.contains(i + d) { sel = buildIds[i + d] } },
                 rowStep: { _ in stepBuildRow(sel) }, rowActivate: { activateBuildRow(sel) }, scrollTo: buildIds.first == sel ? "top" : sel) {
                Heading(t: "Your game file")
                ActionRow(label: nup.isEmpty ? "No game file chosen" : URL(fileURLWithPath: nup).lastPathComponent, actions: [("Choose", { sel = "nup"; choose(false) { nup = $0 } })], selected: sel == "nup", onSelect: { sel = "nup" }).id("nup")
                if oneApp {
                    Heading(t: "Output folder for the Mac app")
                    ActionRow(label: short(macPlace.path), actions: [], selected: sel == "outMac", onSelect: { sel = "outMac" }).id("outMac")
                }
                Heading(t: oneApp ? "Output folder for the other apps" : "Output folder")
                ActionRow(label: outFolder.isEmpty ? "No destination chosen" : short(outFolder), actions: [("Choose", { sel = "out"; choose(true) { outFolder = $0 } })], selected: sel == "out", onSelect: { sel = "out" }).id("out")
                Heading(t: "What to build")
                SwitchRow(label: "Mac app", on: $tMac, selected: sel == "tMac", onSelect: { sel = "tMac" }).id("tMac")
                SwitchRow(label: "iPhone / iPad: the game", on: $tIosNative, selected: sel == "tIosNative", onSelect: { sel = "tIosNative" }).id("tIosNative")
                SwitchRow(label: "iPhone / iPad: ExoLink only", on: $tIosLite, selected: sel == "tIosLite", onSelect: { sel = "tIosLite" }).id("tIosLite")
                if androidPart {
                    SwitchRow(label: "Android: the game", on: $tAndGame, selected: sel == "tAndGame", onSelect: { sel = "tAndGame" }).id("tAndGame")
                    if tAndGame { SwitchRow(label: "Send it over USB", on: $tAndSend, selected: sel == "tAndSend", onSelect: { sel = "tAndSend" }).id("tAndSend") }
                }
                SwitchRow(label: "Android: ExoLink", on: $tAndroid, selected: sel == "tAndroid", onSelect: { sel = "tAndroid" }).id("tAndroid")
                SwitchRow(label: "Windows / Linux: ExoLink", on: $tPC, selected: sel == "tPC", onSelect: { sel = "tPC" }).id("tPC")
                Heading(t: "Start the apps with")
                SwitchRow(label: "A window instead of full screen", on: $oWindow, selected: sel == "oWindow", onSelect: { sel = "oWindow" }).id("oWindow")
                SwitchRow(label: "30 fps", on: $oFps, selected: sel == "oFps", onSelect: { sel = "oFps" }).id("oFps")
                SwitchRow(label: "Screen sharing off", on: $oNoShare, selected: sel == "oNoShare", onSelect: { sel = "oNoShare" }).id("oNoShare")
                SwitchRow(label: "Online play", on: $oOnline, selected: sel == "oOnline", onSelect: { sel = "oOnline" }).id("oOnline")
                HStack(spacing: 18) {
                    Text(missing ?? "The first build takes about half an hour for each version of the game.").font(Look.text(13)).foregroundStyle(Look.white.opacity(0.75))
                    Spacer()
                    BigButton(title: "Start", enabled: missing == nil, selected: sel == "start", run: startBuild)
                }.padding(.top, 14).id("start")
            }
        }
    }
}

/// An On / Off row (mouse: click anywhere)
struct SwitchRow: View {
    let label: String; @Binding var on: Bool; var selected = false; var onSelect: (() -> Void)? = nil
    var body: some View { ValueRow(label: label, value: on ? "On" : "Off", enabled: true, selected: selected, onSelect: { onSelect?(); on.toggle() }, step: { _ in onSelect?(); on.toggle() }) }
}
/// A row choosing one of a few values with ◀ ▶
struct ChoiceRow: View {
    let label: String, options: [(String, String)]; @Binding var value: String; var selected = false; var onSelect: (() -> Void)? = nil
    var body: some View {
        let i = options.firstIndex { $0.0 == value } ?? 0
        ValueRow(label: label, value: options[i].1, enabled: true, selected: selected, onSelect: { onSelect?() }, step: { d in onSelect?(); value = options[(i + d + options.count) % options.count].0 })
    }
}
/// A text field in a slanted row
struct FieldRow: View {
    let placeholder: String; @Binding var text: String; var selected = false; var focus: FocusState<String?>.Binding? = nil; var fieldId = ""; var onSelect: (() -> Void)? = nil
    var body: some View {
        let tf = TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Look.white.opacity(0.45))).textFieldStyle(.plain).font(Look.text(15, "SemiBold")).foregroundStyle(Look.white)
            .onSubmit { focus?.wrappedValue = nil }
        Group {
            if let focus { tf.focused(focus, equals: fieldId) } else { tf }
        }
        .padding(.leading, 26).padding(.trailing, 22).padding(.vertical, 10)
        .slanted(selected ? Look.sel : Look.row.opacity(0.8), edge: Look.blue, line: selected ? Look.rim : nil)
        .contentShape(Rectangle()).onTapGesture { onSelect?(); focus?.wrappedValue = fieldId }
    }
}
/// The page's main action: a slanted highlight button with a hard shadow
struct BigButton: View {
    let title: String; var enabled = true; var selected = false; let run: () -> Void
    var body: some View {
        Button(action: run) {
            Text(title.uppercased()).font(Look.label(24))
                .foregroundStyle(Look.white)
                .padding(.horizontal, 26).padding(.vertical, 4)
                .slanted(enabled ? Look.accent : Look.row, line: selected ? Look.white : nil)
        }
        .buttonStyle(.plain).disabled(!enabled)
    }
}
/// tests: --tab <number> opens that tab of the page (every page can be photographed)
func startTab() -> Int { let a = CommandLine.arguments; if let i = a.firstIndex(of: "--tab"), i + 1 < a.count { return max(0, Int(a[i + 1]) ?? 0) }; return 0 }
