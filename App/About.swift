import IRichCore
import SwiftUI

/// Looks for new builds on GitHub and hands them to SideStore or BariStore, which ask before they install them.
@MainActor @Observable
final class Updater {
    static let shared = Updater()
    static let dailyKey = "updateDaily", earlyKey = "updateEarly", installerKey = "updateInstaller", shellKey = "updateShell", watchKey = "updateWithWatch"
    /// Whether this copy came with the Watch app, which is then the choice until the user makes another.
    static let hasWatchApp = Bundle.main.url(forResource: "iRichWatch", withExtension: "app", subdirectory: "Watch") != nil
    static var wantsWatch: Bool { UserDefaults.standard.object(forKey: watchKey) as? Bool ?? hasWatchApp }
    private static let nextKey = "updateNext"

    private(set) var update: AppUpdate?
    /// The release of the build that is installed, for fetching its copy with the Watch app.
    private(set) var current: Release?
    private(set) var isChecking = false
    /// What the last check asked for by hand came to.
    private(set) var result: LocalizedStringKey?
    /// Shows the update over whatever is open.
    var isAsking = false
    private var hasNews = false

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    static let build = Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 0
    private let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")

    func check() async {
        result = nil
        do {
            try await look()
            if update == nil { result = "Up to date" }
        } catch { result = "Couldn't check. Try again later." }
    }

    private func look() async throws {
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let early = UserDefaults.standard.bool(forKey: Self.earlyKey)
        var releases = Self.sample
        if !isDemo {
            var request = URLRequest(url: Release.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            releases = try Release.list(data)
        }
        update = AppUpdate(from: releases, installed: isDemo ? 1 : Self.build, early: early)
        current = releases.first { $0.build == Self.build }
    }

    /// After the choice of builds has changed.
    func startOver() { update = nil; current = nil; result = nil; postpone(days: 0) }

    func postpone(days: Double) {
        UserDefaults.standard.set(Date().addingTimeInterval(days * 86400).timeIntervalSince1970, forKey: Self.nextKey)
    }

    /// Once a day, and only when nothing else is on screen, offers a new build.
    func offerDaily() async {
        guard !isDemo, UserDefaults.standard.object(forKey: Self.dailyKey) as? Bool ?? true else { return }
        try? await Task.sleep(for: .seconds(4))
        if !Task.isCancelled, UserDefaults.standard.double(forKey: Self.nextKey) < Date().timeIntervalSince1970, (try? await look()) != nil {
            postpone(days: 1)
            hasNews = update != nil
        }
        while !Task.isCancelled, hasNews {
            if Self.isFree, update != nil {
                hasNews = false
                isAsking = true
            } else { try? await Task.sleep(for: .seconds(2)) }
        }
    }

    /// No sheet or alert is open. The lock doesn't matter, because it covers sheets.
    private static var isFree: Bool {
        guard UIApplication.shared.applicationState == .active else { return false }
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        return !windows.contains { !$0.isHidden && $0.windowLevel == .normal && $0.rootViewController?.presentedViewController != nil }
    }

    /// Returns what went wrong, or nil once the installer has opened.
    func install() async -> LocalizedStringKey? {
        guard let release = update?.release ?? current, !isDemo else { return nil }
        let installer = Installer.chosen
        if installer != .manual, !LocalVPN.isOn, LocalVPN.isInstalled, installer.turnsVPNOn, await !LocalVPN.turnOn() {
            return "The VPN didn't turn on. Check LocalDevVPN, then try again."
        }
        // Installing closes the app, so nothing may be left unsaved.
        Store.shared.flush()
        guard await UIApplication.shared.open(release.installLink(installer, shell: AShell.scheme, withWatch: Self.wantsWatch)) else { return installer.didNotOpen }
        postpone(days: 1)
        return nil
    }

    /// What the demo shows, without using the network.
    private static let sample = (try? Release.list(Data("""
        [{"tag_name":"build-999","name":"iRich 0.1.999","body":"- Update iRich from its About page\\n- Nine more charts","draft":false,"prerelease":false,
        "html_url":"https://github.com/HKL95/iRich/releases/tag/build-999","assets":[{"name":"iRich.ipa","size":2600000,
        "browser_download_url":"https://github.com/HKL95/iRich/releases/download/build-999/iRich.ipa"}]}]
        """.utf8))) ?? []
}

extension Installer {
    /// What the person picked, or else what iRich finds on this iPhone.
    @MainActor static var chosen: Installer { Installer(rawValue: UserDefaults.standard.string(forKey: Updater.installerKey) ?? "") ?? detected.0 }

