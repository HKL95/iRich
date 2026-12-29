import IRichCore
import SwiftUI

// The main figures of a page, and the cards that first came with the Records page. Any page can show them.

extension CardBoard {
    static let records = CardBoard("cards.home", groups: [.spending, .everyday, .assets], standard: [Card("page.summary"), Card("page.trend")], old: {
        // Until version 0.1.55 these were fixed parts of the page, turned on and off in Layout and look.
        let layout = Layout.shared
        var cards = layout.visibleCards.compactMap { part -> Card? in
            switch part {
            case .summary: Card("page.summary", options: layout.shows(.budget) ? [:] : ["budget": "0"])
            case .budget: layout.shows(.summary) ? nil : Card("page.budget")
            case .trend: Card("page.trend")
            case .calendar: Card("page.calendar")
            case .quickAdd: Card("page.templates")
            case .accounts: Card("page.accounts")
            case .categories: Card("page.categories")
            }
        }
        cards += CardBoard.saved("cards.records") ?? []
        return cards
    })
}

extension EnvironmentValues {
    /// The day whose records the page shows. nil on pages without a list of records.
    @Entry var pickedDay: Binding<Date?>?
}

extension PageScope {
    /// The month a card shows when the page's period may be longer or shorter: the one that holds its last day so far.
    @MainActor func month(_ db: Database) -> DateInterval {
        let now = interval(db), last = min(now.end.addingTimeInterval(-1), max(Date(), now.start))
        return db.periods.interval(.month, containing: last)
    }

    /// The budget for everything in the page's month, when the page shows just one ledger's month.
    @MainActor func budget(_ db: Database) -> BudgetStatus? {
        guard dates == nil, unit == .month, account == nil, ledger != nil || db.ledgers.count == 1 else { return nil }
        return db.monthBudget(interval(db), ledger)
    }
}

extension Database {
    /// The budget for everything in a month, when the ledger has one.
    func monthBudget(_ month: DateInterval, _ ledger: UUID? = nil) -> BudgetStatus? {
        budgets.first { $0.ledgerID == ledger ?? settings.defaultLedgerID && $0.categoryID == nil && $0.period == .month }.map { budgetStatus($0, on: month.start) }
    }
}

extension CardKind {
    static let page: [CardKind] = [
        CardKind("page.summary", "Summary", "What you spent, what came in and what is left", icon: "wallet.bifold", group: .spending, sizes: [.small, .tall, .medium, .large, .huge], isHero: true) { SummaryCard(card: $0) }
            .choices { $card in
                Picker("Main figure", selection: $card.choice("figure", StatFigure.expense)) { ForEach(StatFigure.allCases, id: \.self) { Text($0.title).tag($0) } }
                Toggle("Budget", isOn: $card.flag("budget", true))
                HideAmounts()
                PeriodChoice(card: $card)
            }
            .detail { _ in HideAmounts(isButton: true) }
            .figure { StatFigureText(card: $0, figure: $0.choice("figure", StatFigure.expense)) },
        CardKind("page.trend", "Daily spending", "One bar for each day of the month. On Records, tap a bar to see that day", icon: "chart.bar", group: .spending, isInteractive: true) { DailyCard(card: $0) }
            .figure { StatFigureText(card: $0, figure: .expense) },
        CardKind("page.calendar", "Calendar", "The month with what you spent and received each day", icon: "calendar", group: .spending, isInteractive: true) { CalendarCard(card: $0) },
        CardKind("page.categories", "Top categories", "Where most of the month's money went", icon: "cart", group: .spending, sizes: [.small, .tall, .medium, .large]) { TopCategoriesCard(card: $0) },
        CardKind("page.budget", "Budget", "What is left of the month's budget", icon: "target", group: .spending, sizes: [.small, .medium]) { BudgetCard(card: $0) },
        CardKind("page.templates", "Templates", "Your templates, ready to record with one tap", icon: "bolt", group: .everyday, sizes: [.small, .tall, .medium]) { TemplatesCard(card: $0) },
        CardKind("page.accounts", "Account balances", "What is in each account now", icon: "building.columns", group: .assets, sizes: [.small, .tall, .medium, .large]) { BalancesList(card: $0) }
            .page { AllBalancesPage(account: $0.uuid("open")) },
    ]
}

