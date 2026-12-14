import Foundation

struct WidgetPreviewSample {
    let monthly: [Entry]
    let entries: [Entry]
    let categories: [LedgerCategory]
    let goals: [NativeGoal]
    let banks: [NativeBankAccount]
    let options: OverviewOptions
    let credit: NativeCreditSettings
    let shortcuts: [NativeShortcut]

    init(month: Date, stress: Bool = false, localizeLabels: Bool = false) {
        func display(_ key: String) -> String { localizeLabels ? L10n.text(key) : key }
        let cal = Calendar.current
        let first = cal.dateInterval(of: .month, for: month)?.start ?? month
        let prior = cal.date(byAdding: .month, value: -1, to: first) ?? first
        let date = cal.date(byAdding: .day, value: min(3, max(0, cal.component(.day, from: .now) - 1)), to: first) ?? first
        let bank = NativeBankAccount(name: display(stress ? "Aylık Birikim ve Harcama Hesabı" : "TL Hesabı"), opening: stress ? 98_765_432_109 : 3_850_000, openingDate: prior)
        let market = LedgerCategory(name: display(stress ? "Market ve ev ihtiyaçları alışverişi" : "Market"))
        let food = LedgerCategory(name: display("Restoran"))
        let travel = LedgerCategory(name: display("Ulaşım"))
        let coffee = LedgerCategory(name: display("Kahve"))
        let more = LedgerCategory(name: display("Alışveriş"))
        categories = [market, food, travel, coffee, more]
        let saving = Entry(title: display("Altın alımı"), cents: 1_500_000, date: date, income: false, investment: true, cashAccountID: bank.id)
        let spending: [(String, Int64, String, UUID)] = [
            (stress ? "Haftalık market ve ev alışverişi" : "Migros",stress ? 67_890_123 : 6_200_00,"Bonus",market.id), ("Market alışverişi",5_200_00,"Shop&Fly",more.id),
            ("Öğle yemeği",4_100_00,"Bonus",food.id), ("Ulaşım",2_300_00,"Wings",travel.id),
            ("Kahve",1_450_00,"Shop&Fly",coffee.id), ("Diğer alışveriş",4_860_00,"Wings",more.id)
        ]
        let spendingEntries = spending.map { Entry(title: display($0.0), cents: $0.1, date: date, income: false, card: $0.2, categoryID: $0.3) }
        let currentEntries = spendingEntries + [Entry(title: display("Maaş"), cents: 5_000_000, date: date, income: true, cashAccountID: bank.id), saving]
        let historic = (1...5).compactMap { offset -> Entry? in
            guard let day = cal.date(byAdding: .month, value: -offset, to: date) else { return nil }
            return Entry(title: display("Örnek geçmiş harcama"), cents: Int64(2_580_000 - (offset-1)*95_000), date: day,
                         income: false, card: "Bonus", categoryID: market.id)
        }
        let installment = Entry(title: display("Örnek taksit"), cents: 72_000, date: prior, income: false, card: "Wings", installments: 3)
        var fixtureRows: [Entry] = []
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--qa-wallet-account-info") {
            fixtureRows.append(Entry(title: "QA Banka alışverişi", cents: 12_345, date: date, income: false, cashAccountID: bank.id))
        }
        #endif
        entries = currentEntries + historic + [installment] + fixtureRows
        monthly = InstallmentSchedule.rows(entries, in: month)
        let target = NativeGoal(title: display(stress ? "Yaz tatili ve uzun vadeli birikim" : "Avrupa tatili"), target: stress ? 987_654_321 : 6_000_000,
                                due: cal.date(byAdding: .month, value: 6, to: date),
                                amounts: [saving.id: 450_000])
        let emergency = NativeGoal(title: display("Acil durum fonu"), target: 10_000_000,
                                   due: cal.date(byAdding: .month, value: 8, to: date),
                                   amounts: [saving.id: 300_000])
        goals = [target, emergency]
        banks = [bank]
        options = OverviewOptions(favoriteCard: "Shop&Fly", favoriteCategory: coffee.id,
                                  selectedGoal: target.id, emergencyGoal: emergency.id, favoriteBank: bank.id,
                                  monthlyBudget: 3_000_000, categoryBudget: 180_000)
        credit = NativeCreditSettings(cards: [
            "Shop&Fly": .init(limit: 12_500_000, cutoffDay: 27, dueDay: 7),
            "Bonus": .init(limit: 10_000_000, cutoffDay: 27, dueDay: 5),
            "Wings": .init(limit: 7_500_000, cutoffDay: 28, dueDay: 7)
        ])
        shortcuts = [
            NativeShortcut(name: display(stress ? "Sabah kahvesi ve kahvaltı alışverişi" : "Sabah kahvesi"), prefill: .init(title: display("Kahve"), cents: 15_000)),
            NativeShortcut(name: display("Taksi"), prefill: .init(title: display("Taksi"), cents: 32_000)),
            NativeShortcut(name: display("Öğle yemeği"), prefill: .init(title: display("Yemek"), cents: 28_000)),
            NativeShortcut(name: display("Market"), prefill: .init(title: display("Market"), cents: 45_000))
        ]
    }
}
