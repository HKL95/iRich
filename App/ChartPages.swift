import Charts
import IRichCore
import SwiftUI

// One view for each chart in `ChartKind`. Each gets finished figures and holds only what the user has touched.

// MARK: Spending pace

struct PaceSection: View {
    @Environment(\.shortChart) private var short
    var pace: SpendingPace
    var budget: Decimal?
    var unit: PeriodUnit
    var currency: String
    @State private var picked: Date?

    private var isEmpty: Bool { pace.spent == 0 && pace.beforeTotal == 0 }
    private var today: SpendingPace.Day? { pace.days.last { $0.spent != nil } }
    private var chosen: SpendingPace.Day? {
        guard let picked else { return today }
        return pace.days.last { $0.date <= picked } ?? pace.days.first
    }

    var body: some View {
        if isEmpty { NoChart() } else {
            ChartBlock {
                VStack(alignment: .leading, spacing: 12) {
                    if let chosen {
                        Text("Up to \(chosen.date.formatted(.dateTime.day().month(.wide)))").font(.subheadline).foregroundStyle(.secondary)
                        HStack(alignment: .top) {
                            KeyFigure(name: "This period", color: .expense, amount: chosen.spent, currency: currency)
                            KeyFigure(name: "The one before", color: .gray, amount: chosen.before, currency: currency)
                        }
                    }
                    chart
                    if !short { Text("Touch the chart and slide to read any day.").font(.caption).foregroundStyle(.secondary) }
                }
                .chartPadding()
            }
            if !short {
                Section {
                    if let likely = pace.likelyTotal { LabeledContent("Likely total") { MoneyText(likely, currency) } }
                    LabeledContent("Total of the period before") { MoneyText(pace.beforeTotal, currency) }
                    if let budget { LabeledContent("Budget") { MoneyText(budget, currency) } }
                } footer: {
                    if pace.likelyTotal != nil { Text("The likely total adds what you usually spend in the rest of the period, taken from the last three.") }
                }
            }
        }
    }

    private var chart: some View {
        Chart {
            ForEach(pace.days) { day in
                if let before = day.before {
                    LineMark(x: .value("Day", day.date), y: .value("Amount", before.double), series: .value("Period", "before"))
                        .foregroundStyle(Color.gray).lineStyle(StrokeStyle(lineWidth: 2))
                }
            }
            ForEach(pace.days) { day in
                if let spent = day.spent {
                    AreaMark(x: .value("Day", day.date), y: .value("Amount", spent.double), series: .value("Period", "area"))
                        .foregroundStyle(Color.expense.opacity(0.1))
                    LineMark(x: .value("Day", day.date), y: .value("Amount", spent.double), series: .value("Period", "now"))
                        .foregroundStyle(Color.expense).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                }
            }
            if let budget, budget > 0 {
                RuleMark(y: .value("Budget", budget.double))
                    .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                    .annotation(position: .top, alignment: .leading) { Text("Budget").font(.caption2).foregroundStyle(.secondary).padding(.horizontal, 3).background(Color(.secondarySystemGroupedBackground)) }
            }
            if let chosen {
                if picked != nil { RuleMark(x: .value("Day", chosen.date)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1)) }
                if picked != nil, let before = chosen.before { point(chosen.date, before, .gray) }
                if let spent = chosen.spent { point(chosen.date, spent, .expense) }
            }
        }
        .chartXSelection(value: $picked)
        .chartXAxis {
            AxisMarks(values: ticks) { value in
                AxisGridLine()
                if let date = value.as(Date.self) {
                    AxisValueLabel { Text(unit == .year ? date.formatted(.dateTime.month(.abbreviated)) : date.formatted(.dateTime.day().month(.abbreviated))) }
                }
            }
        }
        .moneyAxis()
        .chartHeight(short ? 190 : 240)
        .sensoryFeedback(.selection, trigger: picked == nil ? nil : chosen?.date)
        .animation(.smooth, value: pace)
    }

    /// A few dates, the last far enough from the edge for its label to fit.
    private var ticks: [Date] {
        let step = unit == .year ? 91 : unit == .week ? 2 : 7
        return (0..<(unit == .week ? 3 : 4)).map { $0 * step }.filter { pace.days.indices.contains($0) }.map { pace.days[$0].date }
    }

    private func point(_ date: Date, _ amount: Decimal, _ color: Color) -> some ChartContent {
        PointMark(x: .value("Day", date), y: .value("Amount", amount.double)).foregroundStyle(color).symbolSize(70)
    }
}

// MARK: Money flow

struct FlowSection: View {
    @Environment(\.shortChart) private var short
    @Environment(\.chartScale) private var scale
    var flow: MoneyFlow
    var entries: [StatEntry]
    var currency: String
    @State private var picked: String?

