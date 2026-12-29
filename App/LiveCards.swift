import Charts
import IRichCore
import SwiftUI

// What the cards with outside information show: the time, shares, news, weather, exchange rates, storage and countdowns.
// The frame around them, with its title, menu, size and fold, belongs to the page.

enum LiveKind: String, Codable, CaseIterable, Identifiable {
    case clock, stocks, news, weather, rates, storage, countdown
    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .clock: "Clock"
        case .stocks: "Stock prices"
        case .news: "News"
        case .weather: "Weather"
        case .rates: "Exchange rates"
        case .storage: "Storage"
        case .countdown: "Countdown"
        }
    }
    var summary: LocalizedStringKey {
        switch self {
        case .clock: "The time here and in other cities"
        case .stocks: "Shares, funds, indexes and coins you follow"
        case .news: "Headlines, or news about a topic you choose"
        case .weather: "Now and the next days, in a town you choose"
        case .rates: "What other currencies cost today"
        case .storage: "Free space on this device, and what iRich uses"
        case .countdown: "Days until a date, such as payday or a trip"
        }
    }
    var icon: String {
        switch self {
        case .clock: "clock"
        case .stocks: "chart.line.uptrend.xyaxis"
        case .news: "newspaper"
        case .weather: "cloud.sun"
        case .rates: "dollarsign.arrow.circlepath"
        case .storage: "internaldrive"
        case .countdown: "hourglass"
        }
    }
    var hasOptions: Bool { self != .storage }
}

/// What each card was set to show. Kept on this device, not with the records.
struct LiveOptions: Codable, Hashable {
    var zones = ["Europe/London", "America/New_York", "Asia/Tokyo"]
    var showsSeconds = false
    var symbols = ["^STI", "^GSPC", "AAPL", "BTC-USD"]
    var range = Quote.Range.day
    var topic = ""
    var town = Town.singapore
    var currencies = ["USD", "EUR", "MYR"]
    var name = ""
    var date = Calendar.current.date(byAdding: .month, value: 1, to: Calendar.current.startOfDay(for: Date())) ?? Date()

    init() {}
    /// Reads each choice by itself, so one that is missing or unknown doesn't lose the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? standard }
        zones = read(.zones, zones); showsSeconds = read(.showsSeconds, showsSeconds)
        symbols = read(.symbols, symbols); range = read(.range, range)
        topic = read(.topic, topic); town = read(.town, town); currencies = read(.currencies, currencies)
        name = read(.name, name); date = read(.date, date)
    }
}

// MARK: Reading from the internet

/// Keeps the last answer of each source, so a card has something to show at once and without a connection.
@MainActor @Observable
final class LiveCenter {
    static let shared = LiveCenter()

    private struct Saved: Codable {
        var quotes: [String: Quote] = [:]
        var news: [String: [Headline]] = [:]
        var weather: [String: Weather] = [:]
        var times: [String: Date] = [:]
    }
    private var saved: Saved
    private(set) var failed: Set<String> = []
    @ObservationIgnored private var loading: Set<String> = []
    private let isDemo: Bool

