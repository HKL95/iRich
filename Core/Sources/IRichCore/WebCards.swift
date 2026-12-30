import Foundation

// The iPhone's cards, worked out for the computer page. The page draws a few shapes (figures, bars, lines, rings, rows,
// calendars), and each kind of card fills in the ones it needs.

/// A card as the user arranged it on the iPhone, with the sign it has there.
public struct WebCardSpec: Codable, Sendable {
    public var kind: String
    public var size: String
    /// The user's own title. Empty for the usual one.
    public var name: String
    public var options: [String: String]
    public var icon: String
    public var color: String
    public var hero: Bool

    public init(kind: String, size: String = "medium", name: String = "", options: [String: String] = [:], icon: String = "square", color: String = "blue", hero: Bool = false) {
        self.kind = kind; self.size = size; self.name = name; self.options = options; self.icon = icon; self.color = color; self.hero = hero
    }

    /// Title and sign for the cards a page starts with.
    public static func usual(_ kind: String, _ size: String = "medium", options: [String: String] = [:]) -> WebCardSpec {
        let look: (String, String) = switch kind {
        case "page.summary": ("wallet.bifold", "blue")
        case "page.trend", "stats.bars": ("chart.bar", "orange")
        case "stats.breakdown": ("chart.pie", "orange")
        case "stats.number": ("number.square", "purple")
        case "stats.days": ("calendar", "red")
        case "assets.worth": ("crown", "yellow")
        case "assets.parts": ("chart.pie", "blue")
        default: ("square.grid.2x2", "teal")
        }
        return WebCardSpec(kind: kind, size: size, options: options, icon: look.0, color: look.1, hero: kind == "page.summary" || kind == "assets.worth")
    }
}

/// How the computer page should look: the accent colour and the cards of each page.
public struct WebLook: Sendable {
    /// Like "#0A84FF".
    public var accent = "#0a84ff"
    public var records: [WebCardSpec] = [.usual("page.summary"), .usual("page.trend")]
    public var statistics: [WebCardSpec] = [.usual("page.summary"), .usual("stats.bars"), .usual("stats.breakdown"),
                                            .usual("stats.number", "small", options: ["figure": "savings"]), .usual("stats.days", "small")]
    public var accounts: [WebCardSpec] = [.usual("assets.worth"), .usual("assets.parts")]
    public init() {}

    func cards(_ page: String) -> [WebCardSpec] { page == "statistics" ? statistics : page == "accounts" ? accounts : records }
}

struct WebValue: Codable {
    var label: String
    var value: Double
    /// money, percent or count.
    var format = "money"
    var tone = ""
}

struct WebRow: Codable {
    var id: String?
    var title: String
    var sub = ""
    var icon = ""
    var color = "gray"
    var value: Double?
    var format = "money"
    var currency: String?
    /// How full the row's bar is, from 0 to 1.
    var fraction: Double?
    var tone = ""
    /// What tapping the row does: record, account, claim or template.
    var opens = ""
    /// A treemap tile, in shares of the card.
    var tile: [Double]?
}

struct WebSeries: Codable {
    var name: String
    var color: String
    var values: [Double?]
}

struct WebCard: Codable {
    var kind: String
    var size: String
    var title: String
    var icon: String
    var color: String
    var hero: Bool
    var period = ""
    /// What the card draws under its figures: bars, stack, line, ring, rows, map, flow, calendar, heat, grid, radar, clock or note.
    var chart = ""
    var figure: WebValue?
    var stats: [WebValue] = []
    var progress: Double?
    var progressText: [WebValue] = []
    /// Times of the points, or their names.
    var dates: [Double] = []
    /// day, month or year: how to write the dates.
    var unit = ""
    var names: [String] = []
    var series: [WebSeries] = []
    var rows: [WebRow] = []
    var note = ""
}

private let seriesColors = ["blue", "orange", "teal", "yellow", "pink", "green", "purple", "red"]

extension Database {
    private func symbol(category id: UUID?) -> (String, String) {
        category(id).map { ($0.icon, $0.color) } ?? ("questionmark", "gray")
    }