    var body: some View {
        if flow.total <= 0 { NoChart() } else {
            ChartBlock {
                VStack(alignment: .leading, spacing: 12) {
                    if short { legend(flow.sources) } else {
                        HStack(alignment: .top) {
                            KeyFigure(name: "Money in", amount: sum(flow.sources, except: .fromSavings), currency: currency)
                            KeyFigure(name: "Money out", amount: sum(flow.uses, except: .leftOver), currency: currency)
                        }
                        // One source says no more than the figure above it.
                        if flow.sources.count > 1 { legend(flow.sources) }
                    }
                    FlowPicture(flow: flow, currency: currency, picked: $picked).frame(height: max(short ? 200 * scale : 280, CGFloat(flow.uses.count) * 38))
                    if picked == nil, !short { Text("Tap a stream or a name to follow it.").font(.caption).foregroundStyle(.secondary) }
                }
                .chartPadding()
            }
            .sensoryFeedback(.selection, trigger: picked)
            if let node = (flow.sources + flow.uses).first(where: { $0.id == picked }) {
                ChartBlock {
                    LabeledContent(node.name) { MoneyText(node.amount, currency) }
                    LabeledContent("Share of the total", value: node.slice.share.formatted(.percent.precision(.fractionLength(0...1))))
                    if node.kind == .category {
                        NavigationLink("Show records") {
                            SliceRecords(slice: node.slice, entries: entries, income: node.id.hasPrefix("in."), key: .category)
                        }
                    }
                }
            }
        }
    }

    private func sum(_ nodes: [MoneyFlow.Node], except kind: MoneyFlow.Kind) -> Decimal {
        nodes.filter { $0.kind != kind }.reduce(Decimal(0)) { $0 + $1.amount }
    }

    /// Where the money came from. The colours are those of the bar on the left.
    private func legend(_ sources: [MoneyFlow.Node]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sources.enumerated()), id: \.element.id) { i, node in
                Button { withAnimation(.snappy) { picked = picked == node.id ? nil : node.id } } label: {
                    HStack(spacing: 7) {
                        RoundedRectangle(cornerRadius: 3).fill(FlowPicture.source(i)).frame(width: 10, height: 10)
                        Text(node.name).lineLimit(1)
                        Spacer(minLength: 6)
                        MoneyText(node.amount, currency).fontWeight(.medium)
                    }
                    .font(.caption)
                    .frame(minHeight: 26)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(picked == nil || picked == node.id ? 1 : 0.4)
            }
        }
    }
}

/// All income as one bar on the left. A stream runs from it to everything the money went to.
struct FlowPicture: View {
    @Environment(Store.self) private var store
    var flow: MoneyFlow
    var currency: String
    var showsNames = true
    @Binding var picked: String?
    @State private var shown = false

    private let bar: CGFloat = 9
    /// Shades of the income colour, the largest source first.
    static func source(_ i: Int) -> Color { .income.opacity([1, 0.68, 0.45, 0.3][min(i, 3)]) }