/// Hides or shows every amount in the app.
private struct HideAmounts: View {
    @AppStorage("hideAmounts") private var hidden = false
    var isButton = false
    var body: some View {
        if isButton {
            Button { hidden.toggle() } label: { Image(systemName: hidden ? "eye.slash" : "eye").font(.footnote).frame(width: 34, height: 30).contentShape(Rectangle()) }
                .buttonStyle(.borderless)
                .accessibilityLabel(hidden ? "Show amounts" : "Hide amounts")
        } else { Toggle("Hide amounts", isOn: $hidden) }
    }
}

// MARK: Summary

private struct SummaryCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var card: Card

    var body: some View {
        let db = store.db, scope = page.own(card, db), now = scope.interval(db), base = db.settings.baseCurrency
        let entries = db.entries(ledgerID: scope.ledger, accountID: scope.account, in: now), since = db.firstDay(ledgerID: scope.ledger, accountID: scope.account)
        let main = card.choice("figure", StatFigure.expense), others = Array([StatFigure.expense, .income, .balance].filter { $0 != main }.prefix(2))
        let value: (StatFigure) -> Decimal? = { db.figure($0, entries, in: now, since: since) }
        let budget = card.flag("budget", true) ? scope.budget(db) : nil
        switch card.size {
        case .small, .tall:
            VStack(alignment: .leading, spacing: 6) {
                big(main, value(main), base, .title2)
                if card.isTall {
                    if let budget { HStack { Spacer(minLength: 0); Ring(fraction: budget.fraction, color: tint, size: 92); Spacer(minLength: 0) }.padding(.vertical, 6) } else {
                        bars(entries, now).frame(height: 84).padding(.vertical, 6)
                    }
                }
                ForEach(card.isTall ? others + [main == .daily ? .count : .daily] : others, id: \.self) { figure in
                    HStack(spacing: 4) {
                        Text(figure.title).opacity(0.8)
                        Spacer(minLength: 2)
                        FigureValue(figure: figure, value: value(figure), currency: base).fontWeight(.semibold)
                    }
                    .font(.caption).lineLimit(1).minimumScaleFactor(0.6)
                }
                if let budget, !card.isTall { bar(budget) }
            }
        case .large, .huge:
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        big(main, value(main), base, .largeTitle)
                        if main == .expense || main == .income, let past = scope.earlier {
                            let sums = db.totals(db.entries(ledgerID: scope.ledger, accountID: scope.account, in: past))
                            Change(now: value(main) ?? 0, before: main == .income ? sums.income : sums.expense, yearAgo: scope.yearAgo, color: tint.opacity(0.85))
                        }
                    }
                    Spacer(minLength: 8)
                    if let budget { Ring(fraction: budget.fraction, color: tint, size: 58).accessibilityLabel("Budget used") }
                }
                if card.size == .huge { bars(entries, now).frame(height: 96) }
                HStack(alignment: .top) { ForEach(others + [main == .daily ? .count : .daily], id: \.self) { small($0, value($0), base) } }
                if let budget { left(budget, base) }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    big(main, value(main), base, .title2).layoutPriority(1)
                    ForEach(others, id: \.self) { small($0, value($0), base) }
                }
                if let budget { HStack(spacing: 8) { bar(budget); left(budget, base, isShort: true).fixedSize() } }
            }
        }
    }

    /// White on the coloured card, and the app's colour on a plain one.
    private var tint: Color { card.flag("plain") ? Layout.shared.accentColor : .white }

    private func big(_ figure: StatFigure, _ value: Decimal?, _ base: String, _ size: Font.TextStyle) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(figure.title).font(.caption).opacity(0.8)
            FigureValue(figure: figure, value: value, currency: base).font(.system(size, design: .rounded).weight(.bold))
        }
        .lineLimit(1).minimumScaleFactor(0.5)
        .accessibilityElement(children: .combine)
    }

    private func small(_ figure: StatFigure, _ value: Decimal?, _ base: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(figure.title).font(.caption).opacity(0.8)
            FigureValue(figure: figure, value: value, currency: base).font(.subheadline.weight(.semibold))
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func bar(_ budget: BudgetStatus) -> some View {
        GeometryReader { space in
            Capsule().fill(tint.opacity(0.25))
                .overlay(alignment: .leading) { Capsule().fill(budget.remaining < 0 && card.flag("plain") ? .red : tint).frame(width: space.size.width * min(max(budget.fraction, 0), 1)) }
        }
        .frame(height: 5)
        .accessibilityElement().accessibilityLabel("Budget used").accessibilityValue(budget.fraction.formatted(.percent.precision(.fractionLength(0))))
    }

    private func left(_ budget: BudgetStatus, _ base: String, isShort: Bool = false) -> some View {
        HStack(spacing: 4) {
            if budget.remaining < 0 { Image(systemName: "exclamationmark.triangle.fill"); MoneyText(-budget.remaining, base).fontWeight(.semibold); Text("over budget") } else if !isShort, let daily = budget.perDay() {
                MoneyText(daily, base).fontWeight(.semibold); Text("a day keeps you on budget")
            } else { MoneyText(budget.remaining, base).fontWeight(.semibold); Text("left") }
        }
        .font(.caption).lineLimit(1)
    }

    private func bars(_ entries: [StatEntry], _ now: DateInterval) -> some View {
        GlanceBars(values: store.db.trend(entries, in: now, by: now.bucket).filter { $0.date <= Date() }.map(\.expense.double), color: tint.opacity(0.85))
    }
}

