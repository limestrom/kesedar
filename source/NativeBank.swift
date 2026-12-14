import Foundation
import SwiftUI

enum NativeWalletMethod: String, CaseIterable, Identifiable {
    case cash, bank, credit
    var id: String { rawValue }
    var title: String {
        switch self {
        case .cash: "Nakit"
        case .bank: "Banka kartı"
        case .credit: "Kredi kartı"
        }
    }
    var icon: String {
        switch self {
        case .cash: "banknote"
        case .bank: "building.columns"
        case .credit: "creditcard"
        }
    }
}

struct NativeBankAccount: Codable, Identifiable {
    var id = UUID()
    var name: String
    var opening: Int64?
    var openingDate: Date
    var currencyCode: String?
    var archived: Bool?
    // An absent flag retains the closing-day meaning of existing accounts and backups.
    var openingAtStartOfDay: Bool? = nil
    enum WalletKind: String, Codable { case cash }
    var walletKind: WalletKind? = nil
    var isWalletCash: Bool { walletKind == .cash }
    var isArchived: Bool { archived == true }
    var currency: String { currencyCode ?? NativeCurrency.primary }

    func acceptsWalletPosting(on moment: Date, calendar: Calendar) -> Bool {
        guard opening != nil else { return true }
        let day = calendar.startOfDay(for: moment)
        let baseline = calendar.startOfDay(for: openingDate)
        return day > baseline || (day == baseline && openingAtStartOfDay == true)
    }

    func canDelete(entries: [Entry]) -> Bool {
        (opening ?? 0) == 0 && !entries.contains { $0.touchesAccount(id) }
    }

    func canArchive(entries: [Entry], now: Date = .now, calendar: Calendar = .current) -> Bool {
        let asOf = calendar.startOfDay(for: now)
        guard !canDelete(entries: entries),
              !entries.contains(where: { entry in
                  guard entry.touchesAccount(id) else { return false }
                  let scheduled = entry.isExpense && entry.card == nil && entry.cashInstallmentTreatment == .periodic
                  let finalDate = scheduled
                    ? InstallmentSchedule.postingDate(entry, index: InstallmentSchedule.count(entry) - 1, calendar: calendar) ?? entry.date
                    : entry.date
                  return calendar.startOfDay(for: finalDate) > asOf
              })
        else { return false }
        return balance(entries: entries, now: now, calendar: calendar) == 0
    }

    func balance(entries: [Entry], now: Date = .now, calendar: Calendar = .current) -> Int64? {
        guard let opening else { return nil }
        let start = calendar.startOfDay(for: openingDate)
        let asOf = calendar.startOfDay(for: now)
        guard start <= asOf else { return nil }
        guard let firstIncludedDay = openingAtStartOfDay == true ? start
            : calendar.date(byAdding: .day, value: 1, to: start) else { return opening }
        let startMonth = calendar.dateInterval(of: .month, for: firstIncludedDay)?.start
        let asOfMonth = calendar.dateInterval(of: .month, for: asOf)?.start
        return entries.reduce(opening) { balance, row in
            guard row.touchesAccount(id), row.currency == currency else { return balance }
            let date = calendar.startOfDay(for: InstallmentSchedule.originDate(row, calendar: calendar))
            guard date <= asOf else { return balance }
            if let movement = row.walletMovement {
                guard date >= firstIncludedDay else { return balance }
                switch movement {
                case .atmWithdrawal: return row.receivingAccountID == id ? balance + row.cents : balance - row.cents
                case .cashTopUp, .countSurplus: return balance + row.cents
                case .countShortage: return balance - row.cents
                }
            }
            if row.isExpense, row.card == nil, row.cashInstallmentTreatment == .periodic {
                return balance - periodicDebit(row, from: firstIncludedDay, through: asOf,
                                               startMonth: startMonth, asOfMonth: asOfMonth, calendar: calendar)
            }
            guard date >= firstIncludedDay else { return balance }
            if row.income { return balance + row.cents }
            if row.isCardPayment || row.isInvestment || (row.isExpense && row.card == nil) {
                return balance - row.cents
            }
            return balance
        }
    }