    var body: some View {
        GeometryReader { space in
            let size = space.size, names: CGFloat = showsNames ? min(126, size.width * 0.38) : 0
            let uses = { () -> MoneyFlow in var one = flow; one.sources = []; return one }()
            // Only the names on the right need a least height, so the income bar can fill its side.
            let layout = uses.layout(height: Double(size.height), minimum: showsNames ? 34 : 6)
            let right = size.width - names - bar, hits = flow.uses.map(\.id).contains(picked ?? "")
            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(zip(flow.uses, layout.uses)), id: \.0.id) { node, place in
                        let ribbon = Ribbon(x0: bar, y0: place.centreTop, x1: right, y1: place.middle - max(place.height, 3) / 2, thickness: place.height, end: max(place.height, 3))
                        let isDimmed = hits && picked != node.id
                        ribbon.fill(LinearGradient(colors: [Color.income.opacity(isDimmed ? 0.06 : 0.28), color(node).opacity(isDimmed ? 0.1 : 0.62)], startPoint: .leading, endPoint: .trailing))
                            .contentShape(ribbon)
                            .onTapGesture { pick(node.id) }
                            .accessibilityHidden(true)
                        RoundedRectangle(cornerRadius: min(3, max(place.height, 3) / 2)).fill(color(node)).opacity(isDimmed ? 0.3 : 1)
                            .frame(width: bar, height: max(place.height, 3)).offset(x: right, y: place.middle - max(place.height, 3) / 2)
                    }
                    VStack(spacing: 1) {
                        ForEach(Array(flow.sources.enumerated()), id: \.element.id) { i, node in
                            Rectangle().fill(Self.source(i)).frame(height: max(1, layout.centreHeight * node.slice.share - 1))
                        }
                    }
                    .frame(width: bar)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .offset(y: layout.centreTop)
                }
                .frame(width: size.width, height: size.height, alignment: .topLeading)
                // The streams run in from the left when the chart appears.
                .mask(alignment: .leading) { Rectangle().frame(width: shown ? size.width : bar) }
                if showsNames {
                    ForEach(Array(zip(flow.uses, layout.uses)), id: \.0.id) { node, place in
                        label(node, width: names - 8, isDimmed: hits && picked != node.id).position(x: size.width - (names - 8) / 2, y: place.middle)
                    }
                }
            }
        }
        .onAppear { withAnimation(Layout.shared.motion == nil ? nil : .smooth(duration: 0.7)) { shown = true } }
    }

    private func color(_ node: MoneyFlow.Node) -> Color {
        switch node.kind {
        case .category: .named(store.db.category(node.slice.categoryID)?.color ?? "gray")
        case .leftOver, .fromSavings: .income
        case .rest, .refunds: .gray
        }
    }

    private func pick(_ id: String) { withAnimation(.snappy) { picked = picked == id ? nil : id } }

    private func label(_ node: MoneyFlow.Node, width: CGFloat, isDimmed: Bool) -> some View {
        Button { pick(node.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(node.name).font(.caption.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
                MoneyText(node.amount, currency).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: width, height: 34, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isDimmed ? 0.4 : 1)
        .accessibilityAddTraits(picked == node.id ? .isSelected : [])
    }
}

/// A stream that curves from one height to another.
struct Ribbon: Shape {
    var x0: CGFloat
    var y0: Double
    var x1: CGFloat
    var y1: Double
    var thickness: Double
    /// Thickness at the far end, where a very small stream is drawn a little thicker so it can be seen.
    var end: Double

    func path(in _: CGRect) -> Path {
        let middle = (x0 + x1) / 2, a = CGFloat(y0), b = CGFloat(y1), t = CGFloat(max(0.5, thickness)), u = CGFloat(max(0.5, end))
        var path = Path()
        path.move(to: CGPoint(x: x0, y: a))
        path.addCurve(to: CGPoint(x: x1, y: b), control1: CGPoint(x: middle, y: a), control2: CGPoint(x: middle, y: b))
        path.addLine(to: CGPoint(x: x1, y: b + u))
        path.addCurve(to: CGPoint(x: x0, y: a + t), control1: CGPoint(x: middle, y: b + u), control2: CGPoint(x: middle, y: a + t))
        path.closeSubpath()
        return path
    }
}

// MARK: Spending map

struct MapSection: View {
    @Environment(\.shortChart) private var short
    @Environment(Store.self) private var store
    var entries: [StatEntry]
    var currency: String
    /// The category whose subcategories are shown.
    @State private var opened: Slice?

    var body: some View {
        let slices = self.slices, total = slices.reduce(Decimal(0)) { $0 + $1.amount }
        if slices.isEmpty { NoChart() } else {
            ChartBlock {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            if let opened { Text(opened.name).font(.caption).foregroundStyle(.secondary) } else { Text("Spent").font(.caption).foregroundStyle(.secondary) }
                            MoneyText(total, currency).font(.headline)
                        }
                        Spacer()
                        if opened != nil { Button("All categories", systemImage: "chevron.backward") { show(nil) }.buttonStyle(.bordered).font(.subheadline) }
                    }
                    GeometryReader { geometry in
                        let tiles = treemap(slices.map(\.amount.double), in: CGRect(origin: .zero, size: geometry.size))
                        ZStack(alignment: .topLeading) {
                            ForEach(Array(zip(slices, tiles)), id: \.0.id) { slice, rect in tile(slice, rect, total) }
                        }
                    }
                    .chartHeight(short ? 260 : 380)
                    .id(opened?.id ?? "all")
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    if opened == nil, !short { Text("Tap a category to see what is inside it.").font(.caption).foregroundStyle(.secondary) }
                }
                .chartPadding()
            }
            .sensoryFeedback(.selection, trigger: opened)
            if let opened {
                ChartBlock { NavigationLink("Show records") { SliceRecords(slice: opened, entries: entries, income: false, key: .category) } }
            }
        }
    }

    private var slices: [Slice] {
        let db = store.db
        guard let opened else { return db.slices(entries, income: false, by: .category).filter { $0.amount > 0 } }
        return db.slices(entries, income: false, by: .subcategory).filter { slice in
            slice.amount > 0 && (slice.id == opened.id || (opened.categoryID != nil && db.category(slice.categoryID)?.parentID == opened.categoryID))
        }
    }

    private func show(_ slice: Slice?) { withAnimation(.snappy) { opened = slice } }

    private func tile(_ slice: Slice, _ rect: CGRect, _ total: Decimal) -> some View {
        let category = store.db.category(slice.categoryID), color = Color.named(category?.color ?? "gray")
        let width = max(0, rect.width - 3), height = max(0, rect.height - 3)
        return Button { if opened == nil { show(slice) } } label: {
            RoundedRectangle(cornerRadius: 8).fill(color.opacity(0.28))
                .overlay(alignment: .topLeading) {
                    // A tile too small for its words leaves them out. VoiceOver still reads them.
                    if width >= 62, height >= 40 {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(slice.name).font(.caption.weight(.semibold)).lineLimit(height >= 70 ? 2 : 1)
                            MoneyText(slice.amount, currency).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
                            if height >= 84 { Text((slice.amount / total).double.formatted(.percent.precision(.fractionLength(0)))).font(.caption2).foregroundStyle(.secondary) }
                        }
                        .multilineTextAlignment(.leading)
                        .padding(7)
                    } else if width >= 24, height >= 24, let category {
                        IconImage(icon: category.icon).font(.caption2).foregroundStyle(color).frame(width: width, height: height)
                    }
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(slice.name)
        .accessibilityValue(MoneyValue.text(slice.amount, currency))
        .accessibilityAddTraits(.isButton)
        .offset(x: rect.minX, y: rect.minY)
    }
}

