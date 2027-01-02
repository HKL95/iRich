import IRichCore
import SwiftUI

@main
struct IRichApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store.shared
    @State private var layout = Layout.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    init() {
        Words.translate = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
        WatchLink.shared.start()
        WallpaperLibrary.shared.shuffle()
        // Ready before the first page, so a moving wallpaper doesn't arrive late.
        if Layout.shared.backdrop == .effect || Layout.shared.backdrop == .picture { EffectKit.shared?.whenReady {} }
    }

    var body: some Scene {
        let look = layout.appearance(appearance)
        WindowGroup {
            LockGate(appearance: look) { MainView().keepsHoldingPrices() }
                .environment(store)
                .tint(layout.accentColor)
                .fontDesign(layout.font.design)
                .preferredColorScheme(look == "dark" ? .dark : look == "light" ? .light : nil)
                .onOpenURL { url in store.pendingLink = Links.action(for: url, in: store.db) }
        }
        .onChange(of: phase) { _, new in
            DeskServer.shared.follow(new)
            if new == .active { store.refresh() }
            if new == .background { store.flush() }
        }
    }
}

enum Tab: String, Codable, CaseIterable {
    case home, stats, accounts, more

    var title: LocalizedStringKey {
        switch self {
        case .home: "Records"
        case .stats: "Statistics"
        case .accounts: "Accounts"
        case .more: "More"
        }
    }
    var icon: String {
        switch self {
        case .home: "list.bullet.rectangle"
        case .stats: "chart.pie"
        case .accounts: "creditcard"
        case .more: "ellipsis"
        }
    }
}

/// What the entry sheet should open with.
struct EntryRequest: Identifiable {
    let id = UUID()
    var transaction: Transaction
    var isNew: Bool
}

struct MainView: View {
    @Environment(Store.self) private var store
    /// A tab's name, or "add" for a moment while the button for a new record is pressed.
    @State private var tab = Layout.shared.startTab.rawValue
    @State private var entry: EntryRequest?
    @State private var smart = false
    @State private var computer = false
    @State private var importing = false
    @AppStorage("quickOpen") private var quickOpen = false
    @State private var opened = false

    var body: some View {
        @Bindable var store = store
        tabs
        .panelSettings()
        .overlay(alignment: .bottom) { UndoBar().padding(.bottom, 72) }
        .sheet(item: $entry) { EntryView(request: $0) }
        .sheet(isPresented: $smart) { SmartView() }
        .sheet(isPresented: $computer) {
            NavigationStack {
                DeskView().navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { computer = false } } }
            }
        }
        .sheet(isPresented: $importing) {
            NavigationStack {
                ImportView().navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { importing = false } } }
            }
        }
        .alert("iRich", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK") {}
        } message: { Text(store.notice ?? "") }
        .offersUpdates()
        .onAppear {
            guard !opened else { return }
            opened = true
            QuickActions.offer()
            let arguments = ProcessInfo.processInfo.arguments
            if let i = arguments.firstIndex(of: "-screen"), i + 1 < arguments.count {
                if arguments[i + 1] == "entry" { add(.expense) } else { tab = (Tab(rawValue: arguments[i + 1]) ?? .home).rawValue }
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
        .task {
            // Opening the app fetches the rates too, in Store.refresh.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await LiveRates.shared.update(store)
            }
        }
        .onChange(of: store.pendingLink) { _, link in follow(link) }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            ForEach(Layout.shared.tabs, id: \.self) { item in
                SwiftUI.Tab(item.title, systemImage: item.icon, value: item.rawValue) {
                    switch item {
                    case .home: HomeView()
                    case .stats: StatsView()
                    case .accounts: AccountsView()
                    case .more: MoreView()
                    }
                }
                .badge(item == .more && Updater.shared.update != nil ? 1 : 0)
            }
            // The system draws a tab with this role as a round button of its own, next to the others.
            SwiftUI.Tab("Add record", systemImage: "plus", value: "add", role: .search) { PageBackdrop() }
        }
        .onChange(of: tab) { old, new in
            guard new == "add" else { return }
            tab = old
            add(.expense)
        }
        .sensoryFeedback(.selection, trigger: tab)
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
        case .accounts: tab = Tab.accounts.rawValue
        case .stats: tab = Tab.stats.rawValue
        case .smart: smart = true
        case .computer: computer = true
        case .statement: importing = true
        case .add(let kind): add(kind)
        case .draft(let t): entry = EntryRequest(transaction: t, isNew: true)
        }
    }
}
