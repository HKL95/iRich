import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

// What the live cards read from the internet. Only the symbols, topic or town the user chose are sent, never anything from the records.

public enum LiveError: Error { case unreadable }

/// One share, fund, coin, index or currency pair, with its prices over a day or longer.
public struct Quote: Codable, Hashable, Identifiable, Sendable {
    public enum Range: String, Codable, CaseIterable, Sendable {
        case day = "1d", week = "5d", month = "1mo", quarter = "3mo", year = "1y", years = "5y"
        /// How far apart the points of the line are.
        var step: String { self == .day ? "5m" : self == .week ? "30m" : self == .years ? "1wk" : "1d" }
    }
    public struct Point: Codable, Hashable, Sendable {
        public var date: Date
        public var price: Double
        public init(date: Date, price: Double) { self.date = date; self.price = price }
    }

    public var symbol: String
    public var name: String
    public var currency: String
    public var price: Double
    /// The price the change is counted from: the last close before the range.
    public var before: Double?
    public var time: Date?
    public var points: [Point]
    public var id: String { symbol }

    public init(symbol: String, name: String, currency: String, price: Double, before: Double?, time: Date?, points: [Point]) {
        self.symbol = symbol; self.name = name; self.currency = currency; self.price = price
        self.before = before; self.time = time; self.points = points
    }

    public var change: Double? { before.map { price - $0 } }
    /// 0.01 means one percent up.
    public var share: Double? { before.flatMap { $0 > 0 ? price / $0 - 1 : nil } }

    public static func link(_ symbol: String, _ range: Range) -> URL? {
        // "^STI" and "SGD=X" hold characters that mean something else in an address.
        guard !symbol.isEmpty, let safe = symbol.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-."))) else { return nil }
        return URL(string: "https://query1.finance.yahoo.com/v8/finance/chart/\(safe)?range=\(range.rawValue)&interval=\(range.step)")
    }

    private struct Answer: Decodable {
        struct Chart: Decodable { var result: [Result]? }
        struct Result: Decodable { var meta: Meta; var timestamp: [Double]?; var indicators: Indicators? }
        struct Meta: Decodable {
            var symbol: String
            var currency: String?, shortName: String?, longName: String?
            var regularMarketPrice: Double?, chartPreviousClose: Double?, previousClose: Double?, regularMarketTime: Double?
        }
        struct Indicators: Decodable { var quote: [Prices]? }
        struct Prices: Decodable { var close: [Double?]? }
        var chart: Chart
    }

    public static func read(_ data: Data) throws -> Quote {
        guard let result = try JSONDecoder().decode(Answer.self, from: data).chart.result?.first else { throw LiveError.unreadable }
        // Minutes without a trade come as null.
        let points = zip(result.timestamp ?? [], result.indicators?.quote?.first?.close ?? []).compactMap { time, price in
            price.map { Point(date: Date(timeIntervalSince1970: time), price: $0) }
        }
        let meta = result.meta
        guard let price = meta.regularMarketPrice ?? points.last?.price else { throw LiveError.unreadable }
        return Quote(symbol: meta.symbol, name: meta.shortName ?? meta.longName ?? meta.symbol, currency: meta.currency ?? "", price: price,
                     before: meta.chartPreviousClose ?? meta.previousClose, time: meta.regularMarketTime.map(Date.init(timeIntervalSince1970:)), points: points)
    }
}

/// A match when the user looks for a share by name.
public struct SymbolMatch: Hashable, Identifiable, Sendable {
    public var symbol: String
    public var name: String
    public var place: String
    public var id: String { symbol }

    public static func link(_ text: String) -> URL? {
        var url = URLComponents(string: "https://query1.finance.yahoo.com/v1/finance/search")
        url?.queryItems = [URLQueryItem(name: "q", value: text), URLQueryItem(name: "quotesCount", value: "12"), URLQueryItem(name: "newsCount", value: "0")]
        return url?.url
    }

    private struct Answer: Decodable {
        struct Item: Decodable { var symbol: String?, shortname: String?, longname: String?, exchDisp: String?, typeDisp: String? }
        var quotes: [Item]
    }

    public static func read(_ data: Data) throws -> [SymbolMatch] {
        try JSONDecoder().decode(Answer.self, from: data).quotes.compactMap { item in
            item.symbol.map { SymbolMatch(symbol: $0, name: item.longname ?? item.shortname ?? $0, place: [item.typeDisp, item.exchDisp].compactMap { $0 }.joined(separator: " · ")) }
        }
    }
}

