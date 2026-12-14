import Foundation
import SwiftUI
import UserNotifications

enum FinancePeriod {
    static let dayKey = "kesedar.period.firstDay.v1"
    static var day: Int { max(1, min(31, UserDefaults.standard.object(forKey: dayKey) as? Int ?? 1)) }
    private static func boundary(_ month: Date, day: Int, calendar: Calendar) -> Date {
        guard let civil = calendar.dateInterval(of: .month, for: month)?.start,
              let count = calendar.range(of: .day, in: .month, for: civil)?.count else { return month }
        return calendar.date(byAdding: .day, value: min(max(1, day), count) - 1, to: civil) ?? civil
    }
    static func start(_ date: Date, day: Int = FinancePeriod.day, calendar: Calendar = .current) -> Date {
        guard let civil = calendar.dateInterval(of: .month, for: date)?.start else { return date }
        let cutoff = boundary(civil, day: day, calendar: calendar)
        guard date < cutoff, let prior = calendar.date(byAdding: .month, value: -1, to: civil) else { return cutoff }
        return boundary(prior, day: day, calendar: calendar)
    }
    static func move(_ date: Date, by offset: Int, day: Int = FinancePeriod.day, calendar: Calendar = .current) -> Date {
        let anchor = start(date, day: day, calendar: calendar)
        guard let civil = calendar.dateInterval(of: .month, for: anchor)?.start,
              let target = calendar.date(byAdding: .month, value: offset, to: civil) else { return anchor }
        return boundary(target, day: day, calendar: calendar)
    }
    static func end(_ date: Date, day: Int = FinancePeriod.day, calendar: Calendar = .current) -> Date {
        move(date, by: 1, day: day, calendar: calendar)
    }
    static func realizedEnd(in date: Date, through now: Date, day: Int, calendar: Calendar = .current) -> Date {
        let lower = start(date, day: day, calendar: calendar)
        let upper = end(date, day: day, calendar: calendar)
        let tomorrow = calendar.dateInterval(of: .day, for: now)?.end ?? now
        return max(lower, min(upper, tomorrow))
    }
    /// Compare identical numbers of calendar days without overflowing a shortened prior period.
    static func comparisonEnds(in date: Date, through now: Date, day: Int,
                               calendar: Calendar = .current) -> (current: Date, previous: Date) {
        let lower = start(date, day: day, calendar: calendar)
        let prior = move(lower, by: -1, day: day, calendar: calendar)
        let upper = realizedEnd(in: date, through: now, day: day, calendar: calendar)
        let elapsed = calendar.dateComponents([.day], from: lower, to: upper).day ?? 0
        let priorLength = calendar.dateComponents([.day], from: prior, to: lower).day ?? 0
        let count = max(0, min(elapsed, priorLength))
        return (calendar.date(byAdding: .day, value: count, to: lower) ?? lower,
                calendar.date(byAdding: .day, value: count, to: prior) ?? prior)
    }

    /// Advance a live selection across a boundary, never an explicitly historical selection.
    static func followCurrent(_ selected: Date, observedAt: Date, now: Date, day: Int,
                              calendar: Calendar = .current) -> Date {
        guard start(selected, day: day, calendar: calendar) == start(observedAt, day: day, calendar: calendar) else {
            return selected
        }
        return now
    }

    /// The configured day can fall in either civil month of a custom period.
    static func scheduledDay(_ scheduledDay: Int, in date: Date, day: Int,
                             calendar: Calendar = .current) -> Date? {
        guard (1...31).contains(scheduledDay) else { return nil }
        let first = start(date, day: day, calendar: calendar)
        let limit = end(first, day: day, calendar: calendar)
        guard let month = calendar.dateInterval(of: .month, for: first)?.start,
              let next = calendar.date(byAdding: .month, value: 1, to: month) else { return nil }
        return [month, next].lazy.map { boundary($0, day: scheduledDay, calendar: calendar) }
            .first { first <= $0 && $0 < limit }
    }

    static func rows(_ entries: [Entry], in date: Date, day: Int = FinancePeriod.day, calendar: Calendar = .current) -> [Entry] {
        let begin = start(date, day: day, calendar: calendar)
        if day == 1 { return InstallmentSchedule.rows(entries, in: begin, calendar: calendar) }
        let end = end(date, day: day, calendar: calendar)
        let first = InstallmentSchedule.rows(entries, in: begin, calendar: calendar)
        let last = calendar.date(byAdding: .day, value: -1, to: end) ?? begin
        let second = calendar.isDate(begin, equalTo: last, toGranularity: .month) ? [] :
            InstallmentSchedule.rows(entries, in: last, calendar: calendar)
        return (first + second).filter { $0.date >= begin && $0.date < end }
    }
}