    private func periodicDebit(_ entry: Entry, from start: Date, through asOf: Date,
                               startMonth: Date?, asOfMonth: Date?, calendar: Calendar) -> Int64 {
        let count = InstallmentSchedule.count(entry)
        guard let firstMonth = calendar.dateInterval(of: .month, for: InstallmentSchedule.originDate(entry, calendar: calendar))?.start,
              let startMonth, let asOfMonth,
              let startOffset = calendar.dateComponents([.month], from: firstMonth, to: startMonth).month,
              let asOfOffset = calendar.dateComponents([.month], from: firstMonth, to: asOfMonth).month
        else {
            // A calendar without usable month intervals still retains the explicit posting test.
            return (0..<count).reduce(0) { sum, index in
                guard let date = InstallmentSchedule.postingDate(entry, index: index, calendar: calendar) else { return sum }
                let day = calendar.startOfDay(for: date)
                return day >= start && day <= asOf ? sum + InstallmentSchedule.amount(entry, index: index) : sum
            }
        }
        var lower = max(0, startOffset)
        var upper = min(count - 1, asOfOffset)
        guard lower <= upper,
              let first = InstallmentSchedule.postingDate(entry, index: lower, calendar: calendar),
              let last = InstallmentSchedule.postingDate(entry, index: upper, calendar: calendar) else { return 0 }
        // Partial first/last months determine the two boundaries.
        if calendar.startOfDay(for: first) < start { lower += 1 }
        if calendar.startOfDay(for: last) > asOf { upper -= 1 }
        guard lower <= upper else { return 0 }

        // Same amount split as InstallmentSchedule.amount: the earliest parts receive the remainder.
        let portions = Int64(count)
        let remainder = entry.cents % portions
        let extra = min(remainder, Int64(upper) + 1) - min(remainder, Int64(lower))
        return (entry.cents / portions) * Int64(upper - lower + 1) + extra
    }
}

enum NativeWalletCashLedger {
    enum Failure: LocalizedError {
        case closingBalance
        var errorDescription: String? {
            "Bu hesapta bugün için gün sonu bakiyesi kayıtlı. Yeni hareketi bugün yansıtmak için açılış bakiyesi tarihini ve türünü kontrol et."
        }
    }

    static func posting(_ kind: Entry.WalletMovement, source: NativeBankAccount,
                        destination: NativeBankAccount? = nil, minor: Int64,
                        now: Date = .now, calendar: Calendar = .current) throws -> Entry {
        guard (1...99_999_999_999).contains(minor), !source.isArchived else { throw CocoaError(.fileReadCorruptFile) }
        if kind == .atmWithdrawal {
            guard let destination, !source.isWalletCash, destination.isWalletCash,
                  !destination.isArchived, source.id != destination.id,
                  source.currency == "TRY", source.currency == destination.currency else {
                throw CocoaError(.fileReadCorruptFile)
            }
        } else {
            guard source.isWalletCash, source.currency == "TRY", destination == nil else {
                throw CocoaError(.fileReadCorruptFile)
            }
        }
        guard source.acceptsWalletPosting(on: now, calendar: calendar),
              destination?.acceptsWalletPosting(on: now, calendar: calendar) ?? true else {
            throw Failure.closingBalance
        }
        return Entry(title: kind.title, cents: minor, date: now, income: false, cashAccountID: source.id,
                     walletMovement: kind, receivingAccountID: destination?.id)
    }

    static func reconcile(_ countedMinor: Int64, cash: NativeBankAccount, entries: [Entry],
                          now: Date = .now, calendar: Calendar = .current) throws -> Entry? {
        guard cash.isWalletCash, !cash.isArchived, cash.currency == "TRY",
              (0...99_999_999_999).contains(countedMinor),
              let expected = cash.balance(entries: entries, now: now, calendar: calendar) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let delta = Decimal(countedMinor) - Decimal(expected)
        if delta == 0 { return nil }
        let magnitude = delta < 0 ? -delta : delta
        guard magnitude <= Decimal(99_999_999_999) else { throw CocoaError(.fileReadCorruptFile) }
        return try posting(delta < 0 ? .countShortage : .countSurplus, source: cash,
                           minor: NSDecimalNumber(decimal: magnitude).int64Value, now: now, calendar: calendar)
    }

    struct Day: Identifiable {
        let date: Date
        var recorded: Decimal = 0
        var unrecorded: Decimal = 0
        var total: Decimal { recorded + unrecorded }
        var id: Date { date }
    }

