// The menu during play, in the look of our launchers (24 Dec: as ExoLink for PC): a dark drawer from the left side with slanted rows. Its sign is a thin faint bar at the side, blue, white
// and red, instead of a cog: a tap or a pull to the right opens it. Used by the game's in-game menu (GameMenu.swift gives the rows) and by ExoLink (LiteSettingsMenuView.swift). share/ios has a copy
import UIKit

enum EclipseUI {
    static func hex(_ v: UInt32, _ a: CGFloat = 1) -> UIColor { UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
    static let blue = hex(0x2F86FF), red = hex(0xFF3345), white = hex(0xEEF1FF), head = hex(0x82BDFF), dim = hex(0x9FADD2), row = hex(0x111B3A, 0.8), sel = hex(0x1B2C66), page = hex(0x070B1C, 0.95)
    static func label(_ s: CGFloat) -> UIFont { UIFont(name: "Barlow-ExtraBoldItalic", size: s) ?? .italicSystemFont(ofSize: s) }
    static func semi(_ s: CGFloat) -> UIFont { UIFont(name: "Barlow-SemiBold", size: s) ?? .systemFont(ofSize: s, weight: .semibold) }
    static func text(_ s: CGFloat) -> UIFont { UIFont(name: "Barlow-Regular", size: s) ?? .systemFont(ofSize: s) }
}

/// The thin bar at the left side. Place it with place(in:)
@objc(DmPullBar) final class PullBar: UIControl {
    private let line = CAGradientLayer(); private let open: () -> Void; private var x0: CGFloat = 0, held = false
    @objc init(open: @escaping () -> Void) {
        self.open = open; super.init(frame: .zero)
        line.colors = [EclipseUI.blue.cgColor, EclipseUI.white.cgColor, EclipseUI.red.cgColor]; line.locations = [0.3, 0.5, 0.7]; line.cornerRadius = 1; line.opacity = 0.45
        layer.addSublayer(line); isAccessibilityElement = true; accessibilityLabel = "Menu"; accessibilityTraits = .button; isExclusiveTouch = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityActivate() -> Bool { open(); return true }
    /// A fifth of the height, in the middle (24 Dec), right of a notch; 20 wide: the touch stick's edge lies beside it
    @objc func place(in v: UIView) {
        let inset = v.safeAreaInsets.left, h = v.bounds.height
        frame = CGRect(x: inset > 20 ? inset - 14 : 0, y: h * 0.4, width: 20, height: h * 0.2)
        CATransaction.begin(); CATransaction.setDisableActions(true); line.frame = CGRect(x: 5, y: 0, width: 2, height: bounds.height); CATransaction.commit()
    }
    private func hold(_ on: Bool) { held = on; line.opacity = on ? 1 : 0.45 }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { x0 = t.first?.location(in: self).x ?? 0; hold(true) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) { if held, let x = t.first?.location(in: self).x, x - x0 > 24 { hold(false); open() } }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { if held { hold(false); open() } }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { hold(false) }
}

/// A slanted row: name, one short line under it, the value at the right. Chosen: blue with the bar from blue to red; main: red
final class SlantRow: UIControl {
    let name = UILabel(), note = UILabel(), value = UILabel(); private let main: Bool, shape = CAShapeLayer(), bar = CAGradientLayer(), barMask = CAShapeLayer()
    var chosen = false { didSet { paint() } }
    init(_ t: String, _ small: String = "", _ v: String = "", main: Bool = false) {
        self.main = main; super.init(frame: .zero)
        layer.addSublayer(shape); bar.colors = [EclipseUI.blue.cgColor, EclipseUI.red.cgColor]; bar.mask = barMask; layer.addSublayer(bar)
        name.text = t; name.font = EclipseUI.semi(13); name.textColor = EclipseUI.white; name.numberOfLines = 2; name.adjustsFontSizeToFitWidth = true; name.minimumScaleFactor = 0.8
        note.text = small; note.font = EclipseUI.text(11); note.textColor = main ? EclipseUI.white : EclipseUI.dim; note.numberOfLines = 0; note.isHidden = small.isEmpty
        value.text = v; value.font = EclipseUI.semi(12); value.textColor = EclipseUI.head; value.textAlignment = .right; value.setContentHuggingPriority(.required, for: .horizontal); value.setContentCompressionResistancePriority(.required, for: .horizontal)
        let l = UIStackView(arrangedSubviews: [name, note]); l.axis = .vertical; let s = UIStackView(arrangedSubviews: [l, value]); s.alignment = .center; s.spacing = 8; s.isUserInteractionEnabled = false
        s.translatesAutoresizingMaskIntoConstraints = false; addSubview(s)
        NSLayoutConstraint.activate([s.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15), s.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -13), s.topAnchor.constraint(equalTo: topAnchor, constant: 3), s.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -3), heightAnchor.constraint(greaterThanOrEqualToConstant: 31)])
        isAccessibilityElement = true; accessibilityTraits = .button; accessibilityLabel = [t, v, small].filter { !$0.isEmpty }.joined(separator: ", "); paint()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isHighlighted: Bool { didSet { paint() } }
    override var isEnabled: Bool { didSet { alpha = isEnabled ? 1 : 0.5 } }
    private func paint() { let on = chosen || isHighlighted; CATransaction.begin(); CATransaction.setDisableActions(true); shape.fillColor = (main ? EclipseUI.red : on ? EclipseUI.sel : EclipseUI.row).cgColor; shape.strokeColor = main && on ? UIColor.white.cgColor : nil; shape.lineWidth = 2; bar.isHidden = main || !on; CATransaction.commit() }
    override func layoutSubviews() {
        super.layoutSubviews(); let w = bounds.width, h = bounds.height, s = h * 0.21
        func para(_ r: CGFloat) -> CGPath { let p = CGMutablePath(); p.addLines(between: [CGPoint(x: s, y: 0), CGPoint(x: r, y: 0), CGPoint(x: r - s, y: h), CGPoint(x: 0, y: h)]); p.closeSubpath(); return p }
        CATransaction.begin(); CATransaction.setDisableActions(true); shape.path = para(w); bar.frame = CGRect(x: 0, y: 0, width: s + 6, height: h); barMask.path = para(s + 6); CATransaction.commit()
    }
}

