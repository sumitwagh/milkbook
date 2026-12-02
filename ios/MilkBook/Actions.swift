import Foundation
import SwiftData
import SwiftUI

/// Every change to delivery records goes through here.
@MainActor
enum Actions {
    static func fetch(_ key: String, _ ctx: ModelContext) -> DayEntry? {
        let k = key
        var fd = FetchDescriptor<DayEntry>(predicate: #Predicate { $0.key == k })
        fd.fetchLimit = 1
        return try? ctx.fetch(fd).first
    }

    static func snapshot(_ ymd: YMD, _ ctx: ModelContext) -> EntrySnap? {
        fetch(ymd.key, ctx).map { EntrySnap($0) }
    }

    static func set(_ ymd: YMD, _ e: EntrySnap, _ ctx: ModelContext) {
        if let existing = fetch(ymd.key, ctx) {
            existing.status = e.status
            existing.qty = e.qty
            existing.price = e.price
            existing.note = e.note
            existing.special = e.special
            existing.updatedAt = Date()
        } else {
            ctx.insert(DayEntry(key: ymd.key, status: e.status, qty: e.qty, price: e.price, note: e.note, special: e.special))
        }
        try? ctx.save()
        SyncService.shared.dayChanged(ymd.key)
    }

    static func remove(_ ymd: YMD, _ ctx: ModelContext) {
        if let e = fetch(ymd.key, ctx) {
            ctx.delete(e)
            try? ctx.save()
            SyncService.shared.dayChanged(ymd.key)
        }
    }

    static func restore(_ ymd: YMD, _ snap: EntrySnap?, _ ctx: ModelContext) {
        if let snap { set(ymd, snap, ctx) } else { remove(ymd, ctx) }
    }

    static func markMissed(_ ymd: YMD, _ ctx: ModelContext) {
        let note = fetch(ymd.key, ctx)?.note ?? ""
        set(ymd, EntrySnap(status: "n", qty: 0, price: 0, note: note, special: false), ctx)
    }

    static func markDelivered(_ ymd: YMD, _ ctx: ModelContext) {
        let s = SettingsStore.shared.data.rate(for: ymd)
        let e = fetch(ymd.key, ctx)
        let keep = e?.status == "d"
        set(ymd, EntrySnap(status: "d", qty: keep ? (e?.qty ?? s.qty) : s.qty, price: keep ? (e?.price ?? s.price) : s.price,
                           note: e?.note ?? "", special: keep ? (e?.special ?? false) : false), ctx)
    }

    /// Back to "automatic" (or "not updated"), keeping any note.
    static func clearStatus(_ ymd: YMD, _ ctx: ModelContext) {
        if let e = fetch(ymd.key, ctx), !e.note.isEmpty {
            set(ymd, EntrySnap(status: "", qty: 0, price: 0, note: e.note, special: false), ctx)
        } else {
            remove(ymd, ctx)
        }
    }

    static func haptic() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }
}

// MARK: - Toast with Undo

@MainActor
@Observable
final class Toaster {
    var message: String? = nil
    var undo: (() -> Void)? = nil
    private var token = 0

    func show(_ text: String, undo: (() -> Void)? = nil) {
        token += 1
        let mine = token
        withAnimation(.spring(duration: 0.3)) {
            message = text
            self.undo = undo
        }
        let wait: Double = undo == nil ? 2.5 : 5
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, self.token == mine else { return }
            self.hide()
        }
    }

    func hide() {
        withAnimation(.easeOut(duration: 0.2)) {
            message = nil
            undo = nil
        }
    }
}