public struct Headline: Codable, Hashable, Identifiable, Sendable {
    public var title: String
    public var source: String
    public var link: URL
    public var date: Date?
    public var id: URL { link }

    public init(title: String, source: String, link: URL, date: Date?) { self.title = title; self.source = source; self.link = link; self.date = date }

    /// Top stories, or the stories about `topic`, for one country in one language.
    public static func feed(topic: String, region: String, chinese: Bool) -> URL? {
        let topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        // Google has Chinese editions for these places only. Elsewhere, Singapore included, it would answer in English.
        let place = chinese && !["CN", "TW", "HK"].contains(region) ? "CN" : region
        let language = chinese ? (place == "TW" || place == "HK" ? "zh-\(place)" : "zh-CN") : "en-\(place)"
        let edition = chinese ? "\(place):zh-\(place == "TW" || place == "HK" ? "Hant" : "Hans")" : "\(place):en"
        var url = URLComponents(string: "https://news.google.com/rss" + (topic.isEmpty ? "" : "/search"))
        url?.queryItems = (topic.isEmpty ? [] : [URLQueryItem(name: "q", value: topic)])
            + [URLQueryItem(name: "hl", value: language), URLQueryItem(name: "gl", value: place), URLQueryItem(name: "ceid", value: edition)]
        return url?.url
    }

    /// Reads an RSS or Atom feed. Top stories come with the most important first, so their order is kept unless `newestFirst`.
    public static func read(_ data: Data, newestFirst: Bool = false) throws -> [Headline] {
        let reader = FeedReader(), parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), reader.isFeed else { throw LiveError.unreadable }
        var seen = Set<URL>()
        let news = reader.found.filter { seen.insert($0.link).inserted }
        return !newestFirst ? news : news.enumerated()
            .sorted { ($0.element.date ?? .distantPast, $1.offset) > ($1.element.date ?? .distantPast, $0.offset) }.map(\.element)
    }
}

private final class FeedReader: NSObject, XMLParserDelegate {
    var found: [Headline] = []
    var isFeed = false
    private var item: [String: String]?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        text = ""
        switch name {
        case "rss", "feed", "rdf:RDF": isFeed = true
        case "item", "entry": item = [:]
        case "link": if let link = attributes["href"], item?["link"] == nil || attributes["rel"] == "alternate" { item?["link"] = link }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    func parser(_ parser: XMLParser, foundCDATA block: Data) { text += String(decoding: block, as: UTF8.self) }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        guard item != nil else { return }
        if name != "item", name != "entry" {
            // The first one counts. Pictures inside an item can have a title of their own.
            if !value.isEmpty, item?[name] == nil { item?[name] = value }
            return
        }
        defer { item = nil }
        guard let item, var title = item["title"], let link = item["link"].flatMap(URL.init(string:)), link.scheme == "https" || link.scheme == "http" else { return }
        let source = item["source"] ?? link.host()?.replacingOccurrences(of: "www.", with: "") ?? ""
        // Google repeats the source at the end of each title.
        if title.hasSuffix(" - " + source) { title.removeLast(source.count + 3) }
        found.append(Headline(title: title, source: source, link: link, date: (item["pubDate"] ?? item["published"] ?? item["updated"] ?? item["dc:date"]).flatMap(Self.date)))
    }

    private static func date(_ text: String) -> Date? {
        if let date = try? Date(text, strategy: .iso8601) { return date }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        for pattern in ["EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm:ss Z"] {
            format.dateFormat = pattern
            if let date = format.date(from: text) { return date }
        }
        return nil
    }
}

public struct Town: Codable, Hashable, Identifiable, Sendable {
    public var name: String
    public var area: String
    public var latitude: Double
    public var longitude: Double
    public var id: String { "\(latitude),\(longitude)" }

    public init(name: String, area: String, latitude: Double, longitude: Double) { self.name = name; self.area = area; self.latitude = latitude; self.longitude = longitude }

    public static let singapore = Town(name: "Singapore", area: "Singapore", latitude: 1.29, longitude: 103.85)

    public static func link(_ text: String, chinese: Bool) -> URL? {
        var url = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")
        url?.queryItems = [URLQueryItem(name: "name", value: text), URLQueryItem(name: "count", value: "10"), URLQueryItem(name: "language", value: chinese ? "zh" : "en")]
        return url?.url
    }

    private struct Answer: Decodable {
        struct Item: Decodable { var name: String; var latitude: Double; var longitude: Double; var country: String?, admin1: String? }
        /// Missing when nothing matches.
        var results: [Item]?
    }

