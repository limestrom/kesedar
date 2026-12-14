import Foundation
import SwiftUI
import UIKit
import LocalAuthentication
import UniformTypeIdentifiers

struct NativeSnapshot: Codable {
    static let currentFile = "snapshot-v1.aesgcm"
    static let recoveryFile = "pre-restore-v1.aesgcm"
    var version = 1
    var entries: [Entry]
    var categories: [LedgerCategory]
    var goals: [NativeGoal]
    var widgets: [OverviewWidget]
    var theme: String
    var creditSettings: NativeCreditSettings?
    var widgetSizes: [OverviewWidget: OverviewSize]?
    var overviewOptions: OverviewOptions?
    var bankAccounts: [NativeBankAccount]?
    var shortcuts: [NativeShortcut]?
    var widgetColumns: [OverviewWidget: OverviewColumn]?
    var widgetRowStarts: Set<OverviewWidget>?
    var displayName: String?
    var homeDashboardLayout: KesedarHomeLayout?
    var interfaceLanguage: String?
    var defaultCurrency: String?
    var summaryCurrency: String? = nil
    // Only used by the local two-file restore journal, never required by legacy backups.
    var recoveryCommitID: UUID? = nil
    var categoryRules: [NativeCategoryRule]? = nil
    var periodStartDay: Int? = nil
    var walletPaymentMethods: [String]? = nil

    func renamingCards(_ names: [String: String], credit: NativeCreditSettings) throws -> Self {
        var revised = self
        var updated = credit
        // A rename is not a merge. Never retarget an existing card or an
        // unregistered card referenced by historical postings.
        let matches = Set(entries.compactMap(\.card).map(NativeCreditSettings.nameKey))
        for (old, new) in names.sorted(by: { $0.key < $1.key }) where old != new {
            if NativeCreditSettings.nameKey(old) != NativeCreditSettings.nameKey(new),
               matches.contains(NativeCreditSettings.nameKey(new)) { throw BackupError.format }
            try updated.renameCard(old, to: new)
        }
        revised.creditSettings = updated
        for i in revised.entries.indices {
            if let old = revised.entries[i].card, let new = names[old] { revised.entries[i].card = new }
        }
        if let old = revised.overviewOptions?.favoriteCard, let new = names[old] {
            revised.overviewOptions?.favoriteCard = new
        }
        try revised.validate()
        return revised
    }

    func removingEntry(_ id: UUID) throws -> Self {
        guard entries.contains(where: { $0.id == id }) else { throw CocoaError(.fileNoSuchFile) }
        var updated = self
        updated.entries.removeAll { $0.id == id }
        for index in updated.goals.indices { updated.goals[index].amounts[id] = nil }
        try updated.validate()
        return updated
    }

    func reorganizingCategory(_ id: UUID, to replacement: UUID?) throws -> Self {
        guard categories.contains(where: { $0.id == id }), replacement != id,
              replacement.map({ target in categories.contains { $0.id == target } }) ?? true
        else { throw BackupError.format }
        var next = self
        next.categories.removeAll { $0.id == id }
        for i in next.entries.indices where next.entries[i].categoryID == id {
            next.entries[i].categoryID = replacement
        }
        next.categoryRules = next.categoryRules?.compactMap { rule in
            guard rule.category == id else { return rule }
            guard let replacement else { return nil }
            var moved = rule; moved.category = replacement; return moved
        }
        next.overviewOptions?.remapCategory(id, to: replacement)
        return next
    }

    func removingGoal(_ id: UUID) throws -> Self {
        guard goals.contains(where: { $0.id == id }) else { throw BackupError.format }
        var next = self
        next.goals.removeAll { $0.id == id }
        if next.overviewOptions?.selectedGoal == id { next.overviewOptions?.selectedGoal = nil }
        if next.overviewOptions?.emergencyGoal == id { next.overviewOptions?.emergencyGoal = nil }
        return next
    }

    var accountingVersion: Int {
        if entries.contains(where: { $0.bookingStamp != nil || $0.repeatStamp != nil }) { return 9 }
        if creditSettings?.cards.values.contains(where: { $0.limitReading != nil }) == true { return 8 }
        if walletPaymentMethods != nil || entries.contains(where: { $0.walletMovement != nil || $0.receivingAccountID != nil }) ||
            (bankAccounts ?? []).contains(where: \.isWalletCash) { return 7 }
        if entries.contains(where: { $0.refundOf != nil || $0.monthlyRepeat != nil }) { return 6 }
        if entries.contains(where: { $0.cardPaymentSource != nil || $0.cashInstallmentTreatment != nil }) { return 5 }
        if (bankAccounts ?? []).contains(where: \.isArchived) ||
            (creditSettings?.cards.values.contains { $0.openingDebt != nil } ?? false) { return 4 }
        if (bankAccounts ?? []).contains(where: { $0.currency != NativeCurrency.primary }) ||
            !(overviewOptions?.foreignBudgets ?? [:]).isEmpty ||
            entries.contains(where: { !$0.isPrimaryCurrency && $0.cashAccountID != nil }) { return 3 }
        if entries.contains(where: { !$0.isPrimaryCurrency }) ||
            (shortcuts ?? []).contains(where: { $0.prefill.currency != NativeCurrency.primary }) { return 2 }
        return 1
    }

