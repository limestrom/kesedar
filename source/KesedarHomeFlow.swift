import SwiftUI
import Charts

enum KesedarHomeSection: String, CaseIterable, Identifiable {
    case classic, timeline, categories, due, recent, card, goal, investment, summary, budget
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: "Klasik Kesedar kartı"
        case .timeline: "Harcama çizgisi"
        case .categories: "Kategori dağılımı"
        case .due: "Yaklaşan ödemeler"
        case .recent: "Son işlemler"
        case .card: "Favori kredi kartı"
        case .goal: "Birikim hedefi"
        case .investment: "Yatırım takibi"
        case .summary: "Finansal özet"
        case .budget: "Bütçe"
        }
    }
    var icon: String {
        switch self {
        case .classic: "wallet.bifold"
        case .timeline: "chart.xyaxis.line"
        case .categories: "chart.pie"
        case .due: "calendar"
        case .recent: "list.bullet"
        case .card: "creditcard"
        case .goal: "banknote"
        case .investment: "chart.line.uptrend.xyaxis"
        case .summary: "chart.bar"
        case .budget: "target"
        }
    }
}

struct KesedarHomeLayout: Codable, Equatable {
    static let storageKey = "kesedar.home.flow.layout.v1"
    // Keep retired identifiers valid in previously saved layouts and backups.
    static func isDashboardSection(_ id: String) -> Bool {
        id != KesedarHomeSection.timeline.rawValue
            && id != KesedarHomeSection.investment.rawValue
            && id != KesedarHomeSection.summary.rawValue
    }
    var dashboardOrder: [String] { order.filter(Self.isDashboardSection) }
    var visibleDashboardCount: Int { dashboardOrder.count(where: visible.contains) }
    var order: [String]
    var visible: Set<String>
    // Separate from legacy order/visibility so older builds can still read the backup.
    var shortcutArrangement: [String]? = nil
    var hiddenShortcuts: Set<String>? = nil

    static func shortcutKey(_ id: UUID) -> String { "quick-" + id.uuidString }
    static func isShortcut(_ id: String) -> Bool {
        id.hasPrefix("quick-") && UUID(uuidString: String(id.dropFirst(6))) != nil
    }
    var validShortcutPlacement: Bool {
        let keys = shortcutArrangement ?? []
        let hidden = hiddenShortcuts ?? []
        let regular = Set(Self.standard.order)
        return keys.count <= regular.count + 20 && Set(keys).count == keys.count
            && keys.allSatisfy { regular.contains($0) || Self.isShortcut($0) }
            && hidden.count <= 20 && hidden.allSatisfy(Self.isShortcut)
    }
    func arranged(_ shortcuts: [String]) -> [String] {
        let regular = dashboardOrder
        let allowed = Set(regular + shortcuts)
        let saved = (shortcutArrangement ?? []).filter(allowed.contains)
        // Migrate existing layouts without moving their first panel or shortcut grid.
        var result = saved.isEmpty ? regular : saved + regular.filter { !saved.contains($0) }
        let missing = shortcuts.filter { !result.contains($0) }
        let putAfter = result.lastIndex(where: Self.isShortcut)
            ?? result.firstIndex(where: visible.contains)
        result.insert(contentsOf: missing, at: putAfter.map { $0 + 1 } ?? 0)
        return result
    }
    func shows(_ id: String) -> Bool {
        Self.isShortcut(id) ? !(hiddenShortcuts ?? []).contains(id) : visible.contains(id)
    }
    mutating func show(_ id: String, _ on: Bool) {
        if Self.isShortcut(id) {
            var next = hiddenShortcuts ?? []
            if on { next.remove(id) } else { next.insert(id) }
            hiddenShortcuts = next.isEmpty ? nil : next
        } else if on { visible.insert(id) }
        else { visible.remove(id) }
    }
    mutating func rearrange(_ value: [String]) {
        var regular = value.filter { !Self.isShortcut($0) }.makeIterator()
        order = order.map { Self.isDashboardSection($0) ? (regular.next() ?? $0) : $0 }
        shortcutArrangement = value.contains(where: Self.isShortcut) ? value : nil
    }
    mutating func pruneShortcuts(_ allowed: Set<String>) {
        if let placed = shortcutArrangement {
            shortcutArrangement = placed.filter { !Self.isShortcut($0) || allowed.contains($0) }
            if shortcutArrangement?.contains(where: Self.isShortcut) != true { shortcutArrangement = nil }
        }
        if let hidden = hiddenShortcuts {
            let remaining = hidden.intersection(allowed)
            hiddenShortcuts = remaining.isEmpty ? nil : remaining
        }
    }
    static let standard = Self(order: KesedarHomeSection.allCases.map(\.rawValue),
        visible: Set([.classic, .categories, .due, .recent].map { (s: KesedarHomeSection) in s.rawValue }))
    static func read(_ raw: String) -> Self {
        guard let v = try? JSONDecoder().decode(Self.self, from: Data(raw.utf8)) else { return .standard }
        let valid = Set(standard.order)
        var seen = Set<String>()
        let order = v.order.filter { valid.contains($0) && seen.insert($0).inserted }
        return .init(order: order + standard.order.filter { !seen.contains($0) }, visible: v.visible.intersection(valid),
                     shortcutArrangement: v.validShortcutPlacement ? v.shortcutArrangement : nil,
                     hiddenShortcuts: v.validShortcutPlacement ? v.hiddenShortcuts : nil)
    }
    var encoded: String {
        guard let data = try? JSONEncoder().encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }
}

enum KesedarHomeFlowAppearance {
    static func canvas(dark: Bool) -> Color { WidgetPaint.color(dark ? 0x000000 : 0xF4F4F1) }
    static func panel(dark: Bool) -> Color { WidgetPaint.color(dark ? 0x121316 : 0xFFFFFF) }
    static func fill(dark: Bool) -> Color { WidgetPaint.color(dark ? 0x1C1E22 : 0xECECE8) }
    static func ink(dark: Bool) -> Color { WidgetPaint.color(dark ? 0xF4F5F6 : 0x101214) }
    static func muted(dark: Bool) -> Color { MobileSkin(dark: dark).soft }
    static func separator(dark: Bool) -> Color { (dark ? Color.white : Color.black).opacity(dark ? 0.08 : 0.07) }
    static func line(dark: Bool) -> Color { WidgetPaint.color(dark ? 0x8BAEF7 : 0x3D6BE0) }
    static func comparison(dark: Bool) -> Color { WidgetPaint.color(dark ? 0xA5ADBA : 0x586577) }
}

struct KesedarHomeTime {
    let days: Int
    let periodDays: Int
    let rows: [Entry]
    let previous: [Int64]
    let current: [Int64]
    let cal: Calendar
    let start: Date
    let previousStart: Date
    let previousDays: Int
    let isFuture: Bool
    let planned: Int64

    var realized: Int64 { current.last ?? 0 }
    var periodTotal: Int64 { realized + planned }

    func comparisonIndex(through index: Int) -> Int { min(previousDays, max(0, min(days, index))) }

    init(month: Date, now: Date, entries: [Entry], prior: [Entry], cal: Calendar = .current, periodDay: Int = FinancePeriod.day) {
        self.cal = cal
        let start = FinancePeriod.start(month, day: periodDay, calendar: cal)
        self.start = start
        let end = FinancePeriod.end(start, day: periodDay, calendar: cal)
        let priorStart = FinancePeriod.move(start, by: -1, day: periodDay, calendar: cal)
        previousStart = priorStart
        previousDays = max(1, cal.dateComponents([.day], from: priorStart, to: start).day ?? 1)
        let monthDays = max(1, cal.dateComponents([.day], from: start, to: end).day ?? 31)
        periodDays = monthDays
        let currentStart = FinancePeriod.start(now, day: periodDay, calendar: cal)
        isFuture = start > currentStart
        let present = start == currentStart
        let elapsed = (cal.dateComponents([.day], from: start, to: cal.startOfDay(for: now)).day ?? 0) + 1
        let limit = isFuture ? 1 : present ? min(monthDays, max(1, elapsed)) : monthDays
        days = limit
        let boundary = cal.date(byAdding: .day, value: limit, to: start) ?? end
        let actualBoundary = isFuture ? start : boundary
        rows = entries.filter { $0.date >= start && $0.date < actualBoundary }
        planned = entries.reduce(0) { $0 + ($1.isExpense && $1.date >= actualBoundary && $1.date < end ? $1.cents : 0) }
        func running(_ values: [Entry], from base: Date) -> [Int64] {
            var sums = [Int64](repeating: 0, count: limit + 1)
            for item in values where item.isExpense {
                let offset = cal.dateComponents([.day], from: base, to: cal.startOfDay(for: item.date)).day ?? -1
                if (0..<limit).contains(offset) { sums[offset + 1] += item.cents }
            }
            for i in 1...limit { sums[i] += sums[i - 1] }
            return sums
        }
        current = running(rows, from: start)
        previous = running(prior, from: priorStart)
    }
    func date(_ index: Int) -> Date {
        cal.date(byAdding: .day, value: max(0, index - 1), to: start) ?? start
    }
    func previousDate(_ index: Int) -> Date {
        cal.date(byAdding: .day, value: min(previousDays, max(1, index)) - 1, to: previousStart) ?? previousStart
    }
    func filtered(_ through: Int?) -> [Entry] {
        guard let through, let boundary = cal.date(byAdding: .day, value: max(1, through), to: start) else { return rows }
        return rows.filter { $0.date < boundary }
    }
}

struct KesedarCurrentMonthBalance {
    static let title = "Bu ayki net"
    let month: Date
    let spent: Int64
    let net: Int64