/// An amount as plain text for VoiceOver, unless amounts are hidden.
enum MoneyValue {
    static func text(_ amount: Decimal, _ currency: String) -> String {
        UserDefaults.standard.bool(forKey: "hideAmounts") ? String(localized: "Hidden amount") : amount.money(currency)
    }
}

// MARK: Daily heatmap

struct HeatSection: View {
    @Environment(\.shortChart) private var short
    /// Expenses only, and one point for each day of the year.
    var spending: [StatEntry]
    var points: [TrendPoint]
    /// The day of the first record. Days before it say nothing about spending.
    var since: Date
    var currency: String
    @State private var picked: Date?

    var body: some View {
        let days = points.filter { $0.expense > 0 }
        if days.isEmpty { NoChart() } else {
            let past = points.filter { $0.date >= since && $0.date <= Date() }
            let top = days.max { $0.expense < $1.expense }
            ChartBlock {
                VStack(alignment: .leading, spacing: 10) {
                    HeatGrid(points: points, steps: heatSteps(days.map(\.expense)), picked: $picked)
                    HStack {
                        Text("Tap a day to see it.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        HeatKey()
                    }
                }
                .chartPadding()
            }
            .sensoryFeedback(.selection, trigger: picked)
            if let picked {
                ChartBlock { day(picked, points.first { $0.date == picked }?.expense ?? 0, spending) }
            }
            if !short {
                Section {
                    LabeledContent("Days with no spending", value: "\(past.count - past.filter { $0.expense > 0 }.count)")
                    LabeledContent("Longest run without spending", value: "\(longestRun(past))")
                    LabeledContent("Average for each day") { MoneyText(past.reduce(Decimal(0)) { $0 + $1.expense } / Decimal(max(past.count, 1)), currency) }
                }
                if let top { Section("Most expensive day") { day(top.date, top.expense, spending) } }
            }
        }
    }

    private func longestRun(_ points: [TrendPoint]) -> Int {
        var best = 0, run = 0
        for point in points { run = point.expense > 0 ? 0 : run + 1; best = max(best, run) }
        return best
    }

    private func day(_ date: Date, _ amount: Decimal, _ spending: [StatEntry]) -> some View {
        let title = date.formatted(.dateTime.weekday(.wide).day().month())
        let ids = Set(spending.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }.map(\.transactionID))
        return NavigationLink { RecordsPage(title: title, ids: ids) } label: {
            LabeledContent { MoneyText(amount, currency) } label: {
                Text(title)
                Text(recordCount(ids.count)).font(.caption)
            }
        }
        .disabled(ids.isEmpty)
    }
}

/// Weeks run across and weekdays down. Drawn in one go, so scrolling a whole year stays smooth.
struct HeatGrid: View {
    @Environment(Store.self) private var store
    var points: [TrendPoint]
    var steps: [Decimal]
    @Binding var picked: Date?

    private let cell: CGFloat = 20, step: CGFloat = 23, header: CGFloat = 18