    public static func read(_ data: Data) throws -> [Town] {
        (try JSONDecoder().decode(Answer.self, from: data).results ?? []).map {
            Town(name: $0.name, area: [$0.admin1, $0.country].compactMap { $0 }.joined(separator: ", "), latitude: $0.latitude, longitude: $0.longitude)
        }
    }
}

public struct Weather: Codable, Hashable, Sendable {
    public struct Day: Codable, Hashable, Identifiable, Sendable {
        /// "2026-12-29", in the town's own time.
        public var date: String
        public var code: Int
        public var high: Double
        public var low: Double
        public var id: String { date }

        public init(date: String, code: Int, high: Double, low: Double) { self.date = date; self.code = code; self.high = high; self.low = low }
    }
    /// Celsius.
    public var now: Double
    public var code: Int
    public var isDay: Bool
    public var days: [Day]

    public init(now: Double, code: Int, isDay: Bool, days: [Day]) { self.now = now; self.code = code; self.isDay = isDay; self.days = days }

    public static func link(_ town: Town) -> URL? {
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")
        url?.queryItems = [URLQueryItem(name: "latitude", value: "\(town.latitude)"), URLQueryItem(name: "longitude", value: "\(town.longitude)"),
                           URLQueryItem(name: "current", value: "temperature_2m,weather_code,is_day"),
                           URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min"),
                           URLQueryItem(name: "timezone", value: "auto"), URLQueryItem(name: "forecast_days", value: "5")]
        return url?.url
    }

    private struct Answer: Decodable {
        struct Current: Decodable { var temperature_2m: Double; var weather_code: Int; var is_day: Int }
        struct Daily: Decodable { var time: [String]; var weather_code: [Int?]; var temperature_2m_max: [Double?]; var temperature_2m_min: [Double?] }
        var current: Current
        var daily: Daily
    }

    public static func read(_ data: Data) throws -> Weather {
        let answer = try JSONDecoder().decode(Answer.self, from: data), daily = answer.daily
        let count = min(daily.time.count, daily.weather_code.count, daily.temperature_2m_max.count, daily.temperature_2m_min.count)
        let days = (0..<count).compactMap { i -> Day? in
            guard let code = daily.weather_code[i], let high = daily.temperature_2m_max[i], let low = daily.temperature_2m_min[i] else { return nil }
            return Day(date: daily.time[i], code: code, high: high, low: low)
        }
        return Weather(now: answer.current.temperature_2m, code: answer.current.weather_code, isDay: answer.current.is_day == 1, days: days)
    }

    /// The World Meteorological Organization's codes, in words.
    public static func words(_ code: Int) -> String {
        switch code {
        case 0: tr("Clear sky")
        case 1, 2: tr("Partly cloudy")
        case 3: tr("Cloudy")
        case 45, 48: tr("Fog")
        case 51...57: tr("Drizzle")
        case 61...67, 80...82: tr("Rain")
        case 71...77, 85, 86: tr("Snow")
        case 95...99: tr("Thunderstorm")
        default: tr("Unknown")
        }
    }

    public static func icon(_ code: Int, isDay: Bool = true) -> String {
        switch code {
        case 0: isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51...57: "cloud.drizzle.fill"
        case 61...67, 80...82: "cloud.rain.fill"
        case 71...77, 85, 86: "cloud.snow.fill"
        case 95...99: "cloud.bolt.rain.fill"
        default: "questionmark.circle"
        }
    }
}

public enum Clock {
    /// Hours another place is ahead of this one. Negative when it is behind.
    public static func ahead(_ zone: TimeZone, of here: TimeZone, at now: Date) -> Double {
        Double(zone.secondsFromGMT(for: now) - here.secondsFromGMT(for: now)) / 3600
    }

    /// -1, 0 or 1: whether it is already another day there.
    public static func dayShift(_ zone: TimeZone, from here: TimeZone, at now: Date) -> Int {
        var there = Calendar(identifier: .gregorian), mine = there, plain = there
        there.timeZone = zone; mine.timeZone = here; plain.timeZone = TimeZone(identifier: "GMT")!
        func day(_ c: Calendar) -> Date { plain.date(from: c.dateComponents([.year, .month, .day], from: now))! }
        return plain.dateComponents([.day], from: day(mine), to: day(there)).day ?? 0
    }

    /// Whole days from today to a date. Negative once it has passed.
    public static func daysUntil(_ date: Date, now: Date, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
    }
}
