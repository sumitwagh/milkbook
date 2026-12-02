import SwiftUI
import SwiftData

struct DayEditor: View {
    let ymd: YMD
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Environment(SettingsStore.self) private var store
    @Environment(Toaster.self) private var toaster

    @State private var status = ""
    @State private var qty: Double = 1
    @State private var priceText = ""
    @State private var special = false
    @State private var specialTouched = false
    @State private var note = ""
    @State private var exists = false
    @State private var loaded = false
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case price, note }

    private let quantities: [Double] = [0.5, 1, 1.5, 2, 2.5, 3]
    private let quickNotes = ["Milkman on leave", "I was out of town", "Extra milk received", "Late delivery", "Quality issue"]

    private var isFuture: Bool { ymd > YMD.today }
    private var price: Double? { Double(priceText.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Status", selection: $status) {
                        if !isFuture { Text("Delivered").tag("d") }
                        Text("Not delivered").tag("n")
                        Text(store.data.autoDeliver ? "Automatic" : "Not updated").tag("")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Status")
                } footer: {
                    if isFuture {
                        Text("Future dates can only be marked as not delivered, for example when you’ll be away.")
                    } else if status == "" && store.data.autoDeliver {
                        Text("Automatic: counted as delivered at your usual \(litres(store.data.rate(for: ymd).qty)) on delivery days.")
                    }
                }

                if status == "d" {
                    Section("Quantity") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quantities, id: \.self) { q in
                                    Button(litres(q)) { qty = q }
                                        .buttonStyle(ChipStyle(on: qty == q))
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        Stepper(value: $qty, in: 0.25...50, step: 0.25) {
                            Text(litres(qty)).font(.body.weight(.semibold)).monospacedDigit()
                        }
                    }
                    Section {
                        HStack {
                            Text("Price per litre")
                            Spacer()
                            Text(Money.symbol()).foregroundStyle(.secondary)
                            TextField("60", text: $priceText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .focused($focus, equals: .price)
                                .frame(maxWidth: 100)
                        }
                        Toggle("Special entry", isOn: Binding(get: { special }, set: { special = $0; specialTouched = true }))
                    } footer: {
                        if let p = price {
                            Text("Amount for the day: \(rupees(qty * p)). Special entries show in blue.")
                        }
                    }
                }

                Section("Note") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(quickNotes, id: \.self) { n in
                                Button(n) { applyQuickNote(n) }
                                    .buttonStyle(ChipStyle(on: note.contains(n)))
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    TextField("Optional note for this day", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                        .focused($focus, equals: .note)
                        .submitLabel(.done)
                        .onChange(of: note) {
                            // Return key in a multi-line field ends editing instead of adding a line.
                            if note.contains("\n") {
                                note = note.replacingOccurrences(of: "\n", with: "")
                                focus = nil
                            }
                        }
                }

                if let error {
                    Section { Text(error).foregroundStyle(Color.missRed) }
                }

                if exists {
                    Section {
                        Button(role: .destructive) { clearEntry() } label: {
                            Label(store.data.autoDeliver ? "Reset to automatic" : "Clear entry", systemImage: "arrow.uturn.backward")
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .keyboardDoneButton()
            .navigationTitle(ymd.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.fontWeight(.bold) }
            }
            .onAppear(perform: load)
            .onChange(of: qty) { autoSpecial() }
            .onChange(of: priceText) { autoSpecial() }
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let s = store.data
        let r = s.rate(for: ymd)
        if let e = Actions.fetch(ymd.key, ctx) {
            exists = true
            status = e.status
            note = e.note
            special = e.special
            specialTouched = e.special
            qty = e.status == "d" ? e.qty : r.qty
            priceText = fmt(e.status == "d" ? e.price : r.price)
        } else {
            status = (s.autoDeliver && !isFuture && r.schedule.contains(ymd.weekday0)) ? "d" : ""
            qty = r.qty
            priceText = fmt(r.price)
        }
        if isFuture && status == "d" { status = "" }
    }

    private func fmt(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never))
    }

    private func autoSpecial() {
        guard !specialTouched else { return }
        let s = store.data.rate(for: ymd)
        special = abs(qty - s.qty) > 0.001 || abs((price ?? s.price) - s.price) > 0.001
    }

    private func applyQuickNote(_ n: String) {
        focus = nil
        if note.contains(n) {
            note = note.replacingOccurrences(of: "; " + n, with: "").replacingOccurrences(of: n, with: "")
                .trimmingCharacters(in: CharacterSet(charactersIn: "; "))
        } else {
            note = note.isEmpty ? n : note + "; " + n
            if n.hasPrefix("Extra") && !isFuture {
                status = "d"
                if qty <= store.data.rate(for: ymd).qty { qty = store.data.rate(for: ymd).qty + 0.5 }
            }
            if n.contains("leave") || n.contains("out of town") { status = "n" }
        }
    }

    private func save() {
        focus = nil
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let before = Actions.snapshot(ymd, ctx)
        switch status {
        case "d":
            guard qty > 0, qty <= 50 else { error = "Enter a quantity between 0.25 and 50 litres."; return }
            guard let p = price, p >= 0 else { error = "Enter a valid price per litre."; return }
            Actions.set(ymd, EntrySnap(status: "d", qty: round2(qty), price: round2(p), note: trimmed, special: special), ctx)
        case "n":
            Actions.set(ymd, EntrySnap(status: "n", qty: 0, price: 0, note: trimmed, special: false), ctx)
        default:
            if trimmed.isEmpty {
                Actions.remove(ymd, ctx)
            } else {
                Actions.set(ymd, EntrySnap(status: "", qty: 0, price: 0, note: trimmed, special: false), ctx)
            }
        }
        Actions.haptic()
        let context = ctx, day = ymd
        toaster.show("Saved") { Actions.restore(day, before, context) }
        dismiss()
    }

    private func clearEntry() {
        let before = Actions.snapshot(ymd, ctx)
        Actions.remove(ymd, ctx)
        let context = ctx, day = ymd
        toaster.show("Entry cleared") { Actions.restore(day, before, context) }
        dismiss()
    }
}
