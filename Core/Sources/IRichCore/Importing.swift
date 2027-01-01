import Foundation

public struct ImportPreview: Sendable {
    public struct Row: Identifiable, Sendable {
        public var id: Int
        public var transaction: Transaction
        public var categoryName: String
        public var parentName: String
        public var accountName: String
        public var toAccountName: String
        /// Empty when the file doesn't say.
        public var ledgerName: String
        /// Paying off a card or a loan, which says what sort of account the money went to.
        public var isRepayment = false
        public var isDuplicate: Bool
        /// An earlier import of the same line that lacks something this file has.
        public var completes: UUID?
    }
    public struct Skipped: Identifiable, Sendable {
        public var id: Int
        /// Line number, as in the file.
        public var line: Int
        public var reason: String
        public var text: String
    }
    public var rows: [Row] = []
    public var skipped: [Skipped] = []
    /// What each account holds today, by its name in lower case, when the file says.
    public var balances: [String: Decimal] = [:]
}

/// A category that the file uses and iRich doesn't have.
public struct MissingCategory: Identifiable, Hashable, Sendable {
    public var kind: CategoryKind
    /// Empty for a top-level category.
    public var parentName: String
    public var name: String
    public var count: Int
    public var id: String { Self.id(kind, parentName, name) }

    static func id(_ kind: CategoryKind, _ parent: String, _ name: String) -> String { "\(kind.rawValue)|\(parent.lowercased())|\(name.lowercased())" }
}

/// An account that the file uses, with what iRich will set it to.
public struct ImportAccount: Identifiable, Hashable, Sendable {
    public var name: String
    public var type: AccountType
    public var currency: String
    public var isNew: Bool
    /// Records typed in by hand depend on the currency, so then it stays as it is.
    public var canChangeCurrency: Bool
    public var id: String { name.lowercased() }
}

/// The user's answers to what the file leaves open.
public struct ImportOptions: Sendable {
    /// For records that don't name a ledger. nil means the one in use.
    public var ledgerID: UUID?
    public var accounts: [ImportAccount] = []
    /// What to use in place of a missing category, by `MissingCategory.id`. Categories not listed are created.
    public var categories: [String: UUID] = [:]
    public var rates = RateHistory()
    /// Balances from the file, by account name in lower case. Accounts the import creates are set to them.
    public var balances: [String: Decimal] = [:]
    public init() {}
}

/// Exchange rates by day, so an old record converts at the rate of its own time.
public struct RateHistory: Sendable {
    /// For each day, written like 2026-01-31, the value of one unit in the base currency.
    private var days: [(day: String, rates: [String: Decimal])] = []

    public init(_ days: [String: [String: Decimal]] = [:]) {
        self.days = days.map { ($0.key, $0.value) }.sorted { $0.day < $1.day }
    }

    /// The last rate known by that day. Markets close at weekends.
    func rate(_ currency: String, on day: String) -> Decimal? {
        var low = 0, high = days.count
        while low < high {
            let middle = (low + high) / 2
            if days[middle].day <= day { low = middle + 1 } else { high = middle }
        }
        return days.isEmpty ? nil : days[max(0, low - 1)].rates[currency]
    }
}

/// What an import changed, so it can be taken back.
public struct ImportResult: Sendable {
    public var transactions: Set<UUID> = []
    public var accounts: Set<UUID> = []
    public var categories: Set<UUID> = []
    public var ledgers: Set<UUID> = []
    /// Records and accounts from before, as they were.
    public var changedTransactions: [Transaction] = []
    public var changedAccounts: [Account] = []
}

public enum ImportError: LocalizedError {
    case noHeader
    public var errorDescription: String? {
        tr("No heading row with a date and an amount was found. The file needs columns such as Date, Type, Amount, Category, Account and Note.")
    }
}

public extension Database {
    /// Reads files exported by iRich, iCost, Money Manager, Wallet, Spendee, MoneyWiz, YNAB, Qianji, Suishouji,
    /// WeChat Pay and Alipay, or any sheet with clear headings.
    /// OFX, QFX and QIF files from a bank are read too.
    func previewImport(_ text: String) throws -> ImportPreview {
        guard let table = BankFiles.table(text) else { return try previewImport(sheets: [CSV.parse(text)]) }
        var preview = try previewImport(sheets: [table])
        // A bank's file has no categories, or few, so they are guessed as for a statement.
        let memory = PayeeMemory(self)
        for i in preview.rows.indices where preview.rows[i].categoryName.isEmpty { suggest(&preview.rows[i], memory) }
        return preview
    }

