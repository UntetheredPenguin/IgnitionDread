// ExoLink's pages on iPhone / iPad, laid out as on Android (share/android LauncherActivity.java): the games found at home, "Type a Local Address", "Over the Internet", "Options"
// (27 Dec 2026). The same page is ExoLink in the game app's menu (inside: Back instead of nothing; updates and help are the game's own there). What the rows do is
// LiteLauncherViewController's (LiteMode.swift). One file in two places: share/ios/Sources and dm/ios/Sources, kept identical
import SwiftUI
import GameController

struct ExoDevice: Identifiable, Equatable { let id: String, name: String, online: Bool }

final class ExoModel: ObservableObject {
    @Published var devices: [ExoDevice] = []
    @Published var note = ""                       // why the search cannot work
    @Published var friends = Friends.load()
    @Published var page = "home"
    @Published var tab = 0
    @Published var chosen: ExoDevice?
    var inside = false                             // in the game app's launcher
    var back: () -> Void = {}                      // to the game app's menu
    var join: (ExoDevice, Bool, Bool) -> Void = { _, _, _ in }   // device, player 1, that device's own player (online)
    var address: (String) -> Void = { _ in }, link: (String, String) -> Void = { _, _ in }, report: () -> Void = {}
    var update: (@escaping (String, String, Bool) -> Void) -> Void = { _ in }
    func open(_ p: String, _ t: Int = 0) { page = p; tab = t }
}

struct ExoHome: View {
    @ObservedObject var m: ExoModel
    @State private var addr = Prefs.lastHost
    @State private var room = UserDefaults.standard.string(forKey: "room") ?? ""
    @State private var name = ""
    @State private var code = ""
    @State private var picked = ""
    @State private var said: (String, String)?
    @State private var chapter = UserDefaults.standard.string(forKey: "chapter") ?? "SettlementInterior"
    @State private var touch = Prefs.touchMode
    @State private var opacity = Prefs.opacity
    @State private var layout = Prefs.padLayout
    @State private var rumble = Prefs.rumble
    @State private var gain = Prefs.rumbleGain
    @State private var hud = Prefs.hud
    @State private var fov = Prefs.fov
    @State private var updating = false
    @State private var updateLink = false
    @State private var pad = GCController.controllers().contains { $0.extendedGamepad != nil }

    static var chapters: [(String, String)] { all + (UserDefaults.standard.bool(forKey: "bonus") ? [("HangOut", "???")] : []) }   // (25 Dec) once this player has seen the credits with somebody (INFO "done")
    private static let all = [("any", "Any chapter"), ("SettlementInterior", "Chapter 1: The Settlement"), ("FirstArrival", "Chapter 2: Asteroid Fields"), ("MusicHulk", "Chapter 3: Deep Matter Caves, rhythm"),
        ("ColourHulk", "Chapter 4: Deep Matter Caves, lasers"), ("GravityHulk", "Chapter 5: Deep Matter Caves, core"), ("PumpHulk", "Chapter 6: Frozen Depths"), ("CargoShip", "Chapter 7: The Drone Carrier"),
        ("ShipGraveyard", "Chapter 8: The Ship Graveyard"), ("FactoryTrench", "Chapter 9: The Forge"), ("SecretGardens", "Chapter 10: Secret Gardens"), ("TogenBossFight", "Chapter 11: One Mind Machine")]   // as on Android

    private func short(_ n: String) -> String { n.hasPrefix("Orbitals on ") ? String(n.dropFirst(12)) : n }
    private func home() { said = nil; m.open("home") }
    private func say(_ t: String, _ s: String) { said = (t, s) }

