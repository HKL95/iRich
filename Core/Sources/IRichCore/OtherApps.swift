import Foundation

/// A date written in numbers, such as 3/4/2026 9:05 PM or 2026-03-04T21:05:00+08:00.
enum NumericDate {
    private static var pattern: Regex<(Substring, Substring, Substring, Substring, Substring?, Substring?, Substring?, Substring?, Substring?)> {
        #/(\d{1,4})[\/.\-](\d{1,2})[\/.\-](\d{1,4})(?:(?:T|,?\s+)(\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?\s*([AaPp][Mm])?\s*(Z|[+\-]\d{2}:?\d{2})?)?/#
    }

    /// nil when no date in the list settles which of the first two numbers is the month.
    static func isMonthFirst(_ texts: [String]) -> Bool? {
        for text in texts {
            guard let m = text.wholeMatch(of: pattern), m.1.count <= 2, let first = Int(m.1), let second = Int(m.2) else { continue }
            if first > 12 { return false }
            if second > 12 { return true }
        }
        return nil
    }

    static func read(_ text: String, monthFirst: Bool, calendar: Calendar) -> Date? {
        guard let m = text.wholeMatch(of: pattern), let a = Int(m.1), let b = Int(m.2), let c = Int(m.3) else { return nil }
        let yearFirst = m.1.count == 4
        guard yearFirst || m.1.count <= 2 && m.3.count != 3 else { return nil }
        let year = yearFirst ? a : c < 100 ? 2000 + c : c
        let month = yearFirst ? b : monthFirst ? a : b
        let day = yearFirst ? c : monthFirst ? b : a
        var hour = m.4.flatMap { Int($0) } ?? 0
        if let half = m.7?.lowercased() { hour = hour % 12 + (half == "pm" ? 12 : 0) }
        var parts = DateComponents(year: year, month: month, day: day, hour: hour,
                                   minute: m.5.flatMap { Int($0) } ?? 0, second: m.6.flatMap { Int($0) } ?? 0)
        // A time with its zone names one moment, wherever the phone is.
        if let zone = m.8 {
            let digits = zone.filter(\.isNumber)
            let seconds = digits.count == 4 ? (Int(digits.prefix(2))! * 60 + Int(digits.suffix(2))!) * 60 : 0
            parts.timeZone = TimeZone(secondsFromGMT: zone.hasPrefix("-") ? -seconds : seconds)
        }
        // February 30 is a mistake, not March 2.
        guard (1...12).contains(month), hour < 24, let date = calendar.date(from: parts),
              (1...31).contains(day), day <= calendar.range(of: .day, in: .month, for: calendar.date(from: DateComponents(year: year, month: month))!)!.count
        else { return nil }
        return date
    }
}

/// One side of a transfer, from apps that write a line for the account paying and another for the one receiving.
struct TransferLeg {
    var row: ImportPreview.Row
    var out: Bool
    /// The account at the other end. Empty when the file doesn't say.
    var other: String
    /// The amount in the app's main currency, which tells which two halves belong together.
    var reference: Decimal?

    private var account: String { row.accountName.lowercased() }

    /// Makes one transfer out of each pair. A half without a partner keeps its own account's balance right.
    static func join(_ legs: [TransferLeg]) -> [ImportPreview.Row] {
        var waiting = Dictionary(grouping: legs.filter { !$0.out }, by: { $0.row.transaction.date })
        var rows: [ImportPreview.Row] = []
        for leg in legs where leg.out {
            let date = leg.row.transaction.date, amount = leg.row.transaction.amount
            let fits = (waiting[date] ?? []).enumerated().filter { _, into in
                into.account != leg.account && (leg.other.isEmpty || leg.other.lowercased() == into.account)
                    && (into.other.isEmpty || into.other.lowercased() == leg.account)
            }
            func gap(_ into: TransferLeg) -> Decimal {
                if let a = leg.reference, let b = into.reference, a != 0 { return abs(a - b) / a }
                return into.row.transaction.currency == leg.row.transaction.currency && amount != 0 ? abs(amount - into.row.transaction.amount) / amount : 0
            }
            let best = fits.min { gap($0.element) < gap($1.element) }
            var row = leg.row
            // Fees make the two sides differ a little, but not by much.
            if let best, !leg.other.isEmpty || gap(best.element) <= Decimal(string: "0.05")! {
                waiting[date]!.remove(at: best.offset)
                let into = best.element.row.transaction
                row.toAccountName = best.element.row.accountName
                if into.currency != row.transaction.currency || into.amount != amount { row.transaction.toAmount = into.amount }
            } else {
                row.toAccountName = leg.other
                if leg.other.isEmpty { row = alone(row, .expense) }
            }
            rows.append(row)
        }
        for leg in waiting.values.joined() {
            var row = leg.row
            if leg.other.isEmpty {
                row = alone(row, .income)
            } else {
                row.toAccountName = row.accountName
                row.accountName = leg.other
            }
            rows.append(row)
        }
        return rows
    }

    private static func alone(_ row: ImportPreview.Row, _ kind: TransactionKind) -> ImportPreview.Row {
        var row = row
        row.transaction.kind = kind
        row.transaction.excludeFromStats = true
        row.transaction.excludeFromBudget = true
        if row.transaction.note.isEmpty { row.transaction.note = tr("Transfer") }
        return row
    }
}

/// An app whose layout iRich can write.
public enum ExportTarget: String, CaseIterable, Sendable {
    case iRich, iCost, moneyManager, qianji, signed

    /// Money Manager only reads tab-separated text, and Qianji only CSV.
    public var allowsExcel: Bool { self != .moneyManager && self != .qianji }
}