enum KesedarFirstBackup {
    static func recordedDate(_ timestamp: Double) -> Date? {
        guard timestamp.isFinite, timestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: timestamp)
    }

    static func exportTimestamp(saved: Bool, now: Date = .now) -> Double? {
        saved ? now.timeIntervalSince1970 : nil
    }

    static func shouldPrompt(hasEntries: Bool, lastExport: Double, snoozedUntil: Double,
                             now: Date = .now) -> Bool {
        hasEntries && recordedDate(lastExport) == nil && (!snoozedUntil.isFinite || snoozedUntil <= now.timeIntervalSince1970)
    }

    static func snooze(now: Date = .now, calendar: Calendar = .current) -> Double {
        (calendar.date(byAdding: .day, value: 7, to: now) ?? now.addingTimeInterval(7 * 86_400)).timeIntervalSince1970
    }
}

struct NativeCategoryRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var pattern: String
    var category: UUID
    static func folded(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }
    var valid: Bool {
        (2...70).contains(pattern.count) && pattern.utf8.count <= 280 &&
            pattern.rangeOfCharacter(from: .controlCharacters) == nil && Self.folded(pattern).count >= 2
    }
    static func suggestion(for title: String, rules: [Self]) -> UUID? {
        let name = folded(title)
        return rules.filter { $0.valid && name.contains(folded($0.pattern)) }
            .max { folded($0.pattern).count < folded($1.pattern).count }?.category
    }
}

struct NativeCategoryRulesScreen: View {
    let categories: [LedgerCategory]
    var rules: [NativeCategoryRule]
    let save: ([NativeCategoryRule]) throws -> Void
    @State private var pattern = ""
    @State private var category: UUID?
    @State private var editing: UUID?
    @State private var failed = false

    var body: some View {
        Form {
            Section {
                ForEach(rules) { rule in
                    Button {
                        editing = rule.id
                        pattern = rule.pattern
                        category = rule.category
                    } label: {
                        LabeledContent(rule.pattern, value: categories.first(where: { $0.id == rule.category })?.name ?? "")
                    }
                }
                .onDelete { offsets in
                    var next = rules
                    next.remove(atOffsets: offsets)
                    commit(next)
                }
            } footer: {
                Text(L10n.text("Kurallar yalnızca yeni harcamalara kategori önerir. Mevcut kayıtlar değişmez."))
            }
            Section {
                TextField(L10n.text("İşlem açıklamasındaki ifade"), text: $pattern)
                    .accessibilityIdentifier("native-rule-pattern")
                Picker(L10n.text("Kategori"), selection: $category) {
                    Text(L10n.text("Seçim yok")).tag(nil as UUID?)
                    ForEach(categories) { Text(verbatim: $0.name).tag(Optional($0.id)) }
                }.accessibilityIdentifier("native-rule-category")
                Button(L10n.text("Kaydet")) {
                    guard let category else { return }
                    let clean = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
                    var next = rules
                    let value = NativeCategoryRule(id: editing ?? UUID(), pattern: clean, category: category)
                    guard value.valid, !next.contains(where: { $0.id != value.id && NativeCategoryRule.folded($0.pattern) == NativeCategoryRule.folded(clean) }) else {
                        failed = true; return
                    }
                    if let pos = next.firstIndex(where: { $0.id == value.id }) { next[pos] = value }
                    else { next.append(value) }
                    commit(next)
                }.disabled(category == nil || pattern.count < 2 || (editing == nil && rules.count >= 100))
                    .accessibilityIdentifier("native-rule-save")
                if editing != nil { Button(L10n.text("İptal")) { clear() } }
            }
        }.navigationTitle(L10n.text("Kategori kuralları")).navigationBarTitleDisplayMode(.inline)
            .alert(L10n.text("Kural kaydedilemedi."), isPresented: $failed) {
                Button(L10n.text("Tamam"), role: .cancel) {}
            }
    }
    private func clear() { editing = nil; category = nil; pattern = "" }
    private func commit(_ next: [NativeCategoryRule]) {
        do { try save(next); clear() } catch { failed = true }
    }
}

