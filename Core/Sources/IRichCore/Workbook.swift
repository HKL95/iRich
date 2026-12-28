import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public enum WorkbookError: LocalizedError {
    case oldExcel, unreadable
    public var errorDescription: String? {
        switch self {
        case .oldExcel: tr("This is an older Excel file (.xls). Open it in Numbers or Excel, save it as .xlsx or CSV, and choose that file.")
        case .unreadable: tr("This Excel file could not be read. It may be damaged or protected by a password.")
        }
    }
}

public extension XLSX {
    /// Whether a file looks like an Excel workbook rather than plain text.
    static func isWorkbook(_ data: Data) -> Bool { data.starts(with: [0x50, 0x4B]) || data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) }

    /// Reads the text of every sheet. Pictures and formatting are left alone, so dates come back as Excel's day numbers.
    static func read(_ data: Data) throws -> [[[String]]] {
        // Password-protected workbooks share this older wrapper, so they end up here as well.
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) { throw WorkbookError.oldExcel }
        let zip = try Unzip(data)
        let shared = SheetParser()
        if let part = try zip.file("xl/sharedStrings.xml") { try shared.run(part) }
        let names = zip.names.filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }
            .sorted { ($0.count, $0) < ($1.count, $1) }
        guard !names.isEmpty else { throw WorkbookError.unreadable }
        return try names.map { name in
            let sheet = SheetParser(shared: shared.strings)
            guard let part = try zip.file(name) else { throw WorkbookError.unreadable }
            try sheet.run(part)
            return sheet.rows
        }
    }
}

/// Handles both kinds of part that hold text: the shared string list and the sheets.
private final class SheetParser: NSObject, XMLParserDelegate {
    private(set) var strings: [String] = []
    private(set) var rows: [[String]] = []
    private let shared: [String]
    private var row: [String] = []
    private var text = "", type = "", cellColumn = 0
    private var collecting = false, phonetic = false

    init(shared: [String] = []) { self.shared = shared }

    func run(_ data: Data) throws {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        guard parser.parse() else { throw WorkbookError.unreadable }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        switch name {
        case "si": text = ""
        case "row":
            row = []
            // Keep empty lines, so line numbers match what Excel shows.
            if let number = attributes["r"].flatMap(Int.init), number <= 1_048_576 { while rows.count < number - 1 { rows.append([]) } }
        case "c":
            text = ""
            type = attributes["t"] ?? "n"
            cellColumn = attributes["r"].flatMap(Self.column) ?? row.count
        case "rPh": phonetic = true
        case "t", "v": collecting = !phonetic
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if collecting { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        switch name {
        case "t", "v": collecting = false
        case "rPh": phonetic = false
        case "si": strings.append(text)
        case "c":
            while row.count < cellColumn { row.append("") }
            row.append(value)
        case "row": rows.append(row)
        default: break
        }
    }

    private var value: String {
        switch type {
        case "s": return Int(text).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
        case "n":
            // Excel stores 0.1 + 0.2 as 0.30000000000000004 and small numbers as 1E-3.
            guard let number = Double(text), let clean = Decimal(string: String(format: "%.15g", number)) else { return text }
            return "\(clean)"
        case "e": return ""
        default: return text
        }
    }

    /// Turns a cell name such as "AB12" into 27.
    private static func column(_ cell: String) -> Int? {
        let letters = cell.unicodeScalars.prefix { (65...90).contains($0.value) }
        guard (1...3).contains(letters.count) else { return nil }
        return letters.reduce(0) { $0 * 26 + Int($1.value) - 64 } - 1
    }
}

/// Reads files out of a zip archive.
struct Unzip {
    private struct Entry { var method: Int, packed: Int, size: Int, offset: Int }
    private let bytes: [UInt8]
    private var entries: [String: Entry] = [:]
    /// Far above any real sheet, but keeps a crafted file from using up the memory.
    private static let limit = 300_000_000

    var names: [String] { Array(entries.keys) }

    init(_ data: Data) throws {
        bytes = [UInt8](data)
        // The list of files sits at the end, before an optional comment.
        guard bytes.count >= 22,
              let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 65_557), by: -1).first(where: { long($0) == 0x0605_4B50 })
        else { throw WorkbookError.unreadable }
        var at = long(end + 16)
        for _ in 0..<short(end + 10) {
            guard at + 46 <= bytes.count, long(at) == 0x0201_4B50 else { throw WorkbookError.unreadable }
            let nameEnd = at + 46 + short(at + 28)
            guard nameEnd <= bytes.count else { throw WorkbookError.unreadable }
            entries[String(decoding: bytes[(at + 46)..<nameEnd], as: UTF8.self)] =
                Entry(method: short(at + 10), packed: long(at + 20), size: long(at + 24), offset: long(at + 42))
            at = nameEnd + short(at + 30) + short(at + 32)
        }
    }