    var body: some View {
        ZStack {
            Ec.page.ignoresSafeArea()
            if m.page == "home" { EcSky(at: CGPoint(x: 0.826, y: 0.328), r: 0.21, strength: 1).ignoresSafeArea(); homePage } else {
                EcSky().ignoresSafeArea()
                Group {
                    switch m.page {
                    case "address": addressPage
                    case "online": onlinePage
                    case "options": optionsPage
                    default: joinPage
                    }
                }
            }
            if !m.inside { EcSmall(title: "Quit") { SettingsMenuView.quitApp() }.padding(.trailing, 14).padding(.bottom, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing) }   // (27 Dec) on every page
        }.dynamicTypeSize(...DynamicTypeSize.xLarge).preferredColorScheme(.dark)
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in pad = true }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in pad = GCController.controllers().contains { $0.extendedGamepad != nil } }
    }

    // MARK: the main page
    private func item(_ t: String, _ sub: String, first: Bool = false, _ u: CGFloat, tag: String? = nil, green: Bool = false, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(t).font(Ec.label(22 * u)).foregroundStyle(Ec.white).minimumScaleFactor(0.6)
                    if let tag { Text(tag).fixedSize().font(Ec.text(12 * u, "SemiBold")).foregroundStyle(.white).padding(.horizontal, 11).padding(.vertical, 2).background(EcPara().fill(green ? Ec.hex(0x2E7D32) : Ec.hex(0x1F5FD0))) }
                }
                Text(sub).font(Ec.text(13 * u)).foregroundStyle(Ec.dim)
            }.lineLimit(1)
        }.buttonStyle(EcMenuStyle(first: first, u: u))
    }
    private var homePage: some View {
        GeometryReader { g in
            let u = min(max(min(g.size.width / 788, g.size.height / 400), 0.9), 1.7)
            HStack(alignment: .bottom, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6 * u) {
                        Text((m.devices.isEmpty ? "Looking for games…" : "Found in your home").uppercased()).font(Ec.label(15 * u)).foregroundStyle(Ec.head).padding(.leading, 26 * u)
                        ForEach(m.devices) { d in
                            item(short(d.name), d.online ? "Online game: you control its own player" : "Play here as player 1 or 2", first: d == m.devices.first, u, tag: d.online ? "Online" : "At home", green: d.online) { m.chosen = d; m.open("join") }
                        }
                        if m.devices.isEmpty {
                            Text(m.note.isEmpty ? "Start Orbitals on the other device first, with \"Play with a phone or handheld\" switched on. Both devices must be on the same Wi-Fi network." : m.note)
                                .font(Ec.text(13.5 * u)).foregroundStyle(Ec.hex(0xCBD5F3)).fixedSize(horizontal: false, vertical: true).frame(width: 268 * u, alignment: .leading).padding(.leading, 26 * u)
                        }
                        item("Type a Local Address", "If your device is not listed", first: m.devices.isEmpty, u) { m.open("address") }
                        if LiteLink.available { item("Over the Internet", "Friends, room codes or Quick Match", u) { m.open("online") } }
                        item("Options", m.inside ? "Controls and picture" : "Controls, picture, updates and help", u) { m.open("options") }
                        if m.inside { item("Back", "To the Orbitals menu", u, m.back) }
                    }.padding(.vertical, 12).frame(minHeight: g.size.height, alignment: .center)
                }.scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize).frame(width: 330 * u)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Orbitals ExoLink").font(Ec.logo(33 * u)).foregroundStyle(Ec.white).lineLimit(1).minimumScaleFactor(0.5)
                    Text("IgnitionDread" + (m.inside ? "" : " · v" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))).font(Ec.text(15 * u, "SemiBold")).foregroundStyle(Ec.head).padding(.top, 6 * u)
                    if let v = Prefs.newerHost { Text(m.inside ? "The other device has a newer version, \(v). Build this app again on your Mac." : "The other device has a newer version, \(v). See Options, Update.").font(Ec.text(13.5 * u)).foregroundStyle(Ec.head).fixedSize(horizontal: false, vertical: true).padding(.top, 10 * u) }
                    HStack(spacing: 34 * u) { ecChip("Wi-Fi", m.devices.isEmpty ? "Searching" : "\(m.devices.count) found", Ec.blue, u); ecChip("Controller", pad ? "Connected" : "None: touch", Ec.accent, u) }.padding(.top, 24 * u)
                }.padding(.leading, 12 * u).padding(.bottom, 40 * u)
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: rows
    private func field(_ hint: String, _ t: Binding<String>, caps: Bool = false, go: @escaping () -> Void = {}) -> some View {
        TextField("", text: t, prompt: Text(hint).foregroundStyle(Ec.dim)).font(Ec.text(16, "SemiBold")).foregroundStyle(Ec.white).textInputAutocapitalization(caps ? .characters : .never).autocorrectionDisabled().submitLabel(.done).onSubmit(go)
            .padding(.leading, 26).padding(.trailing, 14).frame(minHeight: 46).background(EcPara().fill(Ec.row.opacity(0.8)))
    }
    private func row(_ t: String, _ about: String, _ button: String? = nil, _ go: @escaping () -> Void = {}) -> some View {
        EcRow(title: t, selected: picked == t, tap: { picked = t; say(t, about) }) { if let button { EcSmall(title: button) { picked = t; say(t, about); go() } } }
    }
    private func step(_ t: String, _ about: String, _ value: String, _ go: @escaping (Int) -> Void) -> some View {
        EcRow(title: t, selected: picked == t, tap: { picked = t; say(t, about) }) { EcStep(name: t, value: value) { picked = t; say(t, about); go($0) } }
    }
    private func toggled(_ v: Bool) -> String { v ? "On" : "Off" }

    private var addressPage: some View {
        EcPage(title: "Type a Local Address", tabs: [], tab: $m.tab, back: home, detail: said ?? ("Address", "Both devices must be on the same Wi-Fi network, not a guest network.\n\nOn a Mac, you can find the address in System Settings, under Wi-Fi, Details.")) {
            EcHeading(t: "Address of the other device"); field("192.168.x.x", $addr, go: { m.address(addr) })
            HStack { Spacer(); EcBig(title: "Connect", enabled: !addr.trimmingCharacters(in: .whitespaces).isEmpty) { m.address(addr) } }.padding(.top, 4)
        }
    }
    private var joinPage: some View {
        let d = m.chosen ?? ExoDevice(id: "", name: "", online: false)
        return EcPage(title: short(d.name), tabs: [], tab: $m.tab, back: home, detail: said ?? (d.online ? ("Online game", "You take control of that device's own player, with this device as its screen.") : ("Play as", "Player 1: this device is the main controller and second screen; the other device must allow it.\n\nPlayer 2: you join as the second player."))) {
            EcHeading(t: d.online ? "This game is online" : "Play as")
            if d.online { row("Its own player", "This device becomes the controller and screen of that player.", "Join") { m.join(d, true, true) } } else {
                row("Player 1", "This device is your main controller and second screen.", "Join") { m.join(d, true, false) }
                row("Player 2", "You join as the second player.", "Join") { m.join(d, false, false) }
            }
        }
    }
    private var onlinePage: some View {
        let about = [("Room code", "The other player shares their game with you.\n\nIn their launcher, under Play Online, they switch on \"Share my picture online\" and give you a code of four words."),
                     ("Friends", "Add each other's friend codes once. After that, you no longer need a room code."), ("Quick Match", "Finds someone who is sharing a game at this chapter.")]
        return EcPage(title: "Over the Internet", tabs: ["Room code", "Friends", "Quick Match"], tab: Binding(get: { m.tab }, set: { m.tab = $0; said = nil; picked = "" }), back: home, detail: said ?? about[min(m.tab, 2)]) {
            if m.tab == 0 {
                EcHeading(t: "Room code"); field("four words", $room, go: joinRoom); HStack { Spacer(); EcBig(title: "Join", enabled: !room.isEmpty, run: joinRoom) }.padding(.top, 4)
            } else if m.tab == 1 {
                if m.friends.isEmpty { Text("You have no friends yet. Add one with their friend code.").font(Ec.text(14)).foregroundStyle(Ec.dim).padding(.leading, 26) }
                ForEach(m.friends.indices, id: \.self) { i in
                    EcRow(title: m.friends[i].name, sub: m.friends[i].code) { EcSmall(title: "Remove") { var a = Friends.load(); if i < a.count { a.remove(at: i) }; Friends.save(a); m.friends = a }; EcSmall(title: "Play") { m.link("friend:\(m.friends[i].code)", m.friends[i].name) } }
                }
                EcHeading(t: "Add a friend"); field("name", $name); field("friend code: XXXX-XXXX-XXXX-XXXX", $code, caps: true, go: addFriend); row("Add this friend", "A friend code has 16 letters and numbers: XXXX-XXXX-XXXX-XXXX.", "Add", addFriend)
                EcHeading(t: "Your friend code"); let mine = LiteLink.friendCode?(LiteLink.identityKey()) ?? "(not available)"
                EcRow(title: mine) { EcSmall(title: "Copy") { UIPasteboard.general.string = mine; say("Copied", "Send this code to your friend.") } }
            } else {
                EcHeading(t: "Chapter"); let c = Self.chapters
                step("Play at", about[2].1, c.first { $0.0 == chapter }?.1 ?? c[0].1) { d in let i = c.firstIndex { $0.0 == chapter } ?? 0; chapter = c[(i + d + c.count) % c.count].0; UserDefaults.standard.set(chapter, forKey: "chapter") }
                HStack { Spacer(); EcBig(title: "Quick Match") { m.link("quick:\(chapter)", "Quick Match") } }.padding(.top, 4)
            }
        }
    }
    private func joinRoom() {
        let c = room.trimmingCharacters(in: .whitespaces).lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).joined(separator: "-")
        guard c.split(separator: "-").count >= 4 else { say("Room code", "A room code has four words, for example kato-mire-subo-lane."); return }
        UserDefaults.standard.set(c, forKey: "room"); m.link(c, c)
    }
    private func addFriend() {
        guard let c = Friends.normalise(code) else { say("Friend code", "A friend code has 16 letters and numbers: XXXX-XXXX-XXXX-XXXX."); return }
        let n = name.trimmingCharacters(in: .whitespaces); var a = Friends.load().filter { $0.code != c }; a.append((n.isEmpty ? c : n, c)); Friends.save(a); m.friends = a; name = ""; code = ""; say("Friend added", (n.isEmpty ? c : n) + " has been added.")
    }
    private var optionsPage: some View {
        let tabs = m.inside ? ["Controls", "Picture"] : ["Controls", "Picture", "Update", "Help"]
        let about = [("Controls", "How this device controls the game."), ("Picture", "What this device shows."), ("Update", "iPhone apps cannot update themselves. ExoLink tells you when there is a new version, and you make it again on your computer."), ("Help", "During play, tap the thin bar on the left or press Select + Start to open the menu, where you can also leave the game.")]
        return EcPage(title: "Options", tabs: tabs, tab: Binding(get: { m.tab }, set: { m.tab = $0; said = nil; picked = "" }), back: home, detail: said ?? about[min(m.tab, 3)]) {
            if m.tab == 0 {
                let tm = [("auto", "Automatic"), ("on", "Always"), ("off", "Never")], lm = [("auto", "Automatic"), ("place", "Nintendo layout"), ("letter", "Xbox layout")]
                step("On-screen buttons", "Automatic hides them while you use a controller. Touch the screen to bring them back.", tm.first { $0.0 == touch }?.1 ?? "Automatic") { d in let i = tm.firstIndex { $0.0 == touch } ?? 0; touch = tm[(i + d + 3) % 3].0; Prefs.touchMode = touch }
                step("Button visibility", "Higher values make the buttons easier to see, but they cover more of the picture.", "\(Int((opacity * 100).rounded())) %") { d in opacity = min(1, max(0.1, ((opacity * 20).rounded() + Double(d)) / 20)); Prefs.opacity = opacity }
                step("Controller layout", "Automatic: the cross confirms and the circle cancels on a PlayStation controller, A confirms and B cancels on an Xbox controller, and a Nintendo controller follows the letters printed on it. Choose another layout if the buttons are the wrong way round.", lm.first { $0.0 == layout }?.1 ?? "Automatic") { d in let i = lm.firstIndex { $0.0 == layout } ?? 0; layout = lm[(i + d + 3) % 3].0; Prefs.padLayout = layout }
                step("Vibration", "Lets the game vibrate your controller.", toggled(rumble)) { _ in rumble.toggle(); Prefs.rumble = rumble }
                step("Vibration strength", "100 % is the game's original strength.", "\(Int((gain * 100).rounded())) %") { d in gain = min(1, max(0, ((gain * 20).rounded() + Double(d)) / 20)); Prefs.rumbleGain = gain }
            } else if m.tab == 1 {
                step("Field of view", "Higher values show more. \"The host's\" uses the setting of the device that runs the game.", fov.map { String(format: "%.1f", $0) } ?? "The host's") { d in
                    if let f = fov { let n = ((f + Double(d) * 0.1) * 10).rounded() / 10; fov = n < -0.6 ? nil : min(3, n) } else { fov = d > 0 ? -0.6 : 1.0 }; Prefs.fov = fov }
                step("Frame rate and delay", "Shows the frame rate and the delay in milliseconds during play. Useful for bug reports.", toggled(hud)) { _ in hud.toggle(); Prefs.hud = hud }
            } else if m.tab == 2 {
                let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
                row("Check for updates", "You have version \(v). ExoLink contacts GitHub only when you press this.", updating ? "…" : "Check") { guard !updating else { return }; updating = true; m.update { t, s, found in updating = false; updateLink = found; say(t, s) } }
                if updateLink { row("Copy the link", "Send the link to your computer and make ExoLink there with the ExoLink Builder.", "Copy") { UIPasteboard.general.string = UpdateCheckPage.link; say("Copied", "Open the link on your computer.") } }
            } else {
                row("Generate a bug report", "Creates a text with your device model and the app's most recent messages. Addresses and codes are removed. You can read all of it first, and nothing is sent unless you share it.", "Make", m.report)
            }
        }
    }
}
enum UpdateCheckPage { static var link = "" }   // the release page, set by the ExoLink app (App.swift)
