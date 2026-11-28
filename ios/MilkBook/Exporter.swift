import Foundation
import UIKit
import SwiftData
import SwiftUI

enum Exporter {
    private static func tempURL(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(name)
    }

    private static func csvField(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    private static func num(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US")))
    }

    /// CSV opens directly in Excel, Numbers and Google Sheets.
    static func csv(_ m: MonthStats, ledger: [MonthStats], settings s: SettingsData) -> URL? {
        var lines: [[String]] = []
        lines.append(["MilkBook report", m.ym.title])
        lines.append(["Milkman", s.name, s.phone])
        lines.append([])
        lines.append(["Date", "Day", "Status", "Litres", "Rate (Rs/L)", "Amount (Rs)", "Note"])
        for i in m.days where i.status != .future && i.status != .untracked {
            lines.append([i.ymd.key, i.ymd.date.formatted(.dateTime.weekday(.abbreviated)), i.status.label,
                          num(i.qty), num(i.price), num(i.cost), i.note])
        }
        lines.append(["Total", "", "", num(m.litres), "", num(m.cost), ""])
        lines.append([])
        lines.append(["Payment date", "Amount (Rs)", "Method", "Note"])
        for p in m.payments { lines.append([p.dateKey, num(p.amount), p.method, p.note]) }
        lines.append([])
        lines.append(["Opening balance", num(m.opening)])
        lines.append(["Milk cost", num(m.cost)])
        lines.append(["Payments", num(m.paid)])
        lines.append(["Closing balance", num(m.closing)])
        lines.append([])
        lines.append(["All months", "Delivered", "Missed", "Litres", "Cost", "Paid", "Balance"])
        for o in ledger {
            lines.append([o.ym.title, "\(o.delivered)", "\(o.missed)", num(o.litres), num(o.cost), num(o.paid), num(o.closing)])
        }
        let text = lines.map { $0.map(csvField).joined(separator: ",") }.joined(separator: "\n")
        let url = tempURL("MilkBook-\(m.ym.key).csv")
        do {
            try ("\u{FEFF}" + text).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch { return nil }
    }

    static func pdf(_ m: MonthStats, settings s: SettingsData) -> URL? {
        let W: CGFloat = 595, H: CGFloat = 842, margin: CGFloat = 40
        let url = tempURL("MilkBook-\(m.ym.key).pdf")
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: W, height: H))
        let brand = UIColor(Color.brand)
        let ink = UIColor(red: 0.08, green: 0.13, blue: 0.17, alpha: 1)
        let muted = UIColor.gray

        func draw(_ str: String, _ rect: CGRect, size: CGFloat = 10, bold: Bool = false, color: UIColor = ink, align: NSTextAlignment = .left) {
            let ps = NSMutableParagraphStyle()
            ps.alignment = align
            ps.lineBreakMode = .byTruncatingTail
            let attrs: [NSAttributedString.Key: Any] = [
                .font: bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size),
                .foregroundColor: color,
                .paragraphStyle: ps
            ]
            (str as NSString).draw(in: rect, withAttributes: attrs)
        }

