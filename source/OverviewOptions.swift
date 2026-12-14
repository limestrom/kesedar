import Foundation
import SwiftUI

struct OverviewOptions: Codable {
    var favoriteCard: String?
    var favoriteCategory: UUID?
    var selectedGoal: UUID?
    var emergencyGoal: UUID?
    var favoriteBank: UUID?
    var monthlyBudget: Int64?
    var categoryBudget: Int64?
    var foreignBudgets: [String: NativeAssignedBudget]?
    // A missing key is legacy; a present object with no ID is an explicit “no category”.
    struct BudgetCategory: Codable { let id: UUID? }
    var budgetCategories: [String: BudgetCategory]?

    func budgetCategory(for code: String) -> UUID? {
        if let selection = budgetCategories?[code] { return selection.id }
        return budget(for: code).category == nil ? nil : favoriteCategory
    }

    mutating func setBudgetCategory(_ id: UUID?, for code: String) {
        var selections = budgetCategories ?? [:]
        selections[code] = BudgetCategory(id: id)
        budgetCategories = selections
    }

    mutating func setFavoriteCategory(_ id: UUID?) {
        guard id != favoriteCategory else { return }
        for (code, budget) in configuredBudgets where budget.category != nil && budgetCategories?[code] == nil {
            setBudgetCategory(favoriteCategory, for: code)
        }
        favoriteCategory = id
    }

    mutating func remapCategory(_ id: UUID, to replacement: UUID?) {
        if favoriteCategory == id { favoriteCategory = replacement }
        if let selections = budgetCategories {
            for (code, item) in selections where item.id == id {
                setBudgetCategory(replacement, for: code)
            }
        }
    }

    func budget(for code: String) -> NativeAssignedBudget {
        code == NativeCurrency.primary ? NativeAssignedBudget(monthly: monthlyBudget, category: categoryBudget)
            : foreignBudgets?[code] ?? NativeAssignedBudget()
    }

    var configuredBudgets: [String: NativeAssignedBudget] {
        var found = foreignBudgets ?? [:]
        let legacy = budget(for: NativeCurrency.primary)
        if !legacy.empty { found[NativeCurrency.primary] = legacy }
        return found
    }

    mutating func setBudget(_ updated: NativeAssignedBudget, for code: String) {
        if updated.category != nil && budget(for: code).category == nil && budgetCategories?[code] == nil {
            setBudgetCategory(nil, for: code)
        }
        if code == NativeCurrency.primary {
            monthlyBudget = updated.monthly
            categoryBudget = updated.category
        } else {
            var rows = foreignBudgets ?? [:]
            rows[code] = updated.empty ? nil : updated
            foreignBudgets = rows.isEmpty ? nil : rows
        }
    }

    func validate() throws {
        guard (favoriteCard.map(NativeCreditSettings.validCardName) ?? true),
              (monthlyBudget.map { (1...99_999_999_999).contains($0) } ?? true),
              (categoryBudget.map { (1...99_999_999_999).contains($0) } ?? true),
              (budgetCategories ?? [:]).keys.allSatisfy(NativeCurrency.supported.contains),
              (foreignBudgets ?? [:]).allSatisfy({ NativeCurrency.supported.contains($0.key)
                  && $0.key != NativeCurrency.primary && $0.value.isValid })
        else { throw CocoaError(.fileReadCorruptFile) }
    }
}