    private func suggest(_ row: inout ImportPreview.Row, _ memory: PayeeMemory?) {
        let t = row.transaction
        guard t.kind != .transfer else { return }
        let kind: CategoryKind = t.kind == .income ? .income : .expense
        let text = [t.payee, t.note].filter { !$0.isEmpty }.joined(separator: " ")
        guard let found = category(memory.map { guessCategory(for: text, kind: kind, memory: $0) } ?? ruleCategory(for: text, kind: kind)) else { return }
        row.categoryName = found.name
        row.parentName = category(found.parentID)?.name ?? ""
    }

    /// Reads every sheet that has a heading row, such as those of a workbook opened with `XLSX.read`.
    func previewImport(sheets: [[[String]]]) throws -> ImportPreview {
        var preview = ImportPreview(), found = false
        // Counted, so that buying the same thing twice in a minute isn't taken for a duplicate.
        var existing = Dictionary(grouping: transactions, by: Self.fingerprint)
        for sheet in sheets where try readSheet(sheet, into: &preview, existing: &existing) { found = true }
        guard found else { throw ImportError.noHeader }
        // The user's rules apply to any file that names no category.
        if categoryRules != nil {
            for i in preview.rows.indices where preview.rows[i].categoryName.isEmpty { suggest(&preview.rows[i], nil) }
        }
        return preview
    }

