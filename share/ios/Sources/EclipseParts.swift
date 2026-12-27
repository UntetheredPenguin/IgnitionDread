// The launcher's look on iPhone / iPad (24 Dec 2026, our design; as the Mac's PCStyleUI.swift): black space, our planet in eclipse, slanted rows. Its building blocks, used by the
// game's launcher (EclipseLauncher.swift) and by ExoLink (ExoLauncher.swift). One file in two places: share/ios/Sources and dm/ios/Sources, kept identical
import SwiftUI
import CoreText

enum Ec {
    static func hex(_ v: UInt32) -> Color { Color(red: Double(v >> 16 & 255) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255) }
    static let blue = hex(0x2F86FF), page = hex(0x070B1C), row = hex(0x111B3A), accent = hex(0xFF3345), head = hex(0x82BDFF)
    static let white = hex(0xEEF1FF), dim = hex(0x9FADD2), ink = hex(0x04060F), sel = hex(0x1B2C66), rim = hex(0x3A519C), warn = hex(0xFFB3AB)
    static let light = LinearGradient(colors: [blue, accent], startPoint: .top, endPoint: .bottom)
    static func label(_ s: CGFloat) -> Font { .custom("Barlow-ExtraBoldItalic", size: s) }
    static func text(_ s: CGFloat, _ w: String = "Regular") -> Font { .custom("Barlow-\(w)", size: s) }
    static func logo(_ s: CGFloat) -> Font { .custom("Unbounded", size: s).weight(.heavy) }
    static let fonts: Void = {   // dm/uifonts in the app (build_ipa.sh, from dm/mac/fonts); without them the system's font is drawn
        let d = Bundle.main.resourceURL?.appendingPathComponent("dm/uifonts")
        for u in (d.flatMap { try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) } ?? []) where u.pathExtension == "ttf" { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }
    }()
}

/// A slanted row; edge: only its left bar. open: the outline without the left end, where the bar is
struct EcPara: Shape {
    var edge: CGFloat? = nil, open = false
    func path(in r: CGRect) -> Path {
        let s = r.height * 0.21, w = edge.map { $0 + s } ?? r.width, a: CGFloat = open ? 6 : 0
        return Path { p in
            p.move(to: CGPoint(x: s + a, y: 0)); p.addLine(to: CGPoint(x: w, y: 0)); p.addLine(to: CGPoint(x: w - s, y: r.height)); p.addLine(to: CGPoint(x: a, y: r.height))
            if !open { p.closeSubpath() }
        }
    }
}