struct KesedarNoticeOptions: Codable, Equatable {
    var due = false
    var leadDays = 2
    var statement = false
    var completed = false
    var budget80 = false
    var budget100 = false
    var summary = false
    var amounts = false
    var hasEnabled: Bool { due || statement || completed || budget80 || budget100 || summary }
    static func read(_ json: String) -> Self { (try? JSONDecoder().decode(Self.self, from: Data(json.utf8))) ?? .init() }
    var json: String { (try? String(decoding: JSONEncoder().encode(self), as: UTF8.self)) ?? "" }
}

struct KesedarNotice: Equatable {
    var id: String
    var date: Date
    var key: String
    var body: String?
    var event: Bool = false
}

enum KesedarLocalNotices {
    static let prefix = "kesedar.notice.v1."
    private static let emittedKey = "kesedar.notice.emitted.v1"
    static func date(_ day: Int, month: Date, calendar: Calendar) -> Date? {
        guard (1...31).contains(day), let start = calendar.dateInterval(of: .month, for: month)?.start,
              let count = calendar.range(of: .day, in: .month, for: start)?.count,
              let settled = calendar.date(byAdding: .day, value: min(day, count) - 1, to: start) else { return nil }
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: settled)
    }
    static func plan(_ options: KesedarNoticeOptions, entries: [Entry], credit: NativeCreditSettings,
                     budget: OverviewOptions, backupDays: Int, lastBackup: Date?, firstOpened: Date,
                     hidden: Bool, now: Date = .now, calendar: Calendar = .current, periodDay: Int = FinancePeriod.day) -> [KesedarNotice] {
        var notices: [KesedarNotice] = []
        func add(_ id: String, _ date: Date, _ key: String, _ body: String? = nil, event: Bool = false) {
            guard date > now else { return }
            notices.append(.init(id: id, date: date, key: key, body: body, event: event))
        }
        let show = options.amounts && !hidden
        for offset in 0...2 {
            guard let civil = calendar.dateInterval(of: .month, for: now)?.start,
                  let month = calendar.date(byAdding: .month, value: offset, to: civil) else { continue }
            let monthKey = String(Int(month.timeIntervalSince1970))
            for key in credit.trackedCardNames.sorted() {
                guard let terms = credit.cards[key] else { continue }
                if options.due, let day = terms.dueDay, let due = date(day, month: month, calendar: calendar),
                   let notify = calendar.date(byAdding: .day, value: -max(1, min(5, options.leadDays)), to: due) {
                    let estimate = show ? credit.payable(for: key, inDueMonth: month, entries: entries, now: now, calendar: calendar) : nil
                    add("due.\(monthKey).\(key)", notify, "Kart ödeme tarihi yaklaşıyor",
                        estimate.map { L10n.interpolate("Tahmini ekstre: {0}", [NativeCurrency.display($0, NativeCurrency.primary)]) })
                }
                if options.statement, let day = terms.cutoffDay, let cutoff = date(day, month: month, calendar: calendar) {
                    add("statement.\(monthKey).\(key)", cutoff, "Kart hesap kesim günü")
                }
            }
            if options.summary, offset > 0 {
                let boundary = FinancePeriod.move(now, by: offset, day: periodDay, calendar: calendar)
                if let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: boundary) {
                    add("summary.\(monthKey)", morning, "Aylık özetini incele")
                }
            }
        }
        if options.completed {
            let horizon = calendar.date(byAdding: .month, value: 3, to: now) ?? now
            for entry in entries where InstallmentSchedule.count(entry) > 1 {
                if let posting = InstallmentSchedule.postingDate(entry, index: InstallmentSchedule.count(entry) - 1, calendar: calendar),
                   let morning = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: posting), morning < horizon {
                    let body = show ? NativeCurrency.display(InstallmentSchedule.amount(entry, index: InstallmentSchedule.count(entry) - 1), entry.currency) : nil
                    add("plan.\(entry.id)", morning, "Son taksit dönemine girdin", body)
                }
            }
        }
        if [14, 30].contains(backupDays),
           let eligible = calendar.date(byAdding: .day, value: backupDays, to: lastBackup ?? firstOpened) {
            let soon = max(eligible, now.addingTimeInterval(60))
            add("backup.\(Int((lastBackup ?? firstOpened).timeIntervalSince1970)).\(backupDays)", soon, "Şifreli yedek alma zamanı", nil, event: true)
        }
        if options.budget80 || options.budget100 {
            let token = Int(FinancePeriod.start(now, day: periodDay, calendar: calendar).timeIntervalSince1970)
            let rows = FinancePeriod.rows(entries, in: now, day: periodDay, calendar: calendar).filter { $0.date <= now }
            for item in NativeBudgetProgress.rows(options: budget, monthRows: rows) {
                let amount = show ? NativeCurrency.display(item.used, item.currency) : nil
                if options.budget80 && item.used >= (item.cap * 8 + 9) / 10 {
                    add("budget80.\(token).\(item.id)", now.addingTimeInterval(3), "Bütçenin %80’ine ulaştın", amount, event: true)
                }
                if options.budget100 && item.used > item.cap {
                    add("budget100.\(token).\(item.id)", now.addingTimeInterval(4), "Bütçeni aştın", amount, event: true)
                }
            }
        }
        return notices.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date }
    }

    @MainActor static func sync(_ plan: [KesedarNotice]) async throws -> Int {
        let center = UNUserNotificationCenter.current()
        let authorized = await center.notificationSettings().authorizationStatus
        let pending = await center.pendingNotificationRequests()
        try Task.checkCancellation()
        let owned = pending.filter { $0.identifier.hasPrefix(prefix) }
        guard authorized == .authorized || authorized == .provisional || authorized == .ephemeral else {
            center.removePendingNotificationRequests(withIdentifiers: owned.map(\.identifier))
            return 0
        }
        let now = Date.now
        let cutoff = now.addingTimeInterval(-93 * 86_400).timeIntervalSince1970
        let defaults = UserDefaults.standard
        var events = (defaults.dictionary(forKey: emittedKey) as? [String: Double] ?? [:]).filter { $0.value > cutoff }
        let byID = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
        let slots = max(0, 64 - (pending.count - owned.count))
        let desired = Array(plan.filter { !($0.event && (events[$0.id] ?? .infinity) <= now.timeIntervalSince1970 && byID[prefix + $0.id] == nil) }.prefix(slots))
        let ids = Set(desired.map { prefix + $0.id })
        let cancelled = owned.map(\.identifier).filter { !ids.contains($0) }
        for id in cancelled { events.removeValue(forKey: String(id.dropFirst(prefix.count))) }
        center.removePendingNotificationRequests(withIdentifiers: cancelled)
        var count = 0
        for item in desired {
            try Task.checkCancellation()
            let id = prefix + item.id
            let title = L10n.text(item.key)
            let body = item.body ?? L10n.text("Ayrıntıları Kesedar’da gör.")
            if let old = byID[id], old.content.title == title, old.content.body == body,
               let when = (old.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
               (item.event || abs(when.timeIntervalSince(item.date)) < 2) { count += 1; continue }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let date = (byID[id]?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            let fire = item.event && (date ?? .distantPast) > now ? date! : item.date
            let parts = Calendar.current.dateComponents([.era, .year, .month, .day, .hour, .minute, .second], from: max(fire, Date.now.addingTimeInterval(2)))
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            if item.event { events[item.id] = fire.timeIntervalSince1970 }
            count += 1
        }
        defaults.set(events, forKey: emittedKey)
        return count
    }
    static func revokeAmountPreviews() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            // All owned notifications are derived again on foreground. Do not
            // retain amount text when the new lock screen interrupts the app.
            let owned = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: owned)
        }
        clearDelivered()
    }

    static func clearDelivered() {
        let center = UNUserNotificationCenter.current()
        center.getDeliveredNotifications { delivered in
            center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) })
        }
    }

    static func removeAllOwned() {
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { requests in
            center.removePendingNotificationRequests(withIdentifiers: requests.map(\.identifier).filter { $0.hasPrefix(prefix) })
        }
        center.getDeliveredNotifications { delivered in
            center.removeDeliveredNotifications(withIdentifiers: delivered.map(\.request.identifier).filter { $0.hasPrefix(prefix) })
        }
        UserDefaults.standard.removeObject(forKey: emittedKey)
    }
}


