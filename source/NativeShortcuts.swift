import Foundation
import CryptoKit
import SwiftUI

struct NativeEntryPrefill: Codable, Equatable {
    var title: String
    var cents: Int64
    var kind: String = "Gider"
    var count = 1
    var currencyCode: String?
    var currency: String { currencyCode ?? NativeCurrency.primary }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && title.utf8.count <= 512 &&
        NativeCurrency.supported.contains(currency) && (1...99_999_999_999).contains(cents) && ["Gider", "Gelir", "Yatırım"].contains(kind) &&
        (1...36).contains(count) && (kind == "Gider" || count == 1)
    }

    static func cents(_ value: String) -> Int64? { KesedarInput.cents(value) }

    static func parse(_ raw: String, defaultCurrency: String = NativeCurrency.preferred) -> Self? {
        guard raw.utf8.count <= 1_024 else { return nil }
        let text = KesedarInput.clean(raw)
        var parts = text.split(whereSeparator: { $0.isWhitespace && $0 != "\u{00a0}" && $0 != "\u{202f}" && $0 != "\u{2009}" }).map(String.init)
        func code(_ token: String) -> String? {
            let aliases = ["TL": "TRY", "₺": "TRY", "€": "EUR", "£": "GBP"]
            return aliases[token.uppercased()] ?? (NativeCurrency.supported.contains(token.uppercased()) ? token.uppercased() : nil)
        }
        var declared: String?
        if let last = parts.last, let match = code(last) {
            declared = match
            parts.removeLast()
        }
        guard parts.count >= 2, var amount = parts.popLast() else { return nil }
        // Codes are recognized at the amount boundary only. Ambiguous symbols
        // such as $ or ¥ must be written as a specific code (USD, CAD, JPY…).
        for size in [3, 2, 1] where amount.count > size {
            if let match = code(String(amount.suffix(size))) {
                guard declared == nil else { return nil }
                declared = match
                amount.removeLast(size)
                break
            }
            if let match = code(String(amount.prefix(size))) {
                guard declared == nil else { return nil }
                declared = match
                amount.removeFirst(size)
                break
            }
        }
        if let prior = parts.last, let match = code(prior), parts.count > 1 {
            guard declared == nil else { return nil }
            declared = match
            parts.removeLast()
        }
        if let last = parts.last, ["$", "¥", "￥"].contains(last) { return nil }
        let currency = declared ?? defaultCurrency
        guard let value = NativeCurrency.parsed(amount, currency) else { return nil }
        let candidate = Self(title: parts.joined(separator: " "), cents: value, currencyCode: currency == NativeCurrency.primary ? nil : currency)
        return candidate.isValid ? candidate : nil
    }
}

struct NativeShortcut: Codable, Identifiable {
    var id = UUID()
    var name: String
    var prefill: NativeEntryPrefill
    var homeExpense: NativeHomeExpenseConfig? = nil
    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && name.utf8.count <= 256 && prefill.isValid &&
        (homeExpense == nil || (prefill.kind == "Gider" && prefill.count == 1))
    }
}

struct ShortcutSettings: View {
    let shortcuts: [NativeShortcut]
    let categories: [LedgerCategory]
    let accounts: [NativeBankAccount]
    let hidden: Bool
    @Binding var homeDraft: NativeShortcut?
    var save: ([NativeShortcut]) throws -> Void
    @State private var editing: NativeShortcut?
    @State private var adding = false
    @State private var failure = false