    init(selectedMonth: Date, rows: [Entry], allEntries: [Entry], now: Date = .now,
         financialPeriod: Bool = false) {
        month = now
        let current = financialPeriod
            ? (FinancePeriod.start(selectedMonth) == FinancePeriod.start(now)
                ? rows : FinancePeriod.rows(allEntries, in: now))
            : (Calendar.current.isDate(selectedMonth, equalTo: now, toGranularity: .month)
                ? rows : InstallmentSchedule.rows(allEntries, in: now))
        let spending = current.reduce(Int64.zero) { $0 + ($1.isExpense ? $1.cents : 0) }
        spent = spending
        net = current.reduce(Int64.zero) { sum, entry in
            sum + (entry.income ? entry.cents : entry.isInvestment ? -entry.cents : 0)
        } - spending
    }
}

/// Read-only presentation data, shared across view updates for the same
/// selected snapshot. Defer each calculation until its panel actually needs it.
final class KesedarHomeVisibleRows {
    private let rows: [Entry]
    init(_ rows: [Entry]) { self.rows = rows }

    lazy var totals = rows.reduce(into: (income: Int64.zero, investment: Int64.zero)) { sum, row in
        if row.income { sum.income += row.cents }
        else if row.isInvestment { sum.investment += row.cents }
    }

    lazy var recent: [Entry] = Array(rows.sorted {
        $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
    }.prefix(5))
}

/// Ledger-derived inputs are prepared by the parent, outside chart and panel animation state.
struct KesedarHomePrepared {
    let rows: [Entry]
    let selected: KesedarHomeTime
    let current: KesedarHomeTime
    let spending: Int64
    let net: Int64
    let todaySpent: Int64
    let visibleRows: KesedarHomeVisibleRows

    init(month: Date, journal: [Entry], now: Date = .now,
         calendar: Calendar = .current, periodDay: Int = FinancePeriod.day) {
        let selectedStart = FinancePeriod.start(month, day: periodDay, calendar: calendar)
        let currentStart = FinancePeriod.start(now, day: periodDay, calendar: calendar)
        func projected(_ date: Date) -> [Entry] {
            FinancePeriod.rows(journal, in: date, day: periodDay, calendar: calendar)
        }
        let selectedRows = projected(selectedStart)
        let selectedPriorStart = FinancePeriod.move(selectedStart, by: -1, day: periodDay, calendar: calendar)
        let selectedPrior = projected(selectedPriorStart)
        rows = selectedRows
        let selection = KesedarHomeTime(month: selectedStart, now: now, entries: selectedRows,
                                       prior: selectedPrior, cal: calendar, periodDay: periodDay)
        selected = selection
        visibleRows = KesedarHomeVisibleRows(selection.rows)

        let currentRows: [Entry]
        if currentStart == selectedStart {
            currentRows = selectedRows
            current = selection
        } else {
            let currentPriorStart = FinancePeriod.move(currentStart, by: -1, day: periodDay, calendar: calendar)
            currentRows = currentStart == selectedPriorStart ? selectedPrior : projected(currentStart)
            let currentPrior = currentPriorStart == selectedStart ? selectedRows : projected(currentPriorStart)
            current = KesedarHomeTime(month: currentStart, now: now, entries: currentRows,
                                      prior: currentPrior, cal: calendar, periodDay: periodDay)
        }

        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)
        var spent: Int64 = 0, nonSpending: Int64 = 0, todayTotal: Int64 = 0
        for row in currentRows {
            if row.isExpense {
                spent += row.cents
                if row.date >= today, let tomorrow, row.date < tomorrow { todayTotal += row.cents }
            } else if row.income { nonSpending += row.cents }
            else if row.isInvestment { nonSpending -= row.cents }
        }
        spending = spent
        net = nonSpending - spent
        todaySpent = todayTotal
    }
}

/// A single in-memory snapshot. Scroll, visibility and animation changes
/// don't change ledger inputs; a new day, period, currency or journal does.
final class KesedarHomePreparationCache {
    private struct Key: Equatable {
        let period: Date
        let today: Date
        let day: Int
        let calendar: Calendar
        let currency: String
    }

    struct Value {
        let journal: [Entry]
        let primary: [Entry]
        let prepared: KesedarHomePrepared
        let currencyTotals: [NativeCurrency.Totals]
    }

    private var key: Key?
    private var source: [Entry] = []
    private var value: Value?

    func prepare(_ entries: [Entry], month: Date, now: Date, periodDay: Int,
                 currency: String, calendar: Calendar = .current) -> Value {
        let next = Key(period: FinancePeriod.start(month, day: periodDay, calendar: calendar),
                       today: calendar.startOfDay(for: now), day: periodDay, calendar: calendar, currency: currency)
        if next == key, source == entries, let value { return value }
        let primary = entries.filter(\.isPrimaryCurrency)
        let journal = currency == NativeCurrency.primary ? primary : entries.filter { $0.currency == currency }
        let totals = primary.count == entries.count ? [] :
            NativeCurrency.totals(FinancePeriod.rows(entries, in: next.period, day: periodDay, calendar: calendar))
        let prepared = KesedarHomePrepared(month: next.period, journal: journal, now: now,
                                          calendar: calendar, periodDay: periodDay)
        let result = Value(journal: journal, primary: primary, prepared: prepared, currencyTotals: totals)
        key = next
        source = entries
        value = result
        return result
    }
}

enum KesedarDonutSweep {
    struct Segment {
        let index: Int
        let start: Double
        let end: Double
    }

    static func segments(_ weights: [Int64]) -> [Segment] {
        let positive = weights.enumerated().filter { $0.element > 0 }
        let sum = positive.reduce(0.0) { $0 + Double($1.element) }
        guard sum.isFinite, sum > 0 else { return [] }
        var progress = 0.0
        return positive.enumerated().compactMap { order, item in
            let start = progress
            let end = order == positive.count - 1 ? 2 * Double.pi :
                min(2 * Double.pi, start + (Double(item.element) / sum) * 2 * Double.pi)
            progress = end
            return start.isFinite && end.isFinite && end > start
                ? Segment(index: item.offset, start: start, end: end) : nil
        }
    }
}

// Animate the drawn path without changing a SwiftUI view's layout or using
// a compositing mask. The capsule's silhouette matches the former width frame.
private struct KesedarHomeProgressFill: Shape {
    var fraction: CGFloat
    let rightToLeft: Bool
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = rect.width * min(1, max(0, fraction))
        guard width > 0, rect.height > 0 else { return Path() }
        let start = rightToLeft ? rect.maxX - width : rect.minX
        return Capsule().path(in: CGRect(x: start, y: rect.minY, width: width, height: rect.height))
    }
}

struct KesedarHomeFlow<RecentRows: View>: View {
    let month: Date
    let prepared: KesedarHomePrepared
    private var rows: [Entry] { prepared.rows }
    private var time: KesedarHomeTime { prepared.selected }
    let allEntries: [Entry]
    let categories: [LedgerCategory]
    let options: OverviewOptions
    let credit: NativeCreditSettings
    let goals: [NativeGoal]
    let displayName: String?
    let skin: MobileSkin
    let loaded: Bool
    @Binding var hidden: Bool
    let periodDay: Int
    let onSelectMonth: (Date) -> Void
    let onCard: () -> Void
    let onRecent: () -> Void
    let onCategories: () -> Void
    let onGoals: () -> Void
    let onBudget: () -> Void
    let recentRows: ([Entry]) -> RecentRows
    let onAllocation: (NativeGoal) -> Void
    var currency: String = NativeCurrency.primary
    var cardAndGoalEntries: [Entry]? = nil
    var backupPrompt: AnyView? = nil
    var quickExpenses: [NativeShortcut] = []
    var quickExpensePanel: (([NativeShortcut], Bool) -> AnyView)? = nil
    var layoutOverride: KesedarHomeLayout? = nil
    var previewSection: KesedarHomeSection? = nil
    var layoutPreviewFocus: KesedarHomePreviewFocus? = nil

    private struct PanelSlot: Identifiable {
        let id: String
        var section: KesedarHomeSection? = nil
        var shortcuts: [NativeShortcut] = []
    }
    private func slots(_ visible: KesedarHomeLayout) -> [PanelSlot] {
        let lookup = Dictionary(uniqueKeysWithValues: quickExpenses.map { (KesedarHomeLayout.shortcutKey($0.id), $0) })
        var panels: [PanelSlot] = []
        for id in visible.arranged(quickExpenses.map { KesedarHomeLayout.shortcutKey($0.id) }) where visible.shows(id) {
            if let shortcut = lookup[id] {
                if let last = panels.indices.last, panels[last].section == nil { panels[last].shortcuts.append(shortcut) }
                else { panels.append(.init(id: id, shortcuts: [shortcut])) }
            } else if let section = KesedarHomeSection(rawValue: id) {
                panels.append(.init(id: id, section: section))
            }
        }
        return panels
    }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReduceMotion = false
    private var reduceMotion: Bool { systemReduceMotion || localReduceMotion }
    @Environment(\.colorScheme) private var scheme
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage(KesedarHomeLayout.storageKey) private var rawLayout = ""
    @ScaledMetric(relativeTo: .largeTitle) private var heroFontSize: CGFloat = 38.25
    @ScaledMetric(relativeTo: .title2) private var heroMinorSize: CGFloat = 19.89
    @ScaledMetric(relativeTo: .title2) private var headerLogoSize: CGFloat = 34
    @State private var showHeroProgress = false
    @State private var donutReveal: Double = 0
    @State private var goalBeat = false
    @State private var goalToken = UUID()
    @State private var showExtras = false

