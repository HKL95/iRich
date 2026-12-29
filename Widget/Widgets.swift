import AppIntents
import IRichCore
import SwiftUI
import WidgetKit

/// The ledgers a widget can show, read from what the app saved for the widgets.
struct Book: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ledger"
    static let defaultQuery = BookQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct BookQuery: EntityQuery {
    private func all() -> [Book] { (WidgetSnapshot.saved()?.books ?? []).map { Book(id: $0.id, name: $0.name) } }
    func entities(for ids: [UUID]) async throws -> [Book] { all().filter { ids.contains($0.id) } }
    func suggestedEntities() async throws -> [Book] { all() }
}

struct MonthOptions: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Income and expense"
    @Parameter(title: "Ledger") var book: Book?
    @Parameter(title: "Hide income", default: false) var hidesIncome: Bool
}

struct MonthProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), data: nil) }
    func snapshot(for options: MonthOptions, in context: Context) async -> Entry { entry(options, Date()) }
    func timeline(for options: MonthOptions, in context: Context) async -> Timeline<Entry> {
        let now = entry(options, Date())
        guard let end = now.data?.dayEnd, end > now.date else { return Timeline(entries: [now], policy: .atEnd) }
        return Timeline(entries: [now, entry(options, end)], policy: .atEnd)
    }

    private func entry(_ options: MonthOptions, _ date: Date) -> Entry {
        Entry(date: date, data: WidgetSnapshot.saved()?.showing(options.book?.id), hidesIncome: options.hidesIncome)
    }
}

extension WidgetSnapshot {
    static func saved() -> WidgetSnapshot? {
        guard let url = AppGroup.snapshotURL, let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}

struct Entry: TimelineEntry {
    var date: Date
    var data: WidgetSnapshot?
    var hidesIncome = false
}

struct Provider: TimelineProvider {
    private func load() -> WidgetSnapshot? { .saved() }

