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
public struct HoldingPrice: Hashable, Sendable {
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

    /// Each holding in this account's currency. `convert` changes an amount from one currency to another, or gives nil when no rate is known.
    public func holdingValues(_ prices: [String: HoldingPrice], convert: (Decimal, String, String) -> Decimal?) -> [HoldingValue] {
        holdingList.map { holding in
            let cost = holding.costPerUnit.map { $0 * holding.quantity }
            guard let quoted = prices[holding.symbol], let unit = convert(quoted.price, quoted.currency, currency) else {
                return HoldingValue(holding: holding, price: nil, value: nil, cost: cost)
            }
            return HoldingValue(holding: holding, price: unit, value: unit * holding.quantity, cost: cost)
        }
    }
}

extension Database {
    /// The tickers that the accounts with live prices hold, once each, in order. These are the only things sent to a price source.
    public var tickersToPrice: [String] {
        var seen = Set<String>()
        return accounts.filter { !$0.archived && $0.tracksPrices }
            .flatMap { $0.holdingList.map(\.symbol) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}
