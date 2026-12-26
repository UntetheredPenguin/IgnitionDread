// Lite mode (the native app's second tab): the lite client from share/ios (App.swift) without loading the game: find a Mac running Orbitals, play player 1 (gamepad + second screen) or player 2.
import UIKit
import Network
import GameController
import AVFoundation

import CoreHaptics
import Darwin
import Security

// MARK: - Launcher

final class LiteLauncherViewController: UIViewController, UITextFieldDelegate {
    private var browser: NWBrowser?
    private var found: [(name: String, endpoint: NWEndpoint, online: Bool)] = []   // online: TXT online=1, a game in an online session (green)
    private var udpFound: [String: (name: String, host: String, port: UInt16, online: Bool, seen: TimeInterval)] = [:]
    private var udpFd: Int32 = -1
    private var udpRunning = false
    var inLauncher = false   // inside the native launcher's page, which draws the background and the title
    static let blue = UIColor(red: 0.18, green: 0.53, blue: 1, alpha: 1)
    /// The look of the launchers: square corners
    private func square(_ v: UIView) {
        if let b = v as? UIButton, var c = b.configuration { c.cornerStyle = .fixed; c.background.cornerRadius = 0; b.configuration = c }
        v.subviews.forEach(square)
    }
    private let hostStack = UIStackView(), searching = UILabel(), address = UITextField()
    private var squared = false
    private let cols = UIStackView()   // two columns, or one under the other when narrow (the native launcher's Lite mode pane)

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if !squared { squared = true; square(view) }
        let narrow = view.bounds.width < 700
        if (cols.axis == .vertical) != narrow { cols.axis = narrow ? .vertical : .horizontal; cols.distribution = narrow ? .fill : .fillEqually; cols.alignment = narrow ? .fill : .top }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = Bundle.main.bundleIdentifier?.hasSuffix(".native") == true ? "Second screen" : "Orbitals ExoLink"
        view.backgroundColor = inLauncher ? .clear : UIColor(red: 0.027, green: 0.043, blue: 0.11, alpha: 1); view.tintColor = Self.blue
        let scroll = UIScrollView(); scroll.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(scroll)
        cols.axis = .horizontal; cols.spacing = 32; cols.alignment = .top; cols.distribution = .fillEqually
        cols.translatesAutoresizingMaskIntoConstraints = false; scroll.addSubview(cols)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16), scroll.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            cols.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), cols.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            cols.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8), cols.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
            cols.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        if let y = getenv("DM_LITE_SCROLL").flatMap({ Double(String(cString: $0)) }) { DispatchQueue.main.asyncAfter(deadline: .now() + 3) { scroll.setContentOffset(CGPoint(x: 0, y: y), animated: false) } }   // tests: photograph the lower part

        let left = UIStackView(); left.axis = .vertical; left.spacing = 10
        left.addArrangedSubview(text("Join a game running on another device in your home, using this device as a screen and controller. A green entry is an online game, in which you take control of that device's own player.", 15))
        searching.text = "Looking for games on this Wi-Fi network…"; searching.textColor = .secondaryLabel; left.addArrangedSubview(searching)
        hostStack.axis = .vertical; hostStack.spacing = 8; left.addArrangedSubview(hostStack)
        left.addArrangedSubview(text("Not listed? Enter its address:", 15))
        address.placeholder = "192.168.1.20"; address.text = Prefs.lastHost; address.borderStyle = .roundedRect
        address.keyboardType = .URL; address.autocapitalizationType = .none; address.autocorrectionType = .no; address.returnKeyType = .go; address.delegate = self
        let go = UIButton(configuration: .filled()); go.setTitle("Connect", for: .normal); go.addAction(UIAction { [weak self] _ in self?.connectTyped() }, for: .touchUpInside)
        go.setContentHuggingPriority(.required, for: .horizontal); go.setContentCompressionResistancePriority(.required, for: .horizontal)   // the buttons keep their size; the fields take the rest
        let row = UIStackView(arrangedSubviews: [address, go]); row.spacing = 8; left.addArrangedSubview(row)
        if LiteLink.available { addOnline(left) }
        cols.addArrangedSubview(left)

        let right = UIStackView(); right.axis = .vertical; right.spacing = 10
        right.addArrangedSubview(text("Controls", 20, bold: true))
        right.addArrangedSubview(text("On-screen controls", 15))
        let seg = UISegmentedControl(items: ["Auto", "On", "Off"])
        seg.selectedSegmentIndex = ["auto", "on", "off"].firstIndex(of: Prefs.touchMode) ?? 0
        seg.addAction(UIAction { _ in Prefs.touchMode = ["auto", "on", "off"][seg.selectedSegmentIndex] }, for: .valueChanged)
        right.addArrangedSubview(seg)
        right.addArrangedSubview(text("Auto hides them while you use a controller. Touch the screen to bring them back.", 12, secondary: true))
        right.addArrangedSubview(text("Opacity", 15))
        let op = UISlider(); op.minimumValue = 0.1; op.maximumValue = 1; op.value = Float(Prefs.opacity)
        op.addAction(UIAction { _ in Prefs.opacity = Double(op.value) }, for: .valueChanged)
        right.addArrangedSubview(op)
        let nin = UISwitch(); nin.isOn = Prefs.nintendoLayout
        nin.addAction(UIAction { _ in Prefs.nintendoLayout = nin.isOn }, for: .valueChanged)
        let ninRow = UIStackView(arrangedSubviews: [text("Swap A/B and X/Y (Nintendo ↔ Xbox)", 15), nin]); ninRow.spacing = 8
        right.addArrangedSubview(ninRow)
        right.addArrangedSubview(text("When off, buttons are matched by position, as on an Xbox-style controller.", 12, secondary: true))
        let fovVal = text("", 15)
        func refreshFovLabel() { fovVal.text = Prefs.fov.map { String(format: "%.1f", $0) } ?? "Host's default" }
        refreshFovLabel()
        let fovDec = UIButton(configuration: .gray()); fovDec.setTitle("−", for: .normal)
        let fovInc = UIButton(configuration: .gray()); fovInc.setTitle("+", for: .normal)
        let fovDef = UIButton(configuration: .gray()); fovDef.setTitle("Default", for: .normal)
        fovDec.addAction(UIAction { _ in let cur = Prefs.fov ?? 1.0; Prefs.fov = max(-0.6, (((cur - 0.1) * 10).rounded() / 10)); refreshFovLabel() }, for: .touchUpInside)
        fovInc.addAction(UIAction { _ in let cur = Prefs.fov ?? 1.0; Prefs.fov = min(3.0, (((cur + 0.1) * 10).rounded() / 10)); refreshFovLabel() }, for: .touchUpInside)
        fovDef.addAction(UIAction { _ in Prefs.fov = nil; refreshFovLabel() }, for: .touchUpInside)
        let fovRow = UIStackView(arrangedSubviews: [fovVal, fovDec, fovInc, fovDef]); fovRow.spacing = 6; for b in [fovDec, fovInc, fovDef] { b.setContentCompressionResistancePriority(.required, for: .horizontal); b.setContentHuggingPriority(.required, for: .horizontal) }   // the label on its own line above: in one row everything was squashed
        right.addArrangedSubview(text("Field of view (higher values show more)", 15))
        right.addArrangedSubview(fovRow)
        let hud = UISwitch(); hud.isOn = Prefs.hud
        hud.addAction(UIAction { _ in Prefs.hud = hud.isOn }, for: .valueChanged)
        let hudRow = UIStackView(arrangedSubviews: [text("Show frame rate, delay and player", 15), hud]); hudRow.spacing = 8
        right.addArrangedSubview(hudRow)
        right.addArrangedSubview(text("During play, tap the thin bar on the left or press Select + Start to open the menu, where you can also leave the game.", 12, secondary: true))
        cols.addArrangedSubview(right)
    }

    // MARK: online (room code, friends, Quick Match; the native app only: LiteLinkNative.swift)
    private let friendStack = UIStackView(), roomField = UITextField(), nameField = UITextField(), codeField = UITextField()
    private var chapter = UserDefaults.standard.string(forKey: "chapter") ?? "SettlementInterior"
    private static var chapters: [(String, String)] { all + (UserDefaults.standard.bool(forKey: "bonus") ? [("HangOut", "???")] : []) }   // (25 Dec) once this player has seen the credits with somebody (INFO "done")
    private static let all = [("any", "Any chapter"), ("SettlementInterior", "Chapter 1: The Settlement"), ("FirstArrival", "Chapter 2: Asteroid Fields"), ("MusicHulk", "Chapter 3: Deep Matter Caves, rhythm"),
        ("ColourHulk", "Chapter 4: Deep Matter Caves, lasers"), ("GravityHulk", "Chapter 5: Deep Matter Caves, core"), ("PumpHulk", "Chapter 6: Frozen Depths"), ("CargoShip", "Chapter 7: The Drone Carrier"),
        ("ShipGraveyard", "Chapter 8: The Ship Graveyard"), ("FactoryTrench", "Chapter 9: The Forge"), ("SecretGardens", "Chapter 10: Secret Gardens"), ("TogenBossFight", "Chapter 11: One Mind Machine")]   // as the Android lite

    private func addOnline(_ left: UIStackView) {
        left.setCustomSpacing(20, after: left.arrangedSubviews.last!)
        left.addArrangedSubview(text("Over the internet", 20, bold: true))
        left.addArrangedSubview(text("The other player shares their game with you. In their launcher, under Play Online, they switch on \"Share my picture online\" and give you the four words of the room code.", 12, secondary: true))
        func field(_ f: UITextField, _ hint: String) { f.placeholder = hint; f.borderStyle = .roundedRect; f.autocapitalizationType = .none; f.autocorrectionType = .no; f.delegate = self }
        field(roomField, "room code: four words"); roomField.text = UserDefaults.standard.string(forKey: "room")
        let join = UIButton(configuration: .filled()); join.setTitle("Join", for: .normal)
        join.addAction(UIAction { [weak self] _ in self?.joinRoom() }, for: .touchUpInside)
        join.setContentHuggingPriority(.required, for: .horizontal); join.setContentCompressionResistancePriority(.required, for: .horizontal)
        let r1 = UIStackView(arrangedSubviews: [roomField, join]); r1.spacing = 8; left.addArrangedSubview(r1)
        left.addArrangedSubview(text("Friends", 15, bold: true))
        friendStack.axis = .vertical; friendStack.spacing = 6; left.addArrangedSubview(friendStack); renderFriends()
        field(nameField, "name"); field(codeField, "friend code: XXXX-XXXX-XXXX-XXXX"); codeField.autocapitalizationType = .allCharacters
        let add = UIButton(configuration: .tinted()); add.setTitle("Add friend", for: .normal)
        add.addAction(UIAction { [weak self] _ in self?.addFriend() }, for: .touchUpInside)
        add.setContentHuggingPriority(.required, for: .horizontal); add.setContentCompressionResistancePriority(.required, for: .horizontal)
        let r2 = UIStackView(arrangedSubviews: [nameField, codeField, add]); r2.spacing = 8; nameField.widthAnchor.constraint(equalTo: codeField.widthAnchor, multiplier: 0.5).isActive = true
        left.addArrangedSubview(r2)
        let mine = LiteLink.friendCode?(LiteLink.identityKey()) ?? "(unavailable)"
        let my = text("Your friend code: \(mine)  (add each other's codes)", 12, secondary: true); left.addArrangedSubview(my)
        let ch = UIButton(configuration: .gray())
        func chTitle() -> String { Self.chapters.first { $0.0 == chapter }?.1 ?? "Any chapter" }
        ch.setTitle(chTitle(), for: .normal); ch.showsMenuAsPrimaryAction = true
        ch.menu = UIMenu(children: Self.chapters.map { c in UIAction(title: c.1) { [weak self, weak ch] _ in self?.chapter = c.0; UserDefaults.standard.set(c.0, forKey: "chapter"); ch?.setTitle(c.1, for: .normal) } })
        let quick = UIButton(configuration: .filled()); quick.setTitle("Quick Match", for: .normal)
        quick.addAction(UIAction { [weak self] _ in guard let self else { return }; self.goLink("quick:\(self.chapter)", "Quick Match") }, for: .touchUpInside)
        quick.setContentHuggingPriority(.required, for: .horizontal); quick.setContentCompressionResistancePriority(.required, for: .horizontal)
        let r3 = UIStackView(arrangedSubviews: [ch, quick]); r3.spacing = 8; left.addArrangedSubview(r3)
    }

    private func renderFriends() {
        friendStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let fs = Friends.load()
        if fs.isEmpty { friendStack.addArrangedSubview(text("You have no friends yet. Add one using their friend code.", 12, secondary: true)) }
        for (i, f) in fs.enumerated() {
            let l = text("\(f.name)\n\(f.code)", 13)
            let play = UIButton(configuration: .filled()); play.setTitle("Play", for: .normal)
            play.addAction(UIAction { [weak self] _ in self?.goLink("friend:\(f.code)", f.name) }, for: .touchUpInside)
            let rm = UIButton(configuration: .gray()); rm.setTitle("Remove", for: .normal)
            rm.addAction(UIAction { [weak self] _ in var a = Friends.load(); if i < a.count { a.remove(at: i) }; Friends.save(a); self?.renderFriends() }, for: .touchUpInside)
            let row = UIStackView(arrangedSubviews: [l, play, rm]); row.spacing = 8; row.alignment = .center
            friendStack.addArrangedSubview(row)
        }
    }

    private func addFriend() {
        guard let c = Friends.normalise(codeField.text ?? "") else { codeField.text = ""; codeField.placeholder = "16 characters: XXXX-XXXX-XXXX-XXXX"; return }
        let n = (nameField.text ?? "").trimmingCharacters(in: .whitespaces)
        var a = Friends.load().filter { $0.code != c }; a.append((n.isEmpty ? c : n, c)); Friends.save(a)
        nameField.text = ""; codeField.text = ""; view.endEditing(true); renderFriends()
    }

    private func joinRoom() {
        let c = (roomField.text ?? "").trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
        guard c.split(separator: "-").count >= 4 else { roomField.text = ""; roomField.placeholder = "four words, e.g. kato-mire-subo-lane"; return }
        UserDefaults.standard.set(c, forKey: "room"); goLink(c, c)
    }

    private func goLink(_ code: String, _ name: String) {
        fputs("lite: online \(code)\n", stderr)
        let s = LiteStreamViewController(link: code, name: name); s.modalPresentationStyle = .fullScreen
        present(s, animated: true)
    }

    private func text(_ s: String, _ size: CGFloat, bold: Bool = false, secondary: Bool = false) -> UILabel {
        let l = UILabel(); l.text = s; l.numberOfLines = 0
        l.font = UIFont(name: bold ? "Barlow-ExtraBoldItalic" : "Barlow-Regular", size: size + 1) ?? (bold ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)); l.textColor = secondary ? .secondaryLabel : .label
        return l
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: "_dmshare._tcp", domain: nil), using: NWParameters())
        b.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async {
                self?.found = results.compactMap { r in
                    guard case let .service(name, _, _, _) = r.endpoint else { return nil }
                    var online = false
                    if case let .bonjour(txt) = r.metadata { online = txt["online"] == "1" }
                    return (name, r.endpoint, online)
                }.sorted { $0.name < $1.name }
                self?.render()
            }
        }
        b.stateUpdateHandler = { [weak self] st in
            if case .failed = st { DispatchQueue.main.async { self?.searching.text = "The network search failed. Allow Local Network access in Settings, or connect using an address." } }
        }
        b.start(queue: .main); browser = b
        startUdpDiscovery()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        browser?.cancel(); browser = nil
        stopUdpDiscovery()
    }

    private func startUdpDiscovery() {
        stopUdpDiscovery()
        let fd = Darwin.socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &one, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 0, tv_usec: 350_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        udpFd = fd
        udpRunning = true
        let lastHost = Prefs.lastHost.trimmingCharacters(in: .whitespacesAndNewlines)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var lastProbe: TimeInterval = 0
            var rx = [UInt8](repeating: 0, count: 256)
            while let self, self.udpRunning {
                let now = Date().timeIntervalSince1970
                if now - lastProbe >= 2.5 {
                    lastProbe = now
                    self.sendUdpProbes(fd: fd, lastHost: lastHost)
                    let cutoff = now - 7.5
                    DispatchQueue.main.async { [weak self] in
                        guard let self else { return }
                        let before = self.udpFound.count
                        self.udpFound = self.udpFound.filter { $0.value.seen >= cutoff }
                        if self.udpFound.count != before { self.render() }
                    }
                }
                var sa = sockaddr_in()
                var sl = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &sa) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.recvfrom(fd, &rx, rx.count, 0, $0, &sl)
                    }
                }
                if n >= 10, rx[0] == 0xD5, rx[1] == 0x21 {
                    let nameLen = Int(rx[3])
                    if 10 + nameLen <= n, let name = String(bytes: rx[10..<(10 + nameLen)], encoding: .utf8) {
                        let online = rx[2] != 0
                        let port = (UInt16(rx[8]) << 8) | UInt16(rx[9])
                        var hostBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                        var addr = sa.sin_addr
                        if inet_ntop(AF_INET, &addr, &hostBuf, socklen_t(INET_ADDRSTRLEN)) != nil {
                            let host = String(cString: hostBuf)
                            let key = "\(host):\(port)"
                            let seen = Date().timeIntervalSince1970
                            DispatchQueue.main.async { [weak self] in
                                guard let self else { return }
                                self.udpFound[key] = (name: name, host: host, port: port, online: online, seen: seen)
                                self.render()
                            }
                        }
                    }
                }
            }
        }
    }

    private func sendUdpProbes(fd: Int32, lastHost: String) {
        let r = UInt32.random(in: 1...UInt32.max)
        let probe: [UInt8] = [0xD5, 0x3F, 0, 0, UInt8(r & 0xff), UInt8((r >> 8) & 0xff), UInt8((r >> 16) & 0xff), UInt8((r >> 24) & 0xff)]
        func sendTo(_ ip: UInt32, _ port: UInt16 = 47800) {
            var sa = sockaddr_in()
            sa.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sa.sin_family = sa_family_t(AF_INET)
            sa.sin_port = port.bigEndian
            sa.sin_addr.s_addr = ip.bigEndian
            _ = probe.withUnsafeBytes { buf in
                withUnsafePointer(to: &sa) {
                    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        Darwin.sendto(fd, buf.baseAddress, buf.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
            }
        }
        sendTo(0xFFFF_FFFF)
        var ifap: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifap) == 0, let first = ifap {
            defer { freeifaddrs(first) }
            var cur: UnsafeMutablePointer<ifaddrs>? = first
            while let p = cur {
                cur = p.pointee.ifa_next
                let flags = Int32(p.pointee.ifa_flags)
                guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0,
                      let addr = p.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }
                let ip = UInt32(bigEndian: addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr })
                if let bcast = p.pointee.ifa_dstaddr, bcast.pointee.sa_family == UInt8(AF_INET) {
                    let bip = UInt32(bigEndian: bcast.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr })
                    sendTo(bip)
                }
                if let maskPtr = p.pointee.ifa_netmask, maskPtr.pointee.sa_family == UInt8(AF_INET) {
                    let mask = UInt32(bigEndian: maskPtr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr })
                    if (mask & 0xFFFF_FF00) == 0xFFFF_FF00 {
                        let base = ip & 0xFFFF_FF00
                        let selfHost = ip & 0xFF
                        for i in UInt32(1)...254 where i != selfHost { sendTo(base | i) }
                    }
                }
            }
        }
        if !lastHost.isEmpty {
            var h = lastHost, port: UInt16 = 47800
            if let c = lastHost.lastIndex(of: ":"), lastHost.firstIndex(of: ":") == c, let p = UInt16(lastHost[lastHost.index(after: c)...]) {
                port = p; h = String(lastHost[..<c])
            }
            var addr = in_addr()
            if inet_pton(AF_INET, h, &addr) == 1 { sendTo(UInt32(bigEndian: addr.s_addr), port) }
        }
    }

    private func stopUdpDiscovery() {
        udpRunning = false
        if udpFd >= 0 { Darwin.close(udpFd); udpFd = -1 }
    }

    private func render() {
        hostStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        var items = found
        let seenNames = Set(found.map { $0.name })
        for u in udpFound.values.sorted(by: { $0.name < $1.name }) where !seenNames.contains(u.name) {
            if let host = NWEndpoint.Host(u.host) as NWEndpoint.Host?, let port = NWEndpoint.Port(rawValue: u.port) {
                items.append((name: u.name, endpoint: .hostPort(host: host, port: port), online: u.online))
            }
        }
        searching.text = items.isEmpty ? "Looking for games on this Wi-Fi network…" : "Found:"
        for f in items {
            var c = UIButton.Configuration.filled(); c.title = f.name; c.subtitle = f.online ? "online: play as its main player" : "on this network"
            c.image = UIImage(systemName: "desktopcomputer"); c.imagePadding = 8
            c.baseBackgroundColor = f.online ? UIColor(red: 0.18, green: 0.49, blue: 0.20, alpha: 1) : UIColor(red: 0.106, green: 0.173, blue: 0.4, alpha: 1); c.cornerStyle = .fixed; c.background.cornerRadius = 0; c.background.strokeColor = f.online ? .clear : UIColor(red: 0.227, green: 0.318, blue: 0.612, alpha: 1)
            let b = UIButton(configuration: c); b.contentHorizontalAlignment = .leading
            let ep = f.endpoint, name = f.name, online = f.online
            b.addAction(UIAction { [weak self] _ in if online { self?.go(ep, name, gamepad: true, tvown: true) } else { self?.start(ep, name) } }, for: .touchUpInside)
            hostStack.addArrangedSubview(b)
        }
    }

    func textFieldShouldReturn(_ t: UITextField) -> Bool { if t === address { connectTyped() } else if t === roomField { joinRoom() } else { t.resignFirstResponder() }; return true }

    private func connectTyped() {
        var a = (address.text ?? "").trimmingCharacters(in: .whitespaces)
        guard !a.isEmpty else { return }
        Prefs.lastHost = a
        var port: UInt16 = 47800
        if let c = a.lastIndex(of: ":"), a.firstIndex(of: ":") == c, let p = UInt16(a[a.index(after: c)...]) { port = p; a = String(a[..<c]) }
        start(.hostPort(host: NWEndpoint.Host(a), port: NWEndpoint.Port(rawValue: port)!), a)
    }

    /// Blue (a game on this network): player 1 (this iPhone is its main controller and second screen; the Mac must allow it) or player 2
    private func start(_ ep: NWEndpoint, _ name: String) {
        let a = UIAlertController(title: name, message: "Play as", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Player 1 (main controller and second screen)", style: .default) { [weak self] _ in self?.go(ep, name, gamepad: true, tvown: false) })
        a.addAction(UIAlertAction(title: "Player 2", style: .default) { [weak self] _ in self?.go(ep, name, gamepad: false, tvown: false) })
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(a, animated: true)
    }

    func go(_ ep: NWEndpoint, _ name: String, gamepad: Bool, tvown: Bool) {
        fputs("lite: \(name) gamepad=\(gamepad) tvown=\(tvown)\n", stderr)
        let s = LiteStreamViewController(endpoint: ep, name: name, gamepad: gamepad, tvown: tvown); s.modalPresentationStyle = .fullScreen
        present(s, animated: true)
    }
}

