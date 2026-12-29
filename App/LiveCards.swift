import Charts
import IRichCore
import SwiftUI

// The cards with outside information: the time, shares, news, weather, exchange rates, storage and countdowns.
// The frame around them, with its title, menu, size and fold, is in CardBoard.swift.

extension CardKind {
    static let live: [CardKind] = [clock, stocks, news, weather, rates, rateChart, compare, stockChart, storage, countdown]

    private static let clock = CardKind("live.clock", "Clock", "The time here and in other cities", icon: "clock", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge], standard: .small) { ClockContent(card: $0) }
        .choices { $card in Toggle("Show seconds", isOn: $card.flag("seconds")) }
        .form { $card in
            ChosenRows(title: "Cities", items: $card.list("zones", Card.usualZones), name: { TimeZone(identifier: $0)?.city ?? $0 }) { ZonePicker(chosen: $card.list("zones", Card.usualZones)) }
        }
        .figure { _ in
            TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: 60)) { Text($0.date.formatted(date: .omitted, time: .shortened)).monospacedDigit() }
        }

    private static let stocks = CardKind("live.stocks", "Stock prices", "Shares, funds, indexes and coins you follow", icon: "chart.line.uptrend.xyaxis", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge]) { StocksContent(card: $0) }
        .choices { $card in QuoteRangePicker(range: $card.choice("range", Quote.Range.day)) }
        .form { $card in
            ChosenRows(title: "Following", items: $card.list("symbols", Card.usualSymbols), name: { LiveCenter.shared.fullName($0) }) { SymbolPicker(chosen: $card.list("symbols", Card.usualSymbols)) }
            Section {} footer: { Text("Prices come from Yahoo Finance and can be 15 minutes late or more, depending on the exchange. Only the symbols you follow are sent, never your accounts or amounts.") }
        }
        .page { StocksPage(card: $0) }
        .figure { StocksFigure(card: $0) }

    private static let news = CardKind("live.news", "News", "Headlines, or news about a topic you choose", icon: "newspaper", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge], isInteractive: true) { NewsContent(card: $0) }
        .form { $card in
            Section { TextField("Top stories", text: $card.text("topic")).autocorrectionDisabled().submitLabel(.done).accessibilityIdentifier("live-topic") } header: { Text("Topic") } footer: {
                Text("Leave it empty for the top stories. Headlines come from Google News, which sees only the topic, your region and your language.")
            }
        }
        .page { NewsPage(card: $0) }
        .named { card, _ in card.topic.isEmpty ? nil : card.topic }

    private static let weather = CardKind("live.weather", "Weather", "Now and the next days, in a town you choose", icon: "cloud.sun", group: .everyday, sizes: [.small, .medium], standard: .small) { WeatherContent(card: $0) }
        .form { $card in
            Section { NavigationLink { TownPicker(town: $card.town) } label: { LabeledContent("Town", value: card.town.name) } } footer: {
                Text("Weather data by Open-Meteo.com. Your location isn't used, only the town you choose.")
            }
        }
        .figure { WeatherFigure(card: $0) }

    private static let rates = CardKind("live.rates", "Exchange rates", "What other currencies cost today", icon: "dollarsign.arrow.circlepath", group: .everyday, sizes: [.small, .tall, .medium, .large, .huge]) { RatesContent(card: $0) }
        .choices { $card in Toggle("Other way round", isOn: $card.flag("turned")) }
        .form { $card in
            PairRows(items: $card.list("currencies", Card.usualCurrencies), isTurned: card.flag("turned"))
            Section {} footer: { Text("Rates come from Yahoo Finance and are renewed every minute while the card is on the screen.") }
        }

    private static let storage = CardKind("live.storage", "Storage", "Free space on this device, and what iRich uses", icon: "internaldrive", group: .everyday, sizes: [.small, .medium], standard: .small) { StorageContent(isSmall: $0.isSmall) }

    private static let countdown = CardKind("live.countdown", "Countdown", "Days until a date, such as payday or a trip", icon: "hourglass", group: .everyday, sizes: [.small, .medium], standard: .small) { CountdownContent(card: $0) }
        .form { $card in
            Section { DatePicker("Date", selection: $card.day, displayedComponents: .date) } footer: { Text("Give the card a name above, such as Payday.") }
        }
        .figure { DaysText(date: $0.day) }
}

