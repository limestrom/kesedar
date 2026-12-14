import Foundation
import SwiftUI

enum InstallmentSchedule {
    static func civilDay(_ date: Date, calendar: Calendar) -> Int {
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let parts = civil.dateComponents([.year, .month, .day], from: date)
        return (parts.year ?? 0) * 10_000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
    }

    static func originDate(_ entry: Entry, calendar: Calendar) -> Date {
        guard entry.isExpense, (entry.installments ?? 1) > 1,
              let day = entry.installmentOriginDay, (19_000_101...21_001_231).contains(day)
        else { return entry.date }
        if civilDay(entry.date, calendar: calendar) == day { return entry.date }
        var civil = Calendar(identifier: .gregorian)
        civil.timeZone = calendar.timeZone
        let parts = DateComponents(year: day / 10_000, month: day / 100 % 100, day: day % 100)
        guard let projected = civil.date(from: parts), civilDay(projected, calendar: calendar) == day else {
            return entry.date
        }
        return projected
    }

    static func count(_ entry: Entry) -> Int {
        guard entry.isExpense else { return 1 }
        // Legacy plans can request more installments than there are minor
        // units. Keep the original total without producing zero postings.
        return min(Int(min(36, max(1, entry.cents))), max(1, entry.installments ?? 1))
    }

    /// Month rows already contain the posted portion, not the original total.
    /// Their plan metadata has already been normalized at projection time.
    static func isPostingFromPlan(_ row: Entry) -> Bool {
        row.isExpense && (row.installments ?? 1) > 1
    }

    static func index(_ entry: Entry, in month: Date, calendar: Calendar = .current) -> Int? {
        guard let start = calendar.dateInterval(of: .month, for: originDate(entry, calendar: calendar))?.start,
              let target = calendar.dateInterval(of: .month, for: month)?.start,
              let offset = calendar.dateComponents([.month], from: start, to: target).month,
              (0..<count(entry)).contains(offset) else { return nil }
        return offset
    }

    static func amount(_ entry: Entry, index: Int) -> Int64 {
        let parts = Int64(count(entry))
        return entry.cents / parts + (Int64(index) < entry.cents % parts ? 1 : 0)
    }

    static func postingDate(_ entry: Entry, index: Int, calendar: Calendar = .current) -> Date? {
        guard (0..<count(entry)).contains(index) else { return nil }
        guard index > 0 else { return originDate(entry, calendar: calendar) }
        guard let start = calendar.dateInterval(of: .month, for: originDate(entry, calendar: calendar))?.start,
              let month = calendar.date(byAdding: .month, value: index, to: start) else { return nil }
        return projectedDate(for: entry, in: month,
                             monthDays: calendar.range(of: .day, in: .month, for: month), calendar: calendar)
    }

    private static func projectedDate(for entry: Entry, in month: Date, monthDays: Range<Int>?,
                                      calendar: Calendar) -> Date? {
        guard let monthDays else { return nil }
        let day = min(monthDays.count, calendar.component(.day, from: originDate(entry, calendar: calendar)))
        return calendar.date(byAdding: .day, value: day - 1, to: month)
    }

    /// Outstanding from an accounting-period boundary, not its calendar month's first day.
    static func amountRemaining(_ entry: Entry, from boundary: Date, calendar: Calendar = .current) -> Int64 {
        let count = count(entry)
        guard count > 1,
              let initial = calendar.dateInterval(of: .month, for: originDate(entry, calendar: calendar))?.start,
              let target = calendar.dateInterval(of: .month, for: boundary)?.start,
              let monthOffset = calendar.dateComponents([.month], from: initial, to: target).month else { return 0 }
        var index = max(0, monthOffset)
        guard index < count, let date = postingDate(entry, index: index, calendar: calendar) else { return 0 }
        if date < boundary { index += 1 }
        let parts = Int64(count), remaining = Int64(count - index)
        return remaining * (entry.cents / parts) + max(0, entry.cents % parts - Int64(index))
    }

