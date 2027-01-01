import Foundation

// Everything the user records lives in one `Database` value that is saved as JSON.
// When adding a stored property later, make it optional so older files still open.

public enum TransactionKind: String, Codable, CaseIterable, Sendable {
    case expense, income, transfer
}

public enum ClaimState: String, Codable, CaseIterable, Sendable {
    case none, pending, settled
}

/// What created a transaction, when it was not typed in by hand.
public enum TransactionSource: String, Codable, Sendable {
    case recurring, installment, loan, saving, reconcile, claimPayment, claimDifference, imported
}

public struct Transaction: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var ledgerID: UUID
    public var kind: TransactionKind
    /// Price before any discount, in `currency`.
    public var amount: Decimal
    public var currency: String
    public var discount: Decimal = 0
    /// Transfer fee, charged to the sending account.
    public var fee: Decimal = 0
    public var accountID: UUID?
    public var toAccountID: UUID?
    /// Overrides how much `accountID` moves, in that account's currency.
    public var accountAmount: Decimal?
    /// Overrides how much `toAccountID` receives, in that account's currency.
    public var toAmount: Decimal?
    public var categoryID: UUID?
    public var payee = ""
    public var note = ""
    public var tags: [String] = []
    public var place = ""
    public var photos: [String] = []
    public var date: Date
    public var excludeFromStats = false
    public var excludeFromBudget = false
    public var claim: ClaimState = .none
    /// Set on a refund: the expense it gives money back for.
    public var refundOf: UUID?
    /// Set on a reimbursement: the claimed expense it pays back.
    public var claimOf: UUID?
    public var source: TransactionSource?
    public var sourceID: UUID?
    public var sourceIndex: Int?
    /// Where it happened, for the map.
    public var latitude: Double?
    public var longitude: Double?
    /// Shared by the parts of one purchase that was paid from several accounts.
    public var splitID: UUID?

    public init(ledgerID: UUID, kind: TransactionKind, amount: Decimal, currency: String, date: Date) {
        self.ledgerID = ledgerID
        self.kind = kind
        self.amount = amount
        self.currency = currency
        self.date = date
    }

    /// What was actually paid or received.
    public var net: Decimal { kind == .transfer ? amount : amount - discount }

    /// Part of a reimbursement, which has to be undone before this can change.
    /// Settled claims from an import have no payment tied to them, so those stay free.
    public var isLocked: Bool { claim == .settled && source != .imported || claimOf != nil }
}

public enum CategoryKind: String, Codable, CaseIterable, Sendable { case expense, income }

public struct Category: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var kind: CategoryKind
    public var name: String
    public var icon: String
    public var color: String
    public var parentID: UUID?
    public var order: Int = 0
    public var archived = false
    /// The ledgers that offer this category. nil means all of them.
    public var ledgerIDs: [UUID]?

    public init(kind: CategoryKind, name: String, icon: String, color: String, parentID: UUID? = nil, order: Int = 0) {
        self.kind = kind; self.name = name; self.icon = icon; self.color = color
        self.parentID = parentID; self.order = order
    }
}

public enum AccountType: String, Codable, CaseIterable, Sendable {
    case cash, bank, eWallet, creditCard, investment, savings, prepaid, loan, receivable, payable, allowance, other

    public var title: String {
        switch self {
        case .cash: tr("Cash")
        case .bank: tr("Bank account")
        case .eWallet: tr("E-wallet")
        case .creditCard: tr("Credit card")
        case .investment: tr("Investment")
        case .savings: tr("Savings")
        case .prepaid: tr("Prepaid card")
        case .loan: tr("Loan")
        case .receivable: tr("Lent to others")
        case .payable: tr("Borrowed from others")
        case .allowance: tr("Card someone else pays")
        case .other: tr("Other")
        }
    }

    public var icon: String {
        switch self {
        case .cash: "banknote"
        case .bank: "building.columns"
        case .eWallet: "iphone"
        case .creditCard: "creditcard"
        case .investment: "chart.line.uptrend.xyaxis"
        case .savings: "tray.full"
        case .prepaid: "giftcard"
        case .loan: "house"
        case .receivable: "arrow.up.forward.circle"
        case .payable: "arrow.down.backward.circle"
        case .allowance: "person.crop.rectangle"
        case .other: "square.grid.2x2"
        }
    }
}