    func validate() throws {
        guard (1...9).contains(version), version >= accountingVersion, entries.count <= 50_000, categories.count <= 1_000, goals.count <= 500,
              Set(entries.map(\.id)).count == entries.count,
              Set(categories.map(\.id)).count == categories.count,
              Set(widgets).count == widgets.count, widgets.count <= OverviewWidget.allCases.count,
              ["Sistem", "Açık", "Koyu"].contains(theme),
              displayName.map({ !$0.isEmpty && $0.count <= 60 && $0.utf8.count <= 240 &&
                  $0.rangeOfCharacter(from: .controlCharacters) == nil }) ?? true else { throw BackupError.format }
        guard widgetSizes?.keys.allSatisfy(widgets.contains) ?? true,
              widgetColumns?.keys.allSatisfy(widgets.contains) ?? true,
              widgetRowStarts?.isSubset(of: Set(widgets)) ?? true else { throw BackupError.format }
        if let layout = homeDashboardLayout {
            let valid = Set(KesedarHomeLayout.standard.order)
            let order = Set(layout.order)
            guard order.count == layout.order.count, order.isSubset(of: valid),
                  layout.visible.isSubset(of: valid) else { throw BackupError.format }
        }
        guard interfaceLanguage.map({ selected in
            selected == L10n.system || L10n.supported.contains { $0.id == selected }
        }) ?? true, defaultCurrency.map({ NativeCurrency.supported.contains($0) }) ?? true,
              summaryCurrency.map({ NativeCurrency.supported.contains($0) }) ?? true,
              periodStartDay.map({ (1...31).contains($0) }) ?? true
        else { throw BackupError.format }
        if let methods = walletPaymentMethods {
            guard methods.count == Set(methods).count,
                  methods.allSatisfy({ NativeWalletMethod(rawValue: $0) != nil }) else { throw BackupError.format }
        }
        try creditSettings?.validate()
        try overviewOptions?.validate()
        let presetRows = shortcuts ?? []
        guard presetRows.count <= 20, Set(presetRows.map(\.id)).count == presetRows.count,
              presetRows.allSatisfy(\.isValid) else { throw BackupError.format }
        let validIDs = Set(categories.map(\.id))
        if let categoryRules {
            guard categoryRules.count <= 100, Set(categoryRules.map(\.id)).count == categoryRules.count,
                  Set(categoryRules.map { NativeCategoryRule.folded($0.pattern) }).count == categoryRules.count,
                  categoryRules.allSatisfy({ $0.valid && validIDs.contains($0.category) }) else { throw BackupError.format }
        }
        let accounts = bankAccounts ?? []
        guard Set(accounts.map(\.id)).count == accounts.count, accounts.count <= 100,
              accounts.allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 512 &&
                  NativeCurrency.supported.contains($0.currency) && (!$0.isWalletCash || $0.currency == "TRY") &&
                  $0.openingDate.timeIntervalSinceReferenceDate.isFinite &&
                  (-(99_999_999_999)...99_999_999_999).contains($0.opening ?? 0) })
        else { throw BackupError.format }
        let accountCurrencies = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.currency) })
        let accountsByID = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        guard entries.allSatisfy({ item in
            guard item.bookingStamp?.valid != false, item.repeatStamp?.valid != false,
                  item.repeatStamp == nil || (item.bookingStamp != nil && item.monthlyRepeat != nil),
                  item.bookingStamp == nil || item.monthlyRepeat == nil || item.repeatStamp != nil else { return false }
            if let movement = item.walletMovement {
                guard item.isPrimaryCurrency, !item.income, item.card == nil, item.categoryID == nil,
                      item.installments == nil, item.investment != true, item.cardPayment != true,
                      item.cardPaymentSource == nil, item.cashInstallmentTreatment == nil,
                      item.refundOf == nil, item.monthlyRepeat == nil, item.installmentOriginDay == nil,
                      let id = item.cashAccountID, let from = accountsByID[id], from.currency == item.currency else { return false }
                if movement == .atmWithdrawal {
                    guard let target = item.receivingAccountID, target != id,
                          let to = accountsByID[target], to.isWalletCash && !from.isWalletCash,
                          to.currency == from.currency else { return false }
                } else if !from.isWalletCash || item.receivingAccountID != nil { return false }
            } else if item.receivingAccountID != nil { return false }
            return NativeCurrency.supported.contains(item.currency) &&
            (item.isPrimaryCurrency || (version >= 2 && item.card == nil && !item.isCardPayment)) &&
            (1...99_999_999_999).contains(item.cents) && !item.title.isEmpty &&
            item.title.utf8.count <= 2_048 && (item.note?.utf8.count ?? 0) <= 8_192 && item.date.timeIntervalSinceReferenceDate.isFinite &&
            (item.categoryID.map { validIDs.contains($0) } ?? true) &&
            (item.cashAccountID.map { accountCurrencies[$0] == item.currency && (!item.isExpense || item.card == nil) } ?? true) &&
            (item.installments.map { (1...36).contains($0) && item.isExpense } ?? true) &&
            (item.cardPayment != true || (item.isCardPayment && item.card != nil)) &&
            item.hasValidFundingMetadata
        }), categories.allSatisfy({ !$0.name.isEmpty && $0.name.utf8.count <= 512 }),
            goals.allSatisfy({ (1...99_999_999_999).contains($0.target) && $0.title.utf8.count <= 2_048 })
        else { throw BackupError.format }
        try GoalRules.validate(goals, entries: entries.filter(\.isPrimaryCurrency))
        try NativeLedgerPostings.validate(entries)
    }

    func withWidgetLayout(_ order: [OverviewWidget], sizes: [OverviewWidget: OverviewSize],
                          columns: [OverviewWidget: OverviewColumn], rowStarts: Set<OverviewWidget>? = nil) -> NativeSnapshot {
        var updated = self
        var seen = Set<OverviewWidget>()
        updated.widgets = order.filter { $0.rawValue != "Ortak kredi kartı limiti" && seen.insert($0).inserted }
        updated.widgetSizes = sizes.filter { seen.contains($0.key) && $0.key.supportedSizes.contains($0.value) }
        updated.widgetColumns = columns.filter {
            seen.contains($0.key) && $0.value != .automatic &&
                OverviewGrid.size($0.key, sizes: updated.widgetSizes ?? [:]) == .small
        }
        let starts = (rowStarts ?? widgetRowStarts ?? []).intersection(seen)
        updated.widgetRowStarts = starts.isEmpty ? nil : starts
        return updated
    }

    func normalizingWidgetLayout() -> NativeSnapshot {
        withWidgetLayout(widgets, sizes: widgetSizes ?? [:], columns: widgetColumns ?? [:])
    }

    static func decode(_ data: Data) throws -> NativeSnapshot {
        let value = try JSONDecoder().decode(Self.self, from: data)
        try value.validate()
        return value
    }
}

let nativeBackupType = UTType(exportedAs: "local.kesedar.encrypted-backup", conformingTo: .data)