enum KesedarLockPolicy {
    static func expired(elapsed: Duration, configured: Int) -> Bool {
        let grace = [60, 300].contains(configured) ? configured : 0
        return elapsed >= .seconds(grace)
    }
}


/// The existing preferences remain owned by the dashboard; this is presentation only.
struct KesedarPeriodFormatContent: View {
    let skin: MobileSkin
    let hidden: Bool
    @Binding var periodStartDay: Int
    @Binding var firstWeekday: Int
    @Binding var numberStyle: String
    @Binding var showFractions: Bool
    @Binding var currencyMarker: String
    @Binding var dateStyle: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            preview
            preferenceCard("Dönem", icon: "calendar", tone: skin.blue) {
                choice("Ay başlangıç günü", selection: $periodStartDay,
                       items: (1...31).map { ($0, String($0)) }, id: "native-period-start")
                separator
                choice("Haftanın ilk günü", selection: $firstWeekday,
                       items: [(0, "Sistem"), (2, "Pazartesi"), (1, "Pazar"), (7, "Cumartesi")],
                       id: "native-period-week")
            }
            footnote("Kısa aylarda ayın son günü kullanılır. Kart ekstreleri bu ayardan etkilenmez.")
            preferenceCard("Biçim", icon: "textformat.123", tone: skin.accent) {
                choice("Sayı biçimi", selection: $numberStyle,
                       items: [("system", "Sistem"), ("tr", "1.234,56"), ("en", "1,234.56"), ("fr", "1 234,56")],
                       id: "native-format-number")
                separator
                Toggle(isOn: $showFractions) {
                    Text(L10n.text("Kuruşları göster"))
                        .font(KesedarTypography.body(.subheadline, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .tint(skin.accent)
                .padding(.vertical, 7)
                .frame(minHeight: 46)
                .accessibilityIdentifier("native-format-fractions")
                separator
                choice("Para simgesi", selection: $currencyMarker,
                       items: [("system", "Sistem"), ("leading", "₺1.234"), ("trailing", "1.234 ₺"), ("code", "TRY 1.234")],
                       id: "native-format-currency")
                separator
                choice("Tarih biçimi", selection: $dateStyle,
                       items: [("system", "Sistem"), ("iso", "2026-12-07"), ("day", "07.12.2026")],
                       id: "native-format-date")
            }
            footnote("Görünüm ayarlarıdır; kaydedilen tutarlar ve para birimleri değişmez.")
        }
    }

    private var preview: some View {
        let style = KesedarMoneyPresentation(numberStyle: numberStyle, fractions: showFractions, marker: currencyMarker)
        let locale = L10n.formattingLocale(for: L10n.currentSelection)
        // A fixed illustration, never a balance or date from the user's records.
        let sampleDate = Date(timeIntervalSince1970: 1_796_644_800)
        let samples = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        return VStack(alignment: .leading, spacing: 13) {
            Label(L10n.text("Önizleme"), systemImage: "eye")
                .font(KesedarTypography.body(.footnote, weight: .semibold))
                .foregroundStyle(skin.accent)
                .accessibilityAddTraits(.isHeader)
            samples {
                previewValue("Örnek tutar", value: hidden ? "••••" :
                    KesedarNumberFont.money(123_456, locale: locale, presentation: style),
                    id: "native-format-preview-amount", financial: true)
                previewValue("Örnek tarih", value: KesedarPresentation.date(sampleDate, style: dateStyle),
                    id: "native-format-preview-date")
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.accent.opacity(skin.dark ? 0.13 : 0.08), in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(skin.accent.opacity(0.18)).allowsHitTesting(false) }
    }

    private func previewValue(_ label: String, value: String, id: String, financial: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.text(label)).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            Text(verbatim: value)
                .font(financial ? KesedarNumberFont.font(.subheadline) : KesedarTypography.body(.subheadline))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(id)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func preferenceCard<Content: View>(_ title: String, icon: String, tone: Color,
                                               @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(tone).frame(width: 35, height: 35)
                    .background(tone.opacity(0.12), in: RoundedRectangle(cornerRadius: 11))
                    .accessibilityHidden(true)
                Text(L10n.text(title))
                    .font(KesedarHeading.font(.title3))
                    .accessibilityAddTraits(.isHeader)
            }.padding(.bottom, 7)
            content()
        }.modifier(KesedarReferencePanel(skin: skin, padding: 15))
    }