    static func spending(cash: NativeBankAccount, entries: [Entry], now: Date = .now,
                         calendar: Calendar = .current) -> [Day] {
        guard cash.isWalletCash else { return [] }
        return spending(account: cash, entries: entries, now: now, calendar: calendar)
    }

    static func spending(account: NativeBankAccount, entries: [Entry], now: Date = .now,
                         calendar: Calendar = .current) -> [Day] {
        guard let month = calendar.dateInterval(of: .month, for: now) else { return [] }
        let today = calendar.startOfDay(for: now)
        var groups: [Date: Day] = [:]
        for entry in entries where entry.isExpense && entry.card == nil && entry.cashAccountID == account.id && entry.currency == account.currency {
            let count = entry.cashInstallmentTreatment == .periodic ? InstallmentSchedule.count(entry) : 1
            for part in 0..<count {
                guard let date = InstallmentSchedule.postingDate(entry, index: part, calendar: calendar) else { continue }
                let day = calendar.startOfDay(for: date)
                guard month.start <= day, day <= today else { continue }
                let minor = count > 1 ? InstallmentSchedule.amount(entry, index: part) : entry.cents
                if entry.walletMovement == .countShortage { groups[day, default: .init(date: day)].unrecorded += Decimal(minor) }
                else { groups[day, default: .init(date: day)].recorded += Decimal(minor) }
            }
        }
        return groups.values.sorted { $0.date < $1.date }
    }

    struct BankMonth {
        let days: [Day]
        let income: Decimal
        let atm: Decimal
        var spending: Decimal { days.reduce(.zero) { $0 + $1.total } }
    }

    static func bankMonth(account: NativeBankAccount, entries: [Entry], now: Date = .now,
                          calendar: Calendar = .current) -> BankMonth {
        let today = calendar.startOfDay(for: now)
        let month = calendar.dateInterval(of: .month, for: now)
        var income: Decimal = 0
        var atm: Decimal = 0
        for row in entries where row.cashAccountID == account.id && row.currency == account.currency {
            let day = calendar.startOfDay(for: row.date)
            guard month?.contains(day) == true, day <= today else { continue }
            if row.income { income += Decimal(row.cents) }
            if row.walletMovement == .atmWithdrawal { atm += Decimal(row.cents) }
        }
        return .init(days: spending(account: account, entries: entries, now: now, calendar: calendar), income: income, atm: atm)
    }
}

struct NativeBankTotal: Identifiable {
    typealias AccountRow = (account: NativeBankAccount, balance: Int64?)
    let id: String
    let amount: Int64?

    static func accountRows(accounts: [NativeBankAccount], entries: [Entry], now: Date = .now,
                            calendar: Calendar = .current) -> [AccountRow] {
        guard !accounts.isEmpty else { return [] }
        let ids = Set(accounts.map(\.id))
        var byAccount: [UUID: [Entry]] = [:]
        for row in entries {
            if let id = row.cashAccountID, ids.contains(id) { byAccount[id, default: []].append(row) }
            if let id = row.receivingAccountID, id != row.cashAccountID, ids.contains(id) {
                byAccount[id, default: []].append(row)
            }
        }
        return accounts.compactMap { account in
            let balance = account.balance(entries: byAccount[account.id] ?? [], now: now, calendar: calendar)
            // A zero archive is inactive; unknown or changed archives still count.
            guard !account.isArchived || balance != 0 else { return nil }
            return (account: account, balance: balance)
        }
    }

    static func totals(from rows: [AccountRow]) -> [Self] {
        var sums: [String: (total: Int64, hasUnknown: Bool)] = [:]
        for row in rows {
            let currency = row.account.currency
            var group = sums[currency] ?? (0, false)
            if let amount = row.balance { group.total += amount }
            else { group.hasUnknown = true }
            sums[currency] = group
        }
        return sums.keys.sorted().compactMap { code in
            sums[code].map { Self(id: code, amount: $0.hasUnknown ? nil : $0.total) }
        }
    }

    static func rows(accounts: [NativeBankAccount], entries: [Entry], now: Date = .now,
                     calendar: Calendar = .current) -> [Self] {
        totals(from: accountRows(accounts: accounts, entries: entries, now: now, calendar: calendar))
    }
}

