import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// The numbers behind the charts under Statistics, More charts.

/// Running totals through one month or year, next to the one before it.
public struct SpendingPace: Hashable, Sendable {
    public struct Day: Identifiable, Hashable, Sendable {
        public var date: Date
        /// nil for days that have not come yet.
        public var spent: Decimal?
        /// The total on the same day of the period before. nil when that period was shorter or had no spending.
        public var before: Decimal?
        public var id: Date { date }
    }
    public var days: [Day]
    public var spent: Decimal
    public var beforeTotal: Decimal
    /// Spending so far, plus what was usually spent from this day on in the last three periods.
    public var likelyTotal: Decimal?
}

/// Where money came from and where it went. Both sides add up to the same total.
public struct MoneyFlow: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case category, rest, refunds, fromSavings, leftOver }
    public struct Node: Identifiable, Hashable, Sendable {
        public var id: String
        public var kind: Kind
        public var slice: Slice
        public var name: String { slice.name }
        public var amount: Decimal { slice.amount }
    }
    public struct Place: Hashable, Sendable {
        /// Centre and height of the node's own bar.
        public var middle: Double
        public var height: Double
        /// Top of the node's part of the centre bar.
        public var centreTop: Double
    }
    public var sources: [Node]
    public var uses: [Node]
    public var total: Decimal

    /// Places both sides in the given height. Small nodes still get `minimum`, so their labels never overlap.
    public func layout(height: Double, minimum: Double) -> (sources: [Place], uses: [Place], centreTop: Double, centreHeight: Double) {
        let left = sources.map(\.amount.double), right = uses.map(\.amount.double), sum = total.double
        guard sum > 0 else { return ([], [], 0, 0) }
        func needed(_ values: [Double], _ scale: Double) -> Double { values.reduce(0) { $0 + max($1 * scale, minimum) } }
        var low = 0.0, high = height / sum
        for _ in 0..<40 {
            let scale = (low + high) / 2
            if max(needed(left, scale), needed(right, scale)) <= height { low = scale } else { high = scale }
        }
        let scale = low, centreTop = (height - sum * scale) / 2
        func places(_ values: [Double]) -> [Place] {
            let spare = max(0, height - needed(values, scale)) / Double(max(values.count, 1))
            var y = 0.0, centre = centreTop
            return values.map { value in
                let slot = max(value * scale, minimum) + spare
                defer { y += slot; centre += value * scale }
                return Place(middle: y + slot / 2, height: value * scale, centreTop: centre)
            }
        }
        return (places(left), places(right), centreTop, sum * scale)
    }
}

/// When in the week and the day money is spent.
public struct SpendingRhythm: Hashable, Sendable {
    public struct Cell: Hashable, Sendable {
        public var amount: Decimal = 0
        public var count = 0
        public var transactionIDs = Set<UUID>()
    }
    public struct Weekday: Identifiable, Hashable, Sendable {
        /// 1 is Sunday.
        public var weekday: Int
        public var average: Decimal
        public var averageCount: Double
        /// One cell for each four hours, from midnight.
        public var cells: [Cell]
        public var id: Int { weekday }
    }
    /// In the user's own week order.
    public var weekdays: [Weekday]
    /// Records at exactly midnight, which usually came from a file that had no times.
    public var untimed: Int
}

/// Each month's spending in the biggest categories.
public struct CategoryTrend: Hashable, Sendable {
    public struct Series: Identifiable, Hashable, Sendable {
        public var id: String
        public var categoryID: UUID?
        public var name: String
        public var values: [Decimal]
        /// Leaves out the months before the first record.
        public var average: Decimal
    }
    public var months: [Date]
    public var series: [Series]
}

public struct CategoryChange: Identifiable, Hashable, Sendable {
    public var slice: Slice
    public var before: Decimal
    public var difference: Decimal { slice.amount - before }
    public var id: String { slice.id }
}

/// How many purchases fall in each price range.
public struct PurchaseSizes: Hashable, Sendable {
    public struct Bin: Identifiable, Hashable, Sendable {
        public var from: Decimal
        /// nil for the last, open range.
        public var to: Decimal?
        public var amount: Decimal = 0
        public var transactionIDs = Set<UUID>()
        public var count = 0
        public var id: Decimal { from }
    }
    public var bins: [Bin]
    public var count: Int
    public var median: Decimal
    public var average: Decimal
}

public extension Database {
    /// The entries of one account, or of all of them.
    func entries(ledgerID: UUID?, accountID: UUID?, in interval: DateInterval?) -> [StatEntry] {
        let list = entries(ledgerID: ledgerID, in: interval)
        return accountID == nil ? list : list.filter { $0.accountID == accountID }
    }