public struct Account: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var type: AccountType
    /// The type the user made for it, by name. Empty means it sits under `type`.
    public var group = ""
    public var currency: String
    /// Balance before any recorded transaction. Debts are negative.
    public var openingBalance: Decimal = 0
    /// The day `openingBalance` was right. Records from before it are kept but don't move the balance. nil counts them all.
    public var startDate: Date?
    public var icon: String
    public var color: String
    public var note = ""
    public var order = 0
    public var archived = false
    public var hidden = false
    public var excludeFromNetWorth = false
    public var creditLimit: Decimal?
    public var statementDay: Int?
    public var dueDay: Int?
    public var loan: LoanTerms?
    /// The ledgers that offer this account. nil means all of them.
    public var ledgerIDs: [UUID]?
    /// When money lent or borrowed should be paid back.
    public var settleBy: Date?
    /// What an investment account holds. nil and empty both mean nothing is listed.
    public var holdings: [Holding]?
    /// Whether the holdings are priced live. nil means off.
    public var livePrices: Bool?

    public init(name: String, type: AccountType, currency: String, color: String = "teal") {
        self.name = name; self.type = type; self.currency = currency
        self.icon = type.icon; self.color = color
    }
}

public struct Ledger: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var icon: String
    public var color: String
    public var archived = false
    /// The accounts in this ledger's own order. nil follows the order of the accounts themselves.
    public var accountOrder: [UUID]?

    public init(name: String, icon: String = "book.closed", color: String = "teal") {
        self.name = name; self.icon = icon; self.color = color
    }
}

public enum PeriodUnit: String, Codable, CaseIterable, Sendable { case day, week, month, year }

public struct Budget: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var ledgerID: UUID
    /// nil means the whole ledger.
    public var categoryID: UUID?
    public var period: PeriodUnit
    /// In the base currency.
    public var amount: Decimal
    public var carryForward = false
    public var startDate: Date

    public init(ledgerID: UUID, categoryID: UUID? = nil, period: PeriodUnit, amount: Decimal, carryForward: Bool = false, startDate: Date) {
        self.ledgerID = ledgerID; self.categoryID = categoryID; self.period = period
        self.amount = amount; self.carryForward = carryForward; self.startDate = startDate
    }
}

public struct Recurring: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var template: Transaction
    public var unit: PeriodUnit
    public var every: Int
    public var startDate: Date
    public var endDate: Date?
    public var maxCount: Int?
    /// Index of the next occurrence to record.
    public var nextIndex = 0
    public var paused = false

    public init(name: String, template: Transaction, unit: PeriodUnit, every: Int = 1, startDate: Date) {
        self.name = name; self.template = template; self.unit = unit
        self.every = every; self.startDate = startDate
    }
}

public struct Template: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var transaction: Transaction
    public var order = 0
    /// Opens the filled-in record to look over instead of saving it straight away.
    public var asksFirst: Bool?

    public init(name: String, transaction: Transaction) {
        self.name = name; self.transaction = transaction
    }
}

public enum DebtRecognition: String, Codable, CaseIterable, Sendable { case perPeriod, upfront }
public enum InterestPosting: String, Codable, CaseIterable, Sendable { case spread, firstPeriod }
public enum RoundingSlot: String, Codable, CaseIterable, Sendable { case first, last }

public struct InstallmentPlan: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var ledgerID: UUID
    public var accountID: UUID?
    public var categoryID: UUID?
    public var currency: String
    public var principal: Decimal
    public var totalInterest: Decimal = 0
    public var periods: Int
    public var firstDate: Date
    /// Periods already billed before this plan was added.
    public var postedPeriods = 0
    /// Whether to also record the periods counted in `postedPeriods`.
    public var recordPostedPeriods = false
    public var debt: DebtRecognition = .perPeriod
    public var interest: InterestPosting = .spread
    public var rounding: RoundingSlot = .last
    public var nextIndex = 0
    /// True when this pays off spending already on the card, so only the interest is new spending.
    public var isCardBill: Bool?

    public init(name: String, ledgerID: UUID, currency: String, principal: Decimal, periods: Int, firstDate: Date) {
        self.name = name; self.ledgerID = ledgerID; self.currency = currency
        self.principal = principal; self.periods = periods; self.firstDate = firstDate
    }
}

public enum RepaymentMethod: String, Codable, CaseIterable, Sendable {
    case equalPayment, equalPrincipal, interestFirst, flatInterest

    public var title: String {
        switch self {
        case .equalPayment: tr("Same payment every month")
        case .equalPrincipal: tr("Payments that get smaller")
        case .interestFirst: tr("Interest only, loan repaid at the end")
        case .flatInterest: tr("Flat rate")
        }
    }
}

public struct RateChange: Codable, Hashable, Sendable {
    public var effective: Date
    /// Annual rate in percent.
    public var rate: Decimal
    public init(effective: Date, rate: Decimal) { self.effective = effective; self.rate = rate }
}