// MARK: - Stream

final class LiteStreamViewController: UIViewController, ShareConnectionDelegate, SettingsMenuHost {
    private let endpoint: NWEndpoint, hostName: String
    private let gamepad: Bool, tvown: Bool   // player 1 as the Mac's main controller (SETTINGS gamepad); tvown: green, the Mac's window keeps its own view
    private let videoLayer1 = AVSampleBufferDisplayLayer(), feeder1 = H264Feeder()   // stream 1: the other player's view
    private var gotKey1 = false, have1 = false
    // The views (24 Dec 2026: one rule for every device): 0 one player whole, 1 one player whole with the other small, 2 split screen. R3 or D-pad right: the next one; L3: swaps the players
    private var viewMode = 0, swapped = false, viewPrev: UInt64 = 0
    private var homeSwap = false, viewChosen = false
    private var mySide = -1   // INFO "side": my half in the game's split screen, 0 left, 1 right
    private let rumble = LiteRumble()
    private var conn: ShareConnection?
    private let videoLayer = AVSampleBufferDisplayLayer()
    private let feeder = H264Feeder()
    private let player = SharePlayer()
    private let touch = TouchControlsView()
    private let status = UILabel()
    private var vw = 1920, vh = 1080
    private var gotKey = false
    private var padState = PadState(), touchState = PadState(), lastSent = PadState(), lastSendAt = Date.distantPast
    private var timer: Timer?
    private var frames = 0, rtt: Double = -1
    private var lastSecond = Date()

