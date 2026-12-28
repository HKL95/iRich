import IRichCore
import LocalAuthentication
import SwiftUI

@main
struct IRichApp: App {
    @State private var store = Store.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    init() {
        Words.translate = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
        WatchLink.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            LockGate { MainView() }
                .environment(store)
                .tint(.income)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
                .onOpenURL { url in store.pendingLink = Links.action(for: url, in: store.db) }
        }
        .onChange(of: phase) { _, new in
            DeskServer.shared.follow(new)
            if new == .active { store.refresh() }
            if new == .background { store.flush() }
        }
    }
}

enum Tab: String { case home, stats, accounts, more }

/// What the entry sheet should open with.
struct EntryRequest: Identifiable {
    let id = UUID()
    var transaction: Transaction
    var isNew: Bool
}

struct MainView: View {
    @Environment(Store.self) private var store
    @State private var tab = Tab.home
    @State private var entry: EntryRequest?
    @State private var smart = false
    @State private var computer = false
    @AppStorage("quickOpen") private var quickOpen = false
    @State private var opened = false

    var body: some View {
        @Bindable var store = store
        TabView(selection: $tab) {
            HomeView(add: { add($0) }, smart: { smart = true })
                .tabItem { Label("Records", systemImage: "list.bullet.rectangle") }.tag(Tab.home)
            StatsView().tabItem { Label("Statistics", systemImage: "chart.pie") }.tag(Tab.stats)
            AccountsView().tabItem { Label("Accounts", systemImage: "creditcard") }.tag(Tab.accounts)
            MoreView().tabItem { Label("More", systemImage: "ellipsis") }.tag(Tab.more)
        }
        .sheet(item: $entry) { EntryView(request: $0) }
        .sheet(isPresented: $smart) { SmartView() }
        .sheet(isPresented: $computer) {
            NavigationStack {
                DeskView().navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { computer = false } } }
            }
        }
        .alert("iRich", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK") {}
        } message: { Text(store.notice ?? "") }
        .offersUpdates()
        .onAppear {
            guard !opened else { return }
            opened = true
            let arguments = ProcessInfo.processInfo.arguments
            if let i = arguments.firstIndex(of: "-screen"), i + 1 < arguments.count {
                if arguments[i + 1] == "entry" { add(.expense) } else { tab = Tab(rawValue: arguments[i + 1]) ?? .home }
            } else if store.pendingLink == nil, quickOpen { add(.expense) }
            follow(store.pendingLink)
        }
        .task {
            // Pick up other devices' changes while the app stays open.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                await store.sync()
            }
        }
        .onChange(of: store.pendingLink) { _, link in follow(link) }
    }

    private func add(_ kind: TransactionKind) {
        let db = store.db
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: kind, amount: 0, currency: db.settings.baseCurrency, date: Date())
        if let account = db.account(db.settings.defaultAccountID), !account.archived {
            t.accountID = account.id
            t.currency = account.currency
        }
        entry = EntryRequest(transaction: t, isNew: true)
    }

    private func follow(_ link: LinkAction?) {
        guard let link else { return }
        store.pendingLink = nil
        switch link {
        case .accounts: tab = .accounts
        case .stats: tab = .stats
        case .smart: smart = true
        case .computer: computer = true
        case .add(let kind): add(kind)
        case .draft(let t): entry = EntryRequest(transaction: t, isNew: true)
        }
    }
}

// MARK: Lock

struct LockGate<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.scenePhase) private var phase
    @AppStorage("lockDelay") private var delay = 0
    @AppStorage("useBiometrics") private var biometrics = true
    @State private var locked = Passcode.isSet
    @State private var leftAt: Date?

    private var state: LockCover.State {
        locked ? .locked : phase != .active && Passcode.isSet ? .covered : .open
    }

    var body: some View {
        ZStack {
            // While locked the content stays in place but can't be seen, touched or read out.
            content.accessibilityHidden(locked)
            if state != .open { Rectangle().fill(.background).ignoresSafeArea() }
        }
        .background(LockCover(state: state, biometrics: biometrics) { locked = false })
        .onChange(of: phase) { _, new in
            if new == .background { leftAt = Date() }
            if new == .active, let left = leftAt {
                if Passcode.isSet, Date().timeIntervalSince(left) >= Double(delay) { locked = true }
                leftAt = nil
            }
        }
    }
}

/// Sheets sit above the main window, so the lock goes in a window of its own.
struct LockCover: UIViewRepresentable {
    enum State { case open, covered, locked }
    var state: State
    var biometrics: Bool
    var unlock: () -> Void

    final class Coordinator {
        var window: UIWindow?
        var shown = State.open
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator, cover = self
        DispatchQueue.main.async {
            guard cover.state != coordinator.shown else { return }
            if cover.state == .open {
                coordinator.window?.isHidden = true
                coordinator.window = nil
                coordinator.shown = .open
                return
            }
            guard let scene = view.window?.windowScene else { return }
            let window = coordinator.window ?? UIWindow(windowScene: scene)
            window.windowLevel = .alert + 1
            window.rootViewController = cover.state == .locked
                ? UIHostingController(rootView: AnyView(LockView(biometrics: cover.biometrics, unlock: cover.unlock)))
                : UIHostingController(rootView: AnyView(Color(.systemBackground).ignoresSafeArea()))
            window.isHidden = false
            coordinator.window = window
            coordinator.shown = cover.state
        }
    }
}

struct LockView: View {
    var biometrics: Bool
    var unlock: () -> Void
    @State private var code = ""
    @State private var wrong = 0
    @State private var waitUntil = Date.distantPast
    @State private var asked = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
            Text(wrong == 0 ? "Enter your passcode" : "Wrong passcode").font(.headline)
            PinPad(code: $code) { check() }
            if biometrics { Button("Use Face ID or Touch ID") { authenticate() } }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground))
        .onAppear {
            guard biometrics, !asked else { return }
            asked = true
            authenticate()
        }
    }

    private func check() {
        defer { code = "" }
        guard Date() >= waitUntil else { return }
        if Passcode.matches(code) { return unlock() }
        wrong += 1
        // Slow down guessing after a few misses.
        if wrong >= 5 { waitUntil = Date().addingTimeInterval(Double(min(300, 15 * (wrong - 4)))) }
    }

    private func authenticate() {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return }
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock iRich") { ok, _ in
            if ok { DispatchQueue.main.async { unlock() } }
        }
    }
}

struct PinPad: View {
    @Binding var code: String
    var length = 6
    var done: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: 14) {
                ForEach(0..<length, id: \.self) { i in
                    Circle().strokeBorder(Color.primary, lineWidth: 1.5)
                        .background(Circle().fill(i < code.count ? Color.primary : Color.clear))
                        .frame(width: 14, height: 14)
                }
            }
            .accessibilityLabel("\(code.count) of \(length) digits entered")
            Grid(horizontalSpacing: 22, verticalSpacing: 14) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow { ForEach(1..<4, id: \.self) { digit(String(row * 3 + $0)) } }
                }
                GridRow {
                    Color.clear.frame(width: 72, height: 72)
                    digit("0")
                    Button { if !code.isEmpty { code.removeLast() } } label: {
                        Image(systemName: "delete.left").font(.title2).frame(width: 72, height: 72)
                    }
                    .accessibilityLabel("Delete")
                }
            }
            .buttonStyle(.plain)
        }
    }

    private func digit(_ value: String) -> some View {
        Button {
            guard code.count < length else { return }
            code += value
            if code.count == length { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { done() } }
        } label: {
            Text(value).font(.title).frame(width: 72, height: 72).background(Color(.secondarySystemFill), in: Circle())
        }
    }
}
