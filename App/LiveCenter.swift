import Foundation
import IRichCore
import SwiftUI

/// Keeps the last answer of each source, so a card has something to show at once and without a connection.
@MainActor @Observable
final class LiveCenter {
    static let shared = LiveCenter(isDemo: ProcessInfo.processInfo.arguments.contains("-demo"))
    /// Made-up figures for the gallery, so looking at it asks nothing of the internet.
    static let sample = LiveCenter(isDemo: true)
    static func source(_ isPreview: Bool) -> LiveCenter { isPreview ? sample : shared }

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
        return URLSession(configuration: settings)
    }()

    private init(isDemo: Bool) {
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
    /// "AAPL  Apple Inc.", once a price has been read.
    func fullName(_ symbol: String) -> String { Quote.Range.allCases.lazy.compactMap { self.quote(symbol, $0) }.first.map { "\(symbol)  \($0.name)" } ?? symbol }
    func time(_ key: String) -> Date? { saved.times[key] }
    /// Answered in the last minutes, so not one kept from an earlier visit.
    func isFresh(_ key: String) -> Bool { !failed.contains(key) && saved.times[key].map { abs($0.timeIntervalSinceNow) < 150 } ?? false }

    // MARK: Currency pairs

    /// Prices come with four decimals, so of the two directions the one above 1 is read. Turned round is true when that isn't the one asked for.
    private func pair(_ code: String, _ base: String) -> (symbol: String, isTurned: Bool) {
        let straight = "\(code)\(base)=X"
        let reverse = "\(base)\(code)=X"
        if let known = Quote.Range.allCases.lazy.compactMap({ self.quote(straight, $0) }).first { return known.price < 1 ? (reverse, true) : (straight, false) }
        // Turned round before it was ever read: the exact direction may be here already.
        let other = Quote.Range.allCases.lazy.compactMap { self.quote(reverse, $0) }.first
        return other.map { $0.price >= 1 } ?? false ? (reverse, true) : (straight, false)
    }

    func pairKey(_ code: String, _ base: String, _ range: Quote.Range) -> String { Self.quoteKey(pair(code, base).symbol, range) }

    /// What one `code` costs in `base`.
    func rate(_ code: String, _ base: String, _ range: Quote.Range) -> Quote? {
        let pair = self.pair(code, base)
        guard let quote = quote(pair.symbol, range) else { return nil }
        return pair.isTurned ? quote.inverted : quote
    }

    func loadRates(_ codes: [String], _ base: String, _ range: Quote.Range, isAsked: Bool = false) async {
        let first = Dictionary(codes.map { ($0, pair($0, base).symbol) }, uniquingKeysWith: { a, _ in a })
        await loadQuotes(Array(first.values), range, isAsked: isAsked)
        // The first answer can show that the other direction is the exact one.
        let again = first.compactMap { code, symbol in pair(code, base).symbol == symbol ? nil : pair(code, base).symbol }
        if !again.isEmpty { await loadQuotes(again, range, isAsked: isAsked) }
    }

    /// `isAsked` is true when the user pulls to refresh, which doesn't wait for the last answer to grow old.
    func loadQuotes(_ symbols: [String], _ range: Quote.Range, isAsked: Bool = false) async {
        await withTaskGroup(of: Void.self) { group in
            for symbol in symbols {
                group.addTask { await self.load(Self.quoteKey(symbol, range), Quote.link(symbol, range), age: isAsked ? 0 : 50, into: \.quotes, Quote.read) }
            }
        }
    }

    func loadNews(_ topic: String, isAsked: Bool = false) async {
        let region = Locale.current.region?.identifier ?? "SG"
        await load(Self.newsKey(topic), Headline.feed(topic: topic, region: region, chinese: isChinese), age: isAsked ? 0 : 590, into: \.news) { Array(try Headline.read($0, newestFirst: !topic.isEmpty).prefix(30)) }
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
        guard !isDemo else { return }
        if loading.contains(key) {
            // Someone else is asking. Waits for that answer instead of asking twice.
            while loading.contains(key), !Task.isCancelled { try? await Task.sleep(for: .milliseconds(100)) }
            return
        }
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
        func length(_ range: Quote.Range) -> Double {
            switch range { case .day: 0.25; case .week: 5; case .month: 30; case .quarter: 91; case .year: 365; case .years: 1826 }
        }
        func add(_ symbol: String, _ name: String, _ currency: String, _ price: Double, _ share: Double) {
            for range in Quote.Range.allCases {
                // A longer range moves further.
                let days = length(range), reach = max(1, days.squareRoot()), before = price / (1 + share * reach), bend = before * 0.003 * reach.squareRoot()
                let points = (0...60).map { i -> Quote.Point in
                    let x = Double(i) / 60, wave = sin(x * 17) + 0.5 * sin(x * 41 + share * 900)
                    return Quote.Point(date: now.addingTimeInterval((x - 1) * days * 86400), price: before + (price - before) * x + bend * wave * (1 - x))
                }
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
        add("GBPSGD=X", "GBP/SGD", "SGD", 1.7204, 0.0017)
        add("MYRSGD=X", "MYR/SGD", "SGD", 0.3105, 0.0008)
        add("SGDMYR=X", "SGD/MYR", "MYR", 3.2206, -0.0008)
        add("JPYSGD=X", "JPY/SGD", "SGD", 0.0083, -0.0015)
        add("SGDJPY=X", "SGD/JPY", "JPY", 120.51, 0.0015)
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