    private var separator: some View {
        Rectangle().fill(skin.line).frame(height: 1).accessibilityHidden(true)
    }

    private func footnote(_ title: String) -> some View {
        Text(L10n.text(title))
            .font(KesedarTypography.body(.footnote))
            .foregroundStyle(skin.soft)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 3)
    }

    private func choice<Value: Hashable>(_ title: String, selection: Binding<Value>,
                                          items: [(Value, String)], id: String) -> some View {
        let current = L10n.text(items.first { $0.0 == selection.wrappedValue }?.1 ?? "Sistem")
        return Menu {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                Button {
                    selection.wrappedValue = item.0
                } label: {
                    if item.0 == selection.wrappedValue {
                        Label(L10n.text(item.1), systemImage: "checkmark")
                    } else {
                        Text(L10n.text(item.1))
                    }
                }
            }
        } label: {
            HStack(spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L10n.text(title))
                        .font(KesedarTypography.body(.subheadline, weight: .semibold))
                        .foregroundStyle(skin.ink)
                    Text(verbatim: current)
                        .font(KesedarNumberFont.isFinancial(current)
                              ? KesedarNumberFont.font(.footnote) : KesedarTypography.body(.footnote))
                        .foregroundStyle(skin.soft)
                }.fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 5)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(skin.accent)
                    .frame(width: 28, height: 28)
                    .background(skin.fill, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 7)
            .frame(minHeight: 49)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.text(title))
        .accessibilityValue(current)
        .accessibilityIdentifier(id)
    }
}

