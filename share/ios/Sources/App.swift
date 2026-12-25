// Orbitals Share for iPhone / iPad (standalone): the same lite client as the native app's Lite mode tab (LiteMode.swift and the Lite*.swift files, kept identical
// to lab/nxnative/dm/ios/Sources); this file only starts it.
import UIKit
import Network
import GameController
import AVFoundation
import CoreText

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool { AppLog.start(); LiteLinkNative.install(); for u in Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? [] { CTFontManagerRegisterFontsForURL(u as CFURL, .process, nil) }; return true }
    func application(_ application: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let c = UISceneConfiguration(name: "Default", sessionRole: s.role); c.delegateClass = SceneDelegate.self; return c
    }
}

/// The app's messages go to a file, so that a report can show them: this start's and the one before
enum AppLog {
    static let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    static let now = dir.appendingPathComponent("log.txt"), before = dir.appendingPathComponent("log.prev.txt")
    static func start() {
        try? FileManager.default.removeItem(at: before); try? FileManager.default.moveItem(at: now, to: before)
        if isatty(2) == 0 && ProcessInfo.processInfo.environment["EXO_CONSOLE"] == nil { freopen(now.path, "w", stderr); setvbuf(stderr, nil, _IOLBF, 0) }
    }
}

/// Generate a bug report: the last messages without names, addresses and codes. The player reads the text and shares it; nothing is sent by itself
final class ReportViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad(); title = "Generate a bug report"; view.backgroundColor = .systemBackground
        var sys = utsname(); uname(&sys)
        let model = withUnsafeBytes(of: &sys.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }, v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        func read(_ u: URL) -> String { String(((try? String(contentsOf: u, encoding: .utf8)) ?? "(nothing)").suffix(60_000)) }
        let t = ReportMask.mask("PROBLEM REPORT (ExoLink for iPhone)\n\nWhat happened: (please describe it in your message)\n\nVersion \(v), \(model), \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)\n\nThis start:\n\(read(AppLog.now))\n\nThe start before:\n\(read(AppLog.before))\n")
        let info = UILabel(); info.numberOfLines = 0; info.textColor = .secondaryLabel; info.font = .preferredFont(forTextStyle: .subheadline)
        info.text = "Names, addresses and codes have been removed. Please read the text before you share it. Nothing is sent automatically."
        let box = UITextView(); box.text = t; box.isEditable = false; box.font = .monospacedSystemFont(ofSize: 12, weight: .regular); box.backgroundColor = .secondarySystemBackground
        let s = UIStackView(arrangedSubviews: [info, box]); s.axis = .vertical; s.spacing = 10; s.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(s)
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([s.topAnchor.constraint(equalTo: g.topAnchor, constant: 8), s.bottomAnchor.constraint(equalTo: g.bottomAnchor, constant: -8), s.leadingAnchor.constraint(equalTo: g.leadingAnchor, constant: 16), s.trailingAnchor.constraint(equalTo: g.trailingAnchor, constant: -16)])
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Share or save", primaryAction: UIAction { [weak self] _ in
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("problem-report.txt"); guard let self, (try? t.write(to: u, atomically: true, encoding: .utf8)) != nil else { return }
            let a = UIActivityViewController(activityItems: [u], applicationActivities: nil); a.popoverPresentationController?.barButtonItem = self.navigationItem.rightBarButtonItem; self.present(a, animated: true)
        })
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        let nav = UINavigationController(rootViewController: LiteLauncherViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.overrideUserInterfaceStyle = .dark
        nav.viewControllers[0].navigationItem.rightBarButtonItem = UIBarButtonItem(title: "Generate a bug report", primaryAction: UIAction { [weak nav] _ in nav?.pushViewController(ReportViewController(), animated: true) })
        let up = UIBarButtonItem(title: "Check for updates", primaryAction: UIAction { [weak nav] _ in
            Task { @MainActor in   // asked only when this is pressed; Apple does not let the app replace itself, so it opens the release page
                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"; var title = "Check for updates", text = "You have the latest version, \(v).", open = false
                switch await UpdateCheck.ask(current: v) { case .newest: break; case .newer(let i): title = "Version \(i.version) is available"; open = true
                    text = "Make ExoLink again with the new ExoLink Builder, then sign and install it with the same Apple ID. Your settings and friends are kept."
                    case .failed(let t): text = t }
                let a = UIAlertController(title: title, message: text, preferredStyle: .alert)
                if open { a.addAction(UIAlertAction(title: "Open the release page", style: .default) { _ in UIApplication.shared.open(UpdateCheck.page) }) }
                a.addAction(UIAlertAction(title: open ? "Later" : "OK", style: .cancel)); nav?.present(a, animated: true)
            } })
        nav.viewControllers[0].navigationItem.rightBarButtonItems = [nav.viewControllers[0].navigationItem.rightBarButtonItem!, up]
        w.rootViewController = nav; w.makeKeyAndVisible(); window = w
        DispatchQueue.main.async { _ = liteAutoStart(nav) }   // (tests: DM_LITE_AUTO)
        if ProcessInfo.processInfo.environment["EXO_REPORT_PAGE"] != nil { nav.pushViewController(ReportViewController(), animated: false) }   // (tests)
    }
}