    private static let file = URL.cachesDirectory.appending(path: "live.json")
    private nonisolated static let session: URLSession = {
        // Nothing is kept between visits, so the sources can't follow the user with cookies.
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 15
        // Yahoo turns away requests without a browser's name.
        settings.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]
        return URLSession(configuration: settings)
    }()

    private init() {
        let isDemo = ProcessInfo.processInfo.arguments.contains("-demo")
        self.isDemo = isDemo
        saved = isDemo ? Saved() : (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) } ?? Saved()
        // Old answers for things no longer followed would pile up.
        for (key, time) in saved.times where time < Date().addingTimeInterval(-14 * 86400) {
            saved.times[key] = nil; saved.quotes[key] = nil; saved.news[key] = nil; saved.weather[key] = nil
        }
        if isDemo { fillDemo() }
    }

    nonisolated static func quoteKey(_ symbol: String, _ range: Quote.Range) -> String { "quote|\(symbol)|\(range.rawValue)" }
    nonisolated static func newsKey(_ topic: String) -> String { "news|\(topic)" }

    func quote(_ symbol: String, _ range: Quote.Range) -> Quote? { saved.quotes[Self.quoteKey(symbol, range)] }
    func news(_ topic: String) -> [Headline]? { saved.news[Self.newsKey(topic)] }
    func weather(_ town: Town) -> Weather? { saved.weather["weather|" + town.id] }
    func time(_ key: String) -> Date? { saved.times[key] }

    func loadQuotes(_ symbols: [String], _ range: Quote.Range) async {
        await withTaskGroup(of: Void.self) { group in
            for symbol in symbols {
                group.addTask { await self.load(Self.quoteKey(symbol, range), Quote.link(symbol, range), age: 50, into: \.quotes, Quote.read) }
            }
        }
    }

    func loadNews(_ topic: String) async {
        let region = Locale.current.region?.identifier ?? "SG"
        await load(Self.newsKey(topic), Headline.feed(topic: topic, region: region, chinese: isChinese), age: 590, into: \.news) { Array(try Headline.read($0).prefix(30)) }
    }

    func loadWeather(_ town: Town) async { await load("weather|" + town.id, Weather.link(town), age: 1700, into: \.weather, Weather.read) }

    var isChinese: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true }

    func search(_ text: String) async throws -> [SymbolMatch] {
        guard let url = SymbolMatch.link(text) else { return [] }
        return try SymbolMatch.read(await Self.fetch(url))
    }

    func towns(_ text: String) async throws -> [Town] {
        guard let url = Town.link(text, chinese: isChinese) else { return [] }
        return try Town.read(await Self.fetch(url))
    }

    private nonisolated static func fetch(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }

    /// Asks again only when the last answer is older than `age` seconds. A failure keeps the last answer.
    private func load<Value>(_ key: String, _ url: URL?, age: TimeInterval, into place: WritableKeyPath<Saved, [String: Value]>, _ read: @Sendable (Data) throws -> Value) async {
        guard !isDemo, !loading.contains(key) else { return }
        if !failed.contains(key), let last = saved.times[key], abs(last.timeIntervalSinceNow) < age { return }
        guard let url else { failed.insert(key); return }
        loading.insert(key)
        defer { loading.remove(key) }
        do {
            let value = try read(await Self.fetch(url))
            saved[keyPath: place][key] = value
            saved.times[key] = Date()
            failed.remove(key)
            try? JSONEncoder().encode(saved).write(to: Self.file, options: .atomic)
        } catch {
            // A card that left the screen stops its request, which is not a failure.
            if !Task.isCancelled { failed.insert(key) }
        }
    }

    /// Made-up answers for the pictures and tests, which must not depend on a connection.
    private func fillDemo() {
        let now = Date()
        func add(_ symbol: String, _ name: String, _ currency: String, _ price: Double, _ share: Double) {
            let before = price / (1 + share)
            let points = (0...40).map { i -> Quote.Point in
                let x = Double(i) / 40
                return Quote.Point(date: now.addingTimeInterval((x - 1) * 21600), price: before + (price - before) * x + before * 0.004 * sin(x * 17) * (1 - x))
            }
            for range in Quote.Range.allCases {
                saved.quotes[Self.quoteKey(symbol, range)] = Quote(symbol: symbol, name: name, currency: currency, price: price, before: before, time: now, points: points)
                saved.times[Self.quoteKey(symbol, range)] = now
            }
        }
        add("^STI", "Sample Index", "SGD", 4100.2, 0.0042)
        add("^GSPC", "Sample 500", "USD", 7000.5, -0.0031)
        add("AAPL", "Sample Fruit Inc.", "USD", 250.1, 0.0127)
        add("BTC-USD", "Sample Coin", "USD", 100_250, -0.0214)
        add("USDSGD=X", "USD/SGD", "SGD", 1.2904, 0.0011)
        add("EURSGD=X", "EUR/SGD", "SGD", 1.5012, -0.0023)
        add("MYRSGD=X", "MYR/SGD", "SGD", 0.3105, 0.0008)
        saved.news[Self.newsKey("")] = ["Sample headline about interest rates and savings", "Sample headline about train fares next year", "Sample headline about a new hawker centre", "Sample headline about travel in the holidays", "Sample headline about shares"].enumerated().map {
            Headline(title: $1, source: "Sample News", link: URL(string: "https://example.com/\($0)")!, date: now.addingTimeInterval(Double($0) * -2700 - 600))
        }
        saved.times[Self.newsKey("")] = now
        let c = Calendar.current, format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"
        saved.weather["weather|" + Town.singapore.id] = Weather(now: 29, code: 2, isDay: true, days: [2, 61, 95, 3, 0].enumerated().map {
            Weather.Day(date: format.string(from: c.date(byAdding: .day, value: $0, to: now)!), code: $1, high: 32 - Double($0 % 3), low: 25)
        })
        saved.times["weather|" + Town.singapore.id] = now
    }
}