struct NativeOverviewSettings: View {
    let categories: [LedgerCategory]
    let goals: [NativeGoal]
    let banks: [NativeBankAccount]
    let budgetOnly: Bool
    let favoritesOnly: Bool
    let availableCards: [String]
    let budgetSpending: [String: Int64]
    let hideBudgetMetrics: Bool
    let save: (OverviewOptions) throws -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }
    @State private var options: OverviewOptions
    @State private var monthly: String
    @State private var category: String
    @State private var notice = ""
    @State private var currency: String
    @State private var drafts: [String: [String]] = [:]

    init(options: OverviewOptions, categories: [LedgerCategory], goals: [NativeGoal], banks: [NativeBankAccount], budgetOnly: Bool = false, favoritesOnly: Bool = false, availableCards: [String] = NativeCreditSettings.legacyNames,
         budgetSpending: [String: Int64] = [:], hideBudgetMetrics: Bool = false,
         save: @escaping (OverviewOptions) throws -> Void) {
        self.categories = categories
        self.goals = goals
        self.banks = banks
        self.budgetOnly = budgetOnly
        self.favoritesOnly = favoritesOnly
        self.availableCards = availableCards
        self.budgetSpending = budgetSpending
        self.hideBudgetMetrics = hideBudgetMetrics
        self.save = save
        _options = State(initialValue: options)
        let selected = budgetOnly ? NativeCurrency.preferred : NativeCurrency.primary
        let budget = options.budget(for: selected)
        _currency = State(initialValue: selected)
        _monthly = State(initialValue: budget.monthly.map { NativeCurrency.input($0, selected, localized: true) } ?? "")
        _category = State(initialValue: budget.category.map { NativeCurrency.input($0, selected, localized: true) } ?? "")
    }

    var body: some View {
        Group {
            if budgetOnly { budgetPage }
            else { overviewForm }
        }
        .navigationTitle(Text(L10n.text(budgetOnly ? "Bütçe belirle" : favoritesOnly ? "Favoriler" : "Widget ayarları")))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }

    private var overviewForm: some View {
        Form {
            if !budgetOnly {
            Section("Favoriler") {
                Picker("Favori kart", selection: $options.favoriteCard) {
                    Text("Seçim yok").tag(nil as String?)
                    ForEach(availableCards, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
                }
                categoryPicker("Favori kategori", selection: Binding(get: { options.favoriteCategory }, set: { options.setFavoriteCategory($0) }))
                Picker("Favori banka hesabı", selection: $options.favoriteBank) {
                    Text("Seçim yok").tag(nil as UUID?)
                    ForEach(banks) { Text($0.name).tag(Optional($0.id)) }
                }
                Picker("Acil durum fonu", selection: $options.emergencyGoal) {
                    Text("Seçim yok").tag(nil as UUID?)
                    ForEach(goals) { Text($0.title).tag(Optional($0.id)) }
                }
                Picker("Tek birikim hedefi", selection: $options.selectedGoal) {
                    Text("Seçim yok").tag(nil as UUID?)
                    ForEach(goals) { Text($0.title).tag(Optional($0.id)) }
                }
            }
            }
            if !favoritesOnly {
            Section("Bütçeler") {
                if budgetOnly {
                    NativeCurrencyField(title: "Para birimi", value: Binding(get: { currency }, set: selectCurrency),
                                        identifier: "native-budget-currency")
                }
                categoryPicker("Gösterilecek kategori", selection: Binding(get: { options.budgetCategory(for: currency) },
                                                  set: { options.setBudgetCategory($0, for: currency) }))
                    .accessibilityValue(Text(categories.first { $0.id == options.budgetCategory(for: currency) }?.name ?? L10n.text("Seçim yok")))
                    .accessibilityIdentifier("native-budget-category-picker")
                MobileField(title: L10n.interpolate("Aylık bütçe ({0})", [currency])) {
                    TextField("Örn. 30000", text: $monthly).keyboardType(.decimalPad)
                        .accessibilityIdentifier("native-budget-monthly")
                }
                MobileField(title: "\(L10n.text("Kategori bütçesi")) (\(currency))") {
                    TextField("Örn. 1800", text: $category).keyboardType(.decimalPad)
                        .accessibilityIdentifier("native-budget-category")
                }
                Text("Bütçeyi kaldırmak için alanı boş bırak.").font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
            }
            }
            Button("Kaydet", action: store)
            if !notice.isEmpty { Text(L10n.text(notice)).foregroundStyle(.secondary) }
        }
    }

    private var budgetPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                budgetPreview
                VStack(alignment: .leading, spacing: 10) {
                    budgetHeading("Aylık bütçe", icon: "calendar")
                    NativeCurrencyField(title: "Para birimi", value: Binding(get: { currency }, set: selectCurrency),
                                        identifier: "native-budget-currency")
                        .frame(minHeight: 44)
                    budgetInput("Aylık harcama limiti", hint: "Örn. 30000", text: $monthly, id: "native-budget-monthly")
                    budgetNote("Bu limit her dönem yeniden geçerli olur.")
                }
                .modifier(KesedarReferencePanel(skin: skin))
                VStack(alignment: .leading, spacing: 10) {
                    budgetHeading("Kategori bütçesi", icon: "tag")
                    LabeledContent {
                        categoryPicker("Kategori", selection: Binding(get: { options.budgetCategory(for: currency) },
                            set: { options.setBudgetCategory($0, for: currency) }))
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .accessibilityLabel(L10n.text("Kategori"))
                            .accessibilityValue(Text(categories.first { $0.id == options.budgetCategory(for: currency) }?.name ?? L10n.text("Seçim yok")))
                            .accessibilityIdentifier("native-budget-category-picker")
                    } label: { Text(L10n.text("Kategori")) }
                    .frame(minHeight: 44)
                    budgetInput("Kategori harcama limiti", hint: "Örn. 1800", text: $category, id: "native-budget-category")
                    budgetNote("İsteğe bağlıdır; aylık bütçeyi değiştirmez.")
                }
                .modifier(KesedarReferencePanel(skin: skin))
                budgetNote("Bütçeyi kaldırmak için alanı boş bırak.")
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .scrollDismissesKeyboard(.interactively)
        .foregroundStyle(skin.ink).tint(skin.accent)
        .background(skin.canvas.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                if !notice.isEmpty {
                    budgetNote(notice).accessibilityIdentifier("native-budget-notice")
                }
                Button(action: store) {
                    Text(L10n.text("Kaydet")).frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(MobileGlassButton(skin: skin, prominent: true))
                .accessibilityIdentifier("native-budget-save")
            }
            .padding(.horizontal, 18).padding(.vertical, 8)
            .background(.regularMaterial)
        }
    }

    private var budgetPreview: some View {
        let planned = NativeCurrency.parsed(monthly, currency)
        let spent = budgetSpending[currency, default: 0]
        let columns = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                                                    : AnyLayout(HStackLayout(alignment: .top, spacing: 18))
        return VStack(alignment: .leading, spacing: 10) {
            budgetHeading("Bu dönem", icon: "wallet.bifold")
            if let planned {
                Text(verbatim: NativeCurrency.display(planned, currency, hidden: hideBudgetMetrics))
                    .font(KesedarHeading.font(.largeTitle))
                    .accessibilityIdentifier("native-budget-preview-amount")
            } else {
                Text(L10n.text(KesedarInput.clean(monthly).isEmpty ? "Henüz aylık bütçe belirlenmedi." : "Tutarı kontrol et."))
                    .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            }
            columns {
                budgetMetric("Bu dönem harcama", value: spent)
                if let planned { budgetMetric(planned >= spent ? "Kalan bütçe" : "Bütçe aşıldı", value: abs(planned - spent)) }
            }
            if let planned, !hideBudgetMetrics {
                ProgressView(value: min(1, Double(spent) / Double(planned)))
                    .tint(spent > planned ? .orange : skin.accent)
                    .accessibilityLabel(L10n.text("Bütçe kullanımı"))
            }
        }
        .modifier(KesedarReferencePanel(skin: skin, padding: 18))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-budget-preview")
    }

    private func budgetMetric(_ label: String, value: Int64) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(L10n.text(label)).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            Text(verbatim: NativeCurrency.display(value, currency, hidden: hideBudgetMetrics))
                .font(KesedarNumberFont.font(weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func budgetHeading(_ title: String, icon: String) -> some View {
        Label {
            Text(L10n.text(title)).font(KesedarHeading.font(.title3)).accessibilityAddTraits(.isHeader)
        } icon: {
            Image(systemName: icon).foregroundStyle(skin.accent).accessibilityHidden(true)
        }
    }

    private func budgetInput(_ label: String, hint: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.text(label)).font(KesedarTypography.body(.caption, weight: .semibold))
                .foregroundStyle(skin.soft).accessibilityHidden(true)
            TextField(L10n.text(hint), text: text)
                .font(KesedarNumberFont.font(weight: .semibold))
                .keyboardType(.decimalPad)
                .frame(minHeight: 32)
                .accessibilityLabel(L10n.text(label))
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(skin.fill, in: RoundedRectangle(cornerRadius: 13))
    }

    private func budgetNote(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarTypography.body(.footnote))
            .foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
    }

    private func categoryPicker(_ title: LocalizedStringKey, selection: Binding<UUID?>) -> some View {
        Picker(title, selection: selection) {
            Text("Seçim yok").tag(nil as UUID?)
            ForEach(categories) { Text($0.name).tag(Optional($0.id)) }
        }
    }

    private func selectCurrency(_ selected: String) {
        guard selected != currency else { return }
        drafts[currency] = [monthly, category]
        currency = selected
        let known = options.budget(for: selected)
        monthly = drafts[selected]?.first ?? known.monthly.map { NativeCurrency.input($0, selected, localized: true) } ?? ""
        category = drafts[selected]?.last ?? known.category.map { NativeCurrency.input($0, selected, localized: true) } ?? ""
        notice = ""
    }

    private func parse(_ raw: String, currency: String) throws -> Int64? {
        if KesedarInput.clean(raw).isEmpty { return nil }
        guard let cents = NativeCurrency.parsed(raw, currency) else { throw CocoaError(.formatting) }
        return cents
    }

    private func store() {
        var next = options
        do {
            var values = drafts
            if !favoritesOnly { values[currency] = [monthly, category] }
            for code in values.keys.sorted() {
                guard let raw = values[code], let month = raw.first, let group = raw.last else { continue }
                do {
                    next.setBudget(.init(monthly: try parse(month, currency: code),
                                         category: try parse(group, currency: code)), for: code)
                } catch {
                    if code != currency { selectCurrency(code) }
                    throw error
                }
            }
        } catch { notice = "Bütçe alanına geçerli, sıfırdan büyük bir tutar gir."; return }
        do {
            try next.validate()
            try save(next)
            options = next
            drafts = [:]
            notice = budgetOnly ? "Bütçe kaydedildi." : "Widget ayarları kaydedildi."
        } catch { notice = budgetOnly ? "Bütçe kaydedilemedi." : "Widget ayarları kaydedilemedi." }
    }
}

