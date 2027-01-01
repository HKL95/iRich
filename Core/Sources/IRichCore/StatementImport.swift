import Foundation

/// A piece of text and where it sits on a page, as a PDF or text recognition gives it. `y` grows downwards.
public struct StatementWord: Sendable {
    public var text: String
    public var x, y, width, height: Double
    public init(_ text: String, x: Double, y: Double, width: Double, height: Double) {
        (self.text, self.x, self.y, self.width, self.height) = (text, x, y, width, height)
    }

    /// Puts the pieces back into printed rows. A wide gap, as between columns, becomes a tab.
    public static func lines(_ words: [StatementWord]) -> [String] {
        var rows: [[StatementWord]] = []
        for word in words.sorted(by: { $0.y + $0.height / 2 < $1.y + $1.height / 2 }) {
            if let first = rows.last?.first, abs((word.y + word.height / 2) - (first.y + first.height / 2)) < max(first.height, word.height) * 0.5 {
                rows[rows.count - 1].append(word)
            } else {
                rows.append([word])
            }
        }
        return rows.map { row in
            var line = "", end = 0.0
            for word in row.sorted(by: { $0.x < $1.x }) {
                if !line.isEmpty { line += word.x - end > word.height * 1.2 ? "\t" : " " }
                line += word.text
                end = word.x + word.width
            }
            return line
        }
    }
}

/// What was found in a statement, a bank message or a receipt. Nothing is saved until the user agrees.
public struct StatementPreview: Sendable {
    public struct Row: Identifiable, Sendable {
        public var id: Int
        public var transaction: Transaction
        /// A payment towards the card itself, which is neither spending nor income.
        public var isCardPayment = false
        public var isDuplicate = false
    }
    public var rows: [Row] = []
    public var skipped: [ImportPreview.Skipped] = []
    /// A name for the account the statement is about, such as "ICICI Credit Card 8924". Empty when it can't be told.
    public var accountName = ""
    public var isCreditCard = false

    public init() {}

    /// Money out and money in, for checking against the totals printed on the statement.
    public func totals(_ rows: [Row]) -> (out: Decimal, in: Decimal) {
        rows.reduce(into: (Decimal(0), Decimal(0))) { sum, row in
            if row.transaction.kind == .income { sum.1 += row.transaction.amount } else { sum.0 += row.transaction.amount }
        }
    }
}

public extension Database {
    /// Reads the lines of a statement. Where there are none, reads bank alert messages, and last of all a receipt.
    func previewStatement(_ lines: [String], now: Date = Date()) -> StatementPreview {
        var reader = StatementReader(db: self, lines: lines, now: now)
        var preview = reader.read()
        if preview.rows.isEmpty { preview.rows = reader.alerts() }
        if preview.rows.isEmpty, let receipt = SmartEntry.parseReceipt(lines, in: self, now: now) {
            preview.rows = [.init(id: 0, transaction: receipt)]
        }
        // The same day, amount and direction as a record already here. Each record answers for one line only.
        let calendar = periods.calendar
        func key(_ t: Transaction) -> String {
            "\(calendar.startOfDay(for: t.date).timeIntervalSince1970)|\(t.kind == .income)|\(t.amount.rounded(2))|\(t.currency)"
        }
        // A transfer can show on either account's statement, as money in or money out.
        var existing = Dictionary(transactions.flatMap { t -> [(String, Int)] in
            var other = t
            other.kind = .income
            return t.kind == .transfer ? [(key(t), 1), (key(other), 1)] : [(key(t), 1)]
        }, uniquingKeysWith: +)
        for i in preview.rows.indices {
            preview.rows[i].transaction.source = .imported
            let k = key(preview.rows[i].transaction)
            if existing[k, default: 0] > 0 {
                preview.rows[i].isDuplicate = true
                existing[k]! -= 1
            }
        }
        return preview
    }