    private let cal = Calendar.current
    private let panelDensity: CGFloat = 0.85
    private func compact(_ value: CGFloat) -> CGFloat { value * panelDensity }
    private var locale: Locale { L10n.formattingLocale(for: L10n.currentSelection) }
    private var layout: KesedarHomeLayout {
        if let layoutOverride { return layoutOverride }
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--qa-v2-panels") {
            let order = ["card", "goal", "budget", "investment", "summary"]
            return KesedarHomeLayout(order: order, visible: Set(order))
        }
        #endif
        return .read(rawLayout)
    }
    private var heroSpent: Int64 { total(rows.filter(\.isExpense)) }
    private var chartColor: Color { KesedarHomeFlowAppearance.line(dark: skin.dark) }
    private var panelSurface: Color { KesedarHomeFlowAppearance.panel(dark: skin.dark) }
    private var panelFill: Color { KesedarHomeFlowAppearance.fill(dark: skin.dark) }
    private var homeInk: Color { KesedarHomeFlowAppearance.ink(dark: skin.dark) }
    private var homeMuted: Color { KesedarHomeFlowAppearance.muted(dark: skin.dark) }
    private var homeLine: Color { KesedarHomeFlowAppearance.separator(dark: skin.dark) }
    private func total(_ items: [Entry]) -> Int64 { items.reduce(0) { $0 + $1.cents } }
    private func amount(_ cents: Int64) -> String { NativeCurrency.display(cents, currency, hidden: hidden) }
    private func liraAmount(_ cents: Int64) -> String { NativeCurrency.display(cents, NativeCurrency.primary, hidden: hidden) }
    private var monthlyCap: Int64? { options.budget(for: currency).monthly }
    private func shortDate(_ date: Date) -> String { KesedarPresentation.date(date) }
    private func animate(_ changes: () -> Void) { withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.72), changes) }
    private func pct(_ fraction: Double) -> String { fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale)) }

    var body: some View {
        if let previewSection {
            homeSection(previewSection, series: prepared.selected)
                .foregroundStyle(homeInk)
        } else {
            dashboard
        }
    }

    private var dashboard: some View {
        let series = prepared.selected
        let panels = slots(layout)
        let firstSection = panels.firstIndex { $0.section != nil }
        let promptIndex = firstSection.map { index in
            panels.indices.contains(index + 1) && panels[index + 1].section == nil ? index + 1 : index
        } ?? panels.indices.last
        // Panels are constructed when needed. No per-panel appearance animations
        // should start while the user is scrolling a newly visible panel into view.
        return LazyVStack(alignment: .leading, spacing: compact(16)) {
            header
            if !loaded {
                ProgressView("Ana sayfa yükleniyor…").frame(maxWidth: .infinity, alignment: .leading)
            } else if panels.isEmpty {
                Text("Ana sayfada görünür bölüm yok. Bölümleri Ayarlar’dan açabilirsin.")
                    .foregroundStyle(skin.soft)
            }
            if loaded {
                ForEach(panels) { panel in
                    let showsPrompt = promptIndex.map { panels[$0].id == panel.id } ?? false
                    if let section = panel.section {
                        if let focus = layoutPreviewFocus {
                            focus.mark(homeSection(section, series: series), id: section.rawValue, color: skin.accent)
                                .id("studio-preview-" + section.rawValue)
                        } else {
                            homeSection(section, series: series).id("home-flow-" + section.rawValue)
                        }
                        if showsPrompt { quickExpensePanel?([], true) }
                    } else {
                        quickExpensePanel?(panel.shortcuts, showsPrompt)
                            .id("home-flow-" + panel.id)
                    }
                    if showsPrompt { backupPrompt }
                }
                if panels.isEmpty { quickExpensePanel?([], true); backupPrompt }
            }
        }
        .frame(maxWidth: 550)
        .frame(maxWidth: .infinity, alignment: .center)
        .foregroundStyle(homeInk)
        .task(id: month) {
            showHeroProgress = reduceMotion
            donutReveal = reduceMotion ? 1 : 0
            guard !reduceMotion else { return }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 1)) { showHeroProgress = true }
            withAnimation(.timingCurve(0.34, 1.3, 0.5, 1, duration: 0.7)) { donutReveal = 1 }
        }
        .onChange(of: selectedGoal?.saved) { old, new in
            guard let old, let new, new > old, !hidden, !reduceMotion else { return }
            let token = UUID()
            goalToken = token
            goalBeat = false
            Task { @MainActor in
                await Task.yield()
                guard goalToken == token else { return }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.42)) { goalBeat = true }
                try? await Task.sleep(for: .milliseconds(630))
                guard goalToken == token else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.46)) { goalBeat = false }
            }
        }
    }

    private func homeSection(_ section: KesedarHomeSection, series: KesedarHomeTime) -> AnyView {
        switch section {
        case .classic: AnyView(classic)
        case .timeline, .investment, .summary: AnyView(EmptyView()) // Legacy backup/layout keys only.
        case .categories: AnyView(panel(section.title, onAll: onCategories) {
            categoryChart(hidden ? [] : breakdown(series.filtered(nil)), cut: nil, series: series)
        })
        case .due: AnyView(panel(section.title) { dues })
        case .recent: AnyView(panel(section.title, onAll: onRecent) { recent(prepared.visibleRows.recent) })
        case .card: AnyView(favoriteCard)
        case .goal: AnyView(goal)
        case .budget: AnyView(budget)
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .center, spacing: 8) {
                    homeWordmark.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 5)
                    homeTools.fixedSize(horizontal: true, vertical: false)
                }
                homeToday
            }
            VStack(alignment: .leading, spacing: 3) {
                homeWordmark
                homeToday
                HStack { Spacer(minLength: 0); homeTools }
            }
        }.padding(.horizontal, 4).padding(.bottom, 2)
    }

    private var homeToday: some View {
        let today = Date.now
        let date = today.formatted(.dateTime.weekday(.wide).locale(locale)) + ", " +
            today.formatted(.dateTime.day().month(.wide).locale(locale))
        return Text(date)
            .font(KesedarTypography.body(.footnote, weight: .medium))
            .foregroundStyle(homeMuted)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("kesedar-home-today")
    }

    private var homeWordmark: some View {
        HStack(alignment: .center, spacing: 7) {
            Circle().fill(WidgetPaint.color(0xFF8126))
                .frame(width: 8, height: 8).accessibilityHidden(true)
            Text(verbatim: "kesedar")
                .font(NativeTypeface.font(5, size: 34, relativeTo: .title2,
                                          fallback: .system(size: headerLogoSize, weight: .semibold, design: .serif)))
                .foregroundStyle(homeInk)
                .frame(minHeight: MobileGlassButton.minimumHeight)
                .accessibilityIdentifier("kesedar-home-logo")
                .accessibilityAddTraits(.isHeader)
        }
    }

    private var homeTools: some View {
        KesedarHeaderControls(hidden: $hidden, month: month, periodDay: periodDay, skin: skin, prefix: "home",
                              onHide: {}, onOpen: {}, onSelect: onSelectMonth)
    }

    private func panel<Content: View>(_ title: String, onAll: (() -> Void)? = nil, @ViewBuilder _ body: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        return VStack(alignment: .leading, spacing: compact(8)) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.text(title)).font(KesedarHeading.font(.title3)).accessibilityAddTraits(.isHeader)
                if let onAll {
                    Spacer(minLength: 0)
                    Button("Tümü", action: onAll).buttonStyle(MobileGlassButton(skin: skin))
                }
            }
            body()
        }
        .padding(.horizontal, 18).padding(.vertical, compact(20))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if skin.dark { shape.fill(panelSurface) }
            else { shape.fill(panelSurface.shadow(.drop(color: .black.opacity(0.085), radius: 12, x: 0, y: 5))) }
        }
        .overlay { shape.strokeBorder(skin.dark ? homeLine : .clear, lineWidth: 1).allowsHitTesting(false) }
    }

    private var heroTint: Color { WidgetPaint.color(0xD6D8F0) }
    private var heroBlue: Color { WidgetPaint.color(0x8BAEF7) }

    private var classic: some View {
        let elapsed = prepared.selected
        let label = elapsed.start.formatted(.dateTime.month(.wide).year().locale(locale)).capitalized(with: locale)
        let elapsedSpent = elapsed.realized
        let totals = prepared.visibleRows.totals
        let used = monthlyCap.map { Double(elapsedSpent) / Double(max(1, $0)) }
        let border = RoundedRectangle(cornerRadius: 25)
        return VStack(alignment: .leading, spacing: 0) {
            classicHeading(period: label)
            heroAmount(elapsedSpent)
                .padding(.top, 2).accessibilityIdentifier("home-spending-value")
            if let cap = monthlyCap, let used, !hidden {
                Capsule().fill(heroBlue.opacity(0.22)).overlay(alignment: .leading) {
                    KesedarHomeProgressFill(fraction: (showHeroProgress || reduceMotion) ? CGFloat(used) : 0,
                                            rightToLeft: layoutDirection == .rightToLeft)
                        .fill(heroBlue)
                }.frame(height: compact(8)).padding(.top, compact(16)).padding(.bottom, compact(14))
                    .accessibilityHidden(true)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom) {
                        heroMetric(cap >= elapsedSpent ? "Kalan bütçe" : "Bütçe aşımı", amount(abs(cap - elapsedSpent)), emphasized: true).fixedSize()
                        Spacer(minLength: 7)
                        useBadge(used).fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 7) {
                        heroMetric(cap >= elapsedSpent ? "Kalan bütçe" : "Bütçe aşımı", amount(abs(cap - elapsedSpent)), emphasized: true)
                        useBadge(used)
                    }
                }
            }
            Rectangle().fill(heroBlue.opacity(0.22)).frame(height: 1)
                .padding(.top, compact(14)).padding(.bottom, compact(9))
                .accessibilityHidden(true)
            let items = [
                ("income", "Gelir", totals.income),
                ("expense", "Harcama", elapsedSpent),
                ("investment", "Yatırım", totals.investment)
            ]
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items, id: \.0) { item in
                        classicTotal(item.0, title: item.1, cents: item.2)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(items, id: \.0) { item in
                        classicTotal(item.0, title: item.1, cents: item.2)
                    }
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, compact(24) - 3.2).padding(.bottom, compact(20) - 3.2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background {
            // Shadow the opaque rounded silhouette rather than compositing the
            // gradient, text and changing progress together on every scroll.
            border.fill(LinearGradient(colors: [WidgetPaint.color(0x1E1C4B), WidgetPaint.color(0x313889)],
                                       startPoint: .top, endPoint: .bottom)
                .shadow(.drop(color: WidgetPaint.color(0x1E1C4B).opacity(skin.dark ? 0.38 : 0.30),
                              radius: 15, x: 0, y: 13)))
        }
        .overlay { border.strokeBorder(WidgetPaint.color(0x8497F4).opacity(0.45), lineWidth: 1).allowsHitTesting(false) }
    }

    private func classicHeading(period: String) -> some View {
        let currentPeriod = FinancePeriod.start(.now, day: periodDay, calendar: cal)
        let title = Text(L10n.text(time.start == currentPeriod ? "Bu ayki harcama" : "Seçili ay harcaması"))
            .font(KesedarTypography.body(.subheadline))
            .foregroundStyle(heroTint)
            .accessibilityIdentifier("home-classic-spending-title")
        let badge = Text(period)
            .font(KesedarTypography.body(.caption, weight: .semibold))
            .foregroundStyle(heroTint)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(heroTint.opacity(0.14), in: Capsule())
            .accessibilityIdentifier("home-classic-period")
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                title.fixedSize()
                Spacer(minLength: 0)
                badge.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title.fixedSize(horizontal: false, vertical: true)
                badge.fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func classicTotal(_ id: String, title: String, cents: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(title)).font(KesedarTypography.body(.caption2)).foregroundStyle(heroTint)
            Text(amount(cents)).font(KesedarNumberFont.font(.caption)).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("home-classic-total-" + id)
    }

    private func heroAmount(_ cents: Int64) -> some View {
        let rendered = amount(cents)
        let settings = KesedarMoneyPresentation.current
        let displayLocale: Locale
        switch settings.numberStyle {
        case "tr": displayLocale = Locale(identifier: "tr_TR")
        case "en": displayLocale = Locale(identifier: "en_US")
        case "fr": displayLocale = Locale(identifier: "fr_FR")
        default: displayLocale = locale
        }
        let digits = NativeCurrency.digits(currency)
        var suffixIndex = rendered.endIndex
        if !hidden, settings.fractions, digits > 0, let separator = displayLocale.decimalSeparator,
           let candidate = rendered.range(of: separator, options: .backwards),
           rendered[candidate.upperBound...].prefix(while: \.isWholeNumber).count == digits {
            suffixIndex = candidate.lowerBound
        }
        let prefixIndex = rendered.hasPrefix("₺") ? rendered.index(after: rendered.startIndex) : rendered.startIndex
        let typography = NativeTypeface.font(5, size: compact(45), relativeTo: .largeTitle,
            fallback: .system(size: heroFontSize, weight: .bold)).monospacedDigit()
        let minor = NativeTypeface.font(5, size: compact(23.4), relativeTo: .title2,
            fallback: .system(size: heroMinorSize, weight: .semibold)).monospacedDigit()
        let pieces = prefixIndex <= suffixIndex
            ? Text(String(rendered[..<prefixIndex])).font(minor).foregroundColor(heroTint)
              + Text(String(rendered[prefixIndex..<suffixIndex])).font(typography)
              + Text(String(rendered[suffixIndex...])).font(minor).foregroundColor(heroTint)
            : Text(rendered).font(typography)
        return pieces.lineLimit(1).minimumScaleFactor(0.50)
            .accessibilityLabel(Text(verbatim: rendered))
    }

    private func heroMetric(_ title: String, _ value: String, emphasized: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(title)).font(KesedarTypography.body(emphasized ? .subheadline : .caption2)).foregroundStyle(heroTint)
            Text(value).font(emphasized ? KesedarTypography.heading(.title2) : KesedarNumberFont.font(.caption)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }
    private func useBadge(_ used: Double) -> some View {
        Text(pct(used) + " " + L10n.text("kullanıldı"))
            .font(KesedarTypography.body(.subheadline, weight: .semibold))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(heroBlue.opacity(0.20), in: Capsule())
    }
    private func rangeLabel(_ series: KesedarHomeTime, _ index: Int) -> String {
        let first = series.date(1)
        let last = series.date(index)
        let endLabel = KesedarPresentation.date(last, abbreviated: false)
        guard index > 1 else { return endLabel }
        if cal.isDate(first, equalTo: last, toGranularity: .month) {
            return first.formatted(.dateTime.day().locale(locale)) + "–" + endLabel
        }
        return KesedarPresentation.date(first) + " – " + endLabel
    }

    private struct CategoryLine: Identifiable {
        let id: String
        let label: String
        let cents: Int64
        let color: Color
        let symbol: String
    }
    private func breakdown(_ filtered: [Entry]) -> [CategoryLine] {
        let byID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        let colors = TransactionCategoryColors.tones(for: categories, dark: scheme == .dark)
        return Dictionary(grouping: filtered.filter(\.isExpense), by: \.categoryID).map { id, values in
            CategoryLine(id: id?.uuidString ?? "none", label: id.flatMap { byID[$0]?.name } ?? L10n.text("Kategorisiz"),
                         cents: total(values), color: id.flatMap { colors[$0] } ?? skin.soft,
                         symbol: id.flatMap { byID[$0]?.transactionSymbol } ?? "ellipsis")
        }.filter { $0.cents > 0 }.sorted {
            $0.cents == $1.cents ? $0.label.localizedStandardCompare($1.label) == .orderedAscending : $0.cents > $1.cents
        }
    }
    @ViewBuilder private func categoryChart(_ list: [CategoryLine], cut: Int?, series: KesedarHomeTime) -> some View {
        let sum = list.reduce(Int64(0)) { $0 + $1.cents }
        if hidden {
            Text("Dağılım tutar gizliliği açıkken gösterilmez.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        } else if list.isEmpty {
            Text("Seçili aralıkta harcama yok.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        } else {
            Text(rangeLabel(series, cut ?? series.days)).font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
            VStack(alignment: .leading, spacing: 10) {
                donut(list, total: sum).frame(width: compact(168), height: compact(168))
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                legend(list, sum: sum)
            }.accessibilityIdentifier("home-category-donut")
        }
    }
    private func donut(_ list: [CategoryLine], total sum: Int64) -> some View {
        let segments = KesedarDonutSweep.segments(list.map(\.cents))
        // This chart is a finite annular composition, not an interpolation between changing
        // mark counts. Drawing the slices directly avoids a Swift Charts assertion when the
        // first edit adds a second category while the home view is on screen.
        return ZStack {
            Circle().stroke(panelFill, lineWidth: compact(21.84)).padding(compact(16.8))
            KesedarHomeDonutCanvas(segments: segments, colors: list.map(\.color),
                                   fraction: reduceMotion ? 1 : donutReveal)
            VStack(spacing: 2) {
                Text("Toplam").font(KesedarTypography.body(.caption)).foregroundStyle(homeMuted)
                Text(amount(sum)).font(KesedarTypography.heading(.headline)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.5).padding(.horizontal, compact(34))
            }.allowsHitTesting(false)
        }.accessibilityElement(children: .ignore).accessibilityLabel(L10n.text("Toplam"))
            .accessibilityValue(amount(sum))
    }
    private func legend(_ list: [CategoryLine], sum: Int64) -> some View {
        let shown = showExtras ? list : Array(list.prefix(5))
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(shown) { item in
                if item.id != shown.first?.id { homeLine.frame(height: 1).accessibilityHidden(true) }
                let ratio = Double(item.cents) / Double(max(1, sum))
                HStack(spacing: 12) {
                    Image(systemName: item.symbol).font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(item.color).frame(width: 40, height: 40)
                        .background(item.color.opacity(0.15), in: RoundedRectangle(cornerRadius: 13))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.label).font(KesedarTypography.body(.subheadline, weight: .semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Capsule().fill(panelFill).overlay(alignment: .leading) {
                            Capsule().fill(item.color)
                                .scaleEffect(x: max(0, min(1, ratio)), y: 1, anchor: .leading)
                        }.frame(height: 5).accessibilityHidden(true)
                            .animation(reduceMotion ? nil : KesedarMotion.progress, value: ratio)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(amount(item.cents)).font(KesedarNumberFont.font(.subheadline)).monospacedDigit()
                        Text(pct(ratio)).font(KesedarTypography.body(.caption)).foregroundStyle(homeMuted)
                    }.fixedSize(horizontal: false, vertical: true)
                }.frame(minHeight: compact(60)).padding(.vertical, 3).accessibilityElement(children: .combine)
            }
            if list.count > 5 {
                Button(showExtras ? "Daha az göster" : "Tüm kategoriler (\(list.count))") {
                    animate { showExtras.toggle() }
                }.font(KesedarTypography.body(.caption, weight: .semibold)).frame(minHeight: 44)
            }
        }
    }

    private struct Due: Identifiable {
        var id: String
        var name: String
        var date: Date
        var payable: Int64?
        var overdue: Int64?
    }
    private func cardKey(_ card: String) -> String {
        credit.settingsKey(for: card)
    }
    private var upcoming: [Due] {
        var seen = Set<String>()
        return credit.trackedCardNames.compactMap { card in
            let key = cardKey(card)
            guard seen.insert(key).inserted,
                  let timing = credit.paymentTiming(for: card, entries: cardAndGoalEntries ?? allEntries) else { return nil }
            return Due(id: key, name: key, date: timing.nextDue, payable: timing.estimatedNextPayable,
                       overdue: timing.estimatedOverdue)
        }.sorted {
            let left = ($0.overdue ?? 0) > 0, right = ($1.overdue ?? 0) > 0
            return left != right ? left : ($0.date == $1.date ? $0.name < $1.name : $0.date < $1.date)
        }
    }
    @ViewBuilder private var dues: some View {
        let top = Array(upcoming.prefix(2))
        if top.isEmpty { Text("Henüz kart ödeme tarihi eklenmedi.").font(KesedarTypography.body(.subheadline)).foregroundStyle(homeMuted) }
        ForEach(top) { row in
            if row.id != top.first?.id { homeLine.frame(height: 1).accessibilityHidden(true) }
            let remainingDays = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: row.date).day ?? 0
            HStack(spacing: 12) {
                VStack(spacing: 2) {
                    Text(row.date.formatted(.dateTime.day().locale(locale))).font(KesedarTypography.body(.headline, weight: .bold)).monospacedDigit()
                    Text(row.date.formatted(.dateTime.month(.abbreviated).locale(locale)).uppercased(with: locale))
                        .font(KesedarTypography.body(.caption2, weight: .bold)).foregroundStyle(homeMuted).lineLimit(1).minimumScaleFactor(0.7)
                }.frame(width: 46, height: compact(50)).background(panelFill, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).font(KesedarTypography.body(.subheadline, weight: .semibold))
                    Text(remainingDays == 0 ? "Son ödeme bugün" : "Son ödemeye \(remainingDays) gün")
                        .font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
                    if let overdue = row.overdue, overdue > 0 {
                        Text(L10n.interpolate("Tahmini gecikmiş borç: {0}", [liraAmount(overdue)]))
                            .font(KesedarTypography.body(.caption)).foregroundStyle(homeMuted)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if let payable = row.payable { Text(liraAmount(payable)).font(KesedarNumberFont.font(.subheadline)).monospacedDigit() }
            }.frame(minHeight: compact(60))
                .accessibilityElement(children: .combine)
        }
    }
    @ViewBuilder private func recent(_ list: [Entry]) -> some View {
        if list.isEmpty { Text("Seçili aralıkta işlem yok.").font(KesedarTypography.body(.subheadline)).foregroundStyle(homeMuted) }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                recentRows(list)
            }
        }
    }
    private var favoriteCard: some View {
        let brand = options.favoriteCard.flatMap(CardBrand.init(rawValue:))
        let status = brand.flatMap { credit.status(for: $0.rawValue, entries: cardAndGoalEntries ?? allEntries) }
        let fraction = hidden ? nil : status.flatMap { s in
            s.available.map { max(0, Double(s.limit - $0) / Double(s.limit)) }
        }
        let due = brand.flatMap { brand in upcoming.first { $0.id == cardKey(brand.rawValue) } }
        let detail = brand.map { brand in
            [brand.rawValue, due.map { L10n.text("Son ödeme") + " " + shortDate($0.date) }]
                .compactMap { $0 }.joined(separator: " · ")
        }
        return Button(action: onCard) {
            VStack(alignment: .leading, spacing: compact(14)) {
                referenceHeader("Favori kart", detail: detail, chevron: true)
                if let brand {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: compact(16)) { favoriteFace(brand); favoriteUsage(fraction) }
                        VStack(alignment: .leading, spacing: 10) { favoriteFace(brand); favoriteUsage(fraction) }
                    }
                } else {
                    Text("Favori kredi kartı seçilmedi.").font(KesedarTypography.body(.subheadline)).foregroundStyle(homeMuted)
                }
            }.modifier(KesedarReferencePanel(skin: skin, padding: compact(18))).contentShape(Rectangle())
        }.buttonStyle(KesedarPress(scale: 0.98)).accessibilityIdentifier("home-favorite-card")
    }

    private func favoriteFace(_ brand: CardBrand) -> some View {
        KesedarV2CardFace(brand: brand, compact: true, appearance: credit.cards[brand.rawValue]?.appearance).frame(width: compact(150))
    }

    private func favoriteUsage(_ fraction: Double?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Limit kullanımı").font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
            prominent(fraction.map(pct) ?? "—")
            progress(fraction, tint: chartColor)
        }.frame(minWidth: 82, maxWidth: .infinity, alignment: .leading)
    }

    private var selectedGoal: NativeGoal? {
        if let id = options.selectedGoal, let item = goals.first(where: { $0.id == id && !$0.closed }) { return item }
        return goals.first { !$0.closed }
    }

    private var goal: some View {
        VStack(alignment: .leading, spacing: compact(10)) {
            Button(action: onGoals) {
                VStack(alignment: .leading, spacing: compact(14)) {
                    referenceHeader("Birikim hedefi", detail: selectedGoal?.title, chevron: true)
                    if let target = selectedGoal {
                        let ratio = hidden ? nil : Double(target.saved) / Double(max(1, target.target))
                        HStack(spacing: compact(14)) {
                            KesedarV2Piggy(fraction: ratio ?? 0, skin: skin, reduceMotion: reduceMotion)
                                .frame(width: compact(110), height: compact(88))
                                .scaleEffect(goalBeat && !hidden ? 1.12 : 1)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                prominent(liraAmount(target.saved))
                                Text(L10n.text("Hedef") + " " + liraAmount(target.target) + (ratio.map { " · " + pct($0) } ?? ""))
                                    .font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        Text("Henüz açık birikim hedefin yok.").font(KesedarTypography.body(.subheadline)).foregroundStyle(homeMuted)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(KesedarPress(scale: 0.98)).accessibilityIdentifier("home-reference-goal")
            if let target = selectedGoal, (cardAndGoalEntries ?? allEntries).contains(where: \.isInvestment), !hidden {
                Button("Kumbaraya ayır", systemImage: "arrow.down.circle") { onAllocation(target) }
                    .buttonStyle(MobileGlassButton(skin: skin)).accessibilityHint("Kayıtlı yatırımdan hedefe ayırır; para transferi yapmaz")
            }
        }.modifier(KesedarReferencePanel(skin: skin, padding: compact(18)))
    }

    private var budget: some View {
        let left = monthlyCap.map { $0 - heroSpent }
        let ratio = hidden ? nil : monthlyCap.map { Double(heroSpent) / Double(max(1, $0)) }
        let series = time
        let daysLeft = max(1, series.periodDays - series.days)
        let current = series.start == FinancePeriod.start(.now, day: periodDay, calendar: cal)
        let end = FinancePeriod.end(series.start, day: periodDay, calendar: cal)
        let lastDay = cal.date(byAdding: .day, value: -1, to: end) ?? series.start
        let periodLabel = L10n.text("Bütçe dönemi") + " · " +
            KesedarPresentation.date(series.start) + " – " + KesedarPresentation.date(lastDay)
        let daily = current && !hidden ? left.map { L10n.text("Günlük ort.") + " " + amount(max(0, $0) / Int64(daysLeft)) } : nil
        let tint = !hidden && (left ?? 0) < 0 ? WidgetPaint.color(skin.dark ? 0xF08A86 : 0xB42318) : chartColor
        return Button(action: onBudget) {
            VStack(alignment: .leading, spacing: compact(14)) {
                referenceHeader("Bütçe durumu", detail: daily, chevron: true)
                Text(verbatim: periodLabel)
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("home-budget-period-range")
                if let left {
                    HStack(spacing: compact(16)) {
                        budgetRing(ratio, tint: tint)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(!hidden && left < 0 ? "Bütçe aşımı" : "Kalan").font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
                            prominent(amount(left))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Text("Aylık bütçe tanımlanmadı.").font(KesedarTypography.body(.subheadline)).foregroundStyle(homeMuted)
                }
            }.modifier(KesedarReferencePanel(skin: skin, padding: compact(18))).contentShape(Rectangle())
        }.buttonStyle(KesedarPress(scale: 0.98)).accessibilityIdentifier("home-reference-budget")
    }

    private func budgetRing(_ ratio: Double?, tint: Color) -> some View {
        let width = compact(8)
        return ZStack {
            Circle().strokeBorder(panelFill, lineWidth: width)
            if let ratio {
                Circle().trim(from: 0, to: min(1, max(0, ratio)))
                    .stroke(tint, style: StrokeStyle(lineWidth: width, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(width / 2)
            }
            Text(ratio.map(pct) ?? "—").font(KesedarTypography.body(.subheadline, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.67).padding(width)
        }.frame(width: compact(84), height: compact(84))
            .accessibilityElement(children: .ignore).accessibilityLabel("Bütçe kullanımı")
            .accessibilityValue(ratio.map(pct) ?? "—")
    }

    private func referenceHeader(_ title: String, detail: String? = nil, chevron: Bool = false) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(title)).font(KesedarHeading.font(.title3)).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted) }
            }
            Spacer(minLength: 4)
            if chevron { Image(systemName: "chevron.forward").font(.subheadline).foregroundStyle(homeMuted).accessibilityHidden(true) }
        }
    }

    private func prominent(_ value: String) -> some View {
        Text(value).font(KesedarTypography.body(.title2, weight: .bold))
            .monospacedDigit().lineLimit(2).minimumScaleFactor(0.7)
    }

    private func progress(_ fraction: Double?, tint: Color) -> some View {
        GeometryReader { geo in
            Capsule().fill(panelFill).overlay(alignment: .leading) {
                if let fraction { Capsule().fill(tint).frame(width: geo.size.width * min(1, max(0, fraction))) }
            }
        }.frame(height: 5).accessibilityHidden(true)
    }

}

struct KesedarV2Piggy: View {
    var fraction: Double
    let skin: MobileSkin
    let reduceMotion: Bool

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 200, size.height / 160)
            let ox = (size.width - 200 * scale) / 2, oy = (size.height - 160 * scale) / 2
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * scale, y: oy + y * scale) }
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(origin: point(x, y), size: CGSize(width: w * scale, height: h * scale))
            }
            let outline = Path(ellipseIn: rect(26, 34, 140, 104))
            context.fill(outline, with: .color(skin.fill))
            if fraction > 0 {
                var fill = context
                fill.clip(to: outline)
                let top = 34 + CGFloat(1 - min(1, max(0, fraction))) * 104
                fill.fill(Path(rect(20, top, 170, 106)), with: .color(skin.accent.opacity(0.38)))
            }
            let details = Path { p in
                func stroke(_ x: CGFloat, _ y: CGFloat, _ u: CGFloat, _ v: CGFloat) {
                    p.move(to: point(x, y)); p.addLine(to: point(u, v))
                }
                stroke(60, 42, 54, 20); p.addLine(to: point(80, 34))
                p.addRoundedRect(in: rect(152, 74, 26, 22), cornerSize: CGSize(width: 9 * scale, height: 9 * scale))
                stroke(62, 132, 62, 150); stroke(124, 132, 124, 150)
                p.move(to: point(28, 80))
                p.addCurve(to: point(20, 64), control1: point(14, 78), control2: point(12, 66))
            }
            let ink = GraphicsContext.Shading.color(skin.ink)
            let stroke = StrokeStyle(lineWidth: 3.2 * scale, lineCap: .round, lineJoin: .round)
            context.stroke(outline, with: ink, style: stroke)
            context.stroke(details, with: ink, style: stroke)
            for x: CGFloat in [160, 170] { context.fill(Path(ellipseIn: rect(x - 2, 83, 4, 4)), with: ink) }
            context.fill(Path(ellipseIn: rect(125, 67, 6, 6)), with: ink)
            var slot = Path(); slot.move(to: point(82, 36)); slot.addLine(to: point(114, 36))
            context.stroke(slot, with: ink, style: StrokeStyle(lineWidth: 4.5 * scale, lineCap: .round))
        }.animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: fraction)
    }
}

