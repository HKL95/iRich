import IRichCore
import SwiftUI

/// "When the description says this, file it there." Used by imports, statements, receipts and quick entry.
struct CategoryRulesView: View {
    @Environment(Store.self) private var store
    @State private var editing: CategoryRule?

    var body: some View {
        let db = store.db
        let rules = (db.categoryRules ?? []).sorted { $0.text.localizedCaseInsensitiveCompare($1.text) == .orderedAscending }
        List { Group {
            Section {
                ForEach(rules) { rule in
                    Button { editing = rule } label: {
                        LabeledContent {
                            Text(db.category(rule.categoryID)?.name ?? "")
                        } label: {
                            Text(rule.text).foregroundStyle(Color.primary)
                        }
                    }
                }
                .onDelete { offsets in
                    let ids = Set(offsets.map { rules[$0].id })
                    store.change(undo: String(localized: "Rule deleted")) { $0.deleteRules(ids) }
                }
                Button("Add a rule", systemImage: "plus") {
                    if let first = db.topCategories(.expense).first { editing = CategoryRule(text: "", categoryID: first.id) }
                }
            } footer: {
                Text("A new record whose description contains the words goes in the category. Rules come before iRich's own guesses.")
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Category rules")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { CategoryRuleEditor(rule: $0, kind: store.db.category($0.categoryID)?.kind ?? .expense) }
    }
}

private struct CategoryRuleEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var rule: CategoryRule
    @State var kind: CategoryKind

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Description contains", text: $rule.text).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Picker("Type", selection: $kind) { Text("Expense").tag(CategoryKind.expense); Text("Income").tag(CategoryKind.income) }.pickerStyle(.segmented)
                    CategoryPicker(kind: kind, selection: category, none: "None")
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Rule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { $0.saveRule(rule) }
                        dismiss()
                    }
                    .disabled(rule.text.trimmingCharacters(in: .whitespaces).isEmpty || store.db.category(rule.categoryID)?.kind != kind)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var category: Binding<UUID?> {
        Binding(get: { store.db.category(rule.categoryID)?.kind == kind ? rule.categoryID : nil },
                set: { if let id = $0 { rule.categoryID = id } })
    }
}
