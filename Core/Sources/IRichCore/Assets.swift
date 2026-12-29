import Foundation

public enum AssetGrouping: String, Codable, CaseIterable, Sendable { case heading, currency, bank, account }

/// The order of accounts, or of parts of them. `own` is the order the user dragged them into.
public enum AssetSort: String, Codable, CaseIterable, Sendable { case own, amount, name, recent }

public enum AssetSide: String, Codable, CaseIterable, Sendable { case owned, owed }

/// One part of what the user owns or owes, in the base currency.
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

/// What went into an account or a group of them, and what came out, in the base currency.
public struct AssetFlow: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var accounts: [UUID]
    public var received: Decimal
    public var spent: Decimal
}

/// How much of a card's limit is used.
public struct CreditUse: Identifiable, Hashable, Sendable {
    public var id: UUID
    /// Both in the card's own currency.
    public var owed: Decimal
    public var limit: Decimal
    public var share: Double { limit > 0 ? (owed / limit).double : 0 }
}

/// Some accounts divided into parts, all in the base currency.
public struct AccountSplit: Sendable {
    public var parts: [AssetPart] = []
    /// Accounts with money in a currency that has no exchange rate. Counting them one for one would draw them far too big or too small.
    public var unrated: [UUID] = []
    /// Accounts with money that the user keeps out of net worth.
    public var uncounted: [UUID] = []
    public var total: Decimal { parts.reduce(0) { $0 + $1.amount } }

    public init(parts: [AssetPart] = [], unrated: [UUID] = [], uncounted: [UUID] = []) {
        self.parts = parts
        self.unrated = unrated
        self.uncounted = uncounted
    }
}

public extension Account {
    /// The part of a chart that the account belongs to.
    func part(by grouping: AssetGrouping) -> (id: String, name: String) {
        switch grouping {
        case .heading: return (heading, heading)
        case .currency: return (currency, currency)
        case .bank:
            // A bank the user gave another icon is still found by the account's name.
            guard let brand = icon.iconBrand ?? Brand.match(name) else { return ("nobank", tr("Without a bank")) }
            return (brand.id, brand.name)
        case .account: return (id.uuidString, name)
        }
    }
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

    /// What the user owns or owes, largest first. The two are kept apart, since a part can't be less than nothing.
    /// More than `limit` parts are folded into one at the end.
    func assetParts(by grouping: AssetGrouping, side: AssetSide = .owned, limit: Int = 6, now: Date = Date()) -> [AssetPart] {
        let values = accountValues(at: [now])[0]
        return parts(by: grouping, limit: limit, values: side == .owned ? values : values.mapValues { -$0 })
    }

    /// What each account was worth at the end of each month, for small charts. Every account is in it, also those that net worth leaves out.
    func accountTrends(months: Int, now: Date = Date()) -> [UUID: [Double]] {
        let values = accountValues(at: monthEnds(months, now: now).map(\.end), all: true)
        return Dictionary(uniqueKeysWithValues: accounts.map { account in (account.id, values.map { ($0[account.id] ?? 0).double }) })
    }

    /// How much net worth rose or fell in each month.
    func worthChanges(months: Int, now: Date = Date()) -> [WorthPoint] {
        let history = worthHistory(months: months + 1, now: now)
        return zip(history, history.dropFirst()).map { WorthPoint(date: $1.date, value: $1.worth.total - $0.worth.total) }
    }

    /// What the accounts in `list` own or owe, divided into parts, largest first. `balances` are in each account's own currency.
    /// Every balance is converted to the base currency first, so the parts can be compared.
    func split(_ list: [Account], by grouping: AssetGrouping, side: AssetSide = .owned, limit: Int = 8, balances: [UUID: Decimal]) -> AccountSplit {
        var result = AccountSplit(), values: [UUID: Decimal] = [:]
        for account in list where account.type != .allowance {
            let balance = (side == .owned ? 1 : -1) * (balances[account.id] ?? 0)
            guard balance > 0 else { continue }
            if account.excludeFromNetWorth { result.uncounted.append(account.id); continue }
            guard let rate = rate(account.currency), rate > 0 else { result.unrated.append(account.id); continue }
            values[account.id] = toBase(balance, account.currency)
        }
        result.parts = parts(by: grouping, limit: limit, values: values)
        return result
    }