    func placeholder(in context: Context) -> Entry { Entry(date: Date(), data: nil) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: Date(), data: load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let data = load(), now = Date()
        // Add an entry for midnight, when today's figure goes back to zero.
        var entries = [Entry(date: now, data: data)]
        if let end = data?.dayEnd, end > now { entries.append(Entry(date: end, data: data)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

extension Entry {
    var today: Decimal? { data.map { date < $0.dayEnd ? $0.todayExpense : 0 } }
    var monthExpense: Decimal? { data.map { date < $0.monthEnd ? $0.monthExpense : 0 } }
    var monthIncome: Decimal? { data.map { date < $0.monthEnd ? $0.monthIncome : 0 } }
    var budgetLeft: Decimal? { data.flatMap { date < $0.monthEnd ? $0.budgetLeft : nil } }
    func money(_ value: Decimal?) -> String { value.map { $0.money(data?.currency ?? "USD") } ?? "–" }
}

struct Figure: View {
    var title: LocalizedStringKey
    var value: String
    var large = false
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.system(large ? .title2 : .headline, design: .rounded).weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
        }
        .privacySensitive()
    }
}

struct MonthWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Entry

    var body: some View {
        switch family {
        case .accessoryInline: Text("Today \(entry.money(entry.today))").privacySensitive()
        case .accessoryRectangular:
            VStack(alignment: .leading) { Figure(title: "Spent today", value: entry.money(entry.today)); Text("Month \(entry.money(entry.monthExpense))").font(.caption2).privacySensitive() }
        case .systemMedium:
            HStack {
                VStack(alignment: .leading, spacing: 8) { Figure(title: "Spent this month", value: entry.money(entry.monthExpense), large: true); Figure(title: "Today", value: entry.money(entry.today)) }
                Spacer()
                VStack(alignment: .leading, spacing: 8) { if !entry.hidesIncome { Figure(title: "Income", value: entry.money(entry.monthIncome), large: true) }; if entry.budgetLeft != nil { Figure(title: "Budget left", value: entry.money(entry.budgetLeft)) } }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                Figure(title: "Spent this month", value: entry.money(entry.monthExpense), large: true)
                Figure(title: "Today", value: entry.money(entry.today))
                if entry.budgetLeft != nil { Figure(title: "Budget left", value: entry.money(entry.budgetLeft)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct MonthWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "month", intent: MonthOptions.self, provider: MonthProvider()) { MonthWidgetView(entry: $0).containerBackground(.background, for: .widget).widgetURL(URL(string: "irich://stats")) }
            .configurationDisplayName("Income and expense")
            .description("This month and today at a glance.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryInline, .accessoryRectangular])
    }
}

struct QuickWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Entry
    var body: some View {
        if family == .accessoryCircular {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "plus").font(.title2.bold()) }.accessibilityLabel("Add a record")
        } else if family == .systemSmall {
            VStack(alignment: .leading) {
                Figure(title: "Spent today", value: entry.money(entry.today), large: true)
                Spacer()
                Label("Add", systemImage: "plus").font(.headline).foregroundStyle(.white).frame(maxWidth: .infinity, minHeight: 38).background(Color.income, in: Capsule())
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Figure(title: "Spent today", value: entry.money(entry.today), large: true)
                HStack { button("Expense", "minus", "expense"); button("Income", "plus", "income"); button("Transfer", "arrow.left.arrow.right", "transfer") }
            }
        }
    }

    private func button(_ title: LocalizedStringKey, _ icon: String, _ host: String) -> some View {
        Link(destination: URL(string: "irich://\(host)")!) {
            VStack(spacing: 3) { Image(systemName: icon).font(.headline); Text(title).font(.caption) }
                .frame(maxWidth: .infinity, minHeight: 50).background(Color.income.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct QuickWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "quick", provider: Provider()) { QuickWidgetView(entry: $0).containerBackground(.background, for: .widget).widgetURL(URL(string: "irich://add")) }
            .configurationDisplayName("Quick entry")
            .description("Add a record from the Home Screen or Lock Screen.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular])
    }
}

struct PayableWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Entry
    var body: some View {
        let rows = (entry.data?.payables ?? []).filter { $0.due >= Calendar.current.startOfDay(for: entry.date) }
        VStack(alignment: .leading, spacing: 8) {
            Text("Card payments due").font(.caption).foregroundStyle(.secondary)
            if rows.isEmpty { Text("Nothing due").font(.headline) }
            ForEach(rows.prefix(family == .systemSmall ? 2 : 3), id: \.self) { p in
                VStack(alignment: .leading, spacing: 1) {
                    HStack { Text(p.name).lineLimit(1); Spacer(); if family != .systemSmall { Text(p.amount.money(p.currency)).monospacedDigit() } }.font(.subheadline.weight(.semibold))
                    Text(family == .systemSmall ? "\(p.amount.money(p.currency)), \(p.due.formatted(.dateTime.day().month()))" : "Due \(p.due.formatted(.dateTime.day().month()))").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                .privacySensitive()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct PayableWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "payable", provider: Provider()) { PayableWidgetView(entry: $0).containerBackground(.background, for: .widget).widgetURL(URL(string: "irich://accounts")) }
            .configurationDisplayName("Card payments due")
            .description("Credit card statements still to be paid.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SavingsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: Entry
    var body: some View {
        let goals = entry.data?.goals ?? []
        VStack(alignment: .leading, spacing: 10) {
            Text("Savings").font(.caption).foregroundStyle(.secondary)
            if goals.isEmpty { Text("No savings goals yet").font(.headline) }
            ForEach(goals.prefix(3), id: \.self) { goal in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(goal.name).lineLimit(1)
                        Spacer()
                        if family != .systemSmall { Text(goal.saved.money(goal.currency)).monospacedDigit() }
                    }
                    .font(.caption.weight(.semibold))
                    ProgressView(value: min(max((goal.saved / goal.target).double, 0), 1)).tint(.named(goal.color))
                }
                .privacySensitive()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SavingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "savings", provider: Provider()) { SavingsWidgetView(entry: $0).containerBackground(.background, for: .widget).widgetURL(URL(string: "irich://")) }
            .configurationDisplayName("Savings")
            .description("How far along your savings goals are.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct IRichWidgets: WidgetBundle {
    var body: some Widget { MonthWidget(); QuickWidget(); PayableWidget(); SavingsWidget() }
}