    var body: some View {
        let home = shortcuts.filter { $0.homeExpense != nil }
        let form = shortcuts.filter { $0.homeExpense == nil }
        List {
            Section {
                ForEach(home) { item in
                    Button { homeDraft = item } label: {
                        LabeledContent {
                            Text(NativeCurrency.display(item.prefill.cents, item.prefill.currency, hidden: hidden))
                        } label: {
                            Label(item.name, systemImage: item.homeExpense?.symbol(name: item.name, categories: categories) ?? "tag.fill")
                        }
                    }
                }.onDelete { remove(home, at: $0) }
                Button("Harcama kısayolu ekle", systemImage: "plus") {
                    let preferred = NativeCurrency.preferred
                    homeDraft = NativeShortcut(name: "", prefill: .init(title: "", cents: 0,
                        currencyCode: preferred == NativeCurrency.primary ? nil : preferred), homeExpense: .init())
                }.disabled(shortcuts.count >= 20).accessibilityIdentifier("home-quick-add")
            } header: {
                Text("Ana Sayfa")
            } footer: {
                Text("Ana Sayfa’da bir kısayola dokununca harcama doğrudan kaydedilir.")
            }
            Section {
                ForEach(form) { item in
                    Button { editing = item } label: { LabeledContent(item.name, value: L10n.text(item.prefill.kind)) }
                }.onDelete { remove(form, at: $0) }
                Button("Form kısayolu ekle", systemImage: "plus") { adding = true }.disabled(shortcuts.count >= 20)
            } header: {
                Text("İşlem formu")
            } footer: {
                Text("Form kısayolları bir işlem taslağı doldurur; otomatik kayıt yapmaz.")
            }
        }.navigationTitle("İşlem kısayolları").navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .sheet(item: $homeDraft) { item in
                NativeHomeExpenseEditor(original: item, categories: categories, accounts: accounts, save: put)
            }
            .sheet(isPresented: $adding) { ShortcutEditor(shortcut: nil, save: put) }
            .sheet(item: $editing) { item in ShortcutEditor(shortcut: item, save: put) }
            .alert("Kısayol güncellenemedi", isPresented: $failure) { Button("Tamam", role: .cancel) {} }
    }

    private func remove(_ displayed: [NativeShortcut], at offsets: IndexSet) {
        let deleted = Set(offsets.map { displayed[$0].id })
        do { try save(shortcuts.filter { !deleted.contains($0.id) }) } catch { failure = true }
    }

    private func put(_ item: NativeShortcut) throws {
        var next = shortcuts
        if let i = next.firstIndex(where: { $0.id == item.id }) { next[i] = item }
        else { next.append(item) }
        try save(next)
    }
}

private struct ShortcutEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: NativeShortcut?
    let save: (NativeShortcut) throws -> Void
    @State private var name: String
    @State private var title: String
    @State private var amount: String
    @State private var kind: String
    @State private var count: Int
    @State private var failure = false

    init(shortcut: NativeShortcut?, save: @escaping (NativeShortcut) throws -> Void) {
        original = shortcut; self.save = save
        _name = State(initialValue: shortcut?.name ?? "")
        _title = State(initialValue: shortcut?.prefill.title ?? "")
        _amount = State(initialValue: shortcut.map { NSDecimalNumber(decimal: Decimal($0.prefill.cents) / 100).stringValue } ?? "")
        _kind = State(initialValue: shortcut?.prefill.kind ?? "Gider")
        _count = State(initialValue: shortcut?.prefill.count ?? 1)
    }

    private var candidate: NativeShortcut? {
        guard let cents = NativeEntryPrefill.cents(amount) else { return nil }
        let item = NativeShortcut(id: original?.id ?? UUID(), name: name,
                                  prefill: .init(title: title, cents: cents, kind: kind, count: kind == "Gider" ? count : 1))
        return item.isValid ? item : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Kısayol adı", text: $name)
                TextField("İşlem açıklaması", text: $title)
                TextField("Tutar (TL)", text: $amount).keyboardType(.decimalPad)
                Picker("İşlem türü", selection: $kind) {
                    ForEach(["Gider", "Gelir", "Yatırım"], id: \.self) { Text(L10n.text($0)) }
                }
                if kind == "Gider" { Stepper("Taksit: \(count)", value: $count, in: 1...36) }
                Text("Kısayol işlem formunu doldurur. Onaylamadan kayıt yapılmaz.").font(KesedarTypography.body(.caption))
            }.navigationTitle("İşlem kısayolu").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") {
                            guard let candidate else { return }
                            do { try save(candidate); dismiss() } catch { failure = true }
                        }.disabled(candidate == nil)
                    }
                }.alert("Kısayol kaydedilemedi", isPresented: $failure) { Button("Tamam", role: .cancel) {} }
        }
    }
}