    /// Saves the chosen lines into one account. A card payment becomes a transfer when `payingFrom` is given,
    /// and otherwise stays out of the statistics.
    @discardableResult
    mutating func importStatement(_ rows: [StatementPreview.Row], into account: String, type: AccountType? = nil,
                                  ledgerID: UUID? = nil, payingFrom: String = "",
                                  rates: RateHistory = RateHistory()) -> ImportResult {
        let entries = rows.map { row -> ImportPreview.Row in
            var t = row.transaction, from = account, to = ""
            if row.isCardPayment {
                if !payingFrom.isEmpty {
                    t.kind = .transfer
                    t.categoryID = nil
                    (from, to) = (payingFrom, account)
                } else {
                    t.excludeFromStats = true
                    t.excludeFromBudget = true
                }
            }
            // A category the user picked goes by its ID, so the names here stay empty and it isn't made again.
            return ImportPreview.Row(id: row.id, transaction: t, categoryName: "", parentName: "", accountName: from,
                                     toAccountName: to, ledgerName: "", isRepayment: t.kind == .transfer, isDuplicate: false)
        }
        var options = ImportOptions()
        options.ledgerID = ledgerID
        options.rates = rates
        var result = ImportResult()
        options.accounts = importAccounts(in: entries)
        if let type, let i = options.accounts.firstIndex(where: { $0.name.caseInsensitiveCompare(account) == .orderedSame && $0.isNew }) {
            options.accounts[i].type = type
        }
        // Existing accounts keep their currency.
        for i in options.accounts.indices where !options.accounts[i].isNew { options.accounts[i].canChangeCurrency = false }
        let kept = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.transaction.categoryID.map { (row.transaction.id, $0) } })
        result = importRows(entries, options)
        for i in transactions.indices where result.transactions.contains(transactions[i].id) && transactions[i].kind != .transfer {
            transactions[i].categoryID = kept[transactions[i].id]
        }
        return result
    }
}

private struct StatementReader {
    let db: Database
    /// With tabs turned into spaces.
    let lines: [String]
    /// The same lines, split at the wide gaps.
    private let cells: [[String]]
    let now: Date
    private var monthFirst = false
    private var reference: Date
    private var currency: String
    private let whole: String

    init(db: Database, lines: [String], now: Date) {
        self.db = db
        self.now = now
        cells = lines.map { $0.split(separator: "\t").map { $0.trimmingCharacters(in: .whitespaces) } }
        self.lines = cells.map { $0.joined(separator: " ").replacingOccurrences(of: "−", with: "-") }
        whole = self.lines.joined(separator: "\n").lowercased()
        reference = now
        currency = db.settings.baseCurrency
    }

    // MARK: Patterns

    private static let month = "(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\\.?"
    private static let datePattern = "(?:\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}|\\d{1,2}[-/.]\\d{1,2}[-/.](?:\\d{4}|\\d{2})|\\d{4}年\\d{1,2}月\\d{1,2}日?|\\d{1,2}月\\d{1,2}日"
        + "|\\d{1,2}(?:st|nd|rd|th)?[ -]\(month)(?:[ ,-]+(?:\\d{4}|\\d{2}(?![\\d.,:])))?|\(month) \\d{1,2}(?:,? +\\d{4})?(?![\\d.,])|\\d{1,2}/\\d{1,2}(?![\\d/.]))"
    /// A date at the start of a line, after an optional line number.
    private static let leading = "^\\s*(?:\\d{1,3}[.)]?\\s+)?(\(datePattern))(?![\\w])"
    private static let symbol = "(?:₹|Rs\\.?|INR|S\\$|US\\$|HK\\$|A\\$|NT\\$|RM|SGD|USD|EUR|GBP|MYR|HKD|AUD|CNY|JPY|IDR|THB|\\$|€|£|¥|฿|₩)"
    private static let figure = "(?:\\d{1,3}(?:,\\d{2,3})*,\\d{3}|\\d{1,3}(?:,\\d{3})+|\\d+)"
    /// A sum of money: with two decimals, or with a currency mark. Groups: sign, mark, figure, trailing direction.
    private static let money = "(?<![\\w.,/-])([-+]|\\()? ?(\(symbol))? ?([-+])? ?(\(figure)\\.\\d{2}|\\d{1,3}(?:\\.\\d{3})+,\\d{2}|(?<=\(symbol) ?)\(figure))(?![\\d%])(?![.,/]\\d)\\)?(?: ?(CR|DR|Cr|Dr|cr|dr)(?![a-z]))?(?: ?([-+])(?![\\d\\w]))?"