/// Budget progress is calculated per currency and never from a converted total.
struct NativeAssignedBudget: Equatable, Codable {
    var monthly: Int64?
    var category: Int64?
    var empty: Bool { monthly == nil && category == nil }
    var isValid: Bool {
        !empty && [monthly, category].allSatisfy { $0.map { (1...99_999_999_999).contains($0) } ?? true }
    }
}

struct NativeBudgetProgress: Identifiable {
    let currency: String
    let cap: Int64
    let used: Int64
    let categoryID: UUID?
    var category: Bool { categoryID != nil }
    var remaining: Int64 { cap - used }
    var id: String { currency + (category ? "-category" : "-month") }

    static func rows(options: OverviewOptions, monthRows: [Entry]) -> [Self] {
        let expenses = monthRows.filter(\.isExpense)
        let byCurrency = Dictionary(grouping: expenses, by: \.currency)
        return options.configuredBudgets.keys.sorted { lhs, rhs in
            lhs == "TRY" ? rhs != "TRY" : (rhs != "TRY" && lhs < rhs)
        }.flatMap { (code: String) -> [Self] in
            let budget = options.budget(for: code)
            let rows = byCurrency[code] ?? []
            var result: [Self] = []
            if let limit = budget.monthly {
                result.append(.init(currency: code, cap: limit, used: rows.reduce(0) { $0 + $1.cents }, categoryID: nil))
            }
            if let limit = budget.category, let id = options.budgetCategory(for: code) {
                let spent = rows.reduce(Int64.zero) { $0 + ($1.categoryID == id ? $1.cents : 0) }
                result.append(.init(currency: code, cap: limit, used: spent, categoryID: id))
            }
            return result
        }
    }
}