    var body: some View {
        let c = store.db.periods.calendar
        let lead = points.first.map { (c.component(.weekday, from: $0.date) - c.firstWeekday + 7) % 7 } ?? 0
        let width = CGFloat((points.count + lead + 6) / 7) * step
        let today = points.lastIndex { $0.date <= Date() } ?? points.count - 1
        HStack(alignment: .top, spacing: 6) {
            VStack(spacing: step - cell) {
                ForEach(0..<7, id: \.self) { row in
                    Text(c.veryShortStandaloneWeekdaySymbols[(row + c.firstWeekday - 1) % 7]).font(.caption2).foregroundStyle(.secondary).frame(height: cell)
                }
            }
            .padding(.top, header)
            ScrollView(.horizontal, showsIndicators: false) {
                Canvas { context, _ in
                    for (i, point) in points.enumerated() {
                        let column = (i + lead) / 7, row = (i + lead) % 7
                        let rect = CGRect(x: CGFloat(column) * step, y: header + CGFloat(row) * step, width: cell, height: cell)
                        let path = Path(roundedRect: rect, cornerRadius: 5)
                        context.fill(path, with: .color(i > today ? Color(.quaternarySystemFill) : .heat(level(point.expense))))
                        if point.date == picked { context.stroke(path, with: .color(.primary), lineWidth: 2) }
                        if c.component(.day, from: point.date) == 1 {
                            context.draw(Text(point.date.formatted(.dateTime.month(.abbreviated))).font(.caption2).foregroundStyle(.secondary),
                                         at: CGPoint(x: rect.minX, y: 0), anchor: .topLeading)
                        }
                    }
                }
                .frame(width: width, height: header + 7 * step)
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    let index = Int(tap.location.x / step) * 7 + Int((tap.location.y - header) / step) - lead
                    guard tap.location.y >= header, points.indices.contains(index), index <= today else { return }
                    withAnimation(.snappy) { picked = picked == points[index].date ? nil : points[index].date }
                })
                .accessibilityElement()
                .accessibilityLabel("Daily heatmap")
                .accessibilityIdentifier("heat-grid")
            }
            // Opens at today, or at the end of an earlier year.
            .defaultScrollAnchor(UnitPoint(x: CGFloat(today + 1) / CGFloat(max(points.count, 1)), y: 0))
        }
    }

    private func level(_ amount: Decimal) -> Int { amount <= 0 ? 0 : 1 + steps.filter { $0 <= amount }.count }
}

// MARK: When you spend

struct RhythmSection: View {
    @Environment(\.shortChart) private var short
    @Environment(Store.self) private var store
    @AppStorage("hideAmounts") private var hidden = false
    var rhythm: SpendingRhythm
    var currency: String
    @State private var byCount = false
    @State private var weekday: String?
    @State private var cell: Place?

    private struct Place: Hashable { var weekday: Int; var band: Int }
    private var isEmpty: Bool { rhythm.weekdays.allSatisfy { $0.averageCount == 0 } }

    var body: some View {
        if isEmpty { NoChart() } else {
            if short {
                VStack(alignment: .leading, spacing: 10) { readout; bars }.chartPadding()
            } else { full }
        }
    }

    @ViewBuilder private var full: some View {
        Section {
            Picker("Measure", selection: $byCount) { Text("Amount").tag(false); Text("Number of purchases").tag(true) }.pickerStyle(.segmented)
        }
        Section("On an average weekday") {
            VStack(alignment: .leading, spacing: 10) { readout; bars }.padding(.vertical, 6)
        }
        Section {
            VStack(alignment: .leading, spacing: 10) { grid; HeatKey().frame(maxWidth: .infinity, alignment: .trailing) }.padding(.vertical, 6)
            if let cell, let found = rhythm.weekdays.first(where: { $0.weekday == cell.weekday })?.cells[cell.band] {
                NavigationLink { RecordsPage(title: title(cell), ids: found.transactionIDs) } label: {
                    LabeledContent { MoneyText(found.amount, currency) } label: {
                        Text(title(cell))
                        Text(recordCount(found.count)).font(.caption)
                    }
                }
                .disabled(found.count == 0)
            }
        } header: { Text("By time of day") } footer: {
            if rhythm.untimed > 0 { Text("\(rhythm.untimed) records have no time, so they aren't counted here.") }
        }
        .sensoryFeedback(.selection, trigger: cell)
    }

    private func name(_ weekday: Int) -> String { store.db.periods.calendar.shortStandaloneWeekdaySymbols[weekday - 1] }
    private func value(_ day: SpendingRhythm.Weekday) -> Double { byCount ? day.averageCount : day.average.double }
    private func title(_ place: Place) -> String { "\(name(place.weekday)) \(hours(place.band))" }
    private func hours(_ band: Int) -> String { "\(band * 4)–\(band * 4 + 4)" }

    private var readout: some View {
        let day = rhythm.weekdays.first { name($0.weekday) == weekday } ?? rhythm.weekdays.max { value($0) < value($1) }
        return HStack {
            if let day {
                Text(name(day.weekday)).foregroundStyle(.secondary)
                if byCount { Text(day.averageCount.formatted(.number.precision(.fractionLength(0...1)))).fontWeight(.semibold) } else { MoneyText(day.average, currency).fontWeight(.semibold) }
            }
        }
        .font(.subheadline)
    }

    private var bars: some View {
        Chart(rhythm.weekdays) { day in
            BarMark(x: .value("Weekday", name(day.weekday)), y: .value("Average", value(day)), width: .fixed(22))
                .foregroundStyle(Color.expense)
                .opacity(weekday == nil || weekday == name(day.weekday) ? 1 : 0.35)
                .cornerRadius(4)
                .accessibilityLabel(name(day.weekday))
                .accessibilityValue(byCount ? day.averageCount.formatted(.number.precision(.fractionLength(0...1))) : MoneyValue.text(day.average, currency))
        }
        .chartXSelection(value: $weekday)
        .chartYAxis {
            AxisMarks { mark in
                AxisGridLine()
                if byCount || !hidden, let v = mark.as(Double.self) { AxisValueLabel { Text(v.formatted(.number.notation(.compactName))) } }
            }
        }
        .chartHeight(180)
        .animation(.smooth, value: byCount)
    }

