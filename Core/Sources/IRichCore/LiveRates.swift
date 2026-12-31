import Foundation

// Keeps the exchange rates of the whole app up to date.

public extension Quote {
    /// The same pair the other way round. Prices come rounded to four decimals, so a small price such as JPY in SGD
    /// is only exact enough when it is worked out from SGD in JPY.
    var inverted: Quote {
        func turned(_ x: Double) -> Double? { x > 0 ? 1 / x : nil }
        return Quote(symbol: symbol, name: name, currency: currency, price: turned(price) ?? 0, before: before.flatMap(turned), time: time,
                     points: points.compactMap { p in turned(p.price).map { Point(date: p.date, price: $0) } })
    }

    /// The price as an exchange rate, or nil when it jumped so far in a day that it is more likely a mistake of the source.
    var trustedRate: Decimal? {
        guard price > 0, price.isFinite else { return nil }
        if let share, abs(share) > 0.25 { return nil }
        // Digits rather than decimals, because one dong is a tiny part of a dollar.
        let decimals = max(0, 7 - Int(log10(price).rounded(.up)))
        return Decimal(price).rounded(min(decimals, 12))
    }
}

public extension Database {
    /// What the European Central Bank publishes a rate for each working day.
    static let bankCurrencies: Set<String> = ["AUD", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP", "HKD", "HUF", "IDR", "ILS", "INR", "ISK", "JPY", "KRW", "MXN", "MYR",
                                              "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR"]

    /// The currencies worth asking a live rate for: those in use, those a held ticker is quoted in, and those the user added that the bank doesn't cover.
    var liveCurrencies: [String] {
        let used = Set(accounts.map(\.currency) + transactions.map(\.currency) + savings.map(\.currency) + (settings.holdingPrices?.values.map(\.currency) ?? []))
        return used.union(settings.rates.keys.filter { !Self.bankCurrencies.contains($0) }).subtracting([settings.baseCurrency]).filter { !$0.isEmpty }.sorted()
    }

    /// A payment in another currency moves its account by the rate of the moment, so with live rates old balances would never rest.
    /// Writes down what each past payment moved, at the rate that has counted so far. Returns whether anything was written.
    mutating func keepPaidAmounts(now: Date = Date()) -> Bool {
        let currencies = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.currency) })
        // A rate of exactly 1 stands for one that isn't known yet.
        func isKnown(_ code: String) -> Bool { code == settings.baseCurrency || rate(code).map { $0 > 0 && $0 != 1 } ?? false }
        var wrote = false
        for i in transactions.indices {
            let t = transactions[i]
            guard t.date <= now, isKnown(t.currency) else { continue }
            if t.accountAmount == nil, let to = t.accountID.flatMap({ currencies[$0] }), to != t.currency, isKnown(to) {
                transactions[i].accountAmount = convert(t.kind == .transfer ? t.amount + t.fee - t.discount : t.net, from: t.currency, to: to)
                wrote = true
            }
            if t.kind == .transfer, t.toAmount == nil, let to = t.toAccountID.flatMap({ currencies[$0] }), to != t.currency, isKnown(to) {
                transactions[i].toAmount = convert(t.amount, from: t.currency, to: to)
                wrote = true
            }
        }
        return wrote
    }

    /// The rates in `new` that differ enough from the saved ones to matter.
    func movedRates(_ new: [String: Decimal]) -> [String: Decimal] {
        new.filter { code, value in
            guard code != settings.baseCurrency, value > 0 else { return false }
            guard let old = settings.rates[code], old > 0 else { return true }
            return abs((value / old).double - 1) >= 0.0002
        }
    }
}

/// One currency shown in another, either way round.
public struct RatePair: Hashable, Identifiable, Sendable {
    public var from: String
    public var to: String
    public init(_ from: String, _ to: String) { self.from = from; self.to = to }

    /// "USD>EUR", or "USD" alone for USD in the main currency. nil when both sides are the same.
    public init?(_ entry: String, base: String) {
        let parts = entry.split(separator: ">").map(String.init)
        let from = parts.first ?? "", to = parts.count > 1 ? parts[1] : base
        guard !from.isEmpty, from != to else { return nil }
        self.init(from, to)
    }

    public var id: String { "\(from)>\(to)" }
    public var turned: RatePair { RatePair(to, from) }

    /// The pairs of a saved list, each once, and all the other way round when `isTurned`.
    public static func read(_ entries: [String], base: String, isTurned: Bool = false) -> [RatePair] {
        var seen = Set<RatePair>()
        return entries.compactMap { RatePair($0, base: base) }.map { isTurned ? $0.turned : $0 }.filter { seen.insert($0).inserted }
    }
}
