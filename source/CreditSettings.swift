import Foundation
import SwiftUI

struct NativeCardTerms: Codable, Equatable {
    var limit: Int64?
    var cutoffDay: Int?
    var dueDay: Int?
    // Closing total debt on this date, including unpaid future installments.
    // These are optional so a legacy backup never implies a zero opening balance.
    var openingDebt: Int64? = nil
    var openingDebtDate: Date? = nil
    var appearance: KesedarSetupCardAppearance? = nil
    // Nil retains the legacy end-of-day baseline.
    var openingAtStartOfDay: Bool? = nil
    struct LimitReading: Codable, Equatable {
        let day: Date
        let used: Int64
        let sameDayMovement: Int64

        var isValid: Bool {
            day.timeIntervalSinceReferenceDate.isFinite &&
            (-99_999_999_999...199_999_999_998).contains(used) &&
            (-5_000_000_000_000_000...5_000_000_000_000_000).contains(sameDayMovement)
        }
    }
    // Bank app's available limit; never a statement opening balance.
    var limitReading: LimitReading? = nil
}

struct NativeCreditSettings: Codable {
    var cards: [String: NativeCardTerms] = [:]
    var cardNames: [String]? = nil
    var archivedCardNames: [String]? = nil
    // Kept only for lossless old backups; never participates in card calculations.
    private var legacyCombinedTerms: NativeCardTerms?

    init(cards: [String: NativeCardTerms] = [:], cardNames: [String]? = nil, archivedCardNames: [String]? = nil) {
        self.cards = cards
        self.cardNames = cardNames
        self.archivedCardNames = archivedCardNames
    }