/// The drawer: compact, as high as its rows, beside the notch (not under it). rows are put into list; a tap beside it closes it
final class EclipseDrawer: UIView {
    let list = UIStackView(), scroll = UIScrollView(), panel = UIView(), heading = UILabel(); var closed: (() -> Void)?
    init(title: String) {
        super.init(frame: .zero)
        panel.backgroundColor = EclipseUI.page; heading.text = title.uppercased(); heading.font = EclipseUI.label(16); heading.textColor = EclipseUI.head
        list.axis = .vertical; list.spacing = 9; list.addArrangedSubview(heading); list.setCustomSpacing(9, after: heading)
        for v in [panel, scroll, list] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(panel); panel.addSubview(scroll); scroll.addSubview(list); scroll.showsVerticalScrollIndicator = false; scroll.contentInsetAdjustmentBehavior = .never
        let c = scroll.contentLayoutGuide, w = list.widthAnchor.constraint(equalToConstant: 204); w.priority = .defaultHigh
        let fit = panel.heightAnchor.constraint(equalTo: list.heightAnchor, constant: 22); fit.priority = .defaultLow; heading.setContentCompressionResistancePriority(.required, for: .vertical)   // as high as its rows; taller than the screen: it scrolls
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: -6), panel.centerYAnchor.constraint(equalTo: centerYAnchor), panel.heightAnchor.constraint(lessThanOrEqualTo: heightAnchor), fit, panel.trailingAnchor.constraint(equalTo: list.trailingAnchor, constant: 8), panel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -40),
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 8), scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor), scroll.topAnchor.constraint(equalTo: panel.topAnchor), scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: c.leadingAnchor), list.trailingAnchor.constraint(equalTo: c.trailingAnchor), list.topAnchor.constraint(equalTo: c.topAnchor, constant: 10), list.bottomAnchor.constraint(equalTo: c.bottomAnchor, constant: -12), w])
    }
    required init?(coder: NSCoder) { fatalError() }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) { if let p = t.first?.location(in: self), !panel.frame.contains(p) { closed?() } }
    func slideIn() { layoutIfNeeded(); scroll.contentOffset = .zero; panel.transform = CGAffineTransform(translationX: -panel.frame.maxX, y: 0); UIView.animate(withDuration: 0.16, delay: 0, options: .curveEaseOut) { self.panel.transform = .identity } }
    func clear() { for v in list.arrangedSubviews where v !== heading { v.removeFromSuperview() } }
}