// MARK: Card contents

/// The inside of a card. `isSmall` is a card of half the page's width.
struct LiveContent: View {
    var kind: LiveKind
    var options: LiveOptions
    var isSmall = false

    var body: some View {
        Group {
            switch kind {
            case .clock: ClockContent(options: options, isSmall: isSmall)
            case .stocks: StocksContent(symbols: options.symbols, range: options.range, isSmall: isSmall)
            case .news: NewsContent(topic: options.topic, isSmall: isSmall)
            case .weather: WeatherContent(town: options.town, isSmall: isSmall)
            case .rates: RatesContent(currencies: options.currencies, isSmall: isSmall)
            case .storage: StorageContent(isSmall: isSmall)
            case .countdown: CountdownContent(options: options, isSmall: isSmall)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("live-\(kind.rawValue)")
    }
}

private extension View {
    /// Loads now, and again every so often while the card is on the screen.
    func keepsLoading<ID: Equatable>(_ id: ID, every seconds: Double, _ load: @escaping @MainActor () async -> Void) -> some View {
        task(id: id) {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }
}

/// Says when the figures are from, and when the last try to renew them failed.
private struct LiveStatus: View {
    var keys: [String]

    var body: some View {
        let live = LiveCenter.shared, oldest = keys.compactMap(live.time).min(), hasFailed = keys.contains(where: live.failed.contains)
        HStack(spacing: 4) {
            if hasFailed { Image(systemName: "wifi.exclamationmark") }
            if let oldest {
                let time = Calendar.current.isDateInToday(oldest) ? oldest.formatted(date: .omitted, time: .shortened) : oldest.formatted(.dateTime.day().month().hour().minute())
                if hasFailed { Text("Couldn't update since \(time)") } else { Text("Updated \(time)") }
            } else if hasFailed { Text("Couldn't connect") } else { Text("Loading") }
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct ClockContent: View {
    var options: LiveOptions
    var isSmall: Bool

    var body: some View {
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: options.showsSeconds ? 1 : 60)) { line in
            let now = line.date, here = TimeZone.current, minutes = Date.FormatStyle.dateTime.hour().minute()
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(now.formatted(options.showsSeconds ? minutes.second() : minutes))
                        .font(.system(isSmall ? .title2 : .largeTitle, design: .rounded).weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text(now.formatted(.dateTime.weekday(.wide).day().month())).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                ForEach(options.zones.prefix(isSmall ? 2 : 6), id: \.self) { id in
                    if let zone = TimeZone(identifier: id) { row(zone, now, here) }
                }
            }
        }
    }

    private func row(_ zone: TimeZone, _ now: Date, _ here: TimeZone) -> some View {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = zone
        let hours = Clock.ahead(zone, of: here, at: now), shift = Clock.dayShift(zone, from: here, at: now)
        let day = shift > 0 ? String(localized: "Tomorrow") : shift < 0 ? String(localized: "Yesterday") : String(localized: "Today")
        let gap = (hours < 0 ? "-" : "+") + abs(hours).formatted(.number.precision(.fractionLength(0...2)))
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: zone.city).lineLimit(1)
                Text("\(day), \(gap) h").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(now.formatted(style)).fontWeight(.medium).monospacedDigit()
        }
        .font(isSmall ? .caption : .subheadline)
        .accessibilityElement(children: .combine)
    }
}

extension TimeZone {
    /// "Asia/Ho_Chi_Minh" as "Ho Chi Minh".
    var city: String { (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ") }
}

private struct PriceLine: View {
    var quote: Quote

    var body: some View {
        let prices = quote.points.map(\.price) + (quote.before.map { [$0] } ?? [])
        let low = prices.min() ?? 0, high = prices.max() ?? 1, room = max((high - low) * 0.08, abs(high) * 0.0001, 0.000001)
        Chart {
            // Points are placed by their order, so nights and weekends leave no gap.
            ForEach(Array(quote.points.enumerated()), id: \.offset) { i, point in
                LineMark(x: .value("Time", i), y: .value("Price", point.price)).foregroundStyle(quote.tint).lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            if let before = quote.before { RuleMark(y: .value("Price", before)).foregroundStyle(Color.secondary.opacity(0.5)).lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3])) }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
        .chartYScale(domain: (low - room)...(high + room))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private extension Quote {
    var tint: Color { change ?? 0 < 0 ? .expense : .income }
    var priceText: String { price.formatted(.number.precision(.fractionLength(abs(price) < 10 ? 4 : 2))) }
}

/// A percentage with an arrow, so a rise and a fall differ by more than their colour.
private struct ShareText: View {
    var share: Double
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: share > 0 ? "arrow.up.right" : share < 0 ? "arrow.down.right" : "equal").font(.caption2.bold())
            Text(abs(share).formatted(.percent.precision(.fractionLength(2)))).monospacedDigit()
        }
        .foregroundStyle(share < 0 ? Color.expense : Color.income)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((share < 0 ? "-" : "+") + abs(share).formatted(.percent.precision(.fractionLength(2))))
    }
}

/// One line with a name, a small chart, the price and its change.
private struct QuoteRow: View {
    var title: String
    var detail: String
    var quote: Quote?
    var isSmall: Bool

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).fontWeight(.medium).lineLimit(1)
                if !isSmall { Text(verbatim: detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !isSmall, let quote, quote.points.count > 1 { PriceLine(quote: quote).frame(width: 76, height: 30) }
            VStack(alignment: .trailing, spacing: 1) {
                Text(verbatim: quote?.priceText ?? "–").monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                if let share = quote?.share { ShareText(share: share).font(.caption2.weight(.medium)) }
            }
            .frame(minWidth: isSmall ? 0 : 76, alignment: .trailing)
        }
        .font(isSmall ? .caption : .subheadline)
        .accessibilityElement(children: .combine)
    }
}

private struct StocksContent: View {
    var symbols: [String]
    var range: Quote.Range
    var isSmall: Bool