    // MARK: Pace

    func spendingPace(ledgerID: UUID?, accountID: UUID? = nil, unit: PeriodUnit, containing date: Date, now: Date = Date()) -> SpendingPace {
        let p = periods, current = p.interval(unit, containing: date)
        let past = (1...3).map { p.neighbour(unit, of: current, offset: -$0) }
        let all = entries(ledgerID: ledgerID, accountID: accountID, in: DateInterval(start: past[2].start, end: current.end)).filter { !$0.isIncome }

        /// The running total at the end of each day.
        func running(_ interval: DateInterval) -> [Decimal] {
            var days = [Decimal](repeating: 0, count: dayIndex(interval.end, in: interval))
            for e in all where e.date >= interval.start && e.date < interval.end { days[dayIndex(e.date, in: interval)] += e.amount }
            for i in days.indices.dropFirst() { days[i] += days[i - 1] }
            return days
        }
        let own = running(current), history = past.map(running)
        let hasBefore = all.contains { $0.date >= past[0].start && $0.date < past[0].end }
        let isCurrent = now >= current.start && now < current.end
        let today = isCurrent ? dayIndex(now, in: current) : now < current.start ? -1 : own.count - 1
        let days = own.indices.map { i in
            SpendingPace.Day(date: p.add(.day, i, to: current.start), spent: i <= today ? own[i] : nil,
                             before: hasBefore && i < history[0].count ? history[0][i] : nil)
        }
        let spent = today >= 0 ? own[today] : 0
        let used = history.filter { $0.contains { $0 != 0 } }
        var likely: Decimal?
        if isCurrent, !used.isEmpty {
            likely = spent + used.reduce(Decimal(0)) { $0 + $1.last! - $1[min(today, $1.count - 1)] } / Decimal(used.count)
        }
        return SpendingPace(days: days, spent: spent, beforeTotal: history[0].last ?? 0, likelyTotal: likely)
    }

    private func dayIndex(_ date: Date, in interval: DateInterval) -> Int {
        let c = periods.calendar
        return c.dateComponents([.day], from: interval.start, to: c.startOfDay(for: date)).day!
    }

    // MARK: Flow

    func moneyFlow(_ entries: [StatEntry], limit: Int = 7) -> MoneyFlow {
        func nodes(_ slices: [Slice], _ side: String) -> [MoneyFlow.Node] {
            let positive = slices.filter { $0.amount > 0 }
            // One leftover category is shown as itself, not as "everything else".
            let kept = positive.count <= limit + 1 ? positive[...] : positive.prefix(limit)
            var result = kept.map { MoneyFlow.Node(id: "\(side).\($0.id)", kind: .category, slice: $0) }
            let rest = positive.dropFirst(kept.count).reduce(Decimal(0)) { $0 + $1.amount }
            if rest > 0 { result.append(extra(.rest, "\(side).rest", tr("Everything else"), rest)) }
            return result
        }
        func extra(_ kind: MoneyFlow.Kind, _ id: String, _ name: String, _ amount: Decimal) -> MoneyFlow.Node {
            MoneyFlow.Node(id: id, kind: kind, slice: Slice(id: id, categoryID: nil, name: name, amount: amount, count: 0, share: 0))
        }
        let spending = slices(entries, income: false, by: .category)
        var sources = nodes(slices(entries, income: true, by: .category), "in"), uses = nodes(spending, "out")
        // A category with more refunds than spending gave money back.
        let refunds = -spending.reduce(Decimal(0)) { $0 + min($1.amount, 0) }
        if refunds > 0 { sources.append(extra(.refunds, "in.refunds", tr("Refunds"), refunds)) }
        let came = sources.reduce(Decimal(0)) { $0 + $1.amount }, went = uses.reduce(Decimal(0)) { $0 + $1.amount }
        if came > went { uses.append(extra(.leftOver, "out.left", tr("Balance left"), came - went)) }
        if went > came { sources.append(extra(.fromSavings, "in.savings", tr("From savings"), went - came)) }
        let total = max(came, went)
        func shared(_ list: [MoneyFlow.Node]) -> [MoneyFlow.Node] {
            list.map { node in
                var node = node
                node.slice.share = total > 0 ? (node.amount / total).double : 0
                return node
            }
        }
        return MoneyFlow(sources: shared(sources), uses: shared(uses), total: total)
    }

    // MARK: Rhythm

