import Foundation
import IRichCore
import SwiftUI

// Live prices for the holdings of investment accounts. Only tickers go to Yahoo Finance, through the same saved answers the live cards use.

/// Reads the price of each ticker and keeps it in the database, where totals and net worth find it.
@MainActor enum HoldingPrices {
    static func refresh(_ tickers: [String]) async {
        guard !tickers.isEmpty else { return }
        await LiveCenter.shared.loadQuotes(tickers, .day)
        Store.shared.takeHoldingPrices(LiveCenter.shared.holdingPrices(tickers))
    }
}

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
}

/// Keeps the prices of every ticker held in an account that tracks them, about once a minute while the app is open.
struct HoldingPriceKeeper: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        let tickers = store.db.tickersToPrice
        content.task(id: tickers) {
            while !Task.isCancelled, !tickers.isEmpty {
                await HoldingPrices.refresh(tickers)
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
    @Environment(Store.self) private var store
    var account: Account

    var body: some View {
        let db = store.db, values = db.holdingValues(account.id)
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
            LabeledContent("Holdings at live prices") { MoneyText(db.liveHoldingsValue(account.id), account.currency) }
        } header: { Text("Holdings") } footer: {
            Text("Prices come from Yahoo Finance, and only each ticker is sent. Offline, the last price read is used. Net worth and totals include these values.")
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
            Text("Off unless you switch it on. When on, iRich reads each ticker's price and adds the value of the holdings to the balance in totals and net worth.")
        }
        if tracks {
            ListingFinder(holdings: $holdings)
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

/// Finds any listing by name or ticker, or adds one of the popular listings. One account can hold tickers in any currency; each price is converted into the account's currency.
struct ListingFinder: View {
    @Binding var holdings: [Holding]
    @State private var query = ""
    @State private var results: [SymbolMatch] = []

    var body: some View {
        Section {
            TextField("Search a company, fund or ticker", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { Task { await find() } }
            ForEach(results) { match in
                Button { add(match.symbol) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(match.symbol).font(.headline)
                        Text(match.name).font(.caption).foregroundStyle(.secondary)
                        if !match.place.isEmpty { Text(match.place).font(.caption2).foregroundStyle(.secondary) }
                    }
                }
            }
            DisclosureGroup("Popular listings") {
                ForEach(Listings.markets, id: \.self) { market in
                    DisclosureGroup(market) {
                        ForEach(Listings.listings(in: market)) { listing in
                            Button { add(listing.symbol) } label: {
                                LabeledContent(listing.name) { Text(listing.symbol).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
        } header: { Text("Find a listing") } footer: {
            Text("Any listing on Yahoo Finance works, such as D05.SI for DBS, 7203.T for Toyota or 1155.KL for Maybank. Tap one to add it to the holdings below.")
        }
    }

    private func find() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { results = []; return }
        results = (try? await LiveCenter.shared.search(text)) ?? []
    }

    private func add(_ symbol: String) {
        let clean = Holding.clean(symbol)
        guard !holdings.contains(where: { $0.symbol == clean }) else { return }
        holdings.append(Holding(symbol: clean, quantity: 0))
    }
}