/// Existing nil entries are always TRY. Amount storage is integer minor units
/// in this currency, never the result of an implicit conversion.
enum NativeCurrency {
    static let primary = "TRY"
    static let preferenceKey = "kesedar.default-currency.v1"
    static var preferred: String {
        let code = UserDefaults.standard.string(forKey: preferenceKey) ?? primary
        return supported.contains(code) ? code : primary
    }
    static let codes = ["TRY", "USD", "EUR", "GBP", "CHF", "JPY", "CAD", "AUD", "CNY", "AED", "SAR",
        "AFN", "ALL", "AMD", "ARS", "AZN", "BAM", "BDT", "BHD", "BGN", "BRL", "BYN", "CLP", "COP",
        "CZK", "DKK", "DZD", "EGP", "ETB", "GEL", "HKD", "HUF", "IDR", "ILS", "INR", "IQD", "ISK",
        "JOD", "KES", "KRW", "KWD", "KZT", "LBP", "LKR", "MAD", "MDL", "MKD", "MXN", "MYR",
        "NGN", "NOK", "NZD", "OMR", "PEN", "PHP", "PKR", "PLN", "QAR", "RON", "RSD", "RUB",
        "SEK", "SGD", "THB", "TND", "TWD", "UAH", "UGX", "UZS", "VND", "XAF", "XOF", "ZAR"]
    static let supported = Set(codes)
    static func digits(_ code: String) -> Int {
        switch code {
        case "CLP", "ISK", "JPY", "KRW", "UGX", "VND", "XAF", "XOF": 0
        case "BHD", "IQD", "JOD", "KWD", "OMR", "TND": 3
        default: 2
        }
    }
    static func scale(_ code: String) -> Int64 {
        switch digits(code) { case 0: 1; case 3: 1000; default: 100 }
    }
    static func input(_ minor: Int64, _ code: String, localized: Bool = false) -> String {
        let plain = NSDecimalNumber(decimal: Decimal(minor) / Decimal(scale(code))).stringValue
        guard localized, digits(code) == 3 else { return plain }
        let locale = L10n.formattingLocale(for: L10n.currentSelection)
        return plain.replacingOccurrences(of: ".", with: locale.decimalSeparator ?? ".")
    }
    static func parsed(_ text: String, _ code: String, grouping: Bool = true, signed: Bool = false) -> Int64? {
        guard supported.contains(code) else { return nil }
        return KesedarInput.cents(text, signed ? .signed : .positive, groupingAllowed: grouping, fractionDigits: digits(code), allowsLiraLabels: code == primary)
    }
    static func display(_ minor: Int64, _ code: String, hidden: Bool = false) -> String {
        if code == primary {
            return hidden ? "₺••••" : KesedarNumberFont.money(minor, locale: L10n.formattingLocale(for: L10n.currentSelection))
        }
        guard !hidden else { return "•••• " + code }
        if let styled = KesedarMoneyPresentation.current.amount(minor, code: code, scale: scale(code), digits: digits(code),
                                                                 locale: L10n.formattingLocale(for: L10n.currentSelection)) { return styled }
        let amount = Decimal(minor) / Decimal(scale(code))
        let rendered = amount.formatted(.number.precision(.fractionLength(digits(code))).locale(L10n.formattingLocale(for: L10n.currentSelection)))
        return rendered + "\u{00a0}" + code
    }
    static func title(_ code: String, locale: Locale) -> String {
        guard let translated = locale.localizedString(forCurrencyCode: code), translated != code else { return code }
        return code + " · " + translated
    }

    struct Totals: Identifiable {
        let id: String
        var income: Int64 = 0
        var spending: Int64 = 0
        var investing: Int64 = 0
        var net: Int64 { income - spending - investing }
    }
    static func totals(_ rows: [Entry]) -> [Totals] {
        var byCode: [String: Totals] = [:]
        for row in rows where !row.isCardPayment {
            let code = row.currency
            var values = byCode[code] ?? Totals(id: code)
            if row.income { values.income += row.cents }
            else if row.isInvestment { values.investing += row.cents }
            else { values.spending += row.cents }
            byCode[code] = values
        }
        return byCode.values.sorted { $0.id == primary && $1.id != primary || ($0.id != primary && $1.id != primary && $0.id < $1.id) }
    }
}