    var body: some View {
        let shown = Array(symbols.prefix(isSmall ? 3 : 12)), live = LiveCenter.shared
        VStack(alignment: .leading, spacing: isSmall ? 8 : 10) {
            if shown.isEmpty { Text("Choose what to follow in this card's options.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(shown, id: \.self) { symbol in
                let quote = live.quote(symbol, range)
                QuoteRow(title: symbol, detail: [quote?.name, quote?.currency].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), quote: quote, isSmall: isSmall)
            }
            if !shown.isEmpty { LiveStatus(keys: shown.map { LiveCenter.quoteKey($0, range) }) }
        }
        .keepsLoading(shown + [range.rawValue], every: 60) { await live.loadQuotes(shown, range) }
    }
}

private struct RatesContent: View {
    @Environment(Store.self) private var store
    var currencies: [String]
    var isSmall: Bool

    var body: some View {
        let base = store.db.settings.baseCurrency, live = LiveCenter.shared
        let shown = Array(currencies.filter { $0 != base }.prefix(isSmall ? 3 : 12)), pairs = shown.map { "\($0)\(base)=X" }
        VStack(alignment: .leading, spacing: isSmall ? 8 : 10) {
            if shown.isEmpty { Text("Choose what to follow in this card's options.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(Array(zip(shown, pairs)), id: \.0) { code, pair in
                QuoteRow(title: "1 \(code)", detail: Locale.current.localizedString(forCurrencyCode: code) ?? code, quote: live.quote(pair, .day), isSmall: isSmall)
            }
            if !shown.isEmpty {
                HStack(spacing: 4) { Text(verbatim: "\(base) ·"); LiveStatus(keys: pairs.map { LiveCenter.quoteKey($0, .day) }) }.font(.caption2).foregroundStyle(.secondary)
            }
        }
        .keepsLoading(pairs, every: 60) { await live.loadQuotes(pairs, .day) }
    }
}

private struct NewsContent: View {
    @Environment(\.openURL) private var openURL
    var topic: String
    var isSmall: Bool