public struct LoanTerms: Codable, Hashable, Sendable {
    public var principal: Decimal
    /// Annual rate in percent.
    public var annualRate: Decimal
    public var periods: Int
    public var firstRepayment: Date
    public var method: RepaymentMethod
    public var paidPeriods = 0
    public var payFromAccountID: UUID?
    public var receivingAccountID: UUID?
    public var interestCategoryID: UUID?
    public var ledgerID: UUID
    public var rateChanges: [RateChange] = []
    /// Principal per period, for banks whose figures differ. Must add up to `principal`.
    public var customPrincipal: [Decimal]?
    public var nextIndex = 0

    public init(principal: Decimal, annualRate: Decimal, periods: Int, firstRepayment: Date, method: RepaymentMethod, ledgerID: UUID) {
        self.principal = principal; self.annualRate = annualRate; self.periods = periods
        self.firstRepayment = firstRepayment; self.method = method; self.ledgerID = ledgerID
    }
}

public enum SavingMode: String, Codable, CaseIterable, Sendable {
    case fixed, flexible, weeks52, days365

    public var title: String {
        switch self {
        case .fixed: tr("Fixed amount")
        case .flexible: tr("Flexible")
        case .weeks52: tr("52 weeks")
        case .days365: tr("365 days")
        }
    }
}

public struct SavingDeposit: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// Which planned step this ticks off. nil for a free deposit.
    public var step: Int?
    public var amount: Decimal
    public var date: Date
    public var transactionID: UUID?
    public var note: String?

    public init(step: Int?, amount: Decimal, date: Date) {
        self.step = step; self.amount = amount; self.date = date
    }
}

public struct SavingGoal: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var icon = "star"
    public var color = "teal"
    public var currency: String
    public var mode: SavingMode
    public var startDate: Date
    public var endDate: Date?
    /// Amount per step, or the whole target in flexible mode.
    public var amount: Decimal
    public var increment: Decimal = 0
    public var unit: PeriodUnit = .month
    public var steps = 12
    public var accountID: UUID?
    public var deposits: [SavingDeposit] = []
    public var archived: Bool?

    public init(name: String, currency: String, mode: SavingMode, startDate: Date, amount: Decimal) {
        self.name = name; self.currency = currency; self.mode = mode
        self.startDate = startDate; self.amount = amount
    }
}

public struct TagStyle: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var color = "gray"
    public var group = ""
    public var archived = false
    public var order = 0

    public init(name: String) {
        self.name = name
        // Two devices that style the same tag have to agree on its id.
        id = UUID(seed: "tag.\(name)")
    }
}

public struct Settings: Codable, Hashable, Sendable {
    public var baseCurrency: String
    /// Value of one unit of each currency, in the base currency.
    public var rates: [String: Decimal] = [:]
    public var ratesUpdated: Date?
    /// The last price read for each holding's ticker, in the currency it is quoted in. Taken like the rates, so not a change by the user.
    public var holdingPrices: [String: HoldingPrice]?
    public var monthStartDay = 1
    /// 1 is Sunday, matching `Calendar.firstWeekday`.
    public var weekStart = 2
    public var defaultLedgerID: UUID
    public var defaultAccountID: UUID?

    public init(baseCurrency: String, defaultLedgerID: UUID) {
        self.baseCurrency = baseCurrency; self.defaultLedgerID = defaultLedgerID
    }
}

public struct Database: Codable, Sendable {
    public static let currentVersion = 1

    public var version = Database.currentVersion
    public var settings: Settings
    public var ledgers: [Ledger]
    public var accounts: [Account] = []
    public var categories: [Category] = []
    public var transactions: [Transaction] = []
    public var budgets: [Budget] = []
    public var recurring: [Recurring] = []
    public var templates: [Template] = []
    public var installments: [InstallmentPlan] = []
    public var savings: [SavingGoal] = []
    /// Colours, groups and order for tags. A tag without an entry here still works.
    public var tagStyles: [TagStyle]?
    /// Account types the user made.
    public var accountKinds: [AccountKind]?
    /// The user's "description says this, file it there" rules.
    public var categoryRules: [CategoryRule]?

    public init(baseCurrency: String) {
        var ledger = Ledger(name: "Personal")
        ledger.id = UUID(seed: "ledger.Personal")
        ledgers = [ledger]
        settings = Settings(baseCurrency: baseCurrency, defaultLedgerID: ledger.id)
    }