struct CurrencyTotalsSection: View {
    let totals: [NativeCurrency.Totals]
    let hidden: Bool
    let skin: MobileSkin

    var body: some View {
        KesedarDashboardSection(skin: skin) {
            Text("Para birimine göre toplamlar").font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
            Text("Para birimleri birbirine çevrilmez.")
                .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            ForEach(totals) { row in
                VStack(alignment: .leading, spacing: 6) {
                    Divider().overlay(skin.line)
                    Text(row.id).font(KesedarTypography.body(.subheadline, weight: .semibold))
                    WidgetDataRow(L10n.text("Harcama"), value: NativeCurrency.display(row.spending, row.id, hidden: hidden))
                    WidgetDataRow(L10n.text("Gelir"), value: NativeCurrency.display(row.income, row.id, hidden: hidden))
                    if row.investing != 0 {
                        WidgetDataRow(L10n.text("Yatırım"), value: NativeCurrency.display(row.investing, row.id, hidden: hidden))
                    }
                    WidgetDataRow(L10n.text("Net kalan"), value: NativeCurrency.display(row.net, row.id, hidden: hidden))
                        .fontWeight(.semibold)
                }.font(KesedarTypography.body(.subheadline)).accessibilityIdentifier("currency-total-" + row.id)
            }
        }.accessibilityIdentifier("native-currency-totals")
    }
}

/// A compact reusable currency selector; code and localized name are searchable.
struct NativeCurrencyField: View {
    let title: String
    @Binding var value: String
    var identifier: String
    @State private var choosing = false
    @State private var query = ""

    var body: some View {
        Button {
            query = ""
            choosing = true
        } label: {
            LabeledContent(L10n.text(title), value: value)
        }
        .accessibilityIdentifier(identifier)
        .sheet(isPresented: $choosing) {
            NavigationStack {
                let locale = L10n.formattingLocale(for: L10n.currentSelection)
                List(NativeCurrency.codes.filter { query.isEmpty || NativeCurrency.title($0, locale: locale).localizedStandardContains(query) }, id: \.self) { code in
                    Button {
                        value = code
                        choosing = false
                    } label: {
                        HStack {
                            Text(NativeCurrency.title(code, locale: locale))
                            Spacer()
                            if value == code { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                    }
                    .accessibilityIdentifier("currency-choice-" + code)
                }
                .searchable(text: $query, prompt: Text("Para birimi ara"))
                .navigationTitle("Para birimi")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Kapat") { choosing = false } }
                }
            }
        }
    }
}

struct NativeHomeExpenseConfig: Codable, Equatable {
    enum Icon: String, Codable, CaseIterable, Identifiable {
        case automatic, coffee, shopping, food, transport, other
        var id: String { rawValue }
        var title: String {
            switch self {
            case .automatic: "Otomatik"
            case .coffee: "Kahve"
            case .shopping: "Alışveriş"
            case .food: "Yemek"
            case .transport: "Ulaşım"
            case .other: "Harcama"
            }
        }
        var symbol: String {
            switch self {
            case .automatic: "sparkles"
            case .coffee: "cup.and.saucer.fill"
            case .shopping: "cart.fill"
            case .food: "fork.knife"
            case .transport: "tram.fill"
            case .other: "tag.fill"
            }
        }
    }
    var icon: Icon = .automatic
    var categoryID: UUID?
    var accountID: UUID?

    func symbol(name: String, categories: [LedgerCategory]) -> String {
        if icon != .automatic { return icon.symbol }
        let named = LedgerCategory(name: name).transactionSymbol
        if named == Icon.coffee.symbol { return named }
        return categories.first(where: { $0.id == categoryID })?.transactionSymbol ?? named
    }

    func entry(for item: NativeShortcut, categories: [LedgerCategory], accounts: [NativeBankAccount],
               now: Date) throws -> Entry {
        guard item.isValid, item.homeExpense == self else { throw BackupError.format }
        if let accountID, !accounts.contains(where: {
            $0.id == accountID && !$0.isArchived && $0.currency == item.prefill.currency
                && Calendar.current.startOfDay(for: $0.openingDate) <= now
        }) { throw BackupError.format }
        return Entry(title: item.prefill.title, cents: item.prefill.cents, date: now, income: false,
                     categoryID: categoryID.flatMap { id in categories.contains { $0.id == id } ? id : nil },
                     cashAccountID: accountID, currencyCode: item.prefill.currencyCode)
    }
}

struct NativeHomeExpenseSuggestion: Identifiable {
    let id: String
    let shortcut: NativeShortcut
    let days: Int

