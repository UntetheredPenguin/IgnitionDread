// On-screen Switch controls over the picture: the same layout as the Android client (in units of the view's height), multi-touch, each finger holds the control it went down on.
import UIKit

final class TouchControlsView: UIView {
    var onChange: ((PadState) -> Void)?
    var opacity: CGFloat = 0.45 { didSet { setNeedsDisplay() } }

    private enum Kind { case button, stick, dpad }
    private final class Control {
        let kind: Kind; let bit: UInt64; let label: String; let right: Bool
        var center = CGPoint.zero, r: CGFloat = 0, rect: CGRect?
        var touch: UITouch?, dx: CGFloat = 0, dy: CGFloat = 0, dpad: UInt64 = 0
        init(_ k: Kind, _ b: UInt64, _ l: String, right: Bool = false) { kind = k; bit = b; label = l; self.right = right }
        func hit(_ p: CGPoint, _ slack: CGFloat) -> Bool {
            if let rect { return rect.insetBy(dx: -slack, dy: -slack).contains(p) }
            return hypot(p.x - center.x, p.y - center.y) <= r + slack
        }
    }
    private let controls: [Control] = [
        Control(.stick, 0, ""), Control(.stick, 0, "", right: true), Control(.dpad, 0, ""),
        Control(.button, PadState.A, "A"), Control(.button, PadState.B, "B"), Control(.button, PadState.X, "X"), Control(.button, PadState.Y, "Y"),
        Control(.button, PadState.L, "L"), Control(.button, PadState.ZL, "ZL"), Control(.button, PadState.R, "R"), Control(.button, PadState.ZR, "ZR"),
        Control(.button, PadState.MINUS, "−"), Control(.button, PadState.PLUS, "+"), Control(.button, PadState.LS, "L3"), Control(.button, PadState.RS, "R3"),
    ]
    private let haptic = UIImpactFeedbackGenerator(style: .light)

    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true; isOpaque = false; backgroundColor = .clear; contentMode = .redraw }
    required init?(coder: NSCoder) { fatalError() }

    /// Everything hugs the screen's edges and the middle stays clear (units of the view's height u, margin m, plus the notch's safe area): ZL over L and R over ZR in the top
    /// corners with - / + beside them; the left stick in the bottom-left corner with the d-pad beside it and L3 above; A/B/X/Y in the bottom-right corner with room between
    /// them, the right stick beside them along the bottom and R3 above.
    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, h = bounds.height, u = h, m = 0.035 * u
        let L = m + safeAreaInsets.left, R = w - m - safeAreaInsets.right, B = h - m
        let face = 0.068 * u, step = 0.15 * u
        let dcx = R - step - face, dcy = B - step - face
        for c in controls {
            c.rect = nil
            switch c.label {
            case "A": c.center = CGPoint(x: dcx + step, y: dcy); c.r = face
            case "B": c.center = CGPoint(x: dcx, y: dcy + step); c.r = face
            case "X": c.center = CGPoint(x: dcx, y: dcy - step); c.r = face
            case "Y": c.center = CGPoint(x: dcx - step, y: dcy); c.r = face
            case "ZL": c.rect = CGRect(x: L, y: m, width: 0.30 * u, height: 0.10 * u)
            case "L": c.rect = CGRect(x: L, y: m + 0.13 * u, width: 0.30 * u, height: 0.10 * u)
            case "ZR": c.rect = CGRect(x: R - 0.30 * u, y: m, width: 0.30 * u, height: 0.10 * u)
            case "R": c.rect = CGRect(x: R - 0.30 * u, y: m + 0.13 * u, width: 0.30 * u, height: 0.10 * u)
            case "−": c.r = 0.05 * u; c.center = CGPoint(x: L + 0.34 * u + c.r, y: m + 0.05 * u)
            case "+": c.r = 0.05 * u; c.center = CGPoint(x: R - 0.34 * u - c.r, y: m + 0.05 * u)
            case "L3": c.r = 0.045 * u; c.center = CGPoint(x: L + 0.17 * u, y: B - 0.38 * u - c.r)
            case "R3": c.r = 0.045 * u; c.center = CGPoint(x: dcx, y: dcy - step - face - 0.04 * u - c.r)
            default:
                switch (c.kind, c.right) {
                case (.stick, false): c.r = 0.17 * u; c.center = CGPoint(x: L + c.r, y: B - c.r)
                case (.stick, true): c.r = 0.12 * u; c.center = CGPoint(x: dcx - step - face - 0.05 * u - c.r, y: B - c.r)
                default: c.r = 0.12 * u; c.center = CGPoint(x: L + 0.39 * u + c.r, y: B - c.r)
                }
            }
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let g = UIGraphicsGetCurrentContext() else { return }
        let a = opacity
        let font = UIFont.boldSystemFont(ofSize: bounds.height * 0.05)
        func label(_ s: String, _ p: CGPoint, dark: Bool) {
            let at: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: (dark ? UIColor.black : UIColor.white).withAlphaComponent(min(1, a + 0.25))]
            let sz = (s as NSString).size(withAttributes: at)
            (s as NSString).draw(at: CGPoint(x: p.x - sz.width / 2, y: p.y - sz.height / 2), withAttributes: at)
        }
        g.setLineWidth(max(1.5, bounds.height * 0.005))
        g.setStrokeColor(UIColor.white.withAlphaComponent(a).cgColor)
        for c in controls {
            let down = c.touch != nil
            let fill = down ? UIColor.white.withAlphaComponent(a * 0.9) : UIColor(white: 0.12, alpha: a * 0.6)
            if let r = c.rect {
                let p = UIBezierPath(roundedRect: r, cornerRadius: r.height / 2)
                fill.setFill(); p.fill(); p.stroke()
                label(c.label, CGPoint(x: r.midX, y: r.midY), dark: down)
            } else if c.kind == .stick {
                UIColor(white: 0.12, alpha: a * 0.5).setFill()
                let base = UIBezierPath(ovalIn: CGRect(x: c.center.x - c.r, y: c.center.y - c.r, width: c.r * 2, height: c.r * 2)); base.fill(); base.stroke()
                UIColor.white.withAlphaComponent(a * (down ? 1 : 0.7)).setFill()
                let k = c.r * 0.42, kc = CGPoint(x: c.center.x + c.dx * c.r * 0.6, y: c.center.y - c.dy * c.r * 0.6)
                UIBezierPath(ovalIn: CGRect(x: kc.x - k, y: kc.y - k, width: k * 2, height: k * 2)).fill()
            } else if c.kind == .dpad {
                let s = c.r * 0.36
                for (bit, dx, dy) in [(PadState.UP, 0.0, -0.62), (PadState.DOWN, 0.0, 0.62), (PadState.LEFT, -0.62, 0.0), (PadState.RIGHT, 0.62, 0.0)] {
                    let on = c.dpad & bit != 0
                    (on ? UIColor.white.withAlphaComponent(a * 0.9) : UIColor(white: 0.12, alpha: a * 0.6)).setFill()
                    let p = UIBezierPath(roundedRect: CGRect(x: c.center.x + dx * c.r - s, y: c.center.y + dy * c.r - s, width: s * 2, height: s * 2), cornerRadius: s * 0.3)
                    p.fill(); p.stroke()
                }
            } else {
                let p = UIBezierPath(ovalIn: CGRect(x: c.center.x - c.r, y: c.center.y - c.r, width: c.r * 2, height: c.r * 2))
                fill.setFill(); p.fill(); p.stroke()
                label(c.label, c.center, dark: down)
            }
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            let p = t.location(in: self)
            let c = controls.first { $0.touch == nil && $0.hit(p, 0) } ?? controls.first { $0.touch == nil && $0.hit(p, bounds.height * 0.04) }
            guard let c else { continue }
            c.touch = t; track(c, p)
            if c.kind == .button { haptic.impactOccurred() }
        }
        publish()
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { if let c = controls.first(where: { $0.touch === t }) { track(c, t.location(in: self)) } }
        publish()
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches { if let c = controls.first(where: { $0.touch === t }) { c.touch = nil; c.dx = 0; c.dy = 0; c.dpad = 0 } }
        publish()
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchesEnded(touches, with: event) }

    private func track(_ c: Control, _ p: CGPoint) {
        switch c.kind {
        case .stick:
            var dx = (p.x - c.center.x) / c.r, dy = (c.center.y - p.y) / c.r
            let len = hypot(dx, dy); if len > 1 { dx /= len; dy /= len }
            c.dx = dx; c.dy = dy
        case .dpad:
            let dx = p.x - c.center.x, dy = p.y - c.center.y, dead = c.r * 0.2
            var b: UInt64 = 0
            if abs(dx) > dead && abs(dx) > abs(dy) * 0.5 { b |= dx < 0 ? PadState.LEFT : PadState.RIGHT }
            if abs(dy) > dead && abs(dy) > abs(dx) * 0.5 { b |= dy < 0 ? PadState.UP : PadState.DOWN }
            if b != c.dpad && b != 0 { haptic.impactOccurred(intensity: 0.5) }
            c.dpad = b
        case .button: break
        }
    }

    /// The camera stick on the screen (0..1 from its centre): the game ignores the first third of the right stick, so the value starts just past that, rises gently and ends at the speed chosen in the menu (72 %).
    /// The same curve as the game app's (DmGamepad.m). Controllers do not pass here.
    private static func cameraTilt(_ d: Float) -> Float { d <= 0.1 ? 0 : 0.32 + 0.0068 * Float(Prefs.camSpeed) * pow(min((d - 0.1) / 0.9, 1), 1.5) }

    private func publish() {
        var s = PadState()
        for c in controls where c.touch != nil {
            switch c.kind {
            case .button: s.buttons |= c.bit
            case .dpad: s.buttons |= c.dpad
            case .stick:
                if c.right { let d = Float(hypot(c.dx, c.dy)), m = d > 0 ? Self.cameraTilt(d) / d : 0; s.rx = PadState.axis(Float(c.dx) * m); s.ry = PadState.axis(Float(c.dy) * m) } else { s.lx = PadState.axis(Float(c.dx)); s.ly = PadState.axis(Float(c.dy)) }
            }
        }
        onChange?(s)
        setNeedsDisplay()
    }

    func releaseAll() {
        for c in controls { c.touch = nil; c.dx = 0; c.dy = 0; c.dpad = 0 }
        publish()
    }
}
