import Foundation

/// The amount keypad: digits plus + − × ÷, worked out with normal precedence.
public struct Calculator: Hashable, Sendable {
    public private(set) var text = ""
    private static let operators: Set<Character> = ["+", "−", "×", "÷"]

    public init() {}
    public init(value: Decimal) { text = value == 0 ? "" : "\(value)".replacingOccurrences(of: "-", with: "") }

    public var hasOperator: Bool { text.contains { Self.operators.contains($0) } }

    public mutating func press(_ key: Character) {
        let current = text.split(whereSeparator: { Self.operators.contains($0) }).last.map(String.init) ?? ""
        let endsWithOperator = text.last.map(Self.operators.contains) ?? true
        if Self.operators.contains(key) {
            guard !text.isEmpty else { return }
            if endsWithOperator { text.removeLast() }
            text.append(key)
        } else if key == "." {
            if endsWithOperator { text += "0." } else if !current.contains(".") { text.append(".") }
        } else if key.isASCII, key.isNumber {
            if !endsWithOperator {
                if let dot = current.firstIndex(of: "."), current.distance(from: dot, to: current.endIndex) > 4 { return }
                if current.count >= 14 { return }
                if current == "0" { text.removeLast() }
            }
            text.append(key)
        }
    }

    public mutating func delete() { if !text.isEmpty { text.removeLast() } }
    public mutating func clear() { text = "" }

    public mutating func equals() {
        guard let value else { return }
        text = value == 0 ? "" : "\(max(value, 0))"
    }

    /// nil when dividing by zero.
    public var value: Decimal? {
        var input = text
        while let last = input.last, Self.operators.contains(last) { input.removeLast() }
        guard !input.isEmpty else { return 0 }
        var sum: Decimal = 0, product: Decimal = 0
        var pending: Character = "+", number = ""
        func apply() -> Bool {
            guard let n = Decimal(string: number) else { return false }
            switch pending {
            case "+": sum += product; product = n
            case "−": sum += product; product = -n
            case "×": product *= n
            default:
                guard n != 0 else { return false }
                product /= n
            }
            return true
        }
        for c in input {
            if Self.operators.contains(c) {
                guard apply() else { return nil }
                pending = c
                number = ""
            } else { number.append(c) }
        }
        guard apply() else { return nil }
        return (sum + product).rounded(4)
    }
}