private struct KesedarHomeDonutCanvas: View, Animatable {
    let segments: [KesedarDonutSweep.Segment]
    let colors: [Color]
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }
    var body: some View {
        Canvas { context, size in
            let progress = min(1, max(0, fraction))
            let radius = min(size.width, size.height) * 0.4
            guard radius.isFinite, radius > 0, progress > 0 else { return }
            let width = radius * 0.325
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            for segment in segments where colors.indices.contains(segment.index) {
                let span = segment.end - segment.start
                let gap = segments.count > 1 ? min(1.2 / Double(radius), span * 0.24) : 0
                let start = segment.start - .pi / 2 + gap
                let end = start + (span - gap * 2) * progress
                guard end > start else { continue }
                let slice = Path { p in
                    if segments.count == 1 && progress == 1 {
                        p.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius,
                                                width: radius * 2, height: radius * 2))
                    } else {
                        p.addArc(center: center, radius: radius, startAngle: .radians(start), endAngle: .radians(end), clockwise: false)
                    }
                }
                context.stroke(slice, with: .color(colors[segment.index]), lineWidth: width)
            }
        }.accessibilityHidden(true)
    }
}

struct KesedarSpendingLinePanel: View {
    let series: KesedarHomeTime
    let now: Date
    let periodDay: Int
    let currency: String
    let hidden: Bool
    let skin: MobileSkin

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReduceMotion = false
    @State private var selectedDay: Int?
    @State private var drawLine = false
    @State private var chartPulse = 0
    private var reduceMotion: Bool { systemReduceMotion || localReduceMotion }
    private var cal: Calendar { series.cal }
    private var locale: Locale { L10n.formattingLocale(for: L10n.currentSelection) }
    private var chartColor: Color { KesedarHomeFlowAppearance.line(dark: skin.dark) }
    private var chartCompare: Color { KesedarHomeFlowAppearance.comparison(dark: skin.dark) }
    private var panelSurface: Color { KesedarHomeFlowAppearance.panel(dark: skin.dark) }
    private var homeMuted: Color { KesedarHomeFlowAppearance.muted(dark: skin.dark) }
    private var homeLine: Color { KesedarHomeFlowAppearance.separator(dark: skin.dark) }
    private func amount(_ value: Int64) -> String { NativeCurrency.display(value, currency, hidden: hidden) }
    private func trendDelta(_ delta: Int64) -> String {
        (delta > 0 ? "▲ " : delta < 0 ? "▼ " : "") + amount(abs(delta))
    }
    private func animate(_ changes: () -> Void) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.72), changes)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        let cut = selectedDay.map { min(series.days, max(1, $0)) }
        VStack(alignment: .leading, spacing: 6.8) {
            Text(L10n.text("Harcama")).font(KesedarHeading.font(.title3)).accessibilityAddTraits(.isHeader)
            timeline(series, cut: cut)
        }
        .padding(.horizontal, 18).padding(.vertical, 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(KesedarHomeFlowAppearance.ink(dark: skin.dark))
        .background(panelSurface, in: shape)
        .overlay { shape.strokeBorder(skin.dark ? homeLine : .clear, lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(skin.dark ? 0 : 0.085), radius: 12, x: 0, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-analysis-spending-line")
        .task(id: series.start) {
            selectedDay = nil
            drawLine = reduceMotion
            guard !reduceMotion else { return }
            do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            withAnimation(.timingCurve(0.3, 0.7, 0.3, 1, duration: 1.1)) { drawLine = true }
        }
    }

    @ViewBuilder private func timeline(_ series: KesedarHomeTime, cut: Int?) -> some View {
        let index = cut ?? series.days
        let paired = series.comparisonIndex(through: index)
        let active = series.current[index], prior = series.previous[paired]
        if hidden {
            Text("Grafik tutar gizliliği açıkken gösterilmez.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        } else if series.isFuture {
            Text(L10n.text("Bu dönem henüz başlamadı.")).font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        } else {
            Text(L10n.text("Günü seçmek için grafikte gezinin")).font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
            timeLabel(series, index, active)
            gapLabel(series.current[paired], prior, days: paired)
            if series.current.last == 0 && series.previous.last == 0 {
                Text("Bu dönem henüz harcama kaydı yok.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            } else {
                KesedarHomeLinePlot(series: series, day: cut, color: chartColor, soft: homeMuted, line: homeLine,
                    comparisonColor: chartCompare, panel: panelSurface, currency: currency,
                    reveal: drawLine || reduceMotion, pulse: chartPulse, selection: setDay)
                    .environment(\.layoutDirection, .leftToRight)
                HStack(spacing: 12) {
                    Label(L10n.text("Seçili dönem"), systemImage: "minus").foregroundStyle(chartColor)
                    Label(L10n.text("Önceki dönem"), systemImage: "ellipsis").foregroundStyle(chartCompare)
                }.font(KesedarTypography.body(.caption2)).accessibilityHidden(true)
                HStack(spacing: 7) {
                    Button { setDay(max(1, index - 1)) } label: { Image(systemName: "chevron.left").frame(minWidth: 22) }
                        .buttonStyle(MobileGlassButton(skin: skin)).accessibilityLabel("Önceki gün").disabled(index <= 1)
                    Button { setDay(min(series.days, index + 1)) } label: { Image(systemName: "chevron.right").frame(minWidth: 22) }
                        .buttonStyle(MobileGlassButton(skin: skin)).accessibilityLabel("Sonraki gün").disabled(index >= series.days)
                    Spacer(minLength: 0)
                    Button("Tümü") { animate { selectedDay = nil } }.buttonStyle(MobileGlassButton(skin: skin)).disabled(cut == nil)
                }
                if let estimate = projection(series) {
                    (Text(L10n.text("Ay sonu tahmini") + ": ").font(KesedarTypography.body(.caption))
                     + Text(amount(estimate)).font(KesedarNumberFont.font(.caption)))
                        .foregroundStyle(skin.soft)
                }
            }
        }
    }
    private func setDay(_ n: Int) {
        guard selectedDay != n else { return }
        selectedDay = n
        chartPulse += 1
    }
    private func timeLabel(_ series: KesedarHomeTime, _ index: Int, _ amountCents: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(amount(amountCents)).font(KesedarTypography.heading(.title, weight: .bold)).monospacedDigit()
                .accessibilityIdentifier("home-trend-actual")
            Text(L10n.interpolate("Gerçekleşen · {0}", [rangeLabel(series, index)])).font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted)
                .accessibilityIdentifier("home-trend-range")
        }
    }
    private func gapLabel(_ actual: Int64, _ prior: Int64, days: Int) -> some View {
        if prior == 0 { return Text(L10n.text("Geçen ay karşılaştırması yok")).font(KesedarTypography.body(.footnote)).foregroundStyle(homeMuted) }
        let priorLabel = L10n.interpolate("İki dönemin ilk {0} günü", [days.formatted(.number.locale(locale))])
        return (Text(priorLabel + " ").font(KesedarTypography.body(.footnote)).foregroundColor(homeMuted)
                + Text(amount(prior) + " · ").font(KesedarNumberFont.font(.footnote)).foregroundColor(homeMuted)
                + Text(trendDelta(actual - prior)).font(KesedarNumberFont.font(.footnote)).foregroundColor(skin.accent))
    }
    private func rangeLabel(_ series: KesedarHomeTime, _ index: Int) -> String {
        let first = series.date(1)
        let last = series.date(index)
        let endLabel = KesedarPresentation.date(last, abbreviated: false)
        guard index > 1 else { return endLabel }
        if cal.isDate(first, equalTo: last, toGranularity: .month) {
            return first.formatted(.dateTime.day().locale(locale)) + "–" + endLabel
        }
        return KesedarPresentation.date(first) + " – " + endLabel
    }
    private func projection(_ series: KesedarHomeTime) -> Int64? {
        guard series.start == FinancePeriod.start(now, day: periodDay, calendar: series.cal),
              series.days >= 5, series.days < series.periodDays, let spent = series.current.last, spent > 0 else { return nil }
        let result = (Double(spent) * Double(series.periodDays) / Double(series.days)).rounded()
        return result <= Double(Int64.max) && result.isFinite ? Int64(result) : nil
    }
}

private struct KesedarHomeLinePlot: View {
    let series: KesedarHomeTime
    let day: Int?
    let color: Color
    let soft: Color
    let line: Color
    let comparisonColor: Color
    let panel: Color
    let currency: String
    let reveal: Bool
    let pulse: Int
    let selection: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReduceMotion = false
    private var reduceMotion: Bool { systemReduceMotion || localReduceMotion }

    private var scale: Double { Double(NativeCurrency.scale(currency)) }
    private var locale: Locale { L10n.formattingLocale(for: L10n.currentSelection) }
    private func ceiling() -> Double {
        let top = Double(max(series.current.last ?? 0, series.previous.last ?? 0)) / scale
        let magnitude = max(1, pow(10, floor(log10(max(top / 4, 1)))))
        return max(4, ceil(top / 4 / magnitude) * magnitude * 4)
    }
    private func xAxis(_ day: Int, _ width: CGFloat) -> CGFloat {
        guard series.days > 1 else { return width / 2 }
        return 4 + (width - 8) * CGFloat(day - 1) / CGFloat(series.days - 1)
    }

    var body: some View {
        let maxValue = ceiling()
        let index = max(1, min(day ?? series.days, series.days))
        let selectedAmount = NativeCurrency.display(series.current[index], currency)
        let selectedLabel = KesedarPresentation.date(series.date(index))
        VStack(spacing: 2) {
            HStack(spacing: 5) {
                VStack(alignment: .trailing) {
                    ForEach([1.0, 0.75, 0.5, 0.25, 0], id: \.self) { ratio in
                        if ratio != 1 { Spacer(minLength: 0) }
                        Text((maxValue * ratio).formatted(.number.notation(.compactName).locale(locale)))
                            .font(KesedarTypography.body(.caption2)).lineLimit(1).foregroundStyle(soft)
                    }
                }.frame(width: 35).padding(.vertical, 11).accessibilityHidden(true)
                GeometryReader { geo in
                    let w = max(12, geo.size.width), h = max(10, geo.size.height)
                    let top: CGFloat = 15, bottom = h - 15
                    let point: (Int, Int64) -> CGPoint = { i, cents in
                        CGPoint(x: xAxis(i, w), y: bottom - (bottom - top) * CGFloat(Double(cents) / scale / maxValue))
                    }
                    let shape = { (values: [Int64], count: Int) -> Path in
                        Path { path in
                            let first = point(1, values[1])
                            path.move(to: first)
                            if count == 1 {
                                path.addLine(to: CGPoint(x: first.x + 0.1, y: first.y))
                            } else {
                                for i in 2...count {
                                    let prev = point(i - 1, values[i - 1])
                                    let next = point(i, values[i])
                                    let mid = (prev.x + next.x) / 2
                                    path.addCurve(to: next, control1: CGPoint(x: mid, y: prev.y), control2: CGPoint(x: mid, y: next.y))
                                }
                            }
                        }
                    }
                    let currentPath = shape(series.current, series.days)
                    let previousPath = shape(series.previous, series.comparisonIndex(through: series.days))
                    let marker = point(index, series.current[index])
                    // The amount and date range already update above the plot. Keep
                    // the selection marker but do not cover either series with an overlay.
                    ZStack(alignment: .topLeading) {
                        Path { path in
                            for part in 0...4 {
                                let y = top + (bottom - top) * CGFloat(part) / 4
                                path.move(to: .init(x: 0, y: y)); path.addLine(to: .init(x: w, y: y))
                            }
                        }.stroke(line, lineWidth: 0.8)
                        Path { path in
                            if let last = series.current.last {
                                path.addPath(currentPath)
                                path.addLine(to: .init(x: point(series.days, last).x, y: bottom))
                                path.addLine(to: .init(x: xAxis(1, w), y: bottom)); path.closeSubpath()
                            }
                        }.fill(LinearGradient(colors: [color.opacity(0.34), color.opacity(0)],
                                                startPoint: .top, endPoint: .bottom)).opacity(reveal ? 1 : 0)
                        previousPath.stroke(comparisonColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5]))
                        currentPath.trim(from: 0, to: reveal ? 1 : 0)
                            .stroke(color, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                        Path { path in
                            path.move(to: CGPoint(x: marker.x, y: marker.y))
                            path.addLine(to: CGPoint(x: marker.x, y: bottom))
                        }.stroke(color.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                        ZStack {
                            Circle().fill(color.opacity(0.22)).frame(width: 18, height: 18)
                            Circle().fill(color).frame(width: 10, height: 10)
                                .overlay { Circle().strokeBorder(panel, lineWidth: 2) }
                        }
                        .keyframeAnimator(initialValue: CGFloat(1), trigger: pulse) { [reduceMotion = reduceMotion] view, size in
                            view.scaleEffect(reduceMotion ? 1 : size)
                        } keyframes: { _ in
                            SpringKeyframe(CGFloat(1.35), duration: 0.11)
                            SpringKeyframe(CGFloat(1), duration: 0.23)
                        }.position(marker)
                    }.opacity(reveal ? 1 : 0.01).contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { selection(dayAt($0.location.x, width: w)) })
                    .simultaneousGesture(DragGesture(minimumDistance: 9).onChanged { value in
                        guard abs(value.translation.width) >= abs(value.translation.height) else { return }
                        selection(dayAt(value.location.x, width: w))
                    })
                }
            }.frame(height: 166 * 0.85)
            GeometryReader { geo in
                let marks = Array(Set([1, max(1, series.days / 4), max(1, series.days / 2),
                                      max(1, series.days * 3 / 4), series.days])).sorted()
                ForEach(marks, id: \.self) { i in
                    Text(series.date(i).formatted(.dateTime.day().locale(locale)))
                        .font(KesedarTypography.body(.caption2)).foregroundStyle(soft)
                        .position(x: xAxis(i, max(12, geo.size.width)), y: 6)
                }
            }.frame(height: 12).padding(.leading, 40).accessibilityHidden(true)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(L10n.text("Birikimli harcama çizgisi"))
            .accessibilityHint(L10n.text("Sağa veya sola sürükleyerek tarih aralığını değiştir. Gün düğmelerini de kullanabilirsin."))
            .accessibilityValue(selectedLabel + " · " + selectedAmount)
            .accessibilityAdjustableAction { direction in
                if direction == .increment { selection(min(series.days, index + 1)) }
                if direction == .decrement { selection(max(1, index - 1)) }
            }.accessibilityIdentifier("home-spending-line")
    }
    private func dayAt(_ x: CGFloat, width: CGFloat) -> Int {
        min(series.days, max(1, 1 + Int(((x - 4) / max(1, width - 8) * CGFloat(series.days - 1)).rounded())))
    }
}

private struct KesedarHomePig: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 52, scaleY = rect.height / 52
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x * scaleX, y: y * scaleY) }
        return Path { path in
            path.move(to: p(7, 29))
            path.addQuadCurve(to: p(22, 15), control: p(9, 17))
            path.addLine(to: p(28, 8))
            path.addQuadCurve(to: p(34, 17), control: p(34, 9))
            path.addQuadCurve(to: p(45, 25), control: p(42, 17))
            path.addLine(to: p(50, 25)); path.addLine(to: p(50, 35)); path.addLine(to: p(44, 35))
            path.addLine(to: p(40, 43)); path.addLine(to: p(34, 43)); path.addLine(to: p(33, 39))
            path.addLine(to: p(21, 39)); path.addLine(to: p(20, 43)); path.addLine(to: p(14, 43))
            path.addLine(to: p(13, 38)); path.addQuadCurve(to: p(7, 29), control: p(7, 36))
            path.move(to: p(7, 28)); path.addQuadCurve(to: p(2, 24), control: p(1, 30))
            path.move(to: p(21, 22)); path.addLine(to: p(29, 22))
            path.addEllipse(in: CGRect(x: 38 * scaleX, y: 25 * scaleY, width: 1.4 * scaleX, height: 1.4 * scaleY))
        }
    }
}

