import Foundation

/// Text that the core makes itself, such as notes on automatic records. The app sets this to translate it.
public enum Words {
    nonisolated(unsafe) public static var translate: @Sendable (String) -> String = { $0 }
}

func tr(_ english: String) -> String { Words.translate(english) }