    var body: some View {
        let live = LiveCenter.shared, news = live.news(topic) ?? []
        VStack(alignment: .leading, spacing: isSmall ? 8 : 12) {
            ForEach(news.prefix(isSmall ? 2 : 5)) { item in
                Button { openURL(item.link) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: item.title).font(isSmall ? .caption : .subheadline).lineLimit(isSmall ? 3 : 2).multilineTextAlignment(.leading).foregroundStyle(Color.primary)
                        HStack(spacing: 4) {
                            Text(verbatim: item.source).lineLimit(1)
                            if let date = item.date { Text(verbatim: "· " + date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))).lineLimit(1).layoutPriority(1) }
                        }
                        .font(.caption2).foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityHint("Opens in your browser")
            }
            if news.isEmpty, live.time(LiveCenter.newsKey(topic)) != nil { Text("No news about this topic.").font(.footnote).foregroundStyle(.secondary) }
            LiveStatus(keys: [LiveCenter.newsKey(topic)])
        }
        .keepsLoading(topic, every: 600) { await live.loadNews(topic) }
    }
}

private struct WeatherContent: View {
    var town: Town
    var isSmall: Bool

    var body: some View {
        let live = LiveCenter.shared
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: town.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if let weather = live.weather(town) {
                HStack(spacing: 12) {
                    Image(systemName: Weather.icon(weather.code, isDay: weather.isDay)).symbolRenderingMode(.multicolor).font(isSmall ? .title2 : .largeTitle).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(degrees(weather.now)).font(.system(isSmall ? .title2 : .title, design: .rounded).weight(.bold))
                        Text(verbatim: Weather.words(weather.code)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    if !isSmall, let today = weather.days.first {
                        Spacer()
                        Text(verbatim: "\(degrees(today.low)) – \(degrees(today.high))").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                if !isSmall {
                    HStack {
                        ForEach(weather.days.dropFirst()) { day in
                            VStack(spacing: 5) {
                                Text(verbatim: weekday(day.date)).font(.caption2).foregroundStyle(.secondary)
                                Image(systemName: Weather.icon(day.code)).symbolRenderingMode(.multicolor).frame(height: 20)
                                Text(degrees(day.high)).font(.caption.weight(.medium))
                                Text(degrees(day.low)).font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: "\(weekday(day.date)), \(Weather.words(day.code)), \(degrees(day.high)), \(degrees(day.low))"))
                        }
                    }
                }
            }
            LiveStatus(keys: ["weather|" + town.id])
        }
        .keepsLoading(town, every: 1800) { await live.loadWeather(town) }
    }

    /// In the units the iPhone uses.
    private func degrees(_ celsius: Double) -> String {
        Measurement(value: celsius, unit: UnitTemperature.celsius).formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))))
    }

    private func weekday(_ day: String) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX"); format.dateFormat = "yyyy-MM-dd"
        return format.date(from: day)?.formatted(.dateTime.weekday(.abbreviated)) ?? day
    }
}

private struct StorageContent: View {
    var isSmall: Bool
    @State private var space: Space?

    private struct Space: Sendable {
        var free: Int64, total: Int64, mine: Int64

        static func read() -> Space? {
            let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
            guard let values = try? URL.homeDirectory.resourceValues(forKeys: keys), let total = values.volumeTotalCapacity, total > 0 else { return nil }
            var mine: Int64 = 0
            for folder in [URL.documentsDirectory, .libraryDirectory] {
                let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
                while let file = files?.nextObject() as? URL { mine += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0) }
            }
            return Space(free: values.volumeAvailableCapacityForImportantUsage ?? 0, total: Int64(total), mine: mine)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let space {
                let used = Double(space.total - space.free) / Double(space.total)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(size(space.free)) free").font(isSmall ? .headline : .title3.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text("of \(size(space.total))").font(.caption).foregroundStyle(.secondary)
                }
                ProgressView(value: min(max(used, 0), 1)).tint(used > 0.9 ? .red : Layout.shared.accentColor)
                    .accessibilityLabel("Storage used")
                Text("iRich uses \(size(space.mine))").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            } else { Text("Loading").font(.caption).foregroundStyle(.secondary) }
        }
        .keepsLoading(0, every: 60) { space = await Task.detached { Space.read() }.value }
    }

    private func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
}