    @MainActor static let detected: (Installer, Clue) = {
        // The demo shows the usual case, since the simulator has none of these apps.
        if ProcessInfo.processInfo.arguments.contains("-demo") { return (.sideStore, .signedThisCopy) }
        let types = Bundle.main.infoDictionary?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        return detect(schemes: types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] },
                      hasAppGroupList: Bundle.main.infoDictionary?["ALTAppGroups"] != nil,
                      hasSideStore: AShell.has("sidestore"),
                      hasAShell: AShell.has("ashell") || AShell.has("ashellplus") || AShell.has("ashellmini"))
    }()

    var title: String { self == .manual ? String(localized: "Manual download") : name }
    @MainActor var foundNote: LocalizedStringKey {
        let (way, clue) = Self.detected
        switch clue {
        case .signedThisCopy: return "Detected: \(way.title) installed this copy of iRich."
        case .onThisPhone: return "Detected: \(way.title) is on this iPhone."
        case .nothingFound: return "iRich couldn't tell how it was installed, so choose a way here."
        }
    }
    /// Turning on LocalDevVPN would switch off any other VPN, so for BariStore, which often uses another, it is opt-in.
    var turnsVPNOn: Bool { UserDefaults.standard.object(forKey: vpnKey) as? Bool ?? (self == .sideStore) }
    var vpnKey: String { self == .sideStore ? "updateVPN" : "updateVPNBariStore" }
    var didNotOpen: LocalizedStringKey {
        switch self {
        case .sideStore: "SideStore didn't open. Is it installed?"
        case .bariStore: "a-Shell didn't open. Is it installed, with BariStore in it?"
        case .manual: "The download didn't open."
        }
    }
}

/// The app BariStore runs in.
@MainActor
enum AShell {
    static func has(_ scheme: String) -> Bool { UIApplication.shared.canOpenURL(URL(string: "\(scheme)://")!) }
    /// With both a-Shell apps installed, only the person knows which one holds BariStore.
    static var hasBoth: Bool { has("ashellplus") && has("ashellmini") }
    static var scheme: String {
        if hasBoth, let chosen = UserDefaults.standard.string(forKey: Updater.shellKey) { return chosen }
        return has("ashellplus") ? "ashellplus" : has("ashellmini") ? "ashellmini" : "ashell"
    }
}

/// How updates are installed, and for BariStore which a-Shell it is in.
private struct InstallerPickers: View {
    @AppStorage(Updater.installerKey) private var saved = ""
    @AppStorage(Updater.shellKey) private var shell = "ashellplus"

    var body: some View {
        Picker("Update method", selection: Binding(get: { Installer(rawValue: saved) ?? Installer.detected.0 }, set: { saved = $0.rawValue })) {
            ForEach(Installer.allCases) { Text(verbatim: $0.title).tag($0) }
        }
        if Installer(rawValue: saved) ?? Installer.detected.0 == .bariStore, AShell.hasBoth {
            Picker("BariStore is in", selection: $shell) {
                Text(verbatim: "a-Shell").tag("ashellplus")
                Text(verbatim: "a-Shell mini").tag("ashellmini")
            }
        }
    }
}

/// The VPN on this iPhone that SideStore installs through. iRich can switch on LocalDevVPN, and notices others that work the same way.
@MainActor
enum LocalVPN {
    private static let link = URL(string: "localdevvpn://enable?scheme=irich")!
    static let store = URL(string: "https://apps.apple.com/app/localdevvpn/id6755608044")!
    static var isInstalled: Bool { UIApplication.shared.canOpenURL(link) }