enum KesedarPresentation {
    static func date(_ date: Date, abbreviated: Bool = true, style explicit: String? = nil) -> String {
        let style = explicit ?? UserDefaults.standard.string(forKey: "kesedar.display.dateStyle.v1") ?? "system"
        let language = L10n.formattingLocale(for: L10n.currentSelection)
        if style == "system" {
            return date.formatted(.dateTime.day().month(abbreviated ? .abbreviated : .wide).locale(language))
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = style == "iso" ? "yyyy-MM-dd" : "dd.MM.yyyy"
        return formatter.string(from: date)
    }
}


#if DEBUG
enum SettingsFeatureProof {
    static func run() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func day(_ month: Int, _ d: Int, _ h: Int = 12) -> Date {
            cal.date(from: DateComponents(year: 2028, month: month, day: d, hour: h))!
        }
        func check(_ condition: Bool, _ description: String) throws {
            if !condition { throw NSError(domain: "KesedarSettingsProof", code: 1, userInfo: [NSLocalizedDescriptionKey: description]) }
        }
        try check(FinancePeriod.start(day(3, 1), day: 31, calendar: cal) == day(2, 29, 0), "leap-month cap")
        try check(FinancePeriod.move(day(3, 1), by: 1, day: 31, calendar: cal) == day(3, 31, 0), "month movement")
        let installment = Entry(title: "QA one", cents: 300, date: day(1, 20), income: false, installments: 3)
        let split = FinancePeriod.rows([installment], in: day(2, 18), day: 15, calendar: cal)
        try check(split.count == 1 && split[0].date == day(2, 20, 0) && split[0].cents == 100, "no duplicate installment")
        let category = UUID()
        let rule = NativeCategoryRule(pattern: "MAGAZA", category: category)
        try check(NativeCategoryRule.suggestion(for: "Yeni mağaza", rules: [rule]) == category, "case/diacritic match")
        try check(NativeCategoryRule.suggestion(for: "Başka iş", rules: [rule]) == nil, "no unmatched category")
        let lockedTerms: [String: NativeCardTerms] = [
            "Bonus": .init(limit: 20000, cutoffDay: 15, dueDay: 20),
            "Shop&Fly": .init(limit: 30000, cutoffDay: 15, dueDay: 20)
        ]
        let settings = NativeCreditSettings(cards: lockedTerms)
        let now = day(2, 15)
        let notices = KesedarLocalNotices.plan(.init(due: true, statement: true, completed: true, amounts: true),
            entries: [installment], credit: settings, budget: .init(), backupDays: 14, lastBackup: day(1, 20),
            firstOpened: day(1, 1), hidden: true, now: now, calendar: cal, periodDay: 1)
        try check(notices.contains { $0.id.hasPrefix("backup.") }, "backup reminder")
        try check(notices.contains { $0.id.hasPrefix("plan.") }, "final planned installment")
        try check(notices.contains { $0.id.hasSuffix(".Bonus") } &&
                  notices.allSatisfy { $0.body == nil && $0.date > now }, "independent card and private amounts")
        let expenses = [Entry(title: "QA budget", cents: 8200, date: day(2, 13), income: false)]
        let budgets = OverviewOptions(monthlyBudget: 10000)
        let thresholds = KesedarLocalNotices.plan(.init(budget80: true, budget100: true), entries: expenses,
            credit: .init(), budget: budgets, backupDays: 0, lastBackup: nil, firstOpened: now,
            hidden: false, now: now, calendar: cal, periodDay: 1)
        try check(thresholds.count == 1 && thresholds[0].id.hasPrefix("budget80."), "budget threshold without overspend")
        try check(!KesedarLockPolicy.expired(elapsed: .seconds(59), configured: 60) &&
                   KesedarLockPolicy.expired(elapsed: .seconds(60), configured: 60) &&
                   KesedarLockPolicy.expired(elapsed: .zero, configured: 999), "lock deadline")
        let format = KesedarMoneyPresentation(numberStyle: "en", fractions: true, marker: "code")
        try check(format.amount(123456, code: "TRY", scale: 100, digits: 2, locale: Locale(identifier: "tr_TR")) == "TRY\u{00a0}1,234.56",
                  "format presentation")
    }
}
#endif