    // The settings menu (Select + Start, or the bar at the left side): player 2's field of view, saved on this device and sent on connecting
    private let menu = SettingsMenuView()
    private let backdrop = UIControl()   // a touch outside the menu closes it
    private lazy var gear = PullBar { [weak self] in self?.openMenu() }
    private var menuOpen = false
    private var fovDef = 1.0   // the host's own default: INFO "fov_default", or its value while this device has none saved
    private var fovK = Prefs.fov ?? 1, fovMin = -0.6, fovMax = 3.0   // the host's values once it sends INFO
    private var infoFs = false, infoAcross = 0.0, infoGame = 0.0
    // Select and Start reach the game 150 ms late, so pressing them together opens the menu without the game seeing either: a shorter tap still reaches it, late
    private static let combo = PadState.MINUS | PadState.PLUS, holdS = 0.15
    private var comboDownAt = [0.0, 0.0], comboTapEnd = [0.0, 0.0]
    private var menuKeysHeld: UInt64 = 0   // keys held while the menu opened or closed, kept from the game until released
    private var menuStickX = 0, menuStickY = 0

    private var link: String?   // online GameShare: a room code, "friend:<code>" or "quick:<chapter>" (LiteLink), instead of an address on this network
    init(endpoint: NWEndpoint, name: String, gamepad: Bool = false, tvown: Bool = false) {
        self.endpoint = endpoint; hostName = name; self.gamepad = gamepad; self.tvown = tvown; swapped = gamepad; homeSwap = gamepad; super.init(nibName: nil, bundle: nil)
    }
    convenience init(link: String, name: String) {
        self.init(endpoint: .hostPort(host: "127.0.0.1", port: 9), name: name); self.link = link
    }