    private struct Pattern: Hashable {
        let name: String
        let amount: Int64
        let currency: String
        let category: UUID?

        var fingerprint: String {
            let components = [name, String(amount), currency, category?.uuidString ?? ""]
            let bytes = Data(components.map { String($0.utf8.count) + ":" + $0 }.joined().utf8)
            return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        }
    }

    private struct Sample {
        var days: Set<Date>
        var latest: Entry
    }

    private static func normalized(_ value: String) -> String {
        let locale = Locale(identifier: "tr_TR")
        return value.lowercased(with: locale)
            .folding(options: .diacriticInsensitive, locale: locale)
            .replacingOccurrences(of: "ı", with: "i")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func find(in entries: [Entry], shortcuts: [NativeShortcut], skipped: Set<String>,
                     now: Date = .now, calendar: Calendar = .current) -> Self? {
        guard shortcuts.count < 20, let start = calendar.date(byAdding: .day, value: -45, to: calendar.startOfDay(for: now)) else { return nil }
        let configured = shortcuts.filter { $0.homeExpense != nil }
        var groups: [Pattern: Sample] = [:]
        for row in entries where row.isExpense && (row.installments ?? 1) == 1 &&
            row.monthlyRepeat == nil && row.date >= start && row.date <= now {
            let name = normalized(row.title)
            let prefill = NativeEntryPrefill(title: row.title, cents: row.cents, currencyCode: row.currencyCode)
            guard !name.isEmpty, row.title.utf8.count <= 256, prefill.isValid else { continue }
            let pattern = Pattern(name: name, amount: row.cents, currency: row.currency, category: row.categoryID)
            let day = calendar.startOfDay(for: row.date)
            if var group = groups[pattern] {
                group.days.insert(day)
                if row.date > group.latest.date { group.latest = row }
                groups[pattern] = group
            } else {
                groups[pattern] = Sample(days: [day], latest: row)
            }
        }
        let top = groups.filter { pattern, sample in
            sample.days.count >= 3 && !skipped.contains(pattern.fingerprint) &&
            !configured.contains {
                normalized($0.prefill.title) == pattern.name && $0.prefill.currency == pattern.currency &&
                $0.homeExpense?.categoryID == pattern.category
            }
        }.sorted {
            if $0.value.days.count != $1.value.days.count { return $0.value.days.count > $1.value.days.count }
            if $0.value.latest.date != $1.value.latest.date { return $0.value.latest.date > $1.value.latest.date }
            return $0.key.fingerprint < $1.key.fingerprint
        }.first
        guard let (pattern, sample) = top else { return nil }
        let entry = sample.latest
        let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = NativeShortcut(name: title, prefill: .init(title: title, cents: entry.cents, currencyCode: entry.currencyCode),
                                  homeExpense: .init(categoryID: entry.categoryID))
        return Self(id: pattern.fingerprint, shortcut: item, days: sample.days.count)
    }
}

struct NativeHomeExpenseSection: View {
    let entries: [Entry]
    let shortcuts: [NativeShortcut]
    let categories: [LedgerCategory]
    let revision: UUID
    let hidden: Bool
    let skin: MobileSkin
    let manage: (NativeShortcut) -> Void
    let log: (NativeShortcut) throws -> Void
    var displayedShortcuts: [NativeShortcut]? = nil
    var showsSuggestions = true
    var layoutPreviewFocus: KesedarHomePreviewFocus? = nil

    @AppStorage("kesedar.home.expenseSuggestion.skipped.v1") private var skipped = ""
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReduceMotion = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var suggestion: NativeHomeExpenseSuggestion?
    @State private var recorded: Set<UUID> = []
    @State private var failure: String?