enum NativeLedgerPostings {
    // All user insertion paths and generated occurrences pass through saveEntries.
    // Reordering or editing a pre-v9 row must never assign it a new civil date.
    static func stampChanges(_ rows: [Entry], previous: [Entry], calendar: Calendar = .current) -> [Entry] {
        let zone = calendar.timeZone
        var result = rows
        var byID: [UUID: Int]?
        for i in rows.indices {
            let old: Entry?
            if previous.indices.contains(i), previous[i].id == rows[i].id {
                old = previous[i]
            } else if i >= previous.count && rows.count > previous.count && byID == nil {
                old = nil
            } else {
                if byID == nil { byID = Dictionary(previous.indices.map { (previous[$0].id, $0) }, uniquingKeysWith: { a, _ in a }) }
                old = byID?[rows[i].id].map { previous[$0] }
            }
            guard old == nil || old?.bookingStamp != nil else { continue }
            if let old, old == rows[i] { continue }
            result[i].bookingStamp = old?.date == rows[i].date ? old?.bookingStamp : .init(rows[i].date, zone: zone)
            result[i].repeatStamp = rows[i].monthlyRepeat.map { .init($0.next, zone: zone) }
        }
        return result
    }

    static func localized(_ rows: [Entry], calendar: Calendar = .current) -> [Entry] {
        let zone = calendar.timeZone
        var result = rows
        for i in rows.indices {
            guard let stamp = rows[i].bookingStamp else { continue }
            let date = stamp.projected(in: zone)
            if date != rows[i].date { result[i].date = date }
            if let cursor = rows[i].repeatStamp {
                result[i].monthlyRepeat?.next = cursor.projected(in: zone)
            }
        }
        return result
    }

    private static func orderedRefund(_ refund: Entry, _ purchase: Entry) -> Bool {
        if let a = refund.bookingStamp, let b = purchase.bookingStamp {
            return a.wallTime >= b.wallTime
        }
        return (refund.bookingStamp?.instant ?? refund.date) >= (purchase.bookingStamp?.instant ?? purchase.date)
    }

    static func refundable(_ purchase: Entry, entries: [Entry]) -> Int64 {
        guard purchase.isExpense, purchase.card != nil, purchase.isPrimaryCurrency else { return 0 }
        return max(0, purchase.cents - entries.lazy.filter { $0.refundOf == purchase.id }.reduce(0) { $0 + $1.cents })
    }

    static func validate(_ entries: [Entry]) throws {
        guard entries.contains(where: { $0.isCardRefund || $0.monthlyRepeat != nil }) else { return }
        let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var credits: [UUID: Int64] = [:]
        for row in entries {
            if let plan = row.monthlyRepeat {
                guard row.canRepeatMonthly, (1...31).contains(plan.day),
                      plan.next.timeIntervalSinceReferenceDate.isFinite, plan.next > row.date
                else { throw BackupError.format }
            }
            guard let source = row.refundOf else { continue }
            let combined = (credits[source] ?? 0) + row.cents
            guard let purchase = byID[source], purchase.isExpense, row.cents > 0, combined <= purchase.cents,
                  row.isPrimaryCurrency, row.currency == purchase.currency, row.card != nil, row.card == purchase.card,
                  orderedRefund(row, purchase), row.cashAccountID == nil, row.categoryID == nil, !row.income,
                  row.investment != true, row.cardPayment != true, row.installments == nil, row.monthlyRepeat == nil,
                  row.cardPaymentSource == nil, row.cashInstallmentTreatment == nil
            else { throw BackupError.format }
            credits[source] = combined
        }
    }

    static func due(in entries: [Entry], archivedAccounts: Set<UUID> = [], now: Date = .now,
                    calendar: Calendar = .current) -> [Entry]? {
        let today = calendar.startOfDay(for: now)
        guard entries.count < 50_000, entries.contains(where: { ($0.monthlyRepeat?.next ?? .distantFuture) <= today })
        else { return nil }
        var updated = entries
        var capacity = min(240, 50_000 - entries.count)
        var changed = false
        let scheduled = entries.indices.filter { entries[$0].monthlyRepeat != nil }
            .sorted { entries[$0].monthlyRepeat!.next < entries[$1].monthlyRepeat!.next }
        for i in scheduled {
            guard capacity > 0, var plan = updated[i].monthlyRepeat, updated[i].canRepeatMonthly else { continue }
            let blocked = updated[i].cashAccountID.map(archivedAccounts.contains) ?? false
            if blocked, plan.next <= today,
               let first = NativeMonthlyRepeat.date(in: today, day: plan.day, calendar: calendar),
               let future = first <= today ? NativeMonthlyRepeat.date(in: today, day: plan.day, offset: 1, calendar: calendar) : first {
                plan.next = future
                changed = true
            }
            while !blocked, capacity > 0, plan.next <= today {
                guard let next = NativeMonthlyRepeat.date(in: plan.next, day: plan.day, offset: 1, calendar: calendar),
                      next > plan.next else { break }
                var copy = updated[i]
                copy.id = UUID()
                copy.date = plan.next
                copy.monthlyRepeat = nil
                copy.bookingStamp = .init(plan.next, zone: calendar.timeZone)
                copy.repeatStamp = nil
                updated.append(copy)
                plan.next = next
                capacity -= 1
                changed = true
            }
            updated[i].monthlyRepeat = plan
            if updated[i].bookingStamp != nil { updated[i].repeatStamp = .init(plan.next, zone: calendar.timeZone) }
        }
        return changed ? updated : nil
    }
}

struct NativeRefundForm: View {
    @Environment(\.dismiss) private var dismiss
    let purchase: Entry
    let remaining: Int64
    let hidden: Bool
    let save: (Int64, Date) throws -> Void
    @State private var raw = ""
    @State private var date = Date.now
    @State private var failed = false

    private var cents: Int64? { NativeCurrency.parsed(raw, purchase.currency) }
    private var valid: Bool { cents.map { $0 <= remaining } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent(purchase.title, value: purchase.card ?? "")
                    LabeledContent(L10n.text("İade edilebilir"), value: NativeCurrency.display(remaining, purchase.currency, hidden: hidden))
                    TextField(L10n.text("İade tutarı"), text: $raw).keyboardType(.decimalPad)
                        .accessibilityIdentifier("native-refund-amount")
                    DatePicker("Tarih", selection: $date,
                               in: Calendar.current.startOfDay(for: purchase.date)...Date.now, displayedComponents: .date)
                } footer: {
                    Text(L10n.text("Kartındaki iade yansıdığı gün ekle. Kart borcu azalır; banka hesabına gelir eklenmez."))
                }
            }.navigationTitle(L10n.text("Kart iadesi")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") {
                            guard let cents, valid else { return }
                            do { try save(cents, date); dismiss() } catch { failed = true }
                        }.disabled(!valid)
                    }
                }
                .alert(L10n.text("Kart iadesi kaydedilemedi."), isPresented: $failed) { Button("Tamam", role: .cancel) {} }
        }
    }
}