    static var isOn: Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        var next = list
        while let item = next?.pointee {
            next = item.ifa_next
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            if Tunnel.matches(interface: String(cString: item.ifa_name), address: String(cString: text)) { return true }
        }
        return false
    }

    /// Opens LocalDevVPN, which connects and comes straight back to iRich.
    static func turnOn() async -> Bool {
        guard await UIApplication.shared.open(link) else { return false }
        // Only time in front counts, because LocalDevVPN may be asking for permission or iRich for the passcode.
        var tries = 0
        let limit = Date().addingTimeInterval(180)
        while tries < 24, Date() < limit, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(250))
            guard UIApplication.shared.applicationState == .active else { continue }
            tries += 1
            if isOn {
                // The connection needs a moment after its address appears.
                try? await Task.sleep(for: .milliseconds(700))
                return true
            }
        }
        return false
    }
}

// MARK: Screens

struct AboutView: View {
    @State private var updater = Updater.shared
    @AppStorage(Updater.watchKey) private var withWatch = Updater.hasWatchApp
    @State private var noWatchCopy = false
    @AppStorage(Updater.dailyKey) private var daily = true
    @AppStorage(Updater.earlyKey) private var early = false
    @AppStorage(Updater.installerKey) private var saved = ""
    private var installer: Installer { Installer(rawValue: saved) ?? Installer.detected.0 }
    @State private var showing = false
    @State private var problem: LocalizedStringKey?