struct EcSky: View {
    var at = CGPoint(x: 0.92, y: 0.93), r: CGFloat = 0.24, strength = 0.28
    private static let stars: [(CGFloat, CGFloat, CGFloat, Double)] = {
        var x: UInt64 = 7; func n() -> CGFloat { x = x * 16807 % 2147483647; return CGFloat(x) / 2147483647 }
        return (0..<60).map { i in (n(), n(), [0.7, 0.9, 1.3][i % 3], [0.35, 0.55, 0.85][i % 3]) }
    }()
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height, all = Path(CGRect(origin: .zero, size: size))
            ctx.fill(all, with: .color(Ec.hex(0x020308)))
            ctx.fill(all, with: .radialGradient(Gradient(stops: [.init(color: Ec.hex(0x101B3F), location: 0), .init(color: Ec.page, location: 0.58), .init(color: Ec.hex(0x020308), location: 1)]), center: CGPoint(x: w * 0.62, y: h * 0.45), startRadius: 0, endRadius: max(w, h) * 0.8))
            for (sx, sy, sr, o) in Self.stars { ctx.fill(Path(ellipseIn: CGRect(x: sx * w - sr, y: sy * h - sr, width: 2 * sr, height: 2 * sr)), with: .color(Ec.hex(0xCFE0FF).opacity(o))) }
            let c = CGPoint(x: w * at.x, y: h * at.y), R = h * r, ring = Path(ellipseIn: CGRect(x: c.x - R, y: c.y - R, width: 2 * R, height: 2 * R))
            let rim = GraphicsContext.Shading.linearGradient(Gradient(stops: [.init(color: Ec.hex(0x2380FF), location: 0), .init(color: Ec.hex(0x2F8BFF), location: 0.28), .init(color: Ec.white, location: 0.48), .init(color: Ec.hex(0xFF3347), location: 0.7), .init(color: Ec.hex(0xFF2438), location: 1)]),
                                                             startPoint: CGPoint(x: c.x - R, y: c.y + R * 0.4), endPoint: CGPoint(x: c.x + R, y: c.y - R * 0.4))
            ctx.opacity = strength
            ctx.drawLayer { l in l.addFilter(.blur(radius: R * 0.14)); l.stroke(ring, with: rim, lineWidth: R * 0.11) }
            ctx.fill(ring, with: .color(Ec.ink)); ctx.stroke(ring, with: rim, lineWidth: max(2.5, R * 0.045))
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct EcRow<Trailing: View>: View {
    let title: String; var sub = "", selected = false, dimmed = false; var tap: () -> Void = {}; @ViewBuilder let trailing: () -> Trailing
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(Ec.text(16, "SemiBold")).foregroundStyle(Ec.white)
                if !sub.isEmpty { Text(sub).font(Ec.text(12.5)).foregroundStyle(Ec.dim).lineLimit(1).truncationMode(.middle) }
            }
            Spacer(minLength: 6)
            trailing()
        }
        .padding(.leading, 26).padding(.trailing, 14).frame(minHeight: 46).opacity(dimmed ? 0.55 : 1)
        .background { ZStack { EcPara().fill(selected ? Ec.sel : Ec.row.opacity(0.8)); if selected { EcPara(edge: 6).fill(Ec.light); EcPara(open: true).stroke(Ec.rim, lineWidth: 1) } } }
        .contentShape(Rectangle()).onTapGesture(perform: tap)
    }
}