enum NativePortableSnapshot {
    private enum Record: UInt8 {
        case header = 1, entry, goal, allocation
    }
    private struct Header: Codable {
        var snapshot: NativeSnapshot
        let entryCount: Int
        let goalCount: Int
    }
    private struct Goal: Codable {
        var data: NativeGoal
        let allocationCount: Int
    }
    private struct Allocation: Codable {
        var entryID: UUID
        var cents: Int64
    }

    static func write(_ snapshot: NativeSnapshot, password: String, to url: URL) throws {
        try snapshot.validate()
        var metadata = snapshot
        metadata.recoveryCommitID = nil
        metadata.entries = []
        metadata.goals = []
        let encoder = JSONEncoder()
        try BackupCodec.writeStream(to: url, password: password) { append in
            func encode<T: Encodable>(_ value: T, as kind: Record) throws {
                try append(Data([kind.rawValue]) + encoder.encode(value))
            }
            try encode(Header(snapshot: metadata, entryCount: snapshot.entries.count, goalCount: snapshot.goals.count), as: .header)
            for item in snapshot.entries { try encode(item, as: .entry) }
            for item in snapshot.goals {
                var bare = item
                bare.amounts = [:]
                try encode(Goal(data: bare, allocationCount: item.amounts.count), as: .goal)
                for (id, cents) in item.amounts {
                    try encode(Allocation(entryID: id, cents: cents), as: .allocation)
                }
            }
        }
    }

    static func read(_ url: URL, password: String) throws -> NativeSnapshot {
        let decoder = JSONDecoder()
        var result: NativeSnapshot?
        var expectedEntries = 0, expectedGoals = 0, pendingAllocations = 0
        let legacy = try BackupCodec.readStream(from: url, password: password) { data in
            guard let byte = data.first, let type = Record(rawValue: byte) else { throw BackupError.format }
            let payload = Data(data.dropFirst())
            switch type {
            case .header:
                guard result == nil else { throw BackupError.format }
                let header = try decoder.decode(Header.self, from: payload)
                guard header.snapshot.entries.isEmpty, header.snapshot.goals.isEmpty,
                      (0...50_000).contains(header.entryCount), (0...500).contains(header.goalCount)
                else { throw BackupError.format }
                result = header.snapshot
                result?.entries.reserveCapacity(header.entryCount)
                result?.goals.reserveCapacity(header.goalCount)
                expectedEntries = header.entryCount; expectedGoals = header.goalCount
            case .entry:
                guard let count = result?.entries.count, count < expectedEntries, result?.goals.isEmpty == true
                else { throw BackupError.format }
                result?.entries.append(try decoder.decode(Entry.self, from: payload))
            case .goal:
                guard let count = result?.goals.count, count < expectedGoals, result?.entries.count == expectedEntries,
                      pendingAllocations == 0 else { throw BackupError.format }
                let goal = try decoder.decode(Goal.self, from: payload)
                guard goal.data.amounts.isEmpty, (0...expectedEntries).contains(goal.allocationCount)
                else { throw BackupError.format }
                result?.goals.append(goal.data)
                pendingAllocations = goal.allocationCount
            case .allocation:
                guard let count = result?.goals.count, count > 0, pendingAllocations > 0 else { throw BackupError.format }
                let item = try decoder.decode(Allocation.self, from: payload)
                guard result?.goals[count - 1].amounts[item.entryID] == nil else { throw BackupError.format }
                result?.goals[count - 1].amounts[item.entryID] = item.cents
                pendingAllocations -= 1
            }
        }
        if let legacy { return try NativeSnapshot.decode(legacy) }
        guard let result, result.entries.count == expectedEntries, result.goals.count == expectedGoals,
              pendingAllocations == 0 else { throw BackupError.format }
        try result.validate()
        return result
    }
}

private enum NativeBackupStaging {
    private static let baseFolder: Result<URL, Error> = Result {
        let dir = URL.temporaryDirectory.appendingPathComponent("KesedarPortableBackups", isDirectory: true)
        let fm = FileManager.default
        // iOS has one app process per sandbox. Clean abandoned stages once,
        // before this process has handed any URLs to a Files picker.
        do { try fm.removeItem(at: dir) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                               attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }

    static func url() throws -> URL {
        let dir = try baseFolder.get()
        let fm = FileManager.default
        let operation = dir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: operation, withIntermediateDirectories: false,
                               attributes: [.protectionKey: FileProtectionType.complete])
        let name = "Kesedar-yedek-" + Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))
        return operation.appendingPathComponent(name + ".kesedar")
    }

    static func remove(_ url: URL?) {
        guard let url, url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "KesedarPortableBackups"
        else { return }
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static func readCoordinated(_ url: URL, to destination: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Void, Error>?
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readable in
            result = Result { try BackupCodec.stageEncrypted(from: readable, to: destination) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw BackupError.format }
        try result.get()
    }
}

private struct NativeBackupExportPicker: UIViewControllerRepresentable {
    let url: URL
    let completed: (Bool) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let view = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        view.delegate = context.coordinator
        return view
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let completed: (Bool) -> Void
        init(completed: @escaping (Bool) -> Void) { self.completed = completed }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completed(!urls.isEmpty)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completed(false) }
    }
}

struct NativeBackupScreen: View {
    enum Mode { case importBackup, exportBackup }
    let mode: Mode
    let snapshot: NativeSnapshot
    let onRestore: (NativeSnapshot) throws -> Void
    var onExport: ((Double) -> Void)? = nil
    @State private var password = ""
    @State private var confirmation = ""
    @State private var preview: NativeSnapshot?
    @State private var incoming: URL?
    @State private var outgoing: URL?
    @State private var exporting = false
    @State private var exportSettled = false
    @State private var importing = false
    @State private var restoring = false
    @State private var busy = false
    @State private var notice = ""
    @State private var operationID = UUID()
    @State private var worker: Task<Void, Never>?
    @Environment(\.scenePhase) private var scenePhase

    private static let restoreTitle = "Şifreli yedekten geri yükle"
    private var passwordTooLong: Bool { password.utf8.count > BackupCodec.maximumPasswordBytes }
    private var confirmationTooLong: Bool { confirmation.utf8.count > BackupCodec.maximumPasswordBytes }