    private func sliceRows(_ slices: [Slice], limit: Int) -> [WebRow] {
        let top = max(slices.map(\.amount.double).max() ?? 0, 0.000001)
        return slices.prefix(limit).enumerated().map { i, s in
            let look = s.categoryID == nil ? ("circle.fill", seriesColors[i % seriesColors.count]) : symbol(category: s.categoryID)
            return WebRow(title: s.name, sub: "\(Int((s.share * 100).rounded()))%", icon: look.0, color: look.1, value: s.amount.double, fraction: max(s.amount.double, 0) / top)
        }
    }

    private func accountRow(_ account: Account, _ balance: Decimal) -> WebRow {
        WebRow(id: account.id.uuidString, title: account.name, icon: account.icon, color: account.color, value: balance.double,
               currency: account.currency, tone: balance < 0 ? "bad" : "", opens: "account")
    }

    private func entryRow(_ e: StatEntry) -> WebRow {
        let look = symbol(category: e.categoryID)
        return WebRow(id: e.transactionID.uuidString, title: e.payee.isEmpty ? categoryPath(e.categoryID) : e.payee, sub: categoryPath(e.categoryID),
                      icon: look.0, color: look.1, value: e.amount.double, opens: "record")
    }

    private func budgetRows(_ ledgerID: UUID) -> [WebRow] {
        budgets.filter { $0.ledgerID == ledgerID }.map { b in
            let status = budgetStatus(b)
            let look = b.categoryID == nil ? ("target", "red") : symbol(category: b.categoryID)
            let left = status.limit - status.spent
            return WebRow(id: b.id.uuidString, title: b.categoryID == nil ? tr("Total budget") : categoryPath(b.categoryID), icon: look.0, color: look.1,
                          value: left.double, fraction: status.limit > 0 ? min(max((status.spent / status.limit).double, 0), 1) : 0, tone: left < 0 ? "bad" : "")
        }
    }

    /// Claims still waiting, newest first, with what is left to be paid back.
    func pendingClaims(ledgerID: UUID?) -> [(record: Transaction, owed: Decimal)] {
        transactions.filter { $0.claim == .pending && (ledgerID == nil || $0.ledgerID == ledgerID) }
            .map { (record: $0, owed: $0.net - refunded($0.id)) }
            .sorted { $0.record.date > $1.record.date }
    }