    private var grid: some View {
        func measure(_ c: SpendingRhythm.Cell) -> Decimal { byCount ? Decimal(c.count) : c.amount }
        // Shades follow the largest cell, so a cell twice as dark holds about twice as much.
        let most = rhythm.weekdays.flatMap(\.cells).map { measure($0) }.max() ?? 0
        return Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            GridRow {
                Color.clear.frame(width: 34, height: 1)
                ForEach(0..<6, id: \.self) { Text(hours($0)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            }
            ForEach(rhythm.weekdays) { day in
                GridRow {
                    Text(name(day.weekday)).font(.caption2).foregroundStyle(.secondary).lineLimit(1).frame(width: 34, alignment: .leading)
                    ForEach(0..<6, id: \.self) { band in
                        let place = Place(weekday: day.weekday, band: band), found = day.cells[band]
                        let level = most > 0 && measure(found) > 0 ? min(5, Int((measure(found) / most).double * 5) + 1) : 0
                        Button { withAnimation(.snappy) { cell = cell == place ? nil : place } } label: {
                            RoundedRectangle(cornerRadius: 5).fill(Color.heat(level)).frame(height: 30)
                                .overlay { if cell == place { RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary, lineWidth: 2) } }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(title(place))
                        .accessibilityValue(byCount ? "\(found.count)" : MoneyValue.text(found.amount, currency))
                    }
                }
            }
        }
    }
}

// MARK: Categories over time

struct CategoryTrendSection: View {
    @Environment(\.shortChart) private var short
    @Environment(Store.self) private var store
    var trend: CategoryTrend
    var currency: String
    @State private var picked: Date?
    /// Shows one category on its own, so its months start from the same line.
    @State private var alone: String?

    private struct Bar: Identifiable { var id: String; var month: Date; var amount: Double; var color: Color; var name: String }

    private var visible: [CategoryTrend.Series] {
        let one = trend.series.filter { $0.id == alone }
        return one.isEmpty ? trend.series : one
    }
    private var month: Int? {
        guard let picked else { return nil }
        return trend.months.firstIndex { Calendar.current.isDate($0, equalTo: picked, toGranularity: .month) }
    }
    private var bars: [Bar] {
        visible.flatMap { s in
            trend.months.indices.map { Bar(id: "\(s.id) \($0)", month: trend.months[$0], amount: max(0, s.values[$0].double), color: color(s), name: s.name) }
        }
    }