    private struct Money {
        var value: Decimal
        /// true for money coming in, false for money going out, nil when the figure doesn't say.
        var isIn: Bool?
        var range: NSRange
        var currency: String?
    }

    private static func find(_ pattern: String, _ text: String, _ options: NSRegularExpression.Options = [.caseInsensitive]) -> [NSTextCheckingResult] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        return regex.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func group(_ m: NSTextCheckingResult, _ n: Int, _ text: String) -> String {
        m.range(at: n).location == NSNotFound ? "" : (text as NSString).substring(with: m.range(at: n))
    }

    private static func code(_ mark: String) -> String? {
        switch mark.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "₹", "RS", "INR": "INR"
        case "S$", "SGD": "SGD"
        case "US$", "USD": "USD"
        case "HK$", "HKD": "HKD"
        case "A$", "AUD": "AUD"
        case "NT$": "TWD"
        case "RM", "MYR": "MYR"
        case "€", "EUR": "EUR"
        case "£", "GBP": "GBP"
        case "฿", "THB": "THB"
        case "₩": "KRW"
        case "CNY": "CNY"
        case "JPY": "JPY"
        case "IDR": "IDR"
        default: nil
        }
    }

    private func amounts(in text: String) -> [Money] {
        Self.find(Self.money, text).compactMap { m in
            var digits = Self.group(m, 4, text)
            if digits.range(of: #",\d{2}$"#, options: .regularExpression) != nil {
                digits = digits.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            }
            guard let value = Decimal(string: digits.replacingOccurrences(of: ",", with: "")) else { return nil }
            let direction = Self.group(m, 5, text).lowercased()
            let sign = Self.group(m, 1, text) + Self.group(m, 3, text) + Self.group(m, 6, text)
            let isIn: Bool? = direction == "cr" ? true : direction == "dr" ? false : sign.contains("-") || sign.contains("(") ? false : sign.contains("+") ? true : nil
            return Money(value: value, isIn: isIn, range: m.range, currency: Self.code(Self.group(m, 2, text)))
        }
    }

    // MARK: Dates

    private func date(_ text: String) -> Date? {
        let calendar = db.periods.calendar
        var clean = text.lowercased().replacingOccurrences(of: ".", with: "/")
        clean = clean.replacingOccurrences(of: #"(\d)(st|nd|rd|th)\b"#, with: "$1", options: .regularExpression)
        func make(_ year: Int?, _ month: Int, _ day: Int) -> Date? {
            var year = year ?? calendar.component(.year, from: reference)
            if year < 100 { year += 2000 }
            func at(_ y: Int) -> Date? {
                let parts = DateComponents(calendar: calendar, year: y, month: month, day: day, hour: 12)
                return parts.isValidDate(in: calendar) ? calendar.date(from: parts) : nil
            }
            return at(year)
        }
        /// A date printed without its year belongs to the year that keeps it from being after the statement.
        func recent(_ month: Int, _ day: Int) -> Date? {
            guard let d = make(nil, month, day) else { return nil }
            if d > reference.addingTimeInterval(2 * 86400) { return make(calendar.component(.year, from: reference) - 1, month, day) }
            return d
        }
        let numbers = clean.split { !$0.isNumber }.compactMap { Int($0) }
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        if let word = clean.split(whereSeparator: { !$0.isLetter }).first(where: { $0.count >= 3 && $0.first!.isASCII }),
           let m = names.firstIndex(of: String(word.prefix(3))), let day = numbers.first {
            return numbers.count > 1 ? make(numbers[1], m + 1, day) : recent(m + 1, day)
        }
        if clean.contains("月"), numbers.count >= 2 {
            return numbers.count == 3 ? make(numbers[0], numbers[1], numbers[2]) : recent(numbers[0], numbers[1])
        }
        if numbers.count == 2 { return monthFirst ? recent(numbers[0], numbers[1]) : recent(numbers[1], numbers[0]) }
        guard numbers.count == 3 else { return nil }
        if numbers[0] > 999 { return make(numbers[0], numbers[1], numbers[2]) }
        return monthFirst ? make(numbers[2], numbers[0], numbers[1]) : make(numbers[2], numbers[1], numbers[0])
    }

    /// Works out the currency, which way round dates are written, and when the statement was made.
    private mutating func study() {
        let marks: [(String, String)] = [("₹", "INR"), ("inr", "INR"), ("rs.", "INR"), ("s$", "SGD"), ("sgd", "SGD"), ("hk$", "HKD"), ("rm ", "MYR"), ("myr", "MYR"),
                                         ("€", "EUR"), ("£", "GBP"), ("aud", "AUD"), ("usd", "USD"), ("cny", "CNY")]
        // "US$" holds "S$", so it is looked for first.
        if whole.contains("us$") { currency = "USD" }
        else if let found = marks.first(where: { whole.range(of: "(?<![a-z])" + NSRegularExpression.escapedPattern(for: $0.0), options: .regularExpression) != nil }) { currency = found.1 }
        // Text recognition often misses the rupee sign, so an Indian statement is also known by its bank,
        // its tax and payment names, or the way it groups digits, as in 2,50,000.
        else if whole.range(of: #"\b(icici|hdfc|sbi|axis bank|kotak|gstin|igst|neft)\b|(?<![\d,])\d{1,2},\d{2},\d{3}(?![\d,])"#, options: .regularExpression) != nil { currency = "INR" }
        let numeric = Self.find("\\b\\d{1,2}[-/.]\\d{1,2}[-/.](?:\\d{4}|\\d{2})\\b", whole).map { Self.group($0, 0, whole).replacingOccurrences(of: ".", with: "/") }
        monthFirst = NumericDate.isMonthFirst(numeric) ?? (currency == "USD")
        let calendar = db.periods.calendar
        let limit = now.addingTimeInterval(60 * 86400)
        // The latest date with a year, leaving out due dates, which lie ahead of the statement.
        let full = "\\b(?:\\d{1,2}[-/.]\\d{1,2}[-/.](?:\\d{4}|\\d{2})|\\d{4}[-/.]\\d{1,2}[-/.]\\d{1,2}|\\d{1,2}[ -]\(Self.month)[ ,-]+\\d{4}|\(Self.month) \\d{1,2},? +\\d{4})\\b"
        var latest: Date?
        for line in lines where !line.lowercased().contains("due") {
            for m in Self.find(full, line) {
                if let d = date(Self.group(m, 0, line)), d <= limit, calendar.component(.year, from: d) > 2000, latest.map({ d > $0 }) ?? true { latest = d }
            }
        }
        if let latest { reference = min(latest, now.addingTimeInterval(86400)) }
    }

    // MARK: Statement lines

    private static let summaryWords = ["opening balance", "closing balance", "balance brought", "balance carried", "brought forward", "carried forward", "previous balance",
                                       "total amount", "total due", "minimum amount", "minimum payment", "statement date", "statement period", "due date",
                                       "credit limit", "cash limit", "page ", "期初", "期末", "合计", "总计"]

    mutating func read() -> StatementPreview {
        study()
        var preview = StatementPreview()
        preview.isCreditCard = whole.contains("credit card") || whole.contains("card statement") || whole.contains("minimum amount due") || whole.contains("minimum payment")
        preview.accountName = accountName(creditCard: preview.isCreditCard)

        let hasBalance = whole.contains("balance") && !preview.isCreditCard
        let hasPoints = whole.contains("reward") || whole.contains(" pts")
        var previous: Decimal?
        /// A date on a line of its own, as banking apps print above a day's records.
        var heading: Date?
        /// A line that has a date but no amount yet, or a payee above its amount.
        var pending: (date: Date, text: String)?

        struct Found { var date: Date; var text: String; var values: [Money]; var line: Int }
        var found: [Found] = []

        for (n, raw) in lines.enumerated() {
            let lower = raw.lowercased()
            if Self.summaryWords.contains(where: lower.contains) {
                if ["opening balance", "brought forward", "previous balance", "balance brought", "期初"].contains(where: lower.contains), hasBalance {
                    previous = amounts(in: raw).last.map { $0.isIn == false ? -$0.value : $0.value } ?? previous
                }
                pending = nil
                continue
            }
            var line = raw
            var day: Date?
            if let m = Self.find(Self.leading, line).first, let d = date(Self.group(m, 1, line)) {
                day = d
                line = (line as NSString).substring(from: m.range.location + m.range.length)
                // A second date is the day the bank booked it.
                if let second = Self.find(Self.leading, line).first, date(Self.group(second, 1, line)) != nil {
                    line = (line as NSString).substring(from: second.range.location + second.range.length)
                }
            }
            let values = amounts(in: line)
            let words = strip(line, values)
            if let day {
                if values.isEmpty {
                    if words.isEmpty { heading = day; pending = nil } else { pending = (day, words) }
                } else {
                    found.append(Found(date: day, text: words, values: values, line: n))
                    pending = nil
                }
            } else if Self.find("^\\s*(today|yesterday|今天|昨天)\\b", raw).first != nil, values.isEmpty {
                heading = lower.contains("yesterday") || lower.contains("昨天") ? now.addingTimeInterval(-86400) : now
                pending = nil
            } else if !values.isEmpty {
                if let p = pending {
                    found.append(Found(date: p.date, text: words.isEmpty ? p.text : p.text + " " + words, values: values, line: n))
                } else if let heading, !words.isEmpty {
                    found.append(Found(date: heading, text: words, values: values, line: n))
                }
                pending = nil
            } else if heading != nil, words.contains(where: \.isLetter) {
                pending = (heading!, words)
            } else if !words.isEmpty, words.count < 60, !words.contains(":"), let last = found.indices.last, found[last].line == n - 1, cells[n].count == 1,
                      !lower.contains("statement"), !lower.contains("notice") {
                // The rest of a long description.
                found[last].text += " " + words
                found[last].line = n
            }
        }

        let history = payeeHistory()
        for (i, item) in found.enumerated() {
            var text = item.text
            if hasPoints { text = text.replacingOccurrences(of: #"\s+\d{1,5}$"#, with: "", options: .regularExpression) }
            var value = item.values[0]
            var isIn = value.isIn
            // With a running balance the last figure is the balance, and the one before it moved it.
            if hasBalance, item.values.count >= 2 {
                let balance = item.values[item.values.count - 1]
                value = item.values.dropLast().last { $0.value != 0 } ?? item.values[item.values.count - 2]
                let after = balance.isIn == false ? -balance.value : balance.value
                if value.isIn == nil {
                    if let previous, (previous + value.value) == after { isIn = true }
                    else if let previous, (previous - value.value) == after { isIn = false }
                    // Some banks list the newest first, so the balance before is on the line below.
                    else if i + 1 < found.count, found[i + 1].values.count >= 2, let next = found[i + 1].values.last {
                        if next.value + value.value == after { isIn = true } else if next.value - value.value == after { isIn = false }
                    }
                } else { isIn = value.isIn }
                previous = after
            }
            guard value.value != 0 else {
                preview.skipped.append(.init(id: item.line, line: item.line + 1, reason: tr("There is no amount"), text: lines[item.line]))
                continue
            }
            let lower = text.lowercased()
            if isIn == nil {
                let incoming = ["salary", "payroll", "deposit", "received", "refund", "cashback", "interest credit", "credit interest", "reversal", "waiver", "dividend", "工资", "收入", "退款"]
                isIn = incoming.contains { lower.contains($0) }
            }
            let payment = preview.isCreditCard && isIn == true
                && ["payment received", "payment - thank", "payment thank", "autopay", "auto debit", "bill payment", "neft payment", "payment via", "giro payment", "还款"].contains { lower.contains($0) }
            preview.rows.append(.init(id: item.line, transaction: transaction(isIn == true, value.value, value.currency, item.date, text, payment ? nil : history), isCardPayment: payment))
        }
        return preview
    }

    /// The description: the line without its amounts, reference numbers and column marks.
    private func strip(_ line: String, _ values: [Money]) -> String {
        var text = line as NSString
        for value in values.reversed() { text = text.replacingCharacters(in: value.range, with: " ") as NSString }
        var clean = text as String
        clean = clean.replacingOccurrences(of: #"(?<![\w/@-])\d{8,}(?![\w/@-])"#, with: " ", options: .regularExpression)
        clean = clean.replacingOccurrences(of: #"(?<![\w])(CR|DR|Cr|Dr)(?![\w])"#, with: " ", options: .regularExpression)
        clean = clean.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return clean.trimmingCharacters(in: CharacterSet(charactersIn: " -–|:*,·"))
    }

    private func accountName(creditCard: Bool) -> String {
        let top = lines.prefix(20).joined(separator: " ")
        guard let brand = Brand.match(top) else { return "" }
        var name = brand.name
        if creditCard { name += " " + tr("Credit card") }
        if let m = Self.find("[x*•]{2,}[ -]?(\\d{4})\\b", whole).first { name += " " + Self.group(m, 1, whole) }
        return name
    }

    /// What was chosen for the same shop before.
    private func payeeHistory() -> [String: UUID] {
        var history: [String: UUID] = [:]
        for t in db.transactions.sorted(by: { $0.date < $1.date }) where t.kind != .transfer {
            guard let category = t.categoryID, db.category(category)?.archived == false else { continue }
            let key = Self.shop(t.payee)
            if !key.isEmpty { history[key] = category }
        }
        return history
    }

    private static func shop(_ text: String) -> String {
        text.lowercased().split { !$0.isLetter }.prefix(2).joined(separator: " ")
    }

    private func transaction(_ isIn: Bool, _ amount: Decimal, _ code: String?, _ date: Date, _ text: String, _ history: [String: UUID]?) -> Transaction {
        let kind: TransactionKind = isIn ? .income : .expense
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: kind, amount: amount, currency: code ?? currency, date: date)
        t.payee = String(text.prefix(60))
        if let history {
            let wanted: CategoryKind = isIn ? .income : .expense
            if let known = history[Self.shop(text)], db.category(known)?.kind == wanted { t.categoryID = known }
            else { t.categoryID = SmartEntry.category(for: text.lowercased(), kind: wanted, in: db) }
        }
        return t
    }

    // MARK: Messages

    /// Bank alerts, such as "INR 1,245.00 spent on your card at SWIGGY on 20/11/26". One message to a line.
    func alerts() -> [StatementPreview.Row] {
        var reader = self
        reader.study()
        let out = ["spent", "debited", "paid", "used", "withdrawn", "purchase", "charged", "sent", "消费", "支出", "支付"]
        let incoming = ["credited", "received", "deposited", "refunded", "收入", "到账"]
        let history = reader.payeeHistory()
        return lines.enumerated().compactMap { n, line in
            let lower = line.lowercased()
            let isOut = out.contains { SmartEntry.contains(lower, $0) }, isIn = incoming.contains { SmartEntry.contains(lower, $0) }
            guard isOut || isIn else { return nil }
            // "Avail bal" and limits are not what moved.
            let values = reader.amounts(in: line).filter { value in
                let before = (line as NSString).substring(to: value.range.location).lowercased().suffix(22)
                return !before.contains("bal") && !before.contains("limit")
            }
            guard let value = values.first, value.value != 0 else { return nil }
            var when = now
            if let m = Self.find("(?<![\\w])(\(Self.datePattern))(?![\\w])", line).first, let d = reader.date(Self.group(m, 1, line)) { when = d }
            var payee = ""
            if let m = Self.find("\\b(?:at|to|from|towards)\\s+([^\\t]{2,40}?)(?=\\s+(?:on|using|via|ref|avl|avail|your)\\b|[.,;]\\s|[.,;]?$)", line).first {
                payee = Self.group(m, 1, line)
            }
            let money = isIn && !lower.contains("debited") && !lower.contains("spent")
            return .init(id: n, transaction: reader.transaction(money, value.value, value.currency, when, payee.isEmpty ? String(line.prefix(60)) : payee, history))
        }
    }
}