public extension Database {
    /// The records as rows that the other app's own import reads, with the columns that hold numbers.
    func exportRows(_ list: [Transaction], for target: ExportTarget) -> (rows: [[String]], numberColumns: Set<Int>) {
        if target == .iRich { return (exportRows(list), [2, 4, 5, 10]) }
        let header: [String], numbers: Set<Int>
        let format: DateFormatter
        switch target {
        case .iCost:
            header = ["Date", "Type", "Amount", "Primary Category", "Secondary Category", "Account 1", "Account 2", "Note", "Currency", "Tags"]
            numbers = [2]
            format = Database.dateFormat("yyyy-MM-dd HH:mm:ss", periods.calendar)
        case .moneyManager:
            header = ["Date", "Account", "Category", "Subcategory", "Note", "Amount", "Income/Expense", "Tag", "Description", "Amount Sub", "Currency"]
            numbers = [5, 9]
            format = Database.dateFormat("MM/dd/yyyy HH:mm:ss", periods.calendar)
        case .qianji:
            header = ["时间", "分类", "二级分类", "类型", "金额", "账户1", "账户2", "备注", "账单图片", "账单标记", "手续费", "优惠券", "标签"]
            numbers = [4, 10, 11]
            format = Database.dateFormat("yyyy-MM-dd HH:mm", periods.calendar)
        case .signed, .iRich:
            header = ["Date", "Account", "Transfers", "Category", "Subcategory", "Amount", "Currency", "Payee", "Note", "Tags"]
            numbers = [5]
            format = Database.dateFormat("yyyy-MM-dd HH:mm:ss", periods.calendar)
        }
        var rows = [header]
        for t in list.sorted(by: { $0.date > $1.date }) {
            let own = category(t.categoryID), parent = category(own?.parentID)
            let top = (parent ?? own)?.name ?? "", sub = parent == nil ? "" : own!.name
            let from = account(t.accountID)?.name ?? "", to = account(t.toAccountID)?.name ?? ""
            let date = format.string(from: t.date), note = [t.payee, t.note].filter { !$0.isEmpty }.joined(separator: " · ")
            let move = t.kind == .transfer
            // A fee leaves the paying account, and these layouts have no place for it.
            let fee = move ? t.fee : 0
            switch target {
            case .iCost:
                let type = move ? "Transfer" : t.kind == .income ? "Income" : "Expense"
                rows.append([date, type, "\(t.net)", top, sub, from, to, note, t.currency, t.tags.joined(separator: "#")])
                if fee != 0 { rows.append([date, "Expense", "\(fee)", "", "", from, "", tr("Transfer fee"), t.currency, ""]) }
            case .moneyManager:
                let base = settings.baseCurrency, value = t.currency == base ? 1 : rate(t.currency)
                func line(_ type: String, _ amount: Decimal, _ category: String, _ sub: String, _ note: String) -> [String] {
                    // Without a rate the amount stays as it is, next to its currency.
                    [date, from, category, sub, note, "\((amount * (value ?? 1)).rounded())", type, t.tags.joined(separator: " "), "",
                     t.currency == base ? "" : "\(amount)", t.currency == base ? "" : t.currency]
                }
                rows.append(line(move ? "Transfer-Out" : t.kind == .income ? "Income" : "Expenses", t.net, move ? to : top, sub, note))
                if fee != 0 { rows.append(line("Expenses", fee, "", "", tr("Transfer fee"))) }
            case .qianji:
                let type = move ? "转账" : t.kind == .income ? "收入" : t.claim == .pending ? "报销" : "支出"
                rows.append([date, top, sub, type, "\(t.net)", from, to, note, "", "", fee == 0 ? "" : "\(fee)", "", t.tags.joined(separator: " ")])
            case .signed, .iRich:
                let tags = t.tags.joined(separator: ", ")
                if move {
                    // One line for each account, as MoneyWiz and others write transfers.
                    let receiving = account(t.toAccountID)?.currency ?? t.currency
                    let paying = account(t.accountID)?.currency ?? t.currency
                    let sent = t.accountAmount ?? t.amount + t.fee - t.discount
                    let received = t.toAmount ?? t.amount
                    if !from.isEmpty { rows.append([date, from, to, "", "", "\(-sent)", t.accountAmount == nil ? t.currency : paying, "", note, tags]) }
                    if !to.isEmpty { rows.append([date, to, from, "", "", "\(received)", t.toAmount == nil ? t.currency : receiving, "", note, tags]) }
                } else {
                    rows.append([date, from, "", top, sub, "\(t.kind == .expense ? -t.net : t.net)", t.currency, t.payee, t.note, tags])
                }
            }
        }
        return (rows, numbers)
    }

    /// A file with the records, ready to be read by the chosen app.
    func exportFile(_ list: [Transaction], for target: ExportTarget, excel: Bool) -> (data: Data, fileExtension: String) {
        let (rows, numbers) = exportRows(list, for: target)
        if excel, target.allowsExcel { return (XLSX.write(rows, numberColumns: numbers), "xlsx") }
        if target == .moneyManager {
            let text = rows.map { $0.map { $0.components(separatedBy: CharacterSet(charactersIn: "\t\r\n")).joined(separator: " ") }.joined(separator: "\t") }
            return (Data((text.joined(separator: "\r\n") + "\r\n").utf8), "tsv")
        }
        // The mark at the start tells Excel the file is UTF-8.
        return (Data(("\u{FEFF}" + CSV.write(rows)).utf8), "csv")
    }
}