/// ‹ value ›
struct EcStep: View {
    let name: String, value: String; var enabled = true; let step: (Int) -> Void
    private func arrow(_ d: Int) -> some View {
        Button { step(d) } label: { Image(systemName: d < 0 ? "chevron.left" : "chevron.right").font(.system(size: 14, weight: .bold)).frame(width: 40, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(Ec.head)
    }
    var body: some View {
        HStack(spacing: 0) {
            if enabled { arrow(-1) }
            Text(value).font(Ec.text(16, "SemiBold")).foregroundStyle(Ec.head).lineLimit(1).minimumScaleFactor(0.65).frame(minWidth: 84)
            if enabled { arrow(1) }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value).accessibilityAdjustableAction { if enabled { step($0 == .increment ? 1 : -1) } }
    }
}

struct EcSmall: View {
    let title: String; var enabled = true; let run: () -> Void
    var body: some View {
        Button(action: run) { Text(title).font(Ec.label(16)).foregroundStyle(enabled ? Ec.head : Ec.dim.opacity(0.5)).padding(.horizontal, 12).frame(minHeight: 44).contentShape(Rectangle()) }.buttonStyle(.plain).disabled(!enabled)
    }
}

struct EcBig: View {
    let title: String; var enabled = true; let run: () -> Void
    var body: some View {
        Button(action: run) { Text(title.uppercased()).font(Ec.label(20)).foregroundStyle(.white).padding(.horizontal, 28).frame(minHeight: 44).background(EcPara().fill(enabled ? Ec.accent : Ec.row)).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.6)
    }
}

struct EcHeading: View { let t: String; var body: some View { Text(t.uppercased()).font(Ec.label(16)).foregroundStyle(Ec.head).padding(.top, 6).accessibilityAddTraits(.isHeader) } }

/// Title, tabs, the rows on the left and the chosen row's text on the right
struct EcPage<Content: View>: View {
    let title: String, tabs: [String]; @Binding var tab: Int; let back: () -> Void; var detail: (String, String)? = nil, reset: (() -> Void)? = nil; @ViewBuilder let content: () -> Content
    private var tabRow: some View {
        HStack(spacing: 0) {
            ForEach(tabs.indices, id: \.self) { i in
                Button { tab = i } label: {
                    Text(tabs[i].uppercased()).font(Ec.label(tabs.count > 6 ? 11.5 : tabs.count > 4 ? 14 : 15)).foregroundStyle(i == tab ? .white : Ec.dim).lineLimit(1).fixedSize().padding(.horizontal, tabs.count > 6 ? 3 : tabs.count > 4 ? 5.5 : 10).frame(minHeight: 44)
                        .overlay(alignment: .bottom) { if i == tab { LinearGradient(colors: [Ec.blue, Ec.accent], startPoint: .leading, endPoint: .trailing).frame(height: 3) } }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(i == tab ? .isSelected : [])
            }
        }
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button(action: back) { HStack(spacing: 4) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)); if tabs.count < 5 { Text("Back").font(Ec.text(16, "SemiBold")) } }.frame(minWidth: tabs.count < 5 ? 60 : 34, minHeight: 44, alignment: .leading).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Ec.dim).accessibilityLabel("Back")
                Text(title.uppercased()).font(Ec.label(23)).foregroundStyle(.white).lineLimit(1).fixedSize().padding(.horizontal, 20).padding(.vertical, 4).background(EcPara().fill(Ec.accent)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 6)
                ViewThatFits(in: .horizontal) { tabRow; ScrollView(.horizontal) { tabRow }.scrollIndicators(.hidden) }.fixedSize(horizontal: false, vertical: true)
            }.padding(.top, 8)
            LinearGradient(colors: [Ec.blue, Ec.hex(0x24335F), Ec.hex(0x24335F), Ec.accent], startPoint: .leading, endPoint: .trailing).frame(height: 1).opacity(0.8).padding(.top, 4)
            HStack(alignment: .top, spacing: 20) {
                if let detail {
                    ScrollView { VStack(alignment: .leading, spacing: 6) { content() }.padding(.vertical, 10).padding(.bottom, 16).frame(maxWidth: .infinity, alignment: .leading) }.scrollBounceBehavior(.basedOnSize).id(tab)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(detail.0.uppercased()).font(Ec.label(18)).foregroundStyle(Ec.white)
                            Text(detail.1).font(Ec.text(14.5)).foregroundStyle(Ec.hex(0xCBD5F3))
                            if let reset { EcSmall(title: "Restore defaults", run: reset).padding(.leading, -12) }
                        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 18)
                        .overlay(alignment: .leading) { Rectangle().fill(Ec.blue).frame(width: 3) }
                    }.frame(width: 236).scrollBounceBehavior(.basedOnSize).padding(.top, 12)
                } else { content() }
            }
        }
    }
}

struct EcMenuStyle: ButtonStyle {
    let first: Bool, u: CGFloat
    func makeBody(configuration c: Configuration) -> some View {
        c.label.padding(.leading, 26 * u).padding(.trailing, 14 * u).padding(.vertical, 6 * u).frame(width: 284 * u, alignment: .leading)
            .background { if first || c.isPressed { ZStack { EcPara().fill(Ec.sel.opacity(c.isPressed ? 1 : 0.75)); EcPara(edge: 6).fill(Ec.light) } } }.contentShape(Rectangle())
    }
}

func ecChip(_ a: String, _ b: String, _ c: Color, _ u: CGFloat) -> some View {
    VStack(alignment: .leading, spacing: 0) { Text(a).font(Ec.text(13 * u)).foregroundStyle(Ec.dim); Text(b).font(Ec.label(18 * u)).foregroundStyle(Ec.white) }.lineLimit(1).fixedSize()
        .padding(.leading, 11).overlay(alignment: .leading) { Rectangle().fill(c).frame(width: 3) }.accessibilityElement(children: .combine)
}
