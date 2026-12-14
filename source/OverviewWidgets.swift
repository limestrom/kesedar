import SwiftUI
import Charts
import CoreText

enum OverviewWidget: String, CaseIterable, Codable, Identifiable {
    case summary = "Harcama özeti"
    case accounts = "Hesaplar"
    case categories = "Kategoriler"
    case recent = "Son işlemler"
    case spending = "Aylık harcama"
    case classicSpending = "Klasik harcama özeti"
    case income = "Aylık gelir"
    case investing = "Aylık yatırım"
    case net = "Net kalan para"
    case combined = "Birleşik finansal özet"
    case balance = "Gelir ve gider dengesi"
    case savings = "Tasarruf oranı"
    case dailyAverage = "Günlük harcama ortalaması"
    case monthEnd = "Ay sonu tahmini"
    case goals = "Tüm hedef kasalarım"
    case thisMonthInstallments = "Bu ayki taksitler"
    case remainingInstallments = "Toplam kalan taksit borcu"
    case futureInstallments = "Gelecek altı ayın taksitleri"
    case activeInstallments = "Aktif taksitli alışverişler"
    case trend = "Harcama trendi"
    case topCategories = "En çok harcanan kategoriler"
    case allCards = "Tüm kredi kartlarım"
    case sharedLimit = "Ortak kredi kartı limiti"
    case cutoff = "Hesap kesim takvimi"
    case due = "Yaklaşan kart ödemesi"
    case quickExpense = "Hızlı harcama ekle"
    case quickIncome = "Hızlı gelir ekle"
    case quickInvestment = "Hızlı yatırım ekle"
    case quickInstallments = "Hızlı taksitli alışveriş ekle"
    case quickPanel = "Birleşik hızlı işlem paneli"
    case allowance = "Günlük harcama hakkı"
    case favoriteCard = "Favori kredi kartı"
    case creditLimit = "Kart limit göstergesi"
    case singleGoal = "Tek birikim hedefi"
    case goalCalendar = "Birikim hedefi takvimi"
    case almostDone = "Yakında bitecek taksitler"
    case favoriteCategory = "Favori kategori takibi"
    case budget = "Bütçe ilerlemesi"
    case categoryBudget = "Kategori bütçesi"
    case monthlyComparison = "Aylık karşılaştırma"
    case dailyCalendar = "Günlük harcama takvimi"
    case bankFavorite = "Favori banka hesabı"
    case allBanks = "Tüm banka hesaplarım"
    case assets = "Toplam varlıklar"
    case creditDebt = "Kredi kartı borcu"
    case bills = "Yaklaşan ödemeler"
    case goalHistory = "Birikim geçmişi"
    case emergency = "Acil durum fonu"
    case wasteRadar = "Fuzuli harcama radarı"
    case goalQuick = "Hedefe hızlı para ekle"
    case shortcut = "Özel işlem kısayolu"
    case shortcuts = "Özel işlem kısayolları paneli"
    case natural = "Doğal dille işlem ekleme"
    var id: Self { self }
    static let initial: [Self] = [.combined, .favoriteCard, .thisMonthInstallments, .due, .categories, .recent, .quickPanel]
    var supportedSizes: [OverviewSize] { reference.sizes }
    var group: String { reference.category }
}

enum OverviewSize: String, Codable, Hashable, Identifiable {
    case small = "S", medium = "M", large = "L", wide = "XL"
    var id: Self { self }
    var standardHeight: CGFloat? {
        switch self {
        case .small: 166
        case .medium: 212
        default: nil
        }
    }

    var label: String {
        switch self {
        case .small: "Küçük"
        case .medium: "Orta"
        case .large: "Büyük"
        case .wide: "Ekstra büyük"
        }
    }
}

enum OverviewColumn: String, Codable, Hashable, CaseIterable, Identifiable {
    case automatic = "Otomatik", left = "Sol", right = "Sağ"
    var id: Self { self }
}

enum OverviewGrid {
    struct Row: Identifiable {
        let widgets: [OverviewWidget]
        let compact: Bool
        var alignRight = false
        var id: OverviewWidget { widgets[0] }
    }

    static func size(_ widget: OverviewWidget, sizes: [OverviewWidget: OverviewSize]) -> OverviewSize {
        let preferred = sizes[widget] ?? widget.reference.defaultSize
        return widget.supportedSizes.contains(preferred) ? preferred : widget.reference.defaultSize
    }

    static func rows(_ layout: [OverviewWidget], sizes: [OverviewWidget: OverviewSize],
                     columns: [OverviewWidget: OverviewColumn] = [:], rowStarts: Set<OverviewWidget> = [],
                     compactEnabled: Bool) -> [Row] {
        var result: [Row] = []
        var left: OverviewWidget?
        var right: OverviewWidget?
        func flush() {
            let cards = [left, right].compactMap { $0 }
            if !cards.isEmpty { result.append(Row(widgets: cards, compact: true, alignRight: left == nil)) }
            left = nil; right = nil
        }
        for widget in layout {
            if rowStarts.contains(widget) { flush() }
            guard compactEnabled && size(widget, sizes: sizes) == .small else {
                flush()
                result.append(Row(widgets: [widget], compact: false))
                continue
            }
            switch columns[widget] ?? .automatic {
            case .left:
                if left != nil { flush() }
                left = widget
            case .right:
                if right != nil { flush() }
                right = widget
            case .automatic:
                if left == nil { left = widget } else { right = widget }
            }
            if left != nil && right != nil { flush() }
        }
        flush()
        return result
    }
}

struct EqualWidgetColumns: Layout {
    let spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 340
        let half = max(0, (width - spacing) / 2)
        let height = subviews.map { $0.sizeThatFits(.init(width: half, height: nil)).height }.max() ?? 0
        return .init(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let half = max(0, (bounds.width - spacing) / 2)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: .init(x: bounds.minX + CGFloat(index) * (half + spacing), y: bounds.minY),
                          anchor: .topLeading, proposal: .init(width: half, height: nil))
        }
    }
}

/// Keeps names and amounts whole, then stacks them when a longer word or accessibility size needs the room.
struct WidgetDataRow: View {
    let title: String
    let value: String

    init(_ title: String, value: String) {
        self.title = title
        self.value = value
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.text(title)).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                Text(L10n.text(value)).font(KesedarNumberFont.isFinancial(value) ? KesedarNumberFont.font(weight: .medium) : nil)
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(title)).fixedSize(horizontal: false, vertical: true)
                Text(L10n.text(value)).font(KesedarNumberFont.isFinancial(value) ? KesedarNumberFont.font(weight: .medium) : nil)
                    .lineLimit(value.hasPrefix("₺") || value.hasPrefix("−₺") || value.hasPrefix("+₺") ? 1 : nil)
                    .minimumScaleFactor(0.72).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }
}

private struct WidgetProgress: View {
    var value: Double
    var total: Double = 1
    let tint: Color

    var body: some View {
        let ratio = min(1, max(0, value / max(0.000001, total)))
        GeometryReader { space in
            Capsule().fill(tint.opacity(0.20))
                .overlay(alignment: .leading) {
                    Capsule().fill(tint).frame(width: space.size.width * ratio)
                }
        }.frame(height: 5)
            .accessibilityLabel("İlerleme")
            .accessibilityValue(ratio.formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection))))
    }
}

struct KesedarDailyCalendar {
    let dates: [Date]
    let weekdayNumbers: [Int]
    let leadingBlankCount: Int

    init(interval: DateInterval, calendar: Calendar) {
        let firstWeekday = min(7, max(1, calendar.firstWeekday))
        weekdayNumbers = (0..<7).map { (firstWeekday - 1 + $0) % 7 + 1 }
        let start = calendar.startOfDay(for: interval.start)
        leadingBlankCount = (calendar.component(.weekday, from: start) - firstWeekday + 7) % 7
        var days: [Date] = []
        var day = start
        while day < interval.end && days.count < 42 {
            days.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
            day = next
        }
        dates = days
    }
}


/// Rows are already projected with FinancePeriod.rows; this model never reassigns installment dates.
struct KesedarTransactionCalendarData {
    struct Day: Identifiable {
        let id: Date
        var rows: [Entry] = []
        var spent: Int64 = 0
        var income: Int64 = 0
    }

    let layout: KesedarDailyCalendar
    let days: [Day]

    init(rows: [Entry], interval: DateInterval, calendar: Calendar, currency: String) {
        layout = KesedarDailyCalendar(interval: interval, calendar: calendar)
        var values: [Date: Day] = [:]
        for row in rows where row.currency == currency && row.date >= interval.start && row.date < interval.end {
            let date = calendar.startOfDay(for: row.date)
            var day = values.removeValue(forKey: date) ?? Day(id: date)
            day.rows.append(row)
            if row.isExpense { day.spent += row.cents }
            else if row.income { day.income += row.cents }
            values[date] = day
        }
        days = layout.dates.map { date in
            var day = values.removeValue(forKey: date) ?? Day(id: date)
            day.rows.sort { $0.date > $1.date }
            return day
        }
    }
}

struct KesedarTransactionDayCalendar: View {
    let rows: [Entry]
    let anchor: Date
    let periodDay: Int
    let calendar: Calendar
    let currency: String
    let hidden: Bool
    let now: Date
    let skin: MobileSkin
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selected: KesedarTransactionCalendarData.Day?

    private var locale: Locale { L10n.formattingLocale(for: L10n.currentSelection) }
    private var expenseInk: Color { WidgetPaint.color(skin.dark ? 0xFFA574 : 0x9D340B) }
    private var start: Date { FinancePeriod.start(anchor, day: periodDay, calendar: calendar) }
    private var end: Date { FinancePeriod.end(anchor, day: periodDay, calendar: calendar) }

