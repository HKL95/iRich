import IRichCore
import SwiftUI
import WatchConnectivity

@main
struct IRichWatchApp: App {
    @State private var link = PhoneLink()
    var body: some Scene { WindowGroup { WatchHome().environment(link) } }
}

@MainActor @Observable
final class PhoneLink: NSObject, WCSessionDelegate {
    private(set) var state: WatchState?

    override init() {
        super.init()
        state = UserDefaults.standard.data(forKey: "state").flatMap { try? JSONDecoder().decode(WatchState.self, from: $0) }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    /// Queued by the system, so it arrives even if the phone is out of reach right now.
    func send(_ record: WatchRecord) {
        guard let data = try? JSONEncoder().encode(record) else { return }
        WCSession.default.transferUserInfo(["record": data])
    }

    private func load(_ data: Data?) {
        guard let data, let new = try? JSONDecoder().decode(WatchState.self, from: data) else { return }
        state = new
        UserDefaults.standard.set(data, forKey: "state")
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let data = session.receivedApplicationContext["state"] as? Data
        Task { @MainActor in self.load(data) }
    }
    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let data = context["state"] as? Data
        Task { @MainActor in self.load(data) }
    }
}

struct WatchHome: View {
    @Environment(PhoneLink.self) private var link
    var body: some View {
        NavigationStack {
            List {
                if let state = link.state {
                    let s = state.snapshot, now = Date()
                    VStack(alignment: .leading) {
                        Text("Spent today").font(.caption).foregroundStyle(.secondary)
                        Text((now < s.dayEnd ? s.todayExpense : 0).money(s.currency)).font(.system(.title2, design: .rounded).weight(.semibold)).minimumScaleFactor(0.6)
                    }
                    NavigationLink { AmountView(isIncome: false, state: state) } label: { Label("Add expense", systemImage: "minus.circle.fill") }
                    NavigationLink { AmountView(isIncome: true, state: state) } label: { Label("Add income", systemImage: "plus.circle.fill") }
                    LabeledContent("This month", value: (now < s.monthEnd ? s.monthExpense : 0).money(s.currency))
                    if let left = s.budgetLeft, now < s.monthEnd { LabeledContent("Budget left", value: left.money(s.currency)) }
                } else { Text("Open iRich on your iPhone once to connect.") }
            }
            .navigationTitle(Text(verbatim: "iRich"))
        }
    }
}

struct AmountView: View {
    var isIncome: Bool
    var state: WatchState
    @State private var calculator = Calculator()
    @State private var next = false
    private let rows: [[Character]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [".", "0", "⌫"]]

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(calculator.text.isEmpty ? "0" : calculator.text).font(.title3.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                Button("Next", systemImage: "arrow.right") { next = true }
                    .labelStyle(.iconOnly).buttonStyle(.borderedProminent).fixedSize().disabled((calculator.value ?? 0) <= 0)
            }
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 3) {
                    ForEach(row, id: \.self) { key in
                        Button { if key == "⌫" { calculator.delete() } else { calculator.press(key) } } label: {
                            Text(String(key)).frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.gray.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationDestination(isPresented: $next) { ChooseView(isIncome: isIncome, state: state, amount: calculator.value ?? 0) }
    }
}

struct ChooseView: View {
    @Environment(PhoneLink.self) private var link
    var isIncome: Bool
    var state: WatchState
    var amount: Decimal
    @State private var account: UUID?
    @State private var saved = false

    var body: some View {
        if saved {
            VStack { Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green); Text("Sent to your iPhone") }
        } else {
            List {
                Picker("Account", selection: $account) {
                    Text("None").tag(UUID?.none)
                    ForEach(state.accounts) { Text($0.name).tag(Optional($0.id)) }
                }
                Section("Category") {
                    ForEach(isIncome ? state.income : state.expense) { c in
                        Button {
                            link.send(WatchRecord(isIncome: isIncome, amount: amount, categoryID: c.id, accountID: account))
                            saved = true
                        } label: { Label { Text(c.name) } icon: { if c.icon.isEmojiIcon { Text(verbatim: c.icon) } else { Image(systemName: c.icon.iconPhoto == nil ? c.icon : "tag").foregroundStyle(Color.named(c.color)) } } }
                    }
                }
            }
            .onAppear { account = state.accountID }
        }
    }
}
