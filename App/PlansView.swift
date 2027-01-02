import IRichCore
import SwiftUI

// MARK: Budgets

struct BudgetsView: View {
    @Environment(Store.self) private var store
    @State private var editing: Budget?

    var body: some View {
        let db = store.db, ledger = db.settings.defaultLedgerID
        let budgets = db.budgets.filter { $0.ledgerID == ledger }
        List { Group {
            if budgets.isEmpty { EmptyNote(title: "No budgets yet", icon: "gauge.with.needle", text: "Set a limit for everything or for one category, by week, month or year.") }
            if let overall = budgets.first(where: { $0.categoryID == nil && $0.period == .month }) ?? budgets.first(where: { $0.categoryID == nil }) {
                Section { BudgetOverview(budget: overall) }
            }
            ForEach([PeriodUnit.week, .month, .year], id: \.self) { unit in
                let rows = budgets.filter { $0.period == unit }.sorted { ($0.categoryID == nil ? 0 : 1) < ($1.categoryID == nil ? 0 : 1) }
                if !rows.isEmpty {
                    Section(unit == .week ? "Weekly" : unit == .month ? "Monthly" : "Yearly") {
                        ForEach(rows) { budget in
                            NavigationLink { BudgetDetail(id: budget.id) } label: { BudgetRow(budget: budget) }
                        }
                        .onDelete { offsets in
                            let ids = offsets.map { rows[$0].id }
                            store.change { $0.budgets.removeAll { ids.contains($0.id) } }
                        }
                    }
                }
            }
            let suggested = db.budgetSuggestions(ledgerID: ledger)
            if !suggested.isEmpty {
                Section {
                    ForEach(suggested) { item in
                        let category = db.category(item.categoryID)
                        HStack(spacing: 10) {
                            IconBadge(icon: category?.icon ?? "tray.full", color: category?.color ?? "blue", size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category?.name ?? String(localized: "All categories"))
                                MoneyText(item.amount, db.settings.baseCurrency).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Add") {
                                store.change { $0.budgets.append(Budget(ledgerID: ledger, categoryID: item.categoryID, period: .month, amount: item.amount, startDate: Date())) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                } header: { Text("Suggested from your spending") } footer: { Text("A monthly limit from what you usually spent in the last three months.") }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Budgets")
        .toolbar {
            Button("Add budget", systemImage: "plus") { editing = Budget(ledgerID: ledger, period: .month, amount: 0, startDate: Date()) }
        }
        .sheet(item: $editing) { BudgetEditor(budget: $0) }
    }
}

struct BudgetRow: View {
    @Environment(Store.self) private var store
    var budget: Budget
    var body: some View {
        let status = store.db.budgetStatus(budget), category = store.db.category(budget.categoryID), base = store.db.settings.baseCurrency
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                IconBadge(icon: category?.icon ?? "tray.full", color: category?.color ?? "blue", size: 30)
                Text(category == nil ? String(localized: "All categories") : store.db.categoryPath(budget.categoryID))
                Spacer()
                MoneyText(status.spent, base)
            }
            BudgetBar(status: status, currency: base)
            if let daily = status.perDay() {
                HStack(spacing: 4) { MoneyText(daily, base); Text("a day until \(status.interval.end.addingTimeInterval(-1).formatted(.dateTime.day().month()))") }.font(.caption).foregroundStyle(.secondary)
            }
            if status.isOverPace(), status.remaining > 0 {
                Label("Spending faster than the period is passing", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if status.carried != 0 {
                HStack(spacing: 4) { Text("Carried over from before"); MoneyText(status.carried, base, sign: true) }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

/// The limit for everything at a glance: a ring, what is left and where the period is heading.
struct BudgetOverview: View {
    @Environment(Store.self) private var store
    var budget: Budget

    var body: some View {
        let status = store.db.budgetStatus(budget), base = store.db.settings.baseCurrency
        let tint: Color = status.remaining < 0 ? .expense : status.isOverPace() ? .orange : .income
        HStack(spacing: 16) {
            ZStack {
                Circle().stroke(tint.opacity(0.18), lineWidth: 12)
                Circle().trim(from: 0, to: min(max(status.fraction, 0), 1)).stroke(tint, style: StrokeStyle(lineWidth: 12, lineCap: .round)).rotationEffect(.degrees(-90))
                // Where spending would be if it kept level with the days.
                Circle().trim(from: max(status.elapsed() - 0.006, 0), to: status.elapsed() + 0.006).stroke(Color.primary, lineWidth: 16).rotationEffect(.degrees(-90))
                Text(status.fraction.formatted(.percent.precision(.fractionLength(0)))).font(.system(.headline, design: .rounded))
            }
            .frame(width: 96, height: 96)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(status.fraction.formatted(.percent.precision(.fractionLength(0)))))
            VStack(alignment: .leading, spacing: 4) {
                Text(status.remaining < 0 ? "Over budget" : "Left to spend").font(.subheadline).foregroundStyle(.secondary)
                MoneyText(abs(status.remaining), base).font(.system(.title, design: .rounded).weight(.semibold))
                if let daily = status.perDay() { HStack(spacing: 4) { MoneyText(daily, base); Text("a day is safe") }.font(.caption).foregroundStyle(.secondary) }
                if let ending = status.projected() { HStack(spacing: 4) { Text("Heading for"); MoneyText(ending, base) }.font(.caption).foregroundStyle(ending > status.limit ? Color.expense : .secondary) }
            }
        }
        .padding(.vertical, 6)
    }
}

struct BudgetEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var budget: Budget

    var body: some View {
        NavigationStack {
            Form { Group {
                CategoryPicker(title: "Category", kind: .expense, selection: $budget.categoryID, none: "All categories")
                Picker("Period", selection: $budget.period) { Text("Week").tag(PeriodUnit.week); Text("Month").tag(PeriodUnit.month); Text("Year").tag(PeriodUnit.year) }
                AmountField(title: "Budget amount (\(store.db.settings.baseCurrency))", value: $budget.amount)
                Section {
                    Toggle("Carry over unused budget", isOn: $budget.carryForward)
                    if budget.carryForward { DatePicker("Start carrying over from", selection: $budget.startDate, displayedComponents: .date) }
                } footer: { Text("Unspent money is added to the next period. Overspending is taken off it.") }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.change { db in
                            // One budget per category and period keeps the figures unambiguous.
                            db.budgets.removeAll { $0.id == budget.id || ($0.ledgerID == budget.ledgerID && $0.categoryID == budget.categoryID && $0.period == budget.period) }
                            db.budgets.append(budget)
                        }
                        dismiss()
                    }
                    .disabled(budget.amount <= 0)
                }
            }
        }
    }
}

// MARK: Recurring

struct RecurringView: View {
    @Environment(Store.self) private var store
    @State private var editing: Recurring?
    @State private var adding: EntryRequest?

    var body: some View {
        let db = store.db, p = db.periods, habits = db.habits()
        List { Group {
            if db.recurring.isEmpty { EmptyNote(title: "Nothing repeats yet", icon: "repeat", text: "Add rent, salary, subscriptions or regular transfers, and iRich records them on time.") }
            Section { NavigationLink { UpcomingView() } label: { Label("Coming up", systemImage: "calendar.badge.clock") } }
            ForEach(db.recurring) { r in
                NavigationLink { RecurringDetail(id: r.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack { Text(r.name); Spacer(); MoneyText(r.template.net, r.template.currency) }
                        Text(status(r, db, p)).font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
            }
            .onMove { from, to in store.change { $0.recurring.move(fromOffsets: from, toOffset: to) } }
            .onDelete { offsets in store.change { $0.recurring.remove(atOffsets: offsets) } }
            if !habits.isEmpty {
                Section {
                    ForEach(habits) { habit in
                        let t = habit.transaction
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.payee.isEmpty ? db.category(t.categoryID)?.name ?? tr(t.kind.rawValue.capitalized) : t.payee)
                                Text(Recurring(name: "", template: t, unit: habit.unit, every: habit.every, startDate: t.date).repeats)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            MoneyText(t.net, t.currency)
                            Button("Add") {
                                store.change(undo: String(localized: "It will repeat")) { $0.repeatRecord(t, unit: habit.unit, every: habit.every) }
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Make \(t.payee) repeat")
                        }
                    }
                } header: { Text("Looks like it repeats") } footer: { Text("Found in your records. Add one and iRich records it from now on.") }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Recurring")
        .toolbar {
            EditButton()
            Button("Add", systemImage: "plus") {
                let s = db.settings
                var t = Transaction(ledgerID: s.defaultLedgerID, kind: .expense, amount: 0, currency: db.account(s.defaultAccountID)?.currency ?? s.baseCurrency, date: Date())
                t.accountID = s.defaultAccountID
                // The same keypad as any record, already set to repeat.
                adding = EntryRequest(transaction: t, isNew: true)
            }
        }
        .sheet(item: $editing) { RecurringEditor(rule: $0) }
        .sheet(item: $adding) { EntryView(request: $0, repeats: .monthly) }
    }

    private func status(_ r: Recurring, _ db: Database, _ p: Periods) -> String {
        if !db.canPost(r.template) { return String(localized: "Stopped: its ledger or account was deleted") }
        if r.paused { return String(localized: "Paused") }
        if r.isFinished(p) { return String(localized: "Finished") }
        return String(localized: "Next on \(r.date(at: r.nextIndex, p).formatted(date: .abbreviated, time: .omitted))")
    }
}

/// A row that opens the keypad screen to fill in what a plan should record.
struct TransactionField: View {
    @Environment(Store.self) private var store
    @Binding var t: Transaction
    /// Templates can leave the amount for later.
    var allowsZero = false
    @State private var editing: EntryRequest?
    var body: some View {
        Button { editing = EntryRequest(transaction: t, isNew: t.amount == 0) } label: {
            if t.amount == 0, !allowsZero || t.categoryID == nil && t.kind != .transfer { Text("Set the amount and category") } else { TransactionRow(t: t).foregroundStyle(Color.primary) }
        }
        .sheet(item: $editing) { request in EntryView(request: request, allowsZero: allowsZero) { t = $0 } }
    }
}

struct RecurringEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let original: Recurring
    @State private var r: Recurring
    @State private var ends = 0

    init(rule: Recurring) {
        original = rule
        _r = State(initialValue: rule)
        _ends = State(initialValue: rule.endDate != nil ? 1 : rule.maxCount != nil ? 2 : 0)
    }

    var body: some View {
        NavigationStack {
            Form { Group {
                Section { TextField("Name", text: $r.name); TransactionField(t: $r.template) }
                Section {
                    Stepper(r.repeats, value: $r.every, in: 1...99)
                    Picker("How often", selection: $r.unit) { ForEach(PeriodUnit.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) } }.pickerStyle(.segmented)
                    DatePicker("First time", selection: $r.startDate)
                    Picker("Ends", selection: $ends) { Text("Never").tag(0); Text("On a date").tag(1); Text("After a number of times").tag(2) }
                    if ends == 1 { DatePicker("Last day", selection: Binding(get: { r.endDate ?? Date() }, set: { r.endDate = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date) }
                    if ends == 2 { Stepper("\(r.maxCount ?? 12) times", value: Binding(get: { r.maxCount ?? 12 }, set: { r.maxCount = $0 }), in: 1...999) }
                } footer: { Text("Changes apply to future records only. If the first time is in the past, the missed ones are added.") }
                Toggle("Paused", isOn: $r.paused)
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Recurring")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(r.template.amount <= 0) }
            }
        }
    }

    private func save() {
        if r.name.trimmingCharacters(in: .whitespaces).isEmpty { r.name = store.db.category(r.template.categoryID)?.name ?? tr(r.template.kind.rawValue.capitalized) }
        r.endDate = ends == 1 ? r.endDate ?? Calendar.current.startOfDay(for: Date()) : nil
        r.maxCount = ends == 2 ? r.maxCount ?? 12 : nil
        let p = store.db.periods
        let exists = store.db.recurring.contains { $0.id == r.id }
        if exists, r.unit != original.unit || r.every != original.every || r.startDate != original.startDate {
            // Past occurrences are recorded already, so carry on from the first new date after today.
            r.nextIndex = 0
            if original.nextIndex > 0 { while r.date(at: r.nextIndex, p) <= Date() { r.nextIndex += 1 } }
        } else if exists, original.paused, !r.paused {
            // Nothing is owed for the time it was paused.
            while r.date(at: r.nextIndex, p) <= Date() { r.nextIndex += 1 }
        }
        store.change { db in
            if let i = db.recurring.firstIndex(where: { $0.id == r.id }) { db.recurring[i] = r } else { db.recurring.append(r) }
            db.postDue()
        }
        dismiss()
    }
}

// MARK: Installments

struct InstallmentsView: View {
    @Environment(Store.self) private var store
    @State private var editing: InstallmentPlan?
    @State private var deleting: InstallmentPlan?

    var body: some View {
        let db = store.db
        List { Group {
            if db.installments.isEmpty { EmptyNote(title: "No installment plans", icon: "square.stack.3d.up", text: "Split a big purchase into monthly bills, with or without interest.") }
            ForEach(db.installments) { plan in
                let done = min(max(plan.nextIndex, plan.postedPeriods), plan.periods)
                Button { editing = plan } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text(plan.name); Spacer(); MoneyText(plan.principal + plan.totalInterest, plan.currency) }
                        ProgressView(value: Double(done), total: Double(max(plan.periods, 1)))
                        Text("\(done) of \(plan.periods) billed").font(.caption).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions { Button("Delete", systemImage: "trash") { deleting = plan }.tint(.red) }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Installments")
        .toolbar {
            Button("Add", systemImage: "plus") {
                let s = db.settings
                var plan = InstallmentPlan(name: "", ledgerID: s.defaultLedgerID, currency: s.baseCurrency, principal: 0, periods: 12, firstDate: Calendar.current.startOfDay(for: Date()))
                plan.accountID = db.accounts.first { $0.type == .creditCard && !$0.archived }?.id
                editing = plan
            }
        }
        .sheet(item: $editing) { InstallmentEditor(plan: $0) }
        .confirmationDialog("Delete this plan?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { plan in
            Button("Delete plan, keep its bills", role: .destructive) { store.change { $0.removeInstallment(plan.id, keepBills: true) } }
            Button("Delete plan and its bills", role: .destructive) { store.change { $0.removeInstallment(plan.id, keepBills: false) } }
        }
    }
}

struct InstallmentEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var plan: InstallmentPlan

    var body: some View {
        let parts = plan.schedule(store.db.periods)
        NavigationStack {
            Form { Group {
                Section {
                    Picker("Type", selection: Binding(get: { plan.isCardBill == true }, set: { plan.isCardBill = $0 ? true : nil })) { Text("Something I bought").tag(false); Text("A card bill").tag(true) }.pickerStyle(.segmented)
                    TextField(plan.isCardBill == true ? "Name" : "What did you buy?", text: $plan.name)
                    AmountField(title: plan.isCardBill == true ? "Amount to spread" : "Price", value: $plan.principal)
                    AmountField(title: "Total interest", value: $plan.totalInterest)
                    CurrencyPicker(selection: $plan.currency)
                    Stepper("Number of months: \(plan.periods)", value: $plan.periods, in: 1...120)
                    DatePicker("First bill", selection: $plan.firstDate, displayedComponents: .date)
                } footer: { if plan.isCardBill == true { Text("The purchases on the bill are already recorded, so only the interest counts as new spending.") } }
                Section {
                    AccountPicker(title: "Account", selection: $plan.accountID)
                    CategoryPicker(title: plan.isCardBill == true ? "Interest category" : "Category", kind: .expense, selection: $plan.categoryID)
                    LedgerPicker(selection: $plan.ledgerID)
                }
                Section {
                    Stepper("Months already billed: \(plan.postedPeriods)", value: $plan.postedPeriods, in: 0...plan.periods)
                    if plan.postedPeriods > 0 { Toggle("Add those months to my records", isOn: $plan.recordPostedPeriods) }
                    Picker("Add to card balance", selection: $plan.debt) { Text("Month by month").tag(DebtRecognition.perPeriod); Text("Full price now").tag(DebtRecognition.upfront) }
                    Picker("Interest", selection: $plan.interest) { Text("Spread evenly").tag(InterestPosting.spread); Text("All in the first bill").tag(InterestPosting.firstPeriod) }
                    Picker("Extra cents go to", selection: $plan.rounding) { Text("First bill").tag(RoundingSlot.first); Text("Last bill").tag(RoundingSlot.last) }
                } footer: { Text("Saving replaces the bills already recorded for this plan.") }
                if plan.principal > 0 {
                    Section("Bills") {
                        ForEach(parts, id: \.index) { part in
                            LabeledContent("\(part.index + 1). \(part.date.formatted(date: .abbreviated, time: .omitted))") { MoneyText(part.total, plan.currency) }
                        }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Installments")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: plan.periods) { _, n in plan.postedPeriods = min(plan.postedPeriods, n) }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if plan.name.isEmpty { plan.name = String(localized: "Purchase") }
                        store.change { $0.saveInstallment(plan) }
                        dismiss()
                    }
                    .disabled(plan.principal <= 0 || plan.isCardBill == true && plan.accountID == nil)
                }
            }
        }
    }
}

// MARK: Templates

struct TemplatesView: View {
    @Environment(Store.self) private var store
    @State private var editing: Template?
    @State private var phrase = ""

    var body: some View {
        let list = store.db.templates.sorted { $0.order < $1.order }
        let preview = ShortcutAdvisor.draft(from: phrase, in: store.db)
        let suggestions = ShortcutAdvisor.suggestions(in: store.db, ledgerID: store.db.settings.defaultLedgerID)
        List { Group {
            Section {
                TextField("e.g. lunch 12 card", text: $phrase)
                    .textInputAutocapitalization(.never)
                if let preview {
                    TransactionRow(t: preview.transaction)
                    Button("Save as a template") { add(preview.name, preview.transaction) }
                } else if !phrase.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Add an amount, such as 12.50.").font(.footnote).foregroundStyle(.secondary)
                }
            } header: { Text("Describe a record") } footer: {
                Text("Type a short phrase with the amount, category or account. iRich reads it on this iPhone, with no account needed.")
            }
            if !suggestions.isEmpty {
                Section {
                    ForEach(suggestions) { s in
                        HStack {
                            VStack(alignment: .leading) {
                                Text(s.name).font(.headline)
                                Text("Recorded \(s.count) times in the last 6 months").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Add") { add(s.name, s.transaction) }.buttonStyle(.bordered)
                        }
                    }
                } header: { Text("Suggested from your records") } footer: {
                    Text("Repeated records in this ledger that have no template yet.")
                }
            }
            if list.isEmpty { EmptyNote(title: "No templates yet", icon: "bolt", text: "Save something you buy often, then record it with two taps from the Records screen.") }
            ForEach(list) { template in
                Button { editing = template } label: {
                    VStack(alignment: .leading) {
                        HStack { Text(template.name).font(.headline); Spacer(); if template.transaction.amount == 0 { Text("Any amount").font(.caption).foregroundStyle(.secondary) } }
                        TransactionRow(t: template.transaction)
                        if !store.db.canPost(template.transaction) { Label("Its account or ledger was deleted", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.red) }
                    }
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in let ids = offsets.map { list[$0].id }; store.change { $0.templates.removeAll { ids.contains($0.id) } } }
            .onMove { from, to in
                var moved = list
                moved.move(fromOffsets: from, toOffset: to)
                for i in moved.indices { moved[i].order = i }
                store.change { $0.templates = moved }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Templates")
        .toolbar {
            EditButton()
            Button("Add", systemImage: "plus") {
                let s = store.db.settings
                var t = Transaction(ledgerID: s.defaultLedgerID, kind: .expense, amount: 0, currency: s.baseCurrency, date: Date())
                t.accountID = s.defaultAccountID
                var template = Template(name: "", transaction: t)
                template.order = list.count
                editing = template
            }
        }
        .sheet(item: $editing) { TemplateEditor(template: $0) }
    }

    private func add(_ name: String, _ transaction: Transaction) {
        store.change { db in
            var template = Template(name: name, transaction: transaction)
            template.order = db.templates.count
            db.templates.append(template)
        }
        IRichShortcuts.updateAppShortcutParameters()
    }
}

struct TemplateEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var template: Template
    var body: some View {
        NavigationStack {
            // Binding has its own `transaction` property, so ours has to be spelled out.
            Form { Group {
                Section { TextField("Name", text: $template.name); TransactionField(t: $template[dynamicMember: \.transaction], allowsZero: true) }
                    footer: { Text("Leave the amount empty for something whose price changes. iRich then asks for it each time.") }
                if template.transaction.amount > 0 {
                    Toggle("Let me check it before it is saved", isOn: Binding(get: { template.asksFirst == true }, set: { template.asksFirst = $0 ? true : nil }))
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
                .navigationTitle("Template")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            store.change { db in
                                if let i = db.templates.firstIndex(where: { $0.id == template.id }) { db.templates[i] = template } else { db.templates.append(template) }
                            }
                            IRichShortcuts.updateAppShortcutParameters()
                            dismiss()
                        }
                        .disabled(template.name.isEmpty)
                    }
                }
        }
    }
}

// MARK: Savings

struct SavingsView: View {
    @Environment(Store.self) private var store
    @State private var editing: SavingGoal?

    var body: some View {
        List { Group {
            if store.db.savings.isEmpty { EmptyNote(title: "No savings goals yet", icon: "star", text: "Save a fixed amount, take the 52-week or 365-day challenge, or work towards a target.") }
            let open = store.db.savings.filter { $0.archived != true }, archived = store.db.savings.filter { $0.archived == true }
            if open.count > 1 { LabeledContent("Saved in all") { MoneyText(open.reduce(0) { $0 + store.db.toBase($1.saved, $1.currency) }, store.db.settings.baseCurrency) } }
            ForEach(open) { row($0) }
                .onDelete { offsets in let ids = offsets.map { open[$0].id }; store.change(undo: String(localized: "Goal deleted")) { $0.savings.removeAll { ids.contains($0.id) } } }
                .onMove { from, to in
                    var moved = open
                    moved.move(fromOffsets: from, toOffset: to)
                    store.change { $0.savings = moved + archived }
                }
            if !archived.isEmpty { Section("Archived") { ForEach(archived) { row($0) } } }
            Section("Start quickly") {
                ForEach(presets, id: \.name) { goal in
                    Button { editing = goal } label: { Label(goal.name, systemImage: goal.icon) }
                }
            }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Savings")
        .toolbar {
            Button("Add", systemImage: "plus") {
                editing = SavingGoal(name: "", currency: store.db.settings.baseCurrency, mode: .fixed, startDate: Calendar.current.startOfDay(for: Date()), amount: 0)
            }
        }
        .sheet(item: $editing) { SavingEditor(goal: $0) }
    }

    /// Ready-made goals, opened in the editor so every figure can be changed before saving.
    private var presets: [SavingGoal] {
        let db = store.db, today = Calendar.current.startOfDay(for: Date()), base = db.settings.baseCurrency
        func goal(_ name: String, _ icon: String, _ color: String, _ mode: SavingMode, _ amount: Decimal) -> SavingGoal {
            var goal = SavingGoal(name: name, currency: base, mode: mode, startDate: today, amount: amount)
            goal.icon = icon; goal.color = color
            return goal
        }
        let monthly = db.usualMonthlySpending(ledgerID: db.settings.defaultLedgerID)
        var emergency = goal(String(localized: "Emergency fund"), "cross.case", "red", .flexible, monthly > 0 ? (monthly * 6 / 100).rounded(0, .up) * 100 : 5000)
        emergency.endDate = Calendar.current.date(byAdding: .year, value: 1, to: today)
        var holiday = goal(String(localized: "Holiday"), "airplane", "cyan", .flexible, 2000)
        holiday.endDate = Calendar.current.date(byAdding: .month, value: 6, to: today)
        var challenge = goal(String(localized: "52-week challenge"), "calendar", "green", .weeks52, 1)
        challenge.increment = 1
        var daily = goal(String(localized: "365-day challenge"), "sun.max", "orange", .days365, Decimal(string: "0.1")!)
        daily.increment = Decimal(string: "0.1")!
        return [emergency, holiday, challenge, daily]
    }

    private func row(_ goal: SavingGoal) -> some View {
        NavigationLink { SavingDetail(id: goal.id) } label: {
            HStack(spacing: 12) {
                IconBadge(icon: goal.icon, color: goal.color)
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Text(goal.name); Spacer(); Text(goal.fraction.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary) }
                    ProgressView(value: goal.fraction).tint(.named(goal.color))
                    HStack(spacing: 4) { MoneyText(goal.saved, goal.currency); Text(verbatim: "/"); MoneyText(goal.target, goal.currency) }
                        .font(.caption).foregroundStyle(.secondary)
                    let pace = goal.pace(store.db.periods)
                    if goal.fraction >= 1 { Label("Reached", systemImage: "checkmark.seal.fill").font(.caption).foregroundStyle(Color.income) }
                    else if pace.behind > 0 { HStack(spacing: 4) { Text("Behind by"); MoneyText(pace.behind, goal.currency) }.font(.caption).foregroundStyle(.orange) }
                }
            }
        }
    }
}

struct SavingEditor: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var goal: SavingGoal

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("What are you saving for?", text: $goal.name)
                    Picker("Plan", selection: $goal.mode) { ForEach(SavingMode.allCases, id: \.self) { Text($0.title).tag($0) } }.disabled(!goal.deposits.isEmpty)
                    CurrencyPicker(selection: $goal.currency).disabled(!goal.deposits.isEmpty)
                    AmountField(title: goal.mode == .flexible ? "Target" : goal.mode == .fixed ? "Amount each time" : "First amount", value: $goal.amount)
                    if goal.mode == .weeks52 || goal.mode == .days365 { AmountField(title: "Increase each time by", value: $goal.increment) }
                    if goal.mode == .fixed {
                        Picker("How often", selection: $goal.unit) { ForEach(PeriodUnit.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) } }
                        Stepper("\(goal.steps) times", value: $goal.steps, in: 1...600)
                    }
                    DatePicker("Start", selection: $goal.startDate, displayedComponents: .date)
                    if goal.mode == .flexible {
                        DatePicker("Finish by", selection: Binding(get: { goal.endDate ?? Date().addingTimeInterval(180 * 86400) }, set: { goal.endDate = $0 }), in: goal.startDate..., displayedComponents: .date)
                    }
                    LabeledContent("Total", value: goal.target.money(goal.currency))
                }
                Section { AccountPicker(title: "Saved in account", selection: $goal.accountID) } footer: { Text("Choose an account to record a transfer into it with each deposit.") }
                Section { Toggle("Archived", isOn: Binding(get: { goal.archived == true }, set: { goal.archived = $0 ? true : nil })) }
                Section("Icon and colour") { ColorRow(selection: $goal.color); IconGrid(selection: $goal.icon, color: goal.color) }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Savings goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if goal.mode == .flexible, goal.endDate == nil { goal.endDate = Date().addingTimeInterval(180 * 86400) }
                        store.change { db in
                            if let i = db.savings.firstIndex(where: { $0.id == goal.id }) { db.savings[i] = goal } else { db.savings.append(goal) }
                        }
                        dismiss()
                    }
                    .disabled(goal.name.isEmpty || goal.amount <= 0)
                }
            }
        }
    }
}

struct SavingDetail: View {
    @Environment(Store.self) private var store
    var id: UUID
    @State private var from: UUID?
    @State private var free: Decimal = 0
    @State private var takesOut = false
    @State private var note = ""
    @State private var date = Date()
    @State private var editing: SavingGoal?

    var body: some View {
        if let goal = store.db.savings.first(where: { $0.id == id }) {
            let p = store.db.periods, planned = goal.planned
            List { Group {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        MoneyText(goal.saved, goal.currency).font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        ProgressView(value: goal.fraction).tint(.named(goal.color))
                        HStack(spacing: 4) { Text("Target"); MoneyText(goal.target, goal.currency) }.font(.caption).foregroundStyle(.secondary)
                    }
                    if let end = goal.endDate, goal.mode == .flexible { LabeledContent("Finish by", value: end.formatted(date: .abbreviated, time: .omitted)) }
                    let pace = goal.pace(p)
                    if pace.left > 0 {
                        LabeledContent("Still to save") { MoneyText(pace.left, goal.currency) }
                        if let monthly = pace.monthly { LabeledContent("Needed each month") { MoneyText(monthly, goal.currency) } }
                        if pace.behind > 0 { LabeledContent("Behind by") { MoneyText(pace.behind, goal.currency).foregroundStyle(.orange) } }
                        else if pace.due > 0 { Label("On track", systemImage: "checkmark.circle").foregroundStyle(Color.income) }
                    } else if goal.target > 0 {
                        Label("Reached", systemImage: "checkmark.seal.fill").foregroundStyle(Color.income)
                    }
                    if let step = pace.nextStep, planned.indices.contains(step) {
                        Button { store.change { $0.deposit(planned[step], to: id, step: step, from: from) } } label: {
                            HStack { Label("Save the next step", systemImage: "plus.circle.fill"); Spacer(); MoneyText(planned[step], goal.currency) }
                        }
                    }
                    if goal.accountID != nil { AccountPicker(title: takesOut ? "Move money to" : "Move money from", selection: $from, none: "Don't record a transfer") }
                }
                Section(takesOut ? "Take money out" : "Add any amount") {
                    Picker("Type", selection: $takesOut) { Text("Put in").tag(false); Text("Take out").tag(true) }.pickerStyle(.segmented)
                    AmountField(title: "Amount", value: $free)
                    HStack {
                        ForEach([10, 50, 100, 500], id: \.self) { value in
                            Button("+\(value)") { free += Decimal(value) }.buttonStyle(.bordered).frame(maxWidth: .infinity)
                        }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    TextField("Note", text: $note)
                    Button(takesOut ? "Take out" : "Add deposit") {
                        store.change { db in
                            if takesOut { db.withdraw(free, from: id, to: from, date: date, note: note) } else { db.deposit(free, to: id, step: nil, from: from, date: date, note: note) }
                        }
                        free = 0; note = ""; date = Date()
                    }
                    .disabled(free <= 0 || takesOut && free > goal.saved)
                }
                if !planned.isEmpty {
                    Section("Plan") {
                        ForEach(planned.indices, id: \.self) { step in
                            Button { toggle(goal, step, planned[step]) } label: {
                                HStack {
                                    Image(systemName: goal.isDone(step) ? "checkmark.circle.fill" : "circle").foregroundStyle(goal.isDone(step) ? Color.income : .secondary)
                                    Text("\(step + 1). \(goal.date(ofStep: step, p).formatted(date: .abbreviated, time: .omitted))")
                                    Spacer()
                                    MoneyText(planned[step], goal.currency)
                                }
                            }
                            .foregroundStyle(.primary)
                        }
                    }
                }
                let extra = goal.deposits.filter { $0.step == nil }.sorted { $0.date > $1.date }
                if !extra.isEmpty {
                    Section("Other deposits and withdrawals") {
                        ForEach(extra) { d in LabeledContent { MoneyText(d.amount, goal.currency, sign: true) } label: { Text(d.date.formatted(date: .abbreviated, time: .omitted)); if let note = d.note { Text(note) } } }
                            .onDelete { offsets in let ids = offsets.map { extra[$0].id }; store.change { db in ids.forEach { db.removeDeposit($0, from: id) } } }
                    }
                }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle(goal.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Edit") { editing = goal } }
            .sheet(item: $editing) { SavingEditor(goal: $0) }
        }
    }

    private func toggle(_ goal: SavingGoal, _ step: Int, _ amount: Decimal) {
        store.change { db in
            if let done = goal.deposits.first(where: { $0.step == step }) { db.removeDeposit(done.id, from: id) } else { db.deposit(amount, to: id, step: step, from: from) }
        }
    }
}

extension Recurring {
    /// How often it repeats, such as "Every 2 weeks".
    var repeats: LocalizedStringKey {
        switch unit {
        case .day: every == 1 ? "Every day" : "Every \(every) days"
        case .week: every == 1 ? "Every week" : "Every \(every) weeks"
        case .month: every == 1 ? "Every month" : "Every \(every) months"
        case .year: every == 1 ? "Every year" : "Every \(every) years"
        }
    }
}
