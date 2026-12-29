import Charts
import IRichCore
import SwiftUI

// The live cards that draw a line over time: an exchange rate, a share, and several currencies next to each other.

extension CardKind {
    static let rateChart = CardKind("live.rate", "Exchange rate chart", "How the rate between two currencies moved", icon: "chart.xyaxis.line", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge], isInteractive: true, options: ["range": Quote.Range.month.rawValue]) { RateChartContent(card: $0) }
        .choices { $card in QuoteRangePicker(range: $card.choice("range", Quote.Range.month)) }
        .form { $card in RatePairForm(card: $card) }
        .page { RateChartPage(card: $0) }
        .named { card, db in let pair = card.pair(db.settings.baseCurrency); return "\(pair.from) / \(pair.to)" }
        .figure { RateChartFigure(card: $0) }

    static let stockChart = CardKind("live.stock", "Price chart", "One share, fund, index or coin over time", icon: "chart.line.uptrend.xyaxis.circle", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge], isInteractive: true, options: ["range": Quote.Range.month.rawValue]) { StockChartContent(card: $0) }
        .choices { $card in QuoteRangePicker(range: $card.choice("range", Quote.Range.month)) }
        .form { $card in
            Section { NavigationLink { SymbolPicker(chosen: $card.oneSymbol) } label: { LabeledContent("Shows", value: LiveCenter.shared.fullName(card.symbol)) } } footer: {
                Text("Prices come from Yahoo Finance and can be 15 minutes late or more, depending on the exchange. Only the symbols you follow are sent, never your accounts or amounts.")
            }
        }
        .page { StockChartPage(card: $0) }
        .named { card, _ in LiveCenter.shared.quote(card.symbol, card.choice("range", .month))?.name }

    static let compare = CardKind("live.compare", "Currencies compared", "Which currencies rose and fell against yours", icon: "chart.line.flattrend.xyaxis", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge], isInteractive: true, options: ["range": Quote.Range.quarter.rawValue]) { CompareContent(card: $0) }
        .choices { $card in
            QuoteRangePicker(range: $card.choice("range", Quote.Range.quarter))
            Toggle("Other way round", isOn: $card.flag("turned"))
        }
        .form { $card in
            CompareAgainst(card: $card)
            ChosenRows(title: "Currencies", items: $card.list("currencies", Card.comparedCurrencies), name: { "\($0)  \(Locale.current.localizedString(forCurrencyCode: $0) ?? "")" }) {
                CodePicker(chosen: $card.list("currencies", Card.comparedCurrencies))
            }
            Section {} footer: { Text("The chart shows the first six. Each line starts at zero. A line that rises means that currency now costs more, or with Other way round, that the one you compare with buys more of it.") }
        }
}

extension Card {
    static let comparedCurrencies = ["USD", "EUR", "GBP", "MYR", "JPY"]

    var chartHeight: CGFloat { size == .huge ? 380 : size == .large ? 250 : 150 }
    var symbol: String { text("symbol", Card.usualSymbols[0]) }

    /// The two currencies of a rate chart. The second is the main currency until another is chosen.
    func pair(_ base: String) -> (from: String, to: String) {
        let to = options["to"] ?? base
        return (options["from"] ?? (to == "USD" ? "EUR" : "USD"), to)
    }
}

private extension Binding where Value == Card {
    /// Lets the picker for many symbols choose one.
    var oneSymbol: Binding<[String]> {
        Binding<[String]>(get: { [wrappedValue.symbol] }, set: { new in if let last = new.last { wrappedValue.options["symbol"] = last } })
    }
}

private struct RatePairForm: View {
    @Environment(Store.self) private var store
    @Binding var card: Card

    var body: some View {
        let pair = card.pair(store.db.settings.baseCurrency)
        Section {
            CurrencyPicker(title: "Value of", selection: Binding(get: { pair.from }, set: { card.options["from"] = $0 }))
            CurrencyPicker(title: "Shown in", selection: Binding(get: { pair.to }, set: { card.options["to"] = $0 }))
            Button("Swap", systemImage: "arrow.up.arrow.down") { card.options["from"] = pair.to; card.options["to"] = pair.from }
        } footer: { Text("Rates come from Yahoo Finance and are renewed every minute while the card is on the screen.") }
    }
}