    private func passwordMessage(_ message: String, id: String) -> some View {
        Text(message)
            .font(KesedarTypography.body(.caption))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var passwordLengthLimitMessage: String {
        L10n.interpolate("Parola en fazla {0} bayt olabilir. Daha kısa bir parola gir.",
                         [String(BackupCodec.maximumPasswordBytes)])
    }

    var body: some View {
        Form {
            if let preview {
                Section("Yedek önizlemesi") {
                    LabeledContent("İşlemler", value: String(preview.entries.count))
                    LabeledContent("Kategoriler", value: String(preview.categories.count))
                    LabeledContent("Birikim hedefleri", value: String(preview.goals.count))
                    Button("Geri yükle", role: .destructive) { restoring = true }
                    Button("İptal") { clear() }
                }
            } else if incoming != nil {
                Section("Yedeği aç") {
                    MobileField(title: "Yedek parolası") { SecureField("Parolayı gir", text: $password) }
                    if passwordTooLong {
                        passwordMessage(passwordLengthLimitMessage, id: "native-backup-password-too-long")
                    }
                    if !notice.isEmpty {
                        passwordMessage(L10n.text(notice), id: "native-backup-password-read-error")
                    }
                    Button("Önizle", action: unlock).disabled(password.isEmpty || passwordTooLong || busy)
                    Button("İptal") { clear() }.disabled(busy)
                }
            } else if mode == .exportBackup {
                Section("Şifreli yedek oluştur") {
                    MobileField(title: "Parola (en az 12 karakter)") { SecureField("Parolayı gir", text: $password) }
                    if passwordTooLong {
                        passwordMessage(passwordLengthLimitMessage, id: "native-backup-password-too-long")
                    } else if !password.isEmpty && password.count < BackupCodec.minimumPasswordCharacters {
                        passwordMessage(L10n.interpolate("Parola en az {0} karakter olmalı.",
                                                         [String(BackupCodec.minimumPasswordCharacters)]),
                                        id: "native-backup-password-too-short")
                    }
                    MobileField(title: "Parola tekrarı") { SecureField("Parolayı tekrar gir", text: $confirmation) }
                    if confirmationTooLong {
                        passwordMessage(passwordLengthLimitMessage, id: passwordTooLong
                                        ? "native-backup-confirmation-too-long" : "native-backup-password-too-long")
                    } else if !confirmation.isEmpty && password != confirmation {
                        passwordMessage(L10n.text("Parolalar eşleşmiyor."), id: "native-backup-password-mismatch")
                    }
                    Button("Şifreli yedeği Dosyalar’a kaydet", action: export)
                        .disabled(!BackupCodec.acceptsNewPassword(password) || password != confirmation || busy)
                    Text(L10n.text("Uzun ve benzersiz bir parola seç. Kesedar kaybolan yedek parolasını sıfırlayamaz."))
                        .font(KesedarTypography.body(.caption))
                    Text("Dosyalar açıldığında Konumlar → iCloud Drive’ı seç. Yedeği açmak için bu parola gerekir; Kesedar parolayı saklamaz. Otomatik eşitleme yapılmaz.").font(KesedarTypography.body(.caption))
                }
            } else {
                Section(L10n.text(Self.restoreTitle)) {
                    Button("Şifreli yedek seç") { importing = true }.disabled(busy)
                        .accessibilityIdentifier("native-import-choose-backup")
                    Text("Dosyalar’da iCloud Drive’ı ya da iPhone’umda konumunu açıp .kesedar dosyanı seç. Excel dosyaları rapordur ve yedek olarak içe aktarılmaz.").font(KesedarTypography.body(.caption))
                }
            }
            if busy { ProgressView("İşleniyor") }
            if (incoming == nil || preview != nil), !notice.isEmpty {
                Text(L10n.text(notice)).accessibilityAddTraits(.updatesFrequently)
            }
        }
        .navigationTitle(L10n.text(mode == .importBackup ? Self.restoreTitle : "Şifreli yedek"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .sheet(isPresented: $exporting, onDismiss: cleanOutgoing) {
            if let outgoing {
                VStack(spacing: 0) {
                    NativeBackupExportPicker(url: outgoing, completed: finishExport)
                    Divider()
                    Button { finishExport(saved: false) } label: {
                        Text(L10n.text("İptal")).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    }.accessibilityIdentifier("native-backup-export-cancel")
                        .padding(.horizontal, 16).padding(.bottom, 20)
                }.interactiveDismissDisabled(true)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [nativeBackupType]) { result in
            switch result {
            case .success(let url): stageIncoming(url)
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    notice = "Yedek dosyası açılamadı. iCloud Drive’da dosyanın indirildiğini kontrol et."
                }
            }
        }
        .confirmationDialog("Yedeği geri yükle?", isPresented: $restoring, titleVisibility: .visible) {
            Button("Mevcut kayıtları yedekle değiştir", role: .destructive, action: restore)
            Button("İptal", role: .cancel) {}
        } message: {
            Text("Bu cihazdaki mevcut kayıtların şifreli bir öncesi kopyası korunur.")
        }
        .task {
            #if targetEnvironment(simulator)
            if mode == .importBackup, Bundle.main.bundleIdentifier == "local.kesedar.rc55.restoreqa",
               ProcessInfo.processInfo.arguments.contains("--qa-rc55-recovery-fixture") {
                let sample = URL.temporaryDirectory.appendingPathComponent("Kesedar-RC55-synthetic.kesedar")
                if FileManager.default.fileExists(atPath: sample.path) { incoming = sample }
            }
            #endif
        }
        .onDisappear {
            password = ""; confirmation = ""
            if !importing && !exporting {
                operationID = UUID()
                worker?.cancel(); worker = nil
                clear(); cleanOutgoing(); busy = false
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { password = ""; confirmation = "" }
        }
    }

    private func finishExport(saved: Bool) {
        guard !exportSettled else { return }
        exportSettled = true
        if let timestamp = KesedarFirstBackup.exportTimestamp(saved: saved) { onExport?(timestamp) }
        notice = saved ? "Şifreli yedek kaydedildi." : ""
        exporting = false
    }

    private func clear() {
        NativeBackupStaging.remove(incoming)
        password = ""; confirmation = ""; preview = nil; incoming = nil; notice = ""
    }

    private func cleanOutgoing() {
        NativeBackupStaging.remove(outgoing)
        outgoing = nil
    }

    private func stageIncoming(_ selected: URL) {
        busy = true; notice = ""
        let request = UUID()
        operationID = request
        worker = Task {
            defer { if operationID == request { busy = false } }
            do {
                let staged = try await Self.detached {
                    let path = try NativeBackupStaging.url()
                    do {
                        try NativeBackupStaging.readCoordinated(selected, to: path)
                        return path
                    } catch {
                        NativeBackupStaging.remove(path)
                        throw error
                    }
                }
                guard operationID == request else { NativeBackupStaging.remove(staged); return }
                clear()
                incoming = staged
            } catch {
                guard operationID == request else { return }
                notice = errorNotice(error, defaultText: "Yedek dosyası açılamadı. iCloud Drive’da dosyanın indirildiğini kontrol et.")
            }
        }
    }

    private func export() {
        guard !busy, BackupCodec.acceptsNewPassword(password), password == confirmation else { return }
        let secret = password, captured = snapshot
        password = ""; confirmation = ""; notice = ""; busy = true
        let request = UUID()
        operationID = request
        worker = Task {
            defer { if operationID == request { busy = false } }
            do {
                let staged = try await Self.detached {
                    let path = try NativeBackupStaging.url()
                    do {
                        try NativePortableSnapshot.write(captured, password: secret, to: path)
                        return path
                    } catch {
                        NativeBackupStaging.remove(path)
                        throw error
                    }
                }
                guard operationID == request else { NativeBackupStaging.remove(staged); return }
                outgoing = staged
                exportSettled = false
                exporting = true
            } catch {
                guard operationID == request else { return }
                notice = errorNotice(error, defaultText: "Şifreli yedek oluşturulamadı.")
            }
        }
    }

    private func unlock() {
        guard let incoming, !busy, !password.isEmpty, !passwordTooLong else { return }
        let secret = password
        password = ""; notice = ""; busy = true
        let request = UUID()
        operationID = request
        worker = Task {
            defer { if operationID == request { busy = false } }
            do {
                let loaded = try await Self.detached { try NativePortableSnapshot.read(incoming, password: secret) }
                guard operationID == request else { return }
                preview = loaded
            } catch {
                guard operationID == request else { return }
                notice = errorNotice(error, defaultText: "Parola yanlış veya bu SwiftUI sürümünün yedek dosyası geçersiz.", readingPassword: true)
            }
        }
    }

    private nonisolated static func detached<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached { try work() }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private func errorNotice(_ error: Error, defaultText: String, readingPassword: Bool = false) -> String {
        if (error as? CocoaError)?.code == .fileWriteOutOfSpace { return "Yedek için yeterli cihaz alanı yok." }
        switch error as? BackupError {
        case .capacity: return "Yedek dosyası desteklenen boyutu aşıyor."
        case .storage: return "Yedek dosyası hazırlanamadı. Cihazdaki boş alanı kontrol et."
        case .password where !readingPassword: return "Yedek parolası geçersiz. Daha kısa, en az 12 karakterlik bir parola kullan."
        case .format where !readingPassword && mode == .importBackup: return "Bu dosya geçerli bir Kesedar yedeği değil."
        default: return defaultText
        }
    }

    private func restore() {
        guard let preview else { return }
        do {
            try onRestore(preview)
            clear()
            notice = "Şifreli yedek geri yüklendi."
        } catch { notice = "Geri yüklenemedi. Mevcut kayıtlar korunuyor." }
    }
}

// MARK: - Local privacy controls

enum KesedarPrivacy {
    static let widgetKey = "kesedar.privacy.widgetAmounts.v2"
    static let lockKey = "kesedar.privacy.appLock.v1"
    static let switcherKey = "kesedar.privacy.switcher.v1"
    static let delayKey = "kesedar.privacy.lockDelay.v1"

    static var canAuthenticate: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
    }

    static func authenticate(using context: LAContext) async -> Bool {
        #if targetEnvironment(simulator)
        // The simulated response is intentionally unavailable on physical devices.
        if let mode = ProcessInfo.processInfo.arguments.first(where: { $0.hasPrefix("--qa-auth-result=") }) {
            let receipt = URL.temporaryDirectory.appendingPathComponent("kesedar-auth-requests")
            let attempts = (try? String(contentsOf: receipt, encoding: .utf8)).flatMap(Int.init) ?? 0
            try? String(attempts + 1).write(to: receipt, atomically: true, encoding: .utf8)
            try? await Task.sleep(for: .milliseconds(350))
            return mode == "--qa-auth-result=success" || (mode == "--qa-auth-result=retry" && attempts % 2 == 1)
        }
        #endif
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
            localizedReason: L10n.text("Kesedar’daki finans kayıtlarını aç."))) == true
    }
}

/// Any currently presented app sheet is covered as well as the dashboard.
/// The UIKit notification handler runs before iOS takes the app-switcher image.
struct KesedarSnapshotShield: UIViewRepresentable {
    @Environment(\.scenePhase) private var phase

