import AppIntents
import IRichCore
import SwiftUI

/// The Shortcuts page under More: ready-made templates added with one tap, recipes to build, and links to try.
struct ShortcutsHelp: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL

    /// A template worth having. The phrase is read the same way typed entry is, so it picks up your category names.
    private struct Preset: Identifiable {
        var name: String
        var phrase: String
        var icon: String
        var id: String { phrase }
    }

    private struct Recipe: Identifiable {
        var title: String
        var icon: String
        var steps: [String]
        var id: String { title }
    }

    private var presets: [Preset] {
        [Preset(name: String(localized: "Coffee"), phrase: "coffee 1", icon: "cup.and.saucer"),
         Preset(name: String(localized: "Lunch"), phrase: "lunch 1", icon: "fork.knife"),
         Preset(name: String(localized: "Taxi"), phrase: "taxi 1", icon: "car"),
         Preset(name: String(localized: "Groceries"), phrase: "grocery 1", icon: "cart"),
         Preset(name: String(localized: "Public transport"), phrase: "bus 1", icon: "bus"),
         Preset(name: String(localized: "Phone bill"), phrase: "phone bill 1", icon: "phone")]
    }

    private var recipes: [Recipe] {
        [Recipe(title: String(localized: "Evening summary"), icon: "moon.stars", steps: [String(localized: "Get Summary"), String(localized: "Show Notification")]),
         Recipe(title: String(localized: "Weekly backup"), icon: "externaldrive", steps: [String(localized: "Make File: Full backup"), String(localized: "Save File")]),
         Recipe(title: String(localized: "Monthly export by email"), icon: "envelope", steps: [String(localized: "Make File: Excel, last month"), String(localized: "Send Email")]),
         Recipe(title: String(localized: "Receipt from the screen"), icon: "camera.viewfinder", steps: [String(localized: "Take Screenshot"), String(localized: "Smart Record: Picture")]),
         Recipe(title: String(localized: "Arriving at work"), icon: "briefcase", steps: [String(localized: "iRich Controls: Switch ledger")]),
         Recipe(title: String(localized: "Warn me when spending runs ahead"), icon: "exclamationmark.triangle", steps: [String(localized: "Check Budget: Spending ahead of time"), String(localized: "If it is 1, Show Notification")]),
         Recipe(title: String(localized: "Payday savings"), icon: "star", steps: [String(localized: "Savings: Save the next step"), String(localized: "Show Notification")]),
         Recipe(title: String(localized: "Apple Pay by itself"), icon: "creditcard", steps: [String(localized: "Automation: Transaction"), String(localized: "Record Apple Pay Payment")])]
    }

    private var links: [(title: String, url: String)] {
        [(String(localized: "New record"), "irich://add"),
         (String(localized: "Smart entry"), "irich://smart"),
         (String(localized: "Statistics"), "irich://stats"),
         (String(localized: "Expense with details"), "irich://expense?amount=12.5&category=Taxi&account=Cash&remark=Airport")]
    }

    var body: some View {
        List { Group {
            Section {
                ShortcutsLink()
            } header: { Text("Ready to use") } footer: {
                Text("Every iRich action is in the Shortcuts app and works with Siri. Apple doesn't let an app add a shortcut there for you, but each template you add below shows up there as its own button.")
            }
            Section {
                ForEach(presets) { preset in
                    let added = store.db.templates.contains { $0.name == preset.name }
                    HStack {
                        Label(preset.name, systemImage: preset.icon)
                        Spacer()
                        Button(added ? "Added" : "Add") { add(preset) }.buttonStyle(.bordered).disabled(added)
                    }
                }
            } header: { Text("One-tap templates") } footer: {
                Text("They ask for the amount each time. Change the category or account any time under Templates.")
            }
            Section {
                ForEach(recipes) { recipe in
                    VStack(alignment: .leading, spacing: 8) {
                        Label(recipe.title, systemImage: recipe.icon).font(.headline)
                        ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                            HStack(spacing: 8) {
                                Text("\(index + 1)").font(.caption.bold()).frame(width: 20, height: 20).background(Circle().fill(Color.accentColor.opacity(0.2)))
                                Text(step).font(.subheadline)
                            }
                        }
                        Button("Start in Shortcuts") { if let url = URL(string: "shortcuts://create-shortcut") { openURL(url) } }.buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
            } header: { Text("Recipes") } footer: {
                Text("To run one by itself, make it under Automation in the Shortcuts app. For Apple Pay, set Amount, Merchant and Card from the Shortcut Input, and name your iRich account like the card in Wallet.")
            }
            Section {
                ForEach(links, id: \.url) { link in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(link.title)
                        Text(link.url).font(.footnote.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        HStack {
                            Button("Try it") { if let url = URL(string: link.url) { openURL(url) } }
                            Button("Copy") { UIPasteboard.general.string = link.url }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
            } header: { Text("Links") } footer: {
                Text("Links open the entry screen filled in, for you to check and save. You can also give currency, date (2026.01.31), time (18:30), payee, tag (one#two), discount, fee, book, claim=1 (to claim), noBudget=1 (exclude from budget) and noCount=1 (exclude from income/expense).")
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Shortcuts and links")
    }

    private func add(_ preset: Preset) {
        var record = SmartEntry.parse(preset.phrase, in: store.db)
            ?? Transaction(ledgerID: store.db.settings.defaultLedgerID, kind: .expense, amount: 0, currency: store.db.settings.baseCurrency, date: Date())
        record.amount = 0
        record.payee = ""
        record.note = ""
        store.change { db in
            var template = Template(name: preset.name, transaction: record)
            template.order = db.templates.count
            db.templates.append(template)
        }
        IRichShortcuts.updateAppShortcutParameters()
    }
}
