import IRichCore
import SwiftUI

// SwiftUI and the system have types with these names too. These lines make ours win.
typealias Transaction = IRichCore.Transaction
typealias Category = IRichCore.Category
typealias Settings = IRichCore.Settings
typealias Slice = IRichCore.Slice

enum AppGroup {
    static let id = "group.com.irich.app"
    static var snapshotURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id)?.appendingPathComponent("widget.json")
    }
}

extension Color {
    private init(light: UInt32, dark: UInt32) {
        #if os(watchOS)
        // The watch is always dark.
        self.init(red: Double(dark >> 16 & 255) / 255, green: Double(dark >> 8 & 255) / 255, blue: Double(dark & 255) / 255)
        #else
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
        })
        #endif
    }

    // Chosen as a pair that stays distinct with colour-blind vision, in light and dark.
    static let income = Color(light: 0x257DE0, dark: 0x338CED)
    static let expense = Color(light: 0xF47230, dark: 0xE76624)

    static let names = ["blue", "cyan", "teal", "mint", "green", "yellow", "orange", "red", "pink", "purple", "indigo", "brown", "gray"]

    static func named(_ name: String) -> Color {
        switch name {
        case "blue": .blue
        case "cyan": .cyan
        case "teal": .teal
        case "mint": .mint
        case "green": .green
        case "yellow": .yellow
        case "orange": .orange
        case "red": .red
        case "pink": .pink
        case "purple": .purple
        case "indigo": .indigo
        case "brown": .brown
        default: .gray
        }
    }
}

extension Decimal {
    func money(_ currency: String) -> String {
        formatted(.currency(code: currency).presentation(.narrow))
    }
}

/// Translates text that is only known while the app runs.
func tr(_ english: String) -> String { Bundle.main.localizedString(forKey: english, value: nil, table: nil) }
