import IRichCore
import SwiftUI
import WidgetKit

struct WatchEntry: TimelineEntry {
    var date: Date
    var data: WidgetSnapshot?

    // The phone's figures are for the day and month they were made in.
    var today: Decimal { data.map { date < $0.dayEnd ? $0.todayExpense : 0 } ?? 0 }
    var budgetLeft: Decimal? { data.flatMap { date < $0.monthEnd ? $0.budgetLeft : nil } }
    var budgetUsed: Double? { data.flatMap { date < $0.monthEnd ? $0.budgetFraction : nil } }
    func money(_ value: Decimal) -> String { data.map { value.money($0.currency) } ?? "–" }
}

struct WatchProvider: TimelineProvider {
    /// What the watch app last got from the phone.
    private func saved() -> WidgetSnapshot? {
        UserDefaults(suiteName: AppGroup.id)?.data(forKey: "snapshot").flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }

    func placeholder(in context: Context) -> WatchEntry { WatchEntry(date: Date()) }
    func getSnapshot(in context: Context, completion: @escaping (WatchEntry) -> Void) { completion(WatchEntry(date: Date(), data: saved())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchEntry>) -> Void) {
        let data = saved(), now = Date()
        var entries = [WatchEntry(date: now, data: data)]
        if let end = data?.dayEnd, end > now { entries.append(WatchEntry(date: end, data: data)) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct NewRecordView: View {
    @Environment(\.widgetFamily) private var family
    var body: some View {
        if family == .accessoryInline {
            Label("Add record", systemImage: "plus")
        } else {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "plus").font(.title2.bold()) }.accessibilityLabel("Add a record")
        }
    }
}

struct SpentView: View {
    @Environment(\.widgetFamily) private var family
    var entry: WatchEntry

    var body: some View {
        switch family {
        case .accessoryInline: Text("Today \(entry.money(entry.today))").privacySensitive()
        case .accessoryRectangular:
            VStack(alignment: .leading) {
                Text("Spent today").font(.caption2)
                Text(entry.money(entry.today)).font(.title3.bold()).minimumScaleFactor(0.5).lineLimit(1).privacySensitive()
                if let left = entry.budgetLeft { Text("Budget left \(entry.money(left))").font(.caption2).privacySensitive() }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        default:
            ZStack {
                AccessoryWidgetBackground()
                Text(entry.money(entry.today)).font(.headline).minimumScaleFactor(0.4).lineLimit(1).padding(4).privacySensitive()
            }
        }
    }
}

struct BudgetView: View {
    var entry: WatchEntry
    var body: some View {
        if let used = entry.budgetUsed {
            Gauge(value: min(max(used, 0), 1)) { Image(systemName: "target") } currentValueLabel: {
                Text(used.formatted(.percent.precision(.fractionLength(0))))
            }
            .gaugeStyle(.accessoryCircular)
            .accessibilityLabel("Budget used")
        } else {
            ZStack { AccessoryWidgetBackground(); Image(systemName: "target") }.accessibilityLabel("No budget")
        }
    }
}

struct NewRecordWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "watch.add", provider: WatchProvider()) { _ in
            NewRecordView().containerBackground(.clear, for: .widget).widgetURL(URL(string: "irichwatch://add"))
        }
        .configurationDisplayName("New record")
        .description("Add a record from the watch face.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

struct SpentWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "watch.spent", provider: WatchProvider()) { SpentView(entry: $0).containerBackground(.clear, for: .widget) }
            .configurationDisplayName("Spent today")
            .description("Today's spending on the watch face.")
            .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}

struct BudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "watch.budget", provider: WatchProvider()) { BudgetView(entry: $0).containerBackground(.clear, for: .widget) }
            .configurationDisplayName("Budget")
            .description("How much of this month's budget is used.")
            .supportedFamilies([.accessoryCircular])
    }
}

@main
struct IRichWatchWidgets: WidgetBundle {
    var body: some Widget {
        NewRecordWidget()
        SpentWidget()
        BudgetWidget()
    }
}