    private func parts(by grouping: AssetGrouping, limit: Int, values: [UUID: Decimal]) -> [AssetPart] {
        var found: [String: AssetPart] = [:]
        for account in accounts.sorted(by: { $0.order < $1.order }) {
            guard let value = values[account.id], value > 0 else { continue }
            let key = account.part(by: grouping)
            if found[key.id] == nil { found[key.id] = AssetPart(id: key.id, name: key.name, amount: 0, share: 0, accounts: [], type: account.type) }
            found[key.id]!.amount += value
            found[key.id]!.accounts.append(account.id)
            if found[key.id]!.type != account.type { found[key.id]!.type = nil }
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

    /// What every part holds, less than nothing when it is owed on. `share` compares it with the biggest one.
    func assetBalances(by grouping: AssetGrouping, sort: AssetSort = .amount, now: Date = Date()) -> [AssetPart] {
        let values = accountValues(at: [now])[0], used = lastUsed()
        var list: [AssetPart] = [], places: [String: Int] = [:]
        for account in accounts.sorted(by: { $0.order < $1.order }) {
            guard let value = values[account.id], value != 0 else { continue }
            let key = account.part(by: grouping)
            if let i = places[key.id] {
                list[i].amount += value
                list[i].accounts.append(account.id)
                if list[i].type != account.type { list[i].type = nil }
            } else {
                places[key.id] = list.count
                list.append(AssetPart(id: key.id, name: key.name, amount: value, share: 0, accounts: [account.id], type: account.type))
            }
        }
        let most = list.map { abs($0.amount) }.max() ?? 0
        for i in list.indices { list[i].share = most > 0 ? (abs(list[i].amount) / most).double : 0 }
        func last(_ part: AssetPart) -> Date { part.accounts.compactMap { used[$0] }.max() ?? .distantPast }
        switch sort {
        case .own: return list
        case .amount: return list.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
        case .name: return list.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .recent: return list.sorted { (last($0), $1.name) > (last($1), $0.name) }
        }
    }

    /// The date of the newest record of each account.
    func lastUsed(now: Date = Date()) -> [UUID: Date] {
        var result: [UUID: Date] = [:]
        for t in transactions where t.date <= now {
            for id in [t.accountID, t.kind == .transfer ? t.toAccountID : nil].compactMap({ $0 }) where t.date > result[id] ?? .distantPast { result[id] = t.date }
        }
        return result
    }

    /// Accounts in the order the user asked for.
    func arranged(_ list: [Account], by sort: AssetSort) -> [Account] {
        let own = list.sorted { $0.order < $1.order }
        switch sort {
        case .own: return own
        case .name: return own.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .amount:
            let balances = balances(), worth = Dictionary(uniqueKeysWithValues: own.map { ($0.id, toBase(balances[$0.id] ?? 0, $0.currency)) })
            return own.sorted { (worth[$0.id]!, $1.order) > (worth[$1.id]!, $0.order) }
        case .recent:
            let used = lastUsed()
            return own.sorted { (used[$0.id] ?? .distantPast, $1.order) > (used[$1.id] ?? .distantPast, $0.order) }
        }
    }

    /// What each part received and spent over the last `months` months, the busiest first.
    /// Money moved between two accounts of the same part neither came in nor went out.
    func assetFlows(by grouping: AssetGrouping, months: Int, now: Date = Date()) -> [AssetFlow] {
        let start = monthEnds(months, now: now)[0].start
        let counted = accounts.filter { !$0.excludeFromNetWorth && !$0.archived && $0.type != .allowance }.sorted { $0.order < $1.order }
        var found: [String: AssetFlow] = [:], keys: [UUID: String] = [:]
        for account in counted {
            let key = account.part(by: grouping)
            keys[account.id] = key.id
            found[key.id, default: AssetFlow(id: key.id, name: key.name, accounts: [], received: 0, spent: 0)].accounts.append(account.id)
        }
        let currencies = Dictionary(uniqueKeysWithValues: counted.map { ($0.id, $0.currency) })
        for t in transactions where t.date >= start && t.date <= now {
            if t.kind == .transfer, let from = t.accountID, let to = t.toAccountID, let a = keys[from], a == keys[to] { continue }
            for move in movements(of: t) {
                guard let key = keys[move.account], let currency = currencies[move.account] else { continue }
                let amount = toBase(move.amount, currency)
                if amount > 0 { found[key]!.received += amount } else { found[key]!.spent -= amount }
            }
        }
        return found.values.filter { $0.received != 0 || $0.spent != 0 }.sorted { ($0.received + $0.spent, $1.name) > ($1.received + $1.spent, $0.name) }
    }

    /// Cards with a limit, the fullest first.
    func creditUse() -> [CreditUse] {
        let balances = balances(asOf: Date())
        return accounts.filter { $0.type == .creditCard && !$0.archived && $0.creditLimit ?? 0 > 0 }
            .map { CreditUse(id: $0.id, owed: max(0, -(balances[$0.id] ?? 0)), limit: $0.creditLimit!) }
            .sorted { $0.share > $1.share }
    }
}

/// Divides a rectangle into blocks whose sizes match the parts of a whole.
public enum Blocks {
    public struct Block: Hashable, Sendable { public var x, y, width, height: Double }

    /// `shares` go from large to small. The blocks come back in the same order and fill the rectangle.
    public static func layout(_ shares: [Double], width: Double, height: Double) -> [Block] {
        func divide(_ list: ArraySlice<Double>, _ space: Block) -> [Block] {
            guard list.count > 1 else { return list.map { _ in space } }
            let total = list.reduce(0, +)
            // Cut where the two halves are closest in size.
            var cut = list.startIndex + 1, sum = list[list.startIndex]
            while cut < list.endIndex - 1, abs(total / 2 - (sum + list[cut])) < abs(total / 2 - sum) { sum += list[cut]; cut += 1 }
            let part = total > 0 ? sum / total : 0.5
            var one = space, two = space
            if space.width >= space.height { one.width *= part; two.x += one.width; two.width -= one.width } else { one.height *= part; two.y += one.height; two.height -= one.height }
            return divide(list[..<cut], one) + divide(list[cut...], two)
        }
        return divide(shares[...], Block(x: 0, y: 0, width: width, height: height))
    }
}
