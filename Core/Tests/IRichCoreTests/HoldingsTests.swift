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
        let db = Database(baseCurrency: "SGD")
        var tracked = investment([Holding(symbol: " spy ", quantity: 2), Holding(symbol: "VWRA.L", quantity: 1), Holding(symbol: "SPY", quantity: 5)], tracks: true)
        let untracked = investment([Holding(symbol: "AAPL", quantity: 3)], tracks: false)
        var database = db
        database.accounts = [tracked, untracked]
        XCTAssertEqual(database.tickersToPrice, ["SPY", "VWRA.L"])
        tracked.livePrices = nil
        database.accounts = [tracked]
        XCTAssertEqual(database.tickersToPrice, [])
    }

    func testValuesUseTheLatestPriceAndSkipWhatHasNoPrice() {
        let account = investment([
            Holding(symbol: "SPY", quantity: 2, costPerUnit: 400),
            Holding(symbol: "NOPE", quantity: 10),
        ], tracks: true)
        let prices = ["SPY": HoldingPrice(price: 500, currency: "USD")]
        let values = account.holdingValues(prices) { amount, from, to in from == to ? amount : amount * 1.3 }
        XCTAssertEqual(values[0].price, 650)
        XCTAssertEqual(values[0].value, 1300)
        XCTAssertEqual(values[0].cost, 800)
        XCTAssertEqual(values[0].gain, 500)
        XCTAssertNil(values[1].price)
        XCTAssertNil(values[1].value)
    }

    func testAccountsWithoutTheSwitchAreNotPriced() {
        XCTAssertFalse(investment([Holding(symbol: "SPY", quantity: 1)], tracks: false).tracksPrices)
        XCTAssertTrue(investment([], tracks: true).tracksPrices)
    }
}