    func makeUIView(context: Context) -> ShieldAnchor { ShieldAnchor() }
    func updateUIView(_ view: ShieldAnchor, context: Context) {
        // Observe SwiftUI activation as a second path if the UIKit event arrived
        // before this anchor was attached. UIKit still decides whether it is safe.
        if phase == .active { view.reconcileActiveWindow() }
    }

    final class ShieldAnchor: UIView {
        private weak var coveredWindow: UIWindow?
        private weak var shield: UIView?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            let notifications = NotificationCenter.default
            notifications.addObserver(self, selector: #selector(hideScene), name: UIScene.willDeactivateNotification, object: nil)
            notifications.addObserver(self, selector: #selector(hideScene), name: UIScene.didEnterBackgroundNotification, object: nil)
            notifications.addObserver(self, selector: #selector(showScene), name: UIScene.didActivateNotification, object: nil)
        }
        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Not supported") }
        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let window else { return }
            if !shouldCover || window.windowScene?.activationState == .foregroundActive {
                reconcileActiveWindow()
            } else {
                cover(window)
            }
        }
        func reconcileActiveWindow() {
            guard let window, window === coveredWindow,
                  window.windowScene?.activationState == .foregroundActive else { return }
            removeCover()
        }
        private var shouldCover: Bool {
            let prefs = UserDefaults.standard
            return prefs.bool(forKey: KesedarPrivacy.lockKey) || (prefs.object(forKey: KesedarPrivacy.switcherKey) as? Bool ?? true)
        }
        @objc private func hideScene(_ notification: Notification) {
            guard let window, let scene = notification.object as? UIScene, scene === window.windowScene else { return }
            if shouldCover { cover(window) } else { removeCover() }
        }
        @objc private func showScene(_ notification: Notification) {
            guard let scene = notification.object as? UIScene, scene === coveredWindow?.windowScene else { return }
            removeCover()
        }
        private func removeCover() {
            shield?.removeFromSuperview()
            shield = nil
            coveredWindow = nil
        }
        private func cover(_ window: UIWindow) {
            if let shield, coveredWindow === window, shield.superview === window {
                window.bringSubviewToFront(shield)
                return
            }
            removeCover()
            let overlay = UIView(frame: window.bounds)
            overlay.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.backgroundColor = .black
            overlay.isOpaque = true
            overlay.accessibilityIdentifier = "kesedar-app-switcher-shield"
            overlay.accessibilityViewIsModal = true
            overlay.isUserInteractionEnabled = true
            let brand = UILabel()
            brand.font = NativeTypeface.names[5].flatMap { UIFont(name: $0, size: 28) }.map { UIFontMetrics(forTextStyle: .title1).scaledFont(for: $0) } ?? .preferredFont(forTextStyle: .title1).withTraits(.traitBold)
            brand.text = "Kesedar"
            brand.textColor = .white
            brand.translatesAutoresizingMaskIntoConstraints = false
            overlay.addSubview(brand)
            NSLayoutConstraint.activate([brand.centerXAnchor.constraint(equalTo: overlay.centerXAnchor),
                                         brand.centerYAnchor.constraint(equalTo: overlay.centerYAnchor)])
            window.addSubview(overlay)
            coveredWindow = window
            shield = overlay
        }
    }
}

private extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: pointSize)
    }
}