/// What a live card was set to show, read from its saved options.
extension Card {
    static let usualZones = ["Europe/London", "America/New_York", "Asia/Tokyo"]
    static let usualSymbols = ["^STI", "^GSPC", "AAPL", "BTC-USD"]
    static let usualCurrencies = ["USD", "EUR", "MYR"]
    private static let dayStyle = Date.ISO8601FormatStyle(timeZone: .current).year().month().day()

    func list(_ key: String, _ fallback: [String]) -> [String] { options[key].map { $0.split(separator: "\n").map(String.init) } ?? fallback }

    var topic: String { text("topic").trimmingCharacters(in: .whitespaces) }
    var symbols: [String] { list("symbols", Card.usualSymbols) }
    var range: Quote.Range { choice("range", .day) }

    /// The rates a card or the panel shows.
    func pairs(_ base: String) -> [RatePair] { RatePair.read(list("currencies", Card.usualCurrencies), base: base, isTurned: flag("turned")) }

    /// Shows one of them the other way round.
    mutating func turn(_ pair: RatePair, _ base: String) {
        let entries = list("currencies", Card.usualCurrencies)
        let turned = entries.map { entry -> String in
            guard let saved = RatePair(entry, base: base), (flag("turned") ? saved.turned : saved) == pair else { return entry }
            return saved.turned.id
        }
        options["currencies"] = turned.joined(separator: "\n")
    }

    var town: Town {
        get { options["town"].flatMap { try? JSONDecoder().decode(Town.self, from: Data($0.utf8)) } ?? .singapore }
        set { options["town"] = (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) } }
    }

    /// The date a countdown runs to. A month from now until one is chosen.
    var day: Date {
        get {
            let c = Calendar.current
            return options["day"].flatMap { try? Date($0, strategy: Card.dayStyle) } ?? c.date(byAdding: .month, value: 1, to: c.startOfDay(for: Date())) ?? Date()
        }
        set { options["day"] = newValue.formatted(Card.dayStyle) }
    }
}

extension Binding where Value == Card {
    func list(_ key: String, _ fallback: [String]) -> Binding<[String]> {
        Binding<[String]>(get: { wrappedValue.list(key, fallback) }, set: { wrappedValue.options[key] = $0.joined(separator: "\n") })
    }
}

// MARK: Card contents

extension View {
    /// Loads now, and again every so often while the card is on the screen. A card in the gallery never loads.
    func keepsLoading<ID: Equatable>(_ id: ID, every seconds: Double, unless isPreview: Bool = false, _ load: @escaping @MainActor () async -> Void) -> some View {
        task(id: id) {
            while !Task.isCancelled, !isPreview {
                await load()
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    }
}

/// Says when the figures are from, and when the last try to renew them failed.
struct LiveStatus: View {
    @Environment(\.isCardPreview) private var isPreview
    var keys: [String]

    var body: some View {
        let live = LiveCenter.shared, oldest = keys.compactMap(live.time).min(), hasFailed = !isPreview && keys.contains(where: live.failed.contains)
        HStack(spacing: 4) {
            if hasFailed { Image(systemName: "wifi.exclamationmark") }
            if isPreview { Text("Example") } else if let oldest {
                let time = Calendar.current.isDateInToday(oldest) ? oldest.formatted(date: .omitted, time: .shortened) : oldest.formatted(.dateTime.day().month().hour().minute())
                if hasFailed { Text("Couldn't update since \(time)") } else { Text("Updated \(time)") }
            } else if hasFailed { Text("Couldn't connect") } else { Text("Loading") }
        }
        .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
    }
}

private struct ClockContent: View {
    var card: Card

    var body: some View {
        let showsSeconds = card.flag("seconds"), zones = card.list("zones", Card.usualZones).prefix(card.isTall ? 5 : card.isSmall ? 2 : card.size == .medium ? 4 : 30)
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: showsSeconds ? 1 : 60)) { line in
            let now = line.date, minutes = Date.FormatStyle.dateTime.hour().minute()
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(now.formatted(showsSeconds ? minutes.second() : minutes))
                        .font(.system(card.isSmall ? .title2 : .largeTitle, design: .rounded).weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text(now.formatted(.dateTime.weekday(.wide).day().month())).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
                ForEach(zones, id: \.self) { id in if let zone = TimeZone(identifier: id) { row(zone, now) } }
            }
        }
    }