    private var items: [NativeShortcut] { displayedShortcuts ?? shortcuts.filter { $0.homeExpense != nil } }
    private var canAdd: Bool { shortcuts.count < 20 }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !items.isEmpty {
                Text(L10n.text("Harcama kısayolları")).font(KesedarHeading.font(.subheadline))
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 150 : 100), spacing: 8)], spacing: 8) {
                    ForEach(items) { item in
                        if let layoutPreviewFocus {
                            let id = KesedarHomeLayout.shortcutKey(item.id)
                            layoutPreviewFocus.mark(tile(item), id: id, color: skin.accent)
                                .id("studio-preview-" + id)
                        } else { tile(item) }
                    }
                }
            }
            if showsSuggestions, let suggestion, canAdd, !hidden {
                suggestionView(suggestion)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .task(id: revision) { refreshSuggestion() }
            .onChange(of: skipped) { _, _ in refreshSuggestion() }
            .alert(L10n.text(failure ?? "Harcama eklenemedi"), isPresented: Binding(
                get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("Tamam", role: .cancel) { failure = nil }
            }
    }

    private func tile(_ item: NativeShortcut) -> some View {
        let done = recorded.contains(item.id)
        let icon = item.homeExpense?.symbol(name: item.name, categories: categories) ?? "tag.fill"
        let money = NativeCurrency.display(item.prefill.cents, item.prefill.currency, hidden: hidden)
        return Button { record(item) } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    VStack(spacing: 5) {
                        KesedarV2CategoryIcon(symbol: done ? "checkmark" : icon, size: 22)
                            .foregroundStyle(done ? Color.green : skin.accent)
                            .frame(width: 36, height: 36)
                            .background((done ? Color.green : skin.accent).opacity(0.13), in: Circle())
                            .accessibilityHidden(true)
                            .contentTransition(.symbolEffect(.replace))
                        Text(item.name).font(KesedarTypography.body(.caption, weight: .semibold))
                            .lineLimit(2).minimumScaleFactor(0.7)
                        Text(money).font(KesedarNumberFont.font(.caption2)).foregroundStyle(skin.soft)
                            .lineLimit(1).minimumScaleFactor(0.55)
                    }.multilineTextAlignment(.center).padding(7)
                }
                .background(KesedarHomeFlowAppearance.panel(dark: skin.dark), in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(skin.line.opacity(0.55)).allowsHitTesting(false) }
                .contentShape(RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(KesedarPress(scale: 0.97))
            .disabled(done)
            .accessibilityLabel(item.name + ", " + money)
            .accessibilityValue(done ? L10n.text("İşlem kaydedildi") : "")
            .accessibilityHint(L10n.text("Bir dokunuşla harcamayı kaydeder."))
            .accessibilityIdentifier("home-quick-" + item.id.uuidString)
            .contextMenu {
                Button("Ayarlar’da düzenle", systemImage: "pencil") { manage(item) }
            }
    }

    private func suggestionView(_ proposed: NativeHomeExpenseSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(L10n.text("Bunu kısayol yapmak ister misin?"), systemImage: "sparkles")
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
            Text(proposed.shortcut.name + " · " + NativeCurrency.display(proposed.shortcut.prefill.cents,
                proposed.shortcut.prefill.currency)).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { suggestionButtons(proposed) }
                VStack(alignment: .leading, spacing: 3) { suggestionButtons(proposed) }
            }
        }.modifier(KesedarReferencePanel(skin: skin, padding: 12))
            .accessibilityIdentifier("home-quick-suggestion")
    }

    @ViewBuilder private func suggestionButtons(_ proposed: NativeHomeExpenseSuggestion) -> some View {
        Button("Kısayol yap") { manage(proposed.shortcut) }
            .buttonStyle(MobileGlassButton(skin: skin))
            .accessibilityIdentifier("home-quick-suggest-accept")
        Button("Şimdi değil") {
            let next = (skipped.split(separator: "|").map(String.init) + [proposed.id]).suffix(24)
            skipped = next.joined(separator: "|")
        }.buttonStyle(.plain).foregroundStyle(skin.soft)
            .accessibilityIdentifier("home-quick-suggest-dismiss")
    }

    private func refreshSuggestion() {
        guard showsSuggestions else { suggestion = nil; return }
        suggestion = NativeHomeExpenseSuggestion.find(in: entries,
            shortcuts: shortcuts, skipped: Set(skipped.split(separator: "|").map(String.init)))
    }

    private func record(_ item: NativeShortcut) {
        guard !recorded.contains(item.id) else { return }
        do {
            try log(item)
            let animation = reduceMotion || localReduceMotion ? nil : Animation.easeInOut(duration: 0.18)
            withAnimation(animation) { _ = recorded.insert(item.id) }
            UIAccessibility.post(notification: .announcement, argument: L10n.text("İşlem kaydedildi"))
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1100))
                withAnimation(animation) { _ = recorded.remove(item.id) }
            }
        } catch {
            failure = "Harcama eklenemedi. Kısayolun hesabını ve tutarını kontrol et."
        }
    }
}