/// Present above sheets and full-screen covers without replacing their SwiftUI state.
private struct KesedarLockWindow: UIViewRepresentable {
    var locked: Bool
    var screen: AnyView

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) {
        view.locked = locked
        view.screen = screen
        view.reconcile()
    }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.dismiss() }

    final class Anchor: UIView {
        var locked = false
        var screen = AnyView(EmptyView())
        private var lockWindow: UIWindow?
        private var host: UIHostingController<AnyView>?
        private weak var source: UIWindow?
        private var sourceAccessibilityHidden = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            reconcile()
        }

        func reconcile() {
            guard locked, let window, let scene = window.windowScene else { dismiss(); return }
            if source !== window { dismiss() }
            if let host {
                host.rootView = screen
                return
            }

            // Keep the underlying view tree (including drafts) in memory without
            // exposing it to touch, VoiceOver, the app switcher or keyboard input.
            let controller = UIHostingController(rootView: screen)
            controller.view.backgroundColor = .systemBackground
            controller.view.accessibilityViewIsModal = true
            let overlay = UIWindow(windowScene: scene)
            overlay.windowLevel = .normal + 1
            overlay.rootViewController = controller
            source = window
            sourceAccessibilityHidden = window.accessibilityElementsHidden
            window.endEditing(true)
            window.accessibilityElementsHidden = true
            host = controller
            lockWindow = overlay
            overlay.isHidden = false
            UIAccessibility.post(notification: .screenChanged, argument: controller.view)
        }

        func dismiss() {
            lockWindow?.isHidden = true
            lockWindow?.rootViewController = nil
            lockWindow = nil
            host = nil
            if let source {
                source.accessibilityElementsHidden = sourceAccessibilityHidden
                UIAccessibility.post(notification: .screenChanged, argument: nil)
            }
            source = nil
        }
    }
}