    /// A new user's starting point: common categories and one cash account.
    public static func starter(baseCurrency: String, chinese: Bool = false) -> Database {
        var db = Database(baseCurrency: baseCurrency)
        func name(_ english: String) -> String { chinese ? chineseNames[english] ?? english : english }
        db.ledgers[0].name = name("Personal")
        let expense: [(String, String, String, [String])] = [
            ("Food", "fork.knife", "orange", ["Groceries", "Eating out", "Coffee & snacks"]),
            ("Transport", "tram", "blue", ["Public transport", "Taxi", "Fuel & parking"]),
            ("Shopping", "bag", "pink", ["Clothes", "Electronics", "Household"]),
            ("Home", "house", "brown", ["Rent & mortgage", "Utilities", "Phone & internet"]),
            ("Health", "cross.case", "red", ["Medical", "Fitness"]),
            ("Entertainment", "gamecontroller", "purple", ["Movies & shows", "Games", "Subscriptions"]),
            ("Travel", "airplane", "cyan", ["Flights", "Hotels"]),
            ("Education", "book", "indigo", []),
            ("Family", "figure.2.and.child.holdinghands", "mint", []),
            ("Gifts", "gift", "yellow", []),
            ("Insurance & tax", "doc.text", "gray", []),
            ("Interest & fees", "percent", "gray", []),
            ("Other", "ellipsis.circle", "gray", []),
        ]
        for (index, item) in expense.enumerated() {
            var parent = Category(kind: .expense, name: name(item.0), icon: item.1, color: item.2, order: index)
            // Fixed ids let a second device join a sync without doubling these.
            parent.id = starterID(item.0, .expense)
            db.categories.append(parent)
            for (childIndex, child) in item.3.enumerated() {
                var category = Category(kind: .expense, name: name(child), icon: CategoryIcon.match(name(child)) ?? item.1, color: item.2, parentID: parent.id, order: childIndex)
                category.id = starterID(child, .expense)
                db.categories.append(category)
            }
        }
        let income: [(String, String, String)] = [
            ("Salary", "briefcase", "green"), ("Bonus", "sparkles", "yellow"),
            ("Investment", "chart.line.uptrend.xyaxis", "teal"), ("Side income", "hammer", "orange"),
            ("Gift", "gift", "pink"), ("Other income", "ellipsis.circle", "gray"),
        ]
        for (index, item) in income.enumerated() {
            var category = Category(kind: .income, name: name(item.0), icon: item.1, color: item.2, order: index)
            category.id = starterID(item.0, .income)
            db.categories.append(category)
        }
        var cash = Account(name: name("Cash"), type: .cash, currency: baseCurrency, color: "green")
        cash.id = UUID(seed: "account.Cash")
        db.accounts = [cash]
        db.settings.defaultAccountID = cash.id
        return db
    }

    /// The id of a category that every new copy of the app starts with, whatever its language.
    public static func starterID(_ english: String, _ kind: CategoryKind) -> UUID { UUID(seed: "category.\(kind.rawValue).\(english)") }

    private static let chineseNames = [
        "Food": "餐饮",
        "Groceries": "买菜",
        "Eating out": "外出就餐",
        "Coffee & snacks": "咖啡零食",
        "Transport": "交通",
        "Public transport": "公共交通",
        "Taxi": "打车",
        "Fuel & parking": "加油停车",
        "Shopping": "购物",
        "Clothes": "衣物",
        "Electronics": "数码",
        "Household": "日用",
        "Home": "居住",
        "Rent & mortgage": "房租房贷",
        "Utilities": "水电燃气",
        "Phone & internet": "话费网费",
        "Health": "健康",
        "Medical": "医疗",
        "Fitness": "健身",
        "Entertainment": "娱乐",
        "Movies & shows": "影视演出",
        "Games": "游戏",
        "Subscriptions": "订阅",
        "Travel": "旅行",
        "Flights": "机票",
        "Hotels": "酒店",
        "Education": "教育",
        "Family": "家庭",
        "Gifts": "人情礼物",
        "Insurance & tax": "保险税费",
        "Interest & fees": "利息手续费",
        "Other": "其他",
        "Salary": "工资",
        "Bonus": "奖金",
        "Investment": "投资",
        "Side income": "副业",
        "Gift": "礼金",
        "Other income": "其他收入",
        "Cash": "现金",
        "Personal": "个人",
    ]

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> Database {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let db = try decoder.decode(Database.self, from: data)
        guard db.version <= currentVersion else { throw DatabaseError.newerVersion }
        guard !db.ledgers.isEmpty else { throw DatabaseError.noLedger }
        return db
    }
}

public enum DatabaseError: LocalizedError {
    case newerVersion, noLedger
    public var errorDescription: String? {
        switch self {
        case .newerVersion: tr("This file was made by a newer version of iRich. Update the app to open it.")
        case .noLedger: tr("This file has no ledger in it, so it is not a complete iRich backup.")
        }
    }
}
