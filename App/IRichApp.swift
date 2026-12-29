import IRichCore
import SwiftUI

@main
struct IRichApp: App {
    @State private var store = Store.shared
    @State private var layout = Layout.shared
    @Environment(\.scenePhase) private var phase
    @AppStorage("appearance") private var appearance = "system"

    init() {
        Words.translate = { Bundle.main.localizedString(forKey: $0, value: nil, table: nil) }
        WatchLink.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            LockGate(appearance: appearance) { MainView() }
                .environment(store)
                .tint(layout.accentColor)
                .fontDesign(layout.font.design)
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
    @State private var tab = Layout.shared.startTab
    @Namespace private var zoom
    @State private var entry: EntryRequest?
    @State private var smart = false
    @State private var computer = false
    @AppStorage("quickOpen") private var quickOpen = false
    @State private var opened = false

    var body: some View {
        @Bindable var store = store
        TabView(selection: $tab) {
            ForEach(Layout.shared.tabs, id: \.self) { item in
                Group {
                    switch item {
                    case .home: HomeView(add: { add($0) }, smart: { smart = true }, zoom: zoom)
                    case .stats: StatsView()
                    case .accounts: AccountsView()
                    case .more: MoreView()
                    }
                }
                .tabItem { Label(item.title, systemImage: item.icon) }.tag(item)
            }
        }
        .sensoryFeedback(.selection, trigger: tab)
        .overlay(alignment: .bottom) { UndoBar().padding(.bottom, 132) }
        .sheet(item: $entry) { EntryView(request: $0).navigationTransition(.zoom(sourceID: "add", in: zoom)) }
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