    var body: some View {
        List { Group {
            Section {
                VStack(spacing: 8) {
                    AppIcon(size: 80)
                    Text("iRich").font(.title.bold())
                    Text("Version \(Updater.version)").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            Section {
                if let update = updater.update {
                    Button { showing = true } label: { Label("Update to \(update.release.title)", systemImage: "arrow.down.circle.fill") }
                } else {
                    Button { Task { await updater.check() } } label: {
                        HStack {
                            Label("Check for updates", systemImage: "arrow.clockwise")
                            Spacer()
                            if updater.isChecking { ProgressView() } else if let result = updater.result { Text(result).font(.footnote).foregroundStyle(.secondary) }
                        }
                    }
                    .disabled(updater.isChecking)
                }
                InstallerPickers()
                Toggle("Include the Apple Watch app", isOn: $withWatch)
                if withWatch, updater.update == nil {
                    Button {
                        Task {
                            if updater.current == nil { await updater.check() }
                            showing = updater.update != nil || updater.current?.watchFile != nil
                            noWatchCopy = !showing
                        }
                    } label: { Label("Install this version with the Watch app", systemImage: "applewatch") }
                        .disabled(updater.isChecking)
                    if noWatchCopy { Text("This version has no copy with the Watch app. Try again later.").font(.footnote).foregroundStyle(.secondary) }
                }
                Toggle("Check every day", isOn: $daily)
                Toggle("Include early builds", isOn: $early)
                    .onChange(of: early) { updater.startOver() }
            } header: { Text("Updates") } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(installer.foundNote)
                    Text("New builds come from GitHub, and iRich asks before it updates. Early builds haven't passed every automatic test.")
                    Text("The copy with the Watch app is larger, and a free Apple ID may not be able to install it.")
                }
            }
            if installer != .manual {
                Section {
                    Button { open(installer.sourceLink(shell: AShell.scheme)) } label: { Label("Add iRich to \(installer.name)", systemImage: "plus.app") }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                } footer: { Text("Optional. Install iRich once from this source in \(installer.name), over the copy you have, and \(installer.name) lists new versions too.") }
            }
            Section {
                Link(destination: Release.repository) { Label("Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                Link(destination: Release.repository.appending(path: "releases")) { Label("All versions", systemImage: "clock.arrow.circlepath") }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("About")
        .onChange(of: installer) { problem = nil }
        .sheet(isPresented: $showing) { UpdateView() }
    }

    private func open(_ url: URL) {
        Task { problem = await UIApplication.shared.open(url) ? nil : installer.didNotOpen }
    }
}

/// Asks before updating: what the new version brings and how it will be installed.
struct UpdateView: View {
    @AppStorage(Updater.watchKey) private var withWatch = Updater.hasWatchApp
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var updater = Updater.shared
    @AppStorage(Updater.installerKey) private var saved = ""
    private var installer: Installer { Installer(rawValue: saved) ?? Installer.detected.0 }
    @AppStorage(Installer.sideStore.vpnKey) private var turnsOnForSideStore = true
    @AppStorage(Installer.bariStore.vpnKey) private var turnsOnForBariStore = false
    @State private var vpnIsOn = LocalVPN.isOn
    @State private var working = false
    @State private var problem: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            List { Group {
                if let release = updater.update?.release ?? updater.current {
                    Section {
                        HStack(spacing: 14) {
                            AppIcon(size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(release.title).font(.headline)
                                Text("You have \(Updater.version)").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        if release.watchFile != nil { Toggle("Include the Apple Watch app", isOn: $withWatch) }
                        LabeledContent("Size") { Text(withWatch ? release.watchBytes ?? release.bytes : release.bytes, format: .byteCount(style: .file)) }
                        if let published = release.published {
                            LabeledContent("Released") { Text(published, format: .dateTime.day().month().year()) }
                        }
                    }
                    Section { InstallerPickers() } footer: { Text(installer.foundNote) }
                    Section("What's new") {
                        let changes = updater.update?.changes ?? [release]
                        ForEach(changes) { build in
                            VStack(alignment: .leading, spacing: 4) {
                                if changes.count > 1 { Text(build.title).font(.caption).foregroundStyle(.secondary) }
                                Text(build.notes)
                            }
                        }
                    }
                    if installer == .sideStore {
                        Section {
                            LabeledContent("VPN for SideStore") { Text(vpnIsOn ? "On" : "Off").foregroundStyle(vpnIsOn ? Color.green : Color.secondary) }
                            if LocalVPN.isInstalled { Toggle("Turn it on when needed", isOn: $turnsOnForSideStore) }
                            else if !vpnIsOn { Link("Get LocalDevVPN", destination: LocalVPN.store) }
                        } footer: { Text("SideStore needs its VPN to install apps. iRich can turn on LocalDevVPN. If you use another VPN app for this, turn it on yourself.") }
                    } else if installer == .bariStore, LocalVPN.isInstalled {
                        Section { Toggle("Turn on LocalDevVPN first", isOn: $turnsOnForBariStore) } footer: {
                            Text("BariStore installs through Clash Mi or LocalDevVPN. Connect the one you set up for it, or let iRich turn on LocalDevVPN.")
                        }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .safeAreaInset(edge: .bottom) { confirmation }
            .navigationTitle("Update iRich?")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: phase) { vpnIsOn = LocalVPN.isOn }
            .onChange(of: saved) { problem = nil }
        }
    }

    private var confirmation: some View {
        VStack(spacing: 8) {
            if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            Button { start() } label: {
                Group {
                    if working { ProgressView() }
                    else if installer == .manual { Text("Download the IPA") }
                    else { Text("Update with \(installer.name)") }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(working || updater.update == nil && updater.current == nil)
            Button("Later") { updater.postpone(days: 3); dismiss() }
            Group {
                switch installer {
                case .sideStore: Text("SideStore asks again before installing. Keep the app extensions, and don't delete iRich first.")
                case .bariStore: Text("Keep a-Shell open and Use main profile on. Sign with the same Apple ID as before, and don't delete iRich first.")
                case .manual: Text("Install the downloaded file over iRich with your sideloading app. Don't delete iRich first.")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func start() {
        working = true
        problem = nil
        Task {
            problem = await updater.install()
            vpnIsOn = LocalVPN.isOn
            working = false
            if problem == nil { dismiss() }
        }
    }
}

struct AppIcon: View {
    var size: CGFloat

    var body: some View {
        Image(uiImage: UIImage(named: "AppIcon60x60") ?? UIImage())
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension View {
    /// Offers a new build when one is found by the daily check.
    func offersUpdates() -> some View { modifier(UpdateOffer()) }
}

private struct UpdateOffer: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @State private var updater = Updater.shared

    func body(content: Content) -> some View {
        content
            .task(id: phase) { if phase == .active { await updater.offerDaily() } }
            // In the background, because the screen itself already has sheets.
            .background { Color.clear.sheet(isPresented: $updater.isAsking) { UpdateView() } }
    }
}