// MARK: Budget

private struct BudgetCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var card: Card

    var body: some View {
        let db = store.db, base = db.settings.baseCurrency
        if let status = db.monthBudget(page.month(db), page.ledger) {
            if card.isSmall {
                HStack { Spacer(minLength: 0); Ring(fraction: status.fraction, color: status.remaining < 0 ? .red : Layout.shared.accentColor, size: 70); Spacer(minLength: 0) }
                HStack(spacing: 4) { MoneyText(abs(status.remaining), base).fontWeight(.semibold); status.remaining < 0 ? Text("over budget") : Text("left") }.font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            } else { BudgetBar(status: status, currency: base).padding(.vertical, 4) }
        } else { Text("No budgets yet").font(.footnote).foregroundStyle(.secondary) }
    }
}

struct BudgetBar: View {
    var status: BudgetStatus
    var currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: min(max(status.fraction, 0), 1)).tint(status.remaining < 0 ? .red : Layout.shared.accentColor)
            HStack(spacing: 4) {
                if status.remaining < 0 {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    MoneyText(-status.remaining, currency)
                    Text("over budget")
                } else {
                    MoneyText(status.remaining, currency)
                    Text("left of")
                    MoneyText(status.limit, currency)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

enum PeriodTitle {
    static func text(_ unit: PeriodUnit, _ interval: DateInterval, _ settings: Settings) -> String {
        let last = interval.end.addingTimeInterval(-1)
        switch unit {
        case .day: return interval.start.formatted(date: .abbreviated, time: .omitted)
        case .month where settings.monthStartDay == 1: return interval.start.formatted(.dateTime.month(.wide).year())
        case .year where settings.monthStartDay == 1: return interval.start.formatted(.dateTime.year())
        default: return "\(interval.start.formatted(.dateTime.day().month().year())) – \(last.formatted(.dateTime.day().month()))"
        }
    }
}

// MARK: Days

/// One bar for each day of the month. On Records, tapping a bar shows that day's records.
private struct DailyCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    @Environment(\.pickedDay) private var shared
    @State private var own: Date?
    var card: Card

    var body: some View {
        let db = store.db, c = db.periods.calendar, base = db.settings.baseCurrency, month = page.month(db)
        let points = db.trend(db.entries(ledgerID: page.ledger, accountID: page.account, in: month), in: month, by: .day)
        // One very large day, such as rent, would flatten all the others. It is cut off, and drawn with a gap to show that.
        let sizes = points.map(\.expense.double).filter { $0 > 0 }.sorted()
        let usual = sizes.isEmpty ? 0 : sizes[sizes.count / 2], top = max(min(sizes.last ?? 0, usual * 5), 1)
        let chosen = (shared ?? $own).wrappedValue
        let picked = card.isSmall ? nil : points.first { p in chosen.map { c.isDate($0, inSameDayAs: p.date) } ?? false }
        VStack(alignment: .leading, spacing: 8) {
            if card.isSmall { MoneyText(points.reduce(0) { $0 + $1.expense }, base).font(.system(.title3, design: .rounded).weight(.bold)).lineLimit(1).minimumScaleFactor(0.5) }
            GeometryReader { space in
                HStack(alignment: .bottom, spacing: card.isSmall ? 1.5 : 3) {
                    ForEach(points) { point in
                        let share = min(1, max(0, point.expense.double) / top), isCut = point.expense.double > top
                        RoundedRectangle(cornerRadius: card.isSmall ? 1.5 : 3)
                            .fill(point.expense > 0 ? Color.expense.opacity(picked == nil || picked?.id == point.id ? 1 : 0.35) : Color(.tertiarySystemFill))
                            .frame(height: point.expense > 0 ? max(4, share * space.size.height) : 3)
                            .overlay(alignment: .top) { if isCut { Rectangle().frame(height: 2).padding(.top, 7).blendMode(.destinationOut) } }
                            .compositingGroup()
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    }
                }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    guard !points.isEmpty else { return }
                    let day = points[min(points.count - 1, max(0, Int(tap.location.x / space.size.width * CGFloat(points.count))))].date
                    Layout.shared.animate { (shared ?? $own).wrappedValue = picked?.date == day ? nil : day }
                }, isEnabled: !card.isSmall)
            }
            .frame(height: card.isLarge ? 130 : card.isSmall ? 54 : 48)
            .accessibilityElement()
            .accessibilityLabel("Daily spending")
            .accessibilityIdentifier("daily-bars")
            HStack {
                if let first = points.first, let last = points.last {
                    Text(first.date.formatted(.dateTime.day().month()))
                    Spacer()
                    if let picked {
                        Button { Layout.shared.animate { (shared ?? $own).wrappedValue = nil } } label: {
                            HStack(spacing: 5) {
                                Text(picked.date.formatted(.dateTime.day().month()))
                                MoneyText(picked.expense, base).fontWeight(.semibold)
                                Image(systemName: "xmark.circle.fill")
                            }
                            .font(.footnote).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Show the whole month")
                        Spacer()
                    }
                    Text(last.date.formatted(.dateTime.day().month()))
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
            .frame(minHeight: 18)
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }
}

/// The month as a calendar. On Records, tapping a day shows that day's records.
private struct CalendarCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    @Environment(\.pickedDay) private var shared
    @AppStorage("hideAmounts") private var hidden = false
    @State private var own: Date?
    var card: Card

    var body: some View {
        let db = store.db, p = db.periods, c = p.calendar, month = page.month(db)
        let points = db.trend(db.entries(ledgerID: page.ledger, accountID: page.account, in: month), in: month, by: .day)
        if card.isSmall { MonthDots(points: points).frame(height: 104) } else {
            let lead = (c.component(.weekday, from: month.start) - c.firstWeekday + 7) % 7
            let symbols = (0..<7).map { c.veryShortStandaloneWeekdaySymbols[($0 + c.firstWeekday - 1) % 7] }
            let chosen = (shared ?? $own).wrappedValue
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: card.isLarge ? 10 : 4) {
                ForEach(0..<7, id: \.self) { Text(symbols[$0]).font(.caption2).foregroundStyle(.secondary) }
                ForEach(0..<lead, id: \.self) { i in Color.clear.frame(height: 1).id("lead\(i)") }
                ForEach(points) { point in
                    let isChosen = chosen.map { c.isDate($0, inSameDayAs: point.date) } ?? false
                    Button { Layout.shared.animate { (shared ?? $own).wrappedValue = isChosen ? nil : point.date } } label: {
                        VStack(spacing: 1) {
                            Text("\(c.component(.day, from: point.date))").font(card.isLarge ? .body : .callout).fontWeight(c.isDateInToday(point.date) ? .bold : .regular)
                            Text(short(point.expense)).foregroundStyle(Color.primary)
                            Text(short(point.income)).foregroundStyle(Color.income)
                        }
                        .font(.system(size: card.isLarge ? 11 : 9)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: card.isLarge ? 54 : 42)
                        .background(isChosen ? Layout.shared.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(point.date.formatted(date: .abbreviated, time: .omitted)), spent \(short(point.expense)), income \(short(point.income))")
                }
            }
        }
    }

    private func short(_ value: Decimal) -> String {
        value == 0 ? " " : hidden ? "•••" : value.double.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
    }
}

// MARK: Categories, templates and accounts

private struct TopCategoriesCard: View {
    @Environment(Store.self) private var store
    @Environment(\.pageScope) private var page
    var card: Card

    var body: some View {
        let db = store.db, limit = card.size == .small ? 3 : card.isTall ? 7 : card.isLarge ? 8 : 4
        let top = db.slices(db.entries(ledgerID: page.ledger, accountID: page.account, in: page.month(db)), income: false, by: .category).filter { $0.amount > 0 }.prefix(limit)
        VStack(alignment: .leading, spacing: card.isSmall ? 7 : 10) {
            if top.isEmpty { Text("Nothing spent this month.").font(.footnote).foregroundStyle(.secondary) }
            ForEach(top) { slice in
                let category = db.category(slice.categoryID)
                HStack(spacing: card.isSmall ? 7 : 10) {
                    IconBadge(icon: category?.icon ?? "questionmark", color: category?.color ?? "gray", size: card.isSmall ? 24 : 28)
                    if card.isSmall {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(slice.name).lineLimit(1)
                            MoneyText(slice.amount, db.settings.baseCurrency).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    } else {
                        Text(slice.name).lineLimit(1)
                        Spacer()
                        Text(slice.share.formatted(.percent.precision(.fractionLength(0)))).font(.caption).foregroundStyle(.secondary)
                        MoneyText(slice.amount, db.settings.baseCurrency)
                    }
                }
                .font(card.isSmall ? .caption : .subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, card.isSmall ? 0 : 4)
    }
}

private struct TemplatesCard: View {
    @Environment(Store.self) private var store
    var card: Card

    var body: some View {
        let templates = store.db.templates.sorted { $0.order < $1.order }
        if templates.isEmpty {
            Text("Save a template and it appears here, ready to record with one tap.").font(card.isSmall ? .caption : .footnote).foregroundStyle(.secondary)
        } else if card.isSmall {
            VStack(spacing: 6) { ForEach(templates.prefix(card.isTall ? 6 : 2)) { button($0, isWide: true) } }
        } else {
            ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(templates) { button($0) } } }
        }
    }

    private func button(_ template: Template, isWide: Bool = false) -> some View {
        Button { store.use(template) } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(template.name).font(.subheadline.weight(.medium)).lineLimit(1)
                Group { if template.transaction.amount > 0 { MoneyText(template.transaction.net, template.transaction.currency) } else { Text("Any amount") } }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: isWide ? .infinity : nil, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, isWide ? 5 : 8)
            .background(Color.tileFill, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(PressStyle())
    }
}

private struct BalancesList: View {
    @Environment(Store.self) private var store
    @Environment(\.cardBoard) private var board
    var card: Card

    var body: some View {
        let db = store.db, balances = db.balances(), accounts = db.accounts.filter { !$0.archived && !$0.hidden }.sorted { $0.order < $1.order }
        if accounts.isEmpty { Text("No accounts yet").font(.footnote).foregroundStyle(.secondary) } else if card.size == .medium {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(accounts) { account in
                        Button { open(account) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                IconBadge(icon: account.icon, color: account.color, size: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    MoneyText(balances[account.id] ?? 0, account.currency).font(.subheadline.weight(.semibold)).lineLimit(1)
                                }
                            }
                            .frame(minWidth: 96, alignment: .leading)
                            .padding(12)
                            .background(Color.named(account.color).opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        } else {
            VStack(spacing: card.isSmall ? 7 : 10) {
                ForEach(accounts.prefix(card.size == .small ? 3 : card.isTall ? 7 : 8)) { account in
                    HStack(spacing: 7) {
                        IconBadge(icon: account.icon, color: account.color, size: card.isSmall ? 24 : 30)
                        let line = card.isSmall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout())
                        line {
                            Text(account.name).lineLimit(1).foregroundStyle(card.isSmall ? .secondary : .primary)
                            if !card.isSmall { Spacer() }
                            MoneyText(balances[account.id] ?? 0, account.currency).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        if card.isSmall { Spacer(minLength: 0) }
                    }
                    .font(card.isSmall ? .caption : .subheadline)
                }
            }
        }
    }

    private func open(_ account: Account) {
        var page = card
        page.options["open"] = account.id.uuidString
        board?.open(page)
    }
}

/// One account, or all of them.
private struct AllBalancesPage: View {
    @Environment(Store.self) private var store
    var account: UUID?

    var body: some View {
        if let account { AccountDetail(id: account) } else {
            let db = store.db, balances = db.balances()
            List { Group {
                ForEach(db.accounts.filter { !$0.archived && !$0.hidden }.sorted { $0.order < $1.order }) { one in
                    NavigationLink { AccountDetail(id: one.id) } label: { AccountRow(account: one, balance: balances[one.id] ?? 0) }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Account balances")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