private struct CompareAgainst: View {
    @Environment(Store.self) private var store
    @Binding var card: Card

    var body: some View {
        Section { CurrencyPicker(title: "Compared with", selection: Binding(get: { card.against(store.db.settings.baseCurrency) }, set: { card.options["to"] = $0 })) }
    }
}

extension Card {
    /// What a comparison is counted in. The main currency until another is chosen.
    func against(_ base: String) -> String { options["to"] ?? base }

    /// The other way round from the chart's saved pair.
    mutating func swapPair(_ base: String) {
        let pair = pair(base)
        options["from"] = pair.to
        options["to"] = pair.from
    }
}

// MARK: The chart

/// Short names, so six fit next to each other.
struct RangeBar: View {
    @Binding var range: Quote.Range

    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(Quote.Range.allCases, id: \.self) { Text($0.short).accessibilityLabel(Text($0.title)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }
}

extension Quote.Range {
    var short: LocalizedStringKey {
        switch self { case .day: "1D"; case .week: "5D"; case .month: "1M"; case .quarter: "3M"; case .year: "1Y"; case .years: "5Y" }
    }
    var title: LocalizedStringKey {
        switch self { case .day: "1 day"; case .week: "5 days"; case .month: "1 month"; case .quarter: "3 months"; case .year: "1 year"; case .years: "5 years" }
    }
    /// A date under the chart.
    func label(_ date: Date) -> String {
        switch self {
        case .day: date.formatted(date: .omitted, time: .shortened)
        case .week: date.formatted(.dateTime.weekday(.abbreviated))
        case .month, .quarter: date.formatted(.dateTime.day().month(.abbreviated))
        case .year: date.formatted(.dateTime.month(.abbreviated))
        case .years: date.formatted(.dateTime.year())
        }
    }
    /// The date of the point the user touches.
    func full(_ date: Date) -> String {
        self == .day || self == .week ? date.formatted(.dateTime.day().month(.abbreviated).hour().minute()) : date.formatted(.dateTime.day().month(.abbreviated).year())
    }
}

/// Saves the range on the card, so it stays when the app opens again.
private struct CardRange: View {
    @Environment(\.cardBoard) private var board
    var card: Card
    var usual: Quote.Range
    var body: some View {
        if let board { RangeBar(range: board.binding(card).choice("range", usual)) }
    }
}

/// The price with its change, and a line that shows the price of any moment under the finger.
private struct PriceChart: View {
    var quote: Quote
    var range: Quote.Range
    var unit: String
    var height: CGFloat
    @State private var picked: Int?

    var body: some View {
        let points = quote.points
        let chosen = picked.flatMap { points.isEmpty ? nil : min(max($0, 0), points.count - 1) }
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: quote.text(chosen.map { points[$0].price } ?? quote.price)).font(.system(.title2, design: .rounded).weight(.semibold)).monospacedDigit()
                Text(verbatim: unit).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let chosen { Text(verbatim: range.full(points[chosen].date)).font(.subheadline).foregroundStyle(.secondary) } else if let share = quote.share { ShareText(share: share).font(.subheadline.weight(.medium)) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityElement(children: .combine)
            if points.count > 1 { chart(points, chosen).frame(height: height) }
        }
    }