    /// The online link: started with the code's settings, then its socket once it is up (as the Android lite's connectLink; 5 minutes at most)
    private func connectLink(_ code: String) {
        var kv = ["DM_LITE=1"], what: String
        if code.hasPrefix("quick:") { let ch = String(code.dropFirst(6)); kv += ["DM_NET_QUICK=1", "DM_NET_BUILD=gameshare|\(ch);lite|\(ch)", "DM_NET_CHAPTER=\(ch)"]; what = "Quick Match: looking for a host…" }
        else if code.hasPrefix("friend:") { kv += ["DM_NET_FRIEND=\(code.dropFirst(7))", "DM_NET_IDFILE=\(LiteLink.identityFile.path)"]; _ = LiteLink.identityKey(); what = "Looking for your friend \(hostName)…" }
        else { kv.append("DM_NET_CODE=\(code)"); what = "Looking for the host with code \(code)…" }
        if let d = LiteLink.dht { kv.append("DM_NET_DHT_BOOT=\(d)") }
        status.text = what
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let start = LiteLink.start, let up = LiteLink.up, let open = LiteLink.open else { return }
            if start(kv) != 0 { fputs("lite: link start returned non-zero\n", stderr) }
            let t0 = Date()
            while !up() { if Date().timeIntervalSince(t0) > 300 || self == nil { DispatchQueue.main.async { self?.shareClosed("no host found") }; return }; Thread.sleep(forTimeInterval: 0.25) }
            let fd = open()
            fputs("lite: link up after \(Int(Date().timeIntervalSince(t0))) s, fd \(fd)\n", stderr)
            DispatchQueue.main.async {
                guard let self else { return }
                if fd < 0 { self.shareClosed("the link did not open"); return }
                let c = ShareConnection(fd: fd); c.delegate = self; self.conn = c; c.start()
            }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        videoLayer.videoGravity = .resizeAspect
        view.layer.addSublayer(videoLayer)
        videoLayer1.videoGravity = .resizeAspect; videoLayer1.isHidden = true
        view.layer.addSublayer(videoLayer1)
        touch.opacity = CGFloat(Prefs.opacity)
        touch.onChange = { [weak self] s in self?.touchState = s; self?.sendPad(force: false) }
        view.addSubview(touch)
        status.textColor = UIColor.white.withAlphaComponent(0.8); status.font = .systemFont(ofSize: 12); status.textAlignment = .center
        status.text = "Connecting to \(hostName)…"; status.numberOfLines = 0
        view.addSubview(status)
        view.addSubview(gear)
        backdrop.backgroundColor = UIColor.black.withAlphaComponent(0.25); backdrop.isHidden = true
        backdrop.addAction(UIAction { [weak self] _ in self?.closeMenu() }, for: .touchDown)
        view.addSubview(backdrop)
        menu.host = self; menu.isHidden = true; menu.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(menu)
        NSLayoutConstraint.activate([menu.leadingAnchor.constraint(equalTo: view.leadingAnchor), menu.trailingAnchor.constraint(equalTo: view.trailingAnchor), menu.topAnchor.constraint(equalTo: view.topAnchor), menu.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        showFov()
        updateTouchVisibility(controllerUsed: GCController.controllers().contains { $0.extendedGamepad != nil })

        NotificationCenter.default.addObserver(self, selector: #selector(controllersChanged), name: .GCControllerDidConnect, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(controllersChanged), name: .GCControllerDidDisconnect, object: nil)
        controllersChanged()

        player.start()
        if let link { connectLink(link) } else { let c = ShareConnection(endpoint: endpoint); c.delegate = self; c.start(); conn = c }
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.tick() }
        UIApplication.shared.isIdleTimerDisabled = true
        if getenv("DM_LITE_MENU") != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.openMenu(); for _ in 0..<max(0, (Int(String(cString: getenv("DM_LITE_MENU")!)) ?? 1) - 1) { self?.menu.nav(.down) } } }   // tests: the gear menu open (DM_LITE_MENU=n: on row n) for a screenshot
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layoutVideo()
        CATransaction.commit()
        touch.frame = view.bounds
        status.frame = CGRect(x: 0, y: view.safeAreaInsets.top + 4, width: view.bounds.width, height: 32)
        gear.place(in: view)
        backdrop.frame = view.bounds
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        returnedToMenu = true; timer?.invalidate(); conn?.close(); player.stop(); rumble.set(0)
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func tick() {
        let now = CACurrentMediaTime()
        if !returnedToMenu {
            if let d = disconnectedAt, now - d >= 3.0 {
                returnedToMenu = true; leaveGame(); return
            }
            if !disconnected && lostAt == nil && hasHello && lastRxMono > 0 && now - lastRxMono >= 3.0 { lost("stream timed out") }
            if lostAt != nil, let a = attemptAt, now - a >= 3 { lost("no answer") }
        }
        sendPad(force: true)
        if Date().timeIntervalSince(lastSecond) >= 1 {
            let fps = frames; frames = 0; lastSecond = Date()
            conn?.ping()
            if gotKey && !Prefs.hud { status.text = "" } else if gotKey { status.text = "\(fps) fps" + (rtt >= 0 ? String(format: " · %.0f ms", rtt) : "") + (gamepad ? " · player 1" : " · player 2") }
        }
    }

    /// The pictures: stream 0 (this player's view) and, once it comes, stream 1 (the other's) by viewMode: one large and the other small in a corner, or side by side
    /// L3, R3 and, in play, D-pad right (controller and touch buttons alike) change this device's view; they do not go to the host
    private func viewKeys(_ b: UInt64) -> UInt64 {
        guard have1 else { viewPrev = 0; return b }
        let now = b & (PadState.RS | PadState.LS | PadState.RIGHT), down = now & ~viewPrev; viewPrev = now
        let play = layoutSplit == true, mask = PadState.RS | PadState.LS | (play ? PadState.RIGHT : 0)
        guard down & mask != 0, layoutSplit != false else { return b & ~mask }   // one full picture (menus, films): the view cannot be changed
        if down & mask & (PadState.RS | PadState.RIGHT) != 0 { viewChosen = true; viewMode = (viewMode + 1) % 3; if viewMode == 0 { swapped = homeSwap } } else if viewMode != 2 { viewChosen = true; swapped.toggle() } else { return b & ~mask }
        layoutVideo(); if hasHello { sendViews() }
        status.text = viewMode == 2 ? "Split screen" : (swapped ? "The other player's view" : "Your view") + (viewMode == 1 ? ", " + (swapped ? "yours" : "the other player") + " small" : "")
        fputs("lite: view \(viewMode)\(swapped ? ", the other player large" : "")\n", stderr)
        return b & ~mask
    }
    private func layoutVideo() {
        let b = view.bounds
        let single = layoutSplit == false   // (23 Dec) the game's own full picture (menus, cutscenes, movies): that picture alone; the chosen view comes back with the two views
        videoLayer1.isHidden = !have1 || single
        guard have1 && !single else { videoLayer.videoGravity = .resizeAspect; videoLayer.isHidden = false; videoLayer.frame = b; return }
        // (24 Dec: one rule for every device) a third of the picture's height, in the bottom corner on the side of the player it shows
        let ph = min(b.height, b.width * 9 / 16), pw = ph * 16 / 9, sh = ph * 0.33, sw = sh * (swapped ? max(b.width / b.height, 16 / 9) : 16 / 9),   // (this device's own view has the screen's shape)
             m = ph * 0.015, mine = mySide >= 0 ? mySide == 0 : gamepad, smallLeft = swapped ? mine : !mine
        let small = CGRect(x: smallLeft ? (b.width - pw) / 2 + m : (b.width + pw) / 2 - sw - m, y: (b.height + ph) / 2 - sh - m, width: sw, height: sh)
        let big = swapped ? videoLayer1 : videoLayer, other = swapped ? videoLayer : videoLayer1
        videoLayer.isHidden = false
        for l in [videoLayer, videoLayer1] { l.videoGravity = viewMode == 2 ? .resizeAspectFill : .resizeAspect; l.masksToBounds = true }   // split screen: each half filled, its sides cut, as in the game
        switch viewMode {
        case 2: let l = CGRect(x: 0, y: 0, width: b.width / 2, height: b.height), r = l.offsetBy(dx: b.width / 2, dy: 0)   // each player on the half the game gives them (INFO "side"; an older host: player 1 left)
            let left = mySide >= 0 ? mySide == 0 : gamepad; videoLayer.frame = left ? l : r; videoLayer1.frame = left ? r : l
        case 1: big.frame = b; other.frame = small; view.layer.insertSublayer(big, below: other)
        default: big.frame = b; other.isHidden = true
        }
    }

    /// VIEW: this iPhone's picture size for each stream (stream 1 only for player 1, the gamepad: the Mac then sends the other player's view too)
    private func sendViews(force: Bool = false) {
        let s = view.window?.screen.scale ?? 3, w = Int(view.bounds.width * s), h = Int(view.bounds.height * s)
        // (25 Dec) the large picture asks for the larger size: the host puts the interface into that one (the other player's after L3). Menus and films: stream 0 alone, whole
        let other = swapped && viewMode != 2 && have1 && layoutSplit != false
        guard force || w != sentViewW || h != sentViewH || other != sentOther else { return }
        sentViewW = w; sentViewH = h; sentOther = other
        conn?.sendView(other ? w / 2 : w, other ? h / 2 : h, stream: 0)
        conn?.sendView(w, h, stream: 1); conn?.requestKeyFrame()   // player 1 or 2: the other player's view as the second picture (dual screen)
    }

    private func updateTouchVisibility(controllerUsed: Bool) {
        switch Prefs.touchMode {
        case "on": touch.isHidden = false
        case "off": touch.isHidden = true
        default: if controllerUsed && !touch.isHidden { touch.releaseAll(); touch.isHidden = true }
        }
        showButtons(!touch.isHidden || (!controllerUsed && buttonsShown))
    }

    /// The bar at the side comes with the on-screen controls; with the controls off, a touch brings them up until the controller is used again.
    private var buttonsShown = false
    private func showButtons(_ on: Bool) {
        buttonsShown = on || disconnected
        gear.isHidden = !buttonsShown
    }
    private var disconnected = false, hasHello = false, returnedToMenu = false
    private var lastRxMono: Double = 0
    private var disconnectedAt: Double?
    private var sentViewW = -1, sentViewH = -1, sentOther = false, layoutSplit: Bool?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {   // auto: a touch brings the hidden controls back
        if Prefs.touchMode == "auto" && touch.isHidden { touch.isHidden = false }
        showButtons(true)
        super.touchesBegan(touches, with: event)
    }

    // MARK: controller
    @objc private func controllersChanged() {
        for c in GCController.controllers() {
            guard let g = c.extendedGamepad else { continue }
            g.valueChangedHandler = { [weak self] gp, _ in self?.read(gp) }
        }
    }

    private func read(_ g: GCExtendedGamepad) {
        var s = PadState()
        let nin = Prefs.nintendoLayout
        func on(_ b: GCControllerButtonInput?, _ bit: UInt64) { if b?.isPressed == true { s.buttons |= bit } }
        on(g.buttonA, nin ? PadState.A : PadState.B); on(g.buttonB, nin ? PadState.B : PadState.A)
        on(g.buttonX, nin ? PadState.X : PadState.Y); on(g.buttonY, nin ? PadState.Y : PadState.X)
        on(g.leftShoulder, PadState.L); on(g.rightShoulder, PadState.R)
        if g.leftTrigger.value > 0.25 { s.buttons |= PadState.ZL }
        if g.rightTrigger.value > 0.25 { s.buttons |= PadState.ZR }
        on(g.buttonMenu, PadState.PLUS); on(g.buttonOptions, PadState.MINUS)
        on(g.leftThumbstickButton, PadState.LS); on(g.rightThumbstickButton, PadState.RS)
        on(g.dpad.left, PadState.LEFT); on(g.dpad.right, PadState.RIGHT); on(g.dpad.up, PadState.UP); on(g.dpad.down, PadState.DOWN)
        s.lx = PadState.axis(g.leftThumbstick.xAxis.value); s.ly = PadState.axis(g.leftThumbstick.yAxis.value)
        s.rx = PadState.axis(g.rightThumbstick.xAxis.value); s.ry = PadState.axis(g.rightThumbstick.yAxis.value)
        DispatchQueue.main.async { self.padChanged(s) }
    }

    /// Tests: DM_LITE_KEYS=R3,L3,RIGHT,... presses one button every 4 s once the two views are there
    private func testKeys() {
        guard let e = ProcessInfo.processInfo.environment["DM_LITE_KEYS"], !e.isEmpty else { return }
        let m: [String: UInt64] = ["R3": PadState.RS, "L3": PadState.LS, "RIGHT": PadState.RIGHT, "UP": PadState.UP, "DOWN": PadState.DOWN]
        for (i, k) in e.split(separator: ",").enumerated() { guard let b = m[String(k)] else { continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + 6 + 4 * Double(i)) { [weak self] in guard let self else { return }; fputs("lite: test key \(k)\n", stderr); var p = self.padState; p.buttons |= b; self.padChanged(p)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { var q = self.padState; q.buttons &= ~b; self.padChanged(q) } } }
    }
    private func padChanged(_ s: PadState) {
        let now = CACurrentMediaTime(), prev = padState.buttons
        let down = s.buttons & ~prev, up = prev & ~s.buttons
        let comboNow = s.buttons & Self.combo == Self.combo && down & Self.combo != 0
        menuKeysHeld &= s.buttons
        padState = s
        if menuOpen {
            if comboNow && menuKeysHeld & Self.combo == 0 { closeMenu(); return }
            if down & PadState.UP != 0 { menu.nav(.up) }
            if down & PadState.DOWN != 0 { menu.nav(.down) }
            if down & PadState.LEFT != 0 { menu.nav(.left) }
            if down & PadState.RIGHT != 0 { menu.nav(.right) }
            if down & PadState.A != 0 { menu.nav(.ok) }
            if down & PadState.B != 0 { menu.nav(.back) }
            // the left stick: one step per push
            func dir(_ v: Int32, _ was: Int) -> Int { v > 19660 ? 1 : v < -19660 ? -1 : abs(v) < 9830 ? 0 : was }
            let ys = dir(s.ly, menuStickY), xs = dir(s.lx, menuStickX)
            if ys != menuStickY { if ys > 0 { menu.nav(.up) } else if ys < 0 { menu.nav(.down) }; menuStickY = ys }
            if xs != menuStickX { if xs < 0 { menu.nav(.left) } else if xs > 0 { menu.nav(.right) }; menuStickX = xs }
            return
        }
        for (i, b) in [PadState.MINUS, PadState.PLUS].enumerated() {
            if down & b != 0 { comboDownAt[i] = now }
            if up & b != 0 && now - comboDownAt[i] < Self.holdS { comboTapEnd[i] = comboDownAt[i] + Self.holdS + 0.1 }   // a quick tap: the game gets it late
        }
        if comboNow { openMenu(); return }
        if !s.idle { updateTouchVisibility(controllerUsed: true) }
        sendPad(force: false)
    }

    /// Select and Start as the game sees them: each from 150 ms after its press (a shorter tap still reaches it then, for 100 ms).
    private func comboView(_ held: UInt64, _ now: Double) -> UInt64 {
        var out = held & ~Self.combo
        for (i, b) in [PadState.MINUS, PadState.PLUS].enumerated() where (held & b != 0 && now - comboDownAt[i] >= Self.holdS) || now < comboTapEnd[i] { out |= b }
        return out
    }

    // MARK: settings menu
    private func openMenu() {
        if menuOpen { return }
        menuOpen = true
        menuKeysHeld = padState.buttons; menuStickX = 0; menuStickY = 0
        touch.releaseAll(); touchState = PadState()
        sendPad(force: false)   // the game sees this player let go of everything
        menu.reset(); showFov(); showToggles()
        backdrop.isHidden = false; menu.isHidden = false; menu.slideIn()
        view.bringSubviewToFront(backdrop); view.bringSubviewToFront(menu)
        conn?.sendSettings("{\"info\":1}")   // fresh INFO on menu open (never polled on periodic PING)
    }

    func closeMenu() {
        if !menuOpen { return }
        menuOpen = false
        menuKeysHeld |= padState.buttons
        backdrop.isHidden = true; menu.isHidden = true
        sendPad(force: false)
    }

    func leaveGame() { dismiss(animated: true) }

    func touchStep(_ dir: Int) {
        let modes = ["auto", "on", "off"], i = modes.firstIndex(of: Prefs.touchMode) ?? 0
        Prefs.touchMode = modes[(i + dir + 3) % 3]; touch.isHidden = Prefs.touchMode == "off"; showToggles()
    }
    func camStep(_ dir: Int) { Prefs.camSpeed = max(30, min(100, Prefs.camSpeed + dir * 2)); showToggles() }
    func hudToggle() { Prefs.hud.toggle(); if !Prefs.hud && gotKey { status.text = "" }; showToggles() }
    func nintendoToggle() { Prefs.nintendoLayout.toggle(); showToggles() }
    private func showToggles() { menu.setToggles(touch: ["auto": "Auto", "on": "On", "off": "Off"][Prefs.touchMode] ?? "Auto", cam: Prefs.camSpeed, hud: Prefs.hud, nintendo: Prefs.nintendoLayout) }

    func fovStep(_ dir: Int) {
        let k = max(fovMin, min(fovMax, ((fovK + Double(dir) * 0.1) * 10).rounded() / 10))
        fovK = k; Prefs.fov = k; conn?.sendFov(k); showFov()
    }

    func fovDefault() { fovK = fovDef; Prefs.fov = nil; conn?.sendFov(nil); showFov() }

    private func showFov() {
        let line = infoFs && infoAcross > 0 ? String(format: "%.0f°", infoAcross) : String(format: "%.1f", fovK)
        var more = String(format: "Setting %.1f (this host's default: %.1f; 1.0 = the whole height of the split view%@). Lower values bring the view closer; higher values show more.",
                          fovK, fovDef, infoGame > 0 ? String(format: "; the game's own view is %.0f°, setting 0", infoGame) : "")
        if !infoFs { more += "\nApplies during play while each player has a full-screen view, but not in menus or cutscenes." }
        menu.setFov(line, more)
    }

    private func sendPad(force: Bool) {
        var m = PadState.merge(padState, touchState)
        if menuOpen { m = PadState() } else { m.buttons = viewKeys((comboView(padState.buttons, CACurrentMediaTime()) & ~menuKeysHeld) | touchState.buttons) }
        let now = Date(), since = now.timeIntervalSince(lastSendAt)
        if m != lastSent || (force && (!m.idle || since > 1) && since >= 0.09) {
            lastSent = m; lastSendAt = now; conn?.sendPad(m)
        }
    }

    // MARK: ShareConnectionDelegate (network queue)
    func shareReady() { DispatchQueue.main.async { self.lastRxMono = CACurrentMediaTime(); self.status.text = "Connected, waiting for the picture…" } }
    func shareHello(width: Int, height: Int) {
        vw = width; vh = height
        if gamepad { conn?.sendSettings("{\"gamepad\":1,\"tvown\":\(tvown ? 1 : 0)}") }   // player 1: this iPhone is the Mac's main controller
        if let k = Prefs.fov { conn?.sendFov(k) }   // this device's saved field of view
        DispatchQueue.main.async { if self.lostAt != nil { fputs("lite: reconnected\n", stderr); self.lostAt = nil; self.attemptAt = nil; self.reconnectedAt = CACurrentMediaTime() }
            self.hasHello = true; self.lastRxMono = CACurrentMediaTime(); self.sendViews(force: true) }
    }
    func shareLayout(split: Bool) {
        DispatchQueue.main.async {
            self.lastRxMono = CACurrentMediaTime()
            guard self.layoutSplit != split else { return }
            self.layoutSplit = split; self.layoutVideo()
            self.sendViews(force: true)
            if let k = Prefs.fov { self.conn?.sendFov(k) }
        }
    }
    func shareInfo(_ o: [String: Any]) {
        func num(_ k: String, _ d: Double) -> Double { (o[k] as? NSNumber)?.doubleValue ?? d }
        if num("done", 0) > 0 { UserDefaults.standard.set(true, forKey: "bonus") }
        let k = num("fov", 1), mn = num("fov_min", -0.6), mx = num("fov_max", 3), ac = num("across", 0), gm = num("game_across", 0), fs = num("fs", 0) != 0
        DispatchQueue.main.async {
            self.lastRxMono = CACurrentMediaTime(); let hs = self.gamepad && ((o["pads"] as? NSNumber)?.intValue ?? 1) < 2; if hs != self.homeSwap { self.homeSwap = hs; if !self.viewChosen { self.swapped = hs; self.layoutVideo(); if self.hasHello { self.sendViews() } } }   // two handhelds: the TV shows both, each starts with its own view
            let sd = (o["side"] as? NSNumber)?.intValue ?? self.mySide; if sd != self.mySide { self.mySide = sd; self.layoutVideo() }
            if let d = (o["fov_default"] as? NSNumber)?.doubleValue { self.fovDef = d } else if Prefs.fov == nil { self.fovDef = k }
            self.fovK = k; self.fovMin = mn; self.fovMax = mx; self.infoAcross = ac; self.infoGame = gm; self.infoFs = fs; self.showFov()
        }
    }
    func shareVideo(key: Bool, data: Data) {
        if !gotKey && !key { DispatchQueue.main.async { self.lastRxMono = CACurrentMediaTime() }; return }
        guard let sb = feeder.sample(data, key: key) else { return }
        DispatchQueue.main.async {
            self.lastRxMono = CACurrentMediaTime()
            let r = self.videoLayer.sampleBufferRenderer
            if r.status == .failed { r.flush(); self.gotKey = false; self.conn?.requestKeyFrame(); return }
            if key { self.gotKey = true }
            r.enqueue(sb); self.frames += 1
        }
    }
    func shareVideo1(key: Bool, data: Data) {
        if !gotKey1 && !key { DispatchQueue.main.async { self.lastRxMono = CACurrentMediaTime() }; return }
        guard let sb = feeder1.sample(data, key: key) else { return }
        DispatchQueue.main.async {
            self.lastRxMono = CACurrentMediaTime()
            let r = self.videoLayer1.sampleBufferRenderer
            if r.status == .failed { r.flush(); self.gotKey1 = false; self.conn?.requestKeyFrame(); return }
            if key { self.gotKey1 = true }
            if !self.have1 { self.have1 = true; self.layoutVideo(); if self.hasHello { self.sendViews() }; self.testKeys() }
            r.enqueue(sb)
        }
    }
    func shareRumble(_ v: Int) { DispatchQueue.main.async { self.rumble.set(Prefs.rumble ? Int(Double(v) * Prefs.rumbleGain) : 0) } }
    func shareAudio(pcm: Data) { player.push(pcm) }
    func sharePong(rttMs: Double) { DispatchQueue.main.async { self.lastRxMono = CACurrentMediaTime(); self.rtt = rttMs } }
    func shareClosed(_ why: String) { DispatchQueue.main.async { self.lost(why) } }

    /// (23 Dec, as the Android lite app) A dropped connection no longer ends the session: tried again for 15 s, and back to the menu only when that fails, when the host refuses
    /// for 3 s (its game has ended), or when a new connection is lost at once (another device took this place: two devices never fight over it)
    private func lost(_ why: String) {   // main queue
        guard !disconnected, !returnedToMenu else { return }
        let now = CACurrentMediaTime()
        if lostAt == nil {
            fputs("lite: connection lost: \(why)\n", stderr)
            guard hasHello, link == nil, now - reconnectedAt >= 5 else { giveUp(why); return }
            lostAt = now; refusedAt = nil; gotKey = false; gotKey1 = false; rtt = -1; rumble.set(0)
            status.text = "Connection lost, reconnecting…"
        } else if why.lowercased().contains("refused") { refusedAt = refusedAt ?? now } else { refusedAt = nil }
        conn?.delegate = nil; conn?.close(); conn = nil; attemptAt = nil
        if now - lostAt! >= 15 || refusedAt.map({ now - $0 >= 3 }) == true { giveUp(why); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.returnedToMenu, !self.disconnected, self.lostAt != nil, self.conn == nil else { return }
            let c = ShareConnection(endpoint: self.endpoint); c.delegate = self; self.conn = c; self.attemptAt = CACurrentMediaTime(); c.start()
        }
    }
    private var lostAt: Double?, refusedAt: Double?, attemptAt: Double?, reconnectedAt = 0.0

    private func giveUp(_ why: String) {
        fputs("lite: back to the menu: \(why)\n", stderr)
        disconnected = true
        if disconnectedAt == nil { disconnectedAt = CACurrentMediaTime() }
        showButtons(true)
        status.text = "Disconnected (\(why)). Returning to menu…"
    }
}

/// Rumble (RUMBLE 0-255, held until the next change) on the controller's haptics, or this iPhone's when no controller has them
final class LiteRumble {
    private var engine: CHHapticEngine?, player: CHHapticAdvancedPatternPlayer?, last = -1, engineOf: GCController?
    func set(_ v: Int) {
        let v = max(0, min(255, v)); if v == last { return }; last = v
        fputs("lite: rumble \(v)\n", stderr)
        if v == 0 { try? player?.stop(atTime: CHHapticTimeImmediate); player = nil; return }
        let pad = GCController.controllers().first { $0.haptics != nil }
        if engine == nil || engineOf !== pad {
            engine?.stop(); engineOf = pad
            engine = pad?.haptics?.createEngine(withLocality: .default) ?? (CHHapticEngine.capabilitiesForHardware().supportsHaptics ? try? CHHapticEngine() : nil)
            engine?.isAutoShutdownEnabled = true
            try? engine?.start()
        }
        guard let engine else { return }
        let ev = CHHapticEvent(eventType: .hapticContinuous, parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(v) / 255),
                                                                         CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3)], relativeTime: 0, duration: 30)
        do {
            try? player?.stop(atTime: CHHapticTimeImmediate)
            let p = try engine.makeAdvancedPlayer(with: CHHapticPattern(events: [ev], parameters: []))
            try engine.start(); try p.start(atTime: CHHapticTimeImmediate); player = p
        } catch { fputs("lite: rumble failed: \(error)\n", stderr) }
    }
}