    var body: some View {
        if end > start {
            let data = KesedarTransactionCalendarData(rows: rows, interval: DateInterval(start: start, end: end),
                                                     calendar: calendar, currency: currency)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(L10n.text("Günlük harcama takvimi")).font(KesedarHeading.font(.title3))
                        .accessibilityAddTraits(.isHeader).accessibilityIdentifier("native-transaction-daily-calendar")
                    Spacer(minLength: 4)
                    Text(verbatim: currency).font(KesedarTypography.body(.caption, weight: .semibold)).foregroundStyle(skin.soft)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { legend }
                    VStack(alignment: .leading, spacing: 3) { legend }
                }
                if typeSize.isAccessibilitySize {
                    ForEach(data.days) { day in
                        dayButton(day, detailed: true)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("native-daily-spending-calendar")
                } else {
                    calendarGrid(data)
                }
            }.modifier(KesedarReferencePanel(skin: skin, padding: 12))
                .sheet(item: $selected) { day in
                    NavigationStack { dayDetails(day) }
                        .presentationDetents([.medium, .large])
                }
        }
    }

    @ViewBuilder private var legend: some View {
        Text("− " + L10n.text("Harcama")).foregroundStyle(expenseInk)
            .font(KesedarTypography.body(.caption, weight: .semibold))
        Text("+ " + L10n.text("Gelir")).foregroundStyle(skin.positive)
            .font(KesedarTypography.body(.caption, weight: .semibold))
    }

    private func calendarGrid(_ data: KesedarTransactionCalendarData) -> some View {
        var localized = calendar
        localized.locale = locale
        let short = localized.shortStandaloneWeekdaySymbols
        let full = localized.standaloneWeekdaySymbols
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 3, alignment: .top), count: 7),
                         spacing: 3) {
            ForEach(data.layout.weekdayNumbers, id: \.self) { weekday in
                Text(verbatim: short[weekday - 1]).font(KesedarTypography.body(.caption2))
                    .foregroundStyle(skin.soft).lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityLabel(Text(verbatim: full[weekday - 1]))
            }
            ForEach(0..<data.layout.leadingBlankCount, id: \.self) { _ in
                Color.clear.frame(height: 53).accessibilityHidden(true)
            }
            ForEach(data.days) { dayButton($0, detailed: false) }
        }.accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-daily-spending-calendar")
    }

    private func dateLabel(_ date: Date, detailed: Bool = false) -> String {
        if detailed { return date.formatted(.dateTime.day().month(.wide).year().locale(locale)) }
        return calendar.component(.day, from: date).formatted(.number.locale(locale))
    }

    private func cellID(_ date: Date) -> String {
        var stableCalendar = Calendar(identifier: .gregorian)
        stableCalendar.timeZone = calendar.timeZone
        let parts = stableCalendar.dateComponents([.year, .month, .day], from: date)
        return "native-calendar-day-" + String(format: "%04d-%02d-%02d", locale: Locale(identifier: "en_US_POSIX"),
                                               parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func isPlanned(_ day: KesedarTransactionCalendarData.Day) -> Bool {
        day.id > calendar.startOfDay(for: now) && !day.rows.isEmpty
    }

    private func dayButton(_ day: KesedarTransactionCalendarData.Day, detailed: Bool) -> some View {
        let planned = isPlanned(day)
        let masked = hidden && !day.rows.isEmpty
        let values = (hidden || day.rows.isEmpty) ? [] : [
            day.spent > 0 ? L10n.text("Harcama") + ": " + NativeCurrency.display(day.spent, currency) : nil,
            day.income > 0 ? L10n.text("Gelir") + ": " + NativeCurrency.display(day.income, currency) : nil
        ].compactMap { $0 }
        let voiceValues = masked ? ["••••"] : values
        return Button { selected = day } label: {
            VStack(alignment: detailed ? .leading : .center, spacing: 2) {
                Text(verbatim: dateLabel(day.id, detailed: detailed))
                    .font(KesedarTypography.body(detailed ? .body : .caption, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(skin.ink)
                if masked {
                    Text(verbatim: "••••").foregroundStyle(skin.soft).accessibilityHidden(true)
                } else {
                    if day.spent > 0 { cellAmount(day.spent, income: false, detailed: detailed) }
                    if day.income > 0 { cellAmount(day.income, income: true, detailed: detailed) }
                }
                if planned && detailed {
                    Text(L10n.text("Planlanan")).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                }
            }
            .padding(.horizontal, detailed ? 12 : 1)
            .padding(.vertical, detailed ? 8 : 3)
            .frame(maxWidth: .infinity, minHeight: detailed ? 44 : 53, alignment: detailed ? .leading : .top)
            .font(KesedarTypography.body(.caption2))
            .background(skin.fill, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if planned {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(skin.soft.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KesedarPress(scale: 0.96))
        .accessibilityLabel(Text(verbatim: dateLabel(day.id, detailed: true)))
        .accessibilityValue(Text(verbatim: (voiceValues + (planned ? [L10n.text("Planlanan")] : [])).joined(separator: ", ")))
        .accessibilityIdentifier(cellID(day.id))
    }

    private func numbersOnly(_ minor: Int64) -> String {
        let settings = KesedarMoneyPresentation.current
        let formatLocale: Locale
        switch settings.numberStyle {
        case "tr": formatLocale = Locale(identifier: "tr_TR")
        case "en": formatLocale = Locale(identifier: "en_US")
        case "fr": formatLocale = Locale(identifier: "fr_FR")
        default: formatLocale = locale
        }
        let scale = NativeCurrency.scale(currency)
        let onlyWhole = minor.isMultiple(of: scale) || !settings.fractions
        return (Decimal(minor) / Decimal(scale)).formatted(
            .number.precision(.fractionLength(onlyWhole ? 0 : NativeCurrency.digits(currency))).locale(formatLocale))
    }

    private func cellAmount(_ value: Int64, income: Bool, detailed: Bool) -> some View {
        let amount = detailed ? NativeCurrency.display(value, currency) : numbersOnly(value)
        return Text(verbatim: (income ? "+" : "−") + amount)
            .font(detailed ? KesedarNumberFont.font(.footnote) : KesedarNumberFont.fixed(10))
            .foregroundStyle(income ? skin.positive : expenseInk)
            .lineLimit(detailed ? nil : 1).minimumScaleFactor(0.55)
    }

    private func dayDetails(_ day: KesedarTransactionCalendarData.Day) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if isPlanned(day) {
                    Label(L10n.text("Planlanan"), systemImage: "clock")
                        .font(KesedarTypography.body(.footnote, weight: .semibold)).foregroundStyle(skin.soft)
                }
                if day.rows.isEmpty {
                    Text(L10n.text("Bu gün için işlem yok.")).foregroundStyle(skin.soft)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 9) {
                        if day.spent > 0 { summaryLine("Harcama", amount: day.spent, tone: expenseInk) }
                        if day.income > 0 { summaryLine("Gelir", amount: day.income, tone: skin.positive) }
                    }.modifier(KesedarReferencePanel(skin: skin, padding: 12))
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(day.rows.enumerated()), id: \.element.postingID) { index, row in
                            if index != 0 { Divider().overlay(skin.line) }
                            detailRow(row)
                        }
                    }.modifier(KesedarReferencePanel(skin: skin, padding: 12))
                }
            }.padding(16).accessibilityIdentifier("native-calendar-day-details")
        }.background(skin.canvas.ignoresSafeArea()).foregroundStyle(skin.ink)
            .navigationTitle(dateLabel(day.id, detailed: true)).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text("Kapat")) { selected = nil }
                }
            }
    }

    private func summaryLine(_ title: String, amount: Int64, tone: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(L10n.text(title)).font(KesedarTypography.body(.subheadline, weight: .semibold))
            Spacer(minLength: 4)
            Text(verbatim: NativeCurrency.display(amount, currency, hidden: hidden))
                .font(KesedarNumberFont.font(.footnote)).foregroundStyle(tone)
        }.accessibilityElement(children: .combine)
    }

    private func detailRow(_ row: Entry) -> some View {
        let incoming = row.income || row.isCardRefund
        let neutral = row.walletMovement != nil && !row.isExpense
        let title = row.walletMovement?.title ?? (row.income ? "Gelir" : row.isCardRefund ? "Kart iadesi" :
            row.isCardPayment ? "Kart ödemesi" : row.isInvestment ? "Yatırım" : "Harcama")
        let arrangement = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return arrangement {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: row.title).font(KesedarTypography.body(.subheadline, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(L10n.text(title)).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: NativeCurrency.display(incoming || neutral ? row.cents : -row.cents, row.currency, hidden: hidden))
                .font(KesedarNumberFont.font(.footnote))
                .foregroundStyle(incoming ? skin.positive : skin.ink)
        }.padding(.vertical, 7).accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-calendar-day-transaction")
    }
}