    private func chart(_ points: [Quote.Point], _ chosen: Int?) -> some View {
        let prices = points.map(\.price) + (quote.before.map { [$0] } ?? [])
        let low = prices.min() ?? 0, high = prices.max() ?? 1, room = max((high - low) * 0.08, abs(high) * 0.0001, 0.0000001)
        let last = points.count - 1
        return Chart {
            // Points are placed by their order, so nights and weekends leave no gap.
            ForEach(Array(points.enumerated()), id: \.offset) { i, point in
                AreaMark(x: .value("Time", i), yStart: .value("Price", low - room), yEnd: .value("Price", point.price))
                    .foregroundStyle(LinearGradient(colors: [quote.tint.opacity(0.18), quote.tint.opacity(0.02)], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Time", i), y: .value("Price", point.price)).foregroundStyle(quote.tint).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            if let before = quote.before { RuleMark(y: .value("Price", before)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3])) }
            if let chosen {
                RuleMark(x: .value("Time", chosen)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1))
                PointMark(x: .value("Time", chosen), y: .value("Price", points[chosen].price)).foregroundStyle(quote.tint).symbolSize(70)
            }
        }
        .chartXSelection(value: $picked)
        .chartXScale(domain: 0...last)
        .chartYScale(domain: (low - room)...(high + room))
        .chartXAxis {
            AxisMarks(values: last < 6 ? [last / 2] : [last / 6, last / 2, last * 5 / 6]) { value in
                if let i = value.as(Int.self), points.indices.contains(i) { AxisValueLabel(centered: false, anchor: .top) { Text(verbatim: range.label(points[i].date)) } }
            }
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { value in
                AxisGridLine()
                if let price = value.as(Double.self) { AxisValueLabel { Text(verbatim: quote.text(price)) } }
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
        .accessibilityLabel("Chart")
        .accessibilityValue(Text("Low \(quote.text(low))") + Text(verbatim: ", ") + Text("High \(quote.text(high))"))
    }
}

/// A card's chart in each of its sizes.
private struct ChartFace: View {
    @Environment(\.isCardPreview) private var isPreview
    var card: Card
    var quote: Quote?
    var unit: String
    var key: String

    var body: some View {
        let range = card.choice("range", Quote.Range.month)
        VStack(alignment: .leading, spacing: 10) {
            if let quote {
                if card.isSmall {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: quote.priceText).font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        HStack(spacing: 6) { if let share = quote.share { ShareText(share: share) }; Text(range.title).foregroundStyle(.secondary) }.font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .accessibilityElement(children: .combine)
                    if quote.points.count > 1 { PriceLine(quote: quote).frame(minHeight: 30) }
                    if card.isTall, let low = quote.points.map(\.price).min(), let high = quote.points.map(\.price).max() {
                        VStack(alignment: .leading, spacing: 3) { Text("Low \(quote.text(low))"); Text("High \(quote.text(high))") }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                } else {
                    PriceChart(quote: quote, range: range, unit: unit, height: card.chartHeight)
                }
            } else if !card.isSmall { Color.clear.frame(height: card.chartHeight) }
            if !card.isSmall, !isPreview { CardRange(card: card, usual: .month) }
            if !card.isSmall || quote == nil { LiveStatus(keys: [key]) }
        }
    }
}

/// Lowest, highest and usual price of the range.
private struct PriceFacts: View {
    var quote: Quote
    var body: some View {
        let prices = quote.points.map(\.price)
        if let low = prices.min(), let high = prices.max() {
            LabeledContent("Lowest", value: quote.text(low))
            LabeledContent("Highest", value: quote.text(high))
            LabeledContent("Average", value: quote.text(prices.reduce(0, +) / Double(prices.count)))
        }
    }
}

// MARK: One exchange rate

private struct RateChartContent: View {
    @Environment(Store.self) private var store
    @Environment(\.isCardPreview) private var isPreview
    @Environment(\.cardBoard) private var board
    var card: Card

    var body: some View {
        let live = LiveCenter.source(isPreview), pair = isPreview ? (from: "USD", to: "SGD") : card.pair(store.db.settings.baseCurrency), range = card.choice("range", Quote.Range.month)
        VStack(alignment: .leading, spacing: 8) {
            ChartFace(card: card, quote: live.rate(pair.from, pair.to, range), unit: "\(pair.to) / 1 \(pair.from)", key: live.pairKey(pair.from, pair.to, range))
            if !card.isSmall, !isPreview, let board {
                Button { board.change(card) { $0.swapPair(store.db.settings.baseCurrency) } } label: {
                    Text("Show 1 \(pair.to) in \(pair.from)").font(.footnote.weight(.medium))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("swap-rate")
            }
        }
            .keepsLoading([pair.from, pair.to, range.rawValue], every: 60, unless: isPreview) { await live.loadRates([pair.from], pair.to, range) }
    }
}

private struct RateChartFigure: View {
    @Environment(Store.self) private var store
    var card: Card

    var body: some View {
        let live = LiveCenter.shared, pair = card.pair(store.db.settings.baseCurrency), quote = live.rate(pair.from, pair.to, .day)
        HStack(spacing: 5) { if let quote { Text(verbatim: quote.priceText).monospacedDigit(); if let share = quote.share { ShareText(share: share) } } }
            .keepsLoading([pair.from, pair.to], every: 60) { await live.loadRates([pair.from], pair.to, .day) }
    }
}

private struct RateChartPage: View {
    @Environment(Store.self) private var store
    var card: Card
    @State private var range: Quote.Range
    @State private var isTurned = false

    init(card: Card) { self.card = card; _range = State(initialValue: card.choice("range", .month)) }

    var body: some View {
        let saved = card.pair(store.db.settings.baseCurrency), live = LiveCenter.shared, pair = isTurned ? (from: saved.to, to: saved.from) : saved, quote = live.rate(pair.from, pair.to, range)
        List { Group {
            Section {
                RangeBar(range: $range)
                if let quote { PriceChart(quote: quote, range: range, unit: "\(pair.to) / 1 \(pair.from)", height: 280).padding(.vertical, 6) }
            } footer: { LiveStatus(keys: [live.pairKey(pair.from, pair.to, range)]) }
            if let quote {
                Section { PriceFacts(quote: quote) }
                Section {
                    ForEach([1, 10, 100, 1000], id: \.self) { amount in
                        LabeledContent { Text(verbatim: "\((Double(amount) * quote.price).formatted(.number.precision(.significantDigits(1...6)))) \(pair.to)").monospacedDigit() } label: { Text(verbatim: "\(amount.formatted()) \(pair.from)") }
                    }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .refreshable { await live.loadRates([pair.from], pair.to, range, isAsked: true) }
        .keepsLoading([pair.from, pair.to, range.rawValue], every: 60) { await live.loadRates([pair.from], pair.to, range) }
        .navigationTitle(Text(verbatim: "\(pair.from) / \(pair.to)")).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Other way round", systemImage: "arrow.left.arrow.right") { isTurned.toggle() }.accessibilityIdentifier("swap-page") }
    }
}

// MARK: One share

private struct StockChartContent: View {
    @Environment(\.isCardPreview) private var isPreview
    var card: Card

    var body: some View {
        let live = LiveCenter.source(isPreview), symbol = isPreview ? Card.usualSymbols[0] : card.symbol, range = card.choice("range", Quote.Range.month), quote = live.quote(symbol, range)
        ChartFace(card: card, quote: quote, unit: quote?.currency ?? "", key: LiveCenter.quoteKey(symbol, range))
            .keepsLoading([symbol, range.rawValue], every: 60, unless: isPreview) { await live.loadQuotes([symbol], range) }
    }
}

private struct StockChartPage: View {
    var card: Card
    @State private var range: Quote.Range

    init(card: Card) { self.card = card; _range = State(initialValue: card.choice("range", .month)) }

    var body: some View {
        let live = LiveCenter.shared, symbol = card.symbol, quote = live.quote(symbol, range)
        List { Group {
            Section {
                RangeBar(range: $range)
                if let quote { PriceChart(quote: quote, range: range, unit: quote.currency, height: 280).padding(.vertical, 6) }
            } footer: { LiveStatus(keys: [LiveCenter.quoteKey(symbol, range)]) }
            if let quote { Section { PriceFacts(quote: quote) } }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .refreshable { await live.loadQuotes([symbol], range, isAsked: true) }
        .keepsLoading([symbol, range.rawValue], every: 60) { await live.loadQuotes([symbol], range) }
        .navigationTitle(Text(verbatim: quote?.name ?? symbol)).navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Several currencies

private struct CompareContent: View {
    @Environment(Store.self) private var store
    @Environment(\.isCardPreview) private var isPreview
    var card: Card
    @State private var picked: Date?

    private struct Line: Identifiable {
        var id: String
        var color: Color
        var points: [Quote.Point]
        /// The change since the start, now or at the date under the finger.
        func share(at date: Date?) -> Double { (date.flatMap { d in points.last { $0.date <= d } ?? points.first } ?? points.last)?.price ?? 0 }
    }

    var body: some View {
        let live = LiveCenter.source(isPreview), base = isPreview ? "SGD" : card.against(store.db.settings.baseCurrency), range = card.choice("range", Quote.Range.quarter), isTurned = card.flag("turned") && !isPreview
        let codes = Array((isPreview ? Card.comparedCurrencies : card.list("currencies", Card.comparedCurrencies)).filter { $0 != base }.prefix(card.isSmall && !card.isTall ? 3 : 6))
        let lines = codes.enumerated().compactMap { i, code -> Line? in
            guard let points = live.rate(isTurned ? base : code, isTurned ? code : base, range)?.points, let first = points.first?.price, first > 0, points.count > 1 else { return nil }
            return Line(id: code, color: Color.series[i], points: points.map { Quote.Point(date: $0.date, price: $0.price / first - 1) })
        }
        VStack(alignment: .leading, spacing: 10) {
            if !card.isSmall {
                Group { if isTurned { Text("What 1 \(base) buys") } else { Text("What 1 costs in \(base)") } }.font(.caption).foregroundStyle(.secondary)
            }
            if codes.isEmpty { Text("Choose what to follow in this card's options.").font(.footnote).foregroundStyle(.secondary) }
            if !lines.isEmpty {
                if !card.isSmall, let picked { Text(verbatim: range.full(picked)).font(.subheadline).foregroundStyle(.secondary) }
                chart(lines, range).frame(height: card.isTall ? 130 : card.isSmall ? 50 : card.chartHeight)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .leading), count: card.isSmall ? 1 : 3), alignment: .leading, spacing: card.isSmall ? 3 : 8) {
                    ForEach(lines) { line in
                        HStack(spacing: 5) {
                            Capsule().fill(line.color).frame(width: 12, height: 4)
                            Text(verbatim: line.id).fontWeight(.medium)
                            ShareText(share: line.share(at: picked))
                        }
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if !card.isSmall {
                if !isPreview { CardRange(card: card, usual: .quarter) }
                LiveStatus(keys: codes.map { live.pairKey(isTurned ? base : $0, isTurned ? $0 : base, range) })
            }
        }
        .keepsLoading(codes + [base, range.rawValue, isTurned ? "turned" : ""], every: 60, unless: isPreview) { await live.load(codes.map { RatePair(isTurned ? base : $0, isTurned ? $0 : base) }, range) }
    }

    @ViewBuilder private func chart(_ lines: [Line], _ range: Quote.Range) -> some View {
        let start = lines.compactMap(\.points.first?.date).min() ?? .now, end = lines.compactMap(\.points.last?.date).max() ?? .now
        let shares = lines.flatMap { $0.points.map(\.price) }, low = min(shares.min() ?? 0, 0), high = max(shares.max() ?? 0, 0), room = max((high - low) * 0.06, 0.0005)
        let plot = Chart {
            RuleMark(y: .value("Change", 0)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1))
            ForEach(lines) { line in
                ForEach(line.points, id: \.date) { point in
                    LineMark(x: .value("Time", point.date), y: .value("Change", point.price), series: .value("Currency", line.id))
                        .foregroundStyle(line.color).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            if let picked { RuleMark(x: .value("Time", picked)).foregroundStyle(Color.secondary.opacity(0.4)).lineStyle(StrokeStyle(lineWidth: 1)) }
        }
        .chartXScale(domain: start...max(end, start.addingTimeInterval(1)))
        .chartYScale(domain: (low - room)...(high + room))
        .chartLegend(.hidden)
        if card.isSmall {
            plot.chartXAxis(.hidden).chartYAxis(.hidden).allowsHitTesting(false).accessibilityHidden(true)
        } else {
            let length = end.timeIntervalSince(start)
            plot
                .chartXSelection(value: $picked)
                .chartXAxis {
                    AxisMarks(values: [1.0 / 6, 0.5, 5.0 / 6].map { start.addingTimeInterval(length * $0) }) { value in
                        if let date = value.as(Date.self) { AxisValueLabel(centered: false, anchor: .top) { Text(verbatim: range.label(date)) } }
                    }
                }
                .chartYAxis {
                    AxisMarks(values: steps(low - room, high + room)) { value in
                        AxisGridLine()
                        if let share = value.as(Double.self) { AxisValueLabel { Text(verbatim: share.formatted(.percent.precision(.fractionLength(0...2)))) } }
                    }
                }
                .accessibilityLabel("Chart")
        }
    }

    /// Round shares for the axis, always with zero among them. The automatic ones can leave only zero.
    private func steps(_ low: Double, _ high: Double) -> [Double] {
        let step = [0.0005, 0.001, 0.002, 0.005, 0.01, 0.02, 0.05, 0.1, 0.2, 0.5, 1, 2, 5].first { (high - low) / $0 <= 5 } ?? 10
        return (Int((low / step).rounded(.up))...Int((high / step).rounded(.down))).map { Double($0) * step }
    }
}