private struct NativeHomeExpenseEditor: View {
    let original: NativeShortcut
    let categories: [LedgerCategory]
    let accounts: [NativeBankAccount]
    let save: (NativeShortcut) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var amount: String
    @State private var currency: String
    @State private var config: NativeHomeExpenseConfig
    @State private var failure = false

    init(original: NativeShortcut, categories: [LedgerCategory], accounts: [NativeBankAccount],
         save: @escaping (NativeShortcut) throws -> Void) {
        self.original = original
        self.categories = categories
        self.accounts = accounts
        self.save = save
        _name = State(initialValue: original.name)
        _amount = State(initialValue: original.prefill.cents > 0
            ? NativeCurrency.input(original.prefill.cents, original.prefill.currency, localized: true) : "")
        _currency = State(initialValue: original.prefill.currency)
        _config = State(initialValue: original.homeExpense ?? .init())
    }

    private var eligible: [NativeBankAccount] {
        accounts.filter { !$0.isArchived && $0.currency == currency && $0.openingDate <= .now }
    }

    private var candidate: NativeShortcut? {
        guard let cents = NativeCurrency.parsed(amount, currency) else { return nil }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var updated = config
        if !categories.contains(where: { $0.id == updated.categoryID }) { updated.categoryID = nil }
        if updated.accountID != nil && !eligible.contains(where: { $0.id == updated.accountID }) { return nil }
        let item = NativeShortcut(id: original.id, name: title, prefill: .init(title: title, cents: cents,
            currencyCode: currency == NativeCurrency.primary ? nil : currency), homeExpense: updated)
        return item.isValid ? item : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Kısayol adı", text: $name).accessibilityIdentifier("home-quick-name")
                TextField("Tutar", text: $amount).keyboardType(.decimalPad).accessibilityIdentifier("home-quick-amount")
                NativeCurrencyField(title: "Para birimi", value: $currency, identifier: "home-quick-currency")
                Picker("Kategori", selection: $config.categoryID) {
                    Text("Kategori yok").tag(nil as UUID?)
                    ForEach(categories) { category in Text(category.name).tag(Optional(category.id)) }
                }
                Picker("Simge", selection: $config.icon) {
                    ForEach(NativeHomeExpenseConfig.Icon.allCases) { icon in
                        Label(L10n.text(icon.title), systemImage: icon.symbol).tag(icon)
                    }
                }
                Picker("Hesap", selection: $config.accountID) {
                    Text("Takip edilmeyen kaynak").tag(nil as UUID?)
                    ForEach(eligible) { account in Text(account.name).tag(Optional(account.id)) }
                    if let id = config.accountID, !eligible.contains(where: { $0.id == id }) {
                        Text("Hesap seçimi güncellenmeli").tag(Optional(id))
                    }
                }
                Text("Kısayola dokununca harcama hemen kaydedilir. Hesap seçilmezse banka bakiyesi değişmez.")
                    .font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
            }.navigationTitle("Harcama kısayolu").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") {
                            guard let candidate else { return }
                            do { try save(candidate); dismiss() } catch { failure = true }
                        }.disabled(candidate == nil).accessibilityIdentifier("home-quick-save")
                    }
                }
                .onChange(of: currency) { _, _ in config.accountID = nil }
                .alert("Kısayol kaydedilemedi", isPresented: $failure) { Button("Tamam", role: .cancel) {} }
        }
    }
}