    /// One card's numbers. nil for kinds only the iPhone can show, such as news and weather.
    func webCard(_ spec: WebCardSpec, ledgerID: UUID, page: DateInterval, unit pageUnit: PeriodUnit, now: Date = Date()) -> WebCard? {
        var card = WebCard(kind: spec.kind, size: spec.size, title: spec.name, icon: spec.icon, color: spec.color, hero: spec.hero)
        let p = periods
        // A card may keep a period of its own.
        var interval = page, unit = pageUnit
        switch spec.options["period"] ?? "page" {
        case "week": unit = .week; interval = p.interval(.week, containing: now); card.period = tr("This week")
        case "month": unit = .month; interval = p.interval(.month, containing: now); card.period = tr("This month")
        case "year": unit = .year; interval = p.interval(.year, containing: now); card.period = tr("This year")
        case "all": unit = .year; interval = allTime(now: now); card.period = tr("All")
        default: break
        }
        let step: PeriodUnit = interval.duration > 86_400 * 45 ? .month : .day
        card.unit = step.rawValue
        // A point inside the period, for functions that ask for a date. Today when the period is running.
        let inside = interval.contains(now) ? now : interval.end.addingTimeInterval(-1)
        let months = spec.options["months"].flatMap(Int.init)
        func title(_ english: String) { if card.title.isEmpty { card.title = tr(english) } }
        func list() -> [StatEntry] { entries(ledgerID: ledgerID, in: interval) }
        func money(_ label: String, _ value: Decimal, _ tone: String = "") -> WebValue { WebValue(label: tr(label), value: value.double, tone: tone) }
        func value(_ figure: StatFigure, _ entries: [StatEntry]) -> WebValue {
            let name = switch figure {
            case .expense: "Expense"
            case .income: "Income"
            case .balance: "Balance"
            case .savings: "Savings rate"
            case .daily: "Daily average"
            case .count: "Records"
            case .average: "Average purchase"
            case .quiet: "No-spend days"
            }
            let number = self.figure(figure, entries, in: interval, since: firstDay(ledgerID: ledgerID, now: now), now: now)
            return WebValue(label: tr(name), value: number?.double ?? 0, format: figure == .savings ? "percent" : figure.isMoney ? "money" : "count")
        }
        func trendBars(_ entries: [StatEntry], income: Bool) {
            let points = trend(entries, in: interval, by: step)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.series = [WebSeries(name: tr("Expense"), color: "orange", values: points.map { $0.expense.double })]
            if income { card.series.insert(WebSeries(name: tr("Income"), color: "blue", values: points.map { $0.income.double }), at: 0) }
            card.chart = "bars"
        }
        func worthLine(_ count: Int) -> [DatedWorth] {
            let history = worthHistory(months: count, now: now)
            card.dates = history.map { $0.date.timeIntervalSince1970 }
            card.unit = "month"
            return history
        }
        let base = settings.baseCurrency
        func inBase(_ amount: Decimal, _ currency: String) -> Decimal { convert(amount, from: currency, to: base) }

        switch spec.kind {
        case "page.summary":
            title("Summary")
            let entries = list()
            let main = spec.options["figure"].flatMap(StatFigure.init) ?? .expense
            card.figure = value(main, entries)
            card.stats = [StatFigure.expense, .income, .balance].filter { $0 != main }.prefix(2).map { value($0, entries) }
            if spec.options["budget"] != "0", unit == .month, let budget = budgets.first(where: { $0.ledgerID == ledgerID && $0.categoryID == nil && $0.period == .month }) {
                let status = budgetStatus(budget, on: inside)
                card.progress = status.limit > 0 ? min(max((status.spent / status.limit).double, 0), 1) : 0
                let left = status.limit - status.spent
                card.progressText = [money(left < 0 ? "Over budget" : "Budget left", abs(left)), money("Budget", status.limit)]
            }
        case "page.trend":
            title("Daily spending")
            trendBars(list(), income: false)
        case "page.calendar", "stats.days":
            title(spec.kind == "page.calendar" ? "Calendar" : "Spending calendar")
            let month = p.interval(.month, containing: inside)
            let points = trend(entries(ledgerID: ledgerID, in: month), in: month, by: .day)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.series = [WebSeries(name: tr("Expense"), color: "orange", values: points.map { $0.expense.double }),
                           WebSeries(name: tr("Income"), color: "blue", values: points.map { $0.income.double })]
            card.chart = "calendar"
        case "page.categories":
            title("Top categories")
            card.rows = sliceRows(slices(list(), income: false, by: .category), limit: 5)
            card.chart = "rows"
        case "page.budget", "stats.budgets":
            title(spec.kind == "page.budget" ? "Budget" : "Budgets")
            card.rows = budgetRows(ledgerID)
            card.chart = "rows"
        case "page.templates":
            title("Templates")
            card.rows = templates.sorted { $0.order < $1.order }.map { t in
                let look = symbol(category: t.transaction.categoryID)
                return WebRow(id: t.id.uuidString, title: t.name, icon: look.0, color: look.1, value: t.transaction.net.double, currency: t.transaction.currency, opens: "template")
            }
            card.chart = "rows"
        case "page.accounts":
            title("Account balances")
            let balances = balances()
            card.rows = openAccounts(in: ledgerID).map { accountRow($0, balances[$0.id] ?? 0) }
            card.chart = "rows"
        case "claims.pending":
            title("Claims")
            let pending = pendingClaims(ledgerID: ledgerID)
            card.figure = money("Waiting to be paid back", pending.reduce(0) { $0 + inBase($1.owed, $1.record.currency) })
            card.rows = pending.prefix(6).map { claim in
                let look = symbol(category: claim.record.categoryID)
                return WebRow(id: claim.record.id.uuidString, title: claim.record.payee.isEmpty ? categoryPath(claim.record.categoryID) : claim.record.payee,
                              sub: claim.record.note, icon: look.0, color: look.1, value: claim.owed.double, currency: claim.record.currency, opens: "claim")
            }
            card.chart = "rows"
        case "stats.breakdown":
            let income = spec.options["income"] == "1"
            title(income ? "Where it came from" : "Where it went")
            let found = slices(list(), income: income, by: spec.options["by"].flatMap(SliceKey.init) ?? .category)
            card.figure = money(income ? "Income" : "Expense", found.reduce(0) { $0 + $1.amount })
            card.rows = sliceRows(found, limit: 8)
            card.chart = "ring"
        case "stats.number":
            let figure = spec.options["figure"].flatMap(StatFigure.init) ?? .daily
            card.figure = value(figure, list())
            if card.title.isEmpty { card.title = card.figure?.label ?? "" }
        case "stats.bars":
            title("Income and expense")
            let entries = list(), sums = totals(entries)
            card.stats = [money("Income", sums.income), money("Expense", sums.expense), money("Balance", sums.balance)]
            trendBars(entries, income: true)
        case "stats.pace":
            title("Spending pace")
            let pace = spendingPace(ledgerID: ledgerID, unit: unit, containing: inside, now: now)
            card.figure = money("Spent", pace.spent)
            if let likely = pace.likelyTotal { card.stats = [money("Likely total", likely), money("Period before", pace.beforeTotal)] }
            card.dates = pace.days.map { $0.date.timeIntervalSince1970 }
            card.unit = "day"
            card.series = [WebSeries(name: tr("Spent"), color: "orange", values: pace.days.map { $0.spent?.double }),
                           WebSeries(name: tr("Period before"), color: "gray", values: pace.days.map { $0.before?.double })]
            card.chart = "line"
        case "stats.balance":
            title("Running balance")
            let points = runningBalance(list(), in: interval, by: step, now: now)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.series = [WebSeries(name: tr("Balance"), color: "teal", values: points.map { $0.value.double })]
            card.figure = money("Balance", points.last?.value ?? 0)
            card.chart = "line"
        case "stats.steps":
            title("From income to balance")
            let steps = balanceSteps(list())
            let top = max(steps.map { max(abs($0.from.double), abs($0.to.double)) }.max() ?? 0, 0.000001)
            card.rows = steps.enumerated().map { i, s in
                WebRow(title: s.name, color: s.kind == .income ? "blue" : s.kind == .left ? "teal" : seriesColors[(i + 1) % seriesColors.count], value: s.amount.double,
                       tile: [max(min(s.from.double, s.to.double), 0) / top, max(max(s.from.double, s.to.double), 0) / top])
            }
            card.chart = "steps"
        case "stats.flow":
            title("Money flow")
            let flow = moneyFlow(list())
            func rows(_ nodes: [MoneyFlow.Node], _ side: String) -> [WebRow] {
                nodes.enumerated().map { i, n in
                    WebRow(title: n.name, sub: side, color: n.kind == .leftOver ? "teal" : n.kind == .category ? seriesColors[i % seriesColors.count] : "gray", value: n.amount.double)
                }
            }
            card.rows = rows(flow.sources, "in") + rows(flow.uses, "out")
            card.chart = "flow"
        case "stats.shape":
            title("Spending shape")
            let before = p.neighbour(unit, of: interval, offset: -1)
            let parts = spendingShape(list(), before: entries(ledgerID: ledgerID, in: before))
            card.names = parts.map(\.name)
            card.series = [WebSeries(name: tr("This period"), color: "orange", values: parts.map { $0.now.double }),
                           WebSeries(name: tr("Period before"), color: "gray", values: parts.map { $0.before.double })]
            card.chart = "radar"
        case "stats.map":
            title("Spending map")
            var rows = sliceRows(slices(list(), income: false, by: .category).filter { $0.amount > 0 }, limit: 12)
            let tiles = treemap(rows.map { $0.value ?? 0 }, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            for i in rows.indices where i < tiles.count { rows[i].tile = [tiles[i].minX, tiles[i].minY, tiles[i].width, tiles[i].height].map(Double.init) }
            card.rows = rows
            card.chart = "map"
        case "stats.heat":
            title("Daily heatmap")
            let year = p.interval(.year, containing: inside)
            let points = trend(entries(ledgerID: ledgerID, in: year), in: year, by: .day)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.series = [WebSeries(name: tr("Expense"), color: "orange", values: points.map { $0.date <= now ? $0.expense.double : nil })]
            card.chart = "heat"
        case "stats.years":
            title("This year and last")
            let found = yearOnYear(ledgerID: ledgerID, containing: inside, now: now)
            card.dates = found.map { $0.date.timeIntervalSince1970 }
            card.unit = "month"
            card.series = [WebSeries(name: tr("Year before"), color: "gray", values: found.map { $0.before.double }),
                           WebSeries(name: tr("This year"), color: "orange", values: found.map { $0.now?.double })]
            card.chart = "bars"
        case "stats.rhythm":
            title("When you spend")
            let rhythm = spendingRhythm(list(), in: interval, now: now)
            card.rows = rhythm.weekdays.map { day in WebRow(title: String(day.weekday), value: day.average.double) }
            card.series = rhythm.weekdays.map { day in WebSeries(name: String(day.weekday), color: "orange", values: day.cells.map { $0.amount.double }) }
            card.chart = "grid"
        case "stats.trend":
            title("Categories over time")
            let found = categoryTrend(ledgerID: ledgerID, months: months ?? 12, now: now)
            card.dates = found.months.map { $0.timeIntervalSince1970 }
            card.unit = "month"
            card.series = found.series.enumerated().map { i, s in
                WebSeries(name: s.name, color: category(s.categoryID)?.color ?? seriesColors[i % seriesColors.count], values: s.values.map(\.double))
            }
            card.chart = "stack"
        case "stats.changes":
            title("What changed")
            card.rows = categoryChanges(ledgerID: ledgerID, unit: unit, containing: inside, now: now).prefix(6).map { change in
                let look = symbol(category: change.slice.categoryID)
                return WebRow(title: change.slice.name, icon: look.0, color: look.1, value: change.difference.double, format: "change", tone: change.difference > 0 ? "bad" : "good")
            }
            card.chart = "rows"
        case "stats.kept":
            title("Savings rate")
            let range = recentMonths(months ?? 12, now: now)
            let points = trend(entries(ledgerID: ledgerID, in: range), in: range, by: .month)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.unit = "month"
            card.series = [WebSeries(name: tr("Savings rate"), color: "green", values: points.map { $0.income > 0 ? (($0.income - $0.expense) / $0.income).double * 100 : nil })]
            card.chart = "bars"
        case "stats.sizes":
            title("Purchase sizes")
            if let sizes = purchaseSizes(list()) {
                card.figure = money("Middle purchase", sizes.median)
                card.names = sizes.bins.map { bin in bin.to.map { "\(bin.from)–\($0)" } ?? "\(bin.from)+" }
                card.series = [WebSeries(name: tr("Records"), color: "purple", values: sizes.bins.map { Double($0.count) })]
                card.chart = "bars"
            }
        case "stats.largest":
            title("Largest expenses")
            card.rows = largest(list(), limit: 5).map(entryRow)
            card.chart = "rows"
        case "assets.worth":
            title("Net worth")
            let now = netWorth()
            card.figure = money("Net worth", now.total)
            card.stats = [money("Assets", now.assets), money("Debts", now.debts)]
            card.series = [WebSeries(name: tr("Net worth"), color: "blue", values: worthLine(months ?? 12).map { $0.worth.total.double })]
            card.chart = "line"
        case "assets.parts":
            let owed = spec.options["side"] == "owed"
            title(owed ? "What you owe" : "What you own")
            let parts = assetParts(by: spec.options["grouping"].flatMap(AssetGrouping.init) ?? .heading, side: owed ? .owed : .owned, now: now)
            card.figure = money(owed ? "Debts" : "Assets", parts.reduce(0) { $0 + $1.amount })
            card.rows = parts.enumerated().map { i, part in
                WebRow(title: part.name, sub: "\(Int((part.share * 100).rounded()))%", color: part.isRest ? "gray" : seriesColors[i % seriesColors.count], value: part.amount.double, fraction: part.share)
            }
            card.chart = "ring"
        case "assets.history":
            title("Growth by type")
            let history = assetHistory(by: spec.options["grouping"].flatMap(AssetGrouping.init) ?? .heading, months: months ?? 12, now: now)
            card.dates = history.points.map { $0.date.timeIntervalSince1970 }
            card.unit = "month"
            card.series = history.parts.enumerated().map { i, part in
                WebSeries(name: part.name, color: part.isRest ? "gray" : seriesColors[i % seriesColors.count], values: history.points.map { $0.amounts[i].double })
            }
            card.chart = "stack"
        case "assets.balances":
            title("Balances compared")
            let parts = assetBalances(by: spec.options["grouping"].flatMap(AssetGrouping.init) ?? .account, sort: spec.options["sort"].flatMap(AssetSort.init) ?? .amount, now: now)
            let top = max(parts.map { abs($0.amount.double) }.max() ?? 0, 0.000001)
            card.rows = parts.prefix(10).map { WebRow(title: $0.name, color: $0.amount < 0 ? "red" : "blue", value: $0.amount.double, fraction: abs($0.amount.double) / top) }
            card.chart = "rows"
        case "assets.gains":
            title("Gain each month")
            let points = worthChanges(months: months ?? 12, now: now)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.unit = "month"
            card.series = [WebSeries(name: tr("Change"), color: "teal", values: points.map { $0.value.double })]
            card.figure = money("This month", points.last?.value ?? 0)
            card.chart = "bars"
        case "assets.flow":
            title("Money in and out")
            let found = assetFlows(by: spec.options["grouping"].flatMap(AssetGrouping.init) ?? .account, months: months ?? 1, now: now).prefix(6)
            card.names = found.map(\.name)
            card.series = [WebSeries(name: tr("In"), color: "blue", values: found.map { $0.received.double }),
                           WebSeries(name: tr("Out"), color: "orange", values: found.map { $0.spent.double })]
            card.chart = "bars"
        case "assets.balance":
            title("Assets and debts")
            let history = worthLine(months ?? 12)
            card.series = [WebSeries(name: tr("Assets"), color: "blue", values: history.map { $0.worth.assets.double }),
                           WebSeries(name: tr("Debts"), color: "red", values: history.map { $0.worth.debts.double })]
            card.chart = "line"
        case "assets.changes":
            title("What moved")
            card.rows = accountChanges(months: months ?? 1, now: now).prefix(6).compactMap { change in
                account(change.id).map { a in
                    WebRow(id: a.id.uuidString, title: a.name, icon: a.icon, color: a.color, value: change.amount.double, format: "change", tone: change.amount < 0 ? "bad" : "good", opens: "account")
                }
            }
            card.chart = "rows"
        case "assets.limits":
            title("Credit used")
            card.rows = creditUse().compactMap { use in
                account(use.id).map { a in
                    WebRow(id: a.id.uuidString, title: a.name, sub: "\(Int((use.share * 100).rounded()))%", icon: a.icon, color: a.color, value: use.owed.double,
                           currency: a.currency, fraction: min(use.share, 1), tone: use.share > 0.8 ? "bad" : "", opens: "account")
                }
            }
            card.chart = "rows"
        case "assets.cards":
            title("Cards to pay")
            let day = DateFormatter()
            day.dateStyle = .medium
            day.timeZone = p.calendar.timeZone
            card.rows = openAccounts().compactMap { a in
                creditStatus(a.id, now: now).map { status in
                    WebRow(id: a.id.uuidString, title: a.name, sub: day.string(from: status.dueDate), icon: a.icon, color: a.color, value: status.statementDue.double,
                           currency: a.currency, opens: "account")
                }
            }
            card.chart = "rows"
        case "assets.debts":
            title("Lent and borrowed")
            let balances = balances()
            let people = openAccounts().filter { $0.type == .receivable || $0.type == .payable }
            func sum(_ type: AccountType) -> Decimal { people.filter { $0.type == type }.reduce(0) { $0 + inBase(balances[$1.id] ?? 0, $1.currency) } }
            card.stats = [money("Lent to others", sum(.receivable)), money("Borrowed from others", -sum(.payable))]
            card.rows = people.map { accountRow($0, balances[$0.id] ?? 0) }
            card.chart = "rows"
        case "assets.account":
            guard let chosen = account(spec.options["account"].flatMap { UUID(uuidString: $0) }) ?? openAccounts().first else { return nil }
            if card.title.isEmpty { card.title = chosen.name }
            let points = balanceHistory(chosen.id, months: months ?? 12, now: now)
            card.dates = points.map { $0.date.timeIntervalSince1970 }
            card.unit = "month"
            card.series = [WebSeries(name: chosen.name, color: "blue", values: points.map { $0.value.double })]
            card.figure = WebValue(label: tr("Balance"), value: balance(chosen.id).double)
            card.chart = "line"
        case "live.clock":
            title("Clock")
            card.chart = "clock"
        default: return nil
        }
        return card
    }
}
