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
        // Yahoo turns away requests without a browser's name.
        settings.httpAdditionalHeaders = ["User-Agent": "Mozilla/5.0"]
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
        await load(Self.newsKey(topic), Headline.feed(topic: topic, region: region, chinese: isChinese), age: isAsked ? 0 : 590, into: \.news) { Array(try Headline.read($0).prefix(30)) }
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
