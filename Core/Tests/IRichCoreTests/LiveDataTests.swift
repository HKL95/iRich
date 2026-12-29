import XCTest
@testable import IRichCore

final class LiveDataTests: XCTestCase {
    func testReadsAQuoteAndSkipsMinutesWithoutATrade() throws {
        let json = #"{"chart":{"result":[{"meta":{"currency":"SGD","symbol":"D05.SI","regularMarketTime":1798500000,"regularMarketPrice":44.0,"chartPreviousClose":40.0,"shortName":"DBS"},"timestamp":[1,2,3],"indicators":{"quote":[{"close":[41.5,null,44.0]}]}}],"error":null}}"#
        let quote = try Quote.read(Data(json.utf8))
        XCTAssertEqual(quote.name, "DBS")
        XCTAssertEqual(quote.points.map(\.price), [41.5, 44])
        XCTAssertEqual(quote.points.last?.date, Date(timeIntervalSince1970: 3))
        XCTAssertEqual(try XCTUnwrap(quote.change), 4, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(quote.share), 0.1, accuracy: 1e-9)
        XCTAssertThrowsError(try Quote.read(Data(#"{"chart":{"result":null,"error":{"code":"Not Found"}}}"#.utf8)))
    }

    func testAQuoteWithoutTradesOrEarlierCloseHasNoChange() throws {
        let quote = try Quote.read(Data(#"{"chart":{"result":[{"meta":{"symbol":"X","regularMarketPrice":2},"indicators":{"quote":[{}]}}]}}"#.utf8))
        XCTAssertNil(quote.change)
        XCTAssertNil(quote.share)
        XCTAssertTrue(quote.points.isEmpty)
    }

    func testSymbolsAreSafeInAddresses() {
        XCTAssertEqual(Quote.link("^STI", .day)?.absoluteString, "https://query1.finance.yahoo.com/v8/finance/chart/%5ESTI?range=1d&interval=5m")
        XCTAssertEqual(Quote.link("SGD=X", .year)?.absoluteString, "https://query1.finance.yahoo.com/v8/finance/chart/SGD%3DX?range=1y&interval=1d")
        XCTAssertEqual(Quote.link("a/../b?c", .day)?.host(), "query1.finance.yahoo.com")
        XCTAssertFalse(Quote.link("a/../b?c", .day)!.absoluteString.contains("b?c"))
        XCTAssertNil(Quote.link("", .day))
    }

    func testReadsMatches() throws {
        let found = try SymbolMatch.read(Data(#"{"quotes":[{"symbol":"AAPL","shortname":"Apple","longname":"Apple Inc.","exchDisp":"NASDAQ","typeDisp":"Equity"},{"name":"no symbol"}]}"#.utf8))
        XCTAssertEqual(found, [SymbolMatch(symbol: "AAPL", name: "Apple Inc.", place: "Equity · NASDAQ")])
    }

    func testReadsNewsNewestFirst() throws {
        let rss = """
        <?xml version="1.0"?><rss version="2.0"><channel><title>Top</title><link>https://news.google.com</link>
        <item><title>Older &amp; wiser - The Paper</title><link>https://a.example/1</link><pubDate>Mon, 28 Dec 2026 02:00:00 GMT</pubDate><source url="https://a.example">The Paper</source></item>
        <item><title><![CDATA[Newer]]></title><link>https://www.b.example/2</link><pubDate>Tue, 29 Dec 2026 02:00:00 +0800</pubDate></item>
        <item><title>Again</title><link>https://a.example/1</link></item>
        <item><title>Bad</title><link>javascript:alert(1)</link></item></channel></rss>
        """
        let news = try Headline.read(Data(rss.utf8), newestFirst: true)
        XCTAssertEqual(try Headline.read(Data(rss.utf8)).map(\.title), ["Older & wiser", "Newer"])
        XCTAssertEqual(news.map(\.title), ["Newer", "Older & wiser"])
        XCTAssertEqual(news.map(\.source), ["b.example", "The Paper"])
        XCTAssertEqual(news[1].date, Date(timeIntervalSince1970: 1_798_423_200))
        XCTAssertThrowsError(try Headline.read(Data("<html><body>Sorry</body></html>".utf8)))
    }

    func testReadsAtom() throws {
        let atom = #"<feed xmlns="http://www.w3.org/2005/Atom"><entry><title>One</title><link rel="alternate" href="https://c.example/x"/><updated>2026-12-28T02:00:00Z</updated></entry></feed>"#
        let news = try Headline.read(Data(atom.utf8))
        XCTAssertEqual(news.first?.link.absoluteString, "https://c.example/x")
        XCTAssertEqual(news.first?.date, Date(timeIntervalSince1970: 1_798_423_200))
    }

    func testNewsFollowsTopicCountryAndLanguage() {
        XCTAssertEqual(Headline.feed(topic: " ", region: "SG", chinese: false)?.absoluteString, "https://news.google.com/rss?hl=en-SG&gl=SG&ceid=SG:en")
        XCTAssertEqual(Headline.feed(topic: "interest rates", region: "MY", chinese: false)?.absoluteString, "https://news.google.com/rss/search?q=interest%20rates&hl=en-MY&gl=MY&ceid=MY:en")
        XCTAssertEqual(Headline.feed(topic: "", region: "MY", chinese: true)?.absoluteString, "https://news.google.com/rss?hl=zh-CN&gl=CN&ceid=CN:zh-Hans")
    }

    func testReadsWeatherAndTowns() throws {
        let json = #"{"current":{"time":"x","temperature_2m":29.4,"weather_code":95,"is_day":0},"daily":{"time":["2026-12-29","2026-12-30"],"weather_code":[95,null],"temperature_2m_max":[31.2,30],"temperature_2m_min":[24.6,24]}}"#
        let weather = try Weather.read(Data(json.utf8))
        XCTAssertEqual(weather.days.count, 1)
        XCTAssertFalse(weather.isDay)
        XCTAssertEqual(Weather.words(weather.code), "Thunderstorm")
        let towns = try Town.read(Data(#"{"results":[{"name":"Ipoh","latitude":4.58,"longitude":101.08,"country":"Malaysia","admin1":"Perak"}]}"#.utf8))
        XCTAssertEqual(towns.first?.area, "Perak, Malaysia")
        XCTAssertEqual(try Town.read(Data(#"{"generationtime_ms":0.5}"#.utf8)), [])
    }

    func testClocksAndCountdowns() {
        let singapore = TimeZone(identifier: "Asia/Singapore")!, york = TimeZone(identifier: "America/New_York")!, now = Date(timeIntervalSince1970: 1_798_423_200) // 10:00 in Singapore
        XCTAssertEqual(Clock.ahead(york, of: singapore, at: now), -13)
        XCTAssertEqual(Clock.dayShift(york, from: singapore, at: now), -1)
        XCTAssertEqual(Clock.dayShift(singapore, from: york, at: now), 1)
        XCTAssertEqual(Clock.ahead(TimeZone(identifier: "Asia/Kolkata")!, of: singapore, at: now), -2.5)
        var c = Calendar(identifier: .gregorian); c.timeZone = singapore
        XCTAssertEqual(Clock.daysUntil(now.addingTimeInterval(15 * 3600), now: now, c), 1)
        XCTAssertEqual(Clock.daysUntil(now.addingTimeInterval(-11 * 3600), now: now, c), -1)
        XCTAssertEqual(Clock.daysUntil(now, now: now, c), 0)
    }

    func testTurnsAPairRound() {
        let quote = Quote(symbol: "SGDJPY=X", name: "", currency: "JPY", price: 125, before: 100, time: nil, points: [.init(date: .distantPast, price: 125), .init(date: .now, price: 0)])
        XCTAssertEqual(quote.inverted.price, 0.008)
        XCTAssertEqual(quote.inverted.before, 0.01)
        XCTAssertEqual(quote.inverted.points.map(\.price), [0.008])
        XCTAssertEqual(quote.inverted.trustedRate, Decimal(string: "0.008"))
        XCTAssertNil(Quote(symbol: "", name: "", currency: "", price: 2, before: 1, time: nil, points: []).trustedRate)
        XCTAssertEqual(Quote(symbol: "", name: "", currency: "", price: 1 / 19943.3, before: nil, time: nil, points: []).trustedRate, Decimal(string: "0.00005014215"))
    }

    func testLiveRatesLeavePastBalancesAlone() {
        var db = Database.starter(baseCurrency: "SGD")
        let bank = Account(name: "Bank", type: .bank, currency: "SGD"), wallet = Account(name: "Wallet", type: .eWallet, currency: "MYR")
        db.accounts = [bank, wallet]
        db.settings.rates = ["USD": 1.3, "MYR": 0.3, "VND": 1]
        func add(_ currency: String, _ account: UUID, to: UUID? = nil, days: Double = -1) {
            var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: to == nil ? .expense : .transfer, amount: 100, currency: currency, date: Date().addingTimeInterval(days * 86400))
            t.accountID = account; t.toAccountID = to
            db.transactions.append(t)
        }
        add("USD", bank.id)
        add("SGD", bank.id, to: wallet.id)
        add("VND", bank.id)
        add("USD", bank.id, days: 3)
        XCTAssertEqual(db.liveCurrencies, ["MYR", "USD", "VND"])
        let before = db.balances()
        XCTAssertTrue(db.keepPaidAmounts())
        XCTAssertFalse(db.keepPaidAmounts())
        XCTAssertEqual(db.balances(), before)
        // An unknown rate and a future payment stay open.
        XCTAssertEqual(db.transactions.map(\.accountAmount), [130, nil, nil, nil])
        XCTAssertEqual(db.transactions[1].toAmount, Decimal(string: "333.33"))
        XCTAssertEqual(db.movedRates(["USD": 1.3001, "MYR": 0.31, "SGD": 1, "EUR": 1.5, "JPY": 0]), ["MYR": 0.31, "EUR": 1.5])
        db.settings.rates["USD"] = 1.4
        XCTAssertEqual(db.balance(wallet.id), before[wallet.id])
    }

    func testPairsGoEitherWay() {
        let pairs = RatePair.read(["USD", "SGD", "SGD>USD", "EUR>JPY", "USD>SGD"], base: "SGD")
        XCTAssertEqual(pairs.map(\.id), ["USD>SGD", "SGD>USD", "EUR>JPY"])
        XCTAssertEqual(RatePair.read(["USD", "EUR>JPY"], base: "SGD", isTurned: true).map(\.id), ["SGD>USD", "JPY>EUR"])
        XCTAssertNil(RatePair("", base: "SGD"))
    }
}
