import IRichCore
import WatchConnectivity

/// Keeps the watch app up to date and saves what is recorded there.
final class WatchLink: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchLink()

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ db: Database) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(WatchState(db)) else { return }
        try? WCSession.default.updateApplicationContext(["state": data])
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in self.send(Store.shared.db) }
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    func sessionWatchStateDidChange(_ session: WCSession) { Task { @MainActor in self.send(Store.shared.db) } }

    func session(_ session: WCSession, didReceiveUserInfo info: [String: Any] = [:]) {
        guard let data = info["record"] as? Data, let record = try? JSONDecoder().decode(WatchRecord.self, from: data) else { return }
        Task { @MainActor in
            let store = Store.shared, db = store.db
            // The watch can deliver the same record twice.
            guard record.amount > 0, db.transaction(record.id) == nil else { return }
            let account = db.account(record.accountID)
            var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: record.isIncome ? .income : .expense, amount: record.amount,
                                currency: account?.currency ?? db.settings.baseCurrency, date: record.date)
            t.id = record.id
            t.accountID = account?.id
            t.categoryID = db.category(record.categoryID)?.id
            store.change { $0.save(t) }
            store.flush()
        }
    }
}
