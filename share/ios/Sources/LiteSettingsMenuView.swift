// The menu over the stream (Select + Start on a controller, or the bar at the left side): player 2's field of view, live, and leaving the game.
// Works with a controller alone (StreamViewController sends it up / down / left / right / confirm / back) or by touch. Same as share/android SettingsMenu.java.
import UIKit

protocol SettingsMenuHost: AnyObject {
    func fovStep(_ dir: Int)   // -1 narrower, +1 wider
    func fovDefault()
    func closeMenu()
    func leaveGame()
    func camStep(_ dir: Int)     // the camera stick on the screen: its speed
    func touchStep(_ dir: Int)   // on-screen controls: Auto / On / Off
    func hudToggle()
    func nintendoToggle()
}

final class SettingsMenuView: UIView {
    enum Nav { case up, down, left, right, ok, back }
    private static let rResume = 0, rFov = 1, rDefault = 2, rTouch = 3, rCam = 4, rButtons = 5, rHud = 6, rLeave = 7, rQuit = 8
    static var standalone = false   // the ExoLink app itself: its menu can also quit it (in the game app: Leave the game)
    static func quitApp() { UIApplication.shared.perform(#selector(URLSessionTask.suspend)); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { exit(0) } }   // to the home screen first, then ended

    weak var host: SettingsMenuHost?
    private var rows: [SlantRow] = []
    private var sel = 0
    private let drawer = EclipseDrawer(title: "ExoLink")

    override init(frame: CGRect) {
        super.init(frame: frame)
        drawer.frame = bounds; drawer.autoresizingMask = [.flexibleWidth, .flexibleHeight]; addSubview(drawer); drawer.closed = { [weak self] in self?.host?.closeMenu() }
        for (i, t) in ([("Resume", ""), ("Field of view", ""), ("Reset field of view", ""), ("On-screen controls", ""), ("Camera stick speed", ""), ("Controller layout", ""), ("Speed line", ""), ("Leave the game", "")] + (SettingsMenuView.standalone ? [("Quit ExoLink", "")] : [])).enumerated() {
            let r = SlantRow(t.0, t.1, "", main: i == SettingsMenuView.rResume); r.tag = i
            r.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))); drawer.list.addArrangedSubview(r); rows.append(r)
        }
        let hint = UILabel(); hint.numberOfLines = 0; hint.font = EclipseUI.text(11); hint.textColor = EclipseUI.dim; hint.text = "Select + Start: open or close"; drawer.list.addArrangedSubview(hint)
        highlight()
    }
    func slideIn() { drawer.slideIn() }
    required init?(coder: NSCoder) { fatalError() }

    func reset() { sel = SettingsMenuView.rResume; drawer.scroll.contentOffset = .zero; highlight() }

    func setFov(_ line: String, _ more: String) {
        rows[SettingsMenuView.rFov].value.text = "‹  \(line)  ›"
    }

    func setToggles(touch: String, cam: Int, hud: Bool, layout: String) {
        rows[SettingsMenuView.rCam].value.text = "‹  \(cam) %  ›"
        rows[SettingsMenuView.rTouch].value.text = "‹  \(touch)  ›"
        rows[SettingsMenuView.rButtons].value.text = layout
        rows[SettingsMenuView.rHud].value.text = hud ? "On" : "Off"
    }

    private func highlight() {
        for (i, r) in rows.enumerated() { r.chosen = i == sel }
        let r = rows[sel]; if r.bounds.height > 0 { drawer.scroll.scrollRectToVisible(r.convert(r.bounds, to: drawer.scroll), animated: false) }   // the chosen row in sight
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {   // the field of view row: its left half narrower, its right half wider
        guard let v = g.view else { return }
        sel = v.tag; highlight()
        if v.tag == SettingsMenuView.rFov { host?.fovStep(g.location(in: v).x < v.bounds.width / 2 ? -1 : 1) }
        else if v.tag == SettingsMenuView.rTouch { host?.touchStep(g.location(in: v).x < v.bounds.width / 2 ? -1 : 1) }
        else if v.tag == SettingsMenuView.rCam { host?.camStep(g.location(in: v).x < v.bounds.width / 2 ? -1 : 1) } else { activate(v.tag, .ok) }
    }

    /// A controller's press while the menu is open.
    func nav(_ what: Nav) {
        switch what {
        case .up: sel = (sel + rows.count - 1) % rows.count; highlight()
        case .down: sel = (sel + 1) % rows.count; highlight()
        case .back: host?.closeMenu()
        default: activate(sel, what)
        }
    }

    private func activate(_ row: Int, _ what: Nav) {   // left / right change the field of view; A presses the other rows
        if row == SettingsMenuView.rFov {
            if what == .left { host?.fovStep(-1) } else if what == .right { host?.fovStep(1) }
            return
        }
        if row == SettingsMenuView.rTouch { host?.touchStep(what == .left ? -1 : 1); return }
        if row == SettingsMenuView.rCam { host?.camStep(what == .left ? -1 : 1); return }
        if row == SettingsMenuView.rButtons { host?.nintendoToggle(); return }
        if row == SettingsMenuView.rHud { host?.hudToggle(); return }
        guard what == .ok else { return }
        switch row {
        case SettingsMenuView.rDefault: host?.fovDefault()
        case SettingsMenuView.rResume: host?.closeMenu()
        case SettingsMenuView.rQuit: host?.leaveGame(); SettingsMenuView.quitApp()
        default: host?.leaveGame()
        }
    }
}