    /// Returns false when the sheet has no heading row.
    private func readSheet(_ table: [[String]], into preview: inout ImportPreview, existing: inout [String: [Transaction]]) throws -> Bool {
        // Written without spaces, in lower case.
        let names: [String: [String]] = [
            "date": ["date", "time", "transactiondate", "postingdate", "交易时间", "日期", "时间", "交易创建时间"],
            "clock": ["time"],
            "kind": ["type", "income/expense", "收/支", "类型", "類型", "收支类型", "交易类型"],
            "amount": ["amount", "sum", "value", "金额", "金額", "金额(元)", "金额（元）"],
            "outflow": ["outflow", "debit", "debitamount", "withdrawal", "withdrawals"],
            "inflow": ["inflow", "credit", "creditamount", "deposit", "deposits"],
            "currency": ["currency", "币种", "幣種", "货币", "貨幣", "账户币种"], "discount": ["discount", "优惠", "优惠券"], "fee": ["fee", "手续费"],
            "category": ["category", "primarycategory", "first-levelcategory", "categoryname", "分类", "交易分类", "一级分类", "一級分類", "类别"],
            "sub": ["subcategory", "secondarycategory", "second-levelcategory", "二级分类", "二級分類", "子分类", "子类别"],
            "group": ["categorygroup"],
            "account": ["account", "fromaccount", "account1", "wallet", "accounts", "账户", "支付方式", "收/付款方式", "账户1", "賬戶1", "帳戶1"],
            "to": ["toaccount", "account2", "转入账户", "账户2", "賬戶2", "帳戶2"],
            "received": ["received"], "payee": ["payee", "merchant", "交易对方", "商家"],
            "note": ["note", "notes", "memo", "description", "remark", "备注", "備註", "商品", "商品说明"],
            "detail": ["description"],
            "tags": ["tags", "tag", "labels", "标签", "標籤"], "place": ["place", "location", "address", "地点", "地址"], "ledger": ["ledger", "book", "账本"],
            "claim": ["reimbursement"], "refund": ["refund"], "status": ["status", "当前状态", "交易状态"],
            // Wallet marks both halves of a transfer. MoneyWiz names the other account.
            "moved": ["transfer"], "reference": ["ref_currency_amount"], "other": ["transfers"],
            "name": ["name"], "balance": ["currentbalance"],
        ]
        var columns: [String: Int] = [:]
        var headerIndex: Int?
        // WeChat and Alipay put a page of details above the heading row.
        for (i, row) in table.prefix(60).enumerated() {
            let cells = row.map { $0.filter { !$0.isWhitespace }.lowercased() }
            var found: [String: Int] = [:]
            for (key, options) in names {
                for option in options { if let c = cells.firstIndex(of: option) { found[key] = c; break } }
            }
            if found["date"] != nil, found["amount"] != nil || found["outflow"] != nil && found["inflow"] != nil { columns = found; headerIndex = i; break }
        }
        guard let headerIndex else { return false }
        // A column can't be two things at once.
        if columns["clock"] == columns["date"] { columns["clock"] = nil }
        if columns["detail"] == columns["note"] { columns["detail"] = nil }

        let p = periods
        let formats = ["yyyy年MM月dd日 HH:mm:ss", "yyyy年MM月dd日 HH:mm", "yyyy年MM月dd日", "dd MMM yyyy", "MMM dd, yyyy"].map { Database.dateFormat($0, p.calendar) }
        let body = table.dropFirst(headerIndex + 1)
        func column(_ key: String) -> [String] {
            guard let c = columns[key] else { return [] }
            return body.compactMap { c < $0.count ? $0[c].trimmingCharacters(in: .whitespacesAndNewlines) : nil }
        }
        // 03/04/2026 fits two days, so look for a date in the same file that only fits one.
        let monthFirst = NumericDate.isMonthFirst(column("date")) ?? (columns["kind"].map { table[headerIndex][$0].lowercased().contains("income/expense") } ?? false)
        // With no type column, a file that writes money out with a minus writes money in without one.
        let signed = columns["amount"] == nil || columns["kind"] == nil && column("amount").contains { $0.hasPrefix("-") || $0.hasPrefix("−") }
        func readDate(_ text: String) -> Date? {
            // Excel keeps a date as days since the end of 1899, with the time as a fraction.
            if let days = Double(text) {
                guard (20_000..<80_000).contains(days) else { return nil }
                let seconds = (days * 86_400).rounded(), whole = Int(seconds) / 86_400, rest = Int(seconds) % 86_400
                return p.calendar.date(from: DateComponents(year: 1899, month: 12, day: 30 + whole, hour: rest / 3600, minute: rest / 60 % 60, second: rest % 60))
            }
            if let date = NumericDate.read(text, monthFirst: monthFirst, calendar: p.calendar) { return date }
            return formats.lazy.compactMap { $0.date(from: text) }.first
        }

        // Halves of transfers, which are put together once the whole sheet is read.
        var legs: [TransferLeg] = []
        func add(_ entry: ImportPreview.Row) {
            var entry = entry
            let match = existing[Self.fingerprint(entry.transaction)]?.popLast()
            entry.isDuplicate = match != nil
            if let match, match.source == .imported, lacksDetails(match, entry) { entry.completes = match.id }
            preview.rows.append(entry)
        }
        for (i, row) in table.enumerated() where i > headerIndex && row.contains(where: { !$0.isEmpty }) {
            func cell(_ key: String) -> String {
                guard let c = columns[key], c < row.count else { return "" }
                let value = row[c].trimmingCharacters(in: .whitespacesAndNewlines)
                return value == "/" ? "" : value
            }
            func number(_ key: String) -> Decimal? { Self.number(cell(key)) }
            let id = preview.rows.count + preview.skipped.count + legs.count
            func skip(_ reason: String) {
                preview.skipped.append(.init(id: id, line: i + 1, reason: reason, text: row.filter { !$0.isEmpty }.joined(separator: " · ")))
            }
            // MoneyWiz starts each account with a line that holds its balance.
            if cell("date").isEmpty, !cell("name").isEmpty, let balance = number("balance") {
                preview.balances[cell("name").lowercased()] = balance
                continue
            }
            var when = cell("date")
            if !cell("clock").isEmpty, !when.contains(":") { when += " " + cell("clock") }
            guard let date = readDate(when) else { skip(tr("The date could not be read")); continue }
            var amount = number("amount")
            if columns["amount"] == nil, number("inflow") != nil || number("outflow") != nil { amount = abs(number("inflow") ?? 0) - abs(number("outflow") ?? 0) }
            guard let raw = amount, raw != 0 else { skip(tr("There is no amount")); continue }
            // Closed or refunded orders never took any money.
            if ["交易关闭", "已全额退款"].contains(where: cell("status").contains) { skip(tr("The order was closed or refunded")); continue }
            // WeChat writes "/" for moves between your own balances, which are neither income nor expense.
            if let c = columns["kind"], c < row.count, row[c].trimmingCharacters(in: .whitespaces) == "/" { skip(tr("Neither income nor expense")); continue }

            var sub = cell("sub"), top = cell("category"), account = cell("account"), to = cell("to")
            if columns["group"] != nil {
                // YNAB, whose "Inflow" group only holds money waiting to be budgeted.
                (top, sub) = cell("group") == "Inflow" ? ("", "") : (cell("group"), cell("category"))
                if top.isEmpty { (top, sub) = (sub, "") }
            } else if sub.isEmpty {
                let path = top.replacingOccurrences(of: " ► ", with: "\n").replacingOccurrences(of: columns["other"] == nil ? "\n" : " > ", with: "\n")
                    .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                if path.count > 1 { (top, sub) = (path[0], path[1...].joined(separator: " ")) }
            }

            let kindText = cell("kind").lowercased(), word = kindText.filter { !$0.isWhitespace }
            let claimed = ICostType(kindText)
            // Which way money went in one half of a transfer, and the account at the other end if the file says.
            var leg: (out: Bool, other: String)?
            if ["transfer-out", "outgoingtransfer"].contains(word) { leg = (true, to.isEmpty && word == "transfer-out" ? top : to) }
            else if ["transfer-in", "incomingtransfer"].contains(word) { leg = (false, to.isEmpty && word == "transfer-in" ? top : to) }
            else if cell("moved").lowercased() == "true" { leg = (!kindText.contains("income") && !(kindText.isEmpty && raw > 0), "") }
            else if !cell("other").isEmpty { leg = (raw < 0, cell("other")) }
            else if cell("payee").hasPrefix("Transfer : ") { leg = (raw < 0, String(cell("payee").dropFirst("Transfer : ".count))) }

            // Money Manager and YNAB set a balance with a record of its own, which is not spending.
            let isAdjustment = ["modifiedbal.", "余额调整", "餘額調整"].contains(top.filter { !$0.isWhitespace }.lowercased())
                || ["余额变更", "负债变更", "债权变更"].contains(word) || cell("payee") == "Starting Balance"

            let kind: TransactionKind
            if leg != nil { kind = .transfer }
            else if let claimed { kind = claimed.kind }
            else if word == "报销" { kind = .expense }
            else if isAdjustment, !kindText.contains("expense"), !kindText.contains("支出"), !kindText.contains("income"), !kindText.contains("收入") {
                kind = raw < 0 ? .expense : .income
            }
            else if ["transfer", "转账", "轉賬", "轉帳"].contains(where: kindText.contains) { kind = .transfer }
            else if kindText.contains("income") || kindText.contains("收入") { kind = .income }
            else if kindText.contains("expense") || kindText.contains("支出") || word == "exp." { kind = .expense }
            else if signed { kind = raw < 0 ? .expense : .income }
            else if kindText.isEmpty { kind = raw < 0 || columns["kind"] == nil && !cell("amount").hasPrefix("+") ? .expense : .income }
            else { skip(tr("The type isn't income, expense or transfer")); continue }

            let from = accounts.first { $0.name.caseInsensitiveCompare(account) == .orderedSame }
            var currency = cell("currency").isEmpty ? from?.currency ?? settings.baseCurrency : cell("currency").uppercased()
            if ["人民币", "人民幣", "RMB"].contains(currency) { currency = "CNY" }
            guard currency.count == 3, currency.allSatisfy({ $0.isASCII && $0.isLetter }) else { skip(tr("The currency isn't a code such as SGD")); continue }
            var t = Transaction(ledgerID: settings.defaultLedgerID, kind: kind, amount: abs(raw), currency: currency, date: date)
            t.discount = min(max(number("discount") ?? 0, 0), abs(raw))
            t.fee = max(number("fee") ?? 0, 0)
            t.toAmount = kind == .transfer ? number("received") : nil
            t.payee = leg == nil ? cell("payee") : ""
            t.note = [cell("note"), cell("detail")].filter { !$0.isEmpty }.joined(separator: " · ")
            t.tags = cell("tags").split(whereSeparator: { "#,，;".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            t.place = cell("place")
            if kind == .expense, let claim = ClaimState(rawValue: cell("claim").lowercased()) { t.claim = claim }
            if word == "报销" { t.claim = .pending }
            t.source = .imported
            switch claimed {
            case .claimed: t.claim = .settled
            case .pending: t.claim = .pending
            case .received:
                // One payment can cover many claims, and the file doesn't say which. It moves the account but is not income.
                t.excludeFromStats = true
                t.excludeFromBudget = true
                (top, sub) = ("", "")
                if t.note.isEmpty { t.note = tr("Reimbursement") }
            case .shortfall, .surplus:
                // The payment above already holds the full amount received, so this only counts in the statistics.
                account = ""
                if claimed == .surplus { (top, sub) = ("", "") }
                if t.note.isEmpty { t.note = claimed == .surplus ? tr("Reimbursed above cost") : tr("Not reimbursed") }
            case .repayment, nil: break
            }
            if isAdjustment {
                t.excludeFromStats = true
                t.excludeFromBudget = true
                (top, sub) = ("", "")
                if t.note.isEmpty { t.note = tr("Balance adjustment") }
            }
            // Transfers have no category in iRich. iCost names one all the same.
            if kind == .transfer { (top, sub) = ("", "") }
            var entry = ImportPreview.Row(id: id, transaction: t, categoryName: sub.isEmpty ? top : sub, parentName: sub.isEmpty ? "" : top,
                                          accountName: account, toAccountName: to, ledgerName: cell("ledger"),
                                          isRepayment: claimed == .repayment, isDuplicate: false)
            if let leg {
                entry.toAccountName = ""
                legs.append(TransferLeg(row: entry, out: leg.out, other: leg.other, reference: number("reference").map(abs)))
            } else {
                add(entry)
            }
        }
        for entry in TransferLeg.join(legs) { add(entry) }
        preview.rows.sort { $0.id < $1.id }
        return true
    }

    /// Reads "1,234.50", "S$ -12" and "1.234,50".
    static func number(_ text: String) -> Decimal? {
        var digits = text.replacingOccurrences(of: "−", with: "-").filter { $0.isASCII && ($0.isNumber || ".,-".contains($0)) }
        // A comma followed by one or two digits at the end is the decimal point.
        if let comma = digits.lastIndex(of: ","), (2...3).contains(digits.distance(from: comma, to: digits.endIndex)),
           digits.firstIndex(of: ".").map({ $0 < comma }) ?? (digits.firstIndex(of: ",") == comma) {
            digits = digits.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        }
        // Money Manager writes large amounts as 1.5E7.
        let plain = text.wholeMatch(of: #/-?\d+(\.\d+)?[Ee][+-]?\d+/#) != nil ? text : digits.replacingOccurrences(of: ",", with: "")
        // iCost writes some amounts as 28.889999999999997.
        return plain.isEmpty ? nil : Decimal(string: plain)?.rounded(6)
    }

    /// The record types that only iCost has. Its other types are plain expenses, income and transfers.
    private enum ICostType {
        case repayment, claimed, pending, received, shortfall, surplus

        init?(_ text: String) {
            switch text {
            case "repayment", "还款", "還款": self = .repayment
            case "claimed", "已报销", "已報銷": self = .claimed
            case "pending", "待报销", "待報銷": self = .pending
            case "claim (recorded)", "报销入账", "报销(入账)", "报销（入账）": self = .received
            case "claim outcome", "报销支出": self = .shortfall
            case "claim income", "报销收入": self = .surplus
            default: return nil
            }
        }

        var kind: TransactionKind {
            switch self {
            case .repayment: .transfer
            case .claimed, .pending, .shortfall: .expense
            case .received, .surplus: .income
            }
        }
    }

    private static func fingerprint(_ t: Transaction) -> String {
        "\(Int(t.date.timeIntervalSince1970 / 60))|\(t.kind.rawValue)|\(t.amount.rounded(6))|\(t.currency)|\(t.payee)|\(t.note)"
    }

    private func lacksDetails(_ old: Transaction, _ row: ImportPreview.Row) -> Bool {
        old.categoryID == nil && !row.categoryName.isEmpty || old.place.isEmpty && !row.transaction.place.isEmpty
            || needsAmount(old.accountAmount, old.accountID, old.currency) || old.kind == .transfer && needsAmount(old.toAmount, old.toAccountID, old.currency)
    }

    private func needsAmount(_ amount: Decimal?, _ accountID: UUID?, _ currency: String) -> Bool {
        guard amount == nil, let account = account(accountID) else { return false }
        return account.currency != currency
    }

    // MARK: Questions for the user

    /// Categories the rows use that don't exist yet, parents before their subcategories.
    func missingCategories(in rows: [ImportPreview.Row]) -> [MissingCategory] {
        var found: [String: MissingCategory] = [:], order: [String] = []
        func note(_ kind: CategoryKind, _ parent: String, _ name: String, _ count: Int) {
            let id = MissingCategory.id(kind, parent, name)
            if found[id] == nil {
                found[id] = MissingCategory(kind: kind, parentName: parent, name: name, count: 0)
                order.append(id)
            }
            found[id]!.count += count
        }
        for row in rows where !row.categoryName.isEmpty && row.transaction.kind != .transfer {
            let kind: CategoryKind = row.transaction.kind == .income ? .income : .expense
            if !row.parentName.isEmpty { note(kind, "", row.parentName, 0) }
            note(kind, row.parentName, row.categoryName, 1)
        }
        let parents = Set(found.values.filter { !$0.parentName.isEmpty }.map { MissingCategory.id($0.kind, "", $0.parentName) })
        return order.compactMap { found[$0] }.filter { item in
            if item.parentName.isEmpty { return findCategory(item.name, item.kind, parent: nil, topOnly: parents.contains(item.id)) == nil }
            guard let parent = findCategory(item.parentName, item.kind, parent: nil, topOnly: true) else { return true }
            return findCategory(item.name, item.kind, parent: parent) == nil
        }
        .sorted { ($0.kind == .income ? 1 : 0, $0.parentName.isEmpty ? $0.name : $0.parentName, $0.parentName.isEmpty ? 0 : 1) < ($1.kind == .income ? 1 : 0, $1.parentName.isEmpty ? $1.name : $1.parentName, $1.parentName.isEmpty ? 0 : 1) }
    }

    /// Every account the rows use, with a sensible type and currency for each.
    func importAccounts(in rows: [ImportPreview.Row]) -> [ImportAccount] {
        // The currency of a record is the one of the account paying. Money going in says less.
        var paid: [String: [String: Int]] = [:], got: [String: [String: Int]] = [:]
        var names: [String] = [], repaid: Set<String> = []
        func note(_ name: String, _ currency: String, paying: Bool) {
            guard !name.isEmpty else { return }
            if paid[name.lowercased()] == nil, got[name.lowercased()] == nil { names.append(name) }
            if paying { paid[name.lowercased(), default: [:]][currency, default: 0] += 1 } else { got[name.lowercased(), default: [:]][currency, default: 0] += 1 }
        }
        for row in rows {
            note(row.accountName, row.transaction.currency, paying: true)
            guard row.transaction.kind == .transfer else { continue }
            note(row.toAccountName, row.transaction.currency, paying: false)
            if row.isRepayment { repaid.insert(row.toAccountName.lowercased()) }
        }
        func usual(_ uses: [String: Int]?) -> String? { uses?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key }
        let typed = Set(transactions.filter { $0.source != .imported }.flatMap { [$0.accountID, $0.toAccountID] })
        return names.map { name in
            let old = accounts.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            let own = usual(paid[name.lowercased()]), free = old.map { !typed.contains($0.id) && $0.loan == nil } ?? true
            // An account left from an earlier import may have been given the wrong currency.
            let isImported = old.map { a in free && (a.openingBalance == 0 || transactions.contains { $0.accountID == a.id || $0.toAccountID == a.id }) } ?? true
            let currency = old.map { isImported ? own ?? $0.currency : $0.currency } ?? own ?? usual(got[name.lowercased()]) ?? settings.baseCurrency
            return ImportAccount(name: name, type: old?.type ?? Self.guessType(name, isRepaid: repaid.contains(name.lowercased())),
                                 currency: currency, isNew: old == nil, canChangeCurrency: free)
        }
    }

    private func findCategory(_ name: String, _ kind: CategoryKind, parent: UUID?, topOnly: Bool = false) -> UUID? {
        let matches = categories.filter { $0.kind == kind && $0.name.caseInsensitiveCompare(name) == .orderedSame }
        if let parent { return matches.first { $0.parentID == parent }?.id }
        return (matches.first { $0.parentID == nil } ?? (topOnly ? nil : matches.first))?.id
    }

    // MARK: Saving

    /// Saves previewed rows, creating any ledgers, categories and accounts they name.
    /// Rows with `completes` set fill in the earlier record instead of adding another.
    @discardableResult
    mutating func importRows(_ rows: [ImportPreview.Row], _ options: ImportOptions = ImportOptions()) -> ImportResult {
        var result = ImportResult()
        let planned = options.accounts.isEmpty ? importAccounts(in: rows) : options.accounts
        let plans = Dictionary(planned.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        var changed: [UUID: Transaction] = [:]
        let used = Set(transactions.flatMap { [$0.accountID, $0.toAccountID] })

        for plan in planned where !plan.isNew && plan.canChangeCurrency {
            guard let i = accounts.firstIndex(where: { $0.name.lowercased() == plan.id }), accounts[i].currency != plan.currency else { continue }
            result.changedAccounts.append(accounts[i])
            accounts[i].currency = plan.currency
            // Amounts worked out for the old currency mean nothing in the new one.
            let id = accounts[i].id
            for n in transactions.indices where transactions[n].accountID == id || transactions[n].toAccountID == id {
                if changed[transactions[n].id] == nil { changed[transactions[n].id] = transactions[n] }
                if transactions[n].accountID == id { transactions[n].accountAmount = nil }
                if transactions[n].toAccountID == id { transactions[n].toAmount = nil }
                transactions[n] = fixingAmounts(transactions[n], options.rates)
            }
        }

        func makeLedger(_ name: String) -> UUID {
            guard !name.isEmpty else { return options.ledgerID ?? settings.defaultLedgerID }
            if let match = ledgers.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return match.id }
            let new = Ledger(name: name)
            ledgers.append(new)
            result.ledgers.insert(new.id)
            return new.id
        }
        func makeAccount(_ name: String, _ currency: String) -> UUID? {
            guard !name.isEmpty else { return nil }
            if let match = accounts.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) { return match.id }
            let plan = plans[name.lowercased()]
            var new = Account(name: name, type: plan?.type ?? .other, currency: plan?.currency ?? currency, color: "gray")
            // Icon, colour and heading come from the name. The type stays as the user left it.
            if let better = new.sorted() { (new.icon, new.color, new.group) = (better.icon, better.color, better.type == new.type ? better.group : "") }
            if new.type == .savings, new.group.isEmpty { new.group = AccountGuess(name).group }
            accounts.append(new)
            result.accounts.insert(new.id)
            return new.id
        }
        let colors = ["orange", "blue", "pink", "purple", "cyan", "red", "indigo", "mint", "brown", "yellow", "green", "teal"]
        func makeCategory(_ name: String, _ kind: CategoryKind, parentName: String = "", parent: UUID? = nil, topOnly: Bool = false) -> UUID? {
            guard !name.isEmpty else { return nil }
            if let match = findCategory(name, kind, parent: parent, topOnly: topOnly) { return match }
            if let chosen = category(options.categories[MissingCategory.id(kind, parentName, name)]) {
                // Categories have two levels, so a parent must be a top one.
                return topOnly ? chosen.parentID ?? chosen.id : chosen.id
            }
            let base = category(parent)
            let new = Category(kind: kind, name: name, icon: CategoryIcon.match(name) ?? base?.icon ?? "tag", color: base?.color ?? colors[result.categories.count % colors.count],
                               parentID: parent, order: categories.count)
            categories.append(new)
            result.categories.insert(new.id)
            return new.id
        }
        // Files repeat the same few names thousands of times, so look each one up once.
        var cache: [String: UUID?] = [:]
        func once(_ key: String, _ find: () -> UUID?) -> UUID? {
            if let known = cache[key] { return known }
            let id = find()
            cache[key] = .some(id)
            return id
        }
        func categoryID(_ row: ImportPreview.Row) -> UUID? {
            guard row.transaction.kind != .transfer else { return nil }
            let kind: CategoryKind = row.transaction.kind == .income ? .income : .expense
            return once("\(kind)|\(row.parentName)|\(row.categoryName)") {
                let parent = makeCategory(row.parentName, kind, topOnly: true)
                return makeCategory(row.categoryName, kind, parentName: row.parentName, parent: parent)
            }
        }
        let places = Dictionary(uniqueKeysWithValues: transactions.enumerated().map { ($1.id, $0) })
        for row in rows {
            if let id = row.completes, let n = places[id] {
                if changed[id] == nil { changed[id] = transactions[n] }
                if transactions[n].categoryID == nil { transactions[n].categoryID = categoryID(row) }
                if transactions[n].place.isEmpty { transactions[n].place = row.transaction.place }
                transactions[n] = fixingAmounts(transactions[n], options.rates)
                continue
            }
            var t = row.transaction
            t.ledgerID = once("ledger|" + row.ledgerName) { makeLedger(row.ledgerName) }!
            t.accountID = once("account|" + row.accountName) { makeAccount(row.accountName, t.currency) }
            if t.kind == .transfer { t.toAccountID = once("account|" + row.toAccountName) { makeAccount(row.toAccountName, t.currency) } }
            t.categoryID = categoryID(row)
            transactions.append(fixingAmounts(t, options.rates))
            result.transactions.insert(t.id)
        }
        // Only for accounts nobody has used yet: any other may already be right.
        for account in accounts where result.accounts.contains(account.id) || account.openingBalance == 0 && !used.contains(account.id) {
            guard let balance = options.balances[account.name.lowercased()] else { continue }
            if !result.accounts.contains(account.id) { result.changedAccounts.append(account) }
            matchBalance(account.id, to: balance)
        }
        result.changedTransactions = Array(changed.values)
        return result
    }

    /// Settles what a record in another currency did to its accounts, so later rate updates don't move old balances.
    private func fixingAmounts(_ record: Transaction, _ history: RateHistory) -> Transaction {
        var t = record
        func converted(_ amount: Decimal, to accountID: UUID?) -> Decimal? {
            guard let currency = account(accountID)?.currency, currency != t.currency else { return nil }
            let on = Database.dateFormat("yyyy-MM-dd", periods.calendar).string(from: t.date)
            func value(_ code: String) -> Decimal? { code == settings.baseCurrency ? 1 : history.rate(code, on: on) ?? rate(code) }
            guard let from = value(t.currency), let to = value(currency), to != 0 else { return nil }
            return (amount * from / to).rounded()
        }
        if t.accountAmount == nil { t.accountAmount = converted(t.kind == .transfer ? t.amount + t.fee - t.discount : t.net, to: t.accountID) }
        if t.kind == .transfer, t.toAmount == nil { t.toAmount = converted(t.amount, to: t.toAccountID) }
        return t
    }

    /// Makes an account's balance right by changing what it held at the start.
    /// Records from before `start` stop counting, because iCost leaves out records that are older than an account's own balance.
    mutating func matchBalance(_ accountID: UUID, to actual: Decimal, countingFrom start: Date? = nil) {
        guard let i = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        let older = start.map { day in transactions.contains { ($0.accountID == accountID || $0.toAccountID == accountID) && $0.date < day } } ?? false
        accounts[i].startDate = older ? start : nil
        let gap = actual - balance(accountID)
        accounts[i].openingBalance += gap
    }

    /// The day someone seems to have begun using the app they import from, when they also added older records there afterwards.
    /// Records made on the spot carry seconds. A time picked by hand for an old one doesn't.
    var suggestedStart: Date? {
        if let known = accounts.compactMap(\.startDate).min() { return known }
        let imported = transactions.filter { $0.source == .imported }
        guard let live = imported.lazy.filter({ Int($0.date.timeIntervalSince1970) % 60 != 0 }).map(\.date).min() else { return nil }
        let day = periods.calendar.startOfDay(for: live)
        return imported.contains { $0.date < day } ? day : nil
    }

    /// Takes an import back, keeping anything it created that other records have come to use.
    mutating func undoImport(_ result: ImportResult) {
        delete(result.transactions)
        let before = Dictionary(uniqueKeysWithValues: result.changedTransactions.map { ($0.id, $0) })
        for i in transactions.indices { if let old = before[transactions[i].id] { transactions[i] = old } }
        // Backwards, so an account changed twice ends up as it was at first.
        for old in result.changedAccounts.reversed() {
            if let i = accounts.firstIndex(where: { $0.id == old.id }) { (accounts[i].currency, accounts[i].openingBalance) = (old.currency, old.openingBalance) }
        }
        let records = transactions + templates.map(\.transaction) + recurring.map(\.template)
        let loans = accounts.compactMap(\.loan)
        let usedAccounts = Set(records.flatMap { [$0.accountID, $0.toAccountID] } + installments.map(\.accountID) + savings.map(\.accountID)
            + loans.flatMap { [$0.payFromAccountID, $0.receivingAccountID] } + [settings.defaultAccountID])
        accounts.removeAll { result.accounts.contains($0.id) && !usedAccounts.contains($0.id) }
        var usedCategories = Set(records.map(\.categoryID) + budgets.map(\.categoryID) + installments.map(\.categoryID) + loans.map(\.interestCategoryID))
        usedCategories.formUnion(categories.filter { usedCategories.contains($0.id) || !result.categories.contains($0.id) }.map(\.parentID))
        categories.removeAll { result.categories.contains($0.id) && !usedCategories.contains($0.id) }
        let usedLedgers = Set(records.map(\.ledgerID) + budgets.map(\.ledgerID) + installments.map(\.ledgerID) + loans.map(\.ledgerID) + [settings.defaultLedgerID])
        ledgers.removeAll { result.ledgers.contains($0.id) && !usedLedgers.contains($0.id) }
    }

    private static func guessType(_ name: String, isRepaid: Bool) -> AccountType { AccountGuess(name, isRepaid: isRepaid).type ?? .other }
}