    var body: some View {
        if trend.series.isEmpty { NoChart() } else {
            let month = self.month
            ChartBlock {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                        if let month {
                            Text(trend.months[month].formatted(.dateTime.month(.wide).year())).foregroundStyle(.secondary)
                            MoneyText(visible.reduce(Decimal(0)) { $0 + $1.values[month] }, currency).fontWeight(.semibold)
                        } else {
                            Text("Average for each month").foregroundStyle(.secondary)
                            MoneyText(visible.reduce(Decimal(0)) { $0 + $1.average }, currency).fontWeight(.semibold)
                        }
                    }
                    .font(.subheadline)
                    chart(month)
                    if !short { Text("Touch a month to read it. Tap a category below to see it alone.").font(.caption).foregroundStyle(.secondary) }
                }
                .chartPadding()
            }
            .sensoryFeedback(.selection, trigger: month)
            .sensoryFeedback(.selection, trigger: alone)
            if short {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) { ForEach(trend.series) { row($0, month) } }.font(.caption).padding(.vertical, 4)
            } else {
                Section { ForEach(trend.series) { row($0, month) } }
            }
        }
    }

    private func color(_ series: CategoryTrend.Series) -> Color { .named(store.db.category(series.categoryID)?.color ?? "gray") }

    private func chart(_ month: Int?) -> some View {
        Chart {
            ForEach(bars) { bar in
                BarMark(x: .value("Month", bar.month, unit: .month), y: .value("Amount", bar.amount))
                    .foregroundStyle(bar.color)
                    .opacity(month == nil || trend.months[month!] == bar.month ? 1 : 0.4)
                    .cornerRadius(2)
                    .accessibilityLabel("\(bar.name), \(bar.month.formatted(.dateTime.month(.wide)))")
            }
            if let one = visible.first, visible.count == 1 {
                RuleMark(y: .value("Average", one.average.double)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            }
        }
        .chartXSelection(value: $picked)
        .moneyAxis()
        .chartHeight(short ? 190 : 240)
        .animation(.smooth, value: alone)
        .animation(.smooth, value: trend)
    }

    private func row(_ series: CategoryTrend.Series, _ month: Int?) -> some View {
        Button { alone = alone == series.id ? nil : series.id } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(color(series)).frame(width: 14, height: 14)
                Text(series.name).lineLimit(1)
                Spacer()
                if !short { MoneyText(month.map { series.values[$0] } ?? series.average, currency).foregroundStyle(.secondary) }
                if alone == series.id { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(Color.income) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(alone == nil || alone == series.id ? 1 : 0.5)
        .accessibilityAddTraits(alone == series.id ? .isSelected : [])
    }
}

// MARK: What changed

struct ChangesSection: View {
    @Environment(\.shortChart) private var short
    @Environment(\.chartScale) private var scale
    @Environment(Store.self) private var store
    var changes: [CategoryChange]
    var entries: [StatEntry]
    var isRunning: Bool
    var currency: String

    var body: some View {
        if changes.isEmpty { NoChart() } else {
            let shown = changes.prefix(!short ? 12 : scale > 1 ? 8 : 4), most = shown.map { abs($0.difference.double) }.max() ?? 1
            ChartBlock(note: isRunning ? "This period is still running, so it is compared with the same number of days of the one before." : nil) {
                HStack(alignment: .top) {
                    KeyFigure(name: "Rose by", color: .expense, amount: changes.reduce(Decimal(0)) { $0 + max($1.difference, 0) }, currency: currency)
                    KeyFigure(name: "Fell by", color: .income, amount: changes.reduce(Decimal(0)) { $0 - min($1.difference, 0) }, currency: currency)
                }
                .padding(.vertical, 4)
            }
            ChartBlock {
                ForEach(shown) { change in
                    NavigationLink { SliceRecords(slice: change.slice, entries: entries, income: false, key: .category) } label: { row(change, most) }
                        .disabled(change.slice.count == 0)
                }
            }
        }
    }

    private func row(_ change: CategoryChange, _ most: Double) -> some View {
        let category = store.db.category(change.slice.categoryID), up = change.difference > 0
        return HStack(spacing: 12) {
            IconBadge(icon: category?.icon ?? "questionmark", color: category?.color ?? "gray", size: 32)
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(change.slice.name).lineLimit(1)
                    Spacer()
                    MoneyText(change.difference, currency, sign: true)
                }
                ChangeBar(fraction: change.difference.double / most, color: up ? .expense : .income).frame(height: 8)
                HStack(spacing: 4) {
                    MoneyText(change.before, currency)
                    Image(systemName: "arrow.right").accessibilityLabel("then")
                    MoneyText(change.slice.amount, currency)
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Grows right from the middle for a rise and left for a fall.
struct ChangeBar: View {
    var fraction: Double
    var color: Color

    var body: some View {
        GeometryReader { geometry in
            let half = geometry.size.width / 2, length = max(2, half * abs(fraction))
            ZStack(alignment: .topLeading) {
                Rectangle().fill(Color(.separator)).frame(width: 1).offset(x: half)
                UnevenRoundedRectangle(topLeadingRadius: fraction < 0 ? 4 : 0, bottomLeadingRadius: fraction < 0 ? 4 : 0,
                                       bottomTrailingRadius: fraction < 0 ? 0 : 4, topTrailingRadius: fraction < 0 ? 0 : 4)
                    .fill(color).frame(width: length).offset(x: fraction < 0 ? half - length : half)
            }
        }
        .animation(.smooth, value: fraction)
        .accessibilityHidden(true)
    }
}

// MARK: Share of income kept

struct KeptSection: View {
    @Environment(\.shortChart) private var short
    var points: [TrendPoint]
    var currency: String
    @State private var picked: Date?

    private struct Month: Identifiable { var point: TrendPoint; var share: Double; var id: Date { point.date } }
    private static let percent = FloatingPointFormatStyle<Double>.Percent().precision(.fractionLength(0))

    /// Months without income have no share.
    private var months: [Month] {
        points.filter { $0.income > 0 }.map { Month(point: $0, share: (($0.income - $0.expense) / $0.income).double) }
    }

    var body: some View {
        let months = self.months
        if months.isEmpty {
            EmptyNote(title: "Nothing to show", icon: "percent", text: "This chart needs at least one month with income.")
        } else {
            let income = points.reduce(Decimal(0)) { $0 + $1.income }, kept = income - points.reduce(Decimal(0)) { $0 + $1.expense }
            let overall = (kept / income).double
            let chosen = picked.flatMap { p in months.first { Calendar.current.isDate($0.id, equalTo: p, toGranularity: .month) } }
            ChartBlock {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(chosen.map { $0.id.formatted(.dateTime.month(.wide).year()) } ?? String(localized: "The whole range")).font(.subheadline).foregroundStyle(.secondary)
                        Text((chosen?.share ?? overall).formatted(Self.percent)).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                    }
                    HStack(alignment: .top) {
                        KeyFigure(name: "Income", amount: chosen?.point.income ?? income, currency: currency)
                        KeyFigure(name: "Balance left", amount: chosen.map { $0.point.income - $0.point.expense } ?? kept, currency: currency)
                    }
                    chart(months, overall, chosen?.id)
                    if !short { Text("Touch a month to read it. Below zero, you spent more than you earned.").font(.caption).foregroundStyle(.secondary) }
                }
                .chartPadding()
            }
            .sensoryFeedback(.selection, trigger: chosen?.id)
        }
    }

    private func chart(_ months: [Month], _ overall: Double, _ chosen: Date?) -> some View {
        // One very bad month must not flatten the others, so bars stop at minus 100%.
        let low = min(0, max(-1, months.map(\.share).min() ?? 0))
        return Chart {
            ForEach(months) { month in
                BarMark(x: .value("Month", month.id, unit: .month), y: .value("Share", max(-1, month.share)))
                    .foregroundStyle(month.share < 0 ? Color.expense : Color.income)
                    .opacity(chosen == nil || chosen == month.id ? 1 : 0.4)
                    .cornerRadius(4)
                    .accessibilityLabel(month.id.formatted(.dateTime.month(.wide).year()))
                    .accessibilityValue(month.share.formatted(Self.percent))
            }
            RuleMark(y: .value("Share", max(-1, overall)))
                .foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                .annotation(position: .top, alignment: .leading) { Text("Overall \(overall.formatted(Self.percent))").font(.caption2).foregroundStyle(.secondary) }
        }
        .chartXSelection(value: $picked)
        .chartYScale(domain: low...1)
        .chartYAxis { AxisMarks(format: Self.percent) }
        .chartHeight(short ? 170 : 220)
        .animation(.smooth, value: points)
    }
}

// MARK: Purchase sizes

struct SizesSection: View {
    @Environment(\.shortChart) private var short
    @AppStorage("hideAmounts") private var hidden = false
    var sizes: PurchaseSizes?
    var currency: String
    @State private var byAmount = false
    @State private var picked: String?

    var body: some View {
        if let sizes {
            let chosen = sizes.bins.first { name($0) == picked }
            ChartBlock {
                Picker("Measure", selection: $byAmount) { Text("Number of purchases").tag(false); Text("Amount").tag(true) }.pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 10) {
                    chart(sizes, chosen)
                    if !short { Text("Tap a bar to see its records.").font(.caption).foregroundStyle(.secondary) }
                }
                .chartPadding()
                if let chosen {
                    NavigationLink { RecordsPage(title: name(chosen), ids: chosen.transactionIDs) } label: {
                        LabeledContent { MoneyText(chosen.amount, currency) } label: {
                            Text(name(chosen))
                            Text(recordCount(chosen.count)).font(.caption)
                        }
                    }
                    .disabled(chosen.count == 0)
                }
            }
            .sensoryFeedback(.selection, trigger: picked)
            if !short { Section {
                LabeledContent("Purchases", value: "\(sizes.count)")
                LabeledContent("Middle purchase") { MoneyText(sizes.median, currency) }
                LabeledContent("Average purchase") { MoneyText(sizes.average, currency) }
            } footer: { Text("Half of your purchases cost less than the middle one, and half cost more.") } }
        } else { NoChart() }
    }

    private func brief(_ value: Decimal) -> String { value.double.formatted(.number.notation(.compactName)) }
    private func name(_ bin: PurchaseSizes.Bin) -> String { bin.to.map { "\(brief(bin.from))–\(brief($0))" } ?? "\(brief(bin.from))+" }

    private func chart(_ sizes: PurchaseSizes, _ chosen: PurchaseSizes.Bin?) -> some View {
        // The bars lie flat, because the names of the ranges are too long to stand side by side.
        Chart(sizes.bins) { bin in
            BarMark(x: .value("Size", byAmount ? bin.amount.double : Double(bin.count)), y: .value("Price", name(bin)), height: .fixed(20))
                .foregroundStyle(Color.expense)
                .opacity(chosen == nil || chosen?.id == bin.id ? 1 : 0.35)
                .cornerRadius(4)
                .annotation(position: .trailing) {
                    if bin.count > 0 {
                        Text(!byAmount ? "\(bin.count)" : hidden ? "••••" : brief(bin.amount.rounded(0))).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .accessibilityLabel(name(bin))
                .accessibilityValue(byAmount ? MoneyValue.text(bin.amount, currency) : "\(bin.count)")
        }
        .chartXAxis(.hidden)
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisValueLabel() } }
        .chartYScale(domain: sizes.bins.map { name($0) })
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { point in
                        guard let frame = proxy.plotFrame, let bin: String = proxy.value(atY: point.y - geometry[frame].minY) else { return }
                        withAnimation(.snappy) { picked = picked == bin ? nil : bin }
                    }
            }
        }
        .frame(height: CGFloat(sizes.bins.count) * 34)
        .animation(.smooth, value: byAmount)
    }
}
