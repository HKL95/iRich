import IRichCore
import SwiftUI

/// The paces offered with one tap.
enum RepeatChoice: String, CaseIterable, Identifiable {
    case never, daily, weekly, fortnightly, monthly, yearly
    var id: Self { self }

    /// The unit and how many of them, or nil for once only.
    var pace: (unit: PeriodUnit, every: Int)? {
        switch self {
        case .never: nil
        case .daily: (.day, 1)
        case .weekly: (.week, 1)
        case .fortnightly: (.week, 2)
        case .monthly: (.month, 1)
        case .yearly: (.year, 1)
        }
    }

    /// For the button beside the amount, which has little room.
    var short: LocalizedStringKey {
        switch self {
        case .never: "Repeat"
        case .daily: "Daily"
        case .weekly: "Weekly"
        case .fortnightly: "2 weeks"
        case .monthly: "Monthly"
        case .yearly: "Yearly"
        }
    }

    var title: LocalizedStringKey {
        switch self {
        case .never: "Don't repeat"
        case .daily: "Every day"
        case .weekly: "Every week"
        case .fortnightly: "Every 2 weeks"
        case .monthly: "Every month"
        case .yearly: "Every year"
        }
    }
}

extension Store {
    /// Makes a record repeat from its date, with Undo.
    func repeatRecord(_ t: Transaction, _ choice: RepeatChoice) {
        guard let pace = choice.pace else { return }
        change(undo: String(localized: "It will repeat")) { $0.repeatRecord(t, unit: pace.unit, every: pace.every) }
    }
}

/// "Repeat" in a record's menu.
struct RepeatMenu: View {
    @Environment(Store.self) private var store
    var t: Transaction

    var body: some View {
        if t.canBeRepeated, t.source == nil || t.source == .imported, store.db.canPost(t) {
            Menu("Repeat", systemImage: "repeat") {
                ForEach(RepeatChoice.allCases.dropFirst()) { choice in Button(choice.title) { store.repeatRecord(t, choice) } }
            }
        }
    }
}