struct NativeMultiBudgetSection: View {
    let rows: [NativeBudgetProgress]
    let categoryNames: [UUID: String]
    let hidden: Bool
    let skin: MobileSkin
    var body: some View {
        KesedarDashboardSection(skin: skin) {
            Label("Para birimine göre bütçeler", systemImage: "wallet.bifold")
                .font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
            ForEach(rows) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Divider().overlay(skin.line)
                    HStack {
                        Text(row.categoryID.map { categoryNames[$0] ?? L10n.text("Kategori bütçesi") } ?? L10n.text("Aylık bütçe"))
                        Spacer()
                        Text(row.currency).font(KesedarTypography.body(.subheadline, weight: .semibold))
                    }
                    WidgetDataRow(L10n.text("Harcanan"), value: NativeCurrency.display(row.used, row.currency, hidden: hidden))
                    WidgetDataRow(L10n.text("Bütçe"), value: NativeCurrency.display(row.cap, row.currency, hidden: hidden))
                    WidgetDataRow(L10n.text(hidden || row.remaining >= 0 ? "Kalan bütçe" : "Bütçe aşımı"),
                                  value: NativeCurrency.display(row.remaining.magnitudeAsInt64, row.currency, hidden: hidden)).fontWeight(.semibold)
                    if !hidden {
                        ProgressView(value: min(1, Double(row.used) / Double(row.cap)))
                            .tint(row.remaining < 0 ? .red : skin.accent)
                            .accessibilityLabel("Bütçe kullanımı")
                    }
                }.font(KesedarTypography.body(.subheadline))
            }
        }
    }
}

private extension Int64 {
    // All budget math is bounded by snapshot validation.
    var magnitudeAsInt64: Int64 { Int64(magnitude) }
}