private struct CountdownContent: View {
    var options: LiveOptions
    var isSmall: Bool

    var body: some View {
        // Checked every minute, so the count changes at midnight.
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: 60)) { line in
            let days = Clock.daysUntil(options.date, now: line.date, .current)
            VStack(alignment: .leading, spacing: 2) {
                if !options.name.isEmpty { Text(verbatim: options.name).font(.subheadline.weight(.medium)).lineLimit(1) }
                Group {
                    if days == 0 { Text("Today") } else if days == 1 { Text("Tomorrow") } else if days == -1 { Text("Yesterday") } else if days > 0 { Text("In \(days) days") } else { Text("\(-days) days ago") }
                }
                .font(.system(isSmall ? .title2 : .largeTitle, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text(options.date.formatted(date: .complete, time: .omitted)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

// MARK: Options

/// The rows that change what a card shows, for a Form or List.
struct LiveOptionRows: View {
    var kind: LiveKind
    @Binding var options: LiveOptions

    var body: some View {
        switch kind {
        case .clock:
            Section { Toggle("Show seconds", isOn: $options.showsSeconds) }
            ChosenRows(title: "Cities", items: $options.zones, name: { TimeZone(identifier: $0)?.city ?? $0 }) { ZonePicker(chosen: $options.zones) }
        case .stocks:
            Section {
                Picker("Range", selection: $options.range) {
                    Text("1 day").tag(Quote.Range.day); Text("5 days").tag(Quote.Range.week); Text("1 month").tag(Quote.Range.month); Text("1 year").tag(Quote.Range.year)
                }
            }
            ChosenRows(title: "Following", items: $options.symbols, name: { symbol in
                LiveCenter.shared.quote(symbol, options.range).map { "\(symbol)  \($0.name)" } ?? symbol
            }) { SymbolPicker(chosen: $options.symbols) }
            Section {} footer: { Text("Prices come from Yahoo Finance and can be 15 minutes late or more, depending on the exchange. Only the symbols you follow are sent, never your accounts or amounts.") }
        case .news:
            Section { TextField("Top stories", text: $options.topic).autocorrectionDisabled().submitLabel(.done) } header: { Text("Topic") } footer: {
                Text("Leave it empty for the top stories. Headlines come from Google News, which sees only the topic, your region and your language.")
            }
        case .weather:
            Section { NavigationLink { TownPicker(town: $options.town) } label: { LabeledContent("Town", value: options.town.name) } } footer: {
                Text("Weather data by Open-Meteo.com. Your location isn't used, only the town you choose.")
            }
        case .rates:
            ChosenRows(title: "Currencies", items: $options.currencies, name: { "\($0)  \(Locale.current.localizedString(forCurrencyCode: $0) ?? "")" }) { CodePicker(chosen: $options.currencies) }
            Section {} footer: { Text("Rates come from Yahoo Finance. They are only shown here and don't change the rates your records use.") }
        case .countdown:
            Section { TextField("Name", text: $options.name); DatePicker("Date", selection: $options.date, displayedComponents: .date) }
        case .storage: EmptyView()
        }
    }
}

/// A list the user adds to, removes from and puts in order.
private struct ChosenRows<Picker: View>: View {
    var title: LocalizedStringKey
    @Binding var items: [String]
    var name: (String) -> String
    @ViewBuilder var picker: Picker

    var body: some View {
        Section {
            ForEach(items, id: \.self) { item in
                HStack(spacing: 12) {
                    Button("Remove", systemImage: "minus.circle.fill") { Layout.shared.animate { items.removeAll { $0 == item } } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red)
                    Text(verbatim: name(item)).lineLimit(1)
                }
            }
            .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            NavigationLink { picker } label: { Label("Add", systemImage: "plus") }.accessibilityIdentifier("live-add")
        } header: { Text(title) }
    }
}

/// A row in a list to choose from, with a tick on those already chosen.
private struct TickRow: View {
    var title: String
    var detail: String
    @Binding var chosen: [String]
    var item: String

    var body: some View {
        let isOn = chosen.contains(item)
        Button { if isOn { chosen.removeAll { $0 == item } } else { chosen.append(item) } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title).foregroundStyle(Color.primary).lineLimit(1)
                    if !detail.isEmpty { Text(verbatim: detail).font(.caption).foregroundStyle(Color.secondary).lineLimit(1) }
                }
                Spacer()
                if isOn { Image(systemName: "checkmark").fontWeight(.semibold) }
            }
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct ZonePicker: View {
    @Binding var chosen: [String]
    @State private var text = ""

    var body: some View {
        let zones = TimeZone.knownTimeZoneIdentifiers.compactMap(TimeZone.init(identifier:)).filter {
            text.isEmpty || $0.city.localizedCaseInsensitiveContains(text) || $0.identifier.localizedCaseInsensitiveContains(text) || ($0.localizedName(for: .generic, locale: .current) ?? "").localizedCaseInsensitiveContains(text)
        }
        List(zones, id: \.identifier) { zone in
            TickRow(title: zone.city, detail: zone.localizedName(for: .generic, locale: .current) ?? zone.identifier, chosen: $chosen, item: zone.identifier)
        }
        .listLook()
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a city")
        .navigationTitle("Cities").navigationBarTitleDisplayMode(.inline)
    }
}

private struct CodePicker: View {
    @Binding var chosen: [String]
    @State private var text = ""

    var body: some View {
        let codes = Locale.commonISOCurrencyCodes.map { ($0, Locale.current.localizedString(forCurrencyCode: $0) ?? "") }
            .filter { text.isEmpty || $0.0.localizedCaseInsensitiveContains(text) || $0.1.localizedCaseInsensitiveContains(text) }
        List(codes, id: \.0) { code, name in TickRow(title: code, detail: name, chosen: $chosen, item: code) }
            .listLook()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a currency")
            .navigationTitle("Currencies").navigationBarTitleDisplayMode(.inline)
    }
}

private enum Finding<Item> { case nothing, found([Item]), failed }

private struct SymbolPicker: View {
    @Binding var chosen: [String]
    @State private var text = ""
    @State private var state = Finding<SymbolMatch>.nothing

    var body: some View {
        let typed = text.trimmingCharacters(in: .whitespaces)
        List {
            switch state {
            case .nothing: Text("Type a company, fund, index or coin, such as DBS or Bitcoin.").foregroundStyle(.secondary)
            case .failed: Text("Couldn't connect").foregroundStyle(.secondary)
            case .found(let matches):
                if matches.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }
                ForEach(matches) { TickRow(title: $0.name, detail: [$0.symbol, $0.place].filter { !$0.isEmpty }.joined(separator: " · "), chosen: $chosen, item: $0.symbol) }
            }
        }
        .listLook()
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a share, fund or coin")
        .autocorrectionDisabled()
        .task(id: typed) { state = await find(typed) { try await LiveCenter.shared.search($0) } ?? state }
        .navigationTitle("Following").navigationBarTitleDisplayMode(.inline)
    }
}

private struct TownPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var town: Town
    @State private var text = ""
    @State private var state = Finding<Town>.nothing

    var body: some View {
        let typed = text.trimmingCharacters(in: .whitespaces)
        List {
            switch state {
            case .nothing: Text("Type the name of a town.").foregroundStyle(.secondary)
            case .failed: Text("Couldn't connect").foregroundStyle(.secondary)
            case .found(let towns):
                if towns.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }
                ForEach(towns) { place in
                    Button { town = place; dismiss() } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: place.name).foregroundStyle(Color.primary)
                            Text(verbatim: place.area).font(.caption).foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
        }
        .listLook()
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a town")
        .autocorrectionDisabled()
        .task(id: typed) { state = await find(typed) { try await LiveCenter.shared.towns($0) } ?? state }
        .navigationTitle("Town").navigationBarTitleDisplayMode(.inline)
    }
}

/// Waits until typing pauses, then searches. nil when more was typed meanwhile.
@MainActor
private func find<Item>(_ text: String, _ search: @MainActor (String) async throws -> [Item]) async -> Finding<Item>? {
    guard text.count > 1 else { return .nothing }
    try? await Task.sleep(for: .milliseconds(350))
    guard !Task.isCancelled else { return nil }
    do { return .found(try await search(text)) } catch { return Task.isCancelled ? nil : .failed }
}