enum NativeAppearancePrefs {
    static let launchKey = "kesedar.appearance.launch.v1"
    static let paymentKey = "kesedar.appearance.payment.v1"
    static let hapticsKey = "kesedar.appearance.haptics.v1"
    static let launchChoices = [("Özet", "Ana Sayfa"), ("İşlemler", "İşlemler"), ("Kartlar", "Cüzdan"), ("Ayarlar", "Ayarlar")]
    static let noPayment = ""
    static func bank(_ id: UUID) -> String { "account:" + id.uuidString }
    static func credit(_ name: String) -> String { "card:" + name }
    static func funding(_ selection: String, currency: String, accounts: [NativeBankAccount], cards: [CardBrand]) -> (CardBrand?, UUID?) {
        if selection.hasPrefix("account:"), let id = UUID(uuidString: String(selection.dropFirst(8))),
           accounts.contains(where: { $0.id == id && !$0.isArchived && $0.currency == currency }) { return (nil, id) }
        if selection.hasPrefix("card:"), currency == NativeCurrency.primary,
           let card = cards.first(where: { credit($0.rawValue) == selection }) { return (card, nil) }
        return (nil, nil)
    }
}

struct NativeAppearanceSettings: View {
    let skin: MobileSkin
    @Binding var theme: String
    @Binding var launch: String
    @Binding var payment: String
    @Binding var haptics: Bool
    let accounts: [NativeBankAccount]
    let cards: [CardBrand]
    let shortcutNames: [String]
    let periodDay: Int
    let openLayout: () -> Void
    let openShortcuts: () -> Void
    let openFavorites: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var icon = UIApplication.shared.alternateIconName
    @State private var iconError = false

