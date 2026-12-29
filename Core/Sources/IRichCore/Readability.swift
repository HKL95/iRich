import Foundation

/// Works out how far a picture has to be dimmed before text can be read on it.
/// Brightness goes from 0 (black) to 1 (white), as a grey pixel holds it.
public enum Readability {
    /// The brightest a background may be behind white text, and the darkest behind black text.
    public static let brightest = 0.30, darkest = 0.86

    /// How much black (behind white text) or white (behind black text) to lay over a picture.
    /// - Parameters:
    ///   - low: The darkest part of the picture that matters.
    ///   - high: The brightest part of the picture that matters.
    public static func veil(low: Double, high: Double, isDark: Bool) -> Double {
        let need = isDark ? (high > brightest ? 1 - brightest / high : 0) : (low < darkest ? 1 - (1 - darkest) / (1 - low) : 0)
        return min(max(need, 0), 1)
    }

    /// The contrast between two colours, from 1 (none) to 21 (black on white).
    public static func contrast(_ a: [Double], _ b: [Double]) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func luminance(_ rgb: [Double]) -> Double {
        let light = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * light[0] + 0.7152 * light[1] + 0.0722 * light[2]
    }

    /// The same colour, darkened only as far as white text on it needs.
    public static func behindWhite(_ rgb: [Double], contrast wanted: Double = 3) -> [Double] {
        var color = rgb.map { min(max($0, 0), 1) }
        while contrast(color, [1, 1, 1]) < wanted { color = color.map { $0 * 0.97 } }
        return color
    }

    /// "#RRGGBB" as three parts from 0 to 1, or nil for anything else.
    public static func parts(hex: String) -> [Double]? {
        guard hex.count == 7, hex.first == "#", let n = Int(hex.dropFirst(), radix: 16), n >= 0 else { return nil }
        return [n >> 16, n >> 8 & 255, n & 255].map { Double($0) / 255 }
    }

    public static func hex(_ rgb: [Double]) -> String {
        "#" + rgb.map { part in
            let text = String(Int((min(max(part, 0), 1) * 255).rounded()), radix: 16, uppercase: true)
            return text.count == 1 ? "0" + text : text
        }.joined()
    }
}