    static func rows(_ entries: [Entry], in month: Date, calendar: Calendar = .current) -> [Entry] {
        guard let period = calendar.dateInterval(of: .month, for: month) else { return [] }
        let days = calendar.range(of: .day, in: .month, for: period.start)
        return entries.compactMap { entry in
            // Most entries are one-off; only older multi-part purchases need calendar arithmetic.
            let origin = originDate(entry, calendar: calendar)
            if origin >= period.start && origin < period.end {
                guard entry.isExpense else { return entry }
                let parts = count(entry)
                guard entry.installments != nil || parts > 1 else { return entry }
                var row = entry
                row.date = origin
                row.installments = parts > 1 ? parts : nil
                row.cents = amount(entry, index: 0)
                return row
            }
            guard origin < period.start, count(entry) > 1,
                  let i = index(entry, in: period.start, calendar: calendar),
                  let date = projectedDate(for: entry, in: period.start, monthDays: days, calendar: calendar)
            else { return nil }
            var row = entry
            row.date = date
            row.installments = count(entry)
            row.cents = amount(entry, index: i)
            return row
        }
    }
}

struct InstallmentPlanRows: View {
    let entries: [Entry]
    let month: Date
    let periodDay: Int
    let skin: MobileSkin
    let showMoney: (Int64) -> String
    let onEdit: (Entry) -> Void

    private struct Posting: Identifiable {
        struct ID: Hashable { let entry: UUID; let index: Int }
        let entry: Entry
        let date: Date
        let index: Int
        var id: ID { .init(entry: entry.id, index: index) }
    }

    private var active: [Posting] {
        let cal = Calendar.current
        let plans = entries.filter { InstallmentSchedule.count($0) > 1 }
        let originals = Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return FinancePeriod.rows(plans, in: month, day: periodDay, calendar: cal).compactMap { row in
            guard let entry = originals[row.id],
                  let index = InstallmentSchedule.index(entry, in: row.date, calendar: cal) else { return nil }
            return Posting(entry: entry, date: row.date, index: index)
        }.sorted { $0.date == $1.date ? $0.entry.id.uuidString < $1.entry.id.uuidString : $0.date < $1.date }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Taksitler").font(KesedarHeading.font(.title3)).accessibilityAddTraits(.isHeader)
            if active.isEmpty {
                Text("Bu ay aktif taksit yok.").font(KesedarTypography.body(.footnote))
                    .foregroundStyle(skin.soft).padding(.vertical, 8)
            }
            ForEach(active) { posting in
                let entry = posting.entry
                let index = posting.index
                if posting.id != active.first?.id { Divider() }
                Button { onEdit(entry) } label: {
                    HStack(spacing: 12) {
                        KesedarV2SettingsIcon.calendar
                            .stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(skin.accent).frame(width: 22, height: 22).frame(width: 40, height: 40)
                            .background(skin.accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(entry.title).font(KesedarTypography.body(.subheadline, weight: .bold))
                            Text(L10n.interpolate("{0} taksit kaldı", [String(InstallmentSchedule.count(entry) - index)]))
                                .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(showMoney(InstallmentSchedule.amount(entry, index: index))).font(KesedarTypography.body(.subheadline, weight: .bold))
                            Text("Aylık").font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                        }.monospacedDigit()
                    }.frame(minHeight: 52).contentShape(Rectangle())
                }.buttonStyle(KesedarPress(scale: 0.98)).accessibilityHint("Taksit planını düzenler")
            }
        }.foregroundStyle(skin.ink)
            .modifier(KesedarReferencePanel(skin: skin, padding: 18))
            .accessibilityIdentifier("native-active-installments")
    }
}

struct InstallmentForecastRows: View {
    let entries: [Entry]
    let month: Date
    let periodDay: Int
    let skin: MobileSkin
    let showMoney: (Int64) -> String

    private var forecast: [(date: Date, cents: Int64)] {
        let calendar = Calendar.current
        let plans = entries.filter { InstallmentSchedule.count($0) > 1 }
        return (1...6).map { offset in
            let date = FinancePeriod.move(month, by: offset, day: periodDay, calendar: calendar)
            let cents = FinancePeriod.rows(plans, in: date, day: periodDay, calendar: calendar).reduce(0) { $0 + $1.cents }
            return (date, cents)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Gelecek 6 ayın tutarları").font(KesedarHeading.font(.title3))
                .accessibilityAddTraits(.isHeader)
            ForEach(forecast, id: \.date) { period in
                LabeledContent {
                    Text(showMoney(period.cents)).font(KesedarNumberFont.font(weight: .medium))
                } label: {
                    Text(period.date.formatted(.dateTime.month(.wide).year().locale(L10n.formattingLocale(for: L10n.currentSelection))).capitalized)
                }.font(KesedarTypography.body(.subheadline))
                    .padding(.vertical, 5)
            }
        }
        .foregroundStyle(skin.ink)
        .padding(16)
        .background(skin.paper, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityIdentifier("native-installment-forecast")
    }
}