struct KesedarPrivacyGate<Content: View>: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage(KesedarPrivacy.lockKey) private var enabled = false
    @AppStorage(KesedarPrivacy.delayKey) private var lockDelay = 0
    @State private var backgroundedAt: ContinuousClock.Instant?
    @State private var authenticated = false
    @State private var mounted = false
    @State private var authenticating = false
    @State private var failed = false
    @State private var epoch = UUID()
    @State private var attemptedAutomatically: UUID?
    @State private var contextInUse: LAContext?
    let content: () -> Content

    private var shouldStartAutomatically: Bool {
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--qa-lock-manual") { return false }
        #endif
        return enabled && !authenticated && phase == .active && attemptedAutomatically != epoch
    }

    private func unlock() {
        guard enabled, !authenticated, !authenticating, phase == .active else { return }
        let request = epoch
        attemptedAutomatically = request
        let context = LAContext()
        contextInUse = context
        authenticating = true
        failed = false
        Task {
            let ok = await KesedarPrivacy.authenticate(using: context)
            guard request == epoch else { return }
            contextInUse = nil
            authenticating = false
            if phase != .background, ok { authenticated = true }
            else { failed = true }
        }
    }

    private var locked: Bool { enabled && !authenticated }

    private var lockScreen: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.fill").font(.largeTitle).accessibilityHidden(true)
            Text(L10n.text("Kesedar kilitli")).font(KesedarTypography.heading(.title, weight: .bold))
            Button(action: unlock) {
                Text(L10n.text("Kilidi aç"))
            }
            .buttonStyle(.borderedProminent)
            .disabled(authenticating)
            .accessibilityIdentifier("kesedar-unlock")
            if failed {
                Text(L10n.text("Kimlik doğrulanamadı. Cihaz parolanı kontrol edip tekrar dene."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(30).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .accessibilityIdentifier("kesedar-lock-screen")
    }

    var body: some View {
        Group {
            if mounted || !locked {
                content()
                    .opacity(locked ? 0 : 1)
                    .allowsHitTesting(!locked)
                    .accessibilityHidden(locked)
            } else {
                lockScreen
            }
        }
        .background { KesedarSnapshotShield().accessibilityHidden(true) }
        .background { KesedarLockWindow(locked: locked && mounted, screen: AnyView(lockScreen)).accessibilityHidden(true) }
        .onChange(of: locked, initial: true) { _, value in
            if !value { mounted = true }
        }
        .task(id: shouldStartAutomatically) {
            guard shouldStartAutomatically else { return }
            // Wait for the application window to be active and attached before
            // handing the screen to the system authentication prompt.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard !Task.isCancelled, shouldStartAutomatically else { return }
            unlock()
        }
        .onChange(of: phase) { _, value in
            if value == .background, enabled {
                backgroundedAt = ContinuousClock().now
                if !authenticated || lockDelay == 0 { invalidateSession() }
            } else if value == .active, let moment = backgroundedAt {
                backgroundedAt = nil
                if !UIApplication.shared.isProtectedDataAvailable ||
                    KesedarLockPolicy.expired(elapsed: moment.duration(to: ContinuousClock().now), configured: lockDelay) { invalidateSession() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            if enabled { invalidateSession() }
        }
        .onChange(of: enabled) { _, _ in
            backgroundedAt = nil
            invalidateSession()
        }
    }

    private func invalidateSession() {
        epoch = UUID()
        contextInUse?.invalidate()
        contextInUse = nil
        authenticated = false
        authenticating = false
        failed = false
    }
}

struct KesedarPrivacyPolicyView: View {
    private var isTurkish: Bool { L10n.resolve(L10n.currentSelection).id == "tr" }
    var body: some View {
        List {
            if let url = URL(string: "https://kesedar-gizlilik.tumuyakreb.chatgpt.site") {
                Link(L10n.text("Web’de gizlilik politikasını aç"), destination: url)
                    .accessibilityIdentifier("kesedar-privacy-web-link")
            }
            ForEach(Array((isTurkish ? KesedarPrivacyPolicy.tr : KesedarPrivacyPolicy.en).enumerated()), id: \.offset) { _, item in
                Section {
                    Text(verbatim: item.1)
                        .textSelection(.enabled)
                } header: {
                    Text(verbatim: item.0)
                }
            }
        }
        .navigationTitle(L10n.text("Gizlilik politikası"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .accessibilityIdentifier("kesedar-privacy-policy")
    }
}

enum KesedarPrivacyPolicy {
    static let tr: [(String, String)] = [
        ("Kesedar iPhone ve iPad uygulaması", "Bu politika Kesedar’ın yerel iPhone ve iPad uygulaması ile ana ekran widget’ı için geçerlidir. Uygulama bir banka, ödeme veya yatırım hizmeti değildir."),
        ("Hangi veriler işlenir?", "Kesedar; elle eklediğin işlem, kart adı ve limit, hesap, bütçe, hedef, not ve isteğe bağlı profil adını cihazda işler. Kart numarası, CVV veya banka giriş bilgisi istemez. Kesedar hesap açtırmaz; uygulamada reklam, analiz veya takip SDK’sı yoktur. Finans kayıtların Kesedar’a ya da reklamcılara gönderilmez."),
        ("Cihazda saklama", "Finans kayıtları şifreli olarak cihazda saklanır. Şifreleme anahtarı, bu cihaza bağlı Apple Anahtar Zinciri’nde tutulur. İsteğe bağlı uygulama kilidinde kimlik doğrulamayı iOS yapar; Kesedar Face ID verilerini veya cihaz parolanı almaz."),
        ("Widget ve ekran gizliliği", "Widget’ta tutar göstermek başlangıçta kapalıdır. Açarsan widget yalnızca aylık TL özeti ve buna ilişkin toplamları alır, işlem listesi veya şifreleme anahtarı almaz. İzin verirsen widget özeti, iPhone’un kilidi açıkken Kesedar ayrıca kilitli olsa bile görülebilir. Uygulamada tutarları gizlersen widget’a tutar verilmez. Uygulama, arka plana geçtiğinde çoklu görev ekranı için finans görünümünün üstünü örter."),
        ("Dosyalar, yedek ve paylaşım", "Şifreli yedek veya şifresiz Excel dosyası yalnızca sen dışa aktardığında oluşturulur. Kaydetme yerini ve paylaşımı sen seçersin. iCloud Drive gibi bir konum seçersen sağlayıcının koşulları uygulanır; Kesedar otomatik eşitleme yapmaz. Yedek parolası Kesedar’da tutulmaz ve sıfırlanamaz. Excel herkesçe okunabilir; hassas aktarım için şifreli yedek kullan."),
        ("Saklama ve silme", "Kayıtlar cihazda tutulur. Kayıtları uygulamadan yönetebilirsin. Geri yükleme, yerel bir şifreli öncesi kopyası tutar. Yerel uygulama kayıtlarını ve bu kopyayı kaldırmak için iOS’ta Uygulamayı Sil’i kullan; Uygulamayı Kaldır verileri saklayabilir. Dosyalar’a aktardığın yedek ve Excel dosyalarını ayrıca kendin silmelisin."),
    ]
    static let en: [(String, String)] = [
        ("Kesedar for iPhone and iPad", "This policy covers Kesedar’s on-device iPhone and iPad app and its Home Screen widget. The app does not provide banking, payments or investment services."),
        ("What data is processed?", "Kesedar processes the transactions, card names and limits, accounts, budgets, goals, notes and optional profile name you enter on your device. It does not ask for card numbers, CVVs or bank credentials. Kesedar has no account sign-up, advertising, analytics or tracking SDKs. Your financial records are not sent to Kesedar or advertisers."),
        ("On-device storage", "Financial records are stored encrypted on the device. The encryption key is kept in the Apple Keychain and restricted to this device. When the optional app lock is enabled, iOS authenticates you; Kesedar does not receive Face ID data or your device passcode."),
        ("Widget and screen privacy", "Amounts are hidden on the widget by default. If you enable them, the widget receives only a monthly TRY summary and related aggregates, not the transaction list or encryption key. If enabled, the widget summary can be visible when your iPhone is unlocked even while Kesedar itself is locked. Hiding amounts in the app stops sharing widget amounts. The app covers the financial screen when it enters the background to protect the app switcher preview."),
        ("Files, backup and sharing", "An encrypted backup or unencrypted Excel file is created only when you export it. You choose where it is saved and whether you share it. If you select a location such as iCloud Drive, the provider’s terms apply; Kesedar does not automatically sync. Kesedar does not retain or reset the backup password. Anyone with an Excel export can read it; use an encrypted backup for sensitive transfers."),
        ("Retention and deletion", "Records are kept on your device. You can manage them in the app. Restoring a backup retains a local encrypted copy of the previous records. To remove local app records and that copy, use Delete App in iOS; Offload App may retain data. Delete any backups or Excel files you exported in Files separately."),
    ]
}