    private enum CodingKeys: String, CodingKey {
        case cards, cardNames, archivedCardNames, legacyCombinedTerms
        case sharedGaranti, sharedMemberNames
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        cards = try values.decodeIfPresent([String: NativeCardTerms].self, forKey: .cards) ?? [:]
        cardNames = try values.decodeIfPresent([String].self, forKey: .cardNames)
        archivedCardNames = try values.decodeIfPresent([String].self, forKey: .archivedCardNames)
        let priorGroup = cards.removeValue(forKey: "Garanti Ortak")
        legacyCombinedTerms = try values.decodeIfPresent(NativeCardTerms.self, forKey: .legacyCombinedTerms) ?? priorGroup
        if try values.decodeIfPresent(Bool.self, forKey: .sharedGaranti) == true, let priorGroup {
            let members = try values.decodeIfPresent([String].self, forKey: .sharedMemberNames) ?? ["Shop&Fly", "Bonus"]
            for member in Set(members).intersection(registeredCardNames) {
                var terms = cards[member] ?? NativeCardTerms()
                // Calendar dates are reusable. A pooled limit or pooled opening
                // debt cannot be copied or allocated to an individual card.
                terms.cutoffDay = terms.cutoffDay ?? priorGroup.cutoffDay
                terms.dueDay = terms.dueDay ?? priorGroup.dueDay
                cards[member] = terms
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(cards, forKey: .cards)
        try values.encodeIfPresent(cardNames, forKey: .cardNames)
        try values.encodeIfPresent(archivedCardNames, forKey: .archivedCardNames)
        try values.encodeIfPresent(legacyCombinedTerms, forKey: .legacyCombinedTerms)
    }

    func settingsKey(for name: String) -> String { name }

    static let legacyNames = ["Shop&Fly", "Bonus", "Wings"]
    var registeredCardNames: [String] { cardNames ?? Self.legacyNames }
    var archivedCards: [String] { archivedCardNames ?? [] }
    var trackedCardNames: [String] { registeredCardNames.filter { !archivedCards.contains($0) } }

    func canDeleteCard(_ name: String, referencedCards: Set<String>) -> Bool {
        registeredCardNames.contains(name) && !referencedCards.contains(where: { Self.nameKey($0) == Self.nameKey(name) })
            && (cards[name]?.openingDebt ?? 0) == 0
    }

    mutating func archiveCard(_ name: String) throws {
        guard trackedCardNames.contains(name) else { throw CocoaError(.fileReadCorruptFile) }
        archivedCardNames = archivedCards + [name]
    }

    mutating func restoreCard(_ name: String) throws {
        guard archivedCards.contains(name) else { throw CocoaError(.fileReadCorruptFile) }
        let remaining = archivedCards.filter { $0 != name }
        archivedCardNames = remaining.isEmpty ? nil : remaining
    }

    mutating func deleteCard(_ name: String, referencedCards: Set<String>) throws {
        guard canDeleteCard(name, referencedCards: referencedCards) else { throw CocoaError(.fileReadCorruptFile) }
        cardNames = registeredCardNames.filter { $0 != name }
        if archivedCards.contains(name) { try restoreCard(name) }
        cards[name] = nil
    }
    var settingsCardNames: [String] { trackedCardNames }
    static func nameKey(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    static func validCardName(_ name: String) -> Bool {
        let key = nameKey(name)
        return !name.isEmpty && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
            && name.count <= 60 && name.utf8.count <= 240
            && name.rangeOfCharacter(from: .controlCharacters) == nil
            && !["garanti ortak", "kartsız"].contains(key)
    }
    mutating func addCard(name: String, limit: Int64?) throws {
        guard Self.validCardName(name),
              limit.map({ (1...99_999_999_999).contains($0) }) ?? true else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var current = registeredCardNames
        guard current.count < 100, !current.contains(where: { Self.nameKey($0) == Self.nameKey(name) })
        else { throw CocoaError(.validationMissingMandatoryProperty) }
        current.append(name)
        cardNames = current
        if let limit { cards[name] = NativeCardTerms(limit: limit) }
    }

    struct Status {
        let limit: Int64
        let available: Int64?
    }

    static let groups = Set(legacyNames)

    mutating func renameCard(_ old: String, to name: String) throws {
        var names = registeredCardNames
        guard let index = names.firstIndex(of: old), Self.validCardName(name),
              !names.contains(where: { $0 != old && Self.nameKey($0) == Self.nameKey(name) }),
              (name == old || cards[name] == nil)
        else { throw CocoaError(.fileReadCorruptFile) }
        guard old != name else { return }
        names[index] = name
        cardNames = names
        if archivedCards.contains(old) { archivedCardNames = archivedCards.map { $0 == old ? name : $0 } }
        if let terms = cards.removeValue(forKey: old) { cards[name] = terms }
    }

    func validate() throws {
        let names = registeredCardNames
        guard names.count <= 100, Set(names.map(Self.nameKey)).count == names.count,
              names.allSatisfy(Self.validCardName),
              Set(archivedCards).count == archivedCards.count, Set(archivedCards).isSubset(of: Set(names)),
              cards.keys.allSatisfy({ Self.groups.contains($0) || names.contains($0) }),
              cards.values.allSatisfy({ terms in
                  (terms.limit.map { (1...99_999_999_999).contains($0) } ?? true)
                  && (terms.cutoffDay.map { (1...31).contains($0) } ?? true)
                  && (terms.dueDay.map { (1...31).contains($0) } ?? true)
                  && ((terms.openingDebt == nil) == (terms.openingDebtDate == nil))
                  && (terms.openingDebt.map { (0...99_999_999_999).contains($0) } ?? true)
                  && (terms.openingDebtDate?.timeIntervalSinceReferenceDate.isFinite ?? true)
                  && (terms.limitReading.map { $0.isValid && terms.limit != nil } ?? true)
              })
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    // The month picker is not a payment date. Resolve the selected cycle to its
    // due day, clamped to the last day of short months.
    func payable(for card: String, inDueMonth month: Date, entries: [Entry],
                 now: Date = .now, calendar: Calendar = .current) -> Int64? {
        let key = card
        guard let due = cards[key]?.dueDay,
              let dueDate = Self.date(day: due, inMonthOf: month, calendar: calendar) else { return nil }
        return payable(for: card, through: dueDate, entries: entries, now: now, calendar: calendar)
    }

    private static func date(day: Int, inMonthOf month: Date, calendar: Calendar) -> Date? {
        guard (1...31).contains(day),
              let first = calendar.dateInterval(of: .month, for: month)?.start,
              let days = calendar.range(of: .day, in: .month, for: first) else { return nil }
        return calendar.date(byAdding: .day, value: min(day, days.count) - 1, to: first)
    }

    struct PaymentTiming {
        let nextDue: Date
        let estimatedOverdue: Int64?
        let estimatedNextPayable: Int64?
    }

    /// Due dates follow the card's calendar cycle, not the dashboard period.
    /// Only call an amount overdue when the local ledger has a known zero
    /// starting point. Apply late payments/refunds through today to past dues.
    func paymentTiming(for card: String, entries: [Entry], now: Date = .now,
                       calendar: Calendar = .current) -> PaymentTiming? {
        let today = calendar.startOfDay(for: now)
        guard let terms = cards[card], let day = terms.dueDay,
              let current = Self.date(day: day, inMonthOf: today, calendar: calendar),
              let first = calendar.dateInterval(of: .month, for: today)?.start,
              let otherMonth = calendar.date(byAdding: .month, value: current < today ? 1 : -1, to: first),
              let other = Self.date(day: day, inMonthOf: otherMonth, calendar: calendar) else { return nil }
        let next = current < today ? other : current
        let previous = current < today ? current : other
        let overdue: Int64?
        if terms.openingDebt == 0, let opening = terms.openingDebtDate,
           calendar.startOfDay(for: opening) <= today {
            let openDay = calendar.startOfDay(for: opening)
            let coveredByOpening = previous < openDay || (previous == openDay && terms.openingAtStartOfDay != true)
            overdue = coveredByOpening ? 0 :
                payable(for: card, through: previous, entries: entries, now: now, calendar: calendar,
                        allowLateSettlement: true)
        } else {
            overdue = nil
        }
        return PaymentTiming(nextDue: next, estimatedOverdue: overdue,
                             estimatedNextPayable: payable(for: card, through: next, entries: entries, now: now, calendar: calendar))
    }

    struct WalletSummary {
        let nextDueThisMonth: Bool
        let dueThisMonth: Int64?
        let nextPayable: Int64?
        let futureInstallments: Int64
    }

    /// Both obligations and installment plans belong only to this card.
    func walletSummary(for card: String, entries: [Entry], timing: PaymentTiming?,
                       now: Date = .now, calendar: Calendar = .current) -> WalletSummary {
        let thisMonth = timing.map { calendar.isDate($0.nextDue, equalTo: now, toGranularity: .month) } ?? false
        let baseline = cards[settingsKey(for: card)]
        let known = baseline?.openingDebt == 0 &&
            (baseline?.openingDebtDate.map { calendar.startOfDay(for: $0) <= calendar.startOfDay(for: now) } ?? false)
        let next = known ? timing?.estimatedNextPayable : nil
        let outstandingThisMonth = thisMonth ? next : (known ? timing?.estimatedOverdue : nil)
        let end = calendar.dateInterval(of: .month, for: now)?.end
        let future = end.map { boundary in
            entries.reduce(Int64.zero) { amount, entry in
                let posting = InstallmentSchedule.originDate(entry, calendar: calendar)
                guard entry.card == card, entry.isExpense, entry.isPrimaryCurrency,
                      posting < boundary, calendar.startOfDay(for: posting) <= calendar.startOfDay(for: now)
                else { return amount }
                return amount + InstallmentSchedule.amountRemaining(entry, from: boundary, calendar: calendar)
            }
        } ?? 0
        return .init(nextDueThisMonth: thisMonth, dueThisMonth: outstandingThisMonth,
                     nextPayable: next, futureInstallments: future)
    }

    /// A cumulative estimate from the ledger, not a bank-issued statement.
    /// Recognize installments due by the target; offset them with payments posted
    /// by that same date. When forecasting, future-dated records stay unposted.
    func payable(for card: String, through target: Date, entries: [Entry],
                 now: Date = .now, calendar: Calendar = .current,
                 allowLateSettlement: Bool = false) -> Int64? {
        guard let terms = cards[card], let cut = terms.cutoffDay, let due = terms.dueDay,
              (1...31).contains(cut),
              let targetMonth = calendar.dateInterval(of: .month, for: target)?.start,
              let dueInTargetMonth = Self.date(day: due, inMonthOf: targetMonth, calendar: calendar)
        else { return nil }

        let targetDay = calendar.startOfDay(for: target)
        let asOf = min(calendar.startOfDay(for: now), targetDay)
        let lastDueMonth = dueInTargetMonth <= targetDay
            ? targetMonth
            : calendar.date(byAdding: .month, value: -1, to: targetMonth)
        guard let lastDueMonth else { return nil }

        let openingDay = terms.openingDebtDate.map { calendar.startOfDay(for: $0) }
        // A closing total debt doesn't identify installments already due.
        if let openingDay {
            guard terms.openingDebt == 0, openingDay <= asOf else { return nil }
        }

        var debt: Int64 = 0
        for row in entries {
            let posted = calendar.startOfDay(for: InstallmentSchedule.originDate(row, calendar: calendar))
            guard row.card == card, row.isPrimaryCurrency,
                  openingDay.map({ posted > $0 || (posted == $0 && terms.openingAtStartOfDay == true) }) ?? true else { continue }
            if row.isCardPayment || row.isCardRefund {
                if posted <= (allowLateSettlement ? calendar.startOfDay(for: now) : asOf) { debt -= row.cents }
                continue
            }
            guard posted <= asOf, row.isExpense,
                  let purchaseMonth = calendar.dateInterval(of: .month, for: posted)?.start,
                  let cutoff = Self.date(day: cut, inMonthOf: purchaseMonth, calendar: calendar) else { continue }

            // A purchase on the cutoff day is included. A configured due day
            // before or equal to the cutoff falls in the next calendar month.
            let firstMonthOffset = (posted > cutoff ? 1 : 0) + (due <= cut ? 1 : 0)
            guard let firstDueMonth = calendar.date(byAdding: .month, value: firstMonthOffset, to: purchaseMonth),
                  let elapsed = calendar.dateComponents([.month], from: firstDueMonth, to: lastDueMonth).month,
                  elapsed >= 0 else { continue }
            let count = min(InstallmentSchedule.count(row), elapsed + 1)
            debt += (0..<count).reduce(0) { $0 + InstallmentSchedule.amount(row, index: $1) }
        }
        return max(0, debt)
    }

    /// An open, cutoff-based statement. Values are exact minor units as Decimal.
    struct OpenStatement {
        struct Posting: Identifiable {
            enum Kind { case purchase, installment, payment, refund }
            let entry: Entry
            let day: Date
            let minor: Decimal
            let kind: Kind
            let part: Int
            var id: String { entry.id.uuidString + ":" + String(part) }
        }
        let starts: Date
        let cutoff: Date
        let due: Date?
        let selectedPostings: [Posting]
        let groupPurchases: Decimal
        let groupInstallments: Decimal
        let groupPayments: Decimal
        let groupRefunds: Decimal
        let carry: Decimal?
        var debt: Decimal? { carry.map { max(0, $0 + groupPurchases + groupInstallments - groupPayments - groupRefunds) } }
        var dailyPurchaseMinor: [Date: Decimal] {
            selectedPostings.reduce(into: [:]) { result, row in
                if row.kind == .purchase || (row.kind == .installment && row.part == 0) {
                    result[row.day, default: 0] += row.minor
                }
            }
        }
        var selectedSpending: Decimal {
            selectedPostings.reduce(0) { amount, row in
                amount + (row.kind == .purchase || row.kind == .installment ? row.minor : 0)
            }
        }
    }

    /// Cutoff day is inclusive. A due day on/before the cutoff belongs to the following month.
    /// Obligations and visible activity use only the selected card.
    func openStatement(for card: String, entries: [Entry], now: Date = .now,
                       calendar: Calendar = .current) -> OpenStatement? {
        guard let terms = cards[card], let cut = terms.cutoffDay else { return nil }
        let today = calendar.startOfDay(for: now)
        func cutoffMonth(for date: Date) -> Date? {
            guard let month = calendar.dateInterval(of: .month, for: date)?.start,
                  let close = Self.date(day: cut, inMonthOf: month, calendar: calendar) else { return nil }
            return date <= close ? month : calendar.date(byAdding: .month, value: 1, to: month)
        }
        guard let anchor = cutoffMonth(for: today),
              let cutoff = Self.date(day: cut, inMonthOf: anchor, calendar: calendar),
              let previousMonth = calendar.date(byAdding: .month, value: -1, to: anchor),
              let previousClose = Self.date(day: cut, inMonthOf: previousMonth, calendar: calendar),
              let starts = calendar.date(byAdding: .day, value: 1, to: previousClose) else { return nil }
        let due = terms.dueDay.flatMap { day in
            let offset = day <= cut ? 1 : 0
            return calendar.date(byAdding: .month, value: offset, to: anchor)
                .flatMap { Self.date(day: day, inMonthOf: $0, calendar: calendar) }
        }
        // A total opening balance greater than zero includes future installments and
        // cannot safely be interpreted as carry from an issued card statement.
        let openingDay = terms.openingDebtDate.map(calendar.startOfDay(for:))
        let firstCovered = openingDay.flatMap { day in
            terms.openingAtStartOfDay == true ? day : calendar.date(byAdding: .day, value: 1, to: day)
        }
        let zeroAnchor = terms.openingDebt == 0 ? firstCovered : nil
        let canComputeCarry = zeroAnchor.map { $0 <= starts } ?? false
        var prior: Decimal = 0
        var purchases: Decimal = 0, installments: Decimal = 0, payments: Decimal = 0, refunds: Decimal = 0
        var selected: [OpenStatement.Posting] = []
        for row in entries {
            guard row.isPrimaryCurrency, row.card == card else { continue }
            let day = calendar.startOfDay(for: InstallmentSchedule.originDate(row, calendar: calendar))
            guard day <= today, !(zeroAnchor.map { day < $0 } ?? false) else { continue }
            if row.isCardPayment || row.isCardRefund {
                let amount = Decimal(row.cents)
                if day < starts { prior -= amount }
                else {
                    if row.isCardPayment { payments += amount } else { refunds += amount }
                    selected.append(.init(entry: row, day: day, minor: amount,
                                          kind: row.isCardPayment ? .payment : .refund, part: 0))
                }
                continue
            }
            guard row.isExpense, let first = cutoffMonth(for: day),
                  let delta = calendar.dateComponents([.month], from: first, to: anchor).month,
                  delta >= 0 else { continue }
            let count = InstallmentSchedule.count(row)
            if canComputeCarry && delta > 0 {
                let previous = min(delta, count)
                for part in 0..<previous { prior += Decimal(InstallmentSchedule.amount(row, index: part)) }
            }
            guard delta < count else { continue }
            let amount = Decimal(InstallmentSchedule.amount(row, index: delta))
            if count > 1 { installments += amount } else { purchases += amount }
            selected.append(.init(entry: row, day: delta == 0 ? day : cutoff, minor: amount,
                                  kind: count > 1 ? .installment : .purchase, part: delta))
        }
        return .init(starts: starts, cutoff: cutoff, due: due,
                     selectedPostings: selected.sorted { $0.day == $1.day ? $0.id < $1.id : $0.day > $1.day },
                     groupPurchases: purchases, groupInstallments: installments,
                     groupPayments: payments, groupRefunds: refunds, carry: canComputeCarry ? prior : nil)
    }

    private static func limitMovement(for card: String, entries: [Entry], from start: Date,
                                      through end: Date, calendar: Calendar) -> Decimal {
        entries.reduce(.zero) { sum, row in
            guard row.card == card, row.isPrimaryCurrency else { return sum }
            let posted = calendar.startOfDay(for: InstallmentSchedule.originDate(row, calendar: calendar))
            guard start <= posted, posted <= end else { return sum }
            if row.isExpense { return sum + Decimal(row.cents) }
            if row.isCardPayment || row.isCardRefund { return sum - Decimal(row.cents) }
            return sum
        }
    }

    mutating func recordAvailableLimit(for card: String, total: Int64, available: Int64, entries: [Entry],
                                       now: Date = .now, calendar: Calendar = .current) throws {
        guard trackedCardNames.contains(card), (1...99_999_999_999).contains(total),
              (-99_999_999_999...99_999_999_999).contains(available) else { throw CocoaError(.fileReadCorruptFile) }
        var terms = cards[card] ?? NativeCardTerms()
        let today = calendar.startOfDay(for: now)
        let movement = Self.limitMovement(for: card, entries: entries, from: today, through: today, calendar: calendar)
        terms.limit = total
        terms.limitReading = .init(day: today, used: total - available, sameDayMovement: NSDecimalNumber(decimal: movement).int64Value)
        cards[card] = terms
    }

    func status(for card: String, entries: [Entry], now: Date = .now, calendar: Calendar = .current) -> Status? {
        guard let terms = cards[card], let limit = terms.limit, limit > 0 else { return nil }
        let day = calendar.startOfDay(for: now)
        if let reading = terms.limitReading, reading.day <= day,
           terms.openingDebtDate.map({ calendar.startOfDay(for: $0) <= reading.day }) ?? true {
            let movement = Self.limitMovement(for: card, entries: entries, from: reading.day, through: day, calendar: calendar)
            let estimate = Decimal(limit) - Decimal(reading.used) - movement + Decimal(reading.sameDayMovement)
            return Status(limit: limit, available: NSDecimalNumber(decimal: estimate).int64Value)
        }
        // Local movements alone don't establish the card's current used credit.
        guard let openingDebt = terms.openingDebt, let date = terms.openingDebtDate else {
            return Status(limit: limit, available: nil)
        }
        let openingDay = calendar.startOfDay(for: date)
        guard openingDay <= day else { return Status(limit: limit, available: nil) }
        let movement = entries.reduce(Int64(0)) { total, row in
            let posted = calendar.startOfDay(for: InstallmentSchedule.originDate(row, calendar: calendar))
            guard row.card == card, row.isPrimaryCurrency,
                  posted <= day, posted > openingDay || (posted == openingDay && terms.openingAtStartOfDay == true) else { return total }
            if row.isExpense { return total + row.cents }
            if row.isCardPayment || row.isCardRefund { return total - row.cents }
            return total
        }
        return Status(limit: limit, available: limit - max(0, openingDebt + movement))
    }
}

struct NativeCreditSettingsScreen: View {
    private enum Route: Hashable { case add, card(String) }
    @State private var current: NativeCreditSettings
    @State private var route: Route?
    @State private var notice: String?
    private let referencedCards: Set<String>
    private let rename: ((NativeCreditSettings, [String: String]) throws -> NativeCreditSettings)?
    private let save: (NativeCreditSettings) throws -> Void

    init(settings: NativeCreditSettings, referencedCards: Set<String> = [],
         rename: ((NativeCreditSettings, [String: String]) throws -> NativeCreditSettings)? = nil,
         startAdding: Bool = false, startEditing: String? = nil, save: @escaping (NativeCreditSettings) throws -> Void) {
        _current = State(initialValue: settings)
        _route = State(initialValue: startAdding ? .add : startEditing.map { .card($0) })
        self.referencedCards = referencedCards
        self.rename = rename
        self.save = save
    }

    var body: some View {
        List {
            Section(L10n.text("Kayıtlı kartlar")) {
                if current.trackedCardNames.isEmpty {
                    Text(L10n.text("Henüz kredi kartı eklenmedi.")).foregroundStyle(.secondary)
                }
                ForEach(current.trackedCardNames, id: \.self) { cardRow($0) }
            }
            if !current.archivedCards.isEmpty {
                Section(L10n.text("Arşivlenen kartlar")) {
                    ForEach(current.archivedCards, id: \.self) { cardRow($0) }
                }
            }
            if let notice { Section { Text(L10n.text(notice)).foregroundStyle(.secondary) } }
            Section {
                Button { notice = nil; route = .add } label: {
                    Label(L10n.text("Yeni kart ekle"), systemImage: "plus.circle.fill")
                        .font(KesedarTypography.body(.headline))
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityIdentifier("native-card-add")
            }
        }
        .navigationTitle("Kart ayarları")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .navigationDestination(item: $route) { destination in
            let name: String? = if case let .card(key) = destination { key } else { nil }
            NativeCardSettingsDetail(settings: current, name: name, referencedCards: referencedCards,
                canRename: rename != nil) { next, newName in
                    if let name, let newName, newName != name {
                        guard let rename else { throw CocoaError(.fileReadCorruptFile) }
                        current = try rename(next, [name: newName])
                    } else {
                        try save(next)
                        current = next
                    }
                    if let name, newName == nil {
                        notice = !next.registeredCardNames.contains(name) ? "Kart silindi."
                            : next.archivedCards.contains(name) ? "Kart arşivlendi." : "Kart geri alındı."
                    } else {
                        notice = name == nil ? "Kart eklendi." : "Kart ayarları kaydedildi."
                    }
                    route = nil
                }
        }
    }

    private func cardRow(_ name: String) -> some View {
        Button {
            notice = nil
            route = .card(name)
        } label: {
            HStack(spacing: 12) {
                if let brand = CardBrand(rawValue: name) {
                    KesedarV2CardFace(brand: brand, compact: true, appearance: current.cards[name]?.appearance)
                        .frame(width: 144, height: 90)
                        .scaleEffect(2.0 / 3.0)
                        .frame(width: 96, height: 60)
                        .accessibilityHidden(true)
                }
                Text(verbatim: name).font(KesedarTypography.body(.body, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 5)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("native-card-row-" + name)
    }
}

private struct NativeCardSettingsDetail: View {
    let settings: NativeCreditSettings
    let name: String?
    let referencedCards: Set<String>
    let canRename: Bool
    let commit: (NativeCreditSettings, String?) throws -> Void
    @State private var draftName: String
    @State private var limit: String
    @State private var cutoff: String
    @State private var due: String
    @State private var debt: String
    @State private var openingDate: Date
    @State private var openingAtStart: Bool
    @State private var appearance: KesedarSetupCardAppearance?
    @State private var pending: ManagementAction?
    @State private var notice: String?
    private enum ManagementAction: String, Identifiable {
        case archive, remove
        var id: Self { self }
        var title: String { self == .archive ? "Kartı arşivle" : "Kartı sil" }
        var confirmation: String { self == .archive ? "Arşivle" : "Kalıcı olarak sil" }
    }

    init(settings: NativeCreditSettings, name: String?, referencedCards: Set<String>, canRename: Bool,
         commit: @escaping (NativeCreditSettings, String?) throws -> Void) {
        self.settings = settings
        self.name = name
        self.referencedCards = referencedCards
        self.canRename = canRename
        self.commit = commit
        let key = name.map { settings.settingsKey(for: $0) }
        let terms = key.flatMap { settings.cards[$0] }
        _draftName = State(initialValue: name ?? "")
        _limit = State(initialValue: terms?.limit.map { NativeCurrency.input($0, "TRY") } ?? "")
        _cutoff = State(initialValue: terms?.cutoffDay.map(String.init) ?? "")
        _due = State(initialValue: terms?.dueDay.map(String.init) ?? "")
        _debt = State(initialValue: terms?.openingDebt.map { NativeCurrency.input($0, "TRY") } ?? "")
        _openingDate = State(initialValue: terms?.openingDebtDate ?? Calendar.current.startOfDay(for: .now))
        _openingAtStart = State(initialValue: terms?.openingAtStartOfDay ?? false)
        _appearance = State(initialValue: name.flatMap { settings.cards[$0]?.appearance })
    }

    private var cleanedName: String { draftName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var termsKey: String { name.map { settings.settingsKey(for: $0) } ?? cleanedName }
    private var archived: Bool { name.map(settings.archivedCards.contains) ?? false }
    private var mayDelete: Bool { name.map { settings.canDeleteCard($0, referencedCards: referencedCards) } ?? false }

    var body: some View {
        Form {
            Section {
                if let brand = CardBrand(rawValue: cleanedName.isEmpty ? L10n.text("Yeni kart") : cleanedName) {
                    KesedarV2CardFace(brand: brand, appearance: appearance)
                        .frame(maxWidth: 280).frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                        .accessibilityHidden(true)
                }
            }
            Section(L10n.text("Kart bilgileri")) {
                MobileField(title: "Kart adı") {
                    TextField(L10n.text("Kart adı"), text: $draftName)
                        .disabled(name != nil && !canRename)
                        .accessibilityIdentifier(name.map { "card-rename-" + $0 } ?? "native-card-new-name")
                }
                Picker(L10n.text("Kart tasarımı"), selection: $appearance) {
                    Text(L10n.text("Varsayılan")).tag(nil as KesedarSetupCardAppearance?)
                    ForEach(KesedarSetupCardAppearance.allCases) { design in
                        Text(L10n.text(design.title)).tag(Optional(design))
                    }
                }
                .accessibilityIdentifier("native-card-design")
            }
            Section {
                MobileField(title: "Limit (TL)") {
                    TextField("Örn. 50000", text: $limit).keyboardType(.decimalPad)
                        .accessibilityIdentifier("native-card-limit")
                }
                MobileField(title: "Hesap kesim günü (1–31)") {
                    TextField("Örn. 27", text: $cutoff).keyboardType(.numberPad)
                        .accessibilityIdentifier("native-card-cutoff")
                }
                MobileField(title: "Son ödeme günü (1–31)") {
                    TextField("Örn. 5", text: $due).keyboardType(.numberPad)
                        .accessibilityIdentifier("native-card-due")
                }
                MobileField(title: "Başlangıç borcu (TL)") {
                    TextField(L10n.text("Borç yoksa 0"), text: $debt).keyboardType(.decimalPad)
                        .accessibilityIdentifier("card-opening-debt-" + termsKey)
                }
                if !KesedarInput.clean(debt).isEmpty {
                    DatePicker(L10n.text("Başlangıç borcu tarihi"), selection: $openingDate,
                               in: ...Date.now, displayedComponents: .date)
                        .accessibilityIdentifier("card-opening-debt-date-" + termsKey)
                    Toggle(L10n.text("Borç gün başına ait"), isOn: $openingAtStart)
                }
            } header: {
                Text(L10n.text("Limit ve ödeme"))
            } footer: {
                Text(L10n.text("Başlangıç borcu bilinmiyorsa boş bırak. Kalan limit cihaz kayıtlarına göre tahmin edilir."))
            }
            if let notice { Section { Text(L10n.text(notice)).foregroundStyle(.secondary) } }
            if let name {
                Section {
                    if archived {
                        Button(L10n.text("Arşivden çıkar")) { manage { try $0.restoreCard(name) } }
                            .accessibilityIdentifier("native-card-restore-" + name)
                    } else {
                        Button(L10n.text("Kartı arşivle")) { pending = .archive }
                            .accessibilityIdentifier("native-card-archive")
                    }
                    Button(L10n.text("Kartı sil"), role: .destructive) { pending = .remove }
                        .disabled(!mayDelete)
                        .accessibilityIdentifier("native-card-delete")
                } footer: {
                    Text(L10n.text(mayDelete ? "Arşivleme kartı yeni işlem seçeneklerinden kaldırır."
                        : "Bu kart işlem, borç veya ortak limit kaydına bağlı olduğu için silinemez. Arşivleyebilirsin."))
                }
            }
        }
        .navigationTitle(name ?? L10n.text("Yeni kart ekle"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Kaydet", action: store)
                    .disabled(cleanedName.isEmpty)
                    .accessibilityIdentifier("native-card-settings-save")
            }
        }
        .confirmationDialog(L10n.text(pending?.title ?? "Kart seçenekleri"), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { action in
            Button(L10n.text(action.confirmation), role: action == .remove ? .destructive : nil) {
                guard let name else { return }
                manage {
                    switch action {
                    case .archive: try $0.archiveCard(name)
                    case .remove: try $0.deleteCard(name, referencedCards: referencedCards)
                    }
                }
            }.accessibilityIdentifier("native-card-confirm-" + action.rawValue)
            Button("Vazgeç", role: .cancel) {}
        } message: { action in
            Text(L10n.text(action == .archive ? "Arşivlenen kartların eski işlemleri ve taksitleri silinmez."
                : "Bu kart listeden kalıcı olarak kaldırılacak."))
        }
    }

    private func manage(_ change: (inout NativeCreditSettings) throws -> Void) {
        var next = settings
        do { try change(&next); try commit(next, nil) }
        catch { notice = "Kart ayarları kaydedilemedi." }
    }

    private func store() {
        guard NativeCreditSettings.validCardName(cleanedName) else {
            notice = "Geçerli ve farklı bir kart adı gir."; return
        }
        let limitText = KesedarInput.clean(limit)
        let amount = KesedarInput.cents(limitText)
        guard limitText.isEmpty || amount != nil else { notice = "Geçerli bir kart limiti gir."; return }
        let cutoffText = KesedarInput.clean(cutoff), dueText = KesedarInput.clean(due)
        let cutDay = KesedarInput.day(cutoffText), dueDay = KesedarInput.day(dueText)
        guard (cutoffText.isEmpty || cutDay != nil) && (dueText.isEmpty || dueDay != nil) else {
            notice = "Kesim ve son ödeme günleri 1–31 arasında olmalı."; return
        }
        let debtText = KesedarInput.clean(debt)
        let opening = KesedarInput.cents(debtText, .nonnegative)
        guard debtText.isEmpty || opening != nil else { notice = "Geçerli bir başlangıç borcu gir."; return }
        var next = settings
        do {
            if name == nil {
                guard !referencedCards.contains(where: {
                    NativeCreditSettings.nameKey($0) == NativeCreditSettings.nameKey(cleanedName)
                }) else { notice = "Geçerli ve farklı bir kart adı gir."; return }
                try next.addCard(name: cleanedName, limit: nil)
            }
            let oldName = name ?? cleanedName
            let key = next.settingsKey(for: oldName)
            next.cards[key] = NativeCardTerms(limit: amount, cutoffDay: cutDay, dueDay: dueDay,
                openingDebt: opening, openingDebtDate: opening == nil ? nil : Calendar.current.startOfDay(for: openingDate),
                appearance: key == oldName ? appearance : next.cards[key]?.appearance,
                openingAtStartOfDay: opening != nil && openingAtStart ? true : nil,
                limitReading: amount == nil ? nil : next.cards[key]?.limitReading)
            if key != oldName {
                var individual = next.cards[oldName] ?? NativeCardTerms()
                individual.appearance = appearance
                next.cards[oldName] = individual
            }
            try next.validate()
            try commit(next, cleanedName)
        } catch { notice = "Kart ayarları kaydedilemedi." }
    }
}

struct NativeWalletLimitEditor: View {
    let name: String
    let save: (Int64, Int64) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var total: String
    @State private var available: String
    @State private var failed = false

    init(name: String, total: Int64?, available: Int64?, save: @escaping (Int64, Int64) throws -> Void) {
        self.name = name
        self.save = save
        // A display preference must never round a value that can be saved.
        _total = State(initialValue: total.map { NativeCurrency.input($0, NativeCurrency.primary) } ?? "")
        _available = State(initialValue: available.map { NativeCurrency.input($0, NativeCurrency.primary) } ?? "")
    }

    private var numbers: (Int64, Int64)? {
        guard let total = KesedarInput.cents(total), let available = KesedarInput.cents(available, .signed),
              (1...99_999_999_999).contains(total), (-99_999_999_999...99_999_999_999).contains(available) else { return nil }
        return (total, available)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L10n.text("Toplam kart limiti (TL)"), text: $total)
                        .keyboardType(.decimalPad).accessibilityIdentifier("native-wallet-limit-total-input")
                    TextField(L10n.text("Bankada görünen kalan limit (TL)"), text: $available)
                        .keyboardType(.numbersAndPunctuation).accessibilityIdentifier("native-wallet-limit-available-input")
                } header: {
                    Text(verbatim: name)
                } footer: {
                    Text(L10n.text("Bankanda bugün görünen tutarları gir. Yeni kart işlemleri kalan limiti günceller; ekstre borcu değişmez."))
                }
            }
            .navigationTitle(L10n.text("Kalan limiti gir"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        guard let (total, available) = numbers else { return }
                        do { try save(total, available); dismiss() }
                        catch { failed = true }
                    }.disabled(numbers == nil)
                        .accessibilityIdentifier("native-wallet-limit-save")
                }
            }
            .alert("Kart ayarları kaydedilemedi.", isPresented: $failed) { Button("Tamam", role: .cancel) {} }
        }
    }
}