    /// Averages count only the days of `interval` that have passed.
    func spendingRhythm(_ entries: [StatEntry], in interval: DateInterval, now: Date = Date()) -> SpendingRhythm {
        let c = periods.calendar
        var occurrences = [Int](repeating: 0, count: 8)
        var day = interval.start
        while day < interval.end, day <= now {
            occurrences[c.component(.weekday, from: day)] += 1
            day = c.date(byAdding: .day, value: 1, to: day)!
        }
        var sums = [Decimal](repeating: 0, count: 8), counts = [Int](repeating: 0, count: 8)
        var cells = [[SpendingRhythm.Cell]](repeating: .init(repeating: .init(), count: 6), count: 8)
        var untimed = 0
        for e in entries where !e.isIncome && e.date <= now {
            let parts = c.dateComponents([.weekday, .hour, .minute, .second], from: e.date)
            let weekday = parts.weekday!
            sums[weekday] += e.amount
            if e.amount > 0 { counts[weekday] += 1 }
            guard e.amount > 0 else { continue }
            if parts.hour == 0, parts.minute == 0, parts.second == 0 { untimed += 1; continue }
            cells[weekday][parts.hour! / 4].amount += e.amount
            cells[weekday][parts.hour! / 4].count += 1
            cells[weekday][parts.hour! / 4].transactionIDs.insert(e.transactionID)
        }
        let order = (0..<7).map { ($0 + c.firstWeekday - 1) % 7 + 1 }
        return SpendingRhythm(weekdays: order.map { w in
            let n = max(occurrences[w], 1)
            return .init(weekday: w, average: sums[w] / Decimal(n), averageCount: Double(counts[w]) / Double(n), cells: cells[w])
        }, untimed: untimed)
    }

    // MARK: Months

    /// The day of the ledger's first record, or today when it has none.
    func firstDay(ledgerID: UUID?, accountID: UUID? = nil, now: Date = Date()) -> Date {
        periods.calendar.startOfDay(for: transactions.lazy.filter { (ledgerID == nil || $0.ledgerID == ledgerID) && (accountID == nil || $0.accountID == accountID) }.map(\.date).min() ?? now)
    }

    /// The last `count` months, up to and including the one that holds `now`.
    func recentMonths(_ count: Int, now: Date = Date()) -> DateInterval {
        let p = periods, current = p.interval(.month, containing: now)
        return DateInterval(start: p.neighbour(.month, of: current, offset: 1 - count).start, end: current.end)
    }

    func categoryTrend(ledgerID: UUID?, accountID: UUID? = nil, months count: Int, top: Int = 5, now: Date = Date()) -> CategoryTrend {
        let p = periods, range = recentMonths(count, now: now)
        let list = entries(ledgerID: ledgerID, accountID: accountID, in: range).filter { !$0.isIncome }
        let months = trend([], in: range, by: .month).map(\.date)
        let index = Dictionary(uniqueKeysWithValues: months.enumerated().map { ($1, $0) })
        let ranked = slices(list, income: false, by: .category).filter { $0.amount > 0 }
        let kept = ranked.count <= top + 1 ? ranked[...] : ranked.prefix(top)
        var series = kept.map { CategoryTrend.Series(id: $0.id, categoryID: $0.categoryID, name: $0.name, values: .init(repeating: 0, count: months.count), average: 0) }
        var rest = CategoryTrend.Series(id: "rest", categoryID: nil, name: tr("Everything else"), values: .init(repeating: 0, count: months.count), average: 0)
        let place = Dictionary(uniqueKeysWithValues: series.enumerated().map { ($1.id, $0) })
        let parents = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.parentID ?? $0.id) })
        for e in list {
            guard let month = index[p.interval(.month, containing: e.date).start] else { continue }
            let id = e.categoryID.flatMap { parents[$0] }?.uuidString ?? "none"
            if let i = place[id] { series[i].values[month] += e.amount } else { rest.values[month] += e.amount }
        }
        if ranked.count > kept.count { series.append(rest) }
        let first = firstDay(ledgerID: ledgerID, accountID: accountID), counted = max(1, months.count - (months.lastIndex { $0 <= first } ?? 0))
        for i in series.indices { series[i].average = series[i].values.reduce(0, +) / Decimal(counted) }
        return CategoryTrend(months: months, series: series)
    }

    // MARK: Changes

    /// Spending by category next to the period before. While a period is still running, only the same number of days is compared.
    func categoryChanges(ledgerID: UUID?, accountID: UUID? = nil, unit: PeriodUnit, containing date: Date, now: Date = Date()) -> [CategoryChange] {
        let p = periods, current = p.interval(unit, containing: date)
        var previous = p.neighbour(unit, of: current, offset: -1)
        if now >= current.start, now < current.end {
            previous.end = min(previous.end, p.add(.day, dayIndex(now, in: current) + 1, to: previous.start))
        }
        let after = slices(entries(ledgerID: ledgerID, accountID: accountID, in: current), income: false, by: .category)
        let before = slices(entries(ledgerID: ledgerID, accountID: accountID, in: previous), income: false, by: .category)
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.amount) }), kept = Set(after.map(\.id))
        let gone = before.filter { !kept.contains($0.id) }.map { slice in
            var empty = slice
            empty.amount = 0; empty.count = 0; empty.share = 0
            return CategoryChange(slice: empty, before: slice.amount)
        }
        return (after.map { CategoryChange(slice: $0, before: old[$0.id] ?? 0) } + gone)
            .filter { $0.difference != 0 }
            .sorted { (abs($0.difference), $1.slice.name) > (abs($1.difference), $0.slice.name) }
    }

    // MARK: Purchase sizes

    /// Uses price steps of 1, 2 and 5 that fit the amounts, so it works in any currency.
    func purchaseSizes(_ entries: [StatEntry], limit: Int = 8) -> PurchaseSizes? {
        let list = entries.filter { !$0.isIncome && $0.amount > 0 }.sorted { $0.amount < $1.amount }
        guard !list.isEmpty else { return nil }
        let low = list[list.count / 20].amount, high = list[(list.count - 1) * 19 / 20].amount
        var steps: [Decimal] = []
        for power in -4...14 { for digit in [1, 2, 5] { steps.append(Decimal(digit) * Decimal(sign: .plus, exponent: power, significand: 1)) } }
        var edges = steps.filter { $0 > low && $0 <= high }
        if edges.isEmpty { edges = [steps.first { $0 > low } ?? low] }
        edges = [0] + edges.suffix(limit - 1)
        var bins = edges.indices.map { PurchaseSizes.Bin(from: edges[$0], to: $0 + 1 < edges.count ? edges[$0 + 1] : nil) }
        var i = 0
        for e in list {
            while let to = bins[i].to, e.amount >= to { i += 1 }
            bins[i].amount += e.amount
            bins[i].count += 1
            bins[i].transactionIDs.insert(e.transactionID)
        }
        let n = list.count
        return PurchaseSizes(bins: bins, count: n, median: (list[(n - 1) / 2].amount + list[n / 2].amount) / 2,
                             average: list.reduce(Decimal(0)) { $0 + $1.amount } / Decimal(n))
    }
}