    private func row(_ zone: TimeZone, _ now: Date) -> some View {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = zone
        let hours = Clock.ahead(zone, of: .current, at: now), shift = Clock.dayShift(zone, from: .current, at: now)
        let day = shift > 0 ? String(localized: "Tomorrow") : shift < 0 ? String(localized: "Yesterday") : String(localized: "Today")
        let gap = (hours < 0 ? "-" : "+") + abs(hours).formatted(.number.precision(.fractionLength(0...2)))
        return HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: zone.city).lineLimit(1)
                Group { if hours == 0 { Text("Same time") } else { Text("\(day), \(gap) h") } }.font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(now.formatted(style)).fontWeight(.medium).monospacedDigit()
        }
        .font(card.isSmall ? .caption : .subheadline)
        .accessibilityElement(children: .combine)
    }
}

extension TimeZone {
    /// "Asia/Ho_Chi_Minh" as "Ho Chi Minh".
    var city: String { (identifier.split(separator: "/").last.map(String.init) ?? identifier).replacingOccurrences(of: "_", with: " ") }
}

struct PriceLine: View {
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

extension Quote {
    var tint: Color { change ?? 0 < 0 ? .expense : .income }
    var priceText: String { text(price) }
    /// With as many decimals as the price needs.
    func text(_ value: Double) -> String {
        // One yen or dong is a small part of a dollar, so decimals alone would leave few digits.
        if abs(price) < 1 { return value.formatted(.number.precision(.significantDigits(4))) }
        return value.formatted(.number.precision(.fractionLength(abs(price) < 10 ? 4 : 2)))
    }
}

/// A percentage with an arrow, so a rise and a fall differ by more than their colour.
struct ShareText: View {
    var share: Double
    /// Takes the colour of the text around it, for a coloured background.
    var isPlain = false
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: share > 0 ? "arrow.up.right" : share < 0 ? "arrow.down.right" : "equal").font(.caption2.bold())
            Text(abs(share).formatted(.percent.precision(.fractionLength(2)))).monospacedDigit()
        }
        .foregroundStyle(isPlain ? AnyShapeStyle(.foreground) : AnyShapeStyle(share < 0 ? Color.expense : Color.income))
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
    @Environment(\.isCardPreview) private var isPreview
    var card: Card

    var body: some View {
        let isSmall = card.isSmall, range = card.range, live = LiveCenter.source(isPreview)
        let shown = Array(card.symbols.prefix(card.isTall ? 7 : isSmall ? 3 : card.size == .medium ? 5 : 30))
        VStack(alignment: .leading, spacing: isSmall ? 8 : 10) {
            if shown.isEmpty { Text("Choose what to follow in this card's options.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(shown, id: \.self) { symbol in
                let quote = live.quote(symbol, range)
                QuoteRow(title: symbol, detail: [quote?.name, quote?.currency].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "), quote: quote, isSmall: isSmall)
            }
            if !shown.isEmpty { LiveStatus(keys: shown.map { LiveCenter.quoteKey($0, range) }) }
        }
        .keepsLoading(shown + [range.rawValue], every: 60, unless: isPreview) { await live.loadQuotes(shown, range) }
    }
}

private struct StocksFigure: View {
    var card: Card

    var body: some View {
        let live = LiveCenter.shared, range = card.range, first = Array(card.symbols.prefix(1))
        HStack(spacing: 5) {
            if let symbol = first.first, let share = live.quote(symbol, range)?.share { Text(verbatim: symbol); ShareText(share: share) }
        }
        .keepsLoading(first + [range.rawValue], every: 60) { await live.loadQuotes(first, range) }
    }
}

/// Everything the card follows, with larger charts and any range.
private struct StocksPage: View {
    var card: Card
    @State private var range: Quote.Range

    init(card: Card) {
        self.card = card
        _range = State(initialValue: card.range)
    }

    var body: some View {
        let symbols = card.symbols, live = LiveCenter.shared
        List { Group {
            Section { RangeBar(range: $range) }
            ForEach(symbols, id: \.self) { symbol in Section { StockDetail(symbol: symbol, quote: live.quote(symbol, range)) } }
            if !symbols.isEmpty { Section {} footer: { LiveStatus(keys: symbols.map { LiveCenter.quoteKey($0, range) }) } }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .refreshable { await live.loadQuotes(symbols, range, isAsked: true) }
        .keepsLoading(symbols + [range.rawValue], every: 60) { await live.loadQuotes(symbols, range) }
        .navigationTitle("Stock prices").navigationBarTitleDisplayMode(.inline)
    }
}

private struct StockDetail: View {
    var symbol: String
    var quote: Quote?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: quote?.name ?? symbol).font(.headline).lineLimit(1)
                    Text(verbatim: [symbol, quote?.currency ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(verbatim: quote?.priceText ?? "–").font(.title3.weight(.semibold)).monospacedDigit()
                    if let share = quote?.share { ShareText(share: share).font(.caption.weight(.medium)) }
                }
            }
            if let quote, quote.points.count > 1, let low = quote.points.map(\.price).min(), let high = quote.points.map(\.price).max() {
                PriceLine(quote: quote).frame(height: 110)
                HStack { Text("Low \(quote.text(low))"); Spacer(); Text("High \(quote.text(high))") }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct RatesContent: View {
    @Environment(Store.self) private var store
    @Environment(\.isCardPreview) private var isPreview
    @Environment(\.cardBoard) private var board
    var card: Card

    var body: some View {
        let base = isPreview ? "SGD" : store.db.settings.baseCurrency, isSmall = card.isSmall, live = LiveCenter.source(isPreview)
        let all = card.pairs(base), shown = Array(all.prefix(card.isTall ? 7 : isSmall ? 3 : card.size == .medium ? 5 : 30))
        VStack(alignment: .leading, spacing: isSmall ? 8 : 10) {
            if shown.isEmpty { Text("Choose what to follow in this card's options.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(shown) { pair in
                let row = QuoteRow(title: "1 \(pair.from)", detail: pair.detail(base), quote: live.rate(pair.from, pair.to, .day), isSmall: isSmall)
                // A small card may hold no buttons.
                if !isSmall, !isPreview, let board {
                    Button { board.change(card) { $0.turn(pair, base) } } label: { row }
                        .buttonStyle(PressStyle())
                        .accessibilityHint("Shows it the other way round")
                        .accessibilityIdentifier("rate-\(pair.from)-\(pair.to)")
                } else { row }
            }
            if !shown.isEmpty { LiveStatus(keys: shown.map { live.pairKey($0.from, $0.to, .day) }) }
        }
        .keepsLoading(shown, every: 60, unless: isPreview) { await live.load(shown, .day) }
    }
}

private struct NewsContent: View {
    @Environment(\.isCardPreview) private var isPreview
    var card: Card

    var body: some View {
        let topic = isPreview ? "" : card.topic, live = LiveCenter.source(isPreview), news = live.news(topic) ?? []
        VStack(alignment: .leading, spacing: card.isSmall ? 8 : 12) {
            ForEach(news.prefix(card.isTall ? 5 : card.isSmall ? 2 : card.size == .medium ? 3 : card.size == .large ? 8 : 14)) { item in
                // A small card opens the page with all headlines, so its lines are only text.
                if card.isSmall { HeadlineText(item: item, isSmall: true) } else { HeadlineLink(item: item) }
            }
            if news.isEmpty, live.time(LiveCenter.newsKey(topic)) != nil { Text("No news about this topic.").font(.footnote).foregroundStyle(.secondary) }
            LiveStatus(keys: [LiveCenter.newsKey(topic)])
        }
        .keepsLoading(topic, every: 600, unless: isPreview) {
            // Waits until typing a new topic pauses.
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { await live.loadNews(topic) }
        }
    }
}

private struct HeadlineText: View {
    var item: Headline
    var isSmall = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: item.title).font(isSmall ? .caption : .subheadline).lineLimit(isSmall ? 2 : 3).multilineTextAlignment(.leading).foregroundStyle(Color.primary)
            HStack(spacing: 4) {
                Text(verbatim: item.source).lineLimit(1)
                if let date = item.date { Text(verbatim: "· " + date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow))).lineLimit(1).layoutPriority(1) }
            }
            .font(.caption2).foregroundStyle(Color.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

private struct HeadlineLink: View {
    @Environment(\.openURL) private var openURL
    var item: Headline

    var body: some View {
        Button { openURL(item.link) } label: { HeadlineText(item: item) }
            .buttonStyle(PressStyle())
            .accessibilityHint("Opens in your browser")
            .accessibilityIdentifier("headline")
    }
}

private struct NewsPage: View {
    var card: Card

    var body: some View {
        let topic = card.topic, live = LiveCenter.shared
        List { Group {
            Section { ForEach(live.news(topic) ?? []) { HeadlineLink(item: $0) } } footer: { LiveStatus(keys: [LiveCenter.newsKey(topic)]) }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .refreshable { await live.loadNews(topic, isAsked: true) }
        .keepsLoading(topic, every: 600) { await live.loadNews(topic) }
        .navigationTitle(topic.isEmpty ? String(localized: "News") : topic).navigationBarTitleDisplayMode(.inline)
    }
}

/// In the units the iPhone uses.
func degrees(_ celsius: Double) -> String {
    Measurement(value: celsius, unit: UnitTemperature.celsius)
        .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))))
}

/// The system's own colours draw clouds white, which can't be seen on a white card.
struct WeatherIcon: View {
    var code: Int
    var isDay = true

    var body: some View {
        let name = Weather.icon(code, isDay: isDay), cloud = Color(light: 0x8E9BAE, dark: 0xC3CCD8), sun = Color(light: 0xF2A600, dark: 0xF7B733), rain = Color(light: 0x257DE0, dark: 0x5AA5F2)
        switch name {
        case "sun.max.fill": Image(systemName: name).foregroundStyle(sun)
        case "moon.stars.fill": Image(systemName: name).foregroundStyle(cloud)
        case "cloud.sun.fill": Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(cloud, sun)
        case "cloud.bolt.rain.fill": Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(cloud, sun, rain)
        default: Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(cloud, rain)
        }
    }
}

private struct WeatherFigure: View {
    var card: Card

    var body: some View {
        let live = LiveCenter.shared, town = card.town
        HStack(spacing: 5) {
            if let weather = live.weather(town) {
                WeatherIcon(code: weather.code, isDay: weather.isDay)
                Text(verbatim: degrees(weather.now))
            }
        }
        .keepsLoading(town, every: 1800) { await live.loadWeather(town) }
    }
}

private struct WeatherContent: View {
    @Environment(\.isCardPreview) private var isPreview
    var card: Card

    var body: some View {
        let isSmall = card.isSmall, live = LiveCenter.source(isPreview), town = isPreview ? .singapore : card.town
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: town.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if let weather = live.weather(town) {
                HStack(spacing: 12) {
                    WeatherIcon(code: weather.code, isDay: weather.isDay).font(isSmall ? .title2 : .largeTitle).accessibilityHidden(true)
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
                                WeatherIcon(code: day.code).frame(height: 20)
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
        .keepsLoading(town, every: 1800, unless: isPreview) { await live.loadWeather(town) }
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

/// Checked every minute, so the count changes at midnight.
struct DaysText: View {
    var date: Date

    var body: some View {
        TimelineView(.periodic(from: Calendar.current.startOfDay(for: Date()), by: 60)) { line in
            let days = Clock.daysUntil(date, now: line.date, .current)
            if days == 0 { Text("Today") } else if days == 1 { Text("Tomorrow") } else if days == -1 { Text("Yesterday") } else if days > 0 { Text("In \(days) days") } else { Text("\(-days) days ago") }
        }
    }
}

private struct CountdownContent: View {
    var card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            DaysText(date: card.day).font(.system(card.isSmall ? .title2 : .largeTitle, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(card.day.formatted(date: .complete, time: .omitted)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }
}

extension RatePair {
    /// Says what the price next to it is counted in, when that isn't the main currency.
    func detail(_ base: String) -> String {
        to == base ? Locale.current.localizedString(forCurrencyCode: from) ?? from : String(localized: "in \(to)")
    }
}

extension LiveCenter {
    func load(_ pairs: [RatePair], _ range: Quote.Range) async {
        for (to, group) in Dictionary(grouping: pairs, by: \.to) { await loadRates(group.map(\.from), to, range) }
    }
}

// MARK: Options

/// Currency pairs to follow, each either way round.
struct PairRows: View {
    @Environment(Store.self) private var store
    @Binding var items: [String]
    var isTurned = false

    var body: some View {
        let base = store.db.settings.baseCurrency
        Section {
            ForEach(items, id: \.self) { entry in
                if let saved = RatePair(entry, base: base) {
                    let pair = isTurned ? saved.turned : saved
                    HStack(spacing: 12) {
                        Button("Remove", systemImage: "minus.circle.fill") { Layout.shared.animate { items.removeAll { $0 == entry } } }
                            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.red)
                        Text("1 \(pair.from) in \(pair.to)")
                        Spacer()
                        Button("Other way round", systemImage: "arrow.left.arrow.right") {
                            Layout.shared.animate { if let i = items.firstIndex(of: entry) { items[i] = saved.turned.id } }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .accessibilityIdentifier("turn-\(pair.from)-\(pair.to)")
                    }
                }
            }
            .onMove { items.move(fromOffsets: $0, toOffset: $1) }
            NavigationLink { PairPicker(items: $items, isTurned: isTurned) } label: { Label("Add", systemImage: "plus") }.accessibilityIdentifier("live-add")
        } header: { Text("Currencies") }
    }
}

/// Any currency in any other.
private struct PairPicker: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var items: [String]
    var isTurned: Bool
    @State private var from = ""
    @State private var to = ""

    var body: some View {
        let base = store.db.settings.baseCurrency
        List {
            Section {
                CurrencyPicker(title: "Value of", selection: $from)
                CurrencyPicker(title: "Shown in", selection: $to)
                Button("Swap", systemImage: "arrow.up.arrow.down") { (from, to) = (to, from) }
            }
            Section {
                Button("Add 1 \(from) in \(to)") {
                    // The list may be shown the other way round as a whole.
                    let pair = isTurned ? RatePair(to, from) : RatePair(from, to)
                    if !items.contains(where: { RatePair($0, base: base) == pair }) { items.append(pair.id) }
                    dismiss()
                }
                .disabled(from == to)
            }
        }
        .listLook()
        .navigationTitle("Add")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if from.isEmpty { to = base; from = base == "USD" ? "EUR" : "USD" } }
    }
}

struct QuoteRangePicker: View {
    @Binding var range: Quote.Range

    var body: some View {
        Picker("Range", selection: $range) {
            Text("1 day").tag(Quote.Range.day); Text("5 days").tag(Quote.Range.week); Text("1 month").tag(Quote.Range.month)
            Text("3 months").tag(Quote.Range.quarter); Text("1 year").tag(Quote.Range.year); Text("5 years").tag(Quote.Range.years)
        }
    }
}

/// A list the user adds to, removes from and puts in order.
struct ChosenRows<Picker: View>: View {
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

struct ZonePicker: View {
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

struct CodePicker: View {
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

struct SymbolPicker: View {
    @Binding var chosen: [String]
    @State private var text = ""
    @State private var state = Finding<SymbolMatch>.nothing

    var body: some View {
        let typed = text.trimmingCharacters(in: .whitespaces)
        List { Group {
            switch state {
            case .nothing: Text("Type a company, fund, index or coin, such as DBS or Bitcoin.").foregroundStyle(.secondary)
            case .failed: Text("Couldn't connect").foregroundStyle(.secondary)
            case .found(let matches):
                if matches.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }
                ForEach(matches) { TickRow(title: $0.name, detail: [$0.symbol, $0.place].filter { !$0.isEmpty }.joined(separator: " · "), chosen: $chosen, item: $0.symbol) }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a share, fund or coin")
        .autocorrectionDisabled()
        .task(id: typed) { state = await find(typed) { try await LiveCenter.shared.search($0) } ?? state }
        .navigationTitle("Following").navigationBarTitleDisplayMode(.inline)
    }
}

struct TownPicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var town: Town
    @State private var text = ""
    @State private var state = Finding<Town>.nothing

    var body: some View {
        let typed = text.trimmingCharacters(in: .whitespaces)
        List { Group {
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
        }.listRowBackground(Color.cardRow) }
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
