import SwiftUI

struct WidgetContextSettings: View {
    @Environment(\.dismiss) private var dismiss
    let widget: OverviewWidget
    let currency: String
    let categories: [LedgerCategory]
    let goals: [NativeGoal]
    let banks: [NativeBankAccount]
    var availableCards: [String] = NativeCreditSettings.legacyNames
    let onApply: (OverviewSize, OverviewColumn, OverviewOptions) -> Void
    let onRemove: () -> Void
    @State var size: OverviewSize
    @State var column: OverviewColumn
    @State var options: OverviewOptions
    @State private var budget = ""
    @State private var error: String?

    private var hasMonthlyBudget: Bool {
        [.budget, .allowance].contains(widget) || (widget == .combined && size == .large)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Düzen") {
                    Picker("Boyut", selection: $size) {
                        ForEach(widget.supportedSizes) { Text(L10n.text($0.label)).tag($0) }
                    }
                    if size == .small {
                        Picker("Sütun", selection: $column) {
                            ForEach(OverviewColumn.allCases) { Text(L10n.text($0.rawValue)).tag($0) }
                        }
                    }
                    if widget.supportedSizes.count == 1 {
                        Text("Bu widget yalnızca bu boyutu destekliyor.").font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                    }
                }
                if hasMonthlyBudget || widget == .categoryBudget || [.favoriteCard, .creditLimit,
                        .favoriteCategory, .singleGoal, .goalQuick, .emergency, .bankFavorite].contains(widget) {
                    Section {
                        controls
                    } header: {
                        Text("Widget içeriği")
                    } footer: {
                        Text("Aynı ayarı kullanan diğer widget’lar da güncellenir.")
                    }
                }
                Section {
                    Button("Ana sayfadan kaldır", role: .destructive) { onRemove(); dismiss() }
                } footer: {
                    Text("Değişikliklerin ana sayfadaki Bitti’ye basana kadar taslakta kalır.")
                }
            }
            .navigationTitle(L10n.text(widget.reference.title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Uygula", action: apply) }
            }
            .alert("Tutarı kontrol et", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Tamam", role: .cancel) {}
            } message: {
                Text(L10n.text(error ?? ""))
            }
        }.onAppear {
            let assigned = options.budget(for: currency)
            let value = widget == .categoryBudget ? assigned.category : assigned.monthly
            budget = value.map { NativeCurrency.input($0, currency, localized: true) } ?? ""
        }
    }

    @ViewBuilder private var controls: some View {
        if [.favoriteCard, .creditLimit].contains(widget) {
            Picker("Gösterilecek kart", selection: $options.favoriteCard) {
                Text("Seçim yok").tag(nil as String?)
                ForEach(availableCards, id: \.self) { Text(verbatim: $0).tag(Optional($0)) }
            }
        }
        if widget == .categoryBudget || widget == .favoriteCategory {
            Picker("Gösterilecek kategori", selection: Binding(get: {
                widget == .categoryBudget ? options.budgetCategory(for: currency) : options.favoriteCategory
            }, set: {
                if widget == .categoryBudget { options.setBudgetCategory($0, for: currency) }
                else { options.setFavoriteCategory($0) }
            })) {
                Text("Seçim yok").tag(nil as UUID?)
                ForEach(categories) { Text($0.name).tag(Optional($0.id)) }
            }
        }
        if [.singleGoal, .goalQuick, .emergency].contains(widget) {
            Picker("Gösterilecek hedef kasası", selection: widget == .emergency ? $options.emergencyGoal : $options.selectedGoal) {
                Text(widget == .emergency ? "Varsayılan hedef" : "Seçim yok").tag(nil as UUID?)
                ForEach(goals) { Text($0.title).tag(Optional($0.id)) }
            }
        }
        if widget == .bankFavorite {
            Picker("Gösterilecek hesap", selection: $options.favoriteBank) {
                Text("Seçim yok").tag(nil as UUID?)
                ForEach(banks) { Text($0.name).tag(Optional($0.id)) }
            }
        }
        if hasMonthlyBudget || widget == .categoryBudget {
            MobileField(title: widget == .categoryBudget ? "\(L10n.text("Kategori bütçesi")) (\(currency))"
                : L10n.interpolate("Aylık bütçe ({0})", [currency])) {
                TextField("Bütçe tutarı", text: $budget).keyboardType(.decimalPad)
            }
            Text("Bütçeyi kaldırmak için boş bırak.").font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
        }
    }

    private func apply() {
        var next = options
        if hasMonthlyBudget || widget == .categoryBudget {
            let value = budget.trimmingCharacters(in: .whitespacesAndNewlines)
            var cents: Int64?
            if !value.isEmpty {
                guard let amount = NativeCurrency.parsed(value, currency) else {
                    error = "Sıfırdan büyük bir bütçe tutarı gir veya alanı boş bırak."; return
                }
                cents = amount
            }
            var assigned = next.budget(for: currency)
            if widget == .categoryBudget { assigned.category = cents }
            else { assigned.monthly = cents }
            next.setBudget(assigned, for: currency)
        }
        do {
            try next.validate()
            onApply(size, size == .small ? column : .automatic, next)
            dismiss()
        } catch {
            self.error = "Girdiğin ayar kaydedilemedi. Tutarı kontrol et."
        }
    }
}