    private let themes = [("Açık", "Aydınlık"), ("Koyu", "Karanlık"), ("Sistem", "Sistem")]
    private var paymentChoices: [(String, String)] {
        [("", L10n.text("Seçili değil")), ("cash.unlinked", L10n.text("Nakit (hesapsız)"))]
        + accounts.filter { !$0.isArchived }.map { (NativeAppearancePrefs.bank($0.id), $0.name) }
        + cards.map { (NativeAppearancePrefs.credit($0.rawValue), $0.rawValue) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let previewGrid = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 9))
                : AnyLayout(HStackLayout(spacing: 8))
            previewGrid {
                ForEach(themes, id: \.0) { key, label in
                    themeOption(key: key, label: label)
                }
            }
            Button(action: openLayout) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.text("Ana sayfa düzeni")).font(KesedarTypography.body(.headline, weight: .bold))
                        Text(L10n.text("Bölümleri canlı önizlemeyle diz")).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.accent)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.forward").foregroundStyle(skin.accent).accessibilityHidden(true)
                }
                .padding(16).frame(minHeight: 76)
                .background(skin.accent.opacity(skin.dark ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 22))
                .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(skin.accent).allowsHitTesting(false) }
            }.buttonStyle(KesedarPress()).accessibilityIdentifier("settings-home-layout")
            group {
                choices("Açılış ekranı", selection: $launch, options: NativeAppearancePrefs.launchChoices.map { ($0.0, L10n.text($0.1)) }, id: "appearance-launch")
                Divider()
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        label("Ay başlangıcı (maaş günü)")
                        Text(L10n.text("Bütçe ve raporları etkiler. Kart ekstreleri ayrı hesaplanır."))
                            .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                    }
                    Spacer(minLength: 4)
                    Text(periodDay.formatted()).foregroundStyle(skin.soft)
                }.padding(.vertical, 8).frame(minHeight: 58).accessibilityIdentifier("appearance-period-readonly")
                Divider()
                choices("Varsayılan ödeme", selection: $payment, options: paymentChoices, id: "appearance-payment")
            }
            group {
                if UIApplication.shared.supportsAlternateIcons {
                    Menu {
                        Button { chooseIcon(nil) } label: { iconLabel("Klasik", selected: icon == nil) }
                        Button { chooseIcon("AppIconSage") } label: { iconLabel("Adaçayı", selected: icon == "AppIconSage") }
                    } label: { row("Uygulama simgesi", L10n.text(icon == nil ? "Klasik" : "Adaçayı"), arrow: true) }
                    .accessibilityIdentifier("appearance-icon")
                } else {
                    row("Uygulama simgesi", L10n.text(icon == nil ? "Klasik" : "Adaçayı"), arrow: false)
                        .accessibilityIdentifier("appearance-icon")
                }
                Divider()
                Toggle(isOn: $haptics) { label("Dokunsal geri bildirim") }.tint(skin.accent)
                    .frame(minHeight: 58).accessibilityIdentifier("appearance-haptics")
            }
            group {
                Button(action: openShortcuts) {
                    row("İşlem kısayolları", shortcutNames.isEmpty ? L10n.text("Aç") : shortcutNames.prefix(2).joined(separator: ", "), arrow: true)
                }.buttonStyle(KesedarPress()).accessibilityIdentifier("native-menu-shortcuts")
                Divider()
                Button(action: openFavorites) {
                    row("Widget favorileri", L10n.text("Seç"), arrow: true)
                }.buttonStyle(KesedarPress()).accessibilityIdentifier("native-menu-widgetSettings")
            }
        }
        .alert(L10n.text("Uygulama simgesi değiştirilemedi."), isPresented: $iconError) { Button("Tamam") {} }
    }

    private func chooseIcon(_ value: String?) {
        guard icon != value else { return }
        Task { @MainActor in
            do { try await UIApplication.shared.setAlternateIconName(value); icon = UIApplication.shared.alternateIconName }
            catch { iconError = true }
        }
    }

    @ViewBuilder private func iconLabel(_ title: String, selected: Bool) -> some View {
        if selected { Label(L10n.text(title), systemImage: "checkmark") }
        else { Text(L10n.text(title)) }
    }

    private func group<Content: View>(@ViewBuilder body: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: body)
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(skin.paper, in: RoundedRectangle(cornerRadius: 22))
    }

    private func label(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarTypography.body(.subheadline, weight: .medium))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func row(_ title: String, _ detail: String, arrow: Bool) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            label(title).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 5) {
                Text(verbatim: detail).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                if arrow { Image(systemName: "chevron.forward").font(.caption2).foregroundStyle(skin.soft).accessibilityHidden(true) }
            }
        }.padding(.vertical, 6).frame(minHeight: 58).contentShape(Rectangle())
    }

    private func choices(_ title: String, selection: Binding<String>, options: [(String, String)], id: String) -> some View {
        Menu {
            ForEach(options, id: \.0) { key, value in
                Button { selection.wrappedValue = key } label: {
                    if key == selection.wrappedValue { Label(value, systemImage: "checkmark") }
                    else { Text(verbatim: value) }
                }
            }
        } label: {
            row(title, options.first { $0.0 == selection.wrappedValue }?.1 ?? options.first?.1 ?? "", arrow: true)
        }.accessibilityIdentifier(id)
    }

    private func themeOption(key: String, label: String) -> some View {
        let selected = theme == key
        return Button { theme = key } label: {
            VStack(spacing: 8) {
                ZStack {
                    if key == "Sistem" {
                        LinearGradient(stops: [.init(color: WidgetPaint.color(0xF4F4F5), location: 0.5),
                                               .init(color: .black, location: 0.5)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    } else { key == "Açık" ? WidgetPaint.color(0xF4F4F5) : .black }
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule().fill(key == "Açık" ? .black.opacity(0.60) : skin.accent).frame(width: 27, height: 4)
                        RoundedRectangle(cornerRadius: 5).fill(skin.accent.opacity(0.42)).frame(height: 22)
                        RoundedRectangle(cornerRadius: 3).fill(skin.accent.opacity(0.22)).frame(height: 8)
                    }.padding(8)
                }.frame(height: 58).clipShape(RoundedRectangle(cornerRadius: 10)).accessibilityHidden(true)
                Text(L10n.text(label)).font(KesedarTypography.body(.footnote, weight: .semibold))
            }
            .padding(7).frame(maxWidth: .infinity, minHeight: 44)
            .background(skin.paper, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? skin.accent : skin.line).allowsHitTesting(false) }
        }.buttonStyle(KesedarPress())
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("appearance-theme-" + (key == "Açık" ? "light" : key == "Koyu" ? "dark" : "system"))
    }
}