struct KesedarV2AccountsPanel: View {
    let accounts: [NativeBankAccount]
    let entries: [Entry]
    let hidden: Bool
    let skin: MobileSkin
    let save: ([NativeBankAccount]) throws -> Void
    @State private var adding = false
    @State private var editing: NativeBankAccount?

    var body: some View {
        let accountsWithBalances = NativeBankTotal.accountRows(accounts: accounts, entries: entries)
        let totals = NativeBankTotal.totals(from: accountsWithBalances)
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Toplam bakiye").font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                if totals.isEmpty {
                    Text("Henüz banka hesabı yok.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                }
                ForEach(totals) { total in
                    if totals.count > 1 {
                        Text(total.id).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                    }
                    Text(amount(total.amount, total.id)).font(KesedarTypography.body(.title, weight: .bold))
                        .monospacedDigit().lineLimit(2).minimumScaleFactor(0.72)
                }
            }.modifier(KesedarReferencePanel(skin: skin, padding: 18))
                .accessibilityIdentifier("native-accounts-total")

            if !accountsWithBalances.isEmpty {
                VStack(spacing: 0) {
                    ForEach(accountsWithBalances, id: \.account.id) { row in
                        if row.account.id != accountsWithBalances.first?.account.id { Divider() }
                        Button { editing = row.account } label: { accountRow(row.account, balance: row.balance) }
                            .buttonStyle(KesedarPress(scale: 0.98))
                            .accessibilityIdentifier("native-account-" + row.account.id.uuidString)
                    }
                }.modifier(KesedarReferencePanel(skin: skin, padding: 16))
            }
            Button { adding = true } label: {
                KesedarV2ActionLabel(title: "Hesap ekle", skin: skin, symbol: "plus")
            }.buttonStyle(KesedarPress()).padding(.top, 2).accessibilityIdentifier("native-accounts-add")
        }
        .foregroundStyle(skin.ink)
        .sheet(isPresented: $adding) { NativeBankEditor(account: nil, save: put) }
        .sheet(item: $editing) { item in
            NativeBankEditor(account: item, mayDelete: item.canDelete(entries: entries),
                             mayArchive: item.canArchive(entries: entries), save: put,
                             manage: { action in try manage(item.id, action: action) })
        }
    }

    private func amount(_ value: Int64?, _ currency: String) -> String {
        value.map { NativeCurrency.display($0, currency, hidden: hidden) } ?? L10n.text("Bilinmiyor")
    }

    private func accountRow(_ account: NativeBankAccount, balance: Int64?) -> some View {
        HStack(spacing: 12) {
            KesedarV2SettingsIcon.bank.stroke(style: StrokeStyle(lineWidth: 1.55, lineCap: .round, lineJoin: .round))
                .foregroundStyle(skin.soft).frame(width: 22, height: 22).frame(width: 26).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(account.name).font(KesedarTypography.body(.subheadline, weight: .bold))
                Text(account.currency).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(amount(balance, account.currency)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                .monospacedDigit().multilineTextAlignment(.trailing)
        }.frame(minHeight: 54).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    private func put(_ item: NativeBankAccount) throws {
        var next = accounts
        if let index = next.firstIndex(where: { $0.id == item.id }) { next[index] = item }
        else { next.append(item) }
        try save(next)
    }

    private func manage(_ id: UUID, action: NativeBankAction) throws {
        try save(NativeBankSettings.managing(id, action: action, accounts: accounts, entries: entries))
    }
}

struct NativeBankSettings: View {
    let accounts: [NativeBankAccount]
    var entries: [Entry] = []
    var hidden = false
    var save: ([NativeBankAccount]) throws -> Void
    @State private var editing: NativeBankAccount?
    @State private var adding = false

    var body: some View {
        let active = accounts.filter { !$0.isArchived }
        let archived = accounts.filter(\.isArchived)
        return List {
            Section {
                if active.isEmpty { Text("Henüz banka hesabı yok.").foregroundStyle(.secondary) }
                ForEach(active) { item in accountRow(item) }
                Button("Banka hesabı ekle", systemImage: "plus") { adding = true }
            } footer: {
                Text("Başlangıç bakiyesi, seçilen günün kapanış bakiyesidir. Hesaba bağlı sonraki işlemler bakiyeyi günceller.")
            }
            if !archived.isEmpty {
                Section {
                    ForEach(archived) { item in accountRow(item) }
                } header: {
                    Text(L10n.text("Arşivlenen hesaplar"))
                }
            }
        }.navigationTitle("Banka hesapları").navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .sheet(isPresented: $adding) { NativeBankEditor(account: nil, save: put) }
            .sheet(item: $editing) { item in
                NativeBankEditor(account: item, mayDelete: item.canDelete(entries: entries),
                                 mayArchive: item.canArchive(entries: entries), save: put,
                                 manage: { action in try manage(item.id, action: action) })
            }
    }

    private func accountRow(_ item: NativeBankAccount) -> some View {
        Button { editing = item } label: {
            let balance = item.balance(entries: entries)
            LabeledContent {
                Text(balance.map { NativeCurrency.display($0, item.currency, hidden: hidden) } ?? L10n.text("Bilinmiyor"))
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(item.name)
                    Text(item.currency).font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }.buttonStyle(KesedarPress(scale: 0.98))
    }

    private func manage(_ id: UUID, action: NativeBankAction) throws {
        try save(Self.managing(id, action: action, accounts: accounts, entries: entries))
    }

    fileprivate static func managing(_ id: UUID, action: NativeBankAction, accounts: [NativeBankAccount],
                                     entries: [Entry]) throws -> [NativeBankAccount] {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        var next = accounts
        switch action {
        case .delete:
            guard next[index].canDelete(entries: entries) else { throw CocoaError(.fileWriteUnknown) }
            next.remove(at: index)
        case .archive:
            guard next[index].canArchive(entries: entries) else { throw CocoaError(.fileWriteUnknown) }
            next[index].archived = true
        case .activate:
            next[index].archived = nil
        }
        return next
    }

    private func put(_ item: NativeBankAccount) throws {
        var next = accounts
        if let index = next.firstIndex(where: { $0.id == item.id }) { next[index] = item }
        else { next.append(item) }
        try save(next)
    }
}

enum NativeBankAction: String, Identifiable {
    case delete, archive, activate

    var id: String { rawValue }
    var title: String {
        switch self {
        case .delete: "Hesabı sil"
        case .archive: "Hesabı arşivle"
        case .activate: "Arşivden çıkar"
        }
    }
    var prompt: String {
        switch self {
        case .delete: "Bu boş hesap silinecek."
        case .archive: "İşlem geçmişin korunur. Arşivlenen hesap yeni işlemlerde seçilemez."
        case .activate: "Bu hesap yeniden yeni işlemlerde seçilebilir."
        }
    }
}

struct NativeBankEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: NativeBankAccount?
    let mayDelete: Bool
    let mayArchive: Bool
    let manage: ((NativeBankAction) throws -> Void)?
    let save: (NativeBankAccount) throws -> Void
    @State private var name: String
    @State private var balance: String
    @State private var date: Date
    @State private var currency: String
    @State private var openingAtStartOfDay: Bool
    @State private var failure = false
    @State private var action: NativeBankAction?

    init(account: NativeBankAccount?, mayDelete: Bool = false, mayArchive: Bool = false,
         save: @escaping (NativeBankAccount) throws -> Void,
         manage: ((NativeBankAction) throws -> Void)? = nil) {
        original = account
        self.mayDelete = mayDelete
        self.mayArchive = mayArchive
        self.manage = manage
        self.save = save
        _name = State(initialValue: account?.name ?? "")
        let code = account?.currency ?? NativeCurrency.preferred
        _currency = State(initialValue: code)
        _balance = State(initialValue: account?.opening.map { NativeCurrency.input($0, code, localized: true) } ?? "")
        _date = State(initialValue: account?.openingDate ?? .now)
        _openingAtStartOfDay = State(initialValue: account?.openingAtStartOfDay == true)
    }

    private var validName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var raw: String { balance.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var cents: Int64? { NativeCurrency.parsed(raw, currency, signed: true) }

    var body: some View {
        NavigationStack {
            Form {
                if let original, original.isArchived {
                    LabeledContent(L10n.text("Hesap adı"), value: original.name)
                    LabeledContent(L10n.text("Para birimi"), value: currency)
                } else {
                    TextField("Hesap adı", text: $name)
                    if original == nil {
                        NativeCurrencyField(title: "Para birimi", value: Binding(get: { currency }, set: { code in
                            if currency != code { balance = "" }
                            currency = code
                        }), identifier: "native-bank-currency")
                    } else {
                        LabeledContent(L10n.text("Para birimi"), value: currency)
                    }
                    TextField(L10n.interpolate(openingAtStartOfDay ? "Gün başı bakiyesi ({0})" : "Gün sonu bakiyesi ({0})", [currency]), text: $balance)
                        .keyboardType(.numbersAndPunctuation).accessibilityIdentifier("native-bank-opening-amount")
                    DatePicker("Bakiye tarihi", selection: $date, in: ...Date.now, displayedComponents: .date)
                    if !raw.isEmpty {
                        Toggle(L10n.text("Bakiye gün başına ait"), isOn: $openingAtStartOfDay)
                    }
                    Text(L10n.text(openingAtStartOfDay
                        ? "Bu tarihteki işlemler başlangıç bakiyesine ayrıca yansır."
                        : "Bu tarihteki işlemler gün sonu bakiyesine dahil sayılır. Bugünkü işlemleri ayrıca izlemek için dünkü gün sonu bakiyesini gir."))
                        .font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                    Text("Bu alanı boş bırakırsan güncel bakiye hesaplanmaz.").font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                }

                if let original, manage != nil {
                    Section {
                        if original.isArchived {
                            managementButton(.activate)
                        } else if mayDelete {
                            managementButton(.delete)
                        } else if mayArchive {
                            managementButton(.archive)
                        } else {
                            Text(L10n.text("Arşivlemek için hesap bakiyesi sıfır olmalı ve geleceğe tarihli işlem olmamalı."))
                                .foregroundStyle(.secondary).font(KesedarTypography.body(.footnote))
                        }
                    }
                }
            }.navigationTitle(original == nil ? "Banka hesabı ekle" : "Banka hesabını düzenle")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                    if original?.isArchived != true {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Kaydet") {
                                var item = original ?? NativeBankAccount(name: validName, openingDate: date)
                                item.name = validName
                                item.opening = cents
                                item.currencyCode = currency == NativeCurrency.primary ? nil : currency
                                item.openingDate = date
                                item.openingAtStartOfDay = cents != nil && openingAtStartOfDay ? true : nil
                                do { try save(item); dismiss() } catch { failure = true }
                            }.disabled(validName.isEmpty || (!raw.isEmpty && cents == nil))
                        }
                    }
                }.alert("Hesap kaydedilemedi", isPresented: $failure) { Button("Tamam", role: .cancel) {} }
            .confirmationDialog(action.map { L10n.text($0.title) } ?? "", isPresented: Binding(
                get: { action != nil }, set: { if !$0 { action = nil } }
            ), titleVisibility: .visible, presenting: action) { selected in
                Button(L10n.text(selected.title), role: selected == .delete ? .destructive : nil) {
                    do { try manage?(selected); dismiss() }
                    catch { failure = true }
                }
                Button(L10n.text("İptal"), role: .cancel) {}
            } message: { selected in
                Text(L10n.text(selected.prompt))
            }
        }
    }

    private func managementButton(_ value: NativeBankAction) -> some View {
        Button(L10n.text(value.title), role: value == .delete ? .destructive : nil) { action = value }
            .accessibilityIdentifier("native-bank-" + value.rawValue)
    }

}