/// Fills a rectangle with one tile for each value, sized by value and kept as square as possible. Values must run from large to small.
public func treemap(_ values: [Double], in rect: CGRect) -> [CGRect] {
    let total = values.reduce(0, +)
    guard total > 0, rect.width > 0, rect.height > 0 else { return values.map { _ in .zero } }
    let areas = values.map { $0 / total * Double(rect.width) * Double(rect.height) }
    var tiles: [CGRect] = [], left = rect, start = 0

    /// The longest side against the shortest, in the least square tile of a row.
    func worst(_ row: ArraySlice<Double>, _ side: Double) -> Double {
        let sum = row.reduce(0, +)
        guard let big = row.first, let small = row.last, small > 0, sum > 0 else { return .infinity }
        return max(side * side * big / (sum * sum), sum * sum / (side * side * small))
    }
    while start < areas.count {
        let side = Double(min(left.width, left.height))
        var end = start + 1
        while end < areas.count, worst(areas[start...end], side) <= worst(areas[start..<end], side) { end += 1 }
        let row = areas[start..<end], sum = row.reduce(0, +)
        let depth = side > 0 ? sum / side : 0
        var offset = 0.0
        for area in row {
            let length = depth > 0 ? area / depth : 0
            tiles.append(left.width >= left.height
                ? CGRect(x: Double(left.minX), y: Double(left.minY) + offset, width: depth, height: length)
                : CGRect(x: Double(left.minX) + offset, y: Double(left.minY), width: length, height: depth))
            offset += length
        }
        if left.width >= left.height {
            left = CGRect(x: Double(left.minX) + depth, y: Double(left.minY), width: max(0, Double(left.width) - depth), height: Double(left.height))
        } else {
            left = CGRect(x: Double(left.minX), y: Double(left.minY) + depth, width: Double(left.width), height: max(0, Double(left.height) - depth))
        }
        start = end
    }
    return tiles
}

/// Splits the values above zero into `count` equally filled levels. Returns where each level after the first begins.
public func heatSteps(_ values: [Decimal], count: Int = 5) -> [Decimal] {
    let sorted = values.filter { $0 > 0 }.sorted()
    guard !sorted.isEmpty else { return [] }
    return (1..<count).map { sorted[min(sorted.count - 1, sorted.count * $0 / count)] }
}
