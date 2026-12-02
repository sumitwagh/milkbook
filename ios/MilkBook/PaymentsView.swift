import SwiftUI
import SwiftData

let paymentMethods = ["Cash", "UPI", "Bank Transfer"]

struct PaymentsView: View {
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster
    @Environment(\.modelContext) private var ctx
    @Query private var entries: [DayEntry]
    @Query(sort: \Payment.dateKey, order: .reverse) private var payments: [Payment]
    @State private var adding = false
    @State private var editingPayment: Payment?

    var body: some View {
        let book = Book(entries: entries, payments: payments, settings: store.data)
        let ledger = book.ledger()
        let balance = ledger.last?.closing ?? 0
        let billed = round2(ledger.reduce(0) { $0 + $1.cost })
        let paid = round2(payments.reduce(0) { $0 + $1.amount })

        NavigationStack {
            List {
                Section {
                    LabeledContent("Total billed", value: rupees(billed))
                    LabeledContent("Total paid", value: rupees(paid))
                    HStack {
                        Text(balance < -0.004 ? "Advance" : "Outstanding").fontWeight(.semibold)
                        Spacer()
                        BalancePill(balance: balance)
                    }
                    Button {
                        adding = true
                    } label: {
                        Label("Record payment", systemImage: "plus.circle.fill").fontWeight(.semibold)
                    }
                } footer: {
                    Text("Partial payments and advance payments are both fine — the balance carries over month to month.")
                }

                Section("Payment history") {
                    if payments.isEmpty {
                        EmptyState(title: "No payments yet",
                                   message: "When you pay \(store.data.name.isEmpty ? "the milkman" : store.data.name), record it here.",
                                   icon: Money.sfSymbol)
                    } else {
                        ForEach(payments) { p in
                            Button { editingPayment = p } label: { paymentRow(p) }
                                .buttonStyle(.plain)
                                .swipeActions {
                                    Button(role: .destructive) { delete(p) } label: { Label("Delete", systemImage: "trash") }
                                }
                        }
                    }
                }

                Section("Monthly balance") {
                    ForEach(Array(ledger.reversed())) { m in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.ym.title).font(.subheadline.weight(.semibold))
                                Text("Bill \(rupees(m.cost)) · Paid \(rupees(m.paid))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            BalancePill(balance: m.closing)
                        }
                    }
                }
            }
            .listSectionSpacing(.compact)
            .refreshable { await SyncService.shared.sync(full: true) }
            .navigationTitle("Payments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { adding = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $adding) { PaymentEditor(payment: nil, suggested: max(0, balance)) }
            .sheet(item: $editingPayment) { p in PaymentEditor(payment: p, suggested: 0) }
        }
    }

    private func paymentRow(_ p: Payment) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(p.method))
                .font(.subheadline)
                .foregroundStyle(Color.okGreen)
                .frame(width: 32, height: 32)
                .background(Color.okGreen.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(rupees(p.amount)).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(([dateText(p.dateKey), p.method] + (p.note.isEmpty ? [] : [p.note])).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }

    private func icon(_ method: String) -> String {
        switch method {
        case "UPI": return "qrcode"
        case "Bank Transfer": return "building.columns"
        default: return "banknote"
        }
    }

    private func delete(_ p: Payment) {
        let copy = (p.uid, p.dateKey, p.amount, p.method, p.note)
        ctx.delete(p)
        try? ctx.save()
        SyncService.shared.paymentChanged(copy.0)
        let context = ctx
        toaster.show("Payment deleted") {
            context.insert(Payment(uid: copy.0, dateKey: copy.1, amount: copy.2, method: copy.3, note: copy.4))
            try? context.save()
            SyncService.shared.paymentChanged(copy.0)
        }
    }
}

func dateText(_ key: String) -> String {
    guard let d = YMD(key: key) else { return key }
    return d.date.formatted(.dateTime.day().month(.abbreviated).year())
}

struct PaymentEditor: View {
    let payment: Payment?
    var suggested: Double = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(Toaster.self) private var toaster
    @State private var amountText = ""
    @State private var date = Date()
    @State private var method = "Cash"
    @State private var note = ""
    @State private var error: String?
    @State private var loaded = false
    @FocusState private var amountFocused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text(Money.symbol()).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .font(.title3.weight(.semibold))
                            .focused($amountFocused)
                    }
                    if payment == nil && suggested > 0.004 {
                        HStack(spacing: 8) {
                            Button("Full balance \(rupees(suggested))") { amountText = plain(suggested) }
                                .buttonStyle(ChipStyle())
                            if suggested > 200 {
                                Button("Half") { amountText = plain((suggested / 2).rounded()) }
                                    .buttonStyle(ChipStyle())
                            }
                        }
                    }
                } header: {
                    Text("Amount")
                } footer: {
                    Text("Paying less is a partial payment; paying more is kept as advance.")
                }
                Section {
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                    Picker("Method", selection: $method) {
                        ForEach(paymentMethods, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    TextField("Note (optional), e.g. UPI ref", text: $note)
                        .submitLabel(.done)
                        .onSubmit { hideKeyboard() }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Color.missRed) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle(payment == nil ? "Record payment" : "Edit payment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(payment == nil ? "Add" : "Save") { save() }.fontWeight(.bold)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let p = payment {
                    amountText = plain(p.amount)
                    date = YMD(key: p.dateKey)?.date ?? Date()
                    method = p.method
                    note = p.note
                } else {
                    amountFocused = true
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func plain(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private func save() {
        hideKeyboard()
        let cleaned = amountText.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        guard let a = Double(cleaned), a > 0, a < 10_000_000 else {
            error = "Enter an amount greater than zero."
            amountFocused = true
            return
        }
        let key = YMD(date: date).key
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if let p = payment {
            p.amount = round2(a); p.dateKey = key; p.method = method; p.note = trimmed
            try? ctx.save()
            SyncService.shared.paymentChanged(p.uid)
            toaster.show("Payment updated")
        } else {
            let p = Payment(dateKey: key, amount: round2(a), method: method, note: trimmed)
            ctx.insert(p)
            try? ctx.save()
            let id = p.uid
            SyncService.shared.paymentChanged(id)
            let context = ctx
            toaster.show("Payment of \(rupees(a)) recorded") {
                context.delete(p)
                try? context.save()
                SyncService.shared.paymentChanged(id)
            }
        }
        Actions.haptic()
        dismiss()
    }
}