struct KesedarHomePreviewFocus {
    let selected: String?
    let namespace: Namespace.ID?

    @ViewBuilder func mark<Content: View>(_ content: Content, id: String, color: Color) -> some View {
        let outlined = content.overlay {
            RoundedRectangle(cornerRadius: 15)
                .strokeBorder(selected == id ? color : .clear, lineWidth: 2)
                .shadow(color: selected == id ? color.opacity(0.50) : .clear, radius: 7)
                .allowsHitTesting(false)
        }
        if let namespace { outlined.matchedGeometryEffect(id: "studio-" + id, in: namespace) }
        else { outlined }
    }
}

struct KesedarHomeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReduceMotion = false
    @AppStorage(NativeAppearancePrefs.hapticsKey) private var haptics = true
    @Namespace private var miniature
    @State private var draft: KesedarHomeLayout
    @State private var selected: String?
    @State private var onMovePulse = 0
    @State private var saveFailed = false
    @State private var contentHeight: CGFloat = 1
    @State private var fade: CGFloat = 1
    @State private var fadeToken = UUID()
    let shortcuts: [NativeShortcut]
    let livePreview: ((KesedarHomeLayout, KesedarHomePreviewFocus) -> AnyView)?
    let onApply: (KesedarHomeLayout) throws -> Void

    init(initial: KesedarHomeLayout, shortcuts: [NativeShortcut],
         livePreview: ((KesedarHomeLayout, KesedarHomePreviewFocus) -> AnyView)? = nil,
         onApply: @escaping (KesedarHomeLayout) throws -> Void) {
        _draft = State(initialValue: initial)
        self.shortcuts = shortcuts
        self.livePreview = livePreview
        self.onApply = onApply
    }

    private var skin: MobileSkin { .init(dark: scheme == .dark) }
    private var reduceMotion: Bool { systemReduceMotion || localReduceMotion }
    private var keys: [String] { shortcuts.map { KesedarHomeLayout.shortcutKey($0.id) } }
    private var arranged: [String] { draft.arranged(keys) }
    private var visible: [String] { arranged.filter(draft.shows) }
    private var picked: String? { selected ?? visible.first ?? arranged.first }

    var body: some View {
        NavigationStack {
            List {
                if typeSize.isAccessibilitySize {
                    Text(L10n.text("Ana sayfa düzeni"))
                        .font(KesedarHeading.font(.title2))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("home-layout-accessible-title")
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
                if let livePreview {
                    Section { phone(livePreview).frame(maxWidth: .infinity).listRowInsets(EdgeInsets(top: 12, leading: 0, bottom: 12, trailing: 0))
                            .listRowBackground(Color.clear).listRowSeparator(.hidden) }
                }
                Section {
                    ForEach(arranged, id: \.self) { id in
                        if let item = KesedarHomeSection(rawValue: id) {
                            layoutRow(id, title: L10n.text(item.title), icon: item.icon)
                        } else if let shortcut = shortcuts.first(where: { KesedarHomeLayout.shortcutKey($0.id) == id }) {
                            layoutRow(id, title: shortcut.name, icon: "bolt.fill")
                        }
                    }.onMove { source, target in
                        var displayed = arranged
                        let moved = source.first.map { displayed[$0] }
                        displayed.move(fromOffsets: source, toOffset: target)
                        if displayed != arranged { reorder(displayed, selected: moved) }
                    }
                } header: { Text(L10n.text("Bölümler")) }
                  footer: { Text(L10n.text("Bir bölüme dokun, önizlemede parlasın. Sıralamak için tutamaçtan sürükle.")) }
                Section {
                    Button {
                        update { draft = .standard; selected = nil }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "arrow.counterclockwise")
                                .font(KesedarTypography.body(.subheadline, weight: .semibold))
                                .frame(width: 34, height: 34)
                                .background(skin.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                                .accessibilityHidden(true)
                            Text(L10n.text("Varsayılan düzene dön"))
                                .font(KesedarTypography.body(.subheadline, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }
                        .foregroundStyle(skin.accent)
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(skin.accent.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16)
                                .strokeBorder(skin.accent.opacity(0.26))
                                .allowsHitTesting(false)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home-layout-reset")
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }
            .scrollContentBackground(.hidden)
            .background(skin.canvas)
            .environment(\.editMode, .constant(.active))
            .sensoryFeedback(.selection, trigger: onMovePulse) { _, _ in haptics }
            .navigationTitle(typeSize.isAccessibilitySize ? "" : L10n.text("Ana sayfa düzeni")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç") { dismiss() }.accessibilityIdentifier("home-layout-cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uygula") {
                        var next = draft
                        next.pruneShortcuts(Set(keys))
                        do { try onApply(next) }
                        catch { saveFailed = true }
                    }.bold().accessibilityIdentifier("home-layout-apply")
                }
            }
            .alert(L10n.text("Ana sayfa düzeni kaydedilemedi."), isPresented: $saveFailed) { Button("Tamam") {} }
        }
    }

    private func title(_ id: String) -> String {
        if let section = KesedarHomeSection(rawValue: id) { return L10n.text(section.title) }
        return shortcuts.first(where: { KesedarHomeLayout.shortcutKey($0.id) == id })?.name ?? ""
    }

    private func phone(_ render: @escaping (KesedarHomeLayout, KesedarHomePreviewFocus) -> AnyView) -> some View {
        let width: CGFloat = 196
        let inner: CGFloat = 178
        let sourceWidth: CGFloat = max(320, min(550, UIScreen.main.bounds.width - 32))
        let scale = inner / sourceWidth
        let effects = KesedarHomePreviewFocus(selected: picked, namespace: reduceMotion ? nil : miniature)
        return VStack(spacing: 6) {
            VStack(spacing: 5) {
                Capsule().fill(skin.ink.opacity(0.82)).frame(width: 41, height: 7).accessibilityHidden(true)
                ScrollViewReader { proxy in
                    ScrollView {
                        render(draft, effects)
                            .dynamicTypeSize(.large).frame(width: sourceWidth, alignment: .topLeading)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                            .scaleEffect(scale, anchor: .topLeading)
                            .frame(width: inner, height: max(1, contentHeight * scale), alignment: .topLeading)
                            .allowsHitTesting(false)
                            .opacity(fade)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: picked) { _, id in
                        guard let id, draft.shows(id) else { return }
                        if reduceMotion { proxy.scrollTo("studio-preview-" + id, anchor: .center) }
                        else { withAnimation(.easeInOut(duration: 0.22)) { proxy.scrollTo("studio-preview-" + id, anchor: .center) } }
                    }
                }
            }
            .padding(8).frame(width: width, height: typeSize.isAccessibilitySize ? 278 : 330)
            .background(skin.canvas, in: RoundedRectangle(cornerRadius: 28))
            .clipShape(RoundedRectangle(cornerRadius: 28))
            .overlay { RoundedRectangle(cornerRadius: 28).strokeBorder(skin.accent, lineWidth: 1.7).allowsHitTesting(false) }
            .shadow(color: skin.accent.opacity(skin.dark ? 0.33 : 0.20), radius: 13)
            Text(L10n.text("Canlı önizleme")).font(KesedarTypography.body(.caption, weight: .semibold)).foregroundStyle(skin.soft)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text("Canlı önizleme"))
        .accessibilityValue(visible.map(title).joined(separator: ", "))
        .accessibilityIdentifier("home-layout-live-preview")
    }

    private func layoutRow(_ id: String, title: String, icon: String) -> some View {
        let enabled = draft.shows(id)
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 6))
        return layout {
            Button { update { selected = id } } label: {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(stripe(id)).frame(width: 4, height: 28).accessibilityHidden(true)
                    if !typeSize.isAccessibilitySize {
                        Image(systemName: icon).foregroundStyle(stripe(id)).accessibilityHidden(true)
                    }
                    Text(verbatim: title).font(KesedarTypography.body(.subheadline, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(KesedarPress()).accessibilityAddTraits(picked == id ? .isSelected : [])
                .accessibilityIdentifier("home-layout-select-" + id)
                .accessibilityAction(named: Text(L10n.text("Yukarı taşı"))) { step(id, -1) }
                .accessibilityAction(named: Text(L10n.text("Aşağı taşı"))) { step(id, 1) }
                .contextMenu {
                    Button("Yukarı taşı", systemImage: "arrow.up") { step(id, -1) }.disabled(arranged.first == id)
                    Button("Aşağı taşı", systemImage: "arrow.down") { step(id, 1) }.disabled(arranged.last == id)
                }

            HStack(spacing: 5) {
                Text(L10n.text(enabled ? "Açık" : "Gizli")).font(KesedarTypography.body(.caption, weight: .semibold))
                    .foregroundStyle(enabled ? skin.accent : skin.soft).accessibilityHidden(true)
                Toggle(isOn: Binding(get: { draft.shows(id) }, set: { on in update { draft.show(id, on); selected = id } })) {
                    Text(verbatim: title)
                }.labelsHidden().tint(skin.accent)
                    .accessibilityLabel(Text(verbatim: title))
                    .accessibilityIdentifier("home-layout-" + id)
            }
        }
        .padding(.vertical, 3).padding(.horizontal, 4)
        .background(picked == id ? skin.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
    }

    private func stripe(_ id: String) -> Color {
        switch id {
        case "classic", "card": WidgetPaint.color(skin.dark ? 0xB4BAF7 : 0x555DA2)
        case "categories": WidgetPaint.color(skin.dark ? 0xE9A468 : 0xA65423)
        case "due": WidgetPaint.color(skin.dark ? 0xE3A5C6 : 0x9A3B70)
        case "budget": WidgetPaint.color(skin.dark ? 0xCAAFFF : 0x6946B0)
        case "recent": skin.soft
        default: skin.accent
        }
    }

    private func update(_ apply: () -> Void) {
        if reduceMotion {
            let token = UUID()
            withTransaction(Transaction(animation: nil)) { apply(); fade = 0.76; fadeToken = token }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(16))
                guard fadeToken == token else { return }
                withAnimation(.easeOut(duration: 0.12)) { fade = 1 }
            }
        } else { withAnimation(.spring(response: 0.35, dampingFraction: 0.78), apply) }
    }

    private func reorder(_ new: [String], selected: String?) {
        update { draft.rearrange(new); self.selected = selected; onMovePulse += 1 }
    }

    private func step(_ id: String, _ offset: Int) {
        var displayed = arranged
        guard let i = displayed.firstIndex(of: id), displayed.indices.contains(i + offset) else { return }
        displayed.swapAt(i, i + offset)
        reorder(displayed, selected: id)
    }
}
