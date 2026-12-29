import Foundation
import IRichCore
import Observation

/// Keeps the exchange rates that every total uses up to date: when the app opens, and every minute while it is in use.
@MainActor @Observable
final class LiveRates {
    static let shared = LiveRates()

    enum Outcome { case updated, missing([String]), failed }

    private static let key = "liveRates", bankKey = "bankRatesRead"
    var isOn = UserDefaults.standard.object(forKey: LiveRates.key) as? Bool ?? true { didSet { UserDefaults.standard.set(isOn, forKey: Self.key) } }
    private(set) var isBusy = false
    /// Kept a while after the bank couldn't be reached, so it isn't asked every minute.
    @ObservationIgnored private var bankFailed: Date?

    /// `isAsked` is true when the user presses the button, which also works while automatic updates are off.
    @discardableResult
    func update(_ store: Store, isAsked: Bool = false) async -> Outcome {
        guard isAsked || isOn && !store.isDemo, !isBusy else { return .updated }
        isBusy = true
        defer { isBusy = false }
        let base = store.db.settings.baseCurrency, codes = store.db.liveCurrencies, live = LiveCenter.shared
        var rates: [String: Decimal] = [:]
        // The bank covers currencies the user may pick next. It publishes once a day.
        let bankRead = UserDefaults.standard.dictionary(forKey: Self.bankKey), readAt = bankRead?["date"] as? Date
        let isDue = bankRead?["base"] as? String != base || readAt.map { abs($0.timeIntervalSinceNow) > 12 * 3600 } ?? true
        let canTry = bankFailed.map { abs($0.timeIntervalSinceNow) > 900 } ?? true
        if isAsked || isDue && canTry {
            if let found = try? await Rates.fetch(base: base) {
                rates = found
                bankFailed = nil
                UserDefaults.standard.set(["date": Date(), "base": base] as [String: Any], forKey: Self.bankKey)
            } else if !Task.isCancelled { bankFailed = Date() }
        }
        await live.loadRates(codes, base, .day, isAsked: isAsked)
        for code in codes where live.isFresh(live.pairKey(code, base, .day)) {
            if let rate = live.rate(code, base, .day)?.trustedRate { rates[code] = rate }
        }
        // The main currency can change while the answers travel.
        guard !Task.isCancelled, !rates.isEmpty, store.db.settings.baseCurrency == base else { return .failed }
        store.takeRates(rates, isAsked: isAsked)
        let missing = store.db.currenciesMissingRates
        return missing.isEmpty ? .updated : .missing(missing)
    }
}
