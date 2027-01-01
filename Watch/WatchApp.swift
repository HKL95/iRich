import AppIntents
import Charts
import IRichCore
import SwiftUI
import WatchConnectivity
import WidgetKit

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
        // For the watch face, which runs apart from the app.
        UserDefaults(suiteName: AppGroup.id)?.set(try? JSONEncoder().encode(new.snapshot), forKey: "snapshot")
        WidgetCenter.shared.reloadAllTimelines()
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

/// Where a Siri or Shortcuts action asks the app to go.
@MainActor @Observable
final class WatchRouter {
    static let shared = WatchRouter()
    var adding: Bool?
}

struct AddOnWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Record on Watch"
    static let openAppWhenRun = true
    @Parameter(title: "Income", default: false) var isIncome: Bool

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchRouter.shared.adding = isIncome
        return .result()
    }
}

struct SpentOnWatchIntent: AppIntent {
    static let title: LocalizedStringResource = "Spent Today on Watch"

    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        guard let data = UserDefaults.standard.data(forKey: "state"), let state = try? JSONDecoder().decode(WatchState.self, from: data) else {
            return .result(value: 0, dialog: "Open iRich on your iPhone once to connect.")
        }
        let s = state.snapshot, value = Date() < s.dayEnd ? s.todayExpense : 0
        return .result(value: NSDecimalNumber(decimal: value).doubleValue, dialog: "\(value.money(s.currency))")
    }
}

struct WatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddOnWatchIntent(), phrases: ["Add a record on \(.applicationName)"], shortTitle: "Add Record", systemImageName: "plus.circle")
        AppShortcut(intent: SpentOnWatchIntent(), phrases: ["What did I spend today on \(.applicationName)"], shortTitle: "Spent Today", systemImageName: "sum")
    }
}

struct WatchHome: View {
    @State private var router = WatchRouter.shared
    @Environment(PhoneLink.self) private var link
    var body: some View {
        NavigationStack {
            List {
                if let state = link.state {
                    let s = state.snapshot, now = Date()
                    TodayCard(snapshot: s)
                    HStack(spacing: 6) {
                        NavigationLink { AmountView(isIncome: false, state: state) } label: { Image(systemName: "minus").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(.expense).accessibilityLabel(Text("Add expense"))
                        NavigationLink { AmountView(isIncome: true, state: state) } label: { Image(systemName: "plus").frame(maxWidth: .infinity) }
                            .buttonStyle(.borderedProminent).tint(.income).accessibilityLabel(Text("Add income"))
                    }
                    .listRowBackground(Color.clear)
                    if let templates = state.templates, !templates.isEmpty {
                        Section("Templates") {
                            ForEach(templates) { template in NavigationLink { QuickView(template: template) } label: { QuickRow(template: template) } }
                        }
                    }
                    if let week = state.week, week.contains(where: { $0 > 0 }) {
                        Section("Last 7 days") { WeekChart(week: week, end: s.dayEnd) }
                    }
                    Section("This month") {
                        LabeledContent("Spent", value: (now < s.monthEnd ? s.monthExpense : 0).money(s.currency))
                        LabeledContent("Income", value: (now < s.monthEnd ? s.monthIncome : 0).money(s.currency))
                        if now < s.monthEnd, let top = state.top, let most = top.map(\.amount).max(), most > 0 {
                            ForEach(top, id: \.self) { ShareBar(share: $0, most: most, currency: s.currency) }
                        }
                    }
                    if let goals = s.goals, !goals.isEmpty {
                        Section("Savings") { ForEach(goals, id: \.self) { GoalRing(goal: $0) } }
                    }
                } else { Text("Open iRich on your iPhone once to connect.") }
            }
            .navigationTitle(Text(verbatim: "iRich"))
            // From the watch face.
            .onOpenURL { url in if url.host == "add" { router.adding = false } }
            .navigationDestination(item: $router.adding) { isIncome in
                if let state = link.state { AmountView(isIncome: isIncome, state: state) }
            }
        }
    }
}

/// Today's spending beside a ring of how much of the month's budget is used.
struct TodayCard: View {
    var snapshot: WidgetSnapshot
    var body: some View {
        let now = Date()
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Spent today").font(.caption2).foregroundStyle(.secondary)
                Text((now < snapshot.dayEnd ? snapshot.todayExpense : 0).money(snapshot.currency)).font(.system(.title2, design: .rounded).weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                if let left = snapshot.budgetLeft, now < snapshot.monthEnd {
                    Text("Budget left").font(.caption2).foregroundStyle(.secondary)
                    Text(left.money(snapshot.currency)).font(.footnote.weight(.semibold)).foregroundStyle(left < 0 ? Color.expense : Color.income).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            Spacer(minLength: 0)
            if let used = snapshot.budgetFraction, now < snapshot.monthEnd {
                Gauge(value: min(max(used, 0), 1)) { Image(systemName: "gauge.with.needle") } currentValueLabel: { Text(used.formatted(.percent.precision(.fractionLength(0)))) }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(used > 1 ? Color.expense : Color.income)
            }
        }
    }
}

struct WeekChart: View {
    var week: [Decimal]
    /// The end of the last day shown.
    var end: Date
    var body: some View {
        let days = week.enumerated().map { (date: Calendar.current.date(byAdding: .day, value: $0.offset - week.count, to: end) ?? end, value: NSDecimalNumber(decimal: $0.element).doubleValue) }
        Chart(days, id: \.date) { day in
            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Spent", day.value)).foregroundStyle(Color.expense.gradient).cornerRadius(3)
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true) } }
        .chartYAxis(.hidden)
        .frame(height: 70)
    }
}