struct OverviewWidgets: View {
    @Environment(\.calendar) private var displayCalendar
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    var layout: [OverviewWidget]
    var sizes: [OverviewWidget: OverviewSize]
    var columns: [OverviewWidget: OverviewColumn]
    var entries: [Entry]
    var allEntries: [Entry]
    var goals: [NativeGoal]
    var creditSettings: NativeCreditSettings
    var bankAccounts: [NativeBankAccount]
    var options: OverviewOptions
    var selectedMonth: Date
    var priorSpending: Int64
    var categories: [LedgerCategory]
    var paper: Color
    var ink: Color
    var hidden: Bool
    var shortcuts: [NativeShortcut]
    var onQuick: (EntrySheet.EntryKind, Int) -> Void
    var onPrefill: (NativeEntryPrefill) -> Void
    var onGoal: (NativeGoal) -> Void
    var previewMode = false
    var dashboardMode = false
    var onWidgetEdit: ((OverviewWidget) -> Void)? = nil
    var rowStarts: Set<OverviewWidget> = []
    var dragSession: UUID? = nil
    var onWidgetDrop: ((WidgetDragPayload, WidgetDropTarget, Bool) -> Bool)? = nil
    var arrival: OverviewWidgetArrival? = nil
    var accountEntries: [Entry]? = nil
    // The planning dashboard supplies its selected ledger only; legacy widgets remain TRY.
    var displayCurrency: String = NativeCurrency.primary
    var periodDay: Int = FinancePeriod.day
    private var displayedBudget: NativeAssignedBudget { options.budget(for: displayCurrency) }
    private var accountTotals: [NativeBankTotal] { NativeBankTotal.rows(accounts: bankAccounts, entries: accountEntries ?? allEntries) }
    private func bankDisplay(_ bank: NativeBankAccount) -> String {
        bank.balance(entries: accountEntries ?? allEntries).map {
            NativeCurrency.display($0, bank.currency, hidden: hidden)
        } ?? L10n.text("Bilinmiyor")
    }
    @State private var naturalText = ""
    @State private var naturalError = false
    private var orange: Color { WidgetPaint.color(scheme == .dark ? 0xFFA574 : 0x9D340B) }
    private var actionColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: typeSize.isAccessibilitySize ? 1 : 2)
    }

    private var expenses: [Entry] { entries.filter(\.isExpense) }
    private var spending: Int64 { expenses.reduce(0) { $0 + $1.cents } }
    private var net: Int64 { revenue - spending - investing }
    private var revenue: Int64 { entries.filter(\.income).reduce(0) { $0 + $1.cents } }
    private var investing: Int64 { entries.filter(\.isInvestment).reduce(0) { $0 + $1.cents } }
    private var days: (elapsed: Int, total: Int) {
        let cal = displayCalendar
        let day = previewMode ? 1 : periodDay
        let start = FinancePeriod.start(selectedMonth, day: day, calendar: cal)
        let end = FinancePeriod.end(start, day: day, calendar: cal)
        let total = max(1, cal.dateComponents([.day], from: start, to: end).day ?? 30)
        let today = cal.startOfDay(for: .now)
        if today < start { return (0, total) }
        if today >= end { return (total, total) }
        let elapsed = (cal.dateComponents([.day], from: start, to: today).day ?? 0) + 1
        return (min(total, max(1, elapsed)), total)
    }
    private var monthlyPlans: [Entry] {
        entries.filter(InstallmentSchedule.isPostingFromPlan)
    }
    private var plans: [Entry] {
        allEntries.filter { InstallmentSchedule.count($0) > 1 }
    }
    private var remaining: Int64 {
        let cal = Calendar.current
        let boundary = FinancePeriod.start(selectedMonth, day: previewMode ? 1 : periodDay, calendar: cal)
        return plans.reduce(0) { $0 + InstallmentSchedule.amountRemaining($1, from: boundary, calendar: cal) }
    }
    private var endingPlans: [(plan: Entry, count: Int)] {
        let cal = displayCalendar
        let originals = plans
        let lastPostingByID = Dictionary(monthlyPlans.map { ($0.id, $0.date) }, uniquingKeysWith: max)
        return originals.compactMap { plan in
            guard let posting = lastPostingByID[plan.id],
                  let index = InstallmentSchedule.index(plan, in: posting, calendar: cal) else { return nil }
            let count = InstallmentSchedule.count(plan) - index
            return count <= 2 ? (plan, count) : nil
        }
    }
    private var categoryTotals: [(key: UUID?, value: Int64)] {
        let names = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return Dictionary(grouping: expenses, by: \.categoryID)
            .mapValues { $0.reduce(Int64.zero) { $0 + $1.cents } }
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                let a = lhs.key.flatMap { names[$0] } ?? L10n.text("Kategorisiz")
                let b = rhs.key.flatMap { names[$0] } ?? L10n.text("Kategorisiz")
                let order = a.localizedStandardCompare(b)
                if order != .orderedSame { return order == .orderedAscending }
                return (lhs.key?.uuidString ?? "") < (rhs.key?.uuidString ?? "")
            }
    }
    private var futureInstallmentPoints: [NativeHistoryPoint] {
        history(Array(1...6), installmentOnly: true)
    }
    private func history(_ offsets: [Int], installmentOnly: Bool) -> [NativeHistoryPoint] {
        let cal = displayCalendar
        let day = previewMode ? 1 : periodDay
        let source = installmentOnly ? plans : allEntries
        return offsets.map { offset in
            let period = FinancePeriod.move(selectedMonth, by: offset, day: day, calendar: cal)
            let amount = FinancePeriod.rows(source, in: period, day: day, calendar: cal)
                .reduce(Int64.zero) { $0 + ($1.isExpense ? $1.cents : 0) }
            return NativeHistoryPoint(month: period, value: amount)
        }
    }
    @ViewBuilder private func dailySpendingCalendar(_ paint: WidgetPaint) -> some View {
        let cal = displayCalendar
        let locale = L10n.formattingLocale(for: L10n.currentSelection)
        let start = FinancePeriod.start(selectedMonth, day: periodDay, calendar: cal)
        let end = FinancePeriod.end(selectedMonth, day: periodDay, calendar: cal)
        let interval = previewMode ? cal.dateInterval(of: .month, for: selectedMonth)
            : (end > start ? DateInterval(start: start, end: end) : nil)
        if let interval {
            let layout = KesedarDailyCalendar(interval: interval, calendar: cal)
            let totals = Dictionary(grouping: expenses.filter { $0.date >= interval.start && $0.date < interval.end }) {
                cal.startOfDay(for: $0.date)
            }.mapValues { $0.reduce(Int64.zero) { $0 + $1.cents } }
            if dashboardMode && typeSize.isAccessibilitySize {
                if totals.isEmpty { Text("Bu ay harcama kaydı yok.").foregroundStyle(paint.secondary) }
                ForEach(totals.keys.sorted(), id: \.self) { day in
                    WidgetDataRow(day.formatted(.dateTime.day().month(.abbreviated).locale(locale)),
                                  value: amount(totals[day] ?? 0)).font(KesedarTypography.body(.subheadline))
                }
            } else {
                let header = localizedWeekdaySymbols(calendar: cal, locale: locale)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 4), count: 7), spacing: 4) {
                    ForEach(layout.weekdayNumbers, id: \.self) { weekday in
                        Text(verbatim: header.short[weekday - 1])
                            .font(KesedarTypography.body(.caption2)).lineLimit(1).minimumScaleFactor(0.5)
                            .foregroundStyle(paint.secondary)
                            .accessibilityLabel(Text(verbatim: header.full[weekday - 1]))
                    }
                    ForEach(0..<layout.leadingBlankCount, id: \.self) { _ in
                        Color.clear.frame(height: 27).accessibilityHidden(true)
                    }
                    ForEach(layout.dates, id: \.self) { day in
                        let value = totals[day] ?? 0
                        let label = day.formatted(.dateTime.day().month(.wide).locale(locale))
                        Text(cal.component(.day, from: day).formatted(.number.locale(locale)))
                            .font(KesedarTypography.body(.caption).monospacedDigit())
                            .frame(maxWidth: .infinity, minHeight: 27)
                            .background(!hidden && value > 0 ? orange.opacity(0.24) : ink.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityLabel(Text(verbatim: label + ": " + amount(value)))
                    }
                }.accessibilityIdentifier("native-daily-spending-calendar")
            }
        }
    }

    private func localizedWeekdaySymbols(calendar: Calendar, locale: Locale) -> (short: [String], full: [String]) {
        var localized = calendar
        localized.locale = locale
        return (localized.shortStandaloneWeekdaySymbols, localized.standaloneWeekdaySymbols)
    }

    private func recentAmount(_ entry: Entry) -> String {
        let neutral = entry.walletMovement != nil && !entry.isExpense
        let cents = entry.income || neutral ? entry.cents : -entry.cents
        if entry.currency == displayCurrency { return amount(cents) }
        return NativeCurrency.display(cents, entry.currency, hidden: hidden)
    }

    private func amount(_ cents: Int64) -> String {
        if displayCurrency != NativeCurrency.primary {
            return NativeCurrency.display(cents, displayCurrency, hidden: hidden)
        }
        guard !hidden else { return "₺••••" }
        let rounded = (Decimal(cents.magnitude) / 100)
            .formatted(.number.precision(.fractionLength(cents.isMultiple(of: 100) ? 0 : 2)).locale(L10n.formattingLocale(for: L10n.currentSelection)))
        return (cents < 0 ? "−" : "") + "₺" + rounded
    }

    var body: some View {
        if dashboardMode {
            let skin = MobileSkin(dark: scheme == .dark)
            VStack(alignment: .leading, spacing: 17) {
                ForEach(layout) { widget in
                    let paint = WidgetPaint.overview(widget, dark: skin.dark)
                    let flat = WidgetPaint(background: skin.canvas, ink: skin.ink, accent: paint.accent, pattern: 0)
                    KesedarDashboardSection(skin: skin) {
                        content(widget, size: sizes[widget] ?? .medium, paint: flat)
                    }
                }
            }
        } else if previewMode, let widget = layout.first {
            referenceCard(widget, size: OverviewGrid.size(widget, sizes: sizes))
        } else if layout.isEmpty {
            Text("Özet’e widget eklemek için Düzeni düzenle’ye dokun.").foregroundStyle(.secondary)
        } else {
            let rows = OverviewGrid.rows(layout, sizes: sizes, columns: columns,
                                         rowStarts: rowStarts, compactEnabled: !typeSize.isAccessibilitySize)
            ForEach(rows) { row in
                if let receive = dropHandler(for: .before(row.id)) {
                    WidgetDropZone(label: nil, ink: ink, action: receive)
                }
                (row.compact ? AnyLayout(EqualWidgetColumns()) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))) {
                    if row.compact && row.widgets.count == 1 && row.alignRight {
                        vacantSlot(row, column: .left)
                    }
                    ForEach(row.widgets) { widget in
                        editableCard(widget, size: OverviewGrid.size(widget, sizes: sizes))
                            .modifier(OverviewCardMotion(active: dragSession != nil,
                                index: layout.firstIndex(of: widget) ?? 0, widget: widget, arrival: arrival))
                            .kesedarReveal((layout.firstIndex(of: widget) ?? 0) + 1, enabled: dragSession == nil)
                            .id(widget)
                    }
                    if row.compact && row.widgets.count == 1 && !row.alignRight {
                        vacantSlot(row, column: .right)
                    }
                }
            }
            if let receive = dropHandler(for: .end) {
                WidgetDropZone(label: L10n.text("Buraya bırak"), ink: ink, action: receive)
            }
        }
    }

    private func dropHandler(for target: WidgetDropTarget) -> ((WidgetDragPayload) -> Bool)? {
        guard let session = dragSession, let onWidgetDrop else { return nil }
        return { payload in
            guard payload.session == session else { return false }
            return onWidgetDrop(payload, target, !typeSize.isAccessibilitySize)
        }
    }

    @ViewBuilder private func vacantSlot(_ row: OverviewGrid.Row, column: OverviewColumn) -> some View {
        if let receive = dropHandler(for: .vacant(row.id, column)) {
            WidgetDropZone(label: L10n.text("Buraya bırak"), ink: ink, action: receive)
                .frame(maxWidth: .infinity)
        } else {
            Color.clear.frame(maxWidth: .infinity).accessibilityHidden(true)
        }
    }

    @ViewBuilder private func editableCard(_ widget: OverviewWidget, size: OverviewSize) -> some View {
        if let onWidgetEdit, let dragSession, let receive = dropHandler(for: .card(widget)) {
            WidgetDraggableTile(payload: .init(widget: widget, session: dragSession),
                title: widget.reference.title, ink: ink, paper: paper, onEdit: { onWidgetEdit(widget) }, onDrop: receive) {
                referenceCard(widget, size: size)
            }.accessibilityIdentifier("edit-widget-" + widget.rawValue)
        } else {
            referenceCard(widget, size: size)
        }
    }

    private func referenceCard(_ widget: OverviewWidget, size: OverviewSize) -> some View {
        let paint = WidgetPaint.overview(widget, dark: scheme == .dark)
        let height = size.standardHeight
        let padding: CGFloat = size == .small ? 13 : 17
        let radius: CGFloat = widget == .classicSpending ? 25 : 20
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if size.standardHeight != nil, let kind = FeatureWidgetKind(widget), let model = featureWidgetContent(kind) {
            return AnyView(KesedarFeatureWidget(kind: kind, model: model, size: size)
                .accessibilityIdentifier("widget-" + widget.rawValue))
        }
        return AnyView(Group {
            if widget == .classicSpending, let height, !typeSize.isAccessibilitySize {
                classicSpendingCard(size: size)
                    .padding(padding)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .frame(height: height, alignment: .topLeading)
            } else if let height, !typeSize.isAccessibilitySize {
                ViewThatFits(in: .vertical) {
                    cardBody(widget, size: size, paint: paint).fixedSize(horizontal: false, vertical: true)
                    if supportsReadableFallback(widget) {
                        VStack(alignment: .leading, spacing: 5) {
                            compactSummary(widget, size: size, paint: paint)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    ScrollView {
                        cardBody(widget, size: size, paint: paint)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(padding)
                .frame(height: height, alignment: .topLeading)
            } else {
                cardBody(widget, size: size, paint: paint)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(padding)
                    .frame(maxWidth: .infinity, minHeight: height ?? 280, alignment: .topLeading)
            }
        }
        .foregroundStyle(paint.ink)
        .tint(paint.accent)
        .background {
            if widget == .classicSpending {
                LinearGradient(colors: [WidgetPaint.color(0x1E1C4B), WidgetPaint.color(0x313889)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                paint.overviewSurface.accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .clipShape(shape)
        .overlay {
            if widget == .classicSpending {
                shape.strokeBorder(WidgetPaint.color(0x8497F4).opacity(0.45), lineWidth: 0.8)
                    .allowsHitTesting(false).accessibilityHidden(true)
            } else if let editorial = paint.editorial {
                shape.strokeBorder(editorial.ornament.opacity(0.28), lineWidth: 0.7)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityIdentifier("widget-" + widget.rawValue))
    }

    func featureWidgetContent(_ kind: FeatureWidgetKind) -> FeatureWidgetContent? {
        let locale = L10n.formattingLocale(for: L10n.currentSelection)
        func percent(_ value: Double) -> String {
            value.formatted(.percent.precision(.fractionLength(0)).locale(locale))
        }
        switch kind {
        case .limit:
            guard let card = options.favoriteCard else {
                return .init(heading: L10n.text("Kart limiti"), subtitle: L10n.text("Kullanılabilir limit"), amount: "—", smallPrimary: L10n.text("Favori kart seçilmedi."))
            }
            guard let status = creditSettings.status(for: card, entries: allEntries) else {
                return .init(heading: L10n.text("Kart limiti"), subtitle: card, amount: "—", smallPrimary: L10n.text("Kart limiti tanımlı değil."), cardName: card)
            }
            guard let available = status.available else {
                return .init(heading: L10n.text("Kart limiti"), subtitle: card, amount: "—", smallPrimary: L10n.text("Bilinmiyor"),
                             smallSecondary: L10n.interpolate("Limit {0}", [amount(status.limit)]), cardName: card)
            }
            let used = status.limit - available
            let ratio = Double(used) / Double(max(1, status.limit))
            return .init(heading: L10n.text("Kart limiti"), subtitle: L10n.text("Kalan limit · tahmini") + " · " + card, amount: amount(available),
                         smallPrimary: hidden ? L10n.text("Tutarlar gizli") : L10n.interpolate("{0} kullanım", [percent(ratio)]),
                         smallSecondary: L10n.interpolate("Limit {0}", [amount(status.limit)]), progress: hidden ? nil : ratio,
                         progressText: hidden ? nil : percent(ratio),
                         details: [.init(label: L10n.text("Toplam limit"), value: amount(status.limit)), .init(label: L10n.text("Kullanılan"), value: amount(used))], cardName: card)
        case .installments:
            let timeline = history([0, 1, 2], installmentOnly: true)
            let maxValue = max(1, timeline.map(\.value).max() ?? 0)
            let rows: [FeatureWidgetContent.Detail] = timeline.map { point in
                .init(label: point.month.formatted(.dateTime.month(.abbreviated).locale(locale)).capitalized,
                      value: amount(point.value), fill: hidden ? nil : Double(point.value) / Double(maxValue))
            }
            return .init(heading: L10n.text("Bu ayki taksitler"), subtitle: L10n.text("Bu ay ödenecek"),
                         amount: amount(monthlyPlans.reduce(0) { $0 + $1.cents }),
                         smallPrimary: monthlyPlans.isEmpty ? L10n.text("Bu ay taksit yok") : L10n.interpolate("{0} aktif taksit", [String(monthlyPlans.count)]),
                         smallSecondary: selectedMonth.formatted(.dateTime.month(.wide).locale(locale)).capitalized,
                         details: rows)
        case .goal:
            guard let goal = goals.first(where: { $0.id == options.selectedGoal }) else {
                return .init(heading: L10n.text("Birikim hedefi"), subtitle: L10n.text("Şu ana kadar biriken"), amount: "—", smallPrimary: L10n.text("Bir hedef seç."))
            }
            let ratio = Double(goal.saved) / Double(max(1, goal.target))
            return .init(heading: L10n.text("Birikim hedefi"), subtitle: goal.title, amount: amount(goal.saved),
                         smallPrimary: L10n.interpolate("Hedef {0}", [amount(goal.target)]),
                         smallSecondary: hidden ? nil : L10n.interpolate("{0} tamamlandı", [percent(ratio)]), progress: hidden ? nil : ratio,
                         progressText: hidden ? nil : percent(ratio),
                         details: [.init(label: L10n.text("Hedef"), value: amount(goal.target)),
                                   .init(label: L10n.text("Kalan"), value: amount(max(0, goal.target - goal.saved)))])
        case .categories:
            var ranked: [(label: String, value: Int64)] = []
            for row in categoryTotals {
                let name = categories.first(where: { $0.id == row.key })?.name ?? L10n.text("Kategorisiz")
                ranked.append((label: name, value: row.value))
            }
            let total = spending
            var rows: [FeatureWidgetContent.Detail] = []
            for item in ranked.prefix(3) {
                let share: String? = hidden || total <= 0 ? nil : percent(Double(item.value) / Double(total))
                rows.append(FeatureWidgetContent.Detail(label: item.label, value: amount(item.value), share: share))
            }
            let lead = ranked.first
            return .init(heading: L10n.text("Kategori dağılımı"), subtitle: L10n.text("Bu ayki harcama"), amount: amount(spending),
                         smallPrimary: lead.map { L10n.interpolate("En çok: {0}", [$0.label]) } ?? L10n.text("Harcama kaydı yok"),
                         smallSecondary: lead.map { amount($0.value) }, details: rows)
        }
    }

    private func cardBody(_ widget: OverviewWidget, size: OverviewSize, paint: WidgetPaint) -> some View {
        VStack(alignment: .leading, spacing: size == .small ? 6 : 9) {
            if size == .small && WidgetReference.compactSummaries.contains(widget) {
                compactSummary(widget, size: size, paint: paint)
            } else {
                content(widget, size: size, paint: paint)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func classicSpendingCard(size: OverviewSize) -> some View {
        let balance = KesedarCurrentMonthBalance(selectedMonth: selectedMonth, rows: entries, allEntries: allEntries)
        let isCurrent = Calendar.current.isDate(selectedMonth, equalTo: balance.month, toGranularity: .month)
        let top = isCurrent ? categoryTotals.first : nil
        let caption = top.flatMap { row in categories.first { $0.id == row.key }?.name } ?? L10n.text("Kategorisiz")
        let subtext = WidgetPaint.color(0xD6D8F0)
        return VStack(alignment: .leading, spacing: size == .small ? 4 : 8) {
            HStack(spacing: 5) {
                Circle().fill(WidgetPaint.color(0xFF8126)).frame(width: 8, height: 8).accessibilityHidden(true)
                Text("kesedar").font(KesedarTypography.body(.subheadline, weight: .bold)).foregroundStyle(.white)
            }.accessibilityAddTraits(.isHeader)
            Text(L10n.text(KesedarCurrentMonthBalance.title)).font(KesedarTypography.body(.caption, weight: .semibold)).foregroundStyle(subtext)
            Text(amount(balance.net)).font(KesedarNumberFont.fixed(size == .small ? 26 : 36))
                .foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.48)
            Text(L10n.interpolate("Harcama: {0}", [amount(balance.spent)])).font(KesedarTypography.body(.caption2)).foregroundStyle(subtext)
                .lineLimit(1).minimumScaleFactor(0.65)

            Spacer(minLength: 3)
            if let top {
                HStack(spacing: 4) {
                    Text(caption).lineLimit(1).truncationMode(.tail)
                    Text(amount(top.value)).font(mono(11)).lineLimit(1).minimumScaleFactor(0.65).layoutPriority(1)
                }
                .font(KesedarTypography.body(.caption)).foregroundStyle(.white)
                .accessibilityElement(children: .ignore).accessibilityLabel(caption + " " + amount(top.value))
                if !hidden {
                    WidgetProgress(value: Double(top.value), total: Double(max(1, spending)),
                                   tint: WidgetPaint.color(0x8BAEF7))
                }
            } else if balance.spent == 0 {
                Text("Harcama kaydı yok").font(KesedarTypography.body(.caption)).foregroundStyle(subtext)
            }
        }.frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 140 : nil,
                maxHeight: typeSize.isAccessibilitySize ? nil : .infinity, alignment: .topLeading)
    }

    private func supportsReadableFallback(_ widget: OverviewWidget) -> Bool {
        WidgetReference.compactSummaries.contains(widget) ||
            [.budget, .categoryBudget, .favoriteCard, .singleGoal, .emergency, .creditDebt, .goalCalendar,
             .wasteRadar, .shortcut, .shortcuts, .allCards, .allBanks, .natural]
            .contains(widget)
    }

    @ViewBuilder private func compactSummary(_ widget: OverviewWidget, size: OverviewSize, paint: WidgetPaint) -> some View {
        let locale = L10n.formattingLocale(for: L10n.currentSelection)
        let maxRows = size == .small ? 2 : 3
        widgetLabel(widget == .combined && size == .small ? "Ay özeti" : widget.reference.title, paint)
        switch widget {
        case .combined:
            compactValue(amount(net), hint: L10n.text("Net kalan"), paint: paint)
            compactRows([(L10n.text("Gelir"), amount(revenue)), (L10n.text("Harcama"), amount(spending)), (L10n.text("Yatırım"), amount(investing))],
                        paint: paint, shortLabels: size == .small)
        case .balance:
            compactRows([(L10n.text("Harcama"), amount(spending)), (L10n.text("Yatırım"), amount(investing)), (L10n.text("Kalan"), amount(net))], paint: paint)
        case .sharedLimit: EmptyView() // Decoding compatibility only.
        case .goals:
            let open = goals.filter { !$0.closed }
            compactValue("\(open.count)", hint: L10n.text("Açık hedef"), paint: paint)
            compactRows([(L10n.text("Ayrılan"), amount(open.reduce(0) { $0 + $1.saved }))], paint: paint)
        case .futureInstallments:
            let points = futureInstallmentPoints
            compactValue(amount(points.reduce(0) { $0 + $1.value }), hint: L10n.text("Gelecek 6 ay toplamı"), paint: paint)
            if !hidden { miniBars(points.map(\.value), paint: paint, height: 24) }
        case .categories, .topCategories:
            let best = categoryTotals.prefix(3).map { item in
                (categories.first { $0.id == item.key }?.name ?? L10n.text("Kategorisiz"), amount(item.value))
            }
            if best.isEmpty { Text("Harcama kaydı yok.").font(KesedarTypography.body(.caption)) }
            compactRows(best, paint: paint)
        case .recent:
            let latest = entries.sorted { $0.date > $1.date }.prefix(maxRows).map { item in
                (item.title, recentAmount(item))
            }
            if latest.isEmpty { Text("İşlem kaydı yok.").font(KesedarTypography.body(.caption)) }
            compactRows(latest, paint: paint)
        case .monthEnd:
            compactValue(days.elapsed == 0 ? L10n.text("Dönem başlamadı") : amount(spending * Int64(days.total) / Int64(days.elapsed)),
                         hint: L10n.text("Tahmini ay sonu harcaması"), paint: paint)
        case .cutoff:
            cardDates(title: "En yakın kesim", due: false, compact: true)
        case .assets:
            let totals = accountTotals
            if totals.isEmpty { Text("Tam bakiye kaydı yok.").font(KesedarTypography.body(.caption)) }
            compactRows(totals.prefix(maxRows).map { row in
                (row.id, row.amount.map { NativeCurrency.display($0, row.id, hidden: hidden) } ?? L10n.text("Bilinmiyor"))
            }, paint: paint)
        case .goalHistory:
            let points = contributionPoints
            compactValue(amount(points.reduce(0) { $0 + $1.value }), hint: L10n.text("Son 6 ayda ayrılan"), paint: paint)
            if !hidden { miniBars(points.map(\.value), paint: paint, height: 24) }
        case .activeInstallments:
            compactValue(amount(monthlyPlans.reduce(0) { $0 + $1.cents }), hint: L10n.interpolate("{0} aktif taksit", [String(monthlyPlans.count)]), paint: paint)
        case .almostDone:
            let ending = endingPlans.map { ($0.plan.title, L10n.interpolate("{0} taksit", [String($0.count)])) }
            if ending.isEmpty { Text("Yakında bitecek taksit yok.").font(KesedarTypography.body(.caption)) }
            compactRows(Array(ending.prefix(2)), paint: paint)
        case .trend, .monthlyComparison:
            let points = history(Array(-5...0), installmentOnly: false)
            compactValue(amount(spending), hint: L10n.text("Seçili ay harcaması"), paint: paint)
            if !hidden { miniBars(points.map(\.value), paint: paint, height: 27) }
        case .budget, .categoryBudget:
            let category = categories.first { $0.id == options.budgetCategory(for: displayCurrency) }
            let total = widget == .budget ? spending : expenses.filter { $0.categoryID == category?.id }.reduce(0) { $0 + $1.cents }
            let cap = widget == .budget ? displayedBudget.monthly : (category == nil ? nil : displayedBudget.category)
            if let cap {
                let over = total > cap
                compactValue(amount(abs(cap - total)), hint: over ? "Bütçe aşımı" : "Kalan bütçe", paint: paint)
                compactRows([(L10n.text("Harcanan"), amount(total)), (L10n.text("Bütçe"), amount(cap))], paint: paint)
                if !hidden {
                    WidgetProgress(value: Double(min(total, cap)), total: Double(cap), tint: paint.accent)
                }
            } else {
                Text(widget == .budget ? "Aylık bütçe tanımlı değil." : "Kategori bütçesi tanımlı değil.")
                    .font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
            }
        case .favoriteCard:
            if let card = options.favoriteCard {
                let status = creditSettings.status(for: card, entries: allEntries)
                HStack(spacing: 5) {
                    Text(card).font(KesedarTypography.body(.caption2, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    if let brand = CardBrand(rawValue: card) {
                        KesedarCardThumbnail(brand: brand, width: 36)
                    }
                }
                compactValue(status?.available.map(amount) ?? L10n.text("Bilinmiyor"), hint: L10n.text("Kalan limit"), paint: paint)
                if let status {
                    compactRows([(L10n.text("Limit"), amount(status.limit))], paint: paint)
                    if !hidden, let available = status.available, status.limit > 0 {
                        WidgetProgress(value: Double(status.limit - available), total: Double(status.limit), tint: paint.accent)
                    }
                }
            } else { Text("Favori kart seçilmedi.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary) }
        case .singleGoal, .emergency:
            let id = widget == .emergency ? (options.emergencyGoal ?? options.selectedGoal) : options.selectedGoal
            if let goal = goals.first(where: { $0.id == id }) {
                Text(goal.title).font(KesedarTypography.body(.caption, weight: .semibold)).lineLimit(2)
                compactRows([(L10n.text("Ayrılan"), amount(goal.saved)), (L10n.text("Hedef"), amount(goal.target))], paint: paint)
                if !hidden {
                    WidgetProgress(value: Double(min(goal.saved, goal.target)), total: Double(max(1, goal.target)), tint: paint.accent)
                }
            } else { Text("Birikim hedefi seçilmedi.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary) }
        case .creditDebt, .allCards:
            let groups = widget == .allCards ? cardGroups : relevantCardGroups
            let balances = groups.map { item in
                let value = widget == .allCards ? creditSettings.status(for: item.card, entries: allEntries)?.available
                    : creditSettings.payable(for: item.card, inDueMonth: selectedMonth, entries: allEntries)
                return (L10n.text(item.key), value.map(amount) ?? L10n.text("Bilinmiyor"))
            }
            if balances.isEmpty {
                Text("Kayıtlı kart hareketi yok.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
            } else {
                compactRows(balances, paint: paint)
                Text("Yerel kayıtlara göre tahmin.").font(KesedarTypography.body(.caption2)).foregroundStyle(paint.secondary)
            }
        case .goalCalendar:
            let scheduled = goals.filter { !$0.closed && $0.due != nil }
                .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
            let dates = scheduled.prefix(maxRows).compactMap { goal -> (String, String)? in
                guard let date = goal.due else { return nil }
                return (goal.title, date.formatted(.dateTime.day().month(.abbreviated).locale(locale)))
            }
            if dates.isEmpty { Text("Tarihli açık hedef yok.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary) }
            compactRows(dates, paint: paint)
            if scheduled.count > maxRows { Text("+\(scheduled.count - maxRows) hedef").font(KesedarTypography.body(.caption2)).foregroundStyle(paint.secondary) }
        case .wasteRadar:
            let increases = categoryIncreases
            compactRows(increases.prefix(maxRows).map { row in
                (categories.first { $0.id == row.key }?.name ?? L10n.text("Kategorisiz"), amount(row.value))
            }, paint: paint)
            Text(increases.isEmpty ? "Geçen aya göre artan kategori yok." : "Geçen aya göre artış")
                .foregroundStyle(paint.secondary).font(KesedarTypography.body(.caption2))
        case .shortcut, .shortcuts:
            if let first = shortcuts.first {
                Button { onPrefill(first.prefill) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "bolt.fill").accessibilityHidden(true)
                        Text(first.name).lineLimit(2)
                        Spacer(minLength: 0)
                        Text(amount(first.prefill.cents)).lineLimit(1).minimumScaleFactor(0.7)
                    }.font(KesedarTypography.body(.caption, weight: .semibold)).frame(minHeight: 36)
                }.buttonStyle(KesedarPress())
                if widget == .shortcuts, shortcuts.count > 1 {
                    Menu("Diğer kısayollar") {
                        ForEach(shortcuts.dropFirst()) { item in
                            Button(item.name, systemImage: "bolt.fill") { onPrefill(item.prefill) }
                        }
                    }.font(KesedarTypography.body(.caption, weight: .semibold))
                }
            } else { Text("Henüz kısayol yok.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary) }
        case .allBanks:
            compactRows(bankAccounts.prefix(maxRows).map { bank in
                (bank.name, bankDisplay(bank))
            }, paint: paint)
            if bankAccounts.isEmpty { Text("Kayıtlı hesap yok.").font(KesedarTypography.body(.caption)) }
            if bankAccounts.count > maxRows { Text("+\(bankAccounts.count - maxRows) hesap · Kartlar’da gör").font(KesedarTypography.body(.caption2)) }
        case .natural:
            if previewMode { Text("Örn. market 250 TL").font(KesedarTypography.body(.caption)) }
            else {
                TextField("Örn. market 250 TL", text: $naturalText)
                    .textFieldStyle(.roundedBorder).font(KesedarTypography.body(.caption))
            }
            Button("Önizleme oluştur") {
                guard let draft = NativeEntryPrefill.parse(naturalText) else { naturalError = true; return }
                naturalError = false; onPrefill(draft)
            }.font(KesedarTypography.body(.caption, weight: .semibold)).buttonStyle(.bordered)
            if naturalError { Text("Açıklama ve tutarı birlikte yaz.").font(KesedarTypography.body(.caption2)) }
        case .bills:
            if let next = upcomingCardDates(due: true).first, let date = next.date {
                compactValue(date.formatted(.dateTime.day().month(.abbreviated).locale(locale)), hint: next.name, paint: paint)
                compactRows([(L10n.text("Tahmini ödeme"), creditSettings.payable(for: next.card, through: date, entries: allEntries)
                    .map(amount) ?? L10n.text("Bilinmiyor"))], paint: paint)
            } else { Text("Yaklaşan kart ödeme tarihi yok.").font(KesedarTypography.body(.caption)) }
        default:
            EmptyView()
        }
    }

    private func compactValue(_ value: String, hint: String, paint: WidgetPaint) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(hint)).font(KesedarTypography.body(.caption2)).foregroundStyle(paint.secondary)
            Text(L10n.text(value)).font(mono(19)).lineLimit(1).minimumScaleFactor(0.64).foregroundStyle(paint.ink)
        }
    }

    private func compactRows(_ rows: [(String, String)], paint: WidgetPaint, shortLabels: Bool = false) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { row in
            HStack(spacing: 6) {
                Text(row.element.0).lineLimit(shortLabels ? 1 : 2).truncationMode(.tail).minimumScaleFactor(0.76)
                Spacer(minLength: 0)
                Text(L10n.text(row.element.1)).lineLimit(1).minimumScaleFactor(0.67).layoutPriority(1)
                    .font(KesedarNumberFont.isFinancial(row.element.1) ? KesedarNumberFont.font(.caption2, weight: .semibold) : .caption2.weight(.semibold))
            }.font(KesedarTypography.body(.caption2)).foregroundStyle(paint.secondary)
                .accessibilityElement(children: .ignore).accessibilityLabel(row.element.0 + " " + row.element.1)
        }
    }

    @ViewBuilder private func content(_ widget: OverviewWidget, size: OverviewSize, paint: WidgetPaint) -> some View {
            switch widget {
            case .classicSpending:
                classicSpendingCard(size: size)
            case .summary, .spending:
                widgetLabel("Harcama", paint)
                Spacer(minLength: 0)
                headlineAmount(amount(spending))
                if priorSpending > 0 && !hidden {
                    let ratio = Double(spending - priorSpending) / Double(priorSpending)
                    Text(L10n.interpolate("{0} geçen aya göre", [(ratio >= 0 ? "↑ " : "↓ ") + abs(ratio).formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection)))]))
                        .foregroundStyle(paint.secondary).font(KesedarTypography.body(.caption))
                } else {
                    Text("Önceki ay karşılaştırması yok").foregroundStyle(paint.secondary).font(KesedarTypography.body(.caption))
                }
                if size != .small, !hidden {
                    miniBars(history(Array(-5...0), installmentOnly: false).map(\.value), paint: paint, height: 70)
                }
            case .accounts:
                Text("Hesaplar").font(KesedarTypography.body(.headline))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120))], spacing: 8) {
                    ForEach(creditSettings.trackedCardNames + ["Kartsız"], id: \.self) { name in
                        let total = expenses.filter { ($0.card ?? L10n.text("Kartsız")) == name }.reduce(Int64.zero) { $0 + $1.cents }
                        VStack(alignment: .leading, spacing: 8) {
                            Label(name, systemImage: name == "Kartsız" ? "banknote" : "creditcard").font(KesedarTypography.body(.caption))
                            Text(amount(total)).font(KesedarNumberFont.font())
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .foregroundStyle(paint.ink)
                            .background(paint.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
                    }
                }
            case .categories:
                widgetLabel(dashboardMode ? "Kategori dağılımı" : "Kategoriler", paint)
                let rows = categoryTotals
                if rows.isEmpty {
                    Text("Bu ay için harcama kaydı yok.").foregroundStyle(paint.secondary)
                } else if dashboardMode {
                    if !hidden && !typeSize.isAccessibilitySize {
                        Chart(Array(rows.enumerated()), id: \.offset) { item in
                            SectorMark(angle: .value("Harcama", item.element.value), angularInset: 1.2)
                                .foregroundStyle(WidgetPaint.color(Self.chartColors[item.offset % Self.chartColors.count]))
                        }
                        .chartLegend(.hidden).frame(height: 155)
                        .accessibilityHidden(true)
                    }
                    categoryLegend(rows: rows, limit: rows.count)
                } else {
                    let large = size == .large || size == .wide
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 14) {
                            if !hidden { categoryRing(rows: rows, diameter: large ? 124 : 92, paint: paint) }
                            categoryLegend(rows: rows, limit: large ? 9 : 4)
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            if !hidden { categoryRing(rows: rows, diameter: 92, paint: paint) }
                            categoryLegend(rows: rows, limit: large ? 9 : 4)
                        }
                    }
                }
            case .income:
                widgetLabel("Gelir", paint)
                Spacer(minLength: 0)
                headlineAmount(amount(revenue))
                Text("Bu ay").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
            case .investing:
                widgetLabel("Yatırım", paint)
                Spacer(minLength: 0)
                headlineAmount(amount(investing))
                Text("Bu ay yatırıma ayrılan").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
            case .net:
                widgetLabel("Net kalan", paint)
                Spacer(minLength: 0)
                headlineAmount((!hidden ? (net < 0 ? "▼ " : "▲ ") : "") + amount(net))
                    .foregroundStyle(WidgetPaint.color(net < 0 ? (scheme == .dark ? 0xFF8F85 : 0xB42318) : (scheme == .dark ? 0x5CC4B8 : 0x0B6B63)))
                Text(size == .small ? "Bu ay" : "Gelir − harcama − yatırım").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
            case .combined:
                widgetLabel(L10n.interpolate("{0} özeti", [selectedMonth.formatted(.dateTime.month(.wide).locale(L10n.formattingLocale(for: L10n.currentSelection))).capitalized]), paint)
                Text("Toplam gelir").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                headlineAmount(amount(revenue))
                let green = WidgetPaint.color(scheme == .dark ? 0x5CC4B8 : 0x0B6B63)
                let rows: [(String, Int64, Color)] = [("Harcama", spending, paint.accent), ("Yatırım", investing, paint.ink), ("Kalan", net, green)]
                if !hidden && revenue > 0 {
                    GeometryReader { proxy in
                        let denominator = Double(max(1, max(revenue, spending + investing)))
                        HStack(spacing: 3) {
                            ForEach(Array(rows.enumerated()), id: \.offset) { row in
                                if row.element.1 > 0 { Rectangle().fill(row.element.2)
                                    .frame(width: max(0, (proxy.size.width - 6) * Double(row.element.1) / denominator)) }
                            }
                            Spacer(minLength: 0)
                        }
                    }.frame(height: 14).clipShape(RoundedRectangle(cornerRadius: 7))
                        .kesedarGrow(.horizontal, enabled: !previewMode).accessibilityHidden(true)
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { row in
                    let suffix = !hidden && revenue > 0
                        ? " · " + (Double(row.element.1) / Double(revenue)).formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection))) : ""
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(row.element.2).frame(width: 10, height: 10)
                            .padding(.top, 4).accessibilityHidden(true)
                        WidgetDataRow(row.element.0, value: amount(row.element.1) + suffix)
                    }.font(KesedarTypography.body(.subheadline))
                }
                if size == .large, let budget = displayedBudget.monthly {
                    WidgetDataRow(L10n.text("Aylık bütçe"), value: amount(budget)).font(KesedarTypography.body(.caption))
                    if !hidden { WidgetProgress(value: Double(min(spending,budget)), total: Double(budget), tint: paint.accent).kesedarGrow(.horizontal, enabled: !previewMode) }
                }
            case .balance:
                widgetLabel("Gelirin dağılımı", paint)
                let pieces = [("Harcama", spending), ("Yatırım", investing), ("Kalan", net)]
                ForEach(Array(pieces.enumerated()), id: \.offset) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        let ratio = revenue > 0 ? Double(item.element.1) / Double(revenue) : nil
                        WidgetDataRow(item.element.0, value: hidden ? "•••" :
                            ratio.map { $0.formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection))) } ?? "—")
                            .font(KesedarTypography.body(.subheadline))
                        if !hidden, let ratio { WidgetProgress(value: min(1, max(0, ratio)), tint: paint.accent).kesedarGrow(.horizontal, enabled: !previewMode) }
                        if size == .large { Text(amount(item.element.1)).font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary) }
                    }
                }
            case .savings:
                widgetLabel("Tasarruf oranı", paint)
                let value = revenue > 0 ? Double(investing + net) / Double(revenue) : nil
                headlineAmount(hidden ? "•••" : value.map { $0.formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection))) } ?? L10n.text("Gelir kaydı yok"))
                Text(size == .medium ? "Hesap: (yatırım + net kalan) ÷ gelir" : "Yatırım + kalan / gelir")
                    .font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                if !hidden, let value { WidgetProgress(value: min(1, max(0, value)), tint: paint.accent).kesedarGrow(.horizontal, enabled: !previewMode) }
            case .dailyAverage:
                metric(widget.rawValue, value: days.elapsed == 0 ? "Dönem başlamadı" : amount(spending / Int64(days.elapsed)),
                       icon: "calendar", tone: orange)
            case .monthEnd:
                panel(widget.rawValue) {
                    Text(days.elapsed == 0 ? "Dönem başlamadı" : amount(spending * Int64(days.total) / Int64(days.elapsed)))
                        .font(KesedarNumberFont.font(.title2))
                    Text("Günlük harcama hızına göre tahmin").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .goals:
                panel(widget.reference.title) {
                    if goals.isEmpty { Text("Henüz birikim hedefin yok.").foregroundStyle(paint.secondary) }
                    ForEach(goals.prefix(6)) { goal in
                        WidgetDataRow(goal.title, value: amount(goal.saved))
                        if !hidden { WidgetProgress(value: Double(min(goal.saved, goal.target)), total: Double(max(goal.target, 1)), tint: .green) }
                    }
                }
            case .thisMonthInstallments:
                metric(widget.rawValue, value: amount(monthlyPlans.reduce(0) { $0 + $1.cents }), icon: "calendar.badge.clock", tone: orange)
            case .remainingInstallments:
                metric(widget.rawValue, value: amount(remaining), icon: "clock", tone: orange)
                    .accessibilityIdentifier("native-remaining-installment-total")
            case .futureInstallments:
                let points = futureInstallmentPoints
                widgetLabel("Gelecek 6 ayın taksitleri", paint)
                headlineAmount(amount(points.reduce(0) { $0 + $1.value }))
                periodBars(points, paint: paint, barHeight: size == .medium ? 40 : 70, showsValues: true)
            case .activeInstallments:
                panel(widget.rawValue) {
                    if monthlyPlans.isEmpty { Text("Bu ay aktif taksit yok.").foregroundStyle(paint.secondary) }
                    ForEach(monthlyPlans.sorted { $0.date < $1.date }.prefix(8), id: \.postingID) { entry in
                        WidgetDataRow(entry.title, value: amount(entry.cents))
                    }
                }
            case .trend:
                widgetLabel("Harcama trendi", paint)
                let points = history(Array(-5...0), installmentOnly: false)
                periodBars(points, paint: paint)
                if let first = points.first, let last = points.last {
                    Text(shortMonth(first.month) + ": " + amount(first.value) + " → " + shortMonth(last.month) + ": " + amount(last.value))
                        .font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .topCategories:
                panel(widget.rawValue) {
                    if categoryTotals.isEmpty { Text("Bu ay harcama kaydı yok.").foregroundStyle(paint.secondary) }
                    ForEach(Array(categoryTotals.prefix(5)), id: \.key) { row in
                        WidgetDataRow(categories.first(where: { $0.id == row.key })?.name ?? L10n.text("Kategorisiz"),
                                       value: amount(row.value))
                    }
                }
            case .allCards:
                panel(widget.rawValue) {
                    ForEach(cardGroups, id: \.key) { item in
                        let status = creditSettings.status(for: item.card, entries: allEntries)
                        HStack(spacing: 7) {
                            if let brand = CardBrand(rawValue: item.card) {
                                KesedarCardThumbnail(brand: brand, width: 35).frame(width: 43)
                            }
                            WidgetDataRow(L10n.text(item.key), value: status?.available.map(amount) ?? L10n.text("Kalan limit bilinmiyor"))
                        }
                    }
                    Text("Kalan limit, kaydedilen işlemlere göre tahmindir.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .sharedLimit: EmptyView() // Decoding compatibility only.
            case .cutoff:
                cardDates(title: widget.rawValue, due: false, compact: size == .small)
            case .due:
                cardDates(title: widget.rawValue, due: true, compact: size == .small)
            case .allowance:
                panel(widget.rawValue) {
                    if let budget = displayedBudget.monthly {
                        let day = previewMode ? 1 : periodDay
                        let end = FinancePeriod.end(selectedMonth, day: day, calendar: displayCalendar)
                        if Date.now >= end {
                            Text(L10n.text("Dönem sona erdi.")).foregroundStyle(paint.secondary)
                        } else {
                            // Same convention as Home: full days after today, with a one-day floor on the last day.
                            let remainingDays = max(1, days.total - days.elapsed)
                            Text(amount(max(0, budget - spending) / Int64(remainingDays))).font(KesedarNumberFont.font(.title3))
                            Text("Kalan bütçe ÷ kalan gün").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                        }
                    } else { missingOption("Aylık bütçeyi tanımla.") }
                }
            case .favoriteCard:
                if let card = options.favoriteCard {
                    let status = creditSettings.status(for: card, entries: allEntries)
                    if size == .medium {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .bottom, spacing: 14) {
                                favoriteCardTile(card, value: status?.available.map(amount) ?? L10n.text("Bilinmiyor")).frame(minWidth: 138)
                                favoriteCardDetails(status, paint: paint).frame(minWidth: 110)
                            }
                            VStack(alignment: .leading, spacing: 10) {
                                favoriteCardTile(card, value: status?.available.map(amount) ?? L10n.text("Bilinmiyor"))
                                favoriteCardDetails(status, paint: paint)
                            }
                        }
                    } else {
                        favoriteCardTile(card, value: status?.available.map(amount) ?? L10n.text("Bilinmiyor"))
                        favoriteCardUsage(status, paint: paint)
                    }
                } else {
                    widgetLabel("Favori kredi kartı", paint)
                    HStack(spacing: 6) {
                        ForEach(creditSettings.trackedCardNames.prefix(3).compactMap(CardBrand.init(rawValue:))) { brand in
                            KesedarCardThumbnail(brand: brand, width: size == .small ? 29 : 45)
                        }
                    }
                    missingOption("Bir favori kart seç.")
                }
            case .creditLimit:
                widgetLabel(options.favoriteCard ?? "Kart limiti", paint, verbatim: options.favoriteCard != nil)
                if let card = options.favoriteCard,
                   let status = creditSettings.status(for: card, entries: allEntries),
                   let available = status.available {
                    let usage = max(0, Double(status.limit - available) / Double(status.limit))
                    let tone = usage >= 0.85 ? WidgetPaint.color(scheme == .dark ? 0xFF8F85 : 0xB42318) : paint.accent
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { limitRing(usage, paint: paint, tone: tone); limitAmount(available, usage: usage, paint: paint) }
                        VStack(alignment: .leading, spacing: 8) { limitRing(usage, paint: paint, tone: tone); limitAmount(available, usage: usage, paint: paint) }
                    }
                } else { missingOption("Favori kartın kullanılabilir limiti bilinmiyor.") }
            case .singleGoal:
                panel(widget.rawValue) {
                    if let goal = goals.first(where: { $0.id == options.selectedGoal }) {
                        Text(goal.title).font(KesedarTypography.body(.subheadline, weight: .bold))
                        WidgetDataRow(L10n.text("Ayrılan"), value: amount(goal.saved))
                        WidgetDataRow(L10n.text("Hedef"), value: amount(goal.target))
                        if !hidden { WidgetProgress(value: Double(min(goal.saved, goal.target)), total: Double(max(1, goal.target)), tint: .green) }
                    } else { missingOption("Bir hedef kasası seç.") }
                }
            case .goalCalendar:
                panel(widget.rawValue) {
                    let scheduled = goals.filter { !$0.closed && $0.due != nil }.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
                    if scheduled.isEmpty { Text("Tarihli açık hedef yok.").foregroundStyle(paint.secondary) }
                    ForEach(scheduled.prefix(6)) { goal in
                        if let due = goal.due {
                            WidgetDataRow(goal.title, value: due.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.formattingLocale(for: L10n.currentSelection))))
                        }
                    }
                }
            case .almostDone:
                panel(widget.rawValue) {
                    let ending = endingPlans
                    if ending.isEmpty { Text("Yakında bitecek taksit yok.").foregroundStyle(paint.secondary) }
                    ForEach(Array(ending.prefix(6)), id: \.plan.id) { row in
                        WidgetDataRow(row.plan.title, value: L10n.interpolate("{0} taksit", [String(row.count)]))
                    }
                }
            case .favoriteCategory:
                panel(widget.rawValue) {
                    if let category = categories.first(where: { $0.id == options.favoriteCategory }) {
                        WidgetDataRow(category.name, value: amount(expenses.filter { $0.categoryID == category.id }.reduce(0) { $0 + $1.cents }))
                    } else { missingOption("Bir favori kategori seç.") }
                }
            case .budget:
                budgetPanel(title: widget.rawValue, spending: spending, budget: displayedBudget.monthly, label: L10n.text("Aylık bütçe"))
            case .categoryBudget:
                if let category = categories.first(where: { $0.id == options.budgetCategory(for: displayCurrency) }) {
                    budgetPanel(title: widget.rawValue, spending: expenses.filter { $0.categoryID == category.id }.reduce(0) { $0 + $1.cents },
                                budget: displayedBudget.category, label: category.name)
                } else {
                    panel(widget.rawValue) { missingOption("Bir kategori ve kategori bütçesi seç.") }
                }
            case .monthlyComparison:
                historyPanel(widget.rawValue, points: history(Array(-3...0), installmentOnly: false))
            case .dailyCalendar:
                panel(widget.rawValue) { dailySpendingCalendar(paint) }
            case .bankFavorite:
                panel(widget.rawValue) {
                    if let bank = bankAccounts.first(where: { $0.id == options.favoriteBank }) {
                        WidgetDataRow(bank.name, value: bankDisplay(bank))
                    } else { missingOption("Bir favori banka hesabı seç.") }
                }
            case .allBanks:
                panel(widget.rawValue) {
                    if bankAccounts.isEmpty { Text("Kayıtlı banka hesabı yok.").foregroundStyle(paint.secondary) }
                    ForEach(bankAccounts) { bank in
                        WidgetDataRow(bank.name, value: bankDisplay(bank))
                    }
                }
            case .assets:
                panel(widget.reference.title) {
                    let totals = accountTotals
                    if totals.isEmpty { Text("Banka hesabı bulunamadı.").foregroundStyle(paint.secondary) }
                    ForEach(totals) { row in
                        WidgetDataRow(row.id, value: row.amount.map { NativeCurrency.display($0, row.id, hidden: hidden) } ?? L10n.text("Bilinmiyor"))
                    }
                    if totals.contains(where: { $0.amount == nil }) {
                        Text("En az bir hesabın başlangıç bakiyesi eksik.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                    }
                    Text("Para birimleri birbirine çevrilmez.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .creditDebt:
                panel(widget.rawValue) {
                    ForEach(relevantCardGroups, id: \.key) { item in
                        WidgetDataRow(L10n.text(item.key), value: creditSettings.payable(for: item.card, inDueMonth: selectedMonth, entries: allEntries).map(amount) ?? L10n.text("Takvim eksik"))
                    }
                    if relevantCardGroups.isEmpty { Text("Kayıtlı kart hareketi yok.").foregroundStyle(paint.secondary) }
                    Text("Yalnızca cihazdaki işlemlere göre tahmin; banka ekstresi değildir.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .bills:
                panel(widget.rawValue) {
                    let upcoming = upcomingCardDates(due: true).filter { $0.date != nil }
                    ForEach(upcoming, id: \.name) { item in
                        if let when = item.date {
                            let display = when.formatted(.dateTime.day().month(.wide).locale(L10n.formattingLocale(for: L10n.currentSelection)))
                            let payable = creditSettings.payable(for: item.card, through: when, entries: allEntries)
                            WidgetDataRow(item.name, value: display + " · " + (payable.map(amount) ?? L10n.text("Bilinmiyor")))
                        }
                    }
                    ForEach(monthlyPlans.prefix(5), id: \.postingID) { item in
                        WidgetDataRow(item.title, value: amount(item.cents)).font(KesedarTypography.body(.caption))
                    }
                    if upcoming.isEmpty && monthlyPlans.isEmpty { Text("Planlı ödeme kaydı yok.").foregroundStyle(paint.secondary) }
                    Text("Tarihler ayarlarına, tutarlar yerel kayıtlarına göre tahmindir.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .goalHistory:
                widgetLabel("Aylık katkı", paint)
                let points = contributionPoints
                periodBars(points, paint: paint)
                Text(L10n.interpolate("Son 6 ayda toplam {0}", [amount(points.reduce(0) { $0 + $1.value })]))
                    .font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
            case .emergency:
                panel(widget.rawValue) {
                    if let goal = goals.first(where: { $0.id == (options.emergencyGoal ?? options.selectedGoal) }) {
                        Text(goal.title).font(KesedarTypography.body(.subheadline, weight: .bold))
                        WidgetDataRow(L10n.text("Ayrılan"), value: amount(goal.saved))
                        WidgetDataRow(L10n.text("Hedef"), value: amount(goal.target))
                        if !hidden { WidgetProgress(value: Double(min(goal.saved, goal.target)), total: Double(max(1, goal.target)), tint: .green) }
                    } else { missingOption("Acil durum fonu için bir hedef kasası seç.") }
                }
            case .wasteRadar:
                panel(widget.rawValue) {
                    let increases = categoryIncreases
                    if increases.isEmpty { Text("Önceki aya göre artan kategori yok.").foregroundStyle(paint.secondary) }
                    ForEach(increases.prefix(3), id: \.key) { item in
                        WidgetDataRow(categories.first(where: { $0.id == item.key })?.name ?? L10n.text("Kategorisiz"), value: amount(item.value))
                    }
                    Text("Önceki aya göre artış; harcamanın gerekli olup olmadığını değerlendirmez.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .goalQuick:
                panel(widget.rawValue) {
                    if let target = goals.first(where: { $0.id == options.selectedGoal && !$0.closed }) {
                        Button(target.title, systemImage: "plus.circle") { onGoal(target) }.buttonStyle(.bordered)
                    } else { missingOption("Önce açık bir hedef kasası seç.") }
                }
            case .shortcut:
                panel(widget.rawValue) {
                    if let item = shortcuts.first { shortcutButton(item) }
                    else { Text("Ayarlar’dan işlem kısayolu oluştur.").foregroundStyle(paint.secondary) }
                }
            case .shortcuts:
                widgetLabel("İşlem kısayolları", paint)
                if shortcuts.isEmpty { Text("Ayarlar’dan işlem kısayolu oluştur.").foregroundStyle(paint.secondary) }
                LazyVGrid(columns: actionColumns, spacing: 8) {
                    ForEach(shortcuts) { item in shortcutButton(item) }
                }
            case .natural:
                panel(widget.rawValue) {
                    if previewMode {
                        Text("Örn. market 250 TL").font(KesedarTypography.body(.subheadline)).foregroundStyle(paint.ink)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                            .background(paint.ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
                    } else {
                        TextField("Örn. market 250 TL", text: $naturalText,
                                  prompt: Text("Örn. market 250 TL").foregroundStyle(paint.secondary))
                            .textFieldStyle(.plain).foregroundStyle(paint.ink)
                            .frame(minHeight: 44).padding(.horizontal, 10)
                            .background(paint.ink.opacity(0.13), in: RoundedRectangle(cornerRadius: 9))
                    }
                    Button("Önizleme oluştur") {
                        guard let draft = NativeEntryPrefill.parse(naturalText) else { naturalError = true; return }
                        naturalError = false
                        onPrefill(draft)
                    }.buttonStyle(.bordered)
                    Text(naturalError ? "Açıklama ve tutarı birlikte yaz: market 250 TL." : "Kaydetmeden önce formda kontrol edebilirsin.").font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                }
            case .quickExpense:
                Button { onQuick(.expense, 1) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("+").font(mono(34))
                        Spacer(minLength: 0)
                        Text("Harcama ekle").font(KesedarTypography.body(.subheadline, weight: .bold))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }.buttonStyle(KesedarPress(scale: 0.98)).accessibilityLabel("Harcama ekle")
            case .quickIncome:
                quick(widget.rawValue, kind: .income, icon: "arrow.down.left.circle")
            case .quickInvestment:
                quick(widget.rawValue, kind: .investment, icon: "chart.line.uptrend.xyaxis.circle")
            case .quickInstallments:
                quick(widget.rawValue, kind: .expense, icon: "calendar.badge.plus", installments: 2)
            case .quickPanel:
                widgetLabel("Hızlı işlem", paint)
                LazyVGrid(columns: actionColumns, spacing: 8) {
                    quick("Harcama", kind: .expense, icon: "plus", paint: paint)
                    quick("Gelir", kind: .income, icon: "plus", paint: paint)
                    quick("Yatırım", kind: .investment, icon: "plus", paint: paint)
                    quick("Taksit", kind: .expense, icon: "plus", installments: 2, paint: paint)
                }
            case .recent:
                widgetLabel("Son işlemler", paint)
                if entries.isEmpty { Text("Bu ay için işlem yok.").foregroundStyle(paint.secondary) }
                ForEach(entries.sorted { $0.date > $1.date }.prefix(size == .large ? 4 : 3), id: \.postingID) { entry in
                    let title = entry.title
                    let category = categories.first(where: { $0.id == entry.categoryID })?.name
                        ?? entry.walletMovement.map { L10n.text($0.title) }
                        ?? (entry.income ? "Gelir" : entry.isInvestment ? "Yatırım" : entry.isCardPayment ? "Kart ödemesi" : entry.isCardRefund ? "Kart iadesi" : "Harcama")
                    let detail = [category, entry.card].compactMap { $0 }.joined(separator: " · ")
                    let value = (!hidden && (entry.income || entry.isCardRefund) ? "+" : "") + recentAmount(entry)
                    HStack(alignment: .top, spacing: 10) {
                        Text(title.prefix(1).uppercased()).font(KesedarTypography.body(.subheadline, weight: .bold)).foregroundStyle(paint.accent)
                            .frame(width: 36, height: 36).background(paint.accent.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            WidgetDataRow(title, value: value).font(KesedarTypography.body(.subheadline, weight: .semibold))
                            Text(detail).font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.accessibilityElement(children: .combine)
                }
            }
    }

    @ViewBuilder private func widgetLabel(_ text: String, _ paint: WidgetPaint, verbatim: Bool = false) -> some View {
        let title = verbatim ? text : L10n.text(text)
        if dashboardMode {
            Text(title).font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
            Circle().fill(paint.accent).frame(width: 5, height: 5).accessibilityHidden(true)
            Text(verbatim ? title : title.uppercased(with: L10n.formattingLocale(for: L10n.currentSelection)))
                .font(KesedarTypography.body(.caption2, weight: .bold)).tracking(0.62)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .foregroundStyle(paint.muted).accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func mono(_ size: CGFloat) -> Font {
        dashboardMode ? KesedarNumberFont.font(weight: .semibold) : KesedarNumberFont.fixed(size)
    }

    private func headlineAmount(_ value: String) -> some View {
        Text(L10n.text(value)).font(KesedarNumberFont.font(.title))
            .lineLimit(1).minimumScaleFactor(0.48)
    }

    private func miniBars(_ values: [Int64], paint: WidgetPaint, height: CGFloat) -> some View {
        let maxValue = max(1, values.max() ?? 0)
        return HStack(alignment: .bottom, spacing: 8) {
            ForEach(Array(values.enumerated()), id: \.offset) { item in
                RoundedRectangle(cornerRadius: 4).fill(paint.accent.opacity(item.offset == values.count - 1 ? 1 : 0.5))
                    .frame(height: height * CGFloat(item.element) / CGFloat(maxValue)).frame(maxWidth: .infinity)
                    .kesedarGrow(.vertical, index: item.offset, enabled: !previewMode)
            }
        }.frame(height: height, alignment: .bottom).accessibilityHidden(true)
    }

    private static let chartColors: [UInt32] = [0xE8571F,0x9B5DE5,0x2FBF71,0xF2B134,0x3B82F6,0xE0558F,0x8BC34A,0x14B8A6,0x94A3B8]

    private func categoryRing(rows: [(key: UUID?, value: Int64)], diameter: CGFloat, paint: WidgetPaint) -> some View {
        let total = rows.reduce(0) { $0 + $1.value }
        return ZStack {
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                var start = -90.0
                let radius = diameter * 0.405
                for (index, row) in rows.enumerated() where total > 0 {
                    let arc = 360 * Double(row.value) / Double(total)
                    var path = Path()
                    path.addArc(center: center, radius: radius, startAngle: .degrees(start), endAngle: .degrees(start + arc), clockwise: false)
                    context.stroke(path, with: .color(WidgetPaint.color(Self.chartColors[index % Self.chartColors.count])), lineWidth: diameter * 0.19)
                    start += arc
                }
            }
            Text(amount(total)).font(mono(10)).lineLimit(1).minimumScaleFactor(0.55)
                .frame(width: diameter * 0.62).multilineTextAlignment(.center)
                .frame(width: diameter * 0.60)
        }.frame(width: diameter, height: diameter)
    }

    private func categoryLegend(rows: [(key: UUID?, value: Int64)], limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(rows.prefix(limit).enumerated()), id: \.offset) { item in
                HStack(alignment: .top, spacing: 6) {
                    Circle().fill(WidgetPaint.color(Self.chartColors[item.offset % Self.chartColors.count]))
                        .frame(width: 8, height: 8).padding(.top, 4).accessibilityHidden(true)
                    WidgetDataRow(categories.first(where: { $0.id == item.element.key })?.name ?? L10n.text("Kategorisiz"),
                                  value: amount(item.element.value))
                }.font(KesedarTypography.body(.caption))
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func favoriteCardTile(_ card: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Text(card).font(NativeTypeface.font(5, size: 16, relativeTo: .headline, fallback: .headline))
                    .lineLimit(1).minimumScaleFactor(0.76).layoutPriority(1)
                Spacer(minLength: 1)
                if let brand = CardBrand(rawValue: card) {
                    KesedarCardThumbnail(brand: brand, width: 46)
                }
            }
            Text("Kullanılabilir limit").font(KesedarTypography.body(.caption2)).fixedSize(horizontal: false, vertical: true).opacity(0.9)
            Text(L10n.text(value)).font(mono(17)).lineLimit(1).minimumScaleFactor(0.62)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func favoriteCardDetails(_ status: NativeCreditSettings.Status?, paint: WidgetPaint) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            widgetLabel("Kart limiti", paint)
            WidgetDataRow(L10n.text("Limit"), value: status.map { amount($0.limit) } ?? L10n.text("Bilinmiyor")).font(KesedarTypography.body(.caption))
            WidgetDataRow(L10n.text("Kullanılan"), value: status.flatMap { s in s.available.map { amount(max(0, s.limit - $0)) } } ?? L10n.text("Bilinmiyor")).font(KesedarTypography.body(.caption))
            favoriteCardUsage(status, paint: paint)
        }
    }

    @ViewBuilder private func favoriteCardUsage(_ status: NativeCreditSettings.Status?, paint: WidgetPaint) -> some View {
        if !hidden, let status, let available = status.available {
            let ratio = max(0, Double(status.limit - available) / Double(status.limit))
            WidgetProgress(value: min(1, ratio), tint: paint.accent)
            Text(L10n.interpolate("{0} kullanıldı", [ratio.formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection)))]))
                .font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
        }
    }

    private func limitRing(_ usage: Double, paint: WidgetPaint, tone: Color) -> some View {
        ZStack {
            Circle().strokeBorder(paint.ink.opacity(0.16), lineWidth: 7)
            if !hidden {
                Circle().trim(from: 0, to: min(1, usage)).stroke(tone, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90)).padding(3.5)
            }
            Text(hidden ? "•••" : usage.formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection))))
                .font(mono(12)).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(width: 64, height: 64)
    }

    private func limitAmount(_ value: Int64, usage: Double, paint: WidgetPaint) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(amount(value)).font(mono(15)).lineLimit(1).minimumScaleFactor(0.7)
            Text(!hidden && usage >= 0.85 ? "Yüksek kullanım" : "Kalan limit · tahmini")
                .font(KesedarTypography.body(.caption)).foregroundStyle(paint.secondary)
        }
    }

    private func shortMonth(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).locale(L10n.formattingLocale(for: L10n.currentSelection))).capitalized
    }

    private func periodBars(_ points: [NativeHistoryPoint], paint: WidgetPaint, barHeight: CGFloat = 70,
                            showsValues: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !hidden {
                miniBars(points.map(\.value), paint: paint, height: barHeight)
            }
            if showsValues && !hidden && typeSize.isAccessibilitySize {
                ForEach(points) { point in
                    WidgetDataRow(shortMonth(point.month), value: amount(point.value)).font(KesedarTypography.body(.caption))
                }
            } else {
                HStack(alignment: .top, spacing: 4) {
                    ForEach(points) { point in
                        VStack(spacing: 3) {
                            Text(shortMonth(point.month)).foregroundStyle(paint.secondary)
                                .lineLimit(1).minimumScaleFactor(0.85)
                            if showsValues && !hidden {
                                Text(amount(point.value)).font(KesedarNumberFont.font(.caption2, weight: .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.56)
                            }
                        }.font(KesedarTypography.body(.caption2))
                            .frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(hidden ? shortMonth(point.month) : shortMonth(point.month) + " " + amount(point.value))
                    }
                }
            }
        }
    }

    private var contributionPoints: [NativeHistoryPoint] {
        let cal = Calendar.current
        guard let start = cal.dateInterval(of: .month, for: selectedMonth)?.start else { return [] }
        let rows = goalHistory
        return (-5...0).compactMap { offset in
            guard let date = cal.date(byAdding: .month, value: offset, to: start) else { return nil }
            return NativeHistoryPoint(month: date, value: rows.filter { cal.isDate($0.date, equalTo: date, toGranularity: .month) }.reduce(0) { $0 + $1.value })
        }
    }

    private func shortcutButton(_ item: NativeShortcut) -> some View {
        let text = item.name.lowercased()
        let icon = text.contains("kahve") ? "cup.and.saucer" : text.contains("taksi") ? "car.side" :
            text.contains("yemek") ? "fork.knife" : text.contains("market") ? "cart" : "plus"
        return Button { onPrefill(item.prefill) } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon).font(.headline)
                Text(L10n.text(item.name)).font(KesedarTypography.body(.subheadline, weight: .bold))
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                Text(amount(item.prefill.cents)).font(mono(12))
            }.padding(12).frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
                .background(Color.primary.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(KesedarPress(scale: 0.98))
    }

    private func missingOption(_ message: String) -> some View {
        Text(L10n.interpolate("{0} Ayarlar → Widget ayarları.", [L10n.text(message)])).font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
    }

    private func budgetPanel(title: String, spending: Int64, budget: Int64?, label: String) -> some View {
        panel(title) {
            if let budget {
                WidgetDataRow(label, value: amount(budget))
                WidgetDataRow(L10n.text("Harcanan"), value: amount(spending))
                if spending > budget { WidgetDataRow(L10n.text("Bütçe aşımı"), value: amount(spending - budget)).foregroundStyle(orange) }
                else { WidgetDataRow(L10n.text("Kalan"), value: amount(budget - spending)) }
                if !hidden { WidgetProgress(value: Double(min(budget, spending)), total: Double(max(1, budget)), tint: orange) }
            } else { missingOption("Bütçe tutarını tanımla.") }
        }
    }

    private var cardGroups: [(key: String, card: String)] {
        creditSettings.trackedCardNames.map { ($0, $0) }
    }

    private var relevantCardGroups: [(key: String, card: String)] {
        cardGroups.filter { item in
            creditSettings.cards[item.key] != nil || allEntries.contains { $0.card == item.card }
        }
    }

    private var goalHistory: [GoalHistoryRow] {
        goals.flatMap { goal in
            allEntries.compactMap { entry in
                goal.amounts[entry.id].map { GoalHistoryRow(id: goal.id.uuidString + entry.id.uuidString,
                                                           title: goal.title, date: entry.date, value: $0) }
            }
        }.sorted { $0.date > $1.date }
    }

    private var categoryIncreases: [(key: UUID?, value: Int64)] {
        let cal = displayCalendar
        let day = previewMode ? 1 : periodDay
        let previous = FinancePeriod.move(selectedMonth, by: -1, day: day, calendar: cal)
        let prior = FinancePeriod.rows(allEntries, in: previous, day: day, calendar: cal).filter(\.isExpense)
        let totals = Dictionary(grouping: prior, by: \.categoryID).mapValues { $0.reduce(0) { $0 + $1.cents } }
        return categoryTotals.map { ($0.key, $0.value - (totals[$0.key] ?? 0)) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
    }

    private func upcomingCardDates(due: Bool) -> [(name: String, card: String, date: Date?)] {
        cardGroups.map { item in
            let terms = creditSettings.cards[item.key]
            let day = due ? terms?.dueDay : terms?.cutoffDay
            return (name: L10n.text(item.key), card: item.card, date: day.flatMap(nextDateValue))
        }.sorted { lhs, rhs in
            let a = lhs.date ?? .distantFuture
            let b = rhs.date ?? .distantFuture
            if a != b { return a < b }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private func cardDates(title: String, due: Bool, compact: Bool) -> some View {
        let dates = upcomingCardDates(due: due)
        let known = dates.filter { $0.date != nil }
        return panel(title) {
            if compact && known.isEmpty {
                Text("Henüz tarih eklenmedi.").font(KesedarTypography.body(.caption)).opacity(0.78)
            } else {
                ForEach(compact ? Array(known.prefix(2)) : dates, id: \.name) { item in
                    let format = Date.FormatStyle().day().month(compact ? .abbreviated : .wide)
                        .locale(L10n.formattingLocale(for: L10n.currentSelection))
                    let value = item.date?.formatted(format) ?? L10n.text("Gün tanımlanmadı") 
                    if compact {
                        ViewThatFits(in: .horizontal) {
                            HStack {
                                Text(L10n.text(item.name))
                                Spacer(minLength: 4)
                                Text(L10n.text(value)).opacity(0.78)
                            }.fixedSize(horizontal: true, vertical: false)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.text(item.name)).bold()
                                Text(L10n.text(value)).opacity(0.78)
                            }
                        }
                        .font(KesedarTypography.body(.caption2)).accessibilityElement(children: .combine)
                    } else {
                        WidgetDataRow(item.name, value: value)
                    }
                }
                if due && !compact {
                    Text("Son ödeme günleri gösterilir; ekstre borcu hesaplanmaz.").font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func nextDateValue(_ day: Int) -> Date? {
        let cal = Calendar.current
        let now = Date.now
        guard let start = cal.dateInterval(of: .month, for: now)?.start else { return nil }
        for offset in 0...1 {
            guard let month = cal.date(byAdding: .month, value: offset, to: start),
                  let count = cal.range(of: .day, in: .month, for: month)?.count,
                  let date = cal.date(byAdding: .day, value: min(day, count) - 1, to: month) else { continue }
            if date >= cal.startOfDay(for: now) {
                return date
            }
        }
        return nil
    }

    private func quick(_ title: String, kind: EntrySheet.EntryKind, icon: String, installments: Int = 1, paint: WidgetPaint? = nil) -> some View {
        Button {
            onQuick(kind, installments)
        } label: {
            ViewThatFits(in: .horizontal) {
                Label(L10n.text(title), systemImage: icon).fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: icon).accessibilityHidden(true)
                    Text(L10n.text(title)).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                }
            }.font(KesedarTypography.body(.subheadline, weight: .semibold)).padding(10)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .foregroundStyle(paint?.ink ?? (scheme == .dark ? .white : WidgetPaint.color(0x532B19)))
                .background((scheme == .dark ? Color.white.opacity(0.12) : (paint?.accent ?? orange).opacity(0.10)),
                            in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(KesedarPress(scale: 0.98))
    }

    private func metric(_ title: String, value: String, icon: String, tone: Color) -> some View {
        panel(title) {
            if dashboardMode {
                HStack(spacing: 8) {
                    Image(systemName: icon).foregroundStyle(tone).accessibilityHidden(true)
                    Text(L10n.text(value)).foregroundStyle(ink)
                }.font(KesedarNumberFont.font(.title3)).fixedSize(horizontal: false, vertical: true)
            } else {
                Label(L10n.text(value), systemImage: icon).font(KesedarNumberFont.font(.title3)).foregroundStyle(tone)
                    .lineLimit(2).minimumScaleFactor(0.75)
            }
        }
    }

    private func panel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if dashboardMode {
                Text(L10n.text(title)).font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
            } else {
                Text(L10n.text(title).uppercased(with: L10n.formattingLocale(for: L10n.currentSelection))).font(KesedarTypography.body(.caption2, weight: .bold))
                    .tracking(0.88).opacity(0.86).accessibilityAddTraits(.isHeader)
            }
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func historyPanel(_ title: String, points: [NativeHistoryPoint]) -> some View {
        panel(title) {
            let high = max(1, points.map(\.value).max() ?? 1)
            ForEach(points) { point in
                VStack(alignment: .leading, spacing: 5) {
                    WidgetDataRow(point.month.formatted(.dateTime.month(.wide).locale(L10n.formattingLocale(for: L10n.currentSelection))).capitalized,
                                   value: amount(point.value))
                    if !hidden && point.value > 0 {
                        WidgetProgress(value: Double(point.value), total: Double(high), tint: orange)
                            .kesedarGrow(.horizontal, enabled: !previewMode).accessibilityHidden(true)
                    }
                }
            }
        }
    }
}

private struct WidgetDraggableTile<Content: View>: View {
    let payload: WidgetDragPayload
    let title: String
    let ink: Color
    let paper: Color
    let onEdit: () -> Void
    let onDrop: (WidgetDragPayload) -> Bool
    @ViewBuilder let content: () -> Content
    @State private var targeted = false

    var body: some View {
        content().allowsHitTesting(false).accessibilityHidden(true)
            .overlay {
                Button(action: onEdit) {
                    RoundedRectangle(cornerRadius: 20)
                        .strokeBorder(targeted ? Color.accentColor : ink.opacity(0.32),
                                      style: StrokeStyle(lineWidth: targeted ? 3 : 1.5, dash: targeted ? [] : [5,4]))
                        .contentShape(RoundedRectangle(cornerRadius: 20))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "line.3.horizontal")
                                .font(KesedarTypography.body(.caption, weight: .bold)).foregroundStyle(ink)
                                .padding(6).background(paper, in: Circle()).padding(5)
                        }
                }.buttonStyle(KesedarPress(scale: 0.98))
                .accessibilityLabel(L10n.interpolate("{0} ayarlarını aç", [L10n.text(title)]))
                .accessibilityHint("Sürüklemek için basılı tut veya Sırala’yı kullan.")
                .draggable(payload) { content().frame(width: 150).clipShape(RoundedRectangle(cornerRadius: 20)) }
            }
            .dropDestination(for: WidgetDragPayload.self) { items, _ in
                guard items.count == 1, let item = items.first else { return false }
                return onDrop(item)
            } isTargeted: { targeted = $0 }
    }
}

private struct WidgetDropZone: View {
    let label: String?
    let ink: Color
    let action: (WidgetDragPayload) -> Bool
    @State private var targeted = false

    var body: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(targeted ? Color.accentColor.opacity(0.26) : ink.opacity(0.04))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(targeted ? Color.accentColor : ink.opacity(0.24),
                    style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [4, 4]))
            }
            .overlay {
                if let label {
                    Label(label, systemImage: "arrow.down")
                        .font(KesedarTypography.body(.caption2, weight: .semibold)).foregroundStyle(ink.opacity(0.80))
                        .lineLimit(2).multilineTextAlignment(.center).padding(4)
                }
            }
            .frame(minHeight: label == nil ? 24 : 51)
            .contentShape(Rectangle())
            .dropDestination(for: WidgetDragPayload.self) { items, _ in
                guard items.count == 1, let item = items.first else { return false }
                return action(item)
            } isTargeted: { targeted = $0 }
            .accessibilityHidden(true)
    }
}

