import Foundation

public enum AssetGrouping: String, Codable, CaseIterable, Sendable { case heading, currency, account }

/// One part of what the user owns, in the base currency.
public struct AssetPart: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var amount: Decimal
    /// Of everything owned, from 0 to 1.
    public var share: Double
    public var accounts: [UUID]
    /// The type behind a heading, when all its accounts share one.
    public var type: AccountType?
    public var isRest = false
}

/// How the parts grew. `parts` hold today's amounts, and each point has one amount for each of them.
public struct AssetHistory: Sendable {
    public struct Point: Identifiable, Hashable, Sendable {
        public var date: Date
        public var amounts: [Decimal]
        public var id: Date { date }
    }
    public var parts: [AssetPart]
    public var points: [Point]
}

public struct AccountChange: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// In the base currency.
    public var amount: Decimal
    public var now: Decimal
}

public struct DatedWorth: Identifiable, Hashable, Sendable {
    public var date: Date
    public var worth: Database.NetWorth
    public var id: Date { date }
}

public extension Database {
    /// The start of each of the last `count` months, and the moment its balance is taken. The running month stops now.
    func monthEnds(_ count: Int, now: Date = Date()) -> [(start: Date, end: Date)] {
        let p = periods, current = p.interval(.month, containing: now)
        return (0..<max(count, 1)).reversed().map {
            let month = p.neighbour(.month, of: current, offset: -$0)
            return (month.start, min(month.end.addingTimeInterval(-0.001), now))
        }
    }

    func worthHistory(months: Int, now: Date = Date()) -> [DatedWorth] {
        let ends = monthEnds(months, now: now)
        return zip(ends, netWorth(at: ends.map(\.end))).map { DatedWorth(date: $0.start, worth: $1) }
    }

    /// What the user owns, largest first. Accounts that are owed on are left out, since a part can't be less than nothing.
    /// More than `limit` parts are folded into one at the end.
    func assetParts(by grouping: AssetGrouping, limit: Int = 6, now: Date = Date()) -> [AssetPart] {
        parts(by: grouping, limit: limit, values: accountValues(at: [now])[0])
    }

    private func parts(by grouping: AssetGrouping, limit: Int, values: [UUID: Decimal]) -> [AssetPart] {
        var found: [String: AssetPart] = [:]
        for account in accounts.sorted(by: { $0.order < $1.order }) {
            guard let value = values[account.id], value > 0 else { continue }
            let key: (String, String) = switch grouping {
            case .heading: (account.heading, account.heading)
            case .currency: (account.currency, account.currency)
            case .account: (account.id.uuidString, account.name)
            }
            if found[key.0] == nil { found[key.0] = AssetPart(id: key.0, name: key.1, amount: 0, share: 0, accounts: [], type: account.type) }
            found[key.0]!.amount += value
            found[key.0]!.accounts.append(account.id)
            if found[key.0]!.type != account.type { found[key.0]!.type = nil }
        }
        let total = found.values.reduce(Decimal(0)) { $0 + $1.amount }
        var list = found.values.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
        if list.count > limit {
            let rest = list[(limit - 1)...]
            list = Array(list.prefix(limit - 1)) + [AssetPart(id: "rest", name: tr("Everything else"), amount: rest.reduce(0) { $0 + $1.amount }, share: 0,
                                                              accounts: rest.flatMap(\.accounts), isRest: true)]
        }
        for i in list.indices { list[i].share = (list[i].amount / total).double }
        return list
    }

    /// The same parts at the end of each month. A part is what its accounts held then, never less than nothing.
    func assetHistory(by grouping: AssetGrouping, months: Int, limit: Int = 6, now: Date = Date()) -> AssetHistory {
        let ends = monthEnds(months, now: now), values = accountValues(at: ends.map(\.end))
        var best: [UUID: Decimal] = [:]
        // An account that is empty today still belongs to the past.
        for month in values { for (id, value) in month where value > best[id] ?? 0 { best[id] = value } }
        var parts = parts(by: grouping, limit: limit, values: best)
        let points = zip(ends, values).map { end, month in
            AssetHistory.Point(date: end.start, amounts: parts.map { part in part.accounts.reduce(0) { $0 + max(0, month[$1] ?? 0) } })
        }
        let last = points.last?.amounts ?? [], total = last.reduce(0, +)
        for i in parts.indices { parts[i].amount = last[i]; parts[i].share = total > 0 ? (last[i] / total).double : 0 }
        return AssetHistory(parts: parts, points: points)
    }

    /// How much each account rose or fell over the last `months` months, the biggest move first.
    func accountChanges(months: Int, now: Date = Date()) -> [AccountChange] {
        let start = periods.calendar.date(byAdding: .month, value: -months, to: now) ?? now
        let values = accountValues(at: [start, now])
        return accounts.compactMap { account in
            guard let new = values[1][account.id], let old = values[0][account.id], new != old else { return nil }
            return AccountChange(id: account.id, amount: new - old, now: new)
        }.sorted { abs($0.amount) > abs($1.amount) }
    }

    /// One account's balance at the end of each month, in its own currency.
    func balanceHistory(_ accountID: UUID, months: Int, now: Date = Date()) -> [WorthPoint] {
        monthEnds(months, now: now).map { WorthPoint(date: $0.start, value: balance(accountID, asOf: $0.end)) }
    }
}
