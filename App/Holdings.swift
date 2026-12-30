import Foundation
import IRichCore
import SwiftUI

// Live prices for the holdings of investment accounts. Only tickers go to Yahoo Finance, through the same saved answers the live cards use.

extension LiveCenter {
    /// The latest price read for each ticker. Saved answers are kept, so offline this is the last one read.
    func holdingPrices(_ symbols: [String]) -> [String: HoldingPrice] {
        var result: [String: HoldingPrice] = [:]
        for symbol in symbols {
            guard let latest = quote(symbol, .day) else { continue }
            // London lines are quoted in pence.
            if latest.currency == "GBp" { result[symbol] = HoldingPrice(price: Decimal(latest.price / 100), currency: "GBP") }
            else { result[symbol] = HoldingPrice(price: Decimal(latest.price), currency: latest.currency) }
        }
        return result
    }

    /// Changes an amount into another currency at the latest rate. nil when no rate is known yet.
    func convertHolding(_ amount: Decimal, _ from: String, _ to: String) -> Decimal? {
        if from == to { return amount }
        guard let found = rate(from, to, .day) else { return nil }
        return amount * Decimal(found.price)
    }

    /// Reads the price of each ticker, and the rates the prices need to reach the accounts' currencies.
    func refreshHoldings(_ tickers: [String], currencies: Set<String>) async {
        guard !tickers.isEmpty else { return }
        await loadQuotes(tickers, .day)
        let quoted = Set(holdingPrices(tickers).values.map(\.currency))
        for base in currencies.sorted() { await loadRates(quoted.subtracting([base]).sorted(), base, .day) }
    }
}

extension Account {
    /// The holdings at the latest prices, in this account's currency. A holding with no price yet counts for nothing.
    @MainActor func holdingsTotal() -> Decimal {
        guard tracksPrices else { return 0 }
        let live = LiveCenter.shared
        return holdingValues(live.holdingPrices(holdingList.map(\.symbol))) { live.convertHolding($0, $1, $2) }
            .reduce(0) { $0 + ($1.value ?? 0) }
    }
}

/// Keeps the prices of every ticker held in an account that tracks them, about once a minute while the app is open.
struct HoldingPriceKeeper: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        let accounts = store.db.accounts.filter { !$0.archived && $0.tracksPrices }
        let tickers = store.db.tickersToPrice
        let currencies = Set(accounts.map(\.currency))
        content.task(id: tickers + currencies.sorted()) {
            while !Task.isCancelled, !tickers.isEmpty {
                await LiveCenter.shared.refreshHoldings(tickers, currencies: currencies)
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}

extension View {
    func keepsHoldingPrices() -> some View { modifier(HoldingPriceKeeper()) }
}

/// The holdings of one account with their prices, shown on the account's page.
struct HoldingsSection: View {
    var account: Account

    var body: some View {
        let live = LiveCenter.shared
        let values = account.holdingValues(live.holdingPrices(account.holdingList.map(\.symbol))) { live.convertHolding($0, $1, $2) }
        Section {
            ForEach(values) { item in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(item.holding.symbol).font(.headline)
                        Spacer()
                        if let value = item.value { MoneyText(value, account.currency) } else { Text("No price yet").foregroundStyle(.secondary) }
                    }
                    HStack(spacing: 6) {
                        Text("\(item.holding.quantity.formatted()) units")
                        if let price = item.price { Text("· \(price.formatted(.number.precision(.fractionLength(2)))) each") }
                        Spacer()
                        if let gain = item.gain { MoneyText(gain, account.currency).foregroundStyle(gain < 0 ? Color.expense : Color.income) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            }
            LabeledContent("Holdings at live prices") { MoneyText(account.holdingsTotal(), account.currency) }
        } header: { Text("Holdings") } footer: {
            Text("Prices come from Yahoo Finance, and only each ticker is sent. Offline, the last price read is used.")
        }
    }
}

/// The switch and the list of tickers in the account editor.
struct HoldingsFields: View {
    @Binding var tracks: Bool
    @Binding var holdings: [Holding]
    var currency: String

    var body: some View {
        Section {
            Toggle("Track live prices", isOn: $tracks)
        } footer: {
            Text("Off unless you switch it on. When on, iRich reads each ticker's price and adds the value of the holdings to the balance.")
        }
        if tracks {
            Section {
                ForEach($holdings) { $holding in
                    VStack(alignment: .leading, spacing: 2) {
                        TextField("Ticker, such as VWRA.L or SPY", text: $holding.symbol)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        AmountField(title: "Units held", value: $holding.quantity)
                        OptionalAmountField(title: "Cost per unit (\(currency))", value: $holding.costPerUnit)
                    }
                }
                .onDelete { holdings.remove(atOffsets: $0) }
                Button("Add a ticker", systemImage: "plus") { holdings.append(Holding(symbol: "", quantity: 0)) }
            } header: { Text("Holdings") } footer: {
                Text("Units can be fractions. The cost per unit is optional and is used for the gain.")
            }
        }
    }
}