private struct GoalHistoryRow: Identifiable {
    let id: String
    let title: String
    let date: Date
    let value: Int64
}

private struct NativeHistoryPoint: Identifiable {
    let month: Date
    let value: Int64
    var id: Date { month }
}

struct OverviewLayoutEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    @State var layout: [OverviewWidget]
    @State var sizes: [OverviewWidget: OverviewSize]
    @State var columns: [OverviewWidget: OverviewColumn]
    @State private var failed = false
    @State var drawer: Bool = false
    let preview: (OverviewWidget, OverviewSize) -> AnyView
    var save: ([OverviewWidget], [OverviewWidget: OverviewSize], [OverviewWidget: OverviewColumn]) throws -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("Widget ekle", systemImage: "plus") { drawer = true }
                        .accessibilityIdentifier("open-widget-drawer")
                }
                Section("Özet’te gösterilenler") {
                    ForEach(layout) { widget in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.text(widget.reference.title)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            let controls = typeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                                : AnyLayout(HStackLayout(spacing: 14))
                            controls {
                            if widget.supportedSizes.count > 1 {
                                Picker("Boyut", selection: Binding(
                                    get: { OverviewGrid.size(widget, sizes: sizes) },
                                    set: {
                                        sizes[widget] = $0
                                        if $0 != .small { columns.removeValue(forKey: widget) }
                                    }
                                )) {
                                    ForEach(widget.supportedSizes) { size in
                                        Text(L10n.text(size.label)).tag(size)
                                    }
                                }.pickerStyle(.menu).font(KesedarTypography.body(.caption))
                            }
                            if OverviewGrid.size(widget, sizes: sizes) == .small {
                                Picker("Sütun", selection: Binding(
                                    get: { columns[widget] ?? .automatic },
                                    set: { columns[widget] = $0 }
                                )) {
                                    ForEach(OverviewColumn.allCases) { Text(L10n.text($0.rawValue)).tag($0) }
                                }.pickerStyle(.menu).font(KesedarTypography.body(.caption))
                            }
                            }
                        }.padding(.vertical, 4)
                    }
                    .onDelete { offsets in
                        for index in offsets { sizes.removeValue(forKey: layout[index]); columns.removeValue(forKey: layout[index]) }
                        layout.remove(atOffsets: offsets)
                    }
                    .onMove { layout.move(fromOffsets: $0, toOffset: $1) }
                }
            }
            .tint(MobileSkin(dark: scheme == .dark).accent)
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Widget düzeni")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Bitti") {
                        do { try save(layout, sizes, columns); dismiss() }
                        catch { failed = true }
                    }
                }
            }
            .alert("Widget düzeni kaydedilemedi", isPresented: $failed) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text("Bu düzen açık kalır ve önceki düzenin korunur. Tekrar Bitti’ye basabilirsin.")
            }
        }
        .sheet(isPresented: $drawer) {
            NativeWidgetDrawer(current: layout, preview: preview, onAdd: { widget, size in
                guard !layout.contains(widget) else { return }
                layout.append(widget)
                sizes[widget] = size
                drawer = false
            }, onPreset: { pairs in
                layout = pairs.map(\.0)
                sizes = Dictionary(uniqueKeysWithValues: pairs)
                columns = [:]
                drawer = false
            })
            .presentationDetents([.fraction(0.86), .large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(20)
        }
    }
}
