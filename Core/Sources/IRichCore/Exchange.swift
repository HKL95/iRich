import Foundation

public enum CSV {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let first = body.prefix { !$0.isNewline }
        // Some apps, MoneyWiz among them, start by naming the separator.
        if body.hasPrefix("sep="), let end = body.firstIndex(where: \.isNewline) { return parse(String(body[body.index(after: end)...])) }
        let separator: Character = first.filter { $0 == "\t" }.count > first.filter { $0 == "," }.count ? "\t"
            : first.filter { $0 == ";" }.count > first.filter { $0 == "," }.count ? ";" : ","
        var previousQuote = false
        for c in body {
            if quoted {
                if c == "\"" { quoted = false; previousQuote = true } else { field.append(c) }
                continue
            }
            if c == "\"" {
                if previousQuote { field.append("\"") }
                quoted = true
            } else if c == separator {
                row.append(field); field = ""
            } else if c.isNewline {
                row.append(field); field = ""
                if row != [""] { rows.append(row) }
                row = []
            } else { field.append(c) }
            previousQuote = false
        }
        row.append(field)
        if row != [""] { rows.append(row) }
        return rows
    }

    public static func write(_ rows: [[String]]) -> String {
        rows.map { row in
            row.map { value in
                // A leading = or @ would run as a formula when the file is opened in Excel.
                let safe = value.first.map { "=@".contains($0) } == true ? "'" + value : value
                return safe.contains { ",\"\n\r".contains($0) } ? "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : safe
            }.joined(separator: ",")
        }.joined(separator: "\r\n") + "\r\n"
    }
}

public extension Database {
    static let exportHeader = ["Date", "Type", "Amount", "Currency", "Discount", "Fee", "Category", "Subcategory", "Account", "To account",
                               "Received", "Payee", "Note", "Tags", "Place", "Ledger", "Reimbursement", "Refund"]

    func exportRows(_ list: [Transaction]) -> [[String]] {
        let format = Database.dateFormat("yyyy-MM-dd HH:mm:ss", periods.calendar)
        return [Database.exportHeader] + list.sorted { $0.date > $1.date }.map { t in
            let own = category(t.categoryID), parent = category(own?.parentID)
            return [format.string(from: t.date), t.kind.rawValue.capitalized, "\(t.amount)", t.currency, "\(t.discount)", "\(t.fee)",
                    (parent ?? own)?.name ?? "", parent == nil ? "" : own!.name, account(t.accountID)?.name ?? "", account(t.toAccountID)?.name ?? "",
                    t.toAmount.map { "\($0)" } ?? "", t.payee, t.note, t.tags.joined(separator: "#"), t.place, ledger(t.ledgerID)?.name ?? "",
                    t.claim == .none ? "" : t.claim.rawValue.capitalized, t.refundOf == nil ? "" : "Yes"]
        }
    }

    internal static func dateFormat(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        f.isLenient = false
        return f
    }
}

/// Writes a one-sheet Excel workbook.
public enum XLSX {
    public static func write(_ rows: [[String]], numberColumns: Set<Int>) -> Data {
        func escape(_ s: String) -> String {
            // Control characters are not allowed in XML at all.
            String(s.unicodeScalars.filter { $0.value >= 32 || $0 == "\n" || $0 == "\t" }.map(Character.init))
                .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        var sheet = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>"#
        for (r, row) in rows.enumerated() {
            sheet += "<row r=\"\(r + 1)\">"
            for (c, value) in row.enumerated() where !value.isEmpty {
                if r > 0, numberColumns.contains(c), Decimal(string: value) != nil {
                    sheet += "<c r=\"\(column(c))\(r + 1)\"><v>\(value)</v></c>"
                } else {
                    sheet += "<c r=\"\(column(c))\(r + 1)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"
        let head = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        return Zip.store([
            ("[Content_Types].xml", head + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#),
            ("_rels/.rels", head + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#),
            ("xl/workbook.xml", head + #"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Transactions" sheetId="1" r:id="rId1"/></sheets></workbook>"#),
            ("xl/_rels/workbook.xml.rels", head + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/></Relationships>"#),
            ("xl/worksheets/sheet1.xml", sheet),
        ].map { ($0.0, Data($0.1.utf8)) })
    }

    static func column(_ index: Int) -> String {
        var n = index + 1, name = ""
        while n > 0 {
            name = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + name
            n = (n - 1) / 26
        }
        return name
    }
}

/// A zip archive without compression, which is all a workbook needs.
enum Zip {
    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }

    static func crc(_ data: Data) -> UInt32 {
        ~data.reduce(UInt32.max) { table[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    static func store(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data(), directory = Data()
        func put16(_ v: Int, _ d: inout Data) { d.append(contentsOf: [UInt8(v & 255), UInt8(v >> 8 & 255)]) }
        func put32(_ v: UInt32, _ d: inout Data) { d.append(contentsOf: (0..<4).map { UInt8(v >> ($0 * 8) & 255) }) }
        for file in files {
            let offset = UInt32(out.count), name = Data(file.name.utf8)
            var common = Data()
            put16(20, &common); put16(0x0800, &common); put16(0, &common); put16(0, &common); put16(0x21, &common)
            put32(crc(file.data), &common)
            put32(UInt32(file.data.count), &common); put32(UInt32(file.data.count), &common)
            put16(name.count, &common); put16(0, &common)
            put32(0x0403_4B50, &out); out += common; out += name; out += file.data
            put32(0x0201_4B50, &directory); put16(20, &directory); directory += common
            put16(0, &directory); put16(0, &directory); put16(0, &directory); put32(0, &directory); put32(offset, &directory)
            directory += name
        }
        let start = UInt32(out.count)
        out += directory
        put32(0x0605_4B50, &out); put16(0, &out); put16(0, &out); put16(files.count, &out); put16(files.count, &out)
        put32(UInt32(directory.count), &out); put32(start, &out); put16(0, &out)
        return out
    }
}
