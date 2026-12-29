import IRichCore
import SwiftUI

/// Looks for new builds on GitHub and hands them to SideStore, which asks before it installs them.
@MainActor @Observable
final class Updater {
    static let shared = Updater()
    static let dailyKey = "updateDaily", earlyKey = "updateEarly", vpnKey = "updateVPN"
    private static let nextKey = "updateNext"

    private(set) var update: AppUpdate?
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
    }

    /// After the choice of builds has changed.
    func startOver() { update = nil; result = nil; postpone(days: 0) }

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

    /// Returns what went wrong, or nil once SideStore has opened.
    func install() async -> LocalizedStringKey? {
        guard let update, !isDemo else { return nil }
        let turnsOn = UserDefaults.standard.object(forKey: Self.vpnKey) as? Bool ?? true
        if !LocalVPN.isOn, LocalVPN.isInstalled, turnsOn, await !LocalVPN.turnOn() {
            return "The VPN didn't turn on. Check LocalDevVPN, then try again."
        }
        // Installing closes the app, so nothing may be left unsaved.
        Store.shared.flush()
        guard await UIApplication.shared.open(update.release.installLink) else { return "SideStore didn't open. Is it installed?" }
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
    @AppStorage(Updater.dailyKey) private var daily = true
    @AppStorage(Updater.earlyKey) private var early = false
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
                Toggle("Check every day", isOn: $daily)
                Toggle("Include early builds", isOn: $early)
                    .onChange(of: early) { updater.startOver() }
            } header: { Text("Updates") } footer: { Text("New builds come from GitHub and are installed by SideStore. Early builds haven't passed every automatic test.") }
            Section {
                Button { open(Release.sourceLink) } label: { Label("Add iRich to SideStore", systemImage: "plus.app") }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
            } footer: { Text("Optional. Install iRich once from this source in SideStore, over the copy you have, and SideStore lists new versions too.") }
            Section {
                Link(destination: Release.repository) { Label("Source code on GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                Link(destination: Release.repository.appending(path: "releases")) { Label("All versions", systemImage: "clock.arrow.circlepath") }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("About")
        .sheet(isPresented: $showing) { UpdateView() }
    }

    private func open(_ url: URL) {
        Task { problem = await UIApplication.shared.open(url) ? nil : "SideStore didn't open. Is it installed?" }
    }
}

struct UpdateView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var updater = Updater.shared
    @AppStorage(Updater.vpnKey) private var turnsOn = true
    @State private var vpnIsOn = LocalVPN.isOn
    @State private var working = false
    @State private var problem: LocalizedStringKey?

    var body: some View {
        NavigationStack {
            List { Group {
                if let update = updater.update {
                    Section {
                        HStack(spacing: 14) {
                            AppIcon(size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(update.release.title).font(.headline)
                                Text("You have \(Updater.version)").font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(update.release.bytes, format: .byteCount(style: .file)).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    Section("What's new") {
                        ForEach(update.changes) { build in
                            VStack(alignment: .leading, spacing: 4) {
                                if update.changes.count > 1 { Text(build.title).font(.caption).foregroundStyle(.secondary) }
                                Text(build.notes)
                            }
                        }
                    }
                    Section {
                        LabeledContent("VPN for SideStore") { Text(vpnIsOn ? "On" : "Off").foregroundStyle(vpnIsOn ? Color.green : Color.secondary) }
                        if LocalVPN.isInstalled { Toggle("Turn it on when needed", isOn: $turnsOn) }
                        else if !vpnIsOn { Link("Get LocalDevVPN", destination: LocalVPN.store) }
                    } footer: { Text("SideStore needs its VPN to install apps. iRich can turn on LocalDevVPN. If you use another VPN app for this, turn it on yourself.") }
                    Section {
                        Button { start() } label: {
                            HStack {
                                Spacer()
                                if working { ProgressView() } else { Text("Install with SideStore").font(.headline) }
                                Spacer()
                            }
                        }
                        .disabled(working)
                        if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                        Link("Download the IPA instead", destination: update.release.file)
                    } footer: { Text("SideStore asks before it installs. If it asks about app extensions, keep them, because they are iRich's widgets. Don't delete iRich first, or your records go with it.") }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { updater.postpone(days: 3); dismiss() } }
            }
            .onChange(of: phase) { vpnIsOn = LocalVPN.isOn }
        }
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