struct NativeWalletCashSetup: View {
    let accounts: [NativeBankAccount]
    let save: (NativeBankAccount) throws -> Void
    @State private var source: UUID?
    @State private var opening = ""
    @State private var failed = false
    @Environment(\.dismiss) private var dismiss

    private var candidates: [NativeBankAccount] {
        accounts.filter { !$0.isWalletCash && !$0.isArchived && $0.currency == "TRY" }
    }
    private var minor: Int64? { KesedarInput.cents(opening, .nonnegative) }
    private var newCashName: String {
        let base = L10n.text("Nakit")
        let used = Set(accounts.map { LedgerCategory.nameKey($0.name) })
        if !used.contains(LedgerCategory.nameKey(base)) { return base }
        for index in 2...(used.count + 2) {
            let candidate = "\(base) (\(index))"
            if !used.contains(LedgerCategory.nameKey(candidate)) { return candidate }
        }
        return base
    }

    var body: some View {
        NavigationStack {
            Form {
                if !candidates.isEmpty {
                    Section {
                        Picker(L10n.text("Nakit hesabı"), selection: $source) {
                            Text(L10n.text("Yeni hesap oluştur")).tag(nil as UUID?)
                            ForEach(candidates) { account in Text(verbatim: account.name).tag(Optional(account.id)) }
                        }.accessibilityIdentifier("native-wallet-existing-cash")
                    } footer: {
                        Text(L10n.text("Mevcut bir hesabı seçersen bakiyesi ve geçmişi değişmez."))
                    }
                }
                if source == nil {
                    Section {
                        TextField(L10n.text("Eldeki nakit (TL)"), text: $opening)
                            .keyboardType(.decimalPad).accessibilityIdentifier("native-wallet-cash-opening")
                    } footer: {
                        Text(L10n.text("Nakit yoksa 0 gir. Açılış bakiyesi gelir sayılmaz."))
                    }
                }
            }
            .navigationTitle(L10n.text("Nakit hesabı ekle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        do {
                            if let source, var known = candidates.first(where: { $0.id == source }) {
                                known.walletKind = .cash
                                try save(known)
                            } else if let minor {
                                try save(.init(name: newCashName, opening: minor,
                                               openingDate: Calendar.current.startOfDay(for: .now),
                                               openingAtStartOfDay: true, walletKind: .cash))
                            } else { return }
                            dismiss()
                        } catch { failed = true }
                    }.disabled(source == nil && minor == nil)
                        .accessibilityIdentifier("native-wallet-cash-setup-save")
                }
            }
            .alert("Hesap kaydedilemedi", isPresented: $failed) { Button("Tamam", role: .cancel) {} }
        }
    }
}