struct ShareBar: View {
    var share: WatchState.Share
    var most: Decimal
    var currency: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack { Text(share.name).lineLimit(1); Spacer(); Text(share.amount.money(currency)).lineLimit(1) }.font(.caption2)
            GeometryReader { space in
                Capsule().fill(Color.named(share.color).gradient).frame(width: max(4, space.size.width * NSDecimalNumber(decimal: share.amount / most).doubleValue))
            }
            .frame(height: 6)
        }
    }
}

struct GoalRing: View {
    var goal: WidgetSnapshot.Goal
    var body: some View {
        let part = goal.target > 0 ? min(max(NSDecimalNumber(decimal: goal.saved / goal.target).doubleValue, 0), 1) : 0
        HStack(spacing: 8) {
            Gauge(value: part) { Image(systemName: "star.fill") }.gaugeStyle(.accessoryCircularCapacity).tint(.named(goal.color)).scaleEffect(0.75)
            VStack(alignment: .leading) {
                Text(goal.name).lineLimit(1)
                Text(goal.saved.money(goal.currency)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

struct QuickRow: View {
    var template: WatchState.Quick
    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(template.name).lineLimit(1)
                if template.amount > 0 { Text(template.amount.money(template.currency)).font(.caption2).foregroundStyle(.secondary) }
            }
        } icon: {
            if template.icon.isEmojiIcon { Text(verbatim: template.icon) } else { Image(systemName: template.icon.isSymbolIcon ? template.icon : "bolt").foregroundStyle(Color.named(template.color)) }
        }
    }
}

/// Records a template. One without an amount asks for it first.
struct QuickView: View {
    @Environment(PhoneLink.self) private var link
    var template: WatchState.Quick
    @State private var calculator = Calculator()
    @State private var saved = false

    var body: some View {
        if saved {
            VStack { Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green); Text("Sent to your iPhone") }
        } else if template.amount > 0 {
            VStack(spacing: 8) {
                Text(template.name).font(.headline)
                Text(template.amount.money(template.currency)).font(.system(.title2, design: .rounded).weight(.semibold))
                Button("Record", systemImage: "checkmark") { send(0) }.buttonStyle(.borderedProminent)
            }
        } else {
            VStack(spacing: 3) {
                HStack {
                    Text(calculator.text.isEmpty ? "0" : calculator.text).font(.title3.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                    Spacer()
                    Button("Record", systemImage: "checkmark") { send(calculator.value ?? 0) }
                        .labelStyle(.iconOnly).buttonStyle(.borderedProminent).fixedSize().disabled((calculator.value ?? 0) <= 0)
                }
                Keypad(calculator: $calculator)
            }
        }
    }

    private func send(_ amount: Decimal) {
        link.send(WatchRecord(isIncome: template.isIncome, amount: amount, categoryID: nil, accountID: nil, templateID: template.id))
        saved = true
    }
}

struct Keypad: View {
    @Binding var calculator: Calculator
    private let rows: [[Character]] = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], [".", "0", "⌫"]]

    var body: some View {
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
}

struct AmountView: View {
    var isIncome: Bool
    var state: WatchState
    @State private var calculator = Calculator()
    @State private var next = false

    var body: some View {
        VStack(spacing: 3) {
            HStack {
                Text(calculator.text.isEmpty ? "0" : calculator.text).font(.title3.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
                Button("Next", systemImage: "arrow.right") { next = true }
                    .labelStyle(.iconOnly).buttonStyle(.borderedProminent).fixedSize().disabled((calculator.value ?? 0) <= 0)
            }
            Keypad(calculator: $calculator)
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
                        } label: { Label { Text(c.name) } icon: { if c.icon.isEmojiIcon { Text(verbatim: c.icon) } else { Image(systemName: c.icon.isSymbolIcon ? c.icon : "tag").foregroundStyle(Color.named(c.color)) } } }
                    }
                }
            }
            .onAppear { account = state.accountID }
        }
    }
}