    func file(_ name: String) throws -> Data? {
        guard let entry = entries[name] else { return nil }
        guard entry.offset + 30 <= bytes.count, entry.size <= Self.limit else { throw WorkbookError.unreadable }
        let start = entry.offset + 30 + short(entry.offset + 26) + short(entry.offset + 28)
        guard start + entry.packed <= bytes.count else { throw WorkbookError.unreadable }
        let packed = bytes[start..<(start + entry.packed)]
        switch entry.method {
        case 0: return Data(packed)
        case 8:
            var inflate = Inflate(packed, size: entry.size)
            return Data(try inflate.run())
        default: throw WorkbookError.unreadable
        }
    }

    private func short(_ i: Int) -> Int { Int(bytes[i]) | Int(bytes[i + 1]) << 8 }
    private func long(_ i: Int) -> Int { short(i) | short(i + 2) << 16 }
}

/// Undoes zip's usual compression (RFC 1951). Written out here so it also runs in the tests on Linux.
private struct Inflate {
    private struct Code {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(_ lengths: some Collection<Int>) {
            for length in lengths { counts[length] += 1 }
            counts[0] = 0
            for length in 1..<16 where counts[length] > 0 {
                for (symbol, own) in lengths.enumerated() where own == length { symbols.append(symbol) }
            }
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073,
                                       4097, 6145, 8193, 12289, 16385, 24577]
    private static let lengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let fixed = (Code((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 }), Code([Int](repeating: 5, count: 30)))

    private let input: [UInt8]
    private let size: Int
    private var position = 0, buffer = 0, held = 0
    private var out: [UInt8] = []

    init(_ input: ArraySlice<UInt8>, size: Int) {
        self.input = Array(input)
        self.size = size
        out.reserveCapacity(size)
    }

    mutating func run() throws -> [UInt8] {
        var last = false
        while !last {
            last = try bits(1) == 1
            switch try bits(2) {
            case 0: try stored()
            case 1: try block(Self.fixed.0, Self.fixed.1)
            case 2:
                let (literals, distances) = try codes()
                try block(literals, distances)
            default: throw WorkbookError.unreadable
            }
        }
        guard out.count == size else { throw WorkbookError.unreadable }
        return out
    }

    private mutating func bits(_ count: Int) throws -> Int {
        while held < count {
            guard position < input.count else { throw WorkbookError.unreadable }
            buffer |= Int(input[position]) << held
            position += 1
            held += 8
        }
        defer { buffer >>= count; held -= count }
        return buffer & (1 << count - 1)
    }

    private mutating func symbol(_ code: Code) throws -> Int {
        var value = 0, first = 0, index = 0
        for length in 1..<16 {
            value |= try bits(1)
            let count = code.counts[length]
            if value - count < first { return code.symbols[index + value - first] }
            index += count
            first = (first + count) << 1
            value <<= 1
        }
        throw WorkbookError.unreadable
    }

    private mutating func stored() throws {
        // Whole bytes only from here: drop what is left of the current one.
        buffer = 0
        held = 0
        guard position + 4 <= input.count else { throw WorkbookError.unreadable }
        let count = Int(input[position]) | Int(input[position + 1]) << 8
        position += 4
        guard position + count <= input.count, out.count + count <= size else { throw WorkbookError.unreadable }
        out += input[position..<(position + count)]
        position += count
    }

    private mutating func codes() throws -> (Code, Code) {
        let literals = try bits(5) + 257, distances = try bits(5) + 1, given = try bits(4) + 4
        var lengths = [Int](repeating: 0, count: 19)
        for i in 0..<given { lengths[Self.lengthOrder[i]] = try bits(3) }
        let code = Code(lengths)
        lengths = []
        while lengths.count < literals + distances {
            let next = try symbol(code)
            switch next {
            case 16:
                guard let previous = lengths.last else { throw WorkbookError.unreadable }
                lengths += [Int](repeating: previous, count: try bits(2) + 3)
            case 17: lengths += [Int](repeating: 0, count: try bits(3) + 3)
            case 18: lengths += [Int](repeating: 0, count: try bits(7) + 11)
            default: lengths.append(next)
            }
        }
        guard lengths.count == literals + distances else { throw WorkbookError.unreadable }
        return (Code(lengths[..<literals]), Code(lengths[literals...]))
    }

    private mutating func block(_ literals: Code, _ distances: Code) throws {
        while true {
            let next = try symbol(literals)
            if next == 256 { return }
            if next < 256 {
                guard out.count < size else { throw WorkbookError.unreadable }
                out.append(UInt8(next))
                continue
            }
            guard next - 257 < Self.lengthBase.count else { throw WorkbookError.unreadable }
            let length = Self.lengthBase[next - 257] + (try bits(Self.lengthExtra[next - 257]))
            let d = try symbol(distances)
            guard d < Self.distanceBase.count else { throw WorkbookError.unreadable }
            let distance = Self.distanceBase[d] + (try bits(max(0, d / 2 - 1)))
            guard distance <= out.count, out.count + length <= size else { throw WorkbookError.unreadable }
            for _ in 0..<length { out.append(out[out.count - distance]) }
        }
    }
}