struct NativeWalletCashForm: View {
    let cash: NativeBankAccount
    let banks: [NativeBankAccount]
    let countMode: Bool
    let expected: Int64?
    let hidden: Bool
    let save: (Int64, UUID?) throws -> Void
    @State private var source: UUID?
    @State private var amount = ""
    @State private var failed = false
    @State private var failureDetail = ""
    @Environment(\.dismiss) private var dismiss
    private var eligible: [NativeBankAccount] { banks.filter { !$0.isArchived && !$0.isWalletCash && $0.currency == "TRY" } }
    private var minor: Int64? { KesedarInput.cents(amount, countMode ? .nonnegative : .positive) }

    var body: some View {
        NavigationStack {
            Form {
                if !countMode && !eligible.isEmpty {
                    Picker(L10n.text("Kaynak"), selection: $source) {
                        Text(L10n.text("Dışarıdan nakit")).tag(nil as UUID?)
                        ForEach(eligible) { account in Text(verbatim: account.name).tag(Optional(account.id)) }
                    }.accessibilityIdentifier("native-wallet-top-up-source")
                }
                Section {
                    TextField(L10n.text(countMode ? "Sayılan nakit (TL)" : "Tutar (TL)"), text: $amount)
                        .keyboardType(.decimalPad).accessibilityIdentifier("native-wallet-cash-amount")
                } footer: {
                    Text(L10n.text(countMode ? "Eksik tutar kayıtsız harcama, fazla tutar bakiye düzeltmesi olarak kaydedilir."
                        : source == nil ? "Nakit bakiye artar; gelir kaydedilmez."
                        : "Tutar banka hesabından nakde geçer; harcama sayılmaz."))
                }
                if countMode, let expected, let minor, !hidden {
                    let difference = Decimal(minor) - Decimal(expected)
                    LabeledContent(L10n.text("Sayım farkı"),
                                   value: NativeCurrency.display(NSDecimalNumber(decimal: difference).int64Value, cash.currency))
                        .accessibilityIdentifier("native-wallet-cash-difference")
                }
            }
            .navigationTitle(L10n.text(countMode ? "Sayımı düzelt" : "Para ekle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        guard let minor else { return }
                        do { try save(minor, source); dismiss() }
                        catch {
                            failureDetail = (error as? NativeWalletCashLedger.Failure)?.errorDescription ?? ""
                            failed = true
                        }
                    }.disabled(minor == nil || (countMode && expected == nil))
                        .accessibilityIdentifier("native-wallet-cash-action-save")
                }
            }
            .alert("İşlem kaydedilemedi", isPresented: $failed) {
                Button("Tamam", role: .cancel) {}
            } message: {
                if !failureDetail.isEmpty { Text(L10n.text(failureDetail)) }
            }
        }
    }
}