        do {
            try renderer.writePDF(to: url) { ctx in
                ctx.beginPage()
                brand.setFill()
                UIRectFill(CGRect(x: 0, y: 0, width: W, height: 92))
                draw("Milk bill", CGRect(x: margin, y: 24, width: 300, height: 30), size: 22, bold: true, color: .white)
                let sub = [m.ym.title, s.name, s.phone].filter { !$0.isEmpty }.joined(separator: "  ·  ")
                draw(sub, CGRect(x: margin, y: 56, width: W - 2 * margin, height: 18), size: 11, color: .white)

                var y: CGFloat = 112
                let summary: [(String, String)] = [
                    ("Delivery days", "\(m.delivered)"),
                    ("Missed days", "\(m.missed)"),
                    ("Litres received", litres(m.litres)),
                    ("Opening balance", rupees(m.opening)),
                    ("Milk cost", rupees(m.cost)),
                    ("Payments", rupees(m.paid)),
                    (m.closing < 0 ? "Advance" : "Outstanding balance", rupees(abs(m.closing)))
                ]
                for (i, item) in summary.enumerated() {
                    let last = i == summary.count - 1
                    draw(item.0, CGRect(x: margin, y: y, width: 200, height: 16), size: last ? 12 : 11, bold: last, color: last ? ink : muted)
                    draw(item.1, CGRect(x: margin + 200, y: y, width: 120, height: 16), size: last ? 12 : 11, bold: true, align: .right)
                    y += last ? 20 : 17
                }
                y += 14

                let cols: [(String, CGFloat, NSTextAlignment)] = [
                    ("Date", 80, .left), ("Status", 100, .left), ("Litres", 55, .right),
                    ("Rate", 60, .right), ("Amount", 70, .right), ("Note", 150, .left)
                ]
                func header() {
                    brand.withAlphaComponent(0.1).setFill()
                    UIRectFill(CGRect(x: margin, y: y, width: W - 2 * margin, height: 20))
                    var x = margin + 6
                    for c in cols {
                        draw(c.0, CGRect(x: x, y: y + 4, width: c.1 - 8, height: 14), size: 9, bold: true, color: brand, align: c.2)
                        x += c.1
                    }
                    y += 24
                }
                header()
                for i in m.days where i.status != .future && i.status != .untracked {
                    if y > H - 70 {
                        ctx.beginPage()
                        y = margin
                        header()
                    }
                    let vals = [
                        i.ymd.date.formatted(.dateTime.day().month(.abbreviated).weekday(.abbreviated)),
                        i.status.label,
                        i.qty > 0 ? litres(i.qty) : "-",
                        i.price > 0 ? rupees(i.price) : "-",
                        i.cost > 0 ? rupees(i.cost) : "-",
                        i.note
                    ]
                    var x = margin + 6
                    for (c, v) in zip(cols, vals) {
                        let color: UIColor = c.0 == "Status" && i.status == .missed ? UIColor(Color.missRed) : ink
                        draw(v, CGRect(x: x, y: y, width: c.1 - 8, height: 13), size: 9, color: color, align: c.2)
                        x += c.1
                    }
                    y += 15
                }
                y += 4
                UIColor.lightGray.setFill()
                UIRectFill(CGRect(x: margin, y: y, width: W - 2 * margin, height: 0.5))
                y += 6
                draw("Total", CGRect(x: margin + 6, y: y, width: 100, height: 14), size: 10, bold: true)
                draw(litres(m.litres), CGRect(x: margin + 186, y: y, width: 47, height: 14), size: 10, bold: true, align: .right)
                draw(rupees(m.cost), CGRect(x: margin + 301, y: y, width: 62, height: 14), size: 10, bold: true, align: .right)
                y += 28

                if !m.payments.isEmpty {
                    if y > H - 120 { ctx.beginPage(); y = margin }
                    draw("Payments", CGRect(x: margin, y: y, width: 200, height: 16), size: 12, bold: true)
                    y += 20
                    for p in m.payments {
                        if y > H - 60 { ctx.beginPage(); y = margin }
                        draw(dateText(p.dateKey), CGRect(x: margin, y: y, width: 120, height: 14), size: 10)
                        draw(p.method, CGRect(x: margin + 120, y: y, width: 100, height: 14), size: 10, color: muted)
                        draw(rupees(p.amount), CGRect(x: margin + 220, y: y, width: 100, height: 14), size: 10, bold: true, align: .right)
                        y += 16
                    }
                }
                draw("Generated by MilkBook on \(Date().formatted(date: .abbreviated, time: .omitted))",
                     CGRect(x: margin, y: H - 30, width: 300, height: 12), size: 8, color: muted)
            }
            return url
        } catch {
            return nil
        }
    }
}

// MARK: - Backup (same format as the MilkBook web app, so files move both ways)

struct BackupFile: Codable {
    var app: String
    var v: Int
    var settings: WebSettings
    var months: [String: [String: WebDay]]
    var payments: [WebPayment]
}

