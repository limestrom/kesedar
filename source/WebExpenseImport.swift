import CryptoKit
import Foundation

/// A bounded merge for the explicitly requested two-month website migration.
enum WebExpenseImport {
    static let batchName = "kesedar-web-2026-11-12"
    static let inputName = "kesedar-web-import.json"
    static let receiptName = "kesedar-web-import-receipt.json"

    struct Batch: Decodable {
        var source: String
        var revision: Int
        var expectedCount: Int
        var expectedCents: Int64
        var rows: [Row]
    }

    struct Row: Codable {
        var id: String
        var date: String
        var title: String
        var amount: Int64
        var count: Int
        var note: String?
        var account: String
        var category: String
    }

    struct Month: Codable, Equatable {
        var count: Int
        var cents: Int64
    }

    struct Receipt: Codable {
        var revision: Int
        var received: Int
        var inserted: Int
        var matched: Int
        var checked: [String: Month]
    }

    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return c
    }()

    static func merge(_ data: Data, into original: NativeSnapshot) throws -> (NativeSnapshot, Receipt) {
        guard data.count <= 512_000 else { throw BackupError.format }
        let batch = try JSONDecoder().decode(Batch.self, from: data)
        guard batch.source == batchName, batch.revision >= 0,
              (1...5000).contains(batch.rows.count), batch.rows.count == batch.expectedCount,
              Set(batch.rows.map(\.id)).count == batch.rows.count,
              batch.rows.allSatisfy(valid), batch.rows.reduce(0, { $0 + $1.amount }) == batch.expectedCents
        else { throw BackupError.format }

        var next = original
        var byCategory: [String: UUID] = [:]
        for category in next.categories where byCategory[normalize(category.name)] == nil {
            byCategory[normalize(category.name)] = category.id
        }
        var known = Dictionary(uniqueKeysWithValues: original.entries.enumerated().map { ($0.element.id, $0.offset) })
        var claimed = Set<UUID>()
        let sourceIDs = Set(batch.rows.map { sourceID($0.id) })
        var included: [Entry] = []
        var inserted = 0
        for row in batch.rows {
            guard let day = parse(row.date), let card = card(row.account) else { throw BackupError.format }
            let stableID = sourceID(row.id)
            let note = row.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            let categoryKey = normalize(row.category)
            let categoryID: UUID
            if let id = byCategory[categoryKey] { categoryID = id }
            else {
                let new = LedgerCategory(name: row.category)
                next.categories.append(new)
                byCategory[categoryKey] = new.id
                categoryID = new.id
            }
            var item = Entry(id: stableID, title: row.title, cents: row.amount, date: day, income: false,
                card: card, categoryID: categoryID, installments: row.count > 1 ? row.count : nil)
            item.note = note?.isEmpty == false ? note : nil
            if let index = known[stableID] {
                // A previous import may have been deliberately edited. Don't overwrite it.
                claimed.insert(next.entries[index].id)
                included.append(next.entries[index])
            } else if let index = original.entries.indices.first(where: { i in
                let local = original.entries[i]
                return !sourceIDs.contains(local.id) && !claimed.contains(local.id) &&
                    local.isExpense && local.cents == row.amount &&
                    InstallmentSchedule.count(local) == row.count && local.card == card &&
                    calendar.isDate(local.date, inSameDayAs: day) && normalize(local.title) == normalize(row.title)
            }) {
                claimed.insert(next.entries[index].id)
                included.append(next.entries[index])
            } else {
                next.entries.append(item)
                known[stableID] = next.entries.count - 1
                included.append(item)
                inserted += 1
            }
        }
        try next.validate()
        let checked = ["2026-11": "2026-11-01", "2026-12": "2026-12-01"].mapValues { key in
            let rows = InstallmentSchedule.rows(included, in: parse(key)!, calendar: calendar)
            return Month(count: rows.count, cents: rows.reduce(0) { $0 + $1.cents })
        }
        return (next, Receipt(revision: batch.revision, received: batch.rows.count, inserted: inserted,
                              matched: batch.rows.count - inserted, checked: checked))
    }

    private static func valid(_ row: Row) -> Bool {
        !row.id.isEmpty && row.id.utf8.count < 256 &&
        (row.date.hasPrefix("2026-11-") || row.date.hasPrefix("2026-12-")) && parse(row.date) != nil &&
        !row.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && row.title.utf8.count <= 2048 &&
        !normalize(row.category).isEmpty && row.category.utf8.count <= 512 &&
        (row.note?.utf8.count ?? 0) <= 8192 && card(row.account) != nil &&
        (1...99_999_999_999).contains(row.amount) && (1...36).contains(row.count)
    }

    private static func normalize(_ value: String) -> String {
        let locale = Locale(identifier: "tr_TR")
        return value.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(with: locale).folding(options: [.diacriticInsensitive], locale: locale)
            .replacingOccurrences(of: "ı", with: "i")
    }

    private static func card(_ name: String) -> String? {
        switch normalize(name).replacingOccurrences(of: " ", with: "") {
        case "shop&fly": return "Shop&Fly"
        case "bonus": return "Bonus"
        case "wings": return "Wings"
        default: return nil
        }
    }

    private static func parse(_ iso: String) -> Date? {
        let chunks = iso.split(separator: "-")
        guard iso.utf8.count == 10, chunks.count == 3, let y = Int(chunks[0]), let m = Int(chunks[1]), let d = Int(chunks[2]),
              let date = calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)),
              calendar.component(.month, from: date) == m, calendar.component(.day, from: date) == d
        else { return nil }
        return date
    }

    private static func sourceID(_ id: String) -> UUID {
        var b = Array(SHA256.hash(data: Data(("kesedar-web-expense/" + id).utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50
        b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}
