import Foundation

// The shares, funds and indexes an investment account holds. Only a ticker is ever sent to a price source, never a quantity, cost or balance.

/// One ticker held in an account.
public struct Holding: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// The Yahoo Finance ticker, such as "VWRA.L", "D05.SI" or "SPY".
    public var symbol: String
    public var quantity: Decimal
    /// Average cost of one unit, in the account's currency. nil when not known.
    public var costPerUnit: Decimal?

    public init(symbol: String, quantity: Decimal, costPerUnit: Decimal? = nil) {
        self.symbol = Holding.clean(symbol); self.quantity = quantity; self.costPerUnit = costPerUnit
    }

    /// Tickers are upper case and have no spaces.
    public static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased().filter { !$0.isWhitespace }
    }
}

/// The latest price of one ticker, in the currency it is quoted in.
public struct HoldingPrice: Codable, Hashable, Sendable {
    public var price: Decimal
    public var currency: String

    public init(price: Decimal, currency: String) { self.price = price; self.currency = currency }
}

/// One holding worked out in the account's currency. Missing pieces are nil and count for nothing in the total.
public struct HoldingValue: Identifiable, Hashable, Sendable {
    public var holding: Holding
    /// One unit in the account's currency.
    public var price: Decimal?
    public var value: Decimal?
    public var cost: Decimal?
    public var id: UUID { holding.id }

    public var gain: Decimal? { value.flatMap { v in cost.map { v - $0 } } }
}

extension Account {
    /// Whether the holdings are priced live. Off unless the user switched it on.
    public var tracksPrices: Bool { livePrices == true }
    public var holdingList: [Holding] { holdings ?? [] }
}

extension Database {
    /// Totals count live prices for a date that is now or later, and not for the past, where only what was recorded counts.
    static func isCurrent(_ date: Date) -> Bool { date > Date().addingTimeInterval(-86400) }

    /// How much one unit of `from` is worth in `to`, from the saved rates. nil when a rate is missing, so nothing is counted one for one.
    func holdingRate(from: String, to: String) -> Decimal? {
        if from == to { return 1 }
        guard let source = rate(from), let target = rate(to), target != 0 else { return nil }
        return source / target
    }

    /// Each holding of the account in the account's currency, at the last saved price. Price and value are nil when none is known yet.
    public func holdingValues(_ accountID: UUID) -> [HoldingValue] {
        guard let account = account(accountID) else { return [] }
        return account.holdingList.map { holding in
            let cost = holding.costPerUnit.map { $0 * holding.quantity }
            guard let quoted = settings.holdingPrices?[holding.symbol], let factor = holdingRate(from: quoted.currency, to: account.currency) else {
                return HoldingValue(holding: holding, price: nil, value: nil, cost: cost)
            }
            let unit = quoted.price * factor
            return HoldingValue(holding: holding, price: unit, value: unit * holding.quantity, cost: cost)
        }
    }

    /// What the live holdings of an account are worth in its currency. Zero unless the account tracks prices.
    public func liveHoldingsValue(_ accountID: UUID) -> Decimal {
        guard account(accountID)?.tracksPrices == true else { return 0 }
        return holdingValues(accountID).reduce(0) { $0 + ($1.value ?? 0) }
    }

    /// The tickers that the accounts with live prices hold, once each, in order. These are the only things sent to a price source.
    public var tickersToPrice: [String] {
        var seen = Set<String>()
        return accounts.filter { !$0.archived && $0.tracksPrices }
            .flatMap { $0.holdingList.map(\.symbol) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
