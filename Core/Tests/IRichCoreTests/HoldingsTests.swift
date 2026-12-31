import XCTest
@testable import IRichCore

final class HoldingsTests: XCTestCase {
    private func investment(_ holdings: [Holding], tracks: Bool) -> Account {
        var account = Account(name: "Brokerage", type: .investment, currency: "SGD")
        account.holdings = holdings
        account.livePrices = tracks ? true : nil
        return account
    }

    func testTickersAreCleanedAndOnlyTrackedAccountsAreSent() {
        var database = Database(baseCurrency: "SGD")
        var tracked = investment([Holding(symbol: " spy ", quantity: 2), Holding(symbol: "VWRA.L", quantity: 1), Holding(symbol: "SPY", quantity: 5)], tracks: true)
        let untracked = investment([Holding(symbol: "AAPL", quantity: 3)], tracks: false)
        database.accounts = [tracked, untracked]
        XCTAssertEqual(database.tickersToPrice, ["SPY", "VWRA.L"])
        tracked.livePrices = nil
        database.accounts = [tracked]
        XCTAssertEqual(database.tickersToPrice, [])
    }

    func testValuesUseTheSavedPriceAndRateAndSkipWhatHasNoPrice() {
        var database = Database(baseCurrency: "SGD")
        database.settings.rates["USD"] = 1.3
        database.settings.holdingPrices = ["SPY": HoldingPrice(price: 500, currency: "USD")]
        let account = investment([Holding(symbol: "SPY", quantity: 2, costPerUnit: 400), Holding(symbol: "NOPE", quantity: 10)], tracks: true)
        database.accounts = [account]
        let values = database.holdingValues(account.id)
        XCTAssertEqual(values[0].price, 650)
        XCTAssertEqual(values[0].value, 1300)
        XCTAssertEqual(values[0].cost, 800)
        XCTAssertEqual(values[0].gain, 500)
        XCTAssertNil(values[1].price)
        XCTAssertNil(values[1].value)
        XCTAssertEqual(database.liveHoldingsValue(account.id), 1300)
    }

    func testTotalsCountLiveValueNowButNotInThePast() {
        var database = Database(baseCurrency: "SGD")
        database.settings.rates["USD"] = 1.3
        database.settings.holdingPrices = ["SPY": HoldingPrice(price: 500, currency: "USD")]
        let account = investment([Holding(symbol: "SPY", quantity: 2)], tracks: true)
        database.accounts = [account]
        XCTAssertEqual(database.balances()[account.id], 1300)
        XCTAssertEqual(database.balance(account.id), 0)
        XCTAssertEqual(database.balances(asOf: Date(timeIntervalSince1970: 0))[account.id], 0)
    }

    func testAccountsWithoutTheSwitchAreNotPriced() {
        var database = Database(baseCurrency: "SGD")
        database.settings.rates["USD"] = 1.3
        database.settings.holdingPrices = ["SPY": HoldingPrice(price: 500, currency: "USD")]
        let account = investment([Holding(symbol: "SPY", quantity: 1)], tracks: false)
        database.accounts = [account]
        XCTAssertFalse(account.tracksPrices)
        XCTAssertEqual(database.liveHoldingsValue(account.id), 0)
        XCTAssertEqual(database.balances()[account.id], 0)
    }
}

final class ListingsTests: XCTestCase {
    func testPopularSymbolsAreCleanAndUnique() {
        let symbols = Listings.popular.map(\.symbol)
        XCTAssertEqual(Set(symbols).count, symbols.count)
        for symbol in symbols { XCTAssertEqual(Holding.clean(symbol), symbol) }
    }

    func testSingaporeJapanAndMalaysiaAreListed() {
        for market in ["Singapore", "Japan", "Malaysia"] {
            XCTAssertFalse(Listings.listings(in: market).isEmpty, market)
        }
        XCTAssertTrue(Listings.markets.contains("United States"))
        XCTAssertEqual(Set(Listings.markets).count, Listings.markets.count)
    }

    func testOneAccountHoldsTickersInSeveralCurrencies() {
        var database = Database(baseCurrency: "SGD")
        database.settings.rates = ["USD": 1.25, "JPY": 0.0125]
        database.settings.holdingPrices = [
            "7203.T": HoldingPrice(price: 3600, currency: "JPY"),
            "D05.SI": HoldingPrice(price: 135, currency: "SGD"),
        ]
        var broker = Account(name: "Moomoo", type: .investment, currency: "USD")
        broker.livePrices = true
        broker.holdings = [Holding(symbol: "7203.T", quantity: 10), Holding(symbol: "D05.SI", quantity: 5)]
        database.accounts = [broker]
        // 10 Toyota at 3600 yen = 360 USD, and 5 DBS at 135 SGD = 540 USD.
        XCTAssertEqual(database.liveHoldingsValue(broker.id), 900)
        XCTAssertEqual(database.holdingValues(broker.id).map(\.price), [36, 108])
    }

    func testHoldingCurrenciesGetALiveRate() {
        var database = Database(baseCurrency: "SGD")
        database.settings.holdingPrices = ["7203.T": HoldingPrice(price: 3600, currency: "JPY")]
        XCTAssertTrue(database.liveCurrencies.contains("JPY"))
    }
}