struct WebSettings: Codable {
    var name: String?
    var phone: String?
    var price: Double?
    var qty: Double?
    var schedule: [Int]?
    var autoDeliver: Bool?
    var startDate: String?
    var dueDay: Int?
    var v: Int?
}

struct WebDay: Codable {
    var s: String?
    var q: Double?
    var p: Double?
    var note: String?
    var adj: Bool?
}

struct WebPayment: Codable {
    var id: String?
    var amount: Double?
    var date: String?
    var method: String?
    var note: String?
}

@MainActor
enum Backup {
    static func export(_ ctx: ModelContext, settings s: SettingsData) -> URL? {
        let days = (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? []
        let pays = (try? ctx.fetch(FetchDescriptor<Payment>())) ?? []
        var months: [String: [String: WebDay]] = [:]
        for e in days {
            guard let d = YMD(key: e.key) else { continue }
            let mk = String(format: "m-%04d-%02d", d.y, d.m)
            months[mk, default: [:]]["\(d.d)"] = WebDay(s: e.status, q: e.qty, p: e.price, note: e.note, adj: e.special)
        }
        let file = BackupFile(
            app: "MilkBook", v: 1,
            settings: WebSettings(name: s.name, phone: s.phone, price: s.price, qty: s.qty, schedule: s.schedule,
                                  autoDeliver: s.autoDeliver, startDate: s.startKey, dueDay: s.dueDay, v: 2),
            months: months,
            payments: pays.map { WebPayment(id: $0.uid, amount: $0.amount, date: $0.dateKey, method: $0.method, note: $0.note) }
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(file) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MilkBook-backup-\(YMD.today.key).json")
        do { try data.write(to: url); return url } catch { return nil }
    }

    static func read(_ url: URL) throws -> BackupFile {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let file = try JSONDecoder().decode(BackupFile.self, from: data)
        guard file.app == "MilkBook" else { throw CocoaError(.fileReadCorruptFile) }
        return file
    }

    static func eraseAll(_ ctx: ModelContext) {
        let sync = SyncService.shared
        for e in (try? ctx.fetch(FetchDescriptor<DayEntry>())) ?? [] { sync.dayChanged(e.key); ctx.delete(e) }
        for p in (try? ctx.fetch(FetchDescriptor<Payment>())) ?? [] { sync.paymentChanged(p.uid); ctx.delete(p) }
        try? ctx.save()
    }

    static func restore(_ file: BackupFile, _ ctx: ModelContext, store: SettingsStore) {
        eraseAll(ctx)
        for (mk, days) in file.months {
            let parts = mk.split(separator: "-")
            guard parts.count == 3, let y = Int(parts[1]), let m = Int(parts[2]) else { continue }
            for (dk, d) in days {
                guard let dd = Int(dk), (1...31).contains(dd) else { continue }
                let key = YMD(y: y, m: m, d: dd).key
                ctx.insert(DayEntry(key: key, status: d.s ?? "", qty: d.q ?? 0, price: d.p ?? 0,
                                    note: d.note ?? "", special: d.adj ?? false))
                SyncService.shared.dayChanged(key)
            }
        }
        for p in file.payments {
            guard let a = p.amount, let dk = p.date, YMD(key: dk) != nil else { continue }
            let pid = p.id ?? UUID().uuidString
            ctx.insert(Payment(uid: pid, dateKey: dk, amount: a, method: p.method ?? "Cash", note: p.note ?? ""))
            SyncService.shared.paymentChanged(pid)
        }
        try? ctx.save()

        var s = store.data
        let w = file.settings
        s.name = w.name ?? s.name
        s.phone = w.phone ?? s.phone
        s.price = w.price ?? s.price
        s.qty = w.qty ?? s.qty
        s.schedule = w.schedule ?? s.schedule
        s.autoDeliver = (w.v ?? 0) >= 2 ? (w.autoDeliver ?? true) : true
        s.startKey = w.startDate ?? s.startKey
        s.dueDay = w.dueDay ?? s.dueDay
        store.data = s
        store.save()
    }
}