/// The Lite mode tab inside the SwiftUI launcher
import SwiftUI
struct LiteTab: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UINavigationController {
        let v = LiteLauncherViewController(); v.inLauncher = true; let n = UINavigationController(rootViewController: v); n.overrideUserInterfaceStyle = .dark; n.setNavigationBarHidden(true, animated: false); n.view.backgroundColor = .clear; return n
    }
    func updateUIViewController(_ c: UINavigationController, context: Context) {}
}

/// Tests: DM_LITE_AUTO=host[:port] with DM_LITE_PLAYER=1|2 (and DM_LITE_TVOWN=1) opens the lite stream at once, without the launcher or the game
func liteAutoStart(_ parent: UIViewController) -> Bool {
    guard let a = getenv("DM_LITE_AUTO").map({ String(cString: $0) }), !a.isEmpty else { return false }
    if a.hasPrefix("link:") {   // tests: online GameShare by room code / friend:<code> / quick:<chapter> (with DM_LITE_DHT, the local meeting point)
        if let f = getenv("DM_LITE_ADDFRIEND").map({ String(cString: $0) }), let eq = f.firstIndex(of: "="), let c = Friends.normalise(String(f[f.index(after: eq)...])) {
            var fs = Friends.load().filter { $0.code != c }; fs.append((String(f[..<eq]), c)); Friends.save(fs) }
        let s = LiteStreamViewController(link: String(a.dropFirst(5)), name: "online"); s.modalPresentationStyle = .fullScreen
        parent.present(s, animated: false); return true
    }
    var host = a, port: UInt16 = 47800
    if let c = a.lastIndex(of: ":"), let p = UInt16(a[a.index(after: c)...]) { port = p; host = String(a[..<c]) }
    let p1 = getenv("DM_LITE_PLAYER").map { String(cString: $0) } != "2", tv = getenv("DM_LITE_TVOWN").map { String(cString: $0) } == "1"
    fputs("lite: auto \(host):\(port) player \(p1 ? 1 : 2) tvown=\(tv)\n", stderr)
    let s = LiteStreamViewController(endpoint: .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!), name: host, gamepad: p1, tvown: tv)
    s.modalPresentationStyle = .fullScreen
    parent.present(s, animated: false)
    return true
}

/// The online link's hooks: set by the native app (LiteLinkNative.swift); nil in the standalone app, which then has no online section
enum LiteLink {
    static var start: (([String]) -> Int32)?
    static var up: (() -> Bool)?
    static var open: (() -> Int32)?
    static var friendCode: ((Data) -> String?)?
    static var available: Bool { start != nil }
    static var identityFile: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("online-identity.key") }
    /// This app's friend key (32 random bytes), made on first use
    static func identityKey() -> Data {
        if let d = try? Data(contentsOf: identityFile), d.count == 32 { return d }
        var k = Data(count: 32); _ = k.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        try? k.write(to: identityFile, options: .completeFileProtectionUntilFirstUserAuthentication); return k
    }
    /// tests: DM_LITE_DHT=ip:port, the local meeting point (never a public one in tests)
    static var dht: String? { getenv("DM_LITE_DHT").map { String(cString: $0) } ?? UserDefaults.standard.string(forKey: "dht") }
}

/// Saved friends: UserDefaults "friends" = [{"name","code"}] (the Android lite's shape; the native app's friends use the same key, so the Lite tab has them)
enum Friends {
    static func load() -> [(name: String, code: String)] {
        guard let d = UserDefaults.standard.data(forKey: "friends"), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: String]] else { return [] }
        return a.compactMap { o in o["code"].map { (o["name"] ?? $0, $0) } }
    }
    static func save(_ a: [(name: String, code: String)]) {
        if let d = try? JSONSerialization.data(withJSONObject: a.map { ["name": $0.name, "code": $0.code] }) { UserDefaults.standard.set(d, forKey: "friends") }
    }
    /// As the Mac launcher's Friends.normalise: 16 characters, dashes / spaces ignored, I/L = 1, O = 0
    static func normalise(_ s: String) -> String? {
        let al = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"; var c = ""
        for ch in s.uppercased() where ch != "-" && ch != " " { let x: Character = ch == "I" || ch == "L" ? "1" : ch == "O" ? "0" : ch; guard al.contains(x) else { return nil }; c.append(x) }
        guard c.count == 16 else { return nil }
        let a = Array(c); return [0, 4, 8, 12].map { String(a[$0..<$0 + 4]) }.joined(separator: "-")
    }
}
