import SwiftUI
import CryptoKit
import Security
import WidgetKit
import Darwin
import LocalAuthentication
import UserNotifications


enum CardPaymentSource: String, Codable {
    case linkedAccount
    case external
}

enum CashInstallmentTreatment: String, Codable {
    case upfront
    case periodic
    case external
}

struct NativeMonthlyRepeat: Codable, Equatable {
    let day: Int
    var next: Date

    static func date(in month: Date, day: Int, offset: Int = 0, calendar: Calendar) -> Date? {
        guard (1...31).contains(day), let first = calendar.dateInterval(of: .month, for: month)?.start,
              let target = calendar.date(byAdding: .month, value: offset, to: first),
              let dates = calendar.range(of: .day, in: .month, for: target) else { return nil }
        return calendar.date(byAdding: .day, value: min(day, dates.count) - 1, to: target)
    }

    static func beginning(after source: Date, now: Date = .now, calendar: Calendar = .current) -> Self? {
        let day = calendar.component(.day, from: source)
        guard let today = calendar.dateInterval(of: .month, for: now)?.start,
              let sourceMonth = calendar.dateInterval(of: .month, for: source)?.start else { return nil }
        let floor = max(sourceMonth, today)
        guard let cutoff = date(in: floor, day: day, calendar: calendar) else { return nil }
        let offset = floor == sourceMonth || cutoff <= calendar.startOfDay(for: now) ? 1 : 0
        guard let next = date(in: floor, day: day, offset: offset, calendar: calendar) else { return nil }
        return Self(day: day, next: next)
    }
}

struct Entry: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var cents: Int64
    var date: Date
    var income: Bool
    var card: String?
    var categoryID: UUID?
    var installments: Int?
    var investment: Bool?
    var cardPayment: Bool?
    var cashAccountID: UUID?
    var note: String?
    var currencyCode: String?
    // Nil preserves the semantics of records saved before the explicit funding choices.
    var cardPaymentSource: CardPaymentSource?
    var cashInstallmentTreatment: CashInstallmentTreatment?
    var refundOf: UUID? = nil
    var monthlyRepeat: NativeMonthlyRepeat? = nil
    // Optional civil day set by the date picker; legacy timestamps are not migrated.
    var installmentOriginDay: Int? = nil
    // Retain the original instant and offset. Reproject from this pair on
    // every zone change, never from an already shifted display timestamp.
    struct LocalStamp: Codable, Equatable {
        let instant: Date
        let offset: Int
        init(_ instant: Date, zone: TimeZone) {
            self.instant = instant
            offset = zone.secondsFromGMT(for: instant)
        }
        var wallTime: Date { instant.addingTimeInterval(TimeInterval(offset)) }
        var valid: Bool {
            (-64800...64800).contains(offset) && instant.timeIntervalSinceReferenceDate.isFinite &&
            instant >= Date.distantPast && instant <= Date.distantFuture
        }
        func projected(in zone: TimeZone) -> Date {
            if zone.secondsFromGMT(for: instant) == offset { return instant }
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            var local = Calendar(identifier: .gregorian)
            local.timeZone = zone
            let parts = utc.dateComponents([.year,.month,.day,.hour,.minute,.second,.nanosecond], from: wallTime)
            return local.date(from: parts) ?? instant
        }
    }
    var bookingStamp: LocalStamp? = nil
    var repeatStamp: LocalStamp? = nil
    enum WalletMovement: String, Codable {
        case atmWithdrawal, cashTopUp, countSurplus, countShortage
        var title: String {
            switch self {
            case .atmWithdrawal: "ATM’den nakit çekme"
            case .cashTopUp: "Nakit ekleme"
            case .countSurplus: "Nakit bakiye düzeltmesi"
            case .countShortage: "Kayıtsız nakit harcama"
            }
        }
    }
    var walletMovement: WalletMovement? = nil
    var receivingAccountID: UUID? = nil
    func touchesAccount(_ id: UUID) -> Bool { cashAccountID == id || receivingAccountID == id }
    struct PostingID: Hashable {
        let purchase: UUID
        let date: Date
    }
    // Projected installments can share a purchase but have distinct display dates.
    var postingID: PostingID { PostingID(purchase: id, date: date) }
    var currency: String { currencyCode ?? NativeCurrency.primary }
    var isPrimaryCurrency: Bool { currency == NativeCurrency.primary }
    var isInvestment: Bool { investment == true && !income }
    var isCardPayment: Bool { cardPayment == true && !income && !isInvestment }
    var isCardRefund: Bool { refundOf != nil }
    var isExpense: Bool {
        !income && !isInvestment && !isCardPayment && !isCardRefund &&
            (walletMovement == nil || walletMovement == .countShortage)
    }
    var canRepeatMonthly: Bool { walletMovement == nil && (income || isExpense) && (installments ?? 1) == 1 }

    var hasValidFundingMetadata: Bool {
        if let cardPaymentSource {
            guard isCardPayment, card != nil,
                  (cashAccountID != nil) == (cardPaymentSource == .linkedAccount),
                  cashInstallmentTreatment == nil else { return false }
        }
        if let cashInstallmentTreatment {
            guard isExpense, card == nil, let installments, installments > 1, cents >= Int64(installments),
                  (cashAccountID == nil) == (cashInstallmentTreatment == .external) else { return false }
        }
        return true
    }
}

/// Encrypted ledger storage owns atomics; invalid candidates never reach either write.
enum NativeRestoreTransaction {
    static func shouldPromote(active: UUID?, staged: UUID) -> Bool { active == staged }

    static func perform<State>(_ candidate: State, current: State?, validate: (State) throws -> Void,
                               preserve: (State) throws -> Void, commit: (State) throws -> Void) throws {
        try validate(candidate)
        if let current { try preserve(current) }
        try commit(candidate)
    }
}

struct Ledger {
    enum KeyAccessError: Error {
        case read(OSStatus)
        case write(OSStatus)
        case invalidSize
    }

    private static var keyLookup: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "local.kesedar.native", kSecAttrAccount as String: "ledger"]
    }

    static var resetMarker: URL {
        URL.applicationSupportDirectory.appendingPathComponent("KesedarLocalResetPending")
    }

    static func markResetPending() throws {
        let directory = resetMarker.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data([1]).write(to: resetMarker, options: [.atomic, .completeFileProtection])
    }

    static func eraseLocalStore() throws {
        // Crypto-erase is retried on next launch if cleanup is interrupted.
        let result = SecItemDelete(keyLookup as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw KeyAccessError.write(result) }
        do { try FileManager.default.removeItem(at: folder) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    static func key(create: Bool) throws -> SymmetricKey {
        let base = keyLookup
        var query = base
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess {
            guard let data = item as? Data, data.count == 32 else { throw KeyAccessError.invalidSize }
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound, create else { throw KeyAccessError.read(status) }
        let key = SymmetricKey(size: .bits256)
        var add = base
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        let result = SecItemAdd(add as CFDictionary, nil)
        if result == errSecDuplicateItem { return try self.key(create: false) }
        guard result == errSecSuccess else { throw KeyAccessError.write(result) }
        return key
    }

    static var folder: URL {
        URL.applicationSupportDirectory.appendingPathComponent("NativeLedger", isDirectory: true)
    }

    static func load<T: Decodable>(_ type: [T].Type, file: String = "ledger.aesgcm") throws -> [T] {
        let data: Data
        do { data = try Data(contentsOf: folder.appendingPathComponent(file)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return [] }
        let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(create: false))
        return try JSONDecoder().decode(type, from: plain)
    }

    static let stagedRecoveryFile = "pre-restore-pending-v1.aesgcm"

    /// A previous checkpoint is not replaced until the new active snapshot is durable.
    /// The encrypted transaction UUID disambiguates which side survived a restart.
    static func settleRecoveryJournal(active: NativeSnapshot?) throws {
        let stagedURL = folder.appendingPathComponent(stagedRecoveryFile)
        guard FileManager.default.fileExists(atPath: stagedURL.path) else { return }
        let marker: UUID
        do {
            let staged = try load([NativeSnapshot].self, file: stagedRecoveryFile)
            guard staged.count == 1, let item = staged.first, let id = item.recoveryCommitID else {
                if !FileManager.default.fileExists(atPath: stagedURL.path) { return }
                throw BackupError.format
            }
            do { try item.validate() } catch { throw BackupError.format }
            marker = id
        } catch let error as CryptoKitError {
            switch error {
            case .authenticationFailure, .incorrectParameterSize:
                try quarantineStagedRecovery()
                return
            default: throw error
            }
        } catch is DecodingError {
            try quarantineStagedRecovery()
            return
        } catch BackupError.format {
            try quarantineStagedRecovery()
            return
        }
        guard NativeRestoreTransaction.shouldPromote(active: active?.recoveryCommitID, staged: marker) else {
            try FileManager.default.removeItem(at: stagedURL)
            return
        }
        let final = folder.appendingPathComponent(NativeSnapshot.recoveryFile)
        let result = stagedURL.withUnsafeFileSystemRepresentation { source in
            final.withUnsafeFileSystemRepresentation { dest in
                guard let source, let dest else { return Int32(-1) }
                return Darwin.rename(source, dest)
            }
        }
        guard result == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    static func settleRecoveryJournalIfNeeded() throws {
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(stagedRecoveryFile).path) else { return }
        let active = try load([NativeSnapshot].self, file: NativeSnapshot.currentFile)
        try settleRecoveryJournal(active: active.first)
    }

    /// Preserve opaque bytes without touching either the active store or last usable checkpoint.
    /// Transient read/keychain errors are deliberately not quarantined by the caller.
    static func quarantineStagedRecovery() throws {
        let source = folder.appendingPathComponent(stagedRecoveryFile)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let quarantine = folder.appendingPathComponent("pre-restore-unresolved-" + UUID().uuidString + ".aesgcm")
        try FileManager.default.moveItem(at: source, to: quarantine)
    }

    static func preserveSealedSnapshot() throws {
        let source = folder.appendingPathComponent(NativeSnapshot.currentFile)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        let copy = folder.appendingPathComponent("pre-repair-" + UUID().uuidString + ".aesgcm")
        try FileManager.default.copyItem(at: source, to: copy)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: copy.path)
    }

    static func save<T: Encodable>(_ entries: [T], file: String = "ledger.aesgcm") throws {
        var target = folder
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try target.setResourceValues(values)
        let encrypted = try AES.GCM.seal(JSONEncoder().encode(entries), using: key(create: true))
        guard let data = encrypted.combined else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: target.appendingPathComponent(file), options: [.atomic, .completeFileProtection])
    }
}

@main
struct KesedarNative: App {
    init() {
        if let name = NativeTypeface.names[5] {
            let appearance = UINavigationBar.appearance()
            if let title = UIFont(name: name, size: 17) {
                appearance.titleTextAttributes = [.font: UIFontMetrics(forTextStyle: .headline).scaledFont(for: title)]
            }
            if let large = UIFont(name: name, size: 34) {
                appearance.largeTitleTextAttributes = [.font: UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for: large)]
            }
        }
    }

    var body: some Scene {
        WindowGroup { KesedarPrivacyGate { Dashboard() }.font(KesedarTypography.body()) }
    }
}

struct Dashboard: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var webImportFailed = false
    @Environment(\.colorScheme) private var scheme
    @State private var entries: [Entry] = []
    @State private var loaded = false
    @AppStorage("kesedar.welcome.completed.v1") private var welcomeCompleted = false
    @State private var showWelcome = false
    @State private var showGuide = false
    @State private var showSetupAgain = false
    @State private var restoringFromWelcome = false
    private var showingIntroduction: Bool { showWelcome || showGuide || showSetupAgain }
    @State private var ledgerUnavailable = false
    @AppStorage("kesedar.reset.pending.v1") private var resetPending = false
    @State private var localRecoveryConfirmation = false
    @State private var eraseConfirmation = false
    @State private var eraseInProgress = false
    @State private var restoreSecurityNotice: String?
    @State private var recoveryDate: Date?
    @AppStorage("kesedar.backup.lastExport.v1") private var lastBackupExport: Double = 0
    @AppStorage("kesedar.backup.initialSnooze.v1") private var initialBackupSnoozedUntil: Double = 0
    @AppStorage("kesedar.notice.options.v1") private var noticeJSON = ""
    @AppStorage("kesedar.notice.backupDays.v1") private var backupReminderDays = 0
    @AppStorage("kesedar.notice.firstOpened.v1") private var noticeFirstOpened: Double = 0
    @AppStorage("kesedar.recovery.auto.v1") private var automaticRecovery = 0
    @AppStorage(KesedarPrivacy.delayKey) private var lockDelay = 0
    @AppStorage(KesedarPrivacy.switcherKey) private var hideSwitcher = true
    @AppStorage(FinancePeriod.dayKey) private var periodStartDay = 1
    @AppStorage("kesedar.period.weekStart.v1") private var firstWeekday = 0
    @AppStorage("kesedar.display.numberStyle.v1") private var numberStyle = "system"
    @AppStorage("kesedar.display.fractions.v1") private var showFractions = true
    @AppStorage("kesedar.display.currencyMarker.v1") private var currencyMarker = "system"
    @AppStorage("kesedar.display.dateStyle.v1") private var dateStyle = "system"
    @AppStorage("kesedar.display.size.v1") private var appTextSize = 0
    @AppStorage("kesedar.display.reduceMotion.v1") private var appReduceMotion = false
    @Environment(\.openURL) private var settingsOpenURL
    @State private var categoryRules: [NativeCategoryRule] = []
    @State private var entryRevision = UUID()
    @State private var noticeAuthorization: UNAuthorizationStatus = .notDetermined
    @State private var noticeSummary: Int?
    @State private var noticeFailed = false
    @State private var showLicenses = false
    @State private var showSupportDraft: String?
    @State private var supportDraft = ""

    @State private var retryLoad = 0
    @State private var categories: [LedgerCategory] = []
    @State private var goals: [NativeGoal] = []
    @State private var creditSettings = NativeCreditSettings()
    @State private var bankAccounts: [NativeBankAccount] = []
    @State private var walletPaymentMethods: [String]?
    @State private var overviewOptions = OverviewOptions()
    @State private var shortcuts: [NativeShortcut] = []
    @State private var homeExpenseShortcutDraft: NativeShortcut?
    @State private var failure = false
    @State private var widgetSaveFailure = false
    @State private var adding = false
    @State private var addingCardPayment = false
    @State private var expenseDrawer: ExpenseDrawerPhase = .closed
    @State private var pendingEntryToast: String?
    @State private var toast: String?
    @State private var toastToken = UUID()
    #if targetEnvironment(simulator)
    private func motionTour() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            tab = "İşlemler"
            try? await Task.sleep(for: .seconds(1.1))
            tab = "Kartlar"
            try? await Task.sleep(for: .seconds(1.1))
            tab = "Ayarlar"
            try? await Task.sleep(for: .seconds(1.1))
            selectTabOrAddExpense("Ekle")
            try? await Task.sleep(for: .seconds(1.5))
            closeExpenseDrawer()
        }
    }
    #endif
    @State private var editingEntry: Entry?
    @State private var entryToDelete: Entry?
    @State private var refundPurchase: Entry?
    @State private var entryDeleteFailed = false
    @State private var creatingInstallment = false
    @State private var presetKind: EntrySheet.EntryKind = .expense
    @State private var entryPrefill: NativeEntryPrefill?
    @State private var widgetGoal: NativeGoal?
    @State private var transactionFilter: TransactionFilter = .all
    @State private var transactionQuery = ""
    @State private var transactionListCache = TransactionListCache()
    @State private var transactionPresentationCache = TransactionPresentationCache()
    @State private var homePreparationCache = KesedarHomePreparationCache()
    @State private var transactionAnalysis = false
    @State private var transactionCategory: UUID?
    @State private var expandedTransaction: TransactionListItem.ID?
    @State private var selectedWalletCard: CardBrand? = .shop
    private var trackedBrands: [CardBrand] {
        creditSettings.trackedCardNames.compactMap(CardBrand.init(rawValue:))
    }
    private var activeWalletCard: CardBrand? {
        selectedWalletCard.flatMap { trackedBrands.contains($0) ? $0 : nil } ?? trackedBrands.first
    }
    @State private var walletItem: NativeWalletItem?
    @State private var walletSheet: NativeWalletSheet?
    @State private var showWalletAdd = false
    @FocusState private var transactionSearchFocused: Bool
    @State private var tab = "Özet"
    @State private var auditColorScheme: ColorScheme?
    @State private var menuPath: [MobilePage] = []
    private enum MobilePage: String, Hashable, CaseIterable {
        case cardDetails, planning, categories, settings
        case settingsGeneral, settingsPrivacy, settingsData, settingsCustomization
        case designNotifications, designPeriod, designAbout, customBudget, categoryRules, visualAccessibility
        case manageGoals, manageCategories, backup, exportData, exportBackup, bankSettings, cardSettings, widgetSettings, budgetSettings, shortcuts, privacyPolicy
    }
    @State private var month = Date.now
    @State private var observedPeriodAt = Date.now
    @AppStorage("kesedar.hide.amounts") private var hidden = false
    @AppStorage(KesedarPrivacy.widgetKey) private var widgetAmountsAllowed = false
    @AppStorage(KesedarPrivacy.lockKey) private var appLockEnabled = false
    @State private var appLockUnavailable = false
    @State private var confirmWidgetAmounts = false
    @AppStorage(L10n.storageKey) private var interfaceLanguage = L10n.system
    @AppStorage(NativeCurrency.preferenceKey) private var defaultCurrency = NativeCurrency.primary
    @AppStorage("kesedar.summary.currency.v1") private var summaryCurrency = NativeCurrency.primary
    private var effectiveSummaryCurrency: String {
        NativeCurrency.supported.contains(summaryCurrency) ? summaryCurrency : NativeCurrency.primary
    }
    @State private var displayName: String?
    @State private var profileNameDraft = ""
    @State private var profileNotice: String?
    @State private var widgetLayout = OverviewWidget.initial
    @State private var widgetSizes: [OverviewWidget: OverviewSize] = [:]
    @State private var widgetColumns: [OverviewWidget: OverviewColumn] = [:]
    @State private var widgetRowStarts: Set<OverviewWidget> = []
    @State private var editingWidgets = false
    @State private var widgetInSettings: OverviewWidget?
    @State private var directWidgetDrawer = false
    @State private var widgetDraft: WidgetDraft?
    @State private var queuedWidgetDraft: WidgetDraft?
    @State private var queuedWidgetArrival: OverviewWidget?
    @State private var widgetArrival: OverviewWidgetArrival?
    @AppStorage(NativeAppearancePrefs.launchKey) private var appearanceLaunch = "Özet"
    @AppStorage(NativeAppearancePrefs.paymentKey) private var appearancePayment = NativeAppearancePrefs.noPayment
    @AppStorage(NativeAppearancePrefs.hapticsKey) private var appearanceHaptics = true
    @AppStorage("nativeTheme") private var theme = "Sistem"
    @AppStorage(KesedarHomeLayout.storageKey) private var homeDashboardLayout = ""
    @State private var showHomeLayoutEditor = false
    @State private var undoHomeLayout: String?
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.legibilityWeight) private var systemLegibility
    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }
    private var accent: Color { skin.accent }
    private var ink: Color { skin.ink }
    private var paper: Color { skin.paper }
    private var canvas: Color { skin.canvas }
    private var primaryEntries: [Entry] { entries.filter(\.isPrimaryCurrency) }
    private var selectedPeriodAnchor: Date { FinancePeriod.start(month, day: periodStartDay) }
    private var monthlyAllCurrencies: [Entry] { FinancePeriod.rows(entries, in: month, day: periodStartDay) }
    private var monthly: [Entry] { monthlyAllCurrencies.filter(\.isPrimaryCurrency) }
    @State private var transactionCurrency = ""
    private var analysisRealizedEnd: Date {
        FinancePeriod.realizedEnd(in: selectedPeriodAnchor, through: homeClock, day: periodStartDay)
    }
    private var analysisRealizedRows: [Entry] { monthlyAllCurrencies.filter { $0.date < analysisRealizedEnd } }
    private var analysisPlannedRows: [Entry] { monthlyAllCurrencies.filter { $0.date >= analysisRealizedEnd } }
    private var analysisRealizedTotals: [NativeCurrency.Totals] { NativeCurrency.totals(analysisRealizedRows) }
    @ViewBuilder private var currencyTotalsPanel: some View {
        let totals = analysisRealizedTotals
        if totals.contains(where: { $0.id != NativeCurrency.primary }) {
            CurrencyTotalsSection(totals: totals, hidden: hidden, skin: skin)
        }
    }
    private var income: Int64 { monthly.filter(\.income).reduce(0) { $0 + $1.cents } }
    private var spending: Int64 { monthly.filter(\.isExpense).reduce(0) { $0 + $1.cents } }
    private var investing: Int64 { monthly.filter(\.isInvestment).reduce(0) { $0 + $1.cents } }

    var body: some View {
        NavigationStack(path: $menuPath) {
            Group {
                if resetPending { resetPendingLanding }
                else if ledgerUnavailable { recoveryLanding
                    .alert(L10n.text("Önceki yerel kopyaya dön"), isPresented: $localRecoveryConfirmation) {
                        Button(L10n.text("İptal"), role: .cancel) {}
                        Button(L10n.text("Geri yükle"), role: .destructive) { restoreLocalRecoveryPoint() }
                    } message: {
                        Text(L10n.text("Mevcut dosya silinmedi. Tekrar dene veya şifreli yedekten geri yükle."))
                    }
                }
                else if loaded { mobileTabs }
                else { ledgerLoadingLanding }
            }
            .disabled(expenseDrawer.blocksBackground)
            .accessibilityHidden(expenseDrawer.blocksBackground)
            .overlay {
                ExpenseGlassDrawer(phase: expenseDrawer, skin: skin) {
                    entryForm(drawer: true, close: closeExpenseDrawer)
                }
            }
            .overlay(alignment: .top) {
                if let toast {
                    Label(L10n.text(toast), systemImage: "checkmark.circle.fill")
                        .font(KesedarTypography.body(.subheadline, weight: .bold)).foregroundStyle(skin.ink)
                        .padding(.horizontal, 16).padding(.vertical, 11)
                        .kesedarGlass(Capsule(), skin: skin)
                        .padding(.top, 7).allowsHitTesting(false)
                        .transition(reducedMotion ? .identity : .move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.94)))
                }
            }
            .sensoryFeedback(.success, trigger: toastToken) { _, _ in appearanceHaptics }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MobilePage.self) { page in
                mobileDestination(page).toolbar(page == .categories ? .hidden : .visible, for: .navigationBar)
            }
        }
        .accessibilityHidden(showingIntroduction)
        .allowsHitTesting(!showingIntroduction)
        .overlay {
            if showGuide {
                KesedarWelcome(language: $interfaceLanguage, initialName: displayName ?? "",
                    initialCurrency: initialWelcomeCurrency, guideOnly: true,
                    onClose: { showGuide = false }, onRestore: {}, onFinish: finishWelcome)
            } else if showWelcome || showSetupAgain {
                let reopening = showSetupAgain
                let canOpen = bankAccounts.isEmpty && entries.isEmpty
                let cardNames = reopening || !entries.isEmpty || creditSettings.cardNames != nil || !creditSettings.cards.isEmpty
                    ? creditSettings.trackedCardNames : []
                let currencyLocked = reopening && (!entries.isEmpty || !bankAccounts.isEmpty || !creditSettings.cards.isEmpty || !goals.isEmpty)
                KesedarGuidedSetup(language: interfaceLanguage, initialName: displayName ?? "",
                    initialCurrency: initialWelcomeCurrency, initialLayout: .read(homeDashboardLayout),
                    shortcuts: shortcuts.filter { $0.homeExpense != nil }, existingCardNames: cardNames,
                    initialPaymentMethods: walletPaymentMethods ?? [], reopened: reopening, canSetOpening: canOpen, currencyLocked: currencyLocked,
                    onCancel: { showSetupAgain = false },
                    onRestore: {
                        showWelcome = false
                        showSetupAgain = false
                        restoringFromWelcome = true
                        menuPath.append(.backup)
                    },
                    onFinish: { draft, add in try finishGuidedSetup(draft, addExpense: add, reopening: reopening) },
                    preview: { draft, section in AnyView(guidedHomePreview(draft, reopening: reopening, section: section)) })
            }
        }
        .onChange(of: menuPath.isEmpty) { _, isEmpty in
            if isEmpty && restoringFromWelcome {
                restoringFromWelcome = false
                showWelcome = !welcomeCompleted
            }
        }
        .fullScreenCover(isPresented: $adding, onDismiss: didCloseExpense) {
            entryForm(close: { adding = false })
        }
        .fullScreenCover(isPresented: $addingCardPayment, onDismiss: showEntryToast) {
            EntrySheet(categories: categories, accounts: bankAccounts, cardChoices: trackedBrands, presetKind: .payment, presetCard: activeWalletCard, initialCurrency: NativeCurrency.primary,
                       embeddedClose: { addingCardPayment = false }, save: recordNewEntry)
        }
        .onChange(of: interfaceLanguage) { _, _ in if loaded { updateClassicHomeWidget() } }
        .onChange(of: summaryCurrency) { _, _ in if loaded { updateClassicHomeWidget(forceReload: true) } }
        .preferredColorScheme(auditColorScheme ?? (theme == "Açık" ? .light : theme == "Koyu" ? .dark : nil))
        .onChange(of: theme) { _, _ in
            guard loaded, !resetPending else { return }
            do { try persist(snapshot) }
            catch { failure = true }
        }
        .tint(accent)
        .environment(\.calendar, selectedDisplayCalendar)
        .bold(systemLegibility == .bold)
        .dynamicTypeSize((appTextSize == 2 ? DynamicTypeSize.xxxLarge : appTextSize == 1 ? .xLarge : .xSmall)...DynamicTypeSize.accessibility5)
        .onChange(of: periodStartDay) { _, _ in
            let now = Date.now
            month = now
            observedPeriodAt = now
            if loaded { updateClassicHomeWidget(forceReload: true) }
        }
        .onChange(of: numberStyle) { _, _ in if loaded { updateClassicHomeWidget(forceReload: true) } }
        .onChange(of: showFractions) { _, _ in if loaded { updateClassicHomeWidget(forceReload: true) } }
        .onChange(of: currencyMarker) { _, _ in if loaded { updateClassicHomeWidget(forceReload: true) } }
        .task(id: noticeRefreshKey) { await rescheduleNotices() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                refreshLivePeriod()
                guard loaded else { return }
                importStagedWebExpenses()
                postMonthlyEntries()
                // WidgetKit may have rendered an empty timeline while the phone was locked.
                // Request a fresh read when the app becomes active even if the total is unchanged.
                updateClassicHomeWidget(forceReload: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            if scenePhase == .active {
                refreshLivePeriod()
                if loaded { postMonthlyEntries(); updateClassicHomeWidget(forceReload: true) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            if scenePhase == .active {
                refreshLivePeriod()
                if loaded { updateClassicHomeWidget(forceReload: true) }
            }
        }
        .onChange(of: widgetAmountsAllowed) { _, _ in
            if loaded { updateClassicHomeWidget(forceReload: true) }
        }
        .onChange(of: hidden) { _, value in
            if value { KesedarLocalNotices.revokeAmountPreviews() }
            if loaded { updateClassicHomeWidget() }
        }
        .onChange(of: appLockEnabled) { _, value in
            if value { KesedarLocalNotices.revokeAmountPreviews() }
        }
        .onOpenURL { url in
            if url.scheme == "kesedar" && url.host == "home" {
                tab = "Özet"
                menuPath.removeAll()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            if !loaded { retryLoad += 1 }
        }
        .task(id: retryLoad) { await loadDashboard() }
        .alert("Web harcamaları aktarılamadı", isPresented: $webImportFailed) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text("Mevcut kayıtların korunuyor. Uygulamayı yeniden açarak tekrar deneyebilirsin.")
        }
        .alert("Kayıtlar açılamadı", isPresented: $failure) { Button("Tamam", role: .cancel) {} }
        .alert("Widget düzeni kaydedilemedi", isPresented: $widgetSaveFailure) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text("Taslağın açık. Mevcut kayıtların değiştirilmedi; tekrar Bitti’ye basabilirsin.")
        }
        .sheet(isPresented: $directWidgetDrawer, onDismiss: applyQueuedWidgetDraft) {
            NativeWidgetDrawer(current: widgetDraft?.layout ?? widgetLayout, preview: widgetPreview, onAdd: { widget, size in
                guard var draft = widgetDraft, !draft.layout.contains(widget) else { return }
                draft.layout.append(widget)
                draft.sizes[widget] = size
                queuedWidgetDraft = draft
                queuedWidgetArrival = widget
                directWidgetDrawer = false
            }, onPreset: { pairs in
                queuedWidgetArrival = nil
                queuedWidgetDraft = WidgetDraft(layout: pairs.map(\.0), sizes: Dictionary(uniqueKeysWithValues: pairs),
                    columns: [:], options: widgetDraft?.options ?? overviewOptions)
                directWidgetDrawer = false
            })
            .presentationDetents([.fraction(0.86), .large])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(20)
        }
        .sheet(item: $widgetInSettings) { widget in
            if let draft = widgetDraft {
                WidgetContextSettings(widget: widget, currency: effectiveSummaryCurrency, categories: categories, goals: goals, banks: bankAccounts,
                    availableCards: creditSettings.trackedCardNames, onApply: { size, column, options in
                        guard var draft = widgetDraft, draft.layout.contains(widget) else { return }
                        draft.sizes[widget] = size
                        draft.columns[widget] = column == .automatic ? nil : column
                        draft.options = options
                        widgetDraft = draft
                    }, onRemove: {
                        guard var draft = widgetDraft else { return }
                        if draft.rowStarts.remove(widget) != nil,
                           let i = draft.layout.firstIndex(of: widget), i + 1 < draft.layout.count {
                            let next = draft.layout[i + 1]
                            if OverviewGrid.size(widget, sizes: draft.sizes) == .small &&
                               OverviewGrid.size(next, sizes: draft.sizes) == .small { draft.rowStarts.insert(next) }
                        }
                        draft.layout.removeAll { $0 == widget }
                        draft.sizes[widget] = nil
                        draft.columns[widget] = nil
                        widgetDraft = draft
                    }, size: OverviewGrid.size(widget, sizes: draft.sizes),
                    column: draft.columns[widget] ?? .automatic, options: draft.options)
            }
        }
        .sheet(isPresented: $editingWidgets) {
            OverviewLayoutEditor(layout: widgetDraft?.layout ?? widgetLayout,
                sizes: widgetDraft?.sizes ?? widgetSizes, columns: widgetDraft?.columns ?? widgetColumns,
                preview: widgetPreview) { updated, sizes, columns in
                if var draft = widgetDraft {
                    if draft.layout != updated { draft.rowStarts = [] }
                    draft.layout = updated; draft.sizes = sizes; draft.columns = columns
                    widgetDraft = draft
                } else {
                    try saveWidgetLayout(updated, sizes: sizes, columns: columns)
                }
            }
        }
        .sheet(isPresented: $showHomeLayoutEditor) {
            KesedarHomeEditor(initial: .read(homeDashboardLayout),
                shortcuts: shortcuts.filter { $0.homeExpense != nil },
                livePreview: studioHomePreview, onApply: { updated in
                if KesedarHomeLayout.read(homeDashboardLayout) != updated {
                    let previous = homeDashboardLayout
                    var next = snapshot
                    next.homeDashboardLayout = updated
                    try persist(next)
                    undoHomeLayout = previous
                    homeDashboardLayout = updated.encoded
                }
                showHomeLayoutEditor = false
            })
        }
        .sheet(item: $widgetGoal) { goal in
            GoalAllocationEditor(goal: goal, goals: goals, entries: primaryEntries.filter(\.isInvestment), hidden: hidden) { updated in
                guard let index = goals.firstIndex(where: { $0.id == updated.id }), !goals[index].closed else { throw GoalRuleError.invalid }
                var next = snapshot
                next.goals[index] = updated
                try persist(next)
            }
        }
        .alert(L10n.text("İşlem silinsin mi?"), isPresented: Binding(
            get: { entryToDelete != nil },
            set: { if !$0 { entryToDelete = nil } }
        ), presenting: entryToDelete) { original in
            Button("Vazgeç", role: .cancel) {}
            Button("Sil", role: .destructive) {
                do {
                    try deleteEntry(original.id)
                    showToast("İşlem silindi")
                } catch { entryDeleteFailed = true }
            }
        } message: { original in
            Text(entryDeletionNotice(original))
        }
        .alert(L10n.text("İşlem silinemedi"), isPresented: $entryDeleteFailed) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(L10n.text("İşlem değiştirilmedi. Tekrar deneyebilirsin."))
        }
        .sheet(item: $refundPurchase) { purchase in
            NativeRefundForm(purchase: purchase, remaining: NativeLedgerPostings.refundable(purchase, entries: entries),
                             hidden: hidden) { cents, date in
                let row = Entry(title: purchase.title, cents: cents, date: max(date, purchase.date), income: false, card: purchase.card,
                                refundOf: purchase.id)
                try saveEntries(entries + [row])
                month = date
                showToast("Kart iadesi kaydedildi")
            }
        }
        .sheet(item: $editingEntry, onDismiss: {
            expandedTransaction = nil
            showEntryToast()
        }) { original in
            EntrySheet(categories: categories, accounts: bankAccounts, cardChoices: trackedBrands, original: original,
                       sheetClose: { editingEntry = nil }, deletionDetail: entryDeletionNotice(original), onDelete: {
                try deleteEntry(original.id)
                pendingEntryToast = "İşlem silindi"
            }) { updated in
                guard let index = entries.firstIndex(where: { $0.id == original.id }) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                var revised = entries
                revised[index] = updated
                try saveEntries(revised)
                pendingEntryToast = "İşlem güncellendi"
                month = updated.date
            }
        }
        .environment(\.locale, L10n.locale(for: interfaceLanguage))
        .environment(\.layoutDirection, L10n.direction(for: interfaceLanguage))
    }

    @ViewBuilder private var mobileTabs: some View {
        if #available(iOS 26.0, *) {
            // Use the system container: iOS owns the glass, selection lens and gestures.
            TabView(selection: Binding(get: { tab }, set: selectTabOrAddExpense)) {
                Tab("Ana Sayfa", systemImage: "house", value: "Özet") { mobileTabBody("Özet") }
                Tab("İşlemler", systemImage: "list.bullet", value: "İşlemler") { mobileTabBody("İşlemler") }
                Tab(L10n.text("Cüzdan", language: interfaceLanguage), systemImage: "creditcard", value: "Kartlar") { mobileTabBody("Kartlar") }
                Tab("Ayarlar", systemImage: "gearshape", value: "Ayarlar") { mobileTabBody("Ayarlar") }
                // Keep the system-owned, separate Liquid Glass utility slot.
                Tab("Harcama ekle", systemImage: "plus", value: "Ekle", role: addExpenseTabRole) {
                    // Selection opens the drawer without selecting this slot. Do not
                    // make SwiftUI prepare a second copy of the current ledger screen.
                    Color.clear.accessibilityHidden(true)
                }
            }
            .tabViewStyle(.tabBarOnly)
            .tabBarMinimizeBehavior(.never)

        } else {
            mobileTabBody(tab)
                .id(tab)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    HStack(spacing: 10) {
                        FloatingMobileTabs(selected: tab, skin: skin) { tab = $0 }
                        addExpenseButton
                    }.padding(.horizontal, 14).padding(.bottom, 14)
                }
        }
    }

    // A narrow type-erased boundary prevents SwiftUI from recursively
    // expanding every ledger screen's concrete metadata at launch.
    private func mobileTabBody(_ selected: String) -> AnyView {
        if selected == "Ayarlar" { return AnyView(settingsTab) }
        if selected == "Kartlar" { return AnyView(walletTab) }
        return AnyView(mobileLedgerTabBody(selected))
    }

    private func mobileLedgerContent(_ selected: String) -> AnyView {
        switch selected {
        case "İşlemler": return AnyView(transactions)
        case "Özet": return AnyView(mobileHomeContent)
        default: return AnyView(EmptyView())
        }
    }

    private var mobileHomeContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let draft = widgetDraft {
                widgetEditorHeader.kesedarReveal(0)
                AnyView(mobileWidgets(draft.layout, sizes: draft.sizes, columns: draft.columns,
                              draftOptions: draft.options,
                              onEdit: { widgetInSettings = $0 },
                              rowStarts: draft.rowStarts,
                              dragSession: draft.session,
                              onDrop: { handleWidgetDrop($0, $1, compact: $2) }, currency: effectiveSummaryCurrency))
            } else {
                if loaded && entries.isEmpty { firstUsePanel }
                let preferred = effectiveSummaryCurrency
                let home = homePreparationCache.prepare(entries, month: month, now: homeClock,
                                                        periodDay: periodStartDay, currency: preferred)
                KesedarHomeFlow(month: selectedPeriodAnchor, prepared: home.prepared, allEntries: home.journal,
                    categories: categories, options: overviewOptions, credit: creditSettings,
                    goals: goals, displayName: displayName, skin: skin, loaded: loaded,
                    hidden: $hidden, periodDay: periodStartDay, onSelectMonth: { month = $0 },
                    onCard: {
                        selectedWalletCard = overviewOptions.favoriteCard.flatMap(CardBrand.init(rawValue:)) ?? .shop
                        walletItem = selectedWalletCard.map { .card($0.rawValue) }
                        tab = "Kartlar"
                    }, onRecent: { tab = "İşlemler" },
                    onCategories: { menuPath.append(.categories) },
                    onGoals: { menuPath.append(.manageGoals) }, onBudget: { menuPath.append(.planning) },
                    recentRows: { recent in
                        AnyView(transactionRows(TransactionListItem.flatten(TransactionFilter.groups(recent, filter: .all, query: "", categories: categories))))
                    },
                    onAllocation: { widgetGoal = $0 }, currency: preferred, cardAndGoalEntries: home.primary,
                    backupPrompt: showInitialBackupPrompt ? AnyView(initialBackupPrompt) : nil,
                    quickExpenses: shortcuts.filter { $0.homeExpense != nil },
                    quickExpensePanel: { items, showsSuggestions in
                        AnyView(NativeHomeExpenseSection(entries: entries, shortcuts: shortcuts,
                            categories: categories, revision: entryRevision, hidden: hidden, skin: skin,
                            manage: manageHomeExpense, log: logHomeExpense, displayedShortcuts: items,
                            showsSuggestions: showsSuggestions))
                    })
                if home.currencyTotals.contains(where: { $0.id != NativeCurrency.primary }) {
                    CurrencyTotalsSection(totals: home.currencyTotals, hidden: hidden, skin: skin)
                }
            }
        }
    }

    private func mobileLedgerTabBody(_ selected: String) -> some View {
        ScrollViewReader { reader in
            ScrollView {
                mobileLedgerContent(selected)
                    .padding(.horizontal, 16).padding(.top, 5).padding(.bottom, 15)
            }
            .scrollDismissesKeyboard(selected == "İşlemler" ? .interactively : .automatic)
            .background((selected == "Özet" && widgetDraft == nil ? KesedarHomeFlowAppearance.canvas(dark: skin.dark) : canvas).ignoresSafeArea())
            .foregroundStyle(ink)
            .onChange(of: widgetArrival?.id) { _, _ in
                guard selected == "Özet", let widgetArrival else { return }
                withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.24)) {
                    reader.scrollTo(widgetArrival.widget, anchor: .center)
                }
            }
        }
    }

    @available(iOS 26.0, *)
    private var addExpenseTabRole: TabRole {
        if #available(iOS 27.0, *) { return .prominent }
        return .search
    }

    private func selectTabOrAddExpense(_ selection: String) {
        if selection == "Ekle" { beginNewExpense() }
        else { tab = selection }
    }

    private func entryForm(drawer: Bool = false, close: @escaping () -> Void) -> some View {
        let currency = creatingInstallment || presetKind == .payment ? NativeCurrency.primary : NativeCurrency.preferred
        let fallback = (presetKind == .expense && entryPrefill == nil && !creatingInstallment)
            ? NativeAppearancePrefs.funding(appearancePayment, currency: currency, accounts: bankAccounts, cards: trackedBrands) : (nil, nil)
        return EntrySheet(categories: categories, accounts: bankAccounts, cardChoices: trackedBrands, presetKind: presetKind,
                   presetInstallments: creatingInstallment ? 2 : 1, presetCard: fallback.0, presetAccountID: fallback.1,
                   prefill: entryPrefill, initialCurrency: currency,
                   embeddedClose: close, glassDrawer: drawer, categoryRules: categoryRules, savePhotoExpenses: recordPhotoExpenses, save: recordNewEntry)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func manageHomeExpense(_ item: NativeShortcut) {
        guard loaded else { return }
        tab = "Ayarlar"
        menuPath = [.settingsCustomization, .shortcuts]
        homeExpenseShortcutDraft = item
    }

    private func saveExpenseShortcuts(_ updated: [NativeShortcut]) throws {
        var next = snapshot
        next.shortcuts = updated
        var layout = KesedarHomeLayout.read(homeDashboardLayout)
        layout.pruneShortcuts(Set(updated.filter { $0.homeExpense != nil }.map { KesedarHomeLayout.shortcutKey($0.id) }))
        let placementChanged = layout != KesedarHomeLayout.read(homeDashboardLayout)
        if placementChanged { next.homeDashboardLayout = layout }
        try persist(next)
        if placementChanged { homeDashboardLayout = layout.encoded }
    }

    private var shortcutSettingsContent: some View {
        ShortcutSettings(shortcuts: shortcuts, categories: categories, accounts: bankAccounts,
                         hidden: hidden, homeDraft: $homeExpenseShortcutDraft, save: saveExpenseShortcuts)
    }

    private func logHomeExpense(_ preset: NativeShortcut) throws {
        guard loaded, let item = shortcuts.first(where: { $0.id == preset.id }),
              let config = item.homeExpense else { throw BackupError.format }
        let entry = try config.entry(for: item, categories: categories, accounts: bankAccounts, now: .now)
        try saveEntries(entries + [entry])
    }

    private func recordNewEntry(_ entry: Entry) throws {
        try saveEntries(entries + [entry])
        pendingEntryToast = "İşlem kaydedildi"
        month = entry.date
    }

    private func recordPhotoExpenses(_ imported: [Entry]) throws {
        let activeCards = Set(creditSettings.trackedCardNames)
        guard loaded, !imported.isEmpty, imported.allSatisfy({ row in
            row.isExpense && (row.card.map { row.isPrimaryCurrency && activeCards.contains($0) } ?? true)
        }) else {
            throw BackupError.format
        }
        try saveEntries(entries + imported)
        if let latest = imported.map(\.date).max() { month = latest }
    }

    private func didCloseExpense() {
        if pendingEntryToast != nil {
            tab = "Özet"
            showEntryToast()
        }
    }

    private func addPaymentFromCards() {
        guard loaded, !adding, !addingCardPayment, expenseDrawer == .closed else { return }
        addingCardPayment = true
    }

    private func beginNewExpense() {
        guard loaded, !adding, !addingCardPayment, expenseDrawer == .closed else { return }
        entryPrefill = nil
        presetKind = .expense
        creatingInstallment = false
        guard !reducedMotion else {
            expenseDrawer = .shown
            return
        }
        withAnimation(ExpenseDrawerMotion.open, completionCriteria: .logicallyComplete) {
            expenseDrawer = .opening
        } completion: {
            if expenseDrawer == .opening { expenseDrawer = .shown }
        }
    }

    private func closeExpenseDrawer() {
        guard expenseDrawer.showsForm else { return }
        guard !reducedMotion else {
            expenseDrawer = .closed
            didCloseExpense()
            return
        }
        withAnimation(ExpenseDrawerMotion.close, completionCriteria: .logicallyComplete) {
            expenseDrawer = .closing
        } completion: {
            guard expenseDrawer == .closing else { return }
            expenseDrawer = .closed
            didCloseExpense()
        }
    }

    private var addExpenseButton: some View {
        Group {
            if #available(iOS 26.0, *) {
                Button(action: beginNewExpense) {
                    Image(systemName: "plus").font(.headline.weight(.semibold))
                        .frame(width: 46, height: 46)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
            } else {
                Button(action: beginNewExpense) {
                    Image(systemName: "plus").font(.headline.weight(.semibold))
                        .frame(width: 46, height: 46)
                        .foregroundStyle(skin.paper)
                        .background(accent, in: Circle())
                }.buttonStyle(KesedarPress())
            }
        }
        .disabled(!loaded)
        .accessibilityLabel(L10n.text("Harcama ekle"))
        .accessibilityHint(L10n.text("Yeni harcama formunu açar."))
        .accessibilityIdentifier("native-add-expense")
    }

    private func rootHeading(_ title: String) -> some View {
        mobileTitle(title)
    }

    @ViewBuilder private func rootHeading<Secondary: View>(_ title: String, @ViewBuilder secondary: () -> Secondary) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                mobileTitle(title)
                secondary().frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else {
            HStack(alignment: .top, spacing: 8) {
                mobileTitle(title).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                secondary().fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    private struct WidgetDraft {
        var layout: [OverviewWidget]
        var sizes: [OverviewWidget: OverviewSize]
        var columns: [OverviewWidget: OverviewColumn]
        var options: OverviewOptions
        var rowStarts: Set<OverviewWidget> = []
        var session = UUID()
    }

    private func handleWidgetDrop(_ payload: WidgetDragPayload, _ target: WidgetDropTarget, compact: Bool) -> Bool {
        guard var draft = widgetDraft, widgetInSettings == nil, payload.session == draft.session,
              let placed = WidgetPlacement.move(payload.widget, to: target, order: draft.layout, sizes: draft.sizes,
                                                columns: draft.columns, rowStarts: draft.rowStarts, compact: compact) else { return false }
        draft.layout = placed.order
        draft.columns = placed.columns
        draft.rowStarts = placed.rowStarts
        withAnimation(reducedMotion ? nil : KesedarMotion.settle) { widgetDraft = draft }
        return true
    }

    private func beginWidgetEditing() {
        guard loaded, widgetDraft == nil else { return }
        widgetDraft = WidgetDraft(layout: widgetLayout, sizes: widgetSizes, columns: widgetColumns, options: overviewOptions, rowStarts: widgetRowStarts)
    }

    private func beginWidgetDrawer() {
        beginWidgetEditing()
        guard widgetDraft != nil else { return }
        directWidgetDrawer = true
    }

    private func applyQueuedWidgetDraft() {
        guard let queuedWidgetDraft else { return }
        self.queuedWidgetDraft = nil
        let arrival = queuedWidgetArrival
        queuedWidgetArrival = nil
        withAnimation(reducedMotion ? nil : KesedarMotion.settle) { widgetDraft = queuedWidgetDraft }
        if let arrival { widgetArrival = OverviewWidgetArrival(widget: arrival) }
    }

    private func finishWidgetDraft() {
        guard let draft = widgetDraft else { return }
        do {
            // The archived preview layout must never commit cached budget/favorite settings.
            let next = snapshot.withWidgetLayout(draft.layout, sizes: draft.sizes, columns: draft.columns, rowStarts: draft.rowStarts)
            try persist(next)
            withAnimation(reducedMotion ? nil : KesedarMotion.settle) { widgetDraft = nil }
            showToast("Widget düzeni kaydedildi")
        } catch { widgetSaveFailure = true }
    }

    private func showEntryToast() {
        guard let pendingEntryToast else { return }
        self.pendingEntryToast = nil
        showToast(pendingEntryToast)
    }

    private func showToast(_ message: String) {
        let token = UUID()
        toastToken = token
        withAnimation(reducedMotion ? nil : KesedarMotion.settle) { toast = message }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            guard toastToken == token else { return }
            withAnimation(reducedMotion ? nil : .easeOut(duration: 0.2)) { toast = nil }
        }
    }

    private func saveWidgetLayout(_ layout: [OverviewWidget], sizes: [OverviewWidget: OverviewSize],
                                  columns: [OverviewWidget: OverviewColumn]) throws {
        try persist(snapshot.withWidgetLayout(layout, sizes: sizes, columns: columns))
    }

    private func widgetPreview(_ widget: OverviewWidget, _ size: OverviewSize) -> AnyView {
        let sample = WidgetPreviewSample(month: month, localizeLabels: true)
        return AnyView(OverviewWidgets(layout: [widget], sizes: [widget: size], columns: [:],
                                       entries: sample.monthly, allEntries: sample.entries, goals: sample.goals,
                                       creditSettings: sample.credit, bankAccounts: sample.banks,
                                       options: sample.options, selectedMonth: month, priorSpending: 2_580_000,
                                       categories: sample.categories, paper: paper, ink: ink, hidden: hidden,
                                       shortcuts: sample.shortcuts,
                                       onQuick: { _, _ in }, onPrefill: { _ in }, onGoal: { _ in }, previewMode: true))
    }

    #if targetEnvironment(simulator)
    @MainActor
    private func verifyWidgetDragOnSimulator() {
        let url = URL.temporaryDirectory.appendingPathComponent("KesedarWidgetDragProof.txt")
        let sizes: [OverviewWidget: OverviewSize] = [.spending: .small, .net: .small]
        let start: [OverviewWidget] = [.combined, .spending, .net]
        let rowFlags: Set<OverviewWidget> = [.net]
        let name = "qa-widget-drag-\(UUID().uuidString).aesgcm"
        defer { try? FileManager.default.removeItem(at: Ledger.folder.appendingPathComponent(name)) }
        do {
            guard let paired = WidgetPlacement.move(.net, to: .vacant(.spending, .right), order: start,
                  sizes: sizes, columns: [:], rowStarts: rowFlags, compact: true),
                  paired.columns[.net] == .right,
                  let swapped = WidgetPlacement.move(.net, to: .card(.spending), order: paired.order,
                  sizes: sizes, columns: paired.columns, rowStarts: paired.rowStarts, compact: true),
                  swapped.order == [.combined, .net, .spending],
                  let moved = WidgetPlacement.move(.spending, to: .before(.combined), order: swapped.order,
                  sizes: sizes, columns: swapped.columns, rowStarts: swapped.rowStarts, compact: true),
                  moved.order == [.spending, .combined, .net],
                  let tail = WidgetPlacement.move(.combined, to: .end, order: moved.order, sizes: sizes,
                  columns: moved.columns, rowStarts: moved.rowStarts, compact: true),
                  tail.order == [.spending, .net, .combined],
                  let accessible = WidgetPlacement.move(.combined, to: .card(.spending), order: tail.order, sizes: sizes,
                  columns: tail.columns, rowStarts: tail.rowStarts, compact: false),
                  accessible.order.first == .combined, accessible.columns == tail.columns,
                  WidgetPlacement.move(.combined, to: .vacant(.net, .right), order: tail.order, sizes: sizes,
                  columns: tail.columns, rowStarts: tail.rowStarts, compact: true) == nil
            else { throw BackupError.format }
            let base = NativeSnapshot(entries: [], categories: [], goals: [], widgets: start, theme: "Sistem")
            let saved = base.withWidgetLayout(tail.order, sizes: sizes, columns: tail.columns, rowStarts: tail.rowStarts)
            try Ledger.save([saved], file: name)
            guard let restored = try Ledger.load([NativeSnapshot].self, file: name).first else { throw BackupError.format }
            try restored.validate()
            let grid = OverviewGrid.rows(restored.widgets, sizes: restored.widgetSizes ?? [:],
                         columns: restored.widgetColumns ?? [:], rowStarts: restored.widgetRowStarts ?? [], compactEnabled: true)
            guard grid.map(\.widgets) == [[.spending], [.net], [.combined]], grid[0].alignRight else { throw BackupError.format }
            try "PASS: vacant fill; slot swap; before row; end; large text; invalid target; separate aligned rows preserved after encrypted reload"
                .write(to: url, atomically: true, encoding: .utf8)
        } catch { try? "FAIL".write(to: url, atomically: true, encoding: .utf8) }
    }

    @MainActor
    private func verifyWidgetSaveOnSimulator() {
        let log = URL.temporaryDirectory.appendingPathComponent("KesedarWidgetSaveProof.txt")
        let filename = "qa-widget-layout-\(UUID().uuidString).aesgcm"
        defer { try? FileManager.default.removeItem(at: Ledger.folder.appendingPathComponent(filename)) }
        do {
            let row = Entry(title: "Sentetik işlem", cents: 12345, date: .now, income: false)
            let fresh = NativeSnapshot(entries: [row], categories: [], goals: [], widgets: [.combined], theme: "Sistem")
            // A changed layout can contain stale keys from the old snapshot. Neither invalid keys nor synthetic data leave this test.
            var old = fresh
            old.widgets = [.combined, .spending, .spending]
            old.widgetSizes = [.spending: .small, .recent: .large, .combined: .small]
            old.widgetColumns = [.spending: .left, .recent: .right, .combined: .right]
            guard (try? old.validate()) == nil else { throw BackupError.format }
            let tested = old.normalizingWidgetLayout()
            try tested.validate()
            guard tested.widgets == [.combined, .spending], tested.widgetSizes == [.spending: .small],
                  tested.widgetColumns == [.spending: .left] else { throw BackupError.format }
            try Ledger.save([tested], file: filename)
            let saved = try Ledger.load([NativeSnapshot].self, file: filename).first
            guard saved?.widgets == tested.widgets, saved?.widgetSizes == tested.widgetSizes,
                  saved?.widgetColumns == tested.widgetColumns, saved?.entries.first?.id == row.id,
                  saved?.entries.first?.cents == 12345 else { throw BackupError.format }
            let emptied = tested.withWidgetLayout([], sizes: [.spending: .small], columns: [.spending: .right])
            try emptied.validate()
            try Ledger.save([emptied], file: filename)
            let readEmpty = try Ledger.load([NativeSnapshot].self, file: filename).first
            guard readEmpty?.widgets.isEmpty == true, readEmpty?.entries.first?.id == row.id else { throw BackupError.format }
            try "PASS: invalid old layout reproduced; ordered save and empty layout survived encrypted reload; transaction preserved".write(to: log, atomically: true, encoding: .utf8)
        } catch {
            try? ("FAIL: " + String(describing: error)).write(to: log, atomically: true, encoding: .utf8)
        }
    }

    @MainActor
    private func renderMenuAudit() {
        Task { @MainActor in
            guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
            let folder = URL.temporaryDirectory.appendingPathComponent("KesedarMenuAudit", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let style = window.overrideUserInterfaceStyle
            let prior = snapshot
            defer {
                window.overrideUserInterfaceStyle = style
                auditColorScheme = nil
                menuPath = []
                tab = "Özet"
                apply(prior)
            }
            let sample = WidgetPreviewSample(month: month, stress: true, localizeLabels: true)
            entries = sample.entries; categories = sample.categories; goals = sample.goals
            creditSettings = sample.credit; bankAccounts = sample.banks
            overviewOptions = sample.options; shortcuts = sample.shortcuts
            var captured = 0
            @MainActor func capture(_ name: String) async {
                try? await Task.sleep(for: .milliseconds(590))
                let frame = folder.appendingPathComponent("frame.txt")
                let ack = folder.appendingPathComponent("ack-" + name)
                try? name.write(to: frame, atomically: true, encoding: .utf8)
                for _ in 0..<60 {
                    if FileManager.default.fileExists(atPath: ack.path) { captured += 1; return }
                    try? await Task.sleep(for: .milliseconds(140))
                }
            }
            for (mode, appearance) in [("light", UIUserInterfaceStyle.light), ("dark", UIUserInterfaceStyle.dark)] {
                window.overrideUserInterfaceStyle = appearance
                auditColorScheme = mode == "dark" ? .dark : .light
                for (name, title) in [("home", "Özet"), ("tx", "İşlemler"), ("cards", "Kartlar"), ("more", "Ayarlar")] {
                    menuPath = []; tab = title
                    await capture(mode + "-" + name)
                }
                for page in MobilePage.allCases {
                    menuPath = []
                    try? await Task.sleep(for: .milliseconds(340))
                    tab = page == .cardDetails ? "Kartlar" : "Ayarlar"
                    menuPath = [page]
                    await capture(mode + "-p-" + page.rawValue)
                }
                menuPath = []; tab = "Özet"
                beginWidgetDrawer()
                await capture(mode + "-drawer")
                directWidgetDrawer = false
                try? await Task.sleep(for: .milliseconds(450))
                widgetDraft = nil
                editingWidgets = true
                await capture(mode + "-editor")
                editingWidgets = false
                try? await Task.sleep(for: .milliseconds(450))
                adding = true
                await capture(mode + "-new")
                adding = false
                try? await Task.sleep(for: .milliseconds(450))
            }
            try? String(captured).write(to: folder.appendingPathComponent("ready.txt"), atomically: true, encoding: .utf8)
        }
    }

    @MainActor
    private func renderWidgetReferenceProof() {
        do {
            let folder = URL.temporaryDirectory.appendingPathComponent("KesedarWidgetProof", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            var count = 0
            let variants = [
                ("standard", CGFloat(390), DynamicTypeSize.large, true, false),
                ("narrow", CGFloat(320), DynamicTypeSize.large, true, false),
                ("largeText", CGFloat(320), DynamicTypeSize.accessibility2, true, false),
                ("empty", CGFloat(320), DynamicTypeSize.large, false, false),
                ("private", CGFloat(320), DynamicTypeSize.large, true, true)
            ]
            var report = ["widget,size,theme,variant,requested,actual,height"]
            var semanticReport: [String] = []
            let featuresOnly = ProcessInfo.processInfo.arguments.contains("--qa-widget-proof-features")
            let semanticEncoder = JSONEncoder()
            semanticEncoder.outputFormatting = [.sortedKeys]
            let legacy = [OverviewWidget.summary, .accounts].filter { !WidgetReference.catalog.contains($0) }
            for (index, widget) in (WidgetReference.catalog + legacy).enumerated() {
                if ProcessInfo.processInfo.arguments.contains("--qa-widget-proof-summary-only"), widget != .combined { continue }
                if featuresOnly, FeatureWidgetKind(widget) == nil { continue }
                for size in widget.reference.sizes {
                    if featuresOnly, size.standardHeight == nil { continue }
                    for theme in [ColorScheme.light, .dark] {
                        for (variant, screen, textSize, hasData, masked) in variants {
                            let width: CGFloat = size == .small && !textSize.isAccessibilitySize ? (screen - 44) / 2 : screen - 32
                            let color = MobileSkin(dark: theme == .dark)
                            let sample = WidgetPreviewSample(month: month, stress: variant != "standard")
                            let component = OverviewWidgets(layout: [widget], sizes: [widget: size], columns: [:],
                                entries: hasData ? sample.monthly : [], allEntries: hasData ? sample.entries : [],
                                goals: hasData ? sample.goals : [], creditSettings: hasData ? sample.credit : NativeCreditSettings(),
                                bankAccounts: hasData ? sample.banks : [], options: hasData ? sample.options : OverviewOptions(),
                                selectedMonth: month, priorSpending: hasData ? 2_580_000 : 0,
                                categories: hasData ? sample.categories : [], paper: color.paper, ink: color.ink,
                                hidden: masked, shortcuts: hasData ? sample.shortcuts : [], onQuick: { _, _ in },
                                onPrefill: { _ in }, onGoal: { _ in }, previewMode: true)
                            if featuresOnly, let feature = FeatureWidgetKind(widget), let model = component.featureWidgetContent(feature) {
                                let mode = theme == .dark ? "dark" : "light"
                                let payload = try semanticEncoder.encode(model)
                                semanticReport.append([feature.rawValue, size.rawValue, variant, mode, payload.base64EncodedString()].joined(separator: "\t"))
                            }
                            let view = component.frame(width: width).environment(\.colorScheme, theme)
                                .environment(\.dynamicTypeSize, textSize)
                            let renderer = ImageRenderer(content: view)
                            renderer.proposedSize = ProposedViewSize(width: width, height: nil)
                            renderer.scale = 1
                            guard let image = renderer.uiImage, let bytes = image.pngData(), !bytes.isEmpty else { continue }
                            let mode = theme == .dark ? "dark" : "light"
                            let file = folder.appendingPathComponent("\(index)-\(size.rawValue)-\(mode)-\(variant).png")
                            try bytes.write(to: file, options: .atomic)
                            report.append("\(index),\(size.rawValue),\(mode),\(variant),\(width),\(image.size.width),\(image.size.height)")
                            count += 1
                        }
                    }
                }
            }
            if featuresOnly {
                try semanticReport.joined(separator: "\n").write(to: folder.appendingPathComponent("features.tsv"), atomically: true, encoding: .utf8)
            }
            try report.joined(separator: "\n").write(to: folder.appendingPathComponent("audit.csv"), atomically: true, encoding: .utf8)
            try String(count).write(to: folder.appendingPathComponent("ready.txt"), atomically: true, encoding: .utf8)
        } catch {}
    }
    #endif

    private var snapshot: NativeSnapshot {
        var state = NativeSnapshot(entries: entries, categories: categories, goals: goals, widgets: widgetLayout, theme: theme, creditSettings: creditSettings, widgetSizes: widgetSizes, overviewOptions: overviewOptions, bankAccounts: bankAccounts, shortcuts: shortcuts, widgetColumns: widgetColumns, widgetRowStarts: widgetRowStarts, displayName: displayName, homeDashboardLayout: .read(homeDashboardLayout))
        state.walletPaymentMethods = walletPaymentMethods
        state.version = state.accountingVersion
        state.interfaceLanguage = interfaceLanguage
        state.defaultCurrency = defaultCurrency
        state.summaryCurrency = effectiveSummaryCurrency
        state.periodStartDay = periodStartDay
        state.categoryRules = categoryRules.isEmpty ? nil : categoryRules
        return state
    }

    @State private var displayedZone = TimeZone.current.identifier

    private func apply(_ state: NativeSnapshot, alreadyLocal: Bool = false) {
        transactionListCache.clear()
        displayName = state.displayName
        entries = alreadyLocal ? state.entries : NativeLedgerPostings.localized(state.entries)
        displayedZone = TimeZone.current.identifier
        categories = state.categories
        goals = state.goals
        let layout = state.normalizingWidgetLayout()
        widgetLayout = layout.widgets
        widgetSizes = layout.widgetSizes ?? [:]
        widgetColumns = layout.widgetColumns ?? [:]
        widgetRowStarts = layout.widgetRowStarts ?? []
        theme = state.theme
        creditSettings = state.creditSettings ?? NativeCreditSettings()
        overviewOptions = state.overviewOptions ?? OverviewOptions()
        bankAccounts = state.bankAccounts ?? []
        walletPaymentMethods = state.walletPaymentMethods
        shortcuts = state.shortcuts ?? []
        categoryRules = state.categoryRules ?? []
        entryRevision = UUID()
    }

    private func persist(_ proposed: NativeSnapshot) throws {
        guard !resetPending else { throw BackupError.encryption }
        try Ledger.settleRecoveryJournalIfNeeded()
        var next = proposed
        let validCategories = Set(next.categories.map(\.id))
        next.categoryRules = next.categoryRules?.filter { validCategories.contains($0.category) }
        next.version = next.accountingVersion
        try next.validate()
        let checkpointFailure = stageAutomaticRecoveryIfNeeded(next: &next)
        do {
            try Ledger.save([next], file: NativeSnapshot.currentFile)
        } catch {
            // The previous snapshot wasn't committed; the recovery journal discards
            // this staging file and retains the last known-good recovery point.
            try? Ledger.settleRecoveryJournalIfNeeded()
            throw error
        }
        apply(next, alreadyLocal: true)
        if let checkpointFailure { restoreSecurityNotice = checkpointFailure }
        do {
            try Ledger.settleRecoveryJournal(active: next)
            refreshRecoveryDate()
        } catch {
            restoreSecurityNotice = "Yerel kurtarma kopyası oluşturulamadı."
        }
        if loaded { updateClassicHomeWidget() }
    }

    private func stageAutomaticRecoveryIfNeeded(next: inout NativeSnapshot) -> String? {
        guard loaded, [1, 2].contains(automaticRecovery), UIApplication.shared.isProtectedDataAvailable else { return nil }
        let active = Ledger.folder.appendingPathComponent(NativeSnapshot.currentFile)
        let recovery = Ledger.folder.appendingPathComponent(NativeSnapshot.recoveryFile)
        guard FileManager.default.fileExists(atPath: active.path) else { return nil }
        if automaticRecovery == 2, let modified = try? recovery.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Calendar.current.isDateInToday(modified) { return nil }
        do {
            let prior = try Ledger.load([NativeSnapshot].self, file: NativeSnapshot.currentFile)
            guard prior.count == 1, var current = prior.first else { throw BackupError.format }
            try current.validate()
            let token = UUID()
            current.recoveryCommitID = token
            try Ledger.save([current], file: Ledger.stagedRecoveryFile)
            next.recoveryCommitID = token
            return nil
        } catch { return "Yerel kurtarma kopyası oluşturulamadı." }
    }

    private var selectedDisplayCalendar: Calendar {
        var cal = Calendar.current
        if [1, 2, 7].contains(firstWeekday) { cal.firstWeekday = firstWeekday }
        return cal
    }

    private var noticeRefreshKey: String {
        [noticeJSON, String(backupReminderDays), String(lastBackupExport), String(noticeFirstOpened), String(periodStartDay),
         interfaceLanguage, String(hidden), String(appLockEnabled), String(loaded), String(scenePhase == .active), entryRevision.uuidString].joined(separator: "|")
    }

    @MainActor private func rescheduleNotices() async {
        guard loaded, scenePhase == .active else { return }
        let options = KesedarNoticeOptions.read(noticeJSON)
        let center = UNUserNotificationCenter.current()
        noticeAuthorization = await center.notificationSettings().authorizationStatus
        guard !Task.isCancelled else { return }
        if noticeFirstOpened == 0, backupReminderDays != 0 { noticeFirstOpened = Date.now.timeIntervalSince1970; return }
        if options.hasEnabled || backupReminderDays != 0 {
            let backup = KesedarFirstBackup.recordedDate(lastBackupExport)
            let plan = KesedarLocalNotices.plan(options, entries: entries, credit: creditSettings, budget: overviewOptions,
                backupDays: backupReminderDays, lastBackup: backup, firstOpened: Date(timeIntervalSince1970: noticeFirstOpened),
                hidden: hidden || appLockEnabled, periodDay: periodStartDay)
            do { noticeSummary = try await KesedarLocalNotices.sync(plan); noticeFailed = false }
            catch is CancellationError { }
            catch { noticeFailed = true }
        } else {
            do { noticeSummary = try await KesedarLocalNotices.sync([]); noticeFailed = false }
            catch is CancellationError { }
            catch { noticeFailed = true }
        }
    }

    private func notificationBinding(_ key: WritableKeyPath<KesedarNoticeOptions, Bool>) -> Binding<Bool> {
        Binding(get: { KesedarNoticeOptions.read(noticeJSON)[keyPath: key] }, set: { value in
            var options = KesedarNoticeOptions.read(noticeJSON)
            options[keyPath: key] = value
            noticeJSON = options.json
            if key == \.amounts, !value { KesedarLocalNotices.revokeAmountPreviews() }
        })
    }

    private var notificationLead: Binding<Int> {
        Binding(get: { KesedarNoticeOptions.read(noticeJSON).leadDays }, set: { days in
            var options = KesedarNoticeOptions.read(noticeJSON)
            options.leadDays = days
            noticeJSON = options.json
        })
    }

    private func requestNoticePermission() {
        Task {
            if noticeAuthorization == .denied, let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                settingsOpenURL(url)
                return
            }
            do {
                _ = try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                await rescheduleNotices()
            } catch { noticeFailed = true }
        }
    }

    private func loadDashboard() async {
        guard !loaded, UIApplication.shared.isProtectedDataAvailable else { return }
        if resetPending || FileManager.default.fileExists(atPath: Ledger.resetMarker.path) {
            resetPending = true
            do { try finishLocalErase() } catch { restoreSecurityNotice = "Yerel silme tamamlanamadı. Cihazın kilidini açıp tekrar dene." }
            return
        }
        refreshRecoveryDate()
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--qa-open-cards") { tab = "Kartlar" }
        #endif
        do {
            let saved = try Ledger.load([NativeSnapshot].self, file: NativeSnapshot.currentFile)
            do { try Ledger.settleRecoveryJournal(active: saved.first) }
            catch { restoreSecurityNotice = "Önceki yerel kopya dönüştürülüyor. Gerekirse uygulamayı yeniden aç." }
            refreshRecoveryDate()
            let legacyFiles = ["ledger.aesgcm", "categories.aesgcm", "goals.aesgcm", "widgets.aesgcm"]
            let hasLegacyStore = legacyFiles.contains {
                FileManager.default.fileExists(atPath: Ledger.folder.appendingPathComponent($0).path)
            }
            let hasSnapshotFile = FileManager.default.fileExists(
                atPath: Ledger.folder.appendingPathComponent(NativeSnapshot.currentFile).path)
            let state: NativeSnapshot
            if let prior = saved.first { state = prior }
            else {
                state = NativeSnapshot(
                    entries: try Ledger.load([Entry].self),
                    categories: try (hasLegacyStore || hasSnapshotFile || welcomeCompleted
                        ? Ledger.load([LedgerCategory].self, file: "categories.aesgcm")
                        : LedgerCategory.restoredDefaults(preserving: [])),
                    goals: try Ledger.load([NativeGoal].self, file: "goals.aesgcm"),
                    widgets: try Ledger.load([[OverviewWidget]].self, file: "widgets.aesgcm").first ?? OverviewWidget.initial,
                    theme: theme
                )
            }
            let usableState = state.normalizingWidgetLayout()
            try usableState.validate()
            apply(usableState)
            if tab == "Özet", menuPath.isEmpty,
               NativeAppearancePrefs.launchChoices.contains(where: { $0.0 == appearanceLaunch }) { tab = appearanceLaunch }
            loaded = true
            ledgerUnavailable = false
            importStagedWebExpenses()
            postMonthlyEntries()
            _ = KesedarWidgetStore.removeLegacy()
            // Cold launch is also a recovery path for the widget's stale empty timeline.
            updateClassicHomeWidget(forceReload: true)
            var invokesOtherTest = false
            #if targetEnvironment(simulator)
            invokesOtherTest = ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--qa-") && $0 != "--qa-onboarding" }
            #endif
            let existingData = saved.first != nil || !entries.isEmpty || hasLegacyStore || hasSnapshotFile
            if !welcomeCompleted && !existingData && !invokesOtherTest { showWelcome = true }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--qa-open-widget-drawer") {
                beginWidgetDrawer()
            }
            if ProcessInfo.processInfo.arguments.contains("--qa-render-widget-reference") {
                renderWidgetReferenceProof()
            }
            if ProcessInfo.processInfo.arguments.contains("--qa-widget-save") {
                verifyWidgetSaveOnSimulator()
            }
            for argument in ProcessInfo.processInfo.arguments {
                switch argument {
                case "--qa-transfer-fixtures":
                    let fixture = WidgetPreviewSample(month: month)
                    let start = Calendar.current.dateInterval(of: .month, for: month)!.start
                    let odd = Entry(title: "=1+2 < &", cents: 10001, date: start, income: false,
                                    card: "Bonus", categoryID: fixture.categories[0].id, installments: 3,
                                    note: "Test Notu: ı İ ş ç & <")
                    let state = NativeSnapshot(entries: fixture.entries + [odd], categories: fixture.categories,
                        goals: fixture.goals, widgets: OverviewWidget.initial, theme: "Sistem",
                        creditSettings: fixture.credit, overviewOptions: fixture.options, bankAccounts: fixture.banks)
                    let folder = URL.temporaryDirectory
                    try KesedarExcel.workbook(state).write(to: folder.appendingPathComponent("Kesedar-test.xlsx"))
                    let plain = try JSONEncoder().encode(state)
                    let key = "Kesedar-Synthetic-Test-Only-42"
                    let blob = try BackupCodec.seal(plain, password: key)
                    let roundTrip = try NativeSnapshot.decode(BackupCodec.open(blob, password: key))
                    guard roundTrip.entries.count == state.entries.count,
                          roundTrip.entries.last?.cents == odd.cents,
                          roundTrip.goals.count == state.goals.count,
                          roundTrip.widgets == state.widgets,
                          (try? BackupCodec.open(blob, password: key + "-wrong")) == nil else { throw BackupError.format }
                    var modified = blob
                    modified[modified.index(before: modified.endIndex)] ^= 1
                    guard (try? BackupCodec.open(modified, password: key)) == nil else { throw BackupError.format }
                    try blob.write(to: folder.appendingPathComponent("Kesedar-synthetic-test.kesedar"))
                    try "OK".write(to: folder.appendingPathComponent("kesedar-transfer-ready"), atomically: true, encoding: .utf8)
                case "--qa-release57":
                    let now = Date.now
                    let income = Entry(title: "QA 57 income", cents: 44000, date: now, income: true)
                    let fund = Entry(title: "QA 57 investment", cents: 8000, date: now, income: false, investment: true)
                    let payment = Entry(title: "QA 57 payment", cents: 3500, date: now, income: false, card: "Bonus", cardPayment: true)
                    let expenditure = Entry(title: "QA 57 expense", cents: 1100, date: now, income: false)
                    let account = NativeBankAccount(name: "QA empty 57", opening: 0, openingDate: now)
                    let goal = NativeGoal(title: "QA goal", target: 9000, amounts: [fund.id: 4000])
                    let archivedGoal = NativeGoal(title: "QA archived goal", target: 8000, closed: true, amounts: [fund.id: 4000])
                    let seeded = NativeSnapshot(entries: [income, fund, payment, expenditure], categories: [], goals: [goal, archivedGoal],
                        widgets: OverviewWidget.initial, theme: "Sistem", bankAccounts: [account], interfaceLanguage: "en", defaultCurrency: "EUR")
                    let data = try JSONEncoder().encode(seeded)
                    let decoded = try NativeSnapshot.decode(data)
                    let removed = try decoded.removingEntry(fund.id)
                    let removedAll = try removed.removingEntry(income.id).removingEntry(payment.id)
                    var legacy = seeded
                    legacy.interfaceLanguage = nil; legacy.defaultCurrency = nil
                    guard decoded.interfaceLanguage == "en", decoded.defaultCurrency == "EUR",
                          removed.goals.map(\.saved) == [0, 0], removed.entries.count == 3,
                          removedAll.entries.map(\.id) == [expenditure.id],
                          try NativeSnapshot.decode(JSONEncoder().encode(legacy)).interfaceLanguage == nil
                    else { throw BackupError.format }
                    let file = URL.temporaryDirectory.appendingPathComponent("kesedar57-model-pass")
                    try Data("OK".utf8).write(to: file, options: .atomic)
                    apply(seeded)
                    interfaceLanguage = "en"
                    tab = "İşlemler"
                case "--qa-rc55-store-demo", "--qa-rc55-export":
                    let sample = WidgetPreviewSample(month: month, stress: false, localizeLabels: true)
                    let english = L10n.resolve(L10n.currentSelection).id != "tr"
                    let opening = Calendar.current.date(byAdding: .day, value: -18, to: Date.now) ?? .now
                    let euro = NativeBankAccount(name: english ? "Travel account" : "Seyahat hesabı",
                                                 opening: 55_000, openingDate: opening, currencyCode: "EUR")
                    let salary = Entry(title: english ? "Trip refund" : "Seyahat iadesi",
                                       cents: 1_250, date: .now, income: true, cashAccountID: euro.id, currencyCode: "EUR")
                    let lodging = Entry(title: english ? "Test Hotel" : "Test Otel",
                                        cents: 5_990, date: .now, income: false, cashAccountID: euro.id, currencyCode: "EUR")
                    var settings = sample.options
                    settings.setBudget(.init(monthly: 27_500), for: "EUR")
                    let demo = NativeSnapshot(version: 3, entries: sample.entries + [salary, lodging],
                        categories: sample.categories, goals: sample.goals, widgets: OverviewWidget.initial,
                        theme: "Sistem", creditSettings: sample.credit, overviewOptions: settings, bankAccounts: sample.banks + [euro])
                    try demo.validate()
                    apply(demo)
                    if argument == "--qa-rc55-export" {
                        let encrypted = try BackupCodec.seal(JSONEncoder().encode(demo), password: "Kesedar-Synthetic-RC55-Only")
                        try encrypted.write(to: URL.temporaryDirectory.appendingPathComponent("Kesedar-RC55-synthetic.kesedar"))
                    }
                case "--qa-wallet-parity":
                    // Synthetic, simulator-only ledger for the supplied Cüzdan reference.
                    let sample = WidgetPreviewSample(month: month, localizeLabels: true)
                    let calendar = Calendar.current
                    let today = calendar.startOfDay(for: .now)
                    let baseline = calendar.date(byAdding: .day, value: -65, to: today) ?? today
                    var walletCredit = sample.credit
                    walletCredit.cards["Shop&Fly"] = .init(limit: 12_500_000, cutoffDay: 27, dueDay: 7,
                        openingDebt: 0, openingDebtDate: baseline, openingAtStartOfDay: true)
                    walletCredit.cards["Bonus"] = .init(limit: 9_000_000, cutoffDay: 24, dueDay: 4,
                        openingDebt: 0, openingDebtDate: baseline, openingAtStartOfDay: true)
                    let shape: [Int64] = [1900,4000,1100,3000,6100,7200,2500,1300,3500,4600,5500,6500,2800]
                    let days = shape.enumerated().compactMap { index, value -> Entry? in
                        guard let date = calendar.date(byAdding: .day, value: index - shape.count + 1, to: today) else { return nil }
                        return Entry(title: "QA Harcama " + String(index + 1), cents: value * 10, date: date, income: false, card: "Shop&Fly")
                    }
                    let other = Entry(title: "QA Yalnız Bonus", cents: 1_234_500, date: today, income: false, card: "Bonus")
                    let fixture = NativeSnapshot(entries: days + [other], categories: sample.categories, goals: [],
                        widgets: OverviewWidget.initial, theme: "Sistem", creditSettings: walletCredit,
                        overviewOptions: sample.options, bankAccounts: sample.banks)
                    var demo = fixture
                    demo.version = demo.accountingVersion
                    try demo.validate()
                    apply(demo)
                case "--qa-privacy-fixture", "--qa-widget-privacy-optin":
                    let row = Entry(title: "QA Finance Marker 52", cents: 13579, date: .now, income: false)
                    let state = NativeSnapshot(entries: [row], categories: [], goals: [], widgets: [], theme: "Sistem")
                    let filename = "qa-private-\(UUID()).aesgcm"
                    let probe = Ledger.folder.appendingPathComponent(filename)
                    defer { try? FileManager.default.removeItem(at: probe) }
                    try Ledger.save([state], file: filename)
                    let encrypted = try Data(contentsOf: probe)
                    let restored = try Ledger.load([NativeSnapshot].self, file: filename)
                    guard encrypted.range(of: Data(row.title.utf8)) == nil, restored.first?.entries.first?.id == row.id,
                          try Ledger.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true
                    else { throw BackupError.format }
                    let password = "Kesedar-strong-synthetic-52"
                    let clear = try JSONEncoder().encode(state)
                    let one = try BackupCodec.seal(clear, password: password), two = try BackupCodec.seal(clear, password: password)
                    var tampered = one; tampered[tampered.index(before: tampered.endIndex)] ^= 1
                    guard one != two, try BackupCodec.open(one, password: password) == clear,
                          (try? BackupCodec.open(one, password: password + "_wrong")) == nil,
                          (try? BackupCodec.open(tampered, password: password)) == nil
                    else { throw BackupError.format }
                    entries = [row]; tab = "İşlemler"
                    updateClassicHomeWidget()
                    if argument == "--qa-widget-privacy-optin" {
                        guard let widget = KesedarWidgetStore.load(), widget.spent == row.cents else { throw BackupError.format }
                        try "OK".write(to: URL.temporaryDirectory.appendingPathComponent("kesedar-widget-optin-ready"), atomically: true, encoding: .utf8)
                    } else {
                        if let widget = KesedarWidgetStore.load() {
                            guard widget.spent == nil, widget.priorSpent == nil, widget.comparableCurrentSpent == nil, widget.leadCategory == nil else { throw BackupError.format }
                        }
                        try "OK".write(to: URL.temporaryDirectory.appendingPathComponent("kesedar-privacy-ready"), atomically: true, encoding: .utf8)
                    }
                case "--qa-budget-funding-regression":
                    let market = LedgerCategory(name: "QA Market"), restaurant = LedgerCategory(name: "QA Restoran")
                    let opening = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now
                    let bankA = NativeBankAccount(name: "QA Bank A", opening: 30000, openingDate: opening, currencyCode: "EUR")
                    let bankB = NativeBankAccount(name: "QA Bank B", opening: 30000, openingDate: opening, currencyCode: "EUR")
                    let sample = Entry(title: "QA Split Rent", cents: 1500, date: .now, income: false,
                        installments: 3, cashAccountID: bankA.id, currencyCode: "EUR", cashInstallmentTreatment: .upfront)
                    var options = OverviewOptions(favoriteCategory: market.id, categoryBudget: 500000)
                    options.setBudget(.init(category: 20000), for: "EUR")
                    options.setBudgetCategory(market.id, for: "EUR")
                    let state = NativeSnapshot(version: 5, entries: [sample], categories: [market, restaurant], goals: [],
                        widgets: [], theme: "Sistem", overviewOptions: options, bankAccounts: [bankA, bankB])
                    try state.validate()
                    apply(state)
                    month = .now; tab = "İşlemler"
                case "--qa-global-budget":
                    let calendar = Calendar.current
                    let now = Date.now
                    let opening = calendar.date(byAdding: .day, value: -2, to: now) ?? now
                    let past = calendar.date(byAdding: .month, value: -1, to: now) ?? now
                    let account = NativeBankAccount(name: "QA Euro", opening: 10000, openingDate: opening, currencyCode: "EUR")
                    let local = NativeBankAccount(name: "QA TRY", opening: 10000, openingDate: opening)
                    let yen = NativeBankAccount(name: "QA Yen", opening: 2000, openingDate: opening, currencyCode: "JPY")
                    let market = LedgerCategory(name: "QA Market")
                    let values: [Entry] = [
                        Entry(title: "QA Euro spending", cents: 2150, date: now, income: false, categoryID: market.id,
                              cashAccountID: account.id, currencyCode: "EUR"),
                        Entry(title: "QA Euro income", cents: 500, date: now, income: true,
                              cashAccountID: account.id, currencyCode: "EUR"),
                        Entry(title: "QA Prior Euro", cents: 8500, date: past, income: false,
                              cashAccountID: account.id, currencyCode: "EUR"),
                        Entry(title: "QA TRY spending", cents: 3300, date: now, income: false,
                              cashAccountID: local.id),
                        Entry(title: "QA Yen spending", cents: 850, date: now, income: false,
                              cashAccountID: yen.id, currencyCode: "JPY")
                    ]
                    var options = OverviewOptions(favoriteCategory: market.id, monthlyBudget: 10000)
                    options.setBudget(.init(monthly: 4500, category: 2500), for: "EUR")
                    options.setBudgetCategory(market.id, for: "EUR")
                    options.setBudget(.init(monthly: 1200), for: "JPY")
                    let state = NativeSnapshot(version: 3, entries: values, categories: [market], goals: [],
                        widgets: [], theme: "Sistem", overviewOptions: options, bankAccounts: [account, local, yen])
                    try state.validate()
                    let monthRows = InstallmentSchedule.rows(values, in: now)
                    let progress = NativeBudgetProgress.rows(options: options, monthRows: monthRows)
                    let totals = NativeBankTotal.rows(accounts: [account, local, yen], entries: values)
                    var wrong = state; wrong.entries[0].cashAccountID = local.id
                    var legacy = state; legacy.version = 2
                    let v1 = NativeSnapshot(entries: [values[3]], categories: [], goals: [], widgets: [], theme: "Sistem",
                                            overviewOptions: .init(monthlyBudget: 10000), bankAccounts: [local])
                    let v2 = NativeSnapshot(version: 2, entries: [
                        Entry(title: "QA old EUR", cents: 550, date: now, income: false, currencyCode: "EUR")
                    ], categories: [], goals: [], widgets: [], theme: "Sistem")
                    let encoder = JSONEncoder()
                    let password = "Kesedar-Global-Synthetic-54"
                    let blob = try BackupCodec.seal(encoder.encode(state), password: password)
                    let reopened = try NativeSnapshot.decode(BackupCodec.open(blob, password: password))
                    guard reopened.accountingVersion == 3, reopened.bankAccounts?.first?.currency == "EUR",
                          reopened.overviewOptions?.budget(for: "EUR").monthly == 4500,
                          try NativeSnapshot.decode(encoder.encode(v1)).bankAccounts?.first?.currency == "TRY",
                          try NativeSnapshot.decode(encoder.encode(v2)).entries.first?.currency == "EUR",
                          (try? wrong.validate()) == nil, (try? legacy.validate()) == nil,
                          totals.first(where: { $0.id == "EUR" })?.amount == 8350,
                          totals.first(where: { $0.id == "TRY" })?.amount == 6700,
                          totals.first(where: { $0.id == "JPY" })?.amount == 1150,
                          progress.first(where: { $0.id == "EUR-month" })?.remaining == 2350,
                          progress.first(where: { $0.id == "EUR-category" })?.remaining == 350,
                          progress.first(where: { $0.id == "JPY-month" })?.remaining == 350,
                          progress.first(where: { $0.id == "TRY-month" })?.remaining == 6700
                    else { throw BackupError.format }
                    apply(state); month = now; tab = "Ayarlar"; menuPath = [.planning]
                    let folder = URL.temporaryDirectory
                    try KesedarExcel.workbook(state).write(to: folder.appendingPathComponent("Kesedar-global54-test.xlsx"))
                    try "OK".write(to: folder.appendingPathComponent("kesedar-global54-ready"), atomically: true, encoding: .utf8)
                case "--qa-currency-sample":
                    let now = Date.now
                    let sample = [
                        Entry(title: "QA TRY", cents: 12345, date: now, income: false),
                        Entry(title: "QA USD", cents: 1001, date: now, income: false, installments: 3, currencyCode: "USD"),
                        Entry(title: "QA EUR", cents: 1450, date: now, income: true, currencyCode: "EUR"),
                        Entry(title: "QA JPY", cents: 200, date: now, income: false, currencyCode: "JPY"),
                        Entry(title: "QA KWD", cents: 1234, date: now, income: false, currencyCode: "KWD")
                    ]
                    entries = sample; month = now; tab = "İşlemler"
                    let qa = NativeSnapshot(version: 2, entries: sample, categories: [], goals: [], widgets: [], theme: "Sistem")
                    let legacy = NativeSnapshot(entries: [sample[0]], categories: [], goals: [], widgets: [], theme: "Sistem")
                    let encoder = JSONEncoder()
                    let decoder = JSONDecoder()
                    let decoded = try NativeSnapshot.decode(encoder.encode(qa))
                    guard decoded.entries.map(\.currency) == sample.map(\.currency),
                          try NativeSnapshot.decode(encoder.encode(legacy)).entries.first?.currency == "TRY",
                          let oldObject = try JSONSerialization.jsonObject(with: encoder.encode(legacy)) as? [String: Any],
                          !(oldObject["entries"] as? [[String: Any]] ?? []).contains(where: { $0["currencyCode"] != nil }),
                          NativeCurrency.totals(InstallmentSchedule.rows(sample, in: now)).first(where: { $0.id == "USD" })?.spending == 334,
                          NativeCurrency.totals(InstallmentSchedule.rows(sample, in: now)).first(where: { $0.id == "TRY" })?.spending == 12345,
                          NativeEntryPrefill.parse("Shop 10.01 USD")?.currency == "USD",
                          NativeEntryPrefill.parse("Shop JPY 250")?.cents == 250,
                          NativeEntryPrefill.parse("Shop 1.234 KWD")?.cents == 1234,
                          NativeEntryPrefill.parse("Shop 1.23 JPY") == nil,
                          NativeEntryPrefill.parse("Shop 250 TRY")?.cents == 25000,
                          NativeEntryPrefill.parse("Shop €1.25")?.currency == "EUR"
                    else { throw BackupError.format }
                    var wrong = qa; wrong.version = 1
                    var linked = qa; linked.entries[1].card = "QA"
                    guard (try? wrong.validate()) == nil, (try? linked.validate()) == nil,
                          (try? decoder.decode(NativeSnapshot.self, from: encoder.encode(legacy)))?.version == 1
                    else { throw BackupError.format }
                    let folder = FileManager.default.temporaryDirectory
                    let key = "Kesedar-FX-Synthetic-51"
                    let cipher = try BackupCodec.seal(encoder.encode(qa), password: key)
                    let restored = try NativeSnapshot.decode(BackupCodec.open(cipher, password: key))
                    guard restored.entries.map(\.cents) == sample.map(\.cents) else { throw BackupError.format }
                    try KesedarExcel.workbook(qa).write(to: folder.appendingPathComponent("Kesedar-currency-test.xlsx"))
                    try "OK".write(to: folder.appendingPathComponent("kesedar-currency-ready"), atomically: true, encoding: .utf8)
                #if DEBUG
                case "--qa-settings-model":
                    try SettingsFeatureProof.run()
                    try "OK".write(to: FileManager.default.temporaryDirectory.appendingPathComponent("kesedar-settings-model.ok"),
                                   atomically: true, encoding: .utf8)
                #endif
                case "--qa-ledger-tools":
                    let source = LedgerCategory(name: "QA Category A"), target = LedgerCategory(name: "QA Category B")
                    let purchase = Entry(title: "QA Card Purchase", cents: 15000, date: .now, income: false,
                        card: "Bonus", categoryID: source.id)
                    let fund = Entry(title: "QA Investment", cents: 10000, date: .now, income: false, investment: true)
                    let rent = Entry(title: "QA Monthly Rent", cents: 2500, date: .now, income: false)
                    let goal = NativeGoal(title: "QA Goal A", target: 18000, amounts: [fund.id: 5000])
                    let state = NativeSnapshot(entries: [purchase, fund, rent], categories: [source, target], goals: [goal],
                        widgets: [], theme: "Sistem")
                    try state.validate()
                    apply(state); month = .now; tab = "İşlemler"
                case "--qa-photo-review":
                    if entries.isEmpty {
                        categories = [LedgerCategory(name: "Market"), LedgerCategory(name: "Restoran & Kafe")]
                        creditSettings = NativeCreditSettings()
                    }
                case "--qa-first-backup-reset":
                    lastBackupExport = 0
                    initialBackupSnoozedUntil = 0
                case "--qa-home-quick":
                    let now = Date.now
                    let coffee = LedgerCategory(name: "Kahve")
                    let rows = (0..<3).compactMap { offset in
                        Calendar.current.date(byAdding: .day, value: -offset, to: now).map {
                            Entry(title: "Kahve", cents: 6500, date: $0, income: false, categoryID: coffee.id)
                        }
                    }
                    // This fixture must not keep goal allocations or other references from a previous QA launch.
                    let state = NativeSnapshot(entries: rows, categories: [coffee], goals: [], widgets: [], theme: "Sistem")
                    try state.validate()
                    apply(state)
                    homeDashboardLayout = KesedarHomeLayout.standard.encoded
                    lastBackupExport = now.timeIntervalSince1970
                    month = now; tab = "Özet"
                case "--qa-p0-finance":
                    let cal = Calendar.current
                    let today = homeClock
                    let tomorrow = cal.date(byAdding: .day, value: 1, to: today) ?? today
                    entries = [Entry(title: "QA posted", cents: 488258, date: today, income: false),
                               Entry(title: "QA planned", cents: 61500, date: tomorrow, income: false)]
                    creditSettings = .init(cards: ["Shop&Fly": .init(limit: 500000, cutoffDay: 20, dueDay: 7)])
                    bankAccounts = []
                    lastBackupExport = today.timeIntervalSince1970
                    month = today
                    tab = "Özet"
                case "--qa-reports-sample":
                    let sample = WidgetPreviewSample(month: month)
                    entries = sample.entries; categories = sample.categories; goals = sample.goals
                    creditSettings = sample.credit; overviewOptions = sample.options
                    bankAccounts = sample.banks; shortcuts = sample.shortcuts
                case "--qa-reports-empty":
                    entries = []
                case "--qa-screen=tx": tab = "İşlemler"
                case "--qa-transaction-icons":
                    tab = "İşlemler"
                    let sample = WidgetPreviewSample(month: month)
                    entries = sample.entries
                    categories = sample.categories
                    bankAccounts = sample.banks
                case "--qa-screen=cards": tab = "Kartlar"
                case "--qa-screen=card-installments": tab = "Kartlar"
                case "--qa-screen=more": tab = "Ayarlar"
                case "--qa-screen=new": selectTabOrAddExpense("Ekle")
                case "--qa-motion-tour": motionTour()
                case "--qa-audit-menus": renderMenuAudit()
                case "--qa-editor": editingWidgets = true
                case "--qa-widget-drag":
                    tab = "Özet"
                    beginWidgetEditing()
                    verifyWidgetDragOnSimulator()
                case "--qa-widget-context":
                    tab = "Özet"
                    beginWidgetEditing()
                    widgetInSettings = widgetDraft?.layout.first
                default:
                    if argument.hasPrefix("--qa-menu="),
                       let page = MobilePage(rawValue: String(argument.dropFirst("--qa-menu=".count))) {
                        tab = page == .cardDetails ? "Kartlar" : "Ayarlar"
                        menuPath = page == .settings ? [] : [page]
                    }
                }
            }
            #endif
        } catch {
            if !loaded { ledgerUnavailable = UIApplication.shared.isProtectedDataAvailable }
            else { failure = true }
        }
    }

    private func refreshLivePeriod(now: Date = .now) {
        let calendar = Calendar.current
        if loaded, displayedZone != calendar.timeZone.identifier {
            entries = NativeLedgerPostings.localized(entries, calendar: calendar)
            displayedZone = calendar.timeZone.identifier
            transactionListCache.clear()
            entryRevision = UUID()
        }
        if !calendar.isDate(now, inSameDayAs: observedPeriodAt) {
            month = FinancePeriod.followCurrent(month, observedAt: observedPeriodAt, now: now,
                                               day: periodStartDay, calendar: calendar)
        }
        observedPeriodAt = now
    }

    private func updateClassicHomeWidget(forceReload: Bool = false) {
        let calendar = Calendar.current
        let now = Date.now
        let start = FinancePeriod.start(now, day: periodStartDay, calendar: calendar)
        let currency = effectiveSummaryCurrency
        var snapshot: KesedarWidgetBalance
        if hidden || !widgetAmountsAllowed {
            if KesedarWidgetStore.load()?.spent != nil {
                _ = KesedarWidgetStore.clearAll()
                WidgetCenter.shared.reloadTimelines(ofKind: KesedarWidgetStore.kind)
            }
            snapshot = KesedarWidgetBalance(month: start, spent: nil)
        } else {
            let current = FinancePeriod.start(month, day: periodStartDay) == start
                ? monthlyAllCurrencies : FinancePeriod.rows(entries, in: now, day: periodStartDay)
            let realizedEnd = FinancePeriod.realizedEnd(in: now, through: now, day: periodStartDay, calendar: calendar)
            let comparisons = FinancePeriod.comparisonEnds(in: now, through: now, day: periodStartDay, calendar: calendar)
            let expenses = current.filter { $0.currency == currency && $0.isExpense && $0.date < realizedEnd }
            let total = expenses.reduce(Int64.zero) { $0 + $1.cents }
            let previous = FinancePeriod.move(now, by: -1, day: periodStartDay, calendar: calendar)
            let last = FinancePeriod.rows(entries.filter { $0.currency == currency }, in: previous,
                                          day: periodStartDay, calendar: calendar)
                .filter { $0.isExpense && $0.date < comparisons.previous }
                .reduce(Int64.zero) { $0 + $1.cents }
            let comparableCurrent = expenses.filter { $0.date < comparisons.current }.reduce(Int64.zero) { $0 + $1.cents }
            let categoryByID = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            let totals = Dictionary(grouping: expenses, by: \.categoryID)
                .map { row in
                    (key: row.key, total: row.value.reduce(Int64.zero) { $0 + $1.cents })
                }
            let lead = totals.sorted {
                if $0.total != $1.total { return $0.total > $1.total }
                return ($0.key?.uuidString ?? "") < ($1.key?.uuidString ?? "")
            }.first
            let name = lead.map { $0.key.flatMap { categoryByID[$0] } ?? L10n.text("Kategorisiz", language: interfaceLanguage) }
            snapshot = KesedarWidgetBalance(month: start, spent: total, priorSpent: last, comparableCurrentSpent: comparableCurrent,
                                            leadCategory: name.map { String($0.prefix(80)) }, leadSpent: lead?.total)
        }
        if currency != NativeCurrency.primary {
            snapshot.currencyCode = currency
            snapshot.currencyDigits = NativeCurrency.digits(currency)
        }
        snapshot.language = L10n.resolve(interfaceLanguage).id
        snapshot.periodEnd = FinancePeriod.end(now, day: periodStartDay)
        snapshot.presentation = hidden || !widgetAmountsAllowed ? nil : .current
        if KesedarWidgetStore.publish(snapshot) || forceReload {
            WidgetCenter.shared.reloadTimelines(ofKind: KesedarWidgetStore.kind)
        }
    }

    private var initialWelcomeCurrency: String {
        guard showWelcome,
              UserDefaults.standard.object(forKey: NativeCurrency.preferenceKey) == nil,
              let local = Locale.current.currency?.identifier, NativeCurrency.supported.contains(local)
        else { return defaultCurrency }
        return local
    }

    private func studioHomePreview(_ layout: KesedarHomeLayout, focus: KesedarHomePreviewFocus) -> AnyView {
        let currency = effectiveSummaryCurrency
        let anchor = FinancePeriod.start(.now, day: periodStartDay)
        let context = homePreparationCache.prepare(entries, month: anchor, now: homeClock,
                                                   periodDay: periodStartDay, currency: currency)
        return AnyView(KesedarHomeFlow(month: anchor, prepared: context.prepared, allEntries: context.journal,
            categories: categories, options: overviewOptions, credit: creditSettings,
            goals: goals, displayName: displayName, skin: skin, loaded: true, hidden: .constant(hidden),
            periodDay: periodStartDay, onSelectMonth: { _ in }, onCard: {}, onRecent: {}, onCategories: {},
            onGoals: {}, onBudget: {}, recentRows: { rows in
                AnyView(transactionRows(TransactionListItem.flatten(TransactionFilter.groups(rows, filter: .all, query: "", categories: categories))))
            }, onAllocation: { _ in }, currency: currency, cardAndGoalEntries: context.primary,
            quickExpenses: shortcuts.filter { $0.homeExpense != nil },
            quickExpensePanel: { items, _ in
                AnyView(NativeHomeExpenseSection(entries: entries, shortcuts: shortcuts, categories: categories,
                    revision: entryRevision, hidden: hidden, skin: skin, manage: { _ in }, log: { _ in },
                    displayedShortcuts: items, showsSuggestions: false, layoutPreviewFocus: focus))
            }, layoutOverride: layout, layoutPreviewFocus: focus))
    }

    private func guidedHomePreview(_ draft: KesedarGuidedDraft, reopening: Bool, section: KesedarHomeSection?) -> some View {
        var context = setupPreviewState(draft, reopening: reopening)
        if section == .goal, let goal = draft.goal { context.options.selectedGoal = goal.id }
        let code = reopening && section != .budget && draft.currency == defaultCurrency
            ? effectiveSummaryCurrency : draft.currency
        let journal = entries.filter { $0.currency == code }
        let anchor = FinancePeriod.start(.now, day: periodStartDay)
        return KesedarHomeFlow(month: anchor,
            prepared: .init(month: anchor, journal: journal, periodDay: periodStartDay),
            allEntries: journal, categories: categories, options: context.options, credit: context.credit,
            goals: context.goals, displayName: draft.name ?? displayName, skin: skin, loaded: true, hidden: .constant(hidden),
            periodDay: periodStartDay, onSelectMonth: { _ in }, onCard: {}, onRecent: {}, onCategories: {},
            onGoals: {}, onBudget: {},
            recentRows: { rows in
                AnyView(transactionRows(TransactionListItem.flatten(TransactionFilter.groups(rows, filter: .all, query: "", categories: categories))))
            },
            onAllocation: { _ in }, currency: code, cardAndGoalEntries: primaryEntries,
            quickExpenses: shortcuts.filter { $0.homeExpense != nil },
            quickExpensePanel: { items, _ in
                AnyView(NativeHomeExpenseSection(entries: entries, shortcuts: shortcuts, categories: categories,
                    revision: entryRevision, hidden: hidden, skin: skin, manage: { _ in }, log: { _ in },
                    displayedShortcuts: items, showsSuggestions: false))
            },
            layoutOverride: draft.layout ?? .read(homeDashboardLayout), previewSection: section)
    }

    private func setupPreviewState(_ draft: KesedarGuidedDraft, reopening: Bool)
        -> (options: OverviewOptions, credit: NativeCreditSettings, goals: [NativeGoal]) {
        var options = overviewOptions
        var credit = creditSettings
        var allGoals = goals
        if !reopening, entries.isEmpty, credit.cardNames == nil, credit.cards.isEmpty { credit.cardNames = [] }
        for card in draft.cards {
            guard (try? credit.addCard(name: card.name, limit: card.terms.limit)) != nil else { continue }
            credit.cards[card.name] = card.terms
            if options.favoriteCard == nil { options.favoriteCard = card.name }
        }
        if let budget = draft.budget {
            var assigned = options.budget(for: draft.currency)
            assigned.monthly = budget
            options.setBudget(assigned, for: draft.currency)
        }
        if let goal = draft.goal {
            if !allGoals.contains(where: { $0.id == goal.id }) { allGoals.append(goal) }
            if options.selectedGoal == nil { options.selectedGoal = goal.id }
        }
        return (options, credit, allGoals)
    }

    private var walletAddOrder: [NativeWalletMethod] {
        let choices = Set(walletPaymentMethods ?? [])
        let all = NativeWalletMethod.allCases
        return all.filter { choices.contains($0.rawValue) } + all.filter { !choices.contains($0.rawValue) }
    }

    private func finishGuidedSetup(_ draft: KesedarGuidedDraft, addExpense: Bool, reopening: Bool) throws {
        guard loaded, NativeCurrency.supported.contains(draft.currency) else { throw CocoaError(.validationMissingMandatoryProperty) }
        let state = setupPreviewState(draft, reopening: reopening)
        let previousNames = (reopening || creditSettings.cardNames != nil || !entries.isEmpty || !creditSettings.cards.isEmpty)
            ? creditSettings.trackedCardNames : []
        let previousKeys = Set(previousNames.map(NativeCreditSettings.nameKey))
        let newKeys = draft.cards.map { NativeCreditSettings.nameKey($0.name) }
        guard Set(newKeys).count == newKeys.count, !newKeys.contains(where: previousKeys.contains),
              draft.cards.allSatisfy({ state.credit.cards[$0.name] == $0.terms }) else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        var next = snapshot
        if let name = draft.name { next.displayName = name }
        if let methods = draft.paymentMethods { next.walletPaymentMethods = methods }
        next.defaultCurrency = draft.currency
        next.creditSettings = state.credit
        next.overviewOptions = state.options
        next.goals = state.goals
        if let opening = draft.opening {
            guard bankAccounts.isEmpty, entries.isEmpty else { throw CocoaError(.validationMissingMandatoryProperty) }
            next.bankAccounts = [NativeBankAccount(name: L10n.text("Nakit", language: interfaceLanguage),
                opening: opening, openingDate: Calendar.current.startOfDay(for: .now),
                currencyCode: draft.currency == NativeCurrency.primary ? nil : draft.currency, openingAtStartOfDay: true,
                walletKind: draft.currency == NativeCurrency.primary && draft.paymentMethods?.contains(NativeWalletMethod.cash.rawValue) == true ? .cash : nil)]
        }
        if let layout = draft.layout { next.homeDashboardLayout = layout }
        let shouldMatchDefaultCurrency = !reopening || defaultCurrency != draft.currency
        try persist(next)
        defaultCurrency = draft.currency
        if shouldMatchDefaultCurrency { summaryCurrency = draft.currency }
        if let layout = draft.layout { homeDashboardLayout = layout.encoded }
        welcomeCompleted = true
        showWelcome = false
        showSetupAgain = false
        if !reopening || addExpense { menuPath = []; tab = "Özet" }
        if addExpense { selectTabOrAddExpense("Ekle") }
    }

    private func finishWelcome(name: String, currency: String, budget: Int64?, opening: Int64?,
                               initialCards: [KesedarWelcomeCard], addExpense: Bool, startGuide: Bool) throws {
        guard loaded, NativeCurrency.supported.contains(currency) else { throw CocoaError(.validationMissingMandatoryProperty) }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.rangeOfCharacter(from: .controlCharacters) == nil else { throw CocoaError(.validationMissingMandatoryProperty) }
        let freshCards = entries.isEmpty && creditSettings.cardNames == nil && creditSettings.cards.isEmpty
        if clean != (displayName ?? "") || budget != nil || opening != nil || !initialCards.isEmpty || defaultCurrency != currency || freshCards {
            var next = snapshot
            next.displayName = clean.isEmpty ? nil : clean
            next.defaultCurrency = currency
            if let opening {
                // Opening balance is a cash account baseline, never an income transaction.
                let openingAccount = NativeBankAccount(name: L10n.text("Nakit", language: interfaceLanguage),
                    opening: opening, openingDate: Calendar.current.startOfDay(for: .now),
                    currencyCode: currency == NativeCurrency.primary ? nil : currency, openingAtStartOfDay: true)
                next.bankAccounts = (next.bankAccounts ?? []) + [openingAccount]
            }
            if freshCards || !initialCards.isEmpty {
                var credit = next.creditSettings ?? NativeCreditSettings()
                if freshCards { credit.cardNames = [] }
                for card in initialCards { try credit.addCard(name: card.name, limit: card.limit) }
                next.creditSettings = credit
            }
            if let budget {
                var options = next.overviewOptions ?? OverviewOptions()
                var assigned = options.budget(for: currency)
                assigned.monthly = budget
                options.setBudget(assigned, for: currency)
                next.overviewOptions = options
            }
            try persist(next)
        }
        defaultCurrency = currency
        welcomeCompleted = true
        showWelcome = false
        if startGuide { showGuide = true }
        else if addExpense { selectTabOrAddExpense("Ekle") }
    }

    private func restoreSnapshot(_ next: NativeSnapshot) throws {
        let repairing = !loaded
        guard !resetPending, UIApplication.shared.isProtectedDataAvailable else { throw BackupError.encryption }
        try next.validate()
        if repairing {
            try Ledger.preserveSealedSnapshot()
            // With an unreadable active snapshot there is no trustworthy transaction
            // marker to match; preserve the journal separately before allowing repair.
            try Ledger.quarantineStagedRecovery()
        } else { try Ledger.settleRecoveryJournalIfNeeded() }
        var candidate = next.normalizingWidgetLayout()
        // Older exports omit this setting. Keep the destination period in that case.
        candidate.periodStartDay = next.periodStartDay ?? periodStartDay
        candidate.summaryCurrency = next.summaryCurrency ?? effectiveSummaryCurrency
        candidate.walletPaymentMethods = next.walletPaymentMethods ?? walletPaymentMethods
        candidate.recoveryCommitID = repairing ? nil : UUID()
        candidate.version = candidate.accountingVersion
        try NativeRestoreTransaction.perform(candidate, current: repairing ? nil : snapshot,
            validate: { try $0.validate() },
            preserve: { current in
                var checkpoint = current
                checkpoint.recoveryCommitID = candidate.recoveryCommitID
                try Ledger.save([checkpoint], file: Ledger.stagedRecoveryFile)
            },
            commit: { try Ledger.save([$0], file: NativeSnapshot.currentFile) })
        apply(candidate)
        if !repairing {
            // A promotion failure doesn't undo a committed restore; the staged
            // checkpoint stays encrypted and is recovered on launch or next save.
            do { try Ledger.settleRecoveryJournal(active: candidate) }
            catch { restoreSecurityNotice = "Önceki yerel kopya dönüştürülüyor. Gerekirse uygulamayı yeniden aç." }
        }
        refreshRecoveryDate()
        if let layout = candidate.homeDashboardLayout {
            homeDashboardLayout = KesedarHomeLayout.read(layout.encoded).encoded
        }
        if let language = next.interfaceLanguage { interfaceLanguage = language }
        if let currency = next.defaultCurrency { defaultCurrency = currency }
        if let currency = candidate.summaryCurrency { summaryCurrency = currency }
        if let day = candidate.periodStartDay { periodStartDay = day }
        if restoringFromWelcome {
            welcomeCompleted = true
            restoringFromWelcome = false
        }
        updateClassicHomeWidget(forceReload: true)
        if repairing {
            loaded = true
            ledgerUnavailable = false
            menuPath = []
            tab = "Özet"
            updateClassicHomeWidget(forceReload: true)
        }
    }

    private func refreshRecoveryDate() {
        let file = Ledger.folder.appendingPathComponent(NativeSnapshot.recoveryFile)
        let staged = Ledger.folder.appendingPathComponent(Ledger.stagedRecoveryFile)
        let checkpoints = [staged, file]
        recoveryDate = checkpoints.lazy.compactMap {
            try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }.first
    }

    private func restoreLocalRecoveryPoint() {
        do {
            // Promotion must precede selection, or this could reopen the old slot
            // immediately after a transient promotion failure in the same launch.
            if loaded { try Ledger.settleRecoveryJournalIfNeeded() }
            let rows = try Ledger.load([NativeSnapshot].self, file: NativeSnapshot.recoveryFile)
            guard rows.count == 1, let candidate = rows.first else { throw BackupError.format }
            try restoreSnapshot(candidate)
            showToast("Önceki yerel kopya geri yüklendi")
        } catch {
            restoreSecurityNotice = "Yerel kopya açılamadı. Mevcut kayıtlar değiştirilmedi."
        }
    }

    private func authenticateLocalErase() {
        guard !eraseInProgress, UIApplication.shared.isProtectedDataAvailable else { return }
        eraseInProgress = true
        Task {
            defer { eraseInProgress = false }
            guard await KesedarPrivacy.authenticate(using: LAContext()),
                  scenePhase == .active, UIApplication.shared.isProtectedDataAvailable else {
                restoreSecurityNotice = "Cihaz doğrulanmadı. Hiçbir kayıt silinmedi."
                return
            }
            guard KesedarWidgetStore.clearAll() else {
                restoreSecurityNotice = "Widget verileri temizlenemedi. Hiçbir finans kaydı silinmedi."
                return
            }
            // The durable flag prevents any normal load/auto-save until cleanup finishes.
            do {
                try Ledger.markResetPending()
                resetPending = true
                try finishLocalErase()
            } catch { restoreSecurityNotice = "Yerel silme tamamlanamadı. Cihazın kilidini açıp tekrar dene." }
        }
    }

    private func finishLocalErase() throws {
        guard resetPending, UIApplication.shared.isProtectedDataAvailable else { throw BackupError.encryption }
        guard KesedarWidgetStore.clearAll() else { throw BackupError.encryption }
        try Ledger.eraseLocalStore()
        KesedarLocalNotices.removeAllOwned()
        let initial = NativeSnapshot(entries: [], categories: LedgerCategory.restoredDefaults(preserving: []),
                                     goals: [], widgets: OverviewWidget.initial, theme: "Sistem")
        // Stop profile/onChange callbacks from writing an old snapshot during reset.
        loaded = false
        displayName = nil
        profileNameDraft = ""
        apply(initial)
        for key in ["kesedar.welcome.completed.v1", "kesedar.hide.amounts", KesedarPrivacy.widgetKey,
                    KesedarPrivacy.lockKey, L10n.storageKey, NativeCurrency.preferenceKey, "kesedar.summary.currency.v1",
                    "nativeTheme", KesedarHomeLayout.storageKey, KesedarPrivacy.delayKey, KesedarPrivacy.switcherKey,
                    NativeAppearancePrefs.launchKey, NativeAppearancePrefs.paymentKey, NativeAppearancePrefs.hapticsKey,
                    FinancePeriod.dayKey, "kesedar.period.weekStart.v1", "kesedar.display.numberStyle.v1", "kesedar.display.fractions.v1",
                    "kesedar.display.currencyMarker.v1", "kesedar.display.dateStyle.v1", "kesedar.display.size.v1", "kesedar.display.reduceMotion.v1",
                    "kesedar.notice.options.v1", "kesedar.notice.backupDays.v1", "kesedar.notice.firstOpened.v1",
                    "kesedar.recovery.auto.v1", "kesedar.backup.lastExport.v1"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        homeDashboardLayout = ""
        defaultCurrency = NativeCurrency.primary
        summaryCurrency = NativeCurrency.primary
        interfaceLanguage = L10n.system
        welcomeCompleted = false
        widgetAmountsAllowed = false
        hidden = false
        recoveryDate = nil
        restoreSecurityNotice = nil
        ledgerUnavailable = false
        menuPath = []
        tab = "Özet"
        showGuide = false
        do { try FileManager.default.removeItem(at: Ledger.resetMarker) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
        loaded = true
        resetPending = false
        UserDefaults.standard.removeObject(forKey: "kesedar.reset.pending.v1")
        showWelcome = true
        WidgetCenter.shared.reloadTimelines(ofKind: KesedarWidgetStore.kind)
    }

    private var resetPendingLanding: some View {
        VStack(spacing: 16) {
            Text(L10n.text("Yerel silme tamamlanamadı. Cihazın kilidini açıp tekrar dene."))
            Button(L10n.text("Tekrar dene")) {
                do { try finishLocalErase() }
                catch { restoreSecurityNotice = "Yerel silme tamamlanamadı. Cihazın kilidini açıp tekrar dene." }
            }
        }.padding(24)
    }

    private var recoveryLanding: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(skin.accent).accessibilityHidden(true)
            Text("Kayıtlar açılamadı").font(KesedarHeading.font(.title))
                .accessibilityAddTraits(.isHeader)
            Text(L10n.text("Mevcut dosya silinmedi. Tekrar dene veya şifreli yedekten geri yükle."))
                .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            Button(L10n.text("Tekrar dene")) { retryLoad += 1 }
                .buttonStyle(MobileGlassButton(skin: skin))
                .accessibilityIdentifier("native-ledger-retry")
            Button(L10n.text("Şifreli yedekten geri yükle")) { menuPath.append(.backup) }
                .buttonStyle(MobileGlassButton(skin: skin, prominent: true))
                .accessibilityIdentifier("native-ledger-recover")
            if let recoveryDate {
                Button {
                    localRecoveryConfirmation = true
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.text("Önceki yerel kopyaya dön"))
                        Text(recoveryDate.formatted(date: .abbreviated, time: .shortened)).font(KesedarTypography.body(.caption))
                    }
                }.buttonStyle(MobileGlassButton(skin: skin))
            }
            if let restoreSecurityNotice { Text(L10n.text(restoreSecurityNotice)).font(KesedarTypography.body(.footnote)) }
        }.padding(24).frame(maxWidth: 510, maxHeight: .infinity, alignment: .center)
    }

    private func importStagedWebExpenses() {
        #if DEBUG && targetEnvironment(simulator)
        let folder = URL.temporaryDirectory
        let source = folder.appendingPathComponent(WebExpenseImport.inputName)
        guard FileManager.default.fileExists(atPath: source.path) else { return }
        do {
            let previous = snapshot
            let (next, receipt) = try WebExpenseImport.merge(Data(contentsOf: source), into: previous)
            if receipt.inserted > 0 {
                try Ledger.save([previous], file: "pre-web-expense-import-v1.aesgcm")
                try persist(next)
            }
            let stored = try Ledger.load([NativeSnapshot].self, file: NativeSnapshot.currentFile)
            guard stored.first?.entries.count == next.entries.count,
                  Set(stored.first?.entries.map(\.id) ?? []) == Set(next.entries.map(\.id)) else { throw BackupError.format }
            try JSONEncoder().encode(receipt).write(to: folder.appendingPathComponent(WebExpenseImport.receiptName), options: [.atomic, .completeFileProtection])
            try FileManager.default.removeItem(at: source)
            showToast("Web harcamaları aktarıldı")
        } catch {
            webImportFailed = true
        }
        #endif
    }

    private func postMonthlyEntries() {
        let archived = Set(bankAccounts.filter(\.isArchived).map(\.id))
        let posted = NativeLedgerPostings.due(in: entries, archivedAccounts: archived)
        if let posted {
            do { try saveEntries(posted) } catch { failure = true }
        }
    }

    private func saveEntries(_ updated: [Entry]) throws {
        var next = snapshot
        next.entries = NativeLedgerPostings.stampChanges(updated, previous: entries)
        try persist(next)
    }

    private func entryDeletionNotice(_ entry: Entry) -> String {
        let base = expenseDeletionMessage(entry)
        if entries.contains(where: { $0.refundOf == entry.id }) {
            return L10n.text("Önce bu alışverişe bağlı iadeleri kaldır.")
        }
        let count = goals.filter { $0.amounts[entry.id] != nil }.count
        guard count > 0 else { return base }
        return base + "\n\n" + L10n.interpolate("Bu kayda bağlı ayırmalar {0} birikim hedefinden kaldırılacak.", [String(count)])
    }

    private func deleteEntry(_ id: UUID) throws {
        try persist(snapshot.removingEntry(id))
    }

    private var transactions: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    mobileTitle("İşlemler").fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 5)
                    transactionTools
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack { Spacer(minLength: 0); transactionTools }
                    mobileTitle("İşlemler")
                }
            }
            KesedarReferenceTabs(leading: "Liste", trailing: "Analiz", second: $transactionAnalysis, skin: skin, id: "native-transactions-view")
            if transactionAnalysis {
                VStack(alignment: .leading, spacing: 14) {
                    transactionSpendingLine
                    reportSummary.modifier(KesedarReferencePanel(skin: skin))
                    currencyTotalsPanel
                    reportSpendingTrend.modifier(KesedarReferencePanel(skin: skin))
                    transactionTopCategories
                    KesedarTransactionDayCalendar(rows: monthlyAllCurrencies, anchor: selectedPeriodAnchor,
                                                   periodDay: periodStartDay, calendar: selectedDisplayCalendar,
                                                   currency: effectiveSummaryCurrency, hidden: hidden,
                                                   now: homeClock, skin: skin)
                }
            } else {
                transactionList
            }
        }
        .onChange(of: transactionAnalysis) { _, analysis in
            if analysis { transactionSearchFocused = false }
        }
    }

    private var transactionSpendingLine: some View {
        let code = effectiveSummaryCurrency
        let journal = code == NativeCurrency.primary ? primaryEntries : entries.filter { $0.currency == code }
        let anchor = selectedPeriodAnchor
        let prior = FinancePeriod.move(anchor, by: -1, day: periodStartDay)
        let series = KesedarHomeTime(month: anchor, now: homeClock,
            entries: FinancePeriod.rows(journal, in: anchor, day: periodStartDay),
            prior: FinancePeriod.rows(journal, in: prior, day: periodStartDay),
            periodDay: periodStartDay)
        return KesedarSpendingLinePanel(series: series, now: homeClock, periodDay: periodStartDay,
                                        currency: code, hidden: hidden, skin: skin)
    }

    private var transactionTools: some View {
        KesedarHeaderControls(hidden: $hidden, month: selectedPeriodAnchor, periodDay: periodStartDay,
                              skin: skin, prefix: "transactions",
                              onHide: { transactionSearchFocused = false },
                              onOpen: { transactionSearchFocused = false },
                              onSelect: { month = $0 })
    }

    private func transactionCategoryNumbers(_ rows: [Entry], _ code: String) -> [(id: UUID, cents: Int64)] {
        let total = rows.filter { $0.currency == code && $0.isExpense && $0.categoryID != nil }
        let grouped = Dictionary(grouping: total) { $0.categoryID }
        return grouped.compactMap { key, entries in
            guard let key else { return nil }
            return (id: key, cents: entries.reduce(0) { $0 + $1.cents })
        }
        .filter { $0.cents > 0 }.sorted { $0.cents == $1.cents ? $0.id.uuidString < $1.id.uuidString : $0.cents > $1.cents }
    }

    private var transactionTopCategories: some View {
        let code = effectiveSummaryCurrency
        let tones = TransactionCategoryColors.tones(for: categories, dark: skin.dark)
        let numbers = transactionCategoryNumbers(analysisRealizedRows, code)
        let total = analysisRealizedTotals.first(where: { $0.id == code })?.spending ?? 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(L10n.text("En çok harcanan kategoriler")).font(KesedarHeading.font(.title3))
                    .accessibilityAddTraits(.isHeader).accessibilityIdentifier("native-analysis-top-categories-heading")
                Spacer(minLength: 4)
                Button("Kategoriler") { menuPath.append(.categories) }.buttonStyle(MobileGlassButton(skin: skin))
            }
            ForEach(Array(numbers.prefix(3)), id: \.id) { part in
                if let category = categories.first(where: { $0.id == part.id }) {
                    let tint = tones[part.id] ?? skin.blue
                    HStack(spacing: 10) {
                        KesedarV2CategoryIcon(symbol: category.transactionSymbol).frame(width: 21, height: 21)
                            .frame(width: 40, height: 40).foregroundStyle(tint)
                            .background(tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(category.name).font(KesedarTypography.body(.subheadline, weight: .semibold))
                            if !hidden && total > 0 {
                                ProgressView(value: min(1, Double(part.cents) / Double(total))).tint(tint)
                            }
                        }
                        Text(NativeCurrency.display(part.cents, code, hidden: hidden)).font(KesedarNumberFont.font(.footnote))
                    }
                }
            }
        }.modifier(KesedarReferencePanel(skin: skin))
    }

    private var ledgerLoadingLanding: some View {
        let message = UIApplication.shared.isProtectedDataAvailable
            ? "Kayıtlar açılıyor" : "Kayıtları açmak için iPhone’un kilidini aç."
        return ZStack {
            canvas.ignoresSafeArea().accessibilityHidden(true)
            ProgressView { Text(L10n.text(message)).multilineTextAlignment(.center) }
                .padding(22)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.text(message))
                .accessibilityIdentifier("native-ledger-loading")
        }
    }

    private var transactionList: some View {
        let prepared = transactionListCache.prepare(entries: entries, month: month, day: periodStartDay,
            categories: categories, currency: transactionCurrency, category: transactionCategory,
            filter: transactionFilter, query: transactionQuery)
        let codes = prepared.codes
        let lookups = transactionPresentationCache.prepare(categories: categories, accounts: bankAccounts, dark: skin.dark)
        return LazyVStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(skin.soft).accessibilityHidden(true)
                TextField("İşlem ara", text: $transactionQuery, prompt: Text("İşlem ara").foregroundStyle(skin.soft)).submitLabel(.search)
                    .focused($transactionSearchFocused)
                    .onSubmit { transactionSearchFocused = false }
                    .accessibilityIdentifier("native-transaction-search")
                if !transactionQuery.isEmpty {
                    Button { transactionQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                    }.accessibilityLabel("Aramayı temizle").buttonStyle(KesedarPress(scale: 0.98))
                }
            }.padding(.horizontal, 12).frame(minHeight: 46)
                .background(paper, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(skin.line))
                .kesedarReveal(0)
            transactionCategoryFilters
            HStack(spacing: 7) {
                Picker("İşlem türü", selection: $transactionFilter) {
                    ForEach(TransactionFilter.allCases) { option in Text(L10n.text(option == .all ? "Tüm işlemler" : option.rawValue)).tag(option) }
                }.pickerStyle(.menu).accessibilityIdentifier("native-transaction-type-filter")
                if codes.count > 1 || !transactionCurrency.isEmpty {
                    Picker("Para birimi", selection: $transactionCurrency) {
                        Text("Tüm para birimleri").tag("")
                        ForEach(Array(Set(codes + (transactionCurrency.isEmpty ? [] : [transactionCurrency]))).sorted(), id: \.self) { Text($0).tag($0) }
                    }.pickerStyle(.menu).accessibilityIdentifier("native-transaction-currency-filter")
                }
            }.font(KesedarTypography.body(.footnote))
            if prepared.items.isEmpty {
                transactionEmptyState
            } else {
                transactionSelectionCard(prepared, lookups: lookups)
            }
          }.padding(.bottom, prepared.items.isEmpty ? 0 : 3)
            transactionRows(prepared.items, dayTotals: prepared.dayTotals, expandable: true, lookups: lookups)
        }
    }

    private var transactionEmptyState: some View {
        let query = transactionQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasFilters = !query.isEmpty || !transactionCurrency.isEmpty || transactionFilter != .all || transactionCategory != nil
        var filterLabels: [String] = []
        if !query.isEmpty { filterLabels.append(L10n.text("Arama")) }
        if !transactionCurrency.isEmpty { filterLabels.append(transactionCurrency) }
        if transactionFilter != .all { filterLabels.append(L10n.text(transactionFilter.rawValue)) }
        if let transactionCategory {
            filterLabels.append(categories.first(where: { $0.id == transactionCategory })?.name ?? L10n.text("Kategori"))
        }
        return VStack(spacing: 9) {
            Text(L10n.text(hasFilters ? "Sonuç yok." : "Bu dönemde işlem yok."))
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
            if hasFilters {
                Text(filterLabels.joined(separator: " · "))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                Button(L10n.text("Filtreleri temizle")) {
                    transactionQuery = ""
                    transactionCurrency = ""
                    transactionCategory = nil
                    transactionFilter = .all
                    transactionSearchFocused = false
                }.accessibilityIdentifier("native-transaction-clear-filters")
            } else {
                Button(L10n.text("İşlem ekle"), action: beginNewExpense)
                    .accessibilityIdentifier("native-empty-period-add")
            }
        }.multilineTextAlignment(.center)
            .buttonStyle(MobileGlassButton(skin: skin))
            .frame(maxWidth: .infinity).padding(16)
    }

    private func transactionSelectionCard(_ prepared: TransactionListPrepared,
                                          lookups: TransactionPresentationCache.Value) -> some View {
        let totals = prepared.totals
        return VStack(alignment: .leading, spacing: 7) {
            Text(L10n.interpolate("{0} işlem", [String(prepared.count)]))
                .font(KesedarTypography.body(.footnote, weight: .medium)).foregroundStyle(skin.soft)
            if totals.count > 1 {
                CurrencyTotalsSection(totals: totals, hidden: hidden, skin: skin)
            } else {
                let code = totals.first?.id ?? (transactionCurrency.isEmpty ? effectiveSummaryCurrency : transactionCurrency)
                let spending = totals.first?.spending ?? 0
                let displayed = NativeCurrency.display(spending, code, hidden: hidden)
                Text(displayed).font(KesedarNumberFont.font(.title))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                    .accessibilityLabel(L10n.text("Toplam harcama") + ": " + displayed)
                if !hidden, spending > 0, !prepared.categoryParts.isEmpty {
                    transactionDistribution(prepared, spending: spending, lookups: lookups)
                }
            }
        }.modifier(KesedarReferencePanel(skin: skin)).accessibilityIdentifier("native-transaction-summary")
    }

    private func transactionDistribution(_ prepared: TransactionListPrepared, spending: Int64,
                                         lookups: TransactionPresentationCache.Value) -> some View {
        let tones = lookups.tones
        let assigned = prepared.categoryParts.reduce(0.0) { $0 + Double($1.cents) }
        let unassigned = max(0, Double(spending) - assigned)
        let total = max(assigned, Double(spending))
        return VStack(alignment: .leading, spacing: 6) {
            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(prepared.categoryParts, id: \.id) { item in
                        Rectangle().fill(tones[item.id] ?? skin.blue)
                            .frame(width: proxy.size.width * Double(item.cents) / total)
                    }
                    if unassigned > 0 {
                        Rectangle().fill(skin.soft)
                            .frame(width: proxy.size.width * unassigned / total)
                    }
                }
            }.frame(height: 10)
                .background(skin.fill).clipShape(Capsule()).accessibilityHidden(true)
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(prepared.categoryParts, id: \.id) { item in
                        transactionDistributionItem(lookups.categories[item.id]?.name ?? L10n.text("Kategorisiz"),
                            color: tones[item.id] ?? skin.blue, percent: Double(item.cents) / total)
                    }
                    if unassigned > 0 {
                        transactionDistributionItem(L10n.text("Kategorisiz"), color: skin.soft, percent: unassigned / total)
                    }
                }.padding(.top, 3)
            } label: {
                Text(L10n.text("Kategori dağılımı")).fixedSize(horizontal: false, vertical: true)
            }
            .font(KesedarTypography.body(.footnote))
            .foregroundStyle(skin.ink)
            .accessibilityIdentifier("native-transaction-distribution")
        }
    }

    private func transactionDistributionItem(_ name: String, color: Color, percent: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(name).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 5)
            Text(percent.formatted(.percent.precision(.significantDigits(1...2))
                .locale(L10n.formattingLocale(for: interfaceLanguage))))
                .font(KesedarNumberFont.font(.footnote)).monospacedDigit()
        }.accessibilityElement(children: .combine)
    }

    private var transactionCategoryFilters: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 7) {
                categoryFilter(title: L10n.text("Tüm kategoriler"), category: nil)
                ForEach(categories) { item in categoryFilter(title: item.name, category: item.id) }
            }
        }.scrollIndicators(.hidden).accessibilityIdentifier("native-transaction-category-filter")
    }

    private func categoryFilter(title: String, category: UUID?) -> some View {
        let selected = transactionCategory == category
        return Button { transactionCategory = category } label: {
            Text(title).font(KesedarTypography.body(.footnote, weight: .semibold))
                .foregroundStyle(selected ? skin.canvas : skin.soft)
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(selected ? skin.ink : skin.paper, in: Capsule())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func transactionRows(_ items: [TransactionListItem],
                                 dayTotals: [Date: [NativeCurrency.Totals]] = [:],
                                 expandable: Bool = false,
                                 lookups: TransactionPresentationCache.Value? = nil) -> some View {
        let presentation = lookups ?? transactionPresentationCache.prepare(categories: categories, accounts: bankAccounts, dark: skin.dark)
        return ForEach(items) { row in
            switch row.content {
            case .day(let day):
                HStack(alignment: .top) {
                    Text(KesedarPresentation.date(day, abbreviated: false, style: dateStyle))
                        .font(KesedarTypography.body(.footnote, weight: .semibold))
                    Spacer(minLength: 4)
                    if expandable {
                        VStack(alignment: .trailing, spacing: 2) {
                            ForEach(dayTotals[day] ?? []) { subtotal in
                                Text(NativeCurrency.display(-subtotal.spending, subtotal.id, hidden: hidden))
                                    .font(KesedarNumberFont.font(.footnote))
                            }
                        }
                    }
                }.foregroundStyle(skin.soft).padding(.horizontal, 5).padding(.top, 12).padding(.bottom, 6)
            case let .entry(entry, first, last):
                transactionRow(entry, first: first, last: last,
                               presentation: presentation, expandable: expandable)
            }
        }
    }

    private func transactionRow(_ entry: Entry, first: Bool, last: Bool,
                                presentation: TransactionPresentationCache.Value, expandable: Bool) -> some View {
        let key = TransactionListItem.ID.posting(entry)
        return VStack(spacing: 0) {
            if !first { Divider() }
            Button {
                transactionSearchFocused = false
                if expandable {
                    withAnimation(reducedMotion ? nil : KesedarMotion.detail) {
                        expandedTransaction = expandedTransaction == key ? nil : key
                    }
                } else if !entry.isCardRefund && entry.walletMovement == nil {
                    editingEntry = entries.first(where: { $0.id == entry.id })
                } else {
                    tab = "İşlemler"
                }
            } label: {
                let category = entry.categoryID.flatMap { presentation.categories[$0] }
                let tone: Color = entry.income ? skin.positive :
                    entry.isInvestment ? WidgetPaint.color(skin.dark ? 0xCCAAFA : 0x6B3D91) :
                    entry.isCardPayment ? WidgetPaint.color(skin.dark ? 0xA7C0EA : 0x3B5885) :
                    entry.categoryID.flatMap { presentation.tones[$0] } ?? skin.soft
                let symbol = entry.walletMovement == .atmWithdrawal ? "arrow.left.arrow.right" :
                    entry.walletMovement != nil ? "wallet.bifold" :
                    entry.income ? "arrow.down.left" :
                    entry.isInvestment ? "chart.line.uptrend.xyaxis" :
                    entry.isCardRefund ? "arrow.uturn.backward" :
                    entry.isCardPayment ? "creditcard.fill" : category?.symbol ?? "list.bullet.rectangle"
                let caption = [category?.name, entry.card,
                               entry.cashAccountID.flatMap { presentation.accounts[$0] },
                               entry.isInvestment ? L10n.text("Yatırım") : entry.isCardRefund ? L10n.text("Kart iadesi") : entry.isCardPayment ? L10n.text("Kart ödemesi") : InstallmentSchedule.isPostingFromPlan(entry) ? L10n.text("Taksit") : entry.monthlyRepeat == nil ? nil : L10n.text("Aylık tekrar")]
                    .compactMap { $0 }.joined(separator: " · ")
                HStack(spacing: 12) {
                    KesedarV2CategoryIcon(symbol: symbol).frame(width: 22, height: 22)
                        .foregroundStyle(tone).frame(width: 40, height: 40)
                        .background(tone.opacity(0.15), in: RoundedRectangle(cornerRadius: 13)).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title).font(KesedarTypography.body(.body, weight: .semibold)).lineLimit(2)
                        if !caption.isEmpty { Text(caption).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft).lineLimit(2) }
                    }
                    Spacer(minLength: 4)
                    let signed = (entry.income || entry.isCardRefund || (entry.walletMovement != nil && !entry.isExpense))
                        ? entry.cents : -entry.cents
                    Text(NativeCurrency.display(signed, entry.currency, hidden: hidden))
                        .font(KesedarNumberFont.font(weight: .semibold))
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(entry.income ? skin.positive : skin.ink)
                }.padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 56)
                    .contentShape(Rectangle())
            }.buttonStyle(KesedarPress(scale: 0.985)).accessibilityHint(expandable ? "Ayrıntıları gösterir" : "İşlemi düzenler")
            .contextMenu {
                if expandable && !entry.isCardRefund && entry.walletMovement == nil {
                    Button(L10n.text("Düzenle"), systemImage: "pencil") { editingEntry = entries.first { $0.id == entry.id } }
                }
                if entry.isExpense && entry.card != nil && entry.isPrimaryCurrency {
                    Button(L10n.text("Kart iadesi"), systemImage: "arrow.uturn.backward") { openCardRefund(entry.id) }
                }
                Button(L10n.text("İşlemi sil"), systemImage: "trash", role: .destructive) {
                    entryToDelete = entries.first { $0.id == entry.id }
                }.accessibilityIdentifier("native-entry-delete-context")
            }
            if expandable && expandedTransaction == key {
                VStack(alignment: .leading, spacing: 5) {
                    if entry.isCardPayment {
                        if let card = entry.card {
                            Text(L10n.text("Ödenen kart") + ": " + card)
                                .accessibilityIdentifier("native-transaction-paid-card")
                        }
                        let source = entry.cardPaymentSource == .external
                            ? L10n.text("Takip edilmeyen hesap veya nakit")
                            : entry.cashAccountID.flatMap { presentation.accounts[$0] } ?? L10n.text("Kaynak bilinmiyor")
                        Text(L10n.text("Kaynak") + ": " + source)
                            .accessibilityIdentifier("native-transaction-payment-source")
                    } else if let source = entry.card ?? entry.cashAccountID.flatMap({ presentation.accounts[$0] }) {
                        Text(L10n.text("Ödeme") + ": " + source)
                    }
                    Text(KesedarPresentation.date(entry.date, abbreviated: false, style: dateStyle))
                    if !entry.isCardRefund && entry.walletMovement == nil {
                        Button("Düzenle", systemImage: "pencil") { editingEntry = entries.first { $0.id == entry.id } }
                            .buttonStyle(MobileGlassButton(skin: skin)).accessibilityIdentifier("native-transaction-inline-edit")
                    }
                }.font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                    .padding(.leading, 65).padding(.trailing, 10).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .transition(reducedMotion ? .identity : .opacity.combined(with: .offset(y: -5)))
            }
        }
        .background(paper, in: UnevenRoundedRectangle(
            topLeadingRadius: first ? 20 : 0, bottomLeadingRadius: last ? 20 : 0,
            bottomTrailingRadius: last ? 20 : 0, topTrailingRadius: first ? 20 : 0))
    }

    private func openCardRefund(_ id: UUID) {
        guard let source = entries.first(where: { $0.id == id }), source.date <= .now,
              NativeLedgerPostings.refundable(source, entries: entries) > 0 else { return }
        refundPurchase = source
    }

    private func moveMonth(_ offset: Int) {
        let calendar = Calendar.current
        month = FinancePeriod.move(month, by: offset, day: periodStartDay, calendar: calendar)
    }

    private var widgetEditorHeader: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Button("İptal") { widgetDraft = nil }.buttonStyle(MobileGlassButton(skin: skin))
                Spacer(minLength: 2)
                Button("Bitti", action: finishWidgetDraft).buttonStyle(MobileGlassButton(skin: skin, prominent: true))
            }
            mobileTitle("Widget düzeni")
            Text("Taşımak için basılı tut ve sürükle. Ayarlar için dokun.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { widgetEditActions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 6) { widgetEditActions }
            }
        }
    }

    @ViewBuilder private var widgetEditActions: some View {
        Button("Widget ekle", systemImage: "plus", action: beginWidgetDrawer).buttonStyle(MobileGlassButton(skin: skin))
        Button("Sırala", systemImage: "arrow.up.arrow.down") { editingWidgets = true }.buttonStyle(MobileGlassButton(skin: skin))
    }

    private func mobileTitle(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarHeading.font(.largeTitle, weight: .bold))
            .tracking(-0.68).accessibilityAddTraits(.isHeader)
    }

    private func mobileWidgets(_ layout: [OverviewWidget], sizes: [OverviewWidget: OverviewSize],
                               columns: [OverviewWidget: OverviewColumn] = [:],
                               draftOptions: OverviewOptions? = nil,
                               onEdit: ((OverviewWidget) -> Void)? = nil,
                               rowStarts: Set<OverviewWidget> = [], dragSession: UUID? = nil,
                               onDrop: ((WidgetDragPayload, WidgetDropTarget, Bool) -> Bool)? = nil,
                               dashboardMode: Bool = false, currency: String = NativeCurrency.primary) -> some View {
        let monthRows = currency == NativeCurrency.primary ? monthly : monthlyAllCurrencies.filter { $0.currency == currency }
        let journal = currency == NativeCurrency.primary ? primaryEntries : entries.filter { $0.currency == currency }
        let prior = FinancePeriod.move(month, by: -1, day: periodStartDay)
        let previous = FinancePeriod.rows(journal, in: prior, day: periodStartDay).filter(\.isExpense)
        return OverviewWidgets(layout: layout, sizes: sizes, columns: columns, entries: monthRows,
                               allEntries: journal, goals: goals, creditSettings: creditSettings,
                               bankAccounts: bankAccounts, options: draftOptions ?? overviewOptions, selectedMonth: selectedPeriodAnchor,
                               priorSpending: previous.reduce(0) { $0 + $1.cents },
                               categories: categories, paper: paper, ink: ink, hidden: hidden,
                               shortcuts: shortcuts.filter { $0.homeExpense == nil }, onQuick: { kind, count in
            guard loaded else { return }
            entryPrefill = nil; presetKind = kind; creatingInstallment = count > 1; adding = true
        }, onPrefill: { preset in
            guard loaded else { return }
            entryPrefill = preset
            presetKind = EntrySheet.EntryKind(rawValue: preset.kind) ?? .expense
            creatingInstallment = preset.count > 1; adding = true
        }, onGoal: { target in
            guard loaded else { return }
            widgetGoal = target
        }, dashboardMode: dashboardMode, onWidgetEdit: onEdit, rowStarts: rowStarts, dragSession: dragSession, onWidgetDrop: onDrop,
           arrival: dragSession == nil ? nil : widgetArrival, accountEntries: entries,
           displayCurrency: currency, periodDay: periodStartDay)
    }

    private var firstUsePanel: some View {
        KesedarDashboardSection(skin: skin) {
            Label(L10n.text("Kesedar’a hoş geldin"), systemImage: "sparkles")
                .font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
            Text(L10n.text("İlk işlemini ekle ya da başka bir cihazdan şifreli yedeğini geri yükle."))
                .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 9) { firstUseActions }
                VStack(alignment: .leading, spacing: 8) { firstUseActions }
            }
        }
    }

    @ViewBuilder private var firstUseActions: some View {
        // This entry point is not anchored to the animated bottom-tab control.
        Button(L10n.text("Harcama ekle")) { beginNewExpense() }
            .buttonStyle(MobileGlassButton(skin: skin, prominent: true))
            .accessibilityIdentifier("native-first-expense")
        Button(L10n.text("Şifreli yedekten geri yükle")) { menuPath.append(.backup) }
            .buttonStyle(MobileGlassButton(skin: skin))
            .accessibilityIdentifier("native-first-restore")
    }

    private var walletTab: some View {
        VStack(spacing: 14) {
            HStack {
                mobileTitle("Cüzdan").frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    showWalletAdd = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 22, weight: .medium))
                        .frame(width: 44, height: 44)
                        .background(skin.dark ? WidgetPaint.color(0x1F1F23) : WidgetPaint.color(0xE9EBEE), in: Circle())
                }
                .buttonStyle(KesedarPress())
                .accessibilityLabel(L10n.text("Kart veya hesap ekle"))
                .accessibilityIdentifier("native-wallet-add")
                .disabled(!loaded)
            }
            .padding(.horizontal, 20).padding(.top, 5)
            ScrollView {
                NativeWalletHome(credit: creditSettings, accounts: bankAccounts, entries: entries,
                                 categories: categories, hidden: hidden, skin: skin,
                                 selection: Binding(get: {
                    walletItem ?? activeWalletCard.map { .card($0.rawValue) }
                }, set: { next in
                    guard let next else { return }
                    walletItem = next
                    if case .card(let name) = next { selectedWalletCard = CardBrand(rawValue: name) }
                }), onPayment: { name in
                    selectedWalletCard = CardBrand(rawValue: name)
                    addPaymentFromCards()
                }, onSheet: { walletSheet = $0 })
                .padding(.horizontal, 20).padding(.bottom, 16)
            }
        }
        .background(canvas.ignoresSafeArea())
        .foregroundStyle(ink)
        .confirmationDialog(L10n.text("Kart veya hesap ekle"), isPresented: $showWalletAdd, titleVisibility: .visible) {
            ForEach(walletAddOrder) { method in
                switch method {
                case .cash:
                    if !bankAccounts.contains(where: { $0.isWalletCash && !$0.isArchived }) {
                        Button(L10n.text("Nakit hesabı ekle")) { walletSheet = .cashSetup }
                            .accessibilityIdentifier("native-wallet-create-cash")
                    }
                case .bank:
                    Button(L10n.text("Banka hesabı ekle")) { walletSheet = .bank }
                        .accessibilityIdentifier("native-wallet-create-bank")
                case .credit:
                    Button(L10n.text("Kredi kartı ekle")) { walletSheet = .credit }
                        .accessibilityIdentifier("native-wallet-create-credit")
                }
            }
            Button("Vazgeç", role: .cancel) {}
        }
        .sheet(item: $walletSheet) { action in
            switch action {
            case .bank:
                NativeBankEditor(account: nil, save: saveWalletAccount)
            case .editBank(let id):
                if let account = bankAccounts.first(where: { $0.id == id && !$0.isArchived }) {
                    NativeBankEditor(account: account, save: saveWalletAccount)
                }
            case .editLimit(let name):
                let status = creditSettings.status(for: name, entries: entries)
                NativeWalletLimitEditor(name: name, total: status?.limit, available: status?.available) { total, available in
                    var revised = creditSettings
                    try revised.recordAvailableLimit(for: name, total: total, available: available, entries: entries)
                    try saveManagedCards(revised)
                }
            case .editCredit(let name):
                NavigationStack {
                    NativeCreditSettingsScreen(settings: creditSettings, referencedCards: Set(entries.compactMap(\.card)),
                                               rename: renameLedgerCards, startEditing: name, save: saveManagedCards)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { walletSheet = nil } } }
                }
            case .cashSetup:
                NativeWalletCashSetup(accounts: bankAccounts, save: saveWalletAccount)
            case .credit:
                NavigationStack {
                    NativeCreditSettingsScreen(settings: creditSettings, referencedCards: Set(entries.compactMap(\.card)),
                                               rename: renameLedgerCards, startAdding: true) { value in
                        let new = value.trackedCardNames.first { !creditSettings.registeredCardNames.contains($0) }
                        try saveManagedCards(value)
                        if let new {
                            selectedWalletCard = CardBrand(rawValue: new)
                            walletItem = .card(new)
                            walletSheet = nil
                        }
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Kapat") { walletSheet = nil } } }
                }
            case .topUp(let id), .count(let id):
                if let cash = bankAccounts.first(where: { $0.id == id && $0.isWalletCash && !$0.isArchived }) {
                    let count = if case .count = action { true } else { false }
                    NativeWalletCashForm(cash: cash, banks: bankAccounts, countMode: count,
                                         expected: cash.balance(entries: entries), hidden: hidden) { minor, source in
                        try saveWalletCash(cashID: id, minor: minor, bankID: source, count: count)
                    }
                }
            }
        }
    }

    private func saveWalletAccount(_ account: NativeBankAccount) throws {
        guard loaded, !resetPending else { throw BackupError.format }
        var next = snapshot
        var accounts = bankAccounts
        let duplicate = accounts.contains {
            $0.id != account.id && LedgerCategory.nameKey($0.name) == LedgerCategory.nameKey(account.name)
        }
        guard !duplicate else { throw BackupError.format }
        if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account }
        else { accounts.append(account) }
        next.bankAccounts = accounts
        try persist(next)
        walletItem = .account(account.id)
    }

    private func saveWalletCash(cashID: UUID, minor: Int64, bankID: UUID?, count: Bool) throws {
        guard loaded, !resetPending,
              let cash = bankAccounts.first(where: { $0.id == cashID && $0.isWalletCash && !$0.isArchived })
        else { throw BackupError.format }
        let row: Entry?
        if count {
            row = try NativeWalletCashLedger.reconcile(minor, cash: cash, entries: entries)
        } else if let bankID {
            guard let bank = bankAccounts.first(where: { $0.id == bankID && !$0.isArchived }) else { throw BackupError.format }
            row = try NativeWalletCashLedger.posting(.atmWithdrawal, source: bank, destination: cash, minor: minor)
        } else {
            row = try NativeWalletCashLedger.posting(.cashTopUp, source: cash, minor: minor)
        }
        if let row {
            var localized = row
            localized.title = L10n.text(row.walletMovement?.title ?? row.title)
            try saveEntries(entries + [localized])
        }
    }

    private var homeClock: Date {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("--qa-p0-finance") {
            return Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12)) ?? .now
        }
        #endif
        return .now
    }

    private func saveManagedCards(_ value: NativeCreditSettings) throws {
        let removed = Set(creditSettings.registeredCardNames).subtracting(value.registeredCardNames)
        let used = Set(entries.compactMap(\.card).map(NativeCreditSettings.nameKey))
        guard removed.allSatisfy({ !used.contains(NativeCreditSettings.nameKey($0)) }) else { throw BackupError.format }
        var next = snapshot
        next.creditSettings = value
        if let favorite = next.overviewOptions?.favoriteCard, !value.trackedCardNames.contains(favorite) {
            next.overviewOptions?.favoriteCard = nil
        }
        try persist(next)
    }

    private func renameLedgerCards(_ credit: NativeCreditSettings, _ names: [String: String]) throws -> NativeCreditSettings {
        let active = activeWalletCard?.rawValue
        let next = try snapshot.renamingCards(names, credit: credit)
        try persist(next)
        if let active, let new = names[active] { selectedWalletCard = CardBrand(rawValue: new) }
        if let pair = names.first(where: { NativeAppearancePrefs.credit($0.key) == appearancePayment }) {
            appearancePayment = NativeAppearancePrefs.credit(pair.value)
        }
        return creditSettings
    }

    private func cardDetailsGroup<Content: View>(_ title: String, icon: String, id: String,
                                                  @ViewBuilder content: @escaping () -> Content) -> some View {
        KesedarDashboardDisclosure(title: title, symbol: icon, id: id, skin: skin, content: content)
    }

    private func monthPicker(id: String) -> some View {
        Menu {
            Button("Önceki ay") { moveMonth(-1) }
            Button("Bu ay") { month = .now }
            Button("Sonraki ay") { moveMonth(1) }
        } label: {
            Label(selectedPeriodAnchor.formatted(.dateTime.month(.wide).year().locale(L10n.formattingLocale(for: interfaceLanguage))).capitalized(with: L10n.formattingLocale(for: interfaceLanguage)),
                  systemImage: "calendar")
        }
        .buttonStyle(MobileGlassButton(skin: skin))
        .accessibilityIdentifier(id)
    }

    private var mobileCardDetails: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                NativeCardsScreen(entries: primaryEntries, accountEntries: entries, hidden: hidden, month: selectedPeriodAnchor, credit: creditSettings,
                                  banks: bankAccounts, paper: paper, accent: accent, loaded: loaded,
                                  previous: { moveMonth(-1) }, next: { moveMonth(1) },
                                  renameCredit: renameLedgerCards, saveCredit: saveManagedCards, saveBanks: { updated in
                                      var next = snapshot; next.bankAccounts = updated
                                      try persist(next)
                                  })
                cardDetailsGroup("Taksit takvimi", icon: "calendar", id: "native-card-installment-calendar") {
                    mobileDashboard([.remainingInstallments, .futureInstallments, .almostDone],
                                    sizes: [.remainingInstallments: .medium, .futureInstallments: .medium, .almostDone: .medium])
                    InstallmentForecastRows(entries: primaryEntries, month: selectedPeriodAnchor, periodDay: periodStartDay, skin: skin, showMoney: shownMoney)
                }
                cardDetailsGroup("Limit ve ekstre", icon: "creditcard", id: "native-card-credit-summary") {
                    mobileDashboard([.thisMonthInstallments, .creditLimit, .creditDebt, .cutoff],
                                    sizes: [.creditLimit: .medium, .creditDebt: .medium, .cutoff: .medium])
                }
                cardDetailsGroup("Hesaplar ve varlıklar", icon: "building.columns", id: "native-card-assets") {
                    mobileDashboard([.allBanks, .assets], sizes: [.allBanks: .medium, .assets: .medium])
                }
            }.padding(16)
        }.background(canvas.ignoresSafeArea()).navigationTitle("Kart detayları").toolbar(.visible, for: .navigationBar)
    }

    private func shownMoney(_ cents: Int64) -> String { hidden ? "₺••••" : money(cents) }

    private func sectionLabel(_ title: String) -> some View {
        Text(L10n.text(title).uppercased(with: L10n.formattingLocale(for: interfaceLanguage))).font(KesedarTypography.body(.caption2, weight: .bold))
            .tracking(0.88).foregroundStyle(skin.soft).padding(.leading, 4).accessibilityAddTraits(.isHeader)
    }

    private func mobileLink(_ title: String, detail: String, icon: String, category: String, page: MobilePage) -> some View {
        Button {
            menuPath.append(page)
        } label: {
            MobileLinkRow(title: title, detail: detail, icon: icon, category: category, skin: skin)
        }
        .buttonStyle(KesedarPress(scale: 0.98))
        .accessibilityIdentifier("native-menu-" + page.rawValue)
        .disabled(!loaded)
    }

    @ViewBuilder private func mobileDestination(_ page: MobilePage) -> some View {
        switch page {
        case .planning:
            mobilePlanning
        case .categories:
            mobileCategoryDashboard
        case .settings:
            mobileSettings
        case .settingsGeneral:
            generalSettings
        case .settingsPrivacy:
            privacySettings
        case .settingsData:
            dataSettings
        case .settingsCustomization:
            customizationSettings
        case .designNotifications:
            notificationSettings
        case .designPeriod:
            periodFormatSettings
        case .designAbout:
            aboutSettings
        case .categoryRules:
            NativeCategoryRulesScreen(categories: categories, rules: categoryRules) { rules in
                var next = snapshot; next.categoryRules = rules; try persist(next)
            }
        case .visualAccessibility:
            visualAccessibilitySettings
        case .privacyPolicy:
            KesedarPrivacyPolicyView()
        case .backup:
            NativeBackupScreen(mode: .importBackup, snapshot: snapshot, onRestore: restoreSnapshot)
        case .exportData:
            NativeDataExportScreen(snapshot: snapshot) { menuPath.append(.exportBackup) }
        case .exportBackup:
            NativeBackupScreen(mode: .exportBackup, snapshot: snapshot, onRestore: restoreSnapshot) { timestamp in
                lastBackupExport = timestamp
                initialBackupSnoozedUntil = 0
            }
        case .bankSettings:
            NativeBankSettings(accounts: bankAccounts, entries: entries, hidden: hidden) { value in
                            var next = snapshot; next.bankAccounts = value
                            try persist(next)
                        }
        case .cardSettings:
            NativeCreditSettingsScreen(settings: creditSettings, referencedCards: Set(entries.compactMap(\.card)),
                                       rename: renameLedgerCards, save: saveManagedCards)
        case .widgetSettings:
            overviewSettings(budgetOnly: false, favoritesOnly: true)
        case .customBudget:
            overviewSettings(budgetOnly: true)
        case .budgetSettings:
            overviewSettings(budgetOnly: true)
        case .shortcuts:
            shortcutSettingsContent
        case .cardDetails:
            mobileCardDetails
        case .manageGoals:
            GoalsScreen(goals: goals, entries: primaryEntries, hidden: hidden, save: { updated in
                var next = snapshot; next.goals = updated
                try persist(next)
            }, delete: { id in try persist(snapshot.removingGoal(id)) })
        case .manageCategories:
            CategorySettings(categories: categories, skin: skin, save: { updated in
                var next = snapshot; next.categories = updated
                try persist(next)
            }, remove: { id in
                var next = try snapshot.reorganizingCategory(id, to: nil)
                next.detachShortcutCategories(excluding: Set(next.categories.map(\.id)))
                try persist(next)
            }, reset: {
                try persist(snapshot.restoringDefaultCategories())
            })
        }
    }

    private var reportSummary: some View {
        let code = effectiveSummaryCurrency
        let totals = analysisRealizedTotals.first { $0.id == code } ?? NativeCurrency.Totals(id: code)
        let planned = analysisPlannedRows.lazy.filter { $0.currency == code && $0.isExpense }
            .reduce(Int64.zero) { $0 + $1.cents }
        let anchor = selectedPeriodAnchor
        let end = FinancePeriod.end(anchor, day: periodStartDay)
        let last = Calendar.current.date(byAdding: .day, value: -1, to: end) ?? anchor
        let range = [anchor, last].map { KesedarPresentation.date($0, abbreviated: true, style: dateStyle) }.joined(separator: " – ")
        return KesedarDashboardSection(skin: skin) {
            Text(L10n.text("Ay özeti") + (code == NativeCurrency.primary ? "" : " · " + code))
                .font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
            Text(verbatim: range).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            VStack(alignment: .leading, spacing: 4) {
                Text("Gerçekleşen harcama").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                Text(NativeCurrency.display(totals.spending, code, hidden: hidden))
                    .font(KesedarNumberFont.font(.largeTitle))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityIdentifier("native-reports-spending")
            }.accessibilityElement(children: .contain)
            Divider().overlay(skin.line)
            if planned > 0 {
                WidgetDataRow(L10n.text("Planlanan harcama"), value: NativeCurrency.display(planned, code, hidden: hidden))
                    .font(KesedarTypography.body(.subheadline))
            }
            WidgetDataRow(L10n.text("Gelir"), value: NativeCurrency.display(totals.income, code, hidden: hidden)).font(KesedarTypography.body(.subheadline))
            WidgetDataRow(L10n.text("Yatırım"), value: NativeCurrency.display(totals.investing, code, hidden: hidden)).font(KesedarTypography.body(.subheadline))
            WidgetDataRow(L10n.text("Net kalan"), value: NativeCurrency.display(totals.net, code, hidden: hidden))
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
            if !monthlyAllCurrencies.contains(where: { $0.currency == code }) {
                Text(monthlyAllCurrencies.isEmpty
                     ? L10n.text("Bu ay henüz işlem yok.")
                     : L10n.interpolate("Bu dönemde {0} cinsinden işlem yok.", [code]))
                    .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            }
        }
    }

    private var reportSpendingTrend: some View {
        let calendar = Calendar.current
        let period = FinancePeriod.start(month, day: periodStartDay, calendar: calendar)
        let code = effectiveSummaryCurrency
        let journal = entries.filter { $0.currency == code }
        func reportAmount(_ cents: Int64) -> String { NativeCurrency.display(cents, code, hidden: hidden) }
        let points = (-5...0).compactMap { offset -> (date: Date, cents: Int64)? in
            let date = FinancePeriod.move(period, by: offset, day: periodStartDay, calendar: calendar)
            let boundary = FinancePeriod.realizedEnd(in: date, through: homeClock, day: periodStartDay, calendar: calendar)
            let cents = FinancePeriod.rows(journal, in: date, day: periodStartDay, calendar: calendar)
                .filter { $0.isExpense && $0.date < boundary }.reduce(Int64.zero) { $0 + $1.cents }
            return (date, cents)
        }
        let maximum = max(1, points.map(\.cents).max() ?? 0)
        let locale = L10n.formattingLocale(for: interfaceLanguage)
        return KesedarDashboardSection(skin: skin) {
            Text("Harcama trendi").font(KesedarHeading.font()).accessibilityAddTraits(.isHeader)
            Text("Seçili ay ve önceki 5 ay").font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            if hidden {
                Text("Tutarlar gizli.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            } else if maximum == 1 && points.allSatisfy({ $0.cents == 0 }) {
                Text("Bu dönemde harcama yok.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            } else if typeSize.isAccessibilitySize {
                ForEach(points, id: \.date) { point in
                    WidgetDataRow(point.date.formatted(.dateTime.month(.wide).year().locale(locale)).capitalized,
                                  value: reportAmount(point.cents)).font(KesedarTypography.body(.subheadline))
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(points, id: \.date) { point in
                        let current = point.date == period
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                Capsule().fill(skin.accent.opacity(current ? 0.16 : 0.07))
                                Capsule().fill(skin.accent.opacity(current ? 1 : 0.46))
                                    .frame(height: point.cents == 0 ? 0 : max(2, 54 * CGFloat(point.cents) / CGFloat(maximum)))
                            }.frame(width: 13, height: 54).accessibilityHidden(true)
                            Text(point.date.formatted(.dateTime.month(.abbreviated).locale(locale)).capitalized)
                                .font(KesedarTypography.body(.caption2, weight: current ? .bold : .medium)).foregroundStyle(current ? skin.accent : skin.soft)
                                .lineLimit(1).minimumScaleFactor(0.72)
                        }.frame(maxWidth: .infinity)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(point.date.formatted(.dateTime.month(.wide).year().locale(locale)) + ", " + reportAmount(point.cents))
                            .accessibilityAddTraits(current ? .isSelected : [])
                    }
                }
            }
        }
        .accessibilityIdentifier("native-reports-trend")
    }

    private var mobilePlanning: some View { overviewSettings(budgetOnly: true) }

    private func mobileDashboard(_ widgets: [OverviewWidget], sizes: [OverviewWidget: OverviewSize] = [:],
                                 currency: String = NativeCurrency.primary) -> some View {
        mobileWidgets(widgets, sizes: sizes, dashboardMode: true, currency: currency)
    }

    private var mobileCategoryDashboard: some View {
        let previous = FinancePeriod.move(selectedPeriodAnchor, by: -1, day: periodStartDay)
        return KesedarCategoryAnalysis(
            rows: monthly, priorRows: FinancePeriod.rows(primaryEntries, in: previous, day: periodStartDay),
            categories: categories, options: overviewOptions, month: selectedPeriodAnchor,
            hidden: hidden, skin: skin,
            onBack: { if menuPath.last == .categories { menuPath.removeLast() } },
            onMoveMonth: moveMonth, onCurrentMonth: { month = .now },
            onEdit: { menuPath.append(.manageCategories) }
        )
    }

    private var mobileWidgetSettings: some View {
        overviewSettings(budgetOnly: false)
    }

    private func overviewSettings(budgetOnly: Bool, favoritesOnly: Bool = false) -> some View {
        let spending: [String: Int64]
        if budgetOnly {
            let now = homeClock
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: now)
            let rows = FinancePeriod.rows(entries, in: now, day: periodStartDay, calendar: calendar)
                .filter { $0.isExpense && calendar.startOfDay(for: $0.date) <= today }
            spending = NativeCurrency.totals(rows).reduce(into: [:]) { $0[$1.id] = $1.spending }
        } else { spending = [:] }
        return NativeOverviewSettings(options: overviewOptions, categories: categories, goals: goals,
                               banks: bankAccounts, budgetOnly: budgetOnly, favoritesOnly: favoritesOnly,
                               availableCards: creditSettings.trackedCardNames,
                               budgetSpending: spending, hideBudgetMetrics: hidden) { value in
            var next = snapshot; next.overviewOptions = value
            try persist(next)
        }
    }

    private func saveDisplayName() {
        guard loaded else { return }
        let clean = profileNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean != (displayName ?? "") else { return }
        guard clean.count <= 60, clean.utf8.count <= 240, clean.rangeOfCharacter(from: .controlCharacters) == nil else {
            profileNotice = "En fazla 60 karakterlik, tek satırlı bir ad yaz."
            return
        }
        var next = snapshot
        next.displayName = clean.isEmpty ? nil : clean
        do {
            try persist(next)
            profileNameDraft = clean
            profileNotice = clean.isEmpty ? "Ad kaldırıldı." : "Ad kaydedildi."
        } catch {
            profileNotice = "Ad kaydedilemedi. Tekrar deneyebilirsin."
        }
    }

    private var settingsCanvas: Color { skin.canvas }
    private var settingsAccent: Color { skin.accent }

    private func settingsSection<Content: View>(_ title: String, index: Int = 0, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            if !title.isEmpty { sectionLabel(title).padding(.leading, 2) }
            let shape = RoundedRectangle(cornerRadius: 24)
            VStack(alignment: .leading, spacing: 0, content: content)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(paper, in: shape)
                .overlay { shape.strokeBorder(skin.line.opacity(skin.dark ? 0.9 : 0.45)).allowsHitTesting(false) }
                .shadow(color: .black.opacity(skin.dark ? 0 : 0.05), radius: 10, y: 4)
        }.modifier(SettingsReferenceReveal(index: index))
    }

    private func settingsPage<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                mobileTitle(title).padding(.horizontal, 4)
                    .accessibilityIdentifier("native-settings-subpage-heading")
                content()
            }.padding(.horizontal, 16).padding(.top, 5).padding(.bottom, 28)
        }
        .background(settingsCanvas.ignoresSafeArea())
        .foregroundStyle(skin.ink)
        .navigationTitle(L10n.text(title))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        .toolbar(.visible, for: .navigationBar)
    }

    private var showInitialBackupPrompt: Bool {
        KesedarFirstBackup.shouldPrompt(hasEntries: loaded && !entries.isEmpty, lastExport: lastBackupExport,
                                       snoozedUntil: initialBackupSnoozedUntil)
    }

    private var initialBackupPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L10n.text("İlk şifreli yedeğini al"), systemImage: "externaldrive.badge.timemachine")
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
            Text(L10n.text("Telefon değiştirirsen kayıtlarını geri getirmek için yedeğini Dosyalar’a kaydet."))
                .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                .fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { initialBackupActions }
                VStack(alignment: .leading, spacing: 6) { initialBackupActions }
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(paper, in: RoundedRectangle(cornerRadius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(skin.line).allowsHitTesting(false) }
    }

    @ViewBuilder private var initialBackupActions: some View {
        Button("Şifreli tam yedek") {
            tab = "Ayarlar"; menuPath = [.settingsData, .exportBackup]
        }.buttonStyle(MobileGlassButton(skin: skin, prominent: true)).accessibilityIdentifier("native-first-backup-start")
        Button(L10n.text("Bir hafta sonra")) {
            initialBackupSnoozedUntil = KesedarFirstBackup.snooze()
        }.buttonStyle(MobileGlassButton(skin: skin)).accessibilityIdentifier("native-first-backup-snooze")
    }

    private var lastBackupDate: Date? { KesedarFirstBackup.recordedDate(lastBackupExport) }

    private var lastBackupLabel: String {
        guard let date = lastBackupDate else { return L10n.text("Henüz şifreli yedek alınmadı") }
        let stamp = date.formatted(.dateTime.day().month(.abbreviated).year().locale(L10n.formattingLocale(for: interfaceLanguage)))
        return L10n.interpolate("Son başarılı yedek: {0}", [stamp])
    }

    private func settingsBadge(_ symbol: String, _ light: UInt32, _ dark: UInt32, ink: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 23, weight: .regular))
            .foregroundStyle(ink)
            .frame(width: 42, height: 42)
            .background(WidgetPaint.color(skin.dark ? dark : light), in: RoundedRectangle(cornerRadius: 13))
            .accessibilityHidden(true)
    }

    private func settingsOutline(_ icon: KesedarV2SettingsIcon) -> some View {
        icon.stroke(style: StrokeStyle(lineWidth: 1.7 * 22 / 24, lineCap: .round, lineJoin: .round))
            .frame(width: 22, height: 22)
            .foregroundStyle(WidgetPaint.color(skin.dark ? 0x8B939E : 0x6C737C))
            .frame(width: 26)
            .accessibilityHidden(true)
    }

    private func settingsReferenceLink(_ title: String, detail: String? = nil, icon: KesedarV2SettingsIcon, page: MobilePage) -> some View {
        Button { menuPath.append(page) } label: {
            HStack(spacing: 12) {
                settingsOutline(icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text(title)).font(KesedarTypography.body(.body, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                    if let detail, !detail.isEmpty {
                        Text(detail).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(SettingsReferencePress())
        .accessibilityIdentifier("native-menu-" + (page == .manageCategories ? "categories" : page.rawValue))
        .disabled(!loaded)
    }

    private func settingsNote(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft).padding(.horizontal, 8)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func settingsRow(_ title: String, value: String = "", destructive: Bool = false,
                             icon: KesedarV2SettingsIcon? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                if let icon { settingsOutline(icon) }
                Text(L10n.text(title)).font(KesedarTypography.body(.body, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !value.isEmpty { Text(value).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft) }
                Image(systemName: "chevron.forward").font(.system(size: 13, weight: .medium)).accessibilityHidden(true)
            }.padding(.horizontal, 14).padding(.vertical, 12)
                .frame(minHeight: 56).contentShape(Rectangle())
                .foregroundStyle(destructive ? WidgetPaint.color(skin.dark ? 0xFF8F85 : 0xB42318) : skin.ink)
        }.buttonStyle(SettingsReferencePress())
    }

    private func settingsLink(_ title: String, value: String = "", page: MobilePage, icon: KesedarV2SettingsIcon? = nil) -> some View {
        settingsRow(title, value: value, icon: icon) { menuPath.append(page) }
            .accessibilityIdentifier("native-menu-" + page.rawValue)
            .disabled(!loaded)
    }

    private func settingsToggle(_ title: String, hint: String, binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(title)).font(KesedarTypography.body(.body, weight: .medium))
                if !hint.isEmpty { Text(L10n.text(hint)).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft) }
            }.fixedSize(horizontal: false, vertical: true)
        }
        .toggleStyle(SettingsReferenceSwitch(skin: skin))
        .padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 56)
    }

    private var settingsTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                mobileTitle("Ayarlar").accessibilityIdentifier("native-settings-root-heading")
                settingsHubContent
            }.padding(.horizontal, 16).padding(.top, 5).padding(.bottom, 20)
        }.background(settingsCanvas.ignoresSafeArea())
            .foregroundStyle(skin.ink)
    }

    private var mobileSettings: some View { settingsPage("Ayarlar") { settingsHubContent } }

    @ViewBuilder private var settingsHubContent: some View {
            Button { menuPath.append(.settingsGeneral) } label: {
                HStack(spacing: 14) {
                    Text(String((displayName?.isEmpty == false ? displayName ?? "Kesedar" : "Kesedar").prefix(1)).uppercased())
                        .font(KesedarHeading.font(.title2)).foregroundStyle(skin.accent)
                        .frame(width: 52, height: 52).background(skin.accent.opacity(0.14), in: Circle())
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName?.isEmpty == false ? displayName ?? "Kesedar" : "Kesedar")
                            .font(KesedarTypography.body(.headline, weight: .bold))
                        Text("Profil, dil, hesaplar, kartlar").font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.forward").font(.caption).foregroundStyle(skin.soft).accessibilityHidden(true)
                }.foregroundStyle(skin.ink).modifier(KesedarReferencePanel(skin: skin, padding: 14))
            }
            .buttonStyle(SettingsReferencePress())
            .accessibilityLabel(L10n.text("Genel"))
            .accessibilityIdentifier("native-menu-settingsGeneral").disabled(!loaded)
            settingsSection("Genel tercihler", index: 0) {
                settingsReferenceLink("Gizlilik", detail: L10n.text("Tutarlar, kilit, iPhone widget’ı"), icon: .shield, page: .settingsPrivacy)
                Divider()
                settingsReferenceLink("Erişilebilirlik", detail: L10n.text("Yazı boyutu ve hareket"), icon: .spark, page: .visualAccessibility)
                Divider()
                settingsReferenceLink("Yedekleme ve veri", detail: lastBackupLabel, icon: .cloud, page: .settingsData)
                Divider()
                settingsReferenceLink("Görünüm ve Düzen", detail: L10n.text("Ana sayfa, favoriler, kısayollar"), icon: .sliders, page: .settingsCustomization)
            }
            settingsSection("Paranı yönet", index: 1) {
                settingsReferenceLink("Kart ayarları", detail: L10n.text("Kart ekle, düzenle veya arşivle"), icon: .card, page: .cardSettings)
                Divider()
                settingsReferenceLink("Banka hesapları", icon: .bank, page: .bankSettings)
                Divider()
                settingsReferenceLink("Bütçe belirle", detail: L10n.text("Aylık ve kategori bütçeleri"), icon: .wallet, page: .planning)
                Divider()
                settingsReferenceLink("Kategoriler", icon: .grid, page: .manageCategories)
                Divider()
                settingsReferenceLink("Birikim hedefleri", icon: .piggy, page: .manageGoals)
            }
            settingsSection("Uygulama", index: 2) {
                settingsReferenceLink("Bildirimler", detail: L10n.text("Son ödeme, kesim, bütçe uyarıları"), icon: .bell, page: .designNotifications)
                Divider()
                settingsReferenceLink("Dönem ve Biçim", detail: L10n.text("Ay başlangıcı, sayı ve tarih biçimi"), icon: .calendar, page: .designPeriod)
                Divider()
                settingsReferenceLink("Hakkında ve Destek", detail: L10n.text("Sürüm, geri bildirim, lisanslar"), icon: .info, page: .designAbout)
            }
    }

    private func settingsPicker<Value: Hashable>(_ title: String, selection: Binding<Value>,
                                                  items: [(Value, String)], id: String) -> some View {
        Picker(L10n.text(title), selection: selection) {
            ForEach(items.indices, id: \.self) { index in
                Text(L10n.text(items[index].1)).tag(items[index].0)
            }
        }.pickerStyle(.menu).padding(.horizontal, 14).frame(minHeight: 56)
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private var noticePermissionRows: some View {
        if noticeAuthorization == .notDetermined || noticeAuthorization == .denied {
            settingsRow(noticeAuthorization == .denied ? "Bildirim ayarlarını aç" : "Bildirimlere izin ver", action: requestNoticePermission)
                .accessibilityIdentifier("native-notice-permission")
        }
        if noticeFailed { settingsNote("Bildirimler zamanlanamadı. Tekrar dene.") }
        else if let noticeSummary, noticeAuthorization != .notDetermined && noticeAuthorization != .denied {
            settingsNote(L10n.interpolate("{0} bildirim zamanlandı.", [String(noticeSummary)]))
        }
    }

    private var notificationSettings: some View {
        settingsPage("Bildirimler") {
            settingsSection("") { noticePermissionRows }
            settingsSection("Kartlar ve taksitler", index: 1) {
                settingsToggle("Son ödeme hatırlatması", hint: "", binding: notificationBinding(\.due)).accessibilityIdentifier("native-notice-due")
                if KesedarNoticeOptions.read(noticeJSON).due {
                    Divider()
                    settingsPicker("Ne zaman", selection: notificationLead, items: [(1,"1 gün önce"),(2,"2 gün önce"),(3,"3 gün önce"),(5,"5 gün önce")], id: "native-notice-lead")
                }
                Divider()
                settingsToggle("Hesap kesim hatırlatması", hint: "", binding: notificationBinding(\.statement))
                Divider()
                settingsToggle("Taksit bitti bildirimi", hint: "Son taksit dönemi için hatırlatma; ödeme onayı değildir.", binding: notificationBinding(\.completed))
            }
            settingsSection("Bütçe", index: 2) {
                settingsToggle("Bütçenin %80’ine ulaşınca", hint: "", binding: notificationBinding(\.budget80))
                Divider()
                settingsToggle("Bütçe aşılınca", hint: "", binding: notificationBinding(\.budget100))
                Divider()
                settingsToggle("Aylık özet", hint: "", binding: notificationBinding(\.summary))
            }
            settingsSection("Gizlilik", index: 3) {
                settingsToggle("Bildirimde tutarı göster", hint: "Tutarlar gizliyse veya Face ID kilidi açıksa gösterilmez.", binding: notificationBinding(\.amounts))
            }
            settingsNote("Bildirimler cihazda planlanır. Finans verileri sunucuya gönderilmez.")
        }
    }

    private var periodFormatSettings: some View {
        settingsPage("Dönem ve Biçim") {
            KesedarPeriodFormatContent(skin: skin, hidden: hidden, periodStartDay: $periodStartDay,
                                       firstWeekday: $firstWeekday, numberStyle: $numberStyle,
                                       showFractions: $showFractions, currencyMarker: $currencyMarker,
                                       dateStyle: $dateStyle)
        }
    }

    private var visualAccessibilitySettings: some View {
        settingsPage("Erişilebilirlik") {
            settingsSection("") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L10n.text("Yazı boyutu"))
                        .font(KesedarTypography.body(.headline, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("native-display-font-heading")
                    settingsPicker("Yazı boyutu", selection: $appTextSize,
                                   items: [(0,"Sistem"),(1,"Büyük"),(2,"Çok büyük")],
                                   id: "native-display-font-size")
                    VStack(alignment: .leading, spacing: 5) {
                        Text(L10n.text("Canlı önizleme"))
                            .font(KesedarTypography.body(.subheadline))
                            .foregroundStyle(skin.soft)
                        Text(verbatim: NativeCurrency.display(123_456, effectiveSummaryCurrency))
                            .font(KesedarNumberFont.font(.title2))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(skin.fill, in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("native-display-font-preview")
                }.padding(14)
                Divider()
                settingsToggle("Hareketi azalt", hint: "Sistem ayarı açıksa hareket her zaman azaltılır.", binding: $appReduceMotion)
                    .accessibilityIdentifier("native-display-motion")
            }
        }
    }

    private var appVersionLabel: String {
        let bundle = Bundle.main
        return (bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—") + " (" +
            (bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—") + ")"
    }

    private var appStoreReviewURL: URL? {
        guard let identifier = Bundle.main.object(forInfoDictionaryKey: "KesedarAppStoreID") as? String,
              !identifier.isEmpty, identifier.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return URL(string: "https://apps.apple.com/app/id" + identifier + "?action=write-review")
    }

    private var aboutSettings: some View {
        settingsPage("Hakkında ve Destek") {
            settingsSection("") {
                VStack(spacing: 6) {
                    settingsBadge("k.circle", 0xB3380A, 0xE8844A, ink: settingsCanvas)
                    Text(verbatim: "kesedar").font(KesedarHeading.font())
                    Text(verbatim: appVersionLabel).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                }.frame(maxWidth: .infinity).padding(20)
            }
            settingsSection("Destek", index: 1) {
                settingsRow("Kullanım rehberi") { showGuide = true }
                    .accessibilityIdentifier("native-about-guide")
                Divider()
                settingsRow("Kurulumu tekrar aç", icon: .sliders) { showSetupAgain = true }
                    .accessibilityIdentifier("native-about-setup")
                Divider()
                settingsRow("Geri bildirim taslağı") { supportDraft = ""; showSupportDraft = "Geri bildirim taslağı" }
                Divider()
                settingsRow("Hata raporu") { supportDraft = ""; showSupportDraft = "Hata raporu" }
            }
            settingsNote("Paylaşım sana bağlıdır. Hata raporuna işlem veya tutar bilgisi eklenmez.")
            settingsSection("Hakkında", index: 2) {
                settingsLink("Gizlilik politikası", page: .privacyPolicy)
                Divider()
                settingsRow("Açık kaynak lisansları") { showLicenses = true }.accessibilityIdentifier("native-about-licenses")
                if let url = appStoreReviewURL {
                    Divider()
                    settingsRow("Uygulamayı değerlendir") { settingsOpenURL(url) }
                        .accessibilityIdentifier("native-about-review")
                }
            }
        }
        .sheet(isPresented: $showLicenses) {
            NavigationStack {
                ScrollView {
                    if let file = Bundle.main.url(forResource: "font-licenses", withExtension: "txt", subdirectory: "Artwork"),
                       let license = try? String(contentsOf: file, encoding: .utf8) {
                        Text(verbatim: license).frame(maxWidth: 700, alignment: .leading).padding(16)
                    } else {
                        Text(L10n.text("Lisans belgesi bu derlemede bulunamadı.")).padding()
                    }
                }.navigationTitle(L10n.text("Açık kaynak lisansları")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Bitti") { showLicenses = false } } }
            }
        }
        .sheet(isPresented: Binding(get: { showSupportDraft != nil }, set: { if !$0 { showSupportDraft = nil; supportDraft = "" } })) {
            NavigationStack {
                Form {
                    Section {
                        TextEditor(text: $supportDraft).frame(minHeight: 120)
                            .accessibilityIdentifier("native-support-message")
                    } header: { Text(L10n.text("Mesajın")) }
                    Section {
                        ShareLink(item: "Kesedar " + appVersionLabel + "\n" + L10n.text(showSupportDraft ?? "") + "\n\n" + String(supportDraft.prefix(4000))) {
                            Label(L10n.text("Taslağı paylaş"), systemImage: "square.and.arrow.up")
                        }.disabled(supportDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.navigationTitle(L10n.text(showSupportDraft ?? "Destek")).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("İptal") { showSupportDraft = nil; supportDraft = "" } } }
            }
        }
    }

    private var settingsThemePicker: some View {
        HStack(spacing: 0) {
            ForEach(["Açık", "Koyu", "Sistem"], id: \.self) { name in
                let selected = theme == name
                Button { theme = name } label: {
                    Text(L10n.text(name)).font(KesedarTypography.body(.subheadline, weight: .medium))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .frame(minWidth: 44, minHeight: 44)
                        .foregroundStyle(selected ? settingsCanvas : skin.soft)
                        .background(selected ? skin.ink : Color.clear)
                        .contentShape(Rectangle())
                }.buttonStyle(SettingsReferencePress())
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(skin.line).allowsHitTesting(false) }
            .accessibilityElement(children: .contain).accessibilityLabel(L10n.text("Tema"))
    }

    private var generalSettings: some View {
        settingsPage("Genel") {
            settingsSection("Profil") {
                HStack(spacing: 12) {
                    Text(L10n.text("Görünen ad")).font(KesedarTypography.body(.body, weight: .medium))
                    Spacer(minLength: 8)
                    TextField(L10n.text("İsteğe bağlı"), text: $profileNameDraft)
                        .multilineTextAlignment(.trailing)
                        .textContentType(.givenName).textInputAutocapitalization(.words)
                        .submitLabel(.done).onSubmit(saveDisplayName)
                        .accessibilityIdentifier("kesedar-profile-name")
                        .task(id: profileNameDraft) {
                            do {
                                try await Task.sleep(for: .milliseconds(650))
                                try Task.checkCancellation()
                                saveDisplayName()
                            } catch { }
                        }
                }.padding(.horizontal, 14).padding(.vertical, 12).frame(minHeight: 56)
            }
            settingsNote(profileNotice ?? "Adın otomatik kaydedilir ve yalnızca cihazda saklanır.")
            settingsNote("Cihazda kayıtlı · çevrimdışı")
            settingsSection("Dil ve para birimi", index: 1) {
                Picker(L10n.text("Dil"), selection: $interfaceLanguage) {
                    Text(L10n.text("Sistem dili")).tag(L10n.system)
                    ForEach(L10n.supported) { language in Text(verbatim: language.name).tag(language.id) }
                }.frame(minHeight: 56).padding(.horizontal, 14).accessibilityIdentifier("kesedar-language")
                Divider()
                NativeCurrencyField(title: "Para birimi", value: Binding(get: { defaultCurrency }, set: { code in
                    guard NativeCurrency.supported.contains(code) else { return }
                    defaultCurrency = code
                    summaryCurrency = code
                }), identifier: "native-default-currency")
                    .padding(.horizontal, 14).frame(minHeight: 56)
            }
            settingsNote("Yeni işlemlerde ve Ana Sayfa özetinde kullanılır. Eski tutarlar çevrilmez.")
        }
        .onAppear { profileNameDraft = displayName ?? ""; profileNotice = nil }
        .onDisappear(perform: saveDisplayName)
    }

    private var privacySettings: some View {
        settingsPage("Gizlilik") {
            settingsSection("") {
                settingsToggle("Tutarları gizle", hint: "Tutarlar uygulamada ve widget’ta gizlenir.", binding: $hidden)
                    .accessibilityIdentifier("settings-hide-amounts")
            }
            settingsSection("Kilit", index: 1) {
                settingsToggle("Face ID veya cihaz parolası", hint: "İsteğe bağlı uygulama kilidi", binding: Binding(get: { appLockEnabled }, set: { enabled in
                    if enabled && !KesedarPrivacy.canAuthenticate { appLockUnavailable = true; return }
                    appLockEnabled = enabled
                })).accessibilityIdentifier("kesedar-app-lock-toggle")
                Divider()
                if appLockEnabled {
                    settingsPicker("Kilit zamanlayıcısı", selection: $lockDelay, items: [(0,"Hemen"),(60,"1 dakika"),(300,"5 dakika")], id: "native-lock-delay")
                    Divider()
                }
                settingsToggle("Uygulama değiştiricide içeriği gizle", hint: "Face ID kilidi açıkken bu koruma her zaman uygulanır.",
                    binding: Binding(get: { hideSwitcher || appLockEnabled }, set: { hideSwitcher = $0 }))
                    .disabled(appLockEnabled).accessibilityIdentifier("native-switcher-privacy")
            }
            settingsNote("Uygulama arka plana geçtiğinde veya yeniden açıldığında kimlik doğrulaması ister.")
            settingsSection("iPhone widget’ı", index: 2) {
                settingsToggle("iPhone widget’ında tutarları göster", hint: "Widget tercihi uygulama kilidinden ayrıdır. Varsayılan olarak kapalıdır.",
                    binding: Binding(get: { widgetAmountsAllowed }, set: { show in
                        if show { confirmWidgetAmounts = true } else { widgetAmountsAllowed = false }
                    })).accessibilityIdentifier("kesedar-widget-privacy")
            }
            settingsNote("iPhone’un kilidi açıkken Kesedar kilitli olsa bile widget özeti görülebilir.")
        }
        .alert(L10n.text("Widget’ta özet gösterilsin mi?"), isPresented: $confirmWidgetAmounts) {
            Button(L10n.text("Widget’ta göster")) { widgetAmountsAllowed = true }
            Button(L10n.text("İptal"), role: .cancel) {}
        } message: {
            Text(L10n.text("iPhone’un kilidi açıkken Kesedar kilitli olsa bile widget özeti görülebilir."))
        }
        .alert(L10n.text("Önce cihaz parolasını etkinleştir."), isPresented: $appLockUnavailable) {
            Button(L10n.text("Tamam"), role: .cancel) {}
        }
    }

    private var dataSettings: some View {
        settingsPage("Yedekleme ve veri") {
            settingsSection("") {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 12) {
                        settingsBadge(lastBackupDate == nil ? "exclamationmark.triangle" : "externaldrive",
                                      0x23224A, 0x1B1C3A, ink: WidgetPaint.color(0xFFB48A))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: lastBackupLabel).font(KesedarTypography.body(.body, weight: .bold))
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("native-last-backup-date")
                            if let date = lastBackupDate {
                                Text(date.formatted(.dateTime.hour().minute().locale(L10n.formattingLocale(for: interfaceLanguage))))
                                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                                    .accessibilityIdentifier("native-last-backup-time")
                            }
                            Text(L10n.text(lastBackupDate == nil
                                 ? "Telefon kaybolur veya değişirse kayıtlarını geri yüklemek için şifreli yedek al."
                                 : "Veriler yalnızca bu cihazda; otomatik eşitleme yok."))
                                .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    if lastBackupDate == nil {
                        Button(L10n.text("Şifreli yedek al")) { menuPath.append(.exportBackup) }
                            .buttonStyle(MobileGlassButton(skin: skin, prominent: true))
                            .accessibilityIdentifier("native-backup-warning-action")
                    }
                }.padding(16)
            }
            settingsSection("Geri yükle", index: 1) {
                settingsLink("Şifreli yedekten geri yükle", page: .backup)
                if let recoveryDate {
                    Divider()
                    settingsRow("Önceki yerel kopyaya dön", value: recoveryDate.formatted(date: .abbreviated, time: .omitted)) {
                        localRecoveryConfirmation = true
                    }.accessibilityIdentifier("settings-restore-local-checkpoint")
                }
            }
            settingsSection("Dışa aktar", index: 2) {
                settingsLink("Aylık Excel raporu", page: .exportData)
                Divider()
                settingsLink("Şifreli tam yedek", page: .exportBackup)
            }
            settingsNote("Excel geri yüklenebilir bir yedek değildir.")
            settingsSection("Otomasyon", index: 3) {
                settingsPicker("Yedek hatırlatıcısı", selection: $backupReminderDays,
                    items: [(0,"Kapalı"),(14,"14 günde bir"),(30,"30 günde bir")], id: "native-backup-reminder")
                if backupReminderDays > 0 { Divider(); noticePermissionRows }
                Divider()
                settingsPicker("Yerel kurtarma kopyası", selection: $automaticRecovery,
                    items: [(0,"Yalnızca geri yüklemeden önce"),(1,"Her değişiklikte"),(2,"Değişiklikte, günde bir")], id: "native-backup-local-auto")
            }
            settingsSection("Tehlikeli bölge", index: 4) {
                settingsRow("Tüm yerel verileri sil", destructive: true) { eraseConfirmation = true }
                    .disabled(!loaded || eraseInProgress || resetPending)
                    .accessibilityIdentifier("settings-erase-ledger")
            }
            settingsNote("Dosyalar’a veya iCloud’a önceden aktarılmış kopyaları silmez.")
            if let restoreSecurityNotice { settingsNote(restoreSecurityNotice) }
        }
            .alert(L10n.text("Önceki yerel kopyaya dön"), isPresented: $localRecoveryConfirmation) {
                Button(L10n.text("İptal"), role: .cancel) {}
                Button(L10n.text("Geri yükle"), role: .destructive) { restoreLocalRecoveryPoint() }
            } message: {
                Text(L10n.text("Şu anki defter önceki şifreli kopyayla değişir. Şu anki defter de geri dönüş için saklanır."))
            }
            .alert(L10n.text("Tüm yerel verileri sil"), isPresented: $eraseConfirmation) {
                Button(L10n.text("Sil ve cihaz kimliğini doğrula"), role: .destructive) { authenticateLocalErase() }
                Button(L10n.text("İptal"), role: .cancel) {}
            } message: {
                Text(L10n.text("İşlemler, hesaplar ve yerel kurtarma kopyaları kalıcı olarak silinir. Dışa aktardığın Dosyalar ve iCloud yedekleri etkilenmez. Önce şifreli yedek alabilirsin."))
            }
            .onAppear(perform: refreshRecoveryDate)
    }

    private var customizationSettings: some View {
        settingsPage("Görünüm ve Düzen") {
            NativeAppearanceSettings(skin: skin, theme: $theme, launch: $appearanceLaunch, payment: $appearancePayment,
                haptics: $appearanceHaptics, accounts: bankAccounts, cards: trackedBrands,
                shortcutNames: shortcuts.map(\.name), periodDay: periodStartDay,
                openLayout: { showHomeLayoutEditor = true },
                openShortcuts: { menuPath.append(.shortcuts) },
                openFavorites: { menuPath.append(.widgetSettings) })
            if let previous = undoHomeLayout {
                settingsSection("") {
                    HStack(spacing: 8) {
                        Text("Ana sayfa düzeni kaydedildi").font(KesedarTypography.body(.footnote))
                        Spacer(minLength: 6)
                        Button("Geri al") {
                            let layout = KesedarHomeLayout.read(previous)
                            var next = snapshot; next.homeDashboardLayout = layout
                            do { try persist(next); homeDashboardLayout = layout.encoded; undoHomeLayout = nil }
                            catch { failure = true }
                        }.buttonStyle(MobileGlassButton(skin: skin))
                    }.padding(.horizontal, 12).padding(.vertical, 5).accessibilityIdentifier("home-layout-undo")
                }
            }
        }
    }

}

private func money(_ cents: Int64) -> String {
    KesedarNumberFont.money(cents, locale: L10n.formattingLocale(for: L10n.currentSelection))
}

struct CardBrand: Hashable, Identifiable, RawRepresentable {
    let rawValue: String
    init?(rawValue: String) {
        guard NativeCreditSettings.validCardName(rawValue) else { return nil }
        self.rawValue = rawValue
    }
    static let bonus = CardBrand(rawValue: "Bonus")!
    static let wings = CardBrand(rawValue: "Wings")!
    static let shop = CardBrand(rawValue: "Shop&Fly")!
    static let allCases: [Self] = [.bonus, .wings, .shop]
    var id: String { rawValue }
    var asset: String {
        switch self {
        case .bonus: "card-bonus"
        case .wings: "card-wings"
        case .shop: "card-shop"
        default: ""
        }
    }
    var bankLabel: String {
        switch self {
        case .wings: "Akbank"
        case .bonus, .shop: "Garanti BBVA"
        default: L10n.text("Kredi kartı")
        }
    }
}

struct MobileScrollTitlePage<Heading: View, Content: View>: View {
    let title: String
    let skin: MobileSkin
    @ViewBuilder let heading: () -> Heading
    @ViewBuilder let content: () -> Content
    @Namespace private var viewport
    @State private var collapsed = false
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    heading()
                        .onGeometryChange(for: Bool.self) {
                            $0.frame(in: .named(viewport)).maxY < 5
                        } action: { visibleInBar in
                            withAnimation(reducedMotion ? nil : .easeInOut(duration: 0.18)) {
                                collapsed = visibleInBar
                            }
                        }
                    VStack(alignment: .leading, spacing: 12, content: content)
                        .id("mobile-page-content")
                }.padding(16)
            }
            .coordinateSpace(name: viewport)
            #if targetEnvironment(simulator)
            .task {
                if ProcessInfo.processInfo.arguments.contains("--qa-title-scrolled") {
                    try? await Task.sleep(for: .seconds(1.5))
                    proxy.scrollTo("mobile-page-content", anchor: .top)
                }
            }
            #endif
        }.background(skin.canvas.ignoresSafeArea())
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if collapsed {
                        Text(L10n.text(title)).font(KesedarTypography.body(.headline)).foregroundStyle(skin.ink)
                            .lineLimit(1).minimumScaleFactor(0.8).accessibilityAddTraits(.isHeader)
                            .transition(.opacity)
                    }
                }
            }
    }
}

private struct TransactionListItem: Identifiable {
    enum ID: Hashable {
        case day(Date), entry(Entry.PostingID)
        static func posting(_ entry: Entry) -> Self { .entry(entry.postingID) }
    }
    enum Content {
        case day(Date), entry(Entry, first: Bool, last: Bool)
    }
    let id: ID
    let content: Content

    static func flatten(_ groups: [TransactionFilter.Group]) -> [Self] {
        var list: [Self] = []
        list.reserveCapacity(groups.reduce(groups.count) { $0 + $1.entries.count })
        for group in groups {
            list.append(Self(id: .day(group.day), content: .day(group.day)))
            for (index, entry) in group.entries.enumerated() {
                list.append(Self(id: .posting(entry), content: .entry(entry, first: index == 0, last: index == group.entries.count - 1)))
            }
        }
        return list
    }
}

private struct TransactionListPrepared {
    let codes: [String]
    let count: Int
    let items: [TransactionListItem]
    let totals: [NativeCurrency.Totals]
    let dayTotals: [Date: [NativeCurrency.Totals]]
    let categoryParts: [(id: UUID, cents: Int64)]

    init(groups: [TransactionFilter.Group], codes: [String]) {
        self.codes = codes
        let entries = groups.flatMap(\.entries)
        count = entries.count
        items = TransactionListItem.flatten(groups)
        let amounts = NativeCurrency.totals(entries)
        totals = amounts
        dayTotals = Dictionary(uniqueKeysWithValues: groups.map { ($0.day, NativeCurrency.totals($0.entries)) })
        if amounts.count == 1, let code = amounts.first?.id, amounts[0].spending > 0 {
            var spendingByCategory: [UUID: Int64] = [:]
            for entry in entries where entry.currency == code && entry.isExpense {
                if let id = entry.categoryID { spendingByCategory[id, default: 0] += entry.cents }
            }
            categoryParts = spendingByCategory.filter { $0.value > 0 }.map { ($0.key, $0.value) }.sorted {
                $0.cents == $1.cents ? $0.id.uuidString < $1.id.uuidString : $0.cents > $1.cents
            }
        } else { categoryParts = [] }
    }
}

/// Cache only render metadata, not money/date strings. The latter continue
/// to use live privacy, language and formatting settings on every presentation.
private final class TransactionPresentationCache {
    struct Category: Equatable {
        let name: String
        let symbol: String
    }
    struct Value {
        let categories: [UUID: Category]
        let accounts: [UUID: String]
        let tones: [UUID: Color]
    }
    private var sourceCategories: [LedgerCategory] = []
    private var sourceAccounts: [NativeBankAccount] = []
    private var sourceDark = false
    private var value: Value?

    func prepare(categories: [LedgerCategory], accounts: [NativeBankAccount], dark: Bool) -> Value {
        let sameCategories = sourceCategories == categories
        let sameAccounts = sourceAccounts.elementsEqual(accounts) { $0.id == $1.id && $0.name == $1.name }
        if sameCategories, sameAccounts, dark == sourceDark, let value { return value }

        let labels = (sameCategories ? value?.categories : nil) ?? Dictionary(categories.map {
            ($0.id, Category(name: $0.name, symbol: $0.transactionSymbol))
        }, uniquingKeysWith: { first, _ in first })
        let names = (sameAccounts ? value?.accounts : nil) ?? Dictionary(accounts.map { ($0.id, $0.name) },
                                                                         uniquingKeysWith: { first, _ in first })
        let tones = (sameCategories && dark == sourceDark ? value?.tones : nil)
            ?? TransactionCategoryColors.tones(for: categories, dark: dark)
        let next = Value(categories: labels, accounts: names, tones: tones)
        sourceCategories = categories
        sourceAccounts = accounts
        sourceDark = dark
        value = next
        return next
    }
}

/// Only the current period and last list result live in memory. Scroll, focus,
/// row expansion and amount visibility do not change either set of inputs.
private final class TransactionListCache {
    private struct PeriodKey: Equatable {
        let anchor: Date
        let day: Int
        let calendar: Calendar
    }
    private struct ListKey: Equatable {
        let categories: [LedgerCategory]
        let currency: String
        let category: UUID?
        let filter: TransactionFilter
        let query: String
    }
    private var periodKey: PeriodKey?
    private var source: [Entry] = []
    private var periodRows: [Entry] = []
    private var currencyCodes: [String] = []
    private var listKey: ListKey?
    private var result: TransactionListPrepared?
    private let searchMemo = TransactionSearchMemo()

    func clear() {
        searchMemo.clear()
        periodKey = nil
        source = []
        periodRows = []
        currencyCodes = []
        listKey = nil
        result = nil
    }

    func prepare(entries: [Entry], month: Date, day: Int, categories: [LedgerCategory],
                 currency: String, category: UUID?, filter: TransactionFilter, query: String,
                 calendar: Calendar = .current) -> TransactionListPrepared {
        let period = PeriodKey(anchor: FinancePeriod.start(month, day: day, calendar: calendar), day: day, calendar: calendar)
        if periodKey != period || source != entries {
            if source != entries { searchMemo.clear() }
            periodKey = period
            source = entries
            periodRows = FinancePeriod.rows(entries, in: month, day: day, calendar: calendar)
            currencyCodes = Set(entries.lazy.map(\.currency)).union([NativeCurrency.primary]).sorted()
            listKey = nil
        }

        let key = ListKey(categories: categories, currency: currency, category: category, filter: filter, query: query)
        if listKey == key, let result { return result }
        let eligible = currency.isEmpty && category == nil ? periodRows : periodRows.filter {
            (currency.isEmpty || $0.currency == currency) && (category == nil || $0.categoryID == category)
        }
        let groups = TransactionFilter.groups(eligible, filter: filter, query: query, categories: categories,
                                               calendar: calendar, memo: searchMemo)
        let prepared = TransactionListPrepared(groups: groups, codes: currencyCodes)
        listKey = key
        result = prepared
        return prepared
    }
}

/// Reuse Turkish search normalization while the query changes. Cache strings,
/// not matches, so edits and filters always recompute the result correctly.
final class TransactionSearchMemo {
    private static let locale = Locale(identifier: "tr_TR")
    private var keys: [String: String] = [:]
    static func normalize(_ value: String) -> String {
        value.lowercased(with: locale).folding(options: [.diacriticInsensitive], locale: locale)
            .replacingOccurrences(of: "ı", with: "i")
    }
    func key(_ value: String) -> String {
        if let cached = keys[value] { return cached }
        let normalized = Self.normalize(value)
        // Keep both memory and retained source strings bounded.
        if value.utf8.count <= 256 && keys.count < 768 { keys[value] = normalized }
        return normalized
    }
    func clear() { keys.removeAll(keepingCapacity: false) }
}

enum TransactionFilter: String, CaseIterable, Identifiable {
    case all = "Tümü", income = "Gelir", expense = "Gider", investment = "Yatırım", payment = "Ödeme"
    var id: Self { self }

    struct Group: Identifiable {
        let day: Date
        let entries: [Entry]
        var id: Date { day }
    }

    static func groups(_ entries: [Entry], filter: Self, query: String, categories: [LedgerCategory],
                       calendar: Calendar = .current, memo: TransactionSearchMemo = TransactionSearchMemo()) -> [Group] {
        let q = TransactionSearchMemo.normalize(query.trimmingCharacters(in: .whitespacesAndNewlines))
        let categoriesByID = q.isEmpty ? [:] :
            Dictionary(categories.map { ($0.id, memo.key($0.name)) }, uniquingKeysWith: { first, _ in first })

        let selected = entries.filter { entry in
            if filter == .income && !entry.income { return false }
            if filter == .expense && !entry.isExpense { return false }
            if filter == .investment && !entry.isInvestment { return false }
            if filter == .payment && !entry.isCardPayment { return false }
            if q.isEmpty { return true }
            if memo.key(entry.currency).contains(q) { return true }
            if let card = entry.card, memo.key(card).contains(q) { return true }
            if let id = entry.categoryID, categoriesByID[id]?.contains(q) == true { return true }
            return memo.key(entry.title).contains(q)
        }
        let grouped = Dictionary(grouping: selected) { calendar.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { day in
            let items = grouped[day] ?? []
            guard items.count > 1 else { return Group(day: day, entries: items) }
            // Previously a same-time comparison generated both UUID strings
            // on every sorter call, especially for projected installments.
            let rows = items.map { (entry: $0, order: $0.id.uuidString) }.sorted {
                if $0.entry.date != $1.entry.date { return $0.entry.date > $1.entry.date }
                return $0.order < $1.order
            }.map(\.entry)
            return Group(day: day, entries: rows)
        }
    }
}

private func expenseDeletionMessage(_ entry: Entry) -> String {
    let count = InstallmentSchedule.count(entry)
    if count > 1 {
        return L10n.interpolate("“{0}” alışverişinin {1} taksidinin tamamı silinecek. Bu işlem geri alınamaz.", [entry.title, String(count)])
    }
    return L10n.interpolate("“{0}” kaydı silinecek. Bu işlem geri alınamaz.", [entry.title])
}

struct EntrySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focus: Field?
    @State private var title = ""
    @State private var entryNote = ""
    @State private var showsNote = false
    @State private var showingPhotoEntry = false
    @Namespace private var entryModeMotion
    @State private var amount = ""
    @State private var currency = NativeCurrency.primary
    @State private var choosingInstallments = false
    @State private var repeatsMonthly = false
    @State private var choosingCurrency = false
    @State private var currencyQuery = ""
    @State private var date = Date.now
    @State private var kind: EntryKind = .expense
    @State private var card: CardBrand?
    @State private var installmentCount = 1
    @State private var failed = false
    @State private var saveFailurePulse = 0
    @State private var confirmExpenseDelete = false
    @State private var confirmDiscardDraft = false
    @State private var initialDraft: DraftSnapshot?
    @State private var entryDeleteFailed = false
    @State private var committing = false
    @State private var failureMessage = ""
    enum EntryKind: String, CaseIterable { case expense = "Gider", income = "Gelir", investment = "Yatırım", payment = "Ödeme" }
    enum Field { case title, note }
    var categories: [LedgerCategory]
    var accounts: [NativeBankAccount]
    @State private var categoryID: UUID?
    @State private var cashAccountID: UUID?
    @State private var funding: FundingChoice?
    @State private var cashTiming: CashInstallmentTreatment?
    private enum FundingChoice: Hashable { case account(UUID), external }
    private struct DraftSnapshot: Equatable {
        let title: String
        let note: String
        let amount: String
        let currency: String
        let date: Date
        let kind: EntryKind
        let card: CardBrand?
        let installments: Int
        let repeatsMonthly: Bool
        let category: UUID?
        let account: UUID?
        let funding: FundingChoice?
        let cashTiming: CashInstallmentTreatment?
    }

    private var draft: DraftSnapshot {
        DraftSnapshot(title: title, note: entryNote, amount: amount, currency: currency, date: date,
                      kind: kind, card: card, installments: installmentCount, repeatsMonthly: repeatsMonthly, category: categoryID,
                      account: cashAccountID, funding: funding, cashTiming: cashTiming)
    }

    private var hasUnsavedChanges: Bool {
        // A prefilled new record also contains data worth protecting before its first save.
        if original == nil && (!title.isEmpty || !amount.isEmpty || !entryNote.isEmpty) { return true }
        return initialDraft.map { $0 != draft } ?? false
    }
    private let original: Entry?
    private let presetExpenseAccountID: UUID?
    private let categoryRules: [NativeCategoryRule]
    private let savePhotoExpenses: (([Entry]) throws -> Void)?
    @State private var manuallyPickedCategory = false
    private let embeddedClose: (() -> Void)?
    private let sheetClose: (() -> Void)?
    private let glassDrawer: Bool
    private let deletionDetail: String?
    private let onDelete: (() throws -> Void)?
    var save: (Entry) throws -> Void

    let cardChoices: [CardBrand]

    init(categories: [LedgerCategory], accounts: [NativeBankAccount] = [],
         cardChoices: [CardBrand] = [.bonus, .shop, .wings], original: Entry? = nil, presetKind: EntryKind = .expense, presetInstallments: Int = 1, presetCard: CardBrand? = nil, presetAccountID: UUID? = nil, prefill: NativeEntryPrefill? = nil, initialCurrency: String = NativeCurrency.primary, embeddedClose: (() -> Void)? = nil, glassDrawer: Bool = false, sheetClose: (() -> Void)? = nil, deletionDetail: String? = nil, onDelete: (() throws -> Void)? = nil, categoryRules: [NativeCategoryRule] = [], savePhotoExpenses: (([Entry]) throws -> Void)? = nil, save: @escaping (Entry) throws -> Void) {
        self.categories = categories
        self.accounts = accounts
        if let existing = original?.card.flatMap(CardBrand.init(rawValue:)), !cardChoices.contains(existing) {
            self.cardChoices = cardChoices + [existing]
        } else {
            self.cardChoices = cardChoices
        }
        self.original = original
        self.presetExpenseAccountID = presetAccountID
        self.categoryRules = categoryRules
        self.savePhotoExpenses = savePhotoExpenses
        self.embeddedClose = embeddedClose
        self.glassDrawer = glassDrawer
        self.sheetClose = sheetClose
        self.deletionDetail = deletionDetail
        self.onDelete = onDelete
        self.save = save
        _installmentCount = State(initialValue: original?.installments ?? presetInstallments)
        _card = State(initialValue: presetCard)
        _cashAccountID = State(initialValue: presetAccountID)
        _kind = State(initialValue: presetKind)
        _currency = State(initialValue: presetKind == .payment ? NativeCurrency.primary : initialCurrency)
        if let original {
            _title = State(initialValue: original.title)
            _entryNote = State(initialValue: original.note ?? "")
            _showsNote = State(initialValue: original.note?.isEmpty == false)
            _currency = State(initialValue: original.currency)
            _amount = State(initialValue: NativeCurrency.input(original.cents, original.currency))
            _date = State(initialValue: InstallmentSchedule.originDate(original, calendar: .current))
            _kind = State(initialValue: original.income ? .income : original.isInvestment ? .investment : original.isCardPayment ? .payment : .expense)
            _card = State(initialValue: original.card.flatMap(CardBrand.init(rawValue:)))
            _categoryID = State(initialValue: original.categoryID)
            _repeatsMonthly = State(initialValue: original.monthlyRepeat != nil)
            _cashAccountID = State(initialValue: original.cashAccountID)
            _cashTiming = State(initialValue: original.cashInstallmentTreatment)
            if original.cardPaymentSource == .external || original.cashInstallmentTreatment == .external {
                _funding = State(initialValue: .external)
            } else if let id = original.cashAccountID,
                      original.cardPaymentSource == .linkedAccount || original.cashInstallmentTreatment != nil {
                _funding = State(initialValue: .account(id))
            }
        } else if let prefill {
            _title = State(initialValue: prefill.title)
            _currency = State(initialValue: prefill.currency)
            _amount = State(initialValue: NativeCurrency.input(prefill.cents, prefill.currency))
            _kind = State(initialValue: EntryKind(rawValue: prefill.kind) ?? .expense)
            _installmentCount = State(initialValue: prefill.count)
        }
    }

    private var cents: Int64? { NativeCurrency.parsed(amount, currency, grouping: false) }
    private var lira: Bool { currency == NativeCurrency.primary }
    private func chooseCurrency(_ code: String) {
        guard currency != code else { return }
        currency = code
        if !lira { card = nil }
        if let accountID = cashAccountID, !eligibleAccounts.contains(where: { $0.id == accountID }) { cashAccountID = nil }
        if case .account(let id) = funding, !eligibleAccounts.contains(where: { $0.id == id }) {
            funding = nil
            cashTiming = nil
        }
    }
    private var currencySelection: some View {
        NavigationStack {
            let locale = L10n.formattingLocale(for: L10n.currentSelection)
            let matching = NativeCurrency.codes.filter {
                currencyQuery.isEmpty || NativeCurrency.title($0, locale: locale).localizedStandardContains(currencyQuery)
            }
            List(matching, id: \.self) { code in
                Button {
                    chooseCurrency(code)
                    choosingCurrency = false
                } label: {
                    HStack {
                        Text(NativeCurrency.title(code, locale: locale))
                        Spacer()
                        if currency == code { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                }.accessibilityIdentifier("currency-choice-" + code)
            }
            .searchable(text: $currencyQuery, prompt: Text("Para birimi ara"))
            .navigationTitle("Para birimi")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Kapat") { choosingCurrency = false } }
            }
        }
    }

    private enum FormMode: String, CaseIterable, Identifiable {
        case expense = "Harcama", income = "Gelir", investment = "Yatırım"
        var id: Self { self }
    }

    private var mode: FormMode {
        switch kind {
        case .income: .income
        case .investment: .investment
        default: .expense
        }
    }

    private func convertToUpfrontExpense() {
        if splitCashExpense {
            // A deliberate external choice must not revive the editor's original linked account.
            if funding != nil { cashAccountID = selectedFundingAccountID }
            else { cashAccountID = eligibleAccountID }
        }
        installmentCount = 1
        funding = nil
        cashTiming = nil
        choosingInstallments = false
    }

    @AccessibilityFocusState(for: .voiceOver) private var voiceOverEntryHeading: Bool

    private var entryTitle: String {
        if original != nil { return "İşlemi düzenle" }
        switch kind {
        case .expense: return "Yeni harcama"
        case .income: return "Yeni gelir"
        case .investment: return "Yeni yatırım"
        case .payment: return "Kart ödemesi"
        }
    }

    private var entryHeading: some View {
        Text(L10n.text(entryTitle))
            .font(NativeTypeface.font(5, size: 23, relativeTo: .title2, fallback: .title2.bold()))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($voiceOverEntryHeading)
            .accessibilityIdentifier("native-entry-heading")
    }

    @ViewBuilder private var entryHeadingActions: some View {
        if original == nil && kind == .expense {
            Button {
                focus = nil
                showingPhotoEntry = true
            } label: {
                Image(systemName: "camera")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 44, height: 44)
                    .background(.thinMaterial, in: Circle())
            }
            .buttonStyle(KesedarPress(scale: 0.96))
            .accessibilityLabel("Fotoğraftan aktar")
            .accessibilityIdentifier("native-entry-photo")
        }
        Menu {
            if kind != .payment {
                Button {
                    focus = nil
                    currencyQuery = ""
                    choosingCurrency = true
                } label: { Label(L10n.text("Para birimi") + ": " + currency, systemImage: "globe") }
                .accessibilityIdentifier("native-entry-currency")
            }
            if kind == .expense {
                Button {
                    focus = nil
                    choosingInstallments = true
                } label: { Label("Taksitli harcama", systemImage: "calendar") }
                .accessibilityIdentifier("native-entry-installment-options")
            }
            if (kind == .expense && installmentCount == 1) || kind == .income {
                Toggle(L10n.text("Her ay otomatik kaydet"), isOn: $repeatsMonthly)
                    .accessibilityIdentifier("native-entry-monthly-repeat")
            }
            if !showsNote {
                Button("Not alanını göster") { showsNote = true }
                    .accessibilityIdentifier("native-entry-note-show")
            }
        } label: { Image(systemName: "ellipsis").frame(width: 18) }
            .buttonStyle(MobileGlassButton(skin: skin))
            .accessibilityLabel("İşlem seçenekleri")
            .accessibilityIdentifier("native-entry-options")
        Button(action: requestEntryClose) {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .medium)).foregroundStyle(skin.ink)
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Capsule())
                .overlay { Capsule().strokeBorder(skin.line.opacity(0.80)).allowsHitTesting(false) }
                .contentShape(Rectangle())
        }.buttonStyle(KesedarPress(scale: 0.96))
            .accessibilityLabel("Kapat").accessibilityIdentifier("native-entry-close")
    }

    private var entryFields: some View {
        VStack(alignment: .leading, spacing: 7) {
            if embeddedClose == nil {
                Capsule().fill(skin.line).frame(width: 40, height: 4).frame(maxWidth: .infinity).accessibilityHidden(true)
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    entryHeading
                    HStack { Spacer(); entryHeadingActions }
                }
            } else {
                HStack {
                    entryHeading
                    Spacer(minLength: 4)
                    entryHeadingActions
                }
            }
            if kind != .payment { modePicker }
            let amountLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 6))
            amountLayout {
                Text(lira ? "₺" + displayInputAmount : displayInputAmount + "\u{00a0}" + currency)
                    .font(typeSize.isAccessibilitySize ? KesedarNumberFont.font(.title2) : KesedarNumberFont.fixed(35))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.65 : 0.45)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .accessibilityLabel(L10n.interpolate("Tutar: {0} {1}", [displayInputAmount, currency]))
                    .accessibilityIdentifier("native-entry-amount")
                    .contentTransition(reducedMotion ? .identity : .numericText())
                    .animation(reducedMotion ? nil : KesedarMotion.tap, value: amount)
                if kind == .expense && installmentCount > 1 {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Toplam tutar")
                        Text(L10n.format("%lld taksit", Int64(installmentCount)))
                    }
                    .font(KesedarTypography.body(.caption, weight: .semibold))
                    .foregroundStyle(skin.soft)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("native-entry-installment-summary")
                }
            }
            TextField("İşyeri veya açıklama", text: $title, prompt: Text("İşyeri veya açıklama").foregroundStyle(skin.soft))
                .focused($focus, equals: .title).submitLabel(.done).onSubmit { focus = nil }
                .padding(.horizontal, 14).frame(minHeight: 44)
                .background(skin.paper, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(focus == .title ? skin.accent : skin.line, lineWidth: focus == .title ? 1.5 : 1)
                        .animation(reducedMotion ? nil : KesedarMotion.focus, value: focus == .title)
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded { focus = .title })
                .accessibilityIdentifier("native-entry-title")
            if showsNote {
                TextField("Not", text: $entryNote, axis: .vertical)
                    .focused($focus, equals: .note)
                    .lineLimit(2...4).padding(12)
                    .background(skin.paper, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("native-entry-note")
            }
            let metadataLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
                : AnyLayout(HStackLayout(spacing: 8))
            metadataLayout {
                if kind == .expense { categoryPicker }
                DatePicker("Tarih", selection: $date, displayedComponents: .date)
                    .labelsHidden()
                    .font(KesedarTypography.body(.subheadline))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Tarih")
                    .accessibilityIdentifier("native-entry-date")
            }.frame(maxWidth: .infinity, alignment: .leading)
            if lira && (kind == .expense || kind == .payment) { cardChips }
            if splitCashExpense && !lira {
                Text(L10n.text("Kart taksitleri TL kartlarıyla sınırlı. Bu para biriminde banka hesabını veya takip edilmeyen bir kaynağı seçebilirsin."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("native-entry-foreign-installment-help")
            }
            if kind == .payment || splitCashExpense { explicitFundingFields }
            else if !eligibleAccounts.isEmpty && (kind != .expense || card == nil) { accountPicker }
            if kind == .expense && card == nil && !splitCashExpense && eligibleAccountID == nil {
                Text(L10n.text("Hesap seçilmedi. Banka bakiyesi değişmez."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("native-entry-no-balance-impact")
            }
            if kind == .expense, installmentCount > 1, let cents, cents < Int64(installmentCount),
               !usesLegacyInstallmentCount {
                Text(L10n.text("Tutar her taksite en az bir küçük para birimi düşecek kadar olmalı."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 8)
            .background {
                if glassDrawer {
                    GeometryReader { proxy in
                        Color.clear.preference(key: ExpenseDrawerHeightKey.self,
                                               value: ExpenseDrawerContentHeight(fields: proxy.size.height))
                    }
                }
            }
    }

    private var entryFooter: some View {
        VStack(spacing: 4) {
            if focus == nil {
                keypad.environment(\.layoutDirection, .leftToRight)
                    .padding(.horizontal, 16).padding(.top, 5)
            }
            if onDelete != nil {
                Button(L10n.text("İşlemi sil"), systemImage: "trash", role: .destructive) {
                    focus = nil
                    confirmExpenseDelete = true
                }
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
                .foregroundStyle(Color(uiColor: .systemRed))
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("native-expense-delete")
                .disabled(committing)
            }
            Button(action: commitEntry) {
                Text("Kaydet").font(KesedarTypography.body(.headline))
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(skin.canvas)
                    .background(skin.ink, in: RoundedRectangle(cornerRadius: 13))
                    .contentShape(RoundedRectangle(cornerRadius: 13))
            }
            .buttonStyle(KesedarPress(scale: 0.98))
            .opacity(canSave ? 1 : 0.45).disabled(!canSave || committing)
            .animation(reducedMotion ? nil : .easeOut(duration: 0.18), value: canSave)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .accessibilityIdentifier("native-entry-save")
            .modifier(KesedarErrorShake(phase: reducedMotion ? 0 : CGFloat(saveFailurePulse)))
            .animation(reducedMotion ? nil : KesedarMotion.shake, value: saveFailurePulse)
            .sensoryFeedback(.error, trigger: saveFailurePulse) { _, _ in UserDefaults.standard.object(forKey: NativeAppearancePrefs.hapticsKey) as? Bool ?? true }
        }
        .background(skin.canvas)
    }

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                entryFields.fixedSize(horizontal: false, vertical: true)
                ScrollView { entryFields }
                    .scrollDismissesKeyboard(.interactively)
                    .accessibilityIdentifier("native-entry-overflow")
            }
            entryFooter.fixedSize(horizontal: false, vertical: true)
                .background {
                    if glassDrawer {
                        GeometryReader { proxy in
                            Color.clear.preference(key: ExpenseDrawerHeightKey.self,
                                                   value: ExpenseDrawerContentHeight(footer: proxy.size.height))
                        }
                    }
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(isPresented: $choosingCurrency) { currencySelection }
        .sheet(isPresented: $choosingInstallments) {
            NativeInstallmentSelection(currentCount: installmentCount, onCancel: {
                choosingInstallments = false
            }, onClear: convertToUpfrontExpense) { count in
                installmentCount = count
                choosingInstallments = false
            }
        }
        .onChange(of: title, initial: true) { _, value in
            if original == nil, kind == .expense, !manuallyPickedCategory {
                categoryID = NativeCategoryRule.suggestion(for: value, rules: categoryRules)
            }
        }
        .sheet(isPresented: $showingPhotoEntry) {
            NativePhotoImportPreview(categories: categories, categoryRules: categoryRules,
                availableCards: cardChoices.map(\.rawValue),
                useInExpense: photoDraftEmpty ? applyPhotoDraft : nil, saveExpenses: savePhotoExpenses)
        }
        .onAppear {
            if initialDraft == nil { initialDraft = draft }
            if UIAccessibility.isVoiceOverRunning { voiceOverEntryHeading = true }
        }
        .interactiveDismissDisabled(hasUnsavedChanges || committing)
        .alert(L10n.text("Kaydedilmemiş değişiklikler silinsin mi?"), isPresented: $confirmDiscardDraft) {
            Button(L10n.text("Düzenlemeye dön"), role: .cancel) {}
            Button(L10n.text("Değişiklikleri sil"), role: .destructive, action: closeEntry)
        }
        .background { if !glassDrawer { skin.canvas.ignoresSafeArea() } }
        .foregroundStyle(skin.ink).tint(skin.accent)
        .alert("İşlem kaydedilemedi", isPresented: $failed) { Button("Tamam", role: .cancel) {} } message: { Text(L10n.text(failureMessage)) }
        .alert(L10n.text("İşlem silinsin mi?"), isPresented: $confirmExpenseDelete, presenting: original) { _ in
            Button("Vazgeç", role: .cancel) {}
            Button("Sil", role: .destructive) {
                guard let onDelete, !committing else { return }
                committing = true
                do {
                    try onDelete()
                    closeEntry()
                } catch {
                    committing = false
                    entryDeleteFailed = true
                }
            }
        } message: { entry in
            Text(deletionDetail ?? expenseDeletionMessage(entry))
        }
        .alert(L10n.text("İşlem silinemedi"), isPresented: $entryDeleteFailed) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text(L10n.text("İşlem değiştirilmedi. Tekrar deneyebilirsin."))
        }
    }

    private var photoDraftEmpty: Bool {
        original == nil && kind == .expense && installmentCount == 1 &&
        title.isEmpty && amount.isEmpty && entryNote.isEmpty && !hasUnsavedChanges
    }

    private func applyPhotoDraft(_ row: NativePhotoImportCandidate, _ selectedCategory: UUID?, _ selectedCard: String?) {
        guard photoDraftEmpty, row.sign != "+" else { return }
        chooseCurrency(row.currency)
        if cashAccountID == presetExpenseAccountID { cashAccountID = nil }
        card = selectedCard.flatMap(CardBrand.init(rawValue:))
        title = row.title
        amount = NativeCurrency.input(row.minor, row.currency).replacingOccurrences(of: ",", with: ".")
        date = row.date
        categoryID = selectedCategory
        manuallyPickedCategory = true
    }

    private func selectMode(_ option: FormMode) {
        guard mode != option else { return }
        switch option {
        case .expense: kind = .expense
        case .income: kind = .income
        case .investment: kind = .investment
        }
        if kind != .expense {
            if original == nil && cashAccountID == presetExpenseAccountID { cashAccountID = nil }
            installmentCount = 1
            card = nil
            funding = nil
            cashTiming = nil
        }
    }

    @ViewBuilder private var modeGlassThumb: some View {
        let shape = Capsule()
        if #available(iOS 26.0, *) {
            Color.clear
                .glassEffect(.regular.tint(skin.accent.opacity(skin.dark ? 0.33 : 0.24)).interactive(), in: shape)
        } else {
            shape.fill(skin.accent.opacity(skin.dark ? 0.28 : 0.16))
                .overlay(shape.strokeBorder(skin.accent.opacity(0.39)))
        }
    }

    private var modePicker: some View {
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 0))
        return stack {
            ForEach(FormMode.allCases) { option in
                let active = mode == option
                Button { selectMode(option) } label: {
                    Text(L10n.text(option.rawValue))
                        .font(KesedarTypography.body(.footnote, weight: active ? .bold : .medium))
                        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(active ? skin.ink : skin.inactiveTab)
                        .background {
                            if active {
                                if reducedMotion {
                                    modeGlassThumb.padding(.vertical, 3)
                                } else {
                                    modeGlassThumb.padding(.vertical, 3)
                                        .matchedGeometryEffect(id: "active-entry-type", in: entryModeMotion)
                                }
                            }
                        }
                }
                .buttonStyle(KesedarPress(scale: 0.98))
                .accessibilityLabel(L10n.text(option.rawValue))
                .accessibilityIdentifier("native-entry-mode-" + option.rawValue)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background(skin.fill, in: RoundedRectangle(cornerRadius: 22))
        .kesedarGlass(RoundedRectangle(cornerRadius: 22), skin: skin)
        .animation(reducedMotion ? nil : .smooth(duration: 0.27), value: mode)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("İşlem türü")
    }

    private var categoryPicker: some View {
        HStack {
            Menu {
                Button("Kategori seçme") { manuallyPickedCategory = true; categoryID = nil }
                ForEach(categories) { category in Button(category.name) { manuallyPickedCategory = true; categoryID = category.id } }
            } label: {
                Label(categories.first(where: { $0.id == categoryID })?.name ?? L10n.text("Kategori seç"), systemImage: "tag")
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .fixedSize(horizontal: false, vertical: typeSize.isAccessibilitySize)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.75)
            }.buttonStyle(MobileGlassButton(skin: skin))
                .accessibilityIdentifier("native-entry-category")
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var cardChips: some View {
        if kind == .expense && !typeSize.isAccessibilitySize && cardChoices.count <= 3 {
            HStack(spacing: 5) {
                ForEach(cardChoices) { brand in
                    compactSource(brand.rawValue, selected: card == brand) { card = brand }
                }
                compactSource(L10n.text("Nakit / banka"), selected: card == nil) { card = nil }
            }
        } else { advancedCardChips }
    }

    private func compactSource(_ name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(name).font(KesedarTypography.body(.footnote, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.72)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? skin.paper : skin.ink)
                .background(selected ? skin.accent : skin.ink.opacity(0.06), in: Capsule())
                .overlay { Capsule().strokeBorder(skin.line).allowsHitTesting(false) }
        }.buttonStyle(KesedarPress(scale: 0.96))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var advancedCardChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(cardChoices) { brand in
                    Button(brand.rawValue) { card = brand }
                        .buttonStyle(MobileGlassButton(skin: skin, prominent: card == brand))
                        .accessibilityAddTraits(card == brand ? .isSelected : [])
                }
                if kind == .expense {
                    Button(L10n.text(installmentCount > 1 ? "Karta bağlı olmayan bölünmüş harcama" : "Nakit / banka")) { card = nil }
                        .buttonStyle(MobileGlassButton(skin: skin, prominent: card == nil))
                        .accessibilityAddTraits(card == nil ? .isSelected : [])
                }
            }
        }.scrollIndicators(.hidden)
    }

    private var eligibleAccounts: [NativeBankAccount] {
        accounts.filter { $0.currency == currency && (!$0.isArchived || $0.id == original?.cashAccountID) }
    }
    private var eligibleAccountID: UUID? {
        guard let id = cashAccountID, eligibleAccounts.contains(where: { $0.id == id }) else { return nil }
        return id
    }
    private var accountPicker: some View {
        Picker(kind == .payment ? "Ödeyen banka hesabı" : "Banka hesabı", selection: $cashAccountID) {
            Text("Hesap yok").tag(nil as UUID?)
            ForEach(eligibleAccounts) { Text($0.name).tag(Optional($0.id)) }
        }.pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityValue(Text(eligibleAccounts.first { $0.id == eligibleAccountID }?.name ?? L10n.text("Hesap yok")))
            .accessibilityIdentifier("native-entry-cash-account")
    }

    private var splitCashExpense: Bool {
        kind == .expense && card == nil && installmentCount > 1
    }

    private var selectedFundingAccountID: UUID? {
        guard case .account(let id) = funding, eligibleAccounts.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    private var usesLegacyInstallmentCount: Bool {
        guard let original, original.isExpense, original.currency == currency,
              original.installments == installmentCount, original.cents == cents else { return false }
        return true
    }

    private var unchangedLegacyFunding: Bool {
        guard funding == nil, let original, original.cents == cents, original.currency == currency,
              Calendar.current.isDate(original.date, inSameDayAs: date) else { return false }
        if kind == .payment {
            return original.isCardPayment && original.cardPaymentSource == nil && original.card == card?.rawValue
        }
        return splitCashExpense && original.isExpense && original.card == nil &&
            original.cashInstallmentTreatment == nil && original.installments == installmentCount
    }

    private var explicitFundingFields: some View {
        VStack(alignment: .leading, spacing: 6) {
            Menu {
                ForEach(eligibleAccounts) { account in
                    Button {
                        funding = .account(account.id)
                        cashTiming = nil
                    } label: {
                        if funding == .account(account.id) {
                            Label(account.name, systemImage: "checkmark")
                        } else {
                            Text(account.name)
                        }
                    }.accessibilityIdentifier("native-entry-funding-account-" + account.id.uuidString)
                }
                Button {
                    funding = .external
                    cashTiming = nil
                } label: {
                    Text(L10n.text("Takip edilmeyen hesap veya nakit"))
                }.accessibilityIdentifier("native-entry-funding-external")
            } label: {
                if let id = selectedFundingAccountID, let account = eligibleAccounts.first(where: { $0.id == id }) {
                    Label(account.name, systemImage: "building.columns")
                } else {
                    Label(L10n.text(funding == .external ? "Takip edilmeyen hesap veya nakit" : "Ödeme kaynağı seç"),
                          systemImage: funding == .external ? "banknote" : "building.columns")
                }
            }.buttonStyle(MobileGlassButton(skin: skin)).accessibilityIdentifier("native-entry-funding")
            if unchangedLegacyFunding {
                Text(L10n.text("Önceki kayıt bu biçimde tutuluyor. Kaynak veya tutar değişirse seçimini yenile."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
            }
            if funding == .external {
                Text(L10n.text(kind == .payment
                    ? "Bu ödeme hiçbir kayıtlı hesabın bakiyesini değiştirmez."
                    : "Bu taksitler harcama kayıtlarında görünür; kayıtlı hesap bakiyesi değişmez."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
            } else if splitCashExpense && selectedFundingAccountID != nil {
                Menu {
                    Button(L10n.text("Tek seferde ödedim")) { cashTiming = .upfront }
                        .accessibilityIdentifier("native-entry-cash-upfront")
                    Button(L10n.text("Her ay hesabımdan çıkacak")) { cashTiming = .periodic }
                        .accessibilityIdentifier("native-entry-cash-periodic")
                } label: {
                    Label(L10n.text(cashTiming == .upfront ? "Tek seferde ödedim" :
                        cashTiming == .periodic ? "Her ay hesabımdan çıkacak" : "Bankadan düşüş zamanı"),
                          systemImage: "calendar")
                }.buttonStyle(MobileGlassButton(skin: skin)).accessibilityIdentifier("native-entry-cash-timing")
                if cashTiming == .periodic {
                    Text(L10n.text("Taksitler işlemin tarihinde ve takip eden aylarda hesaptan düşülür."))
                        .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var inputSeparator: String { L10n.formattingLocale(for: L10n.currentSelection).decimalSeparator ?? "," }
    private var displayInputAmount: String {
        amount.isEmpty ? "0" : amount.replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: ",", with: inputSeparator)
    }
    private var keypad: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: 3), spacing: 6) {
            ForEach((NativeCurrency.digits(currency) == 0 ? ["1","2","3","4","5","6","7","8","9","0","⌫"] : ["1","2","3","4","5","6","7","8","9",",","0","⌫"]), id: \.self) { key in
                Button { typeAmount(key) } label: {
                    Text(key == "," ? inputSeparator : key).font(KesedarNumberFont.font(.title2))
                        .frame(maxWidth: .infinity, minHeight: typeSize.isAccessibilitySize ? 54 : 46)
                        .background(skin.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(skin.ink)
                }.buttonStyle(KesedarPress(scale: 0.93)).accessibilityLabel(key == "⌫" ? L10n.text("Sil") : key == "," ? inputSeparator : key)
                    .accessibilityIdentifier("native-entry-key-" + key)
            }
        }
    }

    private var canSave: Bool {
        guard let cents, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        if kind == .payment {
            return card != nil && (unchangedLegacyFunding || selectedFundingAccountID != nil || funding == .external)
        }
        if kind == .expense, installmentCount > 1, cents < Int64(installmentCount), !usesLegacyInstallmentCount {
            return false
        }
        if splitCashExpense {
            return unchangedLegacyFunding || funding == .external ||
                (selectedFundingAccountID != nil && (cashTiming == .upfront || cashTiming == .periodic))
        }
        return true
    }

    private func typeAmount(_ key: String) {
        if key == "⌫" {
            if !amount.isEmpty { amount.removeLast() }
            return
        }
        amount = amount.replacingOccurrences(of: ".", with: ",")
        if key == "," {
            guard NativeCurrency.digits(currency) > 0, !amount.contains(",") else { return }
            if amount.isEmpty { amount = "0" }
            amount += ","
            return
        }
        let parts = amount.split(separator: ",", omittingEmptySubsequences: false)
        if parts.count == 2 {
            guard parts[1].count < NativeCurrency.digits(currency) else { return }
        } else {
            guard amount.count < 9 else { return }
            if amount == "0" { amount = "" }
        }
        amount += key
    }

    private func requestEntryClose() {
        guard !committing else { return }
        if hasUnsavedChanges {
            focus = nil
            confirmDiscardDraft = true
        } else {
            closeEntry()
        }
    }

    private func closeEntry() {
        focus = nil
        if let close = embeddedClose ?? sheetClose { close() } else { dismiss() }
    }

    private func commitEntry() {
        guard !committing, canSave, let cents else { return }
        committing = true
        let calendar = Calendar.current
        let editingSameDay = original.map {
            calendar.isDate(InstallmentSchedule.originDate($0, calendar: calendar), inSameDayAs: date)
        } ?? false
        let hasPlan = kind == .expense && installmentCount > 1
        let keepLegacyDay = editingSameDay && (original?.installments ?? 1) > 1
        let planDay = hasPlan
            ? (keepLegacyDay ? original?.installmentOriginDay : InstallmentSchedule.civilDay(date, calendar: calendar))
            : nil
        let dropsDayAnchor = !hasPlan && original?.installmentOriginDay != nil
        let persistedDate = editingSameDay && !dropsDayAnchor ? (original?.date ?? date) : date
        let specialFunding = kind == .payment || splitCashExpense
        let account = specialFunding
            ? (unchangedLegacyFunding ? original?.cashAccountID : selectedFundingAccountID)
            : (kind == .expense && card != nil ? nil : eligibleAccountID)
        let paymentSource: CardPaymentSource? = kind == .payment && !unchangedLegacyFunding
            ? (account == nil ? .external : .linkedAccount) : nil
        let cashAccounting: CashInstallmentTreatment? = splitCashExpense && !unchangedLegacyFunding
            ? (funding == .external ? .external : cashTiming) : nil
        do {
            try save(Entry(id: original?.id ?? UUID(), title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                           cents: cents, date: persistedDate, income: kind == .income,
                           card: kind == .expense || kind == .payment ? card?.rawValue : nil,
                           categoryID: kind == .expense ? categoryID : nil,
                           installments: kind == .expense && installmentCount > 1 ? installmentCount : nil,
                           investment: kind == .investment ? true : nil,
                           cardPayment: kind == .payment ? true : nil,
                           cashAccountID: account,
                           note: entryNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                               ? nil : entryNote.trimmingCharacters(in: .whitespacesAndNewlines),
                           currencyCode: lira ? nil : currency, cardPaymentSource: paymentSource,
                           cashInstallmentTreatment: cashAccounting,
                           monthlyRepeat: repeatsMonthly && (kind == .income || kind == .expense && installmentCount == 1)
                               ? (original.map { Calendar.current.isDate($0.date, inSameDayAs: date) } == true
                                  ? original?.monthlyRepeat ?? NativeMonthlyRepeat.beginning(after: date)
                                  : NativeMonthlyRepeat.beginning(after: date)) : nil, installmentOriginDay: planDay))
            closeEntry()
        } catch {
            committing = false
            failureMessage = (error as? GoalRuleError)?.localizedDescription ?? "Cihaz kaydı yazılamadı."
            saveFailurePulse += 1
            failed = true
        }
    }
}

private struct NativeInstallmentSelection: View {
    let currentCount: Int
    let onCancel: () -> Void
    let onClear: () -> Void
    let onConfirm: (Int) -> Void
    @State private var draft: String

    init(currentCount: Int, onCancel: @escaping () -> Void,
         onClear: @escaping () -> Void, onConfirm: @escaping (Int) -> Void) {
        self.currentCount = currentCount
        self.onCancel = onCancel
        self.onClear = onClear
        self.onConfirm = onConfirm
        // Display and validate the prefilled count using the same sheet state.
        _draft = State(initialValue: String(currentCount > 1 ? currentCount : 2))
    }

    private var installmentInput: Int? {
        let digits = L10n.numericInput(draft)
        guard !digits.isEmpty, digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let count = Int(digits), (2...36).contains(count) || (count > 36 && count == currentCount) else { return nil }
        return count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Taksit sayısı", text: $draft)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("native-entry-installment-count")
                } footer: {
                    Text("Toplam alışveriş tutarını harcama ekranında gir.")
                }
                if currentCount > 1 {
                    Button("Peşin ödemeye dön", action: onClear)
                    .accessibilityIdentifier("native-entry-installment-clear")
                }
            }
            .navigationTitle("Taksitli harcama")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Vazgeç", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tamam") {
                        guard let installmentInput else { return }
                        onConfirm(installmentInput)
                    }
                    .disabled(installmentInput == nil)
                    .accessibilityIdentifier("native-entry-installment-confirm")
                }
            }
        }
    }

}


private struct KesedarWelcomeCard {
    let name: String
    let limit: Int64?
}

private struct KesedarWelcome: View {
    @Binding var language: String
    let initialName: String
    let initialCurrency: String
    let guideOnly: Bool
    let onClose: () -> Void
    let onRestore: () -> Void
    let onFinish: (String, String, Int64?, Int64?, [KesedarWelcomeCard], Bool, Bool) throws -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    @FocusState private var field: Field?
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var page = 0
    @State private var name = ""
    @State private var currency = NativeCurrency.primary
    @State private var budget = ""
    @State private var opening = ""
    private struct CardDraft: Identifiable {
        let id = UUID()
        var name = ""
        var limit = ""
    }
    @State private var cardDrafts: [CardDraft] = []
    @State private var showCardFields = false
    @State private var saveError = false
    @State private var validationMessage: String?
    private enum Field: Hashable { case name, budget, opening, cardName(UUID), cardLimit(UUID) }
    private var skin: MobileSkin { .init(dark: scheme == .dark) }
    private var reduced: Bool { systemReducedMotion || localReducedMotion }
    private func t(_ key: String) -> String { L10n.text(key, language: language) }
    private let titles = ["Kesedar’a hoş geldin", "Harcamanı tek bakışta gör", "Kartların ve limitlerin tek yerde", "Hedef koy, kumbarayı doldur", "Kurulum", "Hazırsın"]
    private let descriptions = [
        "Paranı sakin, net ve yalnızca kendi cihazında yönet.",
        "Aylık harcamanı, kalan bütçeni ve geçen aya farkını tek bir özette takip et.",
        "Kartlar, hesaplar, taksitler ve ekstre günleri bir arada.",
        "Birikim hedeflerin için para ayır, kumbaranın dolduğunu izle.",
        "Para birimini seç. Diğer alanları boş bırakabilir, sonra Ayarlar’dan tamamlayabilirsin.",
        "İstersen kısa bir turla neyin nerede olduğunu gör."
    ]
    private let tour: [(String, String, String)] = [
        ("Aylık özetin", "Bu ayki harcaman ve kalan bütçen burada.", "creditcard"),
        ("Günü seç", "Grafikte bir gün seçince kategoriler ve işlemler o güne göre güncellenir.", "chart.xyaxis.line"),
        ("Harcama ekle", "Alt menüdeki + ile ilk işlemini ekle.", "plus"),
        ("Her şey bir arada", "İşlemler, kartlar ve ayarlara alt menüden ulaş.", "square.grid.2x2"),
        ("Ana sayfayı kişiselleştir", "Düzenle ile bölümleri sırala, gizle ya da klasik kartı taşı.", "slider.horizontal.3")
    ]

    var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Color.clear.frame(height: 0).id("welcome-top")
                        if guideOnly { guide }
                        else if page == 0 || page == 5 { landing }
                        else {
                            HStack {
                                if page == 4 { secondary("Geri", id: "welcome-back") { advance(3) } }
                                Spacer()
                                secondary("Atla", id: "welcome-skip") { page == 4 ? skipWelcome() : advance(4) }
                            }
                            if page < 4 { illustration(page) }
                            heading(t(titles[page]))
                            detail(t(descriptions[page]))
                            if page == 4 { setup }
                            Spacer(minLength: 12)
                            dots(count: 5, current: page - 1)
                            primary("Devam et", id: "welcome-continue") { advance(page + 1) }
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 18)
                    .frame(minHeight: proxy.size.height, alignment: .top)
                    .frame(maxWidth: 510).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: page) { _, _ in
                    scroll.scrollTo("welcome-top", anchor: .top); headingFocused = true
                }
            }
        }
        .background(skin.canvas.ignoresSafeArea())
        .foregroundStyle(skin.ink).tint(skin.accent)
        .onAppear { name = initialName; currency = initialCurrency }
        .alert(t("Ayarlar kaydedilemedi"), isPresented: $saveError) {
            Button(t("Tamam"), role: .cancel) {}
        } message: { Text(t(validationMessage ?? "Ayarlar kaydedilemedi. Tekrar dene.")) }
        .accessibilityIdentifier("kesedar-welcome")
    }

    private var landing: some View {
        VStack(spacing: 15) {
            Spacer(minLength: 18)
            if page == 0 {
                mark
                Text(verbatim: "kesedar").font(KesedarTypography.headingFixed(46)).accessibilityHidden(true)
                heading(t(titles[0]), size: .title2)
            } else {
                Image(systemName: "checkmark").font(.system(size: 40, weight: .semibold))
                    .foregroundStyle(skin.accent).frame(width: 88, height: 88)
                    .background(skin.accent.opacity(0.14), in: Circle()).accessibilityHidden(true)
                let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                heading(clean.isEmpty ? t(titles[5]) : LocalizedReady(clean, language: language))
            }
            detail(t(descriptions[page])).multilineTextAlignment(.center).frame(maxWidth: 290)
            if page == 0 {
                protectionNote
                primary("Başla", id: "welcome-continue") { advance(1) }.padding(.top, 18)
                secondary("Şifreli yedekten geri yükle", id: "welcome-restore", action: onRestore)
                secondary("Atla", id: "welcome-skip", action: skipWelcome)
            } else {
                primary("Turu başlat", id: "welcome-continue") { finish(guide: true) }.padding(.top, 18)
                primary("Şimdilik geç", id: "welcome-finish", prominent: false) { finish() }
                secondary("Harcama ekle", id: "welcome-first-expense") { finish(add: true) }
                secondary("Geri", id: "welcome-back") { advance(4) }
            }
            Spacer(minLength: 18)
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center)
    }

    private func LocalizedReady(_ name: String, language: String) -> String {
        L10n.interpolate("Hazırsın, {0}", [name], language: language)
    }
    private var mark: some View {
        RoundedRectangle(cornerRadius: 26).fill(gradient)
            .overlay { Circle().fill(WidgetPaint.color(0xFF6A1A)).frame(width: 38, height: 38) }
            .frame(width: 92, height: 92)
            .shadow(color: WidgetPaint.color(0x1E1C4B).opacity(0.33), radius: 15, y: 12)
            .accessibilityHidden(true)
    }
    private var gradient: LinearGradient {
        LinearGradient(colors: [WidgetPaint.color(0x1E1C4B), WidgetPaint.color(0x313889)], startPoint: .top, endPoint: .bottom)
    }
    private func heading(_ title: String, size: Font.TextStyle = .largeTitle) -> some View {
        Text(title).font(KesedarHeading.font(size)).accessibilityAddTraits(.isHeader)
            .accessibilityFocused($headingFocused).accessibilityIdentifier("welcome-heading").fixedSize(horizontal: false, vertical: true)
    }
    private func detail(_ text: String) -> some View {
        Text(text).font(KesedarTypography.body(.body)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
    }
    private func dots(count: Int, current: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<count, id: \.self) { i in
                Capsule().fill(i == current ? skin.accent : skin.line).frame(width: i == current ? 22 : 6, height: 6)
            }
        }.accessibilityHidden(true)
    }

    private func illustration(_ step: Int) -> some View {
        let shape = RoundedRectangle(cornerRadius: 30)
        return ZStack {
            shape.fill(skin.paper)
            if step == 1 {
                VStack(spacing: 17) {
                    RoundedRectangle(cornerRadius: 18).fill(gradient).frame(height: 100).overlay(alignment: .leading) {
                        VStack(alignment: .leading, spacing: 9) {
                            HStack { Circle().fill(.orange).frame(width: 7, height: 7); Capsule().fill(.white.opacity(0.55)).frame(width: 48, height: 7) }
                            Capsule().fill(.white).frame(width: 110, height: 15)
                            Capsule().fill(skin.blue).frame(width: 130, height: 5)
                        }.padding(.leading, 17)
                    }
                    Canvas { context, size in
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: size.height * 0.86))
                        line.addCurve(to: CGPoint(x: size.width * 0.52, y: size.height * 0.63),
                                      control1: CGPoint(x: size.width * 0.25, y: 0), control2: CGPoint(x: size.width * 0.30, y: size.height * 0.19))
                        line.addCurve(to: CGPoint(x: size.width, y: size.height * 0.24),
                                      control1: CGPoint(x: size.width * 0.75, y: size.height * 0.94), control2: CGPoint(x: size.width * 0.73, y: -9))
                        context.stroke(line, with: .color(skin.blue), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    }.frame(height: 44)
                }.frame(maxWidth: 220).padding(22)
            } else if step == 2 {
                ZStack {
                    sampleCard(WidgetPaint.color(0x313889)).rotationEffect(.degrees(-11)).offset(x: -10, y: -22)
                    sampleCard(WidgetPaint.color(0x2A6B4A)).rotationEffect(.degrees(7)).offset(x: 9, y: -1)
                    sampleCard(WidgetPaint.color(0x2B5E99)).offset(y: 22)
                }.padding(22)
            } else {
                VStack(spacing: 9) {
                    Image(systemName: "circle.fill").font(.system(size: 23)).foregroundStyle(WidgetPaint.color(0xE3A22E))
                    KesedarWelcomePig().fill(WidgetPaint.color(skin.dark ? 0xF196B1 : 0xE67C9E))
                        .overlay(alignment: .topTrailing) { Circle().fill(skin.ink).frame(width: 6, height: 6).padding(.trailing, 47).padding(.top, 40) }
                        .frame(width: 177, height: 113)
                    Capsule().fill(skin.fill).frame(width: 146, height: 8)
                        .overlay(alignment: .leading) { Capsule().fill(skin.accent).frame(width: 93) }
                }
            }
        }.frame(height: 220)
            .overlay { shape.strokeBorder(skin.line) }.accessibilityHidden(true)
    }

    private func sampleCard(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 17).fill(color).frame(width: 171, height: 103)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 15) {
                    RoundedRectangle(cornerRadius: 4).fill(WidgetPaint.color(0xE8D7A5)).frame(width: 27, height: 17)
                    Capsule().fill(.white.opacity(0.63)).frame(width: 67, height: 5)
                }.padding(16)
            }
    }

    private var protectionNote: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.shield.fill").foregroundStyle(skin.accent)
                .frame(width: 34, height: 34).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(t("Verilerin cihazında kalır"))
                    .font(KesedarTypography.body(.subheadline, weight: .bold))
                Text(t("Kesedar hesap açmadan, çevrimdışı çalışır. Finansal kayıtların cihazında AES‑256‑GCM ile şifrelenir ve Kesedar sunucularına gönderilmez."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            }
        }.frame(maxWidth: 330, alignment: .leading)
            .multilineTextAlignment(.leading)
            .modifier(KesedarReferencePanel(skin: skin, padding: 14))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("welcome-security")
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                setupHeading("Tercihlerin", icon: "person.crop.circle")
                TextField(t("Adın (isteğe bağlı)"), text: $name).textContentType(.givenName)
                    .textInputAutocapitalization(.words).focused($field, equals: .name).submitLabel(.done)
                    .onSubmit { field = nil }.onChange(of: name) { _, value in
                        if value.count > 60 || value.utf8.count > 240 { name = String(value.prefix(60)).dropUntilFitsWelcome }
                    }
                    .padding(.horizontal, 12).frame(minHeight: 46).background(skin.fill, in: RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("welcome-name")
                NativeCurrencyField(title: "Varsayılan para birimi", value: $currency, identifier: "welcome-currency")
                    .padding(.horizontal, 12).frame(minHeight: 46).background(skin.fill, in: RoundedRectangle(cornerRadius: 12))
                    .onChange(of: currency) { _, _ in budget = ""; opening = "" }
            }.modifier(KesedarReferencePanel(skin: skin, padding: 14))

            VStack(alignment: .leading, spacing: 12) {
                setupHeading("Başlangıç bakiyesi", icon: "wallet.bifold")
                setupAmount("Başlangıç bakiyesi", raw: $opening, code: currency, focus: .opening, id: "welcome-opening")
                Text(t("Nakit hesabına eklenir, gelir olarak sayılmaz."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                Divider()
                setupHeading("Aylık bütçe", icon: "chart.pie")
                setupAmount("Aylık bütçe", raw: $budget, code: currency, focus: .budget, id: "welcome-budget")
            }.modifier(KesedarReferencePanel(skin: skin, padding: 14))

            VStack(alignment: .leading, spacing: 12) {
                Button {
                    field = nil
                    withAnimation(reduced ? nil : .easeInOut(duration: 0.22)) { showCardFields.toggle() }
                } label: {
                    HStack(spacing: 10) {
                        setupHeading("Kredi kartı ekle (isteğe bağlı)", icon: "creditcard")
                        Spacer(minLength: 6)
                        Image(systemName: showCardFields ? "chevron.up" : "chevron.down")
                            .font(.footnote.weight(.semibold)).foregroundStyle(skin.accent).accessibilityHidden(true)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(KesedarPress())
                    .accessibilityValue(t(showCardFields ? "Açık" : "Kapalı"))
                    .accessibilityIdentifier("welcome-cards")
                if showCardFields {
                    Text(t("Kartın adını sen koy. Kart numarası veya banka bağlantısı gerekmez."))
                        .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                    ForEach($cardDrafts) { $card in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                TextField(t("Kart adı"), text: $card.name)
                                    .textInputAutocapitalization(.words)
                                    .focused($field, equals: .cardName(card.id))
                                    .submitLabel(.done).onSubmit { field = nil }
                                    .padding(.horizontal, 12).frame(minHeight: 46)
                                    .background(skin.fill, in: RoundedRectangle(cornerRadius: 12))
                                    .accessibilityIdentifier("welcome-card-name")
                                Button(role: .destructive) {
                                    field = nil
                                    let id = card.id
                                    cardDrafts.removeAll { $0.id == id }
                                } label: {
                                    Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                                }.accessibilityLabel(t("Kartı kaldır"))
                            }
                            setupAmount("Kart limiti", raw: $card.limit, code: NativeCurrency.primary,
                                        focus: .cardLimit(card.id), id: "welcome-card-limit")
                        }
                    }
                    Button { cardDrafts.append(CardDraft()) } label: {
                        Label(t("Kart ekle"), systemImage: "plus").frame(minHeight: 44)
                    }.buttonStyle(MobileGlassButton(skin: skin))
                        .disabled(cardDrafts.count >= 100)
                        .accessibilityIdentifier("welcome-card-add")
                }
            }.modifier(KesedarReferencePanel(skin: skin, padding: 14))
        }
    }

    private func setupHeading(_ title: String, icon: String) -> some View {
        Label(t(title), systemImage: icon).font(KesedarTypography.body(.subheadline, weight: .bold))
            .foregroundStyle(skin.ink)
    }

    private func setupAmount(_ title: String, raw: Binding<String>, code: String, focus: Field, id: String) -> some View {
        HStack(spacing: 8) {
            TextField(t("İsteğe bağlı"), text: raw).keyboardType(.decimalPad)
                .focused($field, equals: focus).accessibilityLabel(t(title))
                .accessibilityIdentifier(id)
            Text(verbatim: code).font(KesedarNumberFont.font(.caption)).foregroundStyle(skin.soft)
                .accessibilityHidden(true)
        }.padding(.horizontal, 12).frame(minHeight: 46)
            .background(skin.fill, in: RoundedRectangle(cornerRadius: 12))
    }

    private var guide: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { heading(t("Kullanım rehberi"), size: .title2); Spacer(); secondary("Kapat", id: "welcome-skip", action: onClose) }
            Spacer(minLength: 12)
            let tip = tour[min(page, tour.count - 1)]
            Image(systemName: tip.2).font(.system(size: 40, weight: .medium)).foregroundStyle(skin.accent)
                .frame(width: 96, height: 96).background(skin.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 24))
                .accessibilityHidden(true)
            Text(t(tip.0)).font(KesedarHeading.font(.largeTitle))
            detail(t(tip.1))
            Spacer(minLength: 10)
            dots(count: tour.count, current: page)
            primary(page == tour.count - 1 ? "Bitti" : "Devam et", id: "welcome-guide-next") {
                if page == tour.count - 1 { onClose() } else { advance(page + 1) }
            }
            secondary("Kapat", id: "welcome-continue", action: onClose)
        }
    }

    private func primary(_ key: String, id: String, prominent: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t(key)).font(KesedarTypography.body(.headline)).multilineTextAlignment(.center)
                .padding(.horizontal, 13).padding(.vertical, 10).frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(prominent ? (scheme == .dark ? Color.black : Color.white) : skin.ink)
                .background(prominent ? skin.accent : skin.paper, in: RoundedRectangle(cornerRadius: 16))
                .contentShape(Rectangle())
        }.buttonStyle(KesedarPress()).accessibilityIdentifier(id)
    }
    private func secondary(_ key: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t(key)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                .foregroundStyle(skin.accent).padding(.horizontal, 11).frame(minHeight: 44)
                .contentShape(Rectangle())
        }.buttonStyle(KesedarPress()).accessibilityIdentifier(id)
    }

    private func advance(_ next: Int) {
        field = nil
        if !guideOnly, page == 4, next > page, let issue = invalidSetup {
            validationMessage = issue
            saveError = true
            return
        }
        withAnimation(reduced ? nil : .easeInOut(duration: 0.24)) { page = next }
    }
    private func provided(_ raw: String) -> Bool {
        !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private func amount(_ raw: String, code: String, allowZero: Bool = false) -> Int64? {
        guard let amount = NativeCurrency.parsed(raw, code),
              ((allowZero ? 0 : 1)...99_999_999_999).contains(amount) else { return nil }
        return amount
    }
    private var invalidSetup: String? {
        if provided(budget), amount(budget, code: currency) == nil { return "Aylık bütçe tutarını kontrol et." }
        if provided(opening), amount(opening, code: currency, allowZero: true) == nil { return "Başlangıç bakiyesini kontrol et." }
        let cards = cardDrafts.filter { provided($0.name) || provided($0.limit) }
        let names = cards.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        if !names.allSatisfy(NativeCreditSettings.validCardName)
                || Set(names.map(NativeCreditSettings.nameKey)).count != names.count {
            return "Her kart için geçerli ve farklı bir ad gir."
        }
        if cards.contains(where: { provided($0.limit) && amount($0.limit, code: NativeCurrency.primary) == nil }) {
            return "Kart limitlerini kontrol et."
        }
        return nil
    }
    private func skipWelcome() {
        field = nil
        do { try onFinish(initialName, initialCurrency, nil, nil, [], false, false) }
        catch { validationMessage = nil; saveError = true }
    }

    private func finish(add: Bool = false, guide: Bool = false) {
        field = nil
        if let issue = invalidSetup {
            validationMessage = issue
            saveError = true
            return
        }
        do {
            try onFinish(name, currency, amount(budget, code: currency),
                amount(opening, code: currency, allowZero: true),
                cardDrafts.filter { provided($0.name) }.map {
                    KesedarWelcomeCard(name: $0.name.trimmingCharacters(in: .whitespacesAndNewlines),
                                       limit: amount($0.limit, code: NativeCurrency.primary))
                }, add, guide)
        } catch { validationMessage = nil; saveError = true }
    }
}

private struct KesedarWelcomePig: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat,_ y: CGFloat) -> CGPoint { CGPoint(x: x * rect.width, y: y * rect.height) }
        var path = Path()
        path.move(to: p(0.16,0.63))
        path.addQuadCurve(to: p(0.64,0.22), control: p(0.09,0.20))
        path.addLine(to: p(0.81,0.04)); path.addLine(to: p(0.80,0.31))
        path.addQuadCurve(to: p(0.88,0.46), control: p(0.86,0.35))
        path.addLine(to: p(0.97,0.46)); path.addLine(to: p(0.97,0.68))
        path.addLine(to: p(0.84,0.73)); path.addLine(to: p(0.77,0.94)); path.addLine(to: p(0.66,0.94))
        path.addLine(to: p(0.62,0.84)); path.addLine(to: p(0.38,0.84)); path.addLine(to: p(0.34,0.94))
        path.addLine(to: p(0.22,0.94)); path.addLine(to: p(0.21,0.77))
        path.addQuadCurve(to: p(0.16,0.63), control: p(0.15,0.69)); path.closeSubpath()
        return path
    }
}

private extension String {
    var dropUntilFitsWelcome: String {
        var candidate = self
        while candidate.utf8.count > 240 { candidate.removeLast() }
        return candidate
    }
}


enum KesedarSetupCardAppearance: String, CaseIterable, Codable, Identifiable {
    case night, coral, island
    var id: Self { self }
    var title: String {
        switch self {
        case .night: "Gece"
        case .coral: "Mercan"
        case .island: "Ada"
        }
    }
    var colors: (UInt32, UInt32) {
        switch self {
        case .night: (0x17153D, 0x5547A6)
        case .coral: (0x922333, 0xD94A45)
        case .island: (0x0D5C72, 0x168677)
        }
    }
}

private struct KesedarGuidedDraft {
    struct Card {
        let name: String
        let terms: NativeCardTerms
    }
    var currency: String
    var name: String? = nil
    var opening: Int64? = nil
    var budget: Int64? = nil
    var paymentMethods: [String]? = nil
    var cards: [Card] = []
    var goal: NativeGoal? = nil
    var layout: KesedarHomeLayout? = nil
}

private struct KesedarGuidedSetup: View {
    let language: String
    let initialName: String
    let initialCurrency: String
    let initialLayout: KesedarHomeLayout
    let shortcuts: [NativeShortcut]
    let existingCardNames: [String]
    let initialPaymentMethods: [String]
    let reopened: Bool
    let canSetOpening: Bool
    let currencyLocked: Bool
    let onCancel: () -> Void
    let onRestore: () -> Void
    let onFinish: (KesedarGuidedDraft, Bool) throws -> Void
    let preview: (KesedarGuidedDraft, KesedarHomeSection?) -> AnyView

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReduced = false
    @FocusState private var focused: String?
    @AccessibilityFocusState private var headingFocused: Bool
    @State private var step: Step = .welcome
    @State private var name = ""
    @State private var currency = NativeCurrency.primary
    @State private var cash = ""
    @State private var budget = ""
    @State private var paymentMethods: Set<NativeWalletMethod> = []
    @State private var stagedCards: [KesedarGuidedDraft.Card] = []
    @State private var cardName = ""
    @State private var limit = ""
    @State private var cutoff = ""
    @State private var due = ""
    @State private var debt = ""
    @State private var debtMode: Debt = .unknown
    @State private var appearance: KesedarSetupCardAppearance = .night
    @State private var goalName = ""
    @State private var target = ""
    @State private var hasDate = false
    @State private var goalDate = Date.now
    @State private var goalID = UUID()
    @State private var choice: KesedarHomeLayout?
    @State private var wantsCard = false
    @State private var wantsGoal = false
    @State private var skipped: Set<Step> = []
    @State private var editingLayout = false
    @State private var note: String?
    @State private var saving = false
    @State private var showWelcomeTiles = false
    private enum Debt { case unknown, none, amount }
    private enum Step: Int, Hashable {
        case welcome, balance, budget, payments, card, goal, home, ready, skipped
        var title: String {
            switch self {
            case .welcome: "Kesedar’a hoş geldin"
            case .balance: "Şu an ne kadar paran var?"
            case .budget: "Bu ay ne kadar harcamayı planlıyorsun?"
            case .payments: "Nasıl ödüyorsun?"
            case .card: "Kredi kartı eklemek ister misin?"
            case .goal: "Bir birikim hedefi koymak ister misin?"
            case .home: "Ana Sayfanı özelleştir"
            case .ready: "Hazırsın"
            case .skipped: "Kurulum atlandı"
            }
        }
    }
    private var skin: MobileSkin { .init(dark: scheme == .dark) }
    private var reduceMotion: Bool { systemReduced || localReduced }
    private var spring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.76) }
    private func t(_ value: String) -> String { L10n.text(value, language: language) }
    private func clean(_ value: String) -> String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func amount(_ value: String, _ code: String, zero: Bool = false) -> Int64? {
        guard let cents = KesedarInput.cents(value, zero ? .nonnegative : .positive,
                                             fractionDigits: NativeCurrency.digits(code), allowsLiraLabels: code == NativeCurrency.primary),
              ((zero ? 0 : 1)...99_999_999_999).contains(cents)
        else { return nil }
        return cents
    }

    private var pendingCard: KesedarGuidedDraft.Card? {
        let today = Calendar.current.startOfDay(for: .now)
        let raw = clean(cardName)
        let openingDebt: Int64? = debtMode == .none ? 0 :
            (debtMode == .amount ? amount(debt, NativeCurrency.primary, zero: true) : nil)
        let terms = NativeCardTerms(limit: amount(limit, NativeCurrency.primary),
            cutoffDay: KesedarInput.day(clean(cutoff)), dueDay: KesedarInput.day(clean(due)),
            openingDebt: openingDebt, openingDebtDate: openingDebt == nil ? nil : today, appearance: appearance,
            openingAtStartOfDay: openingDebt == nil ? nil : true)
        return NativeCreditSettings.validCardName(raw) ? .init(name: raw, terms: terms) : nil
    }

    private var draft: KesedarGuidedDraft {
        let newCards = wantsCard && !skipped.contains(.card) ? stagedCards + (pendingCard.map { [$0] } ?? []) : []
        let title = clean(goalName)
        let newGoal: NativeGoal? = wantsGoal && !skipped.contains(.goal) && !title.isEmpty
            ? amount(target, NativeCurrency.primary).map { NativeGoal(id: goalID, title: title, target: $0,
                                                                       due: hasDate ? goalDate : nil) } : nil
        return .init(currency: currency, name: skipped.contains(.balance) || clean(name).isEmpty ? nil : clean(name),
            opening: canSetOpening && !skipped.contains(.balance) ? amount(cash, currency, zero: true) : nil,
            budget: skipped.contains(.budget) ? nil : amount(budget, currency),
            paymentMethods: skipped.contains(.payments) ? nil : NativeWalletMethod.allCases.filter { paymentMethods.contains($0) }.map(\.rawValue),
            cards: newCards,
            goal: newGoal, layout: skipped.contains(.home) ? nil : choice)
    }

    var body: some View {
        VStack(spacing: 0) {
            if step != .welcome && step != .skipped { topBar }
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Color.clear.frame(height: 0).id("setup-top")
                        content.id(step)
                            .transition(reduceMotion ? .identity : .opacity.combined(with: .offset(y: 14)))
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .frame(maxWidth: 510).frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: step) { _, _ in
                    scroll.scrollTo("setup-top", anchor: .top)
                    headingFocused = true
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 3) {
                if let note {
                    Text(t(note)).font(KesedarTypography.body(.footnote, weight: .medium))
                        .foregroundStyle(WidgetPaint.color(skin.dark ? 0xFFA99F : 0xA83027))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("guided-setup-error")
                }
                footer
            }.padding(.horizontal, 18).padding(.vertical, 8).frame(maxWidth: 510).frame(maxWidth: .infinity)
                .background(skin.canvas)
        }
        .background(skin.canvas.ignoresSafeArea())
        .foregroundStyle(skin.ink).tint(skin.accent)
        .onAppear {
            name = initialName
            currency = initialCurrency
            paymentMethods = Set(initialPaymentMethods.compactMap(NativeWalletMethod.init(rawValue:)))
        }
        .sheet(isPresented: $editingLayout) {
            KesedarHomeEditor(initial: choice ?? initialLayout, shortcuts: shortcuts) { layout in
                    choice = layout
                    editingLayout = false
                }
        }
    }

    private var topBar: some View {
        HStack(spacing: 9) {
            Button(t("Geri")) { go(Step(rawValue: step.rawValue - 1) ?? .welcome) }
                .font(KesedarTypography.body(.footnote, weight: .semibold))
                .frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("welcome-back")
            HStack(spacing: 4) {
                ForEach(1...Step.home.rawValue, id: \.self) { n in
                    Capsule().fill(n <= step.rawValue ? WidgetPaint.color(0xFF8126) : skin.line).frame(height: 5)
                }
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.interpolate("Adım {0} / {1}",
                    [String(min(Step.home.rawValue, step.rawValue)), String(Step.home.rawValue)], language: language))
            if step != .ready {
                Button(t("Şimdilik geç")) {
                    skipped.insert(step)
                    forward(skip: true)
                }
                .font(KesedarTypography.body(.footnote, weight: .semibold))
                .frame(minHeight: 44).accessibilityIdentifier("guided-skip-step")
            }
        }.foregroundStyle(skin.accent).padding(.horizontal, 18)
    }

    @ViewBuilder private var content: some View {
        if step == .welcome {
            VStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 27)
                    .fill(LinearGradient(colors: [WidgetPaint.color(0x1E1C4B), WidgetPaint.color(0x313889)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay { Circle().fill(WidgetPaint.color(0xFF6A1A)).frame(width: 42, height: 42) }
                    .frame(width: 100, height: 100)
                    .shadow(color: WidgetPaint.color(0x313889).opacity(0.35), radius: 18, y: 10)
                    .accessibilityHidden(true)
                Text(verbatim: "kesedar").font(KesedarTypography.headingFixed(44)).accessibilityHidden(true)
                title
                Text(t("Kesedar hesap açmadan, çevrimdışı çalışır. Finansal kayıtların cihazında AES‑256‑GCM ile şifrelenir ve Kesedar sunucularına gönderilmez."))
                    .font(KesedarTypography.body(.body)).foregroundStyle(skin.soft)
                welcomeTiles
                Label(t("Verilerin cihazında kalır"), systemImage: "lock.shield.fill")
                    .font(KesedarTypography.body(.subheadline, weight: .semibold)).foregroundStyle(skin.accent)
                if reopened {
                    Text(t("Mevcut kayıtların korunur. Boş bıraktığın alanlar değiştirilmez."))
                        .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                }
            }.padding(.top, 35).padding(.bottom, 16)
                .frame(maxWidth: .infinity).multilineTextAlignment(.center)
        } else {
            title
            switch step {
            case .balance: balancePage
            case .budget: budgetPage
            case .payments: paymentMethodPage
            case .card: cardPage
            case .goal: goalPage
            case .home: homePage
            case .ready: actualPreview
            case .skipped:
                Text(t("Kurulumu dilediğin zaman Ayarlar → Hakkında ve Destek’ten tekrar açabilirsin."))
                    .font(KesedarTypography.body(.body)).foregroundStyle(skin.soft)
            default: EmptyView()
            }
        }
    }

    private var welcomeTiles: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { welcomeTileViews }
            VStack(spacing: 8) { welcomeTileViews }
        }
        .accessibilityHidden(true)
        .task {
            showWelcomeTiles = false
            if reduceMotion { showWelcomeTiles = true; return }
            await Task.yield()
            guard !Task.isCancelled else { return }
            showWelcomeTiles = true
        }
    }

    private var welcomeTileViews: some View {
        Group {
            welcomeTile("Bütçe", symbol: "target", colors: (0xFFC05F, 0xFF875C), index: 0)
            welcomeTile("Kartlar", symbol: "creditcard.fill", colors: (0x87CEFF, 0x9C9FFF), index: 1)
            welcomeTile("Birikim hedefi", symbol: "banknote", colors: (0xFFB9D6, 0xD9AEFB), index: 2)
        }
    }

    private func welcomeTile(_ label: String, symbol: String, colors: (UInt32, UInt32), index: Int) -> some View {
        let motion = (spring ?? .default).delay(Double(index) * 0.075)
        return VStack(spacing: 7) {
            Image(systemName: symbol).font(.title3.weight(.semibold))
            Text(t(label)).font(KesedarTypography.body(.caption, weight: .semibold))
                .multilineTextAlignment(.center)
        }
        .padding(9).frame(minWidth: 88, maxWidth: .infinity, minHeight: 66)
        .foregroundStyle(WidgetPaint.color(0x192039))
        .background(LinearGradient(colors: [WidgetPaint.color(colors.0), WidgetPaint.color(colors.1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 17))
        .fixedSize(horizontal: false, vertical: true)
        .opacity(reduceMotion || showWelcomeTiles ? 1 : 0)
        .offset(y: reduceMotion || showWelcomeTiles ? 0 : 13)
        .scaleEffect(reduceMotion || showWelcomeTiles ? 1 : 0.93)
        .animation(reduceMotion ? nil : motion, value: showWelcomeTiles)
    }

    private var title: some View {
        Text(t(step.title)).font(KesedarHeading.font(.largeTitle))
            .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            .accessibilityFocused($headingFocused).accessibilityIdentifier("welcome-heading")
    }

    private var balancePage: some View {
        VStack(alignment: .leading, spacing: 13) {
            metric("Nakit", value: cash, code: currency, symbol: "wallet.bifold.fill",
                   colors: (0x1E1C4B, 0x313889))
            if canSetOpening {
                input("Başlangıç bakiyesi", $cash, id: "welcome-opening", numeric: true, code: currency)
                Text(t("Nakit hesabına eklenir, gelir olarak sayılmaz.")).font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            } else {
                Text(t("Mevcut hesaplarının bakiyesi değişmez. Hesaplar bölümünden düzenleyebilirsin."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            }
            if !currencyLocked {
                NativeCurrencyField(title: "Varsayılan para birimi", value: $currency, identifier: "welcome-currency")
                    .padding(12).frame(minHeight: 48).background(skin.fill, in: RoundedRectangle(cornerRadius: 15))
                    .onChange(of: currency) { _, _ in
                        note = nil
                        if !cash.isEmpty && amount(cash, currency, zero: true) == nil { cash = "" }
                        if !budget.isEmpty && amount(budget, currency) == nil { budget = "" }
                    }
            }
            input("Adın (isteğe bağlı)", $name, id: "welcome-name")
        }
    }

    private var budgetPage: some View {
        VStack(alignment: .leading, spacing: 13) {
            preview(draft, .budget).allowsHitTesting(false)
            input("Aylık bütçe", $budget, id: "welcome-budget", numeric: true, code: currency)
            Text(t("Bu bütçe her ay geçerli. Bakiyenden para düşülmez."))
                .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
        }
    }

    private var paymentMethodPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Birden fazla seçenek seçebilirsin. Ekleme menüsünde bunları önce gösteririz."))
                .font(KesedarTypography.body(.body)).foregroundStyle(skin.soft)
            ForEach(NativeWalletMethod.allCases) { method in
                Toggle(isOn: Binding(get: { paymentMethods.contains(method) }, set: { enabled in
                    if enabled { paymentMethods.insert(method) } else { paymentMethods.remove(method) }
                })) {
                    Label {
                        Text(t(method.title)).font(KesedarTypography.body(.headline))
                    } icon: {
                        Image(systemName: method.icon).foregroundStyle(skin.accent).accessibilityHidden(true)
                    }
                }
                .toggleStyle(.switch)
                .tint(skin.accent)
                .padding(13).frame(minHeight: 50)
                .background(skin.fill, in: RoundedRectangle(cornerRadius: 16))
                .overlay {
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(paymentMethods.contains(method) ? skin.accent : skin.line)
                        .allowsHitTesting(false)
                }
                .accessibilityIdentifier("guided-payment-" + method.rawValue)
            }
        }
    }

    private var cardPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            choiceRow([("Kart ekle", wantsCard, { withAnimation(spring) { wantsCard = true } }),
                       ("Şimdilik geç", !wantsCard, { withAnimation(spring) { wantsCard = false } })],
                      ids: ["welcome-cards", "guided-card-none"])
            if wantsCard {
                let brand = CardBrand(rawValue: clean(cardName)) ?? .init(rawValue: "Kesedar")!
                KesedarV2CardFace(brand: brand, appearance: appearance)
                    .frame(maxWidth: 300).frame(maxWidth: .infinity)
                    .id(appearance).transition(reduceMotion ? .identity : .scale(scale: 0.96).combined(with: .opacity))
                choiceRow(KesedarSetupCardAppearance.allCases.map { item in
                    (item.title, item == appearance, { withAnimation(spring) { appearance = item } })
                }, ids: KesedarSetupCardAppearance.allCases.map { "guided-card-style-" + $0.rawValue })
                input("Kart adı", $cardName, id: "welcome-card-name")
                input("Kart limiti", $limit, id: "welcome-card-limit", numeric: true, code: NativeCurrency.primary)
                DisclosureGroup(t("Kesim / son ödeme")) {
                    input("Hesap kesim günü", $cutoff, id: "guided-card-cutoff", numeric: true)
                    input("Son ödeme günü", $due, id: "guided-card-due", numeric: true)
                }.font(KesedarTypography.body(.subheadline))
                Text(t("Başlangıç borcu (TL)")).font(KesedarTypography.body(.subheadline, weight: .semibold))
                choiceRow([("Bilmiyorum", debtMode == .unknown, { debtMode = .unknown }),
                           ("Borç yok (0)", debtMode == .none, { debtMode = .none }),
                           ("Tutar gir", debtMode == .amount, { debtMode = .amount })],
                          ids: ["guided-debt-unknown", "guided-debt-none", "guided-debt-amount"])
                if debtMode == .amount { input("Başlangıç borcu (TL)", $debt, id: "guided-card-debt", numeric: true, code: NativeCurrency.primary) }
                ForEach(stagedCards, id: \.name) { card in
                    HStack {
                        Label(card.name, systemImage: "creditcard")
                            .font(KesedarTypography.body(.subheadline, weight: .semibold))
                        Spacer()
                        Button { stagedCards.removeAll { $0.name == card.name } } label: {
                            Image(systemName: "xmark.circle").frame(width: 44, height: 44)
                        }.accessibilityLabel(t("Kartı kaldır"))
                    }
                }
                Button {
                    if let error = issue(for: .card) { note = error; return }
                    guard let pendingCard else { note = "Her kart için geçerli ve farklı bir ad gir."; return }
                    withAnimation(spring) {
                        stagedCards.append(pendingCard)
                        cardName = ""; limit = ""; cutoff = ""; due = ""; debt = ""; debtMode = .unknown
                    }
                } label: {
                    Label(t("Bir kart daha ekle"), systemImage: "plus")
                }.buttonStyle(MobileGlassButton(skin: skin))
                    .accessibilityIdentifier("welcome-card-add")
                Text(t("Kart numarası veya banka bağlantısı gerekmez."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            }
        }
    }

    private var goalPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            choiceRow([("Hedef oluştur", wantsGoal, { withAnimation(spring) { wantsGoal = true } }),
                       ("Şimdilik geç", !wantsGoal, { withAnimation(spring) { wantsGoal = false } })],
                      ids: ["guided-goal-create", "guided-goal-none"])
            if wantsGoal {
                preview(draft, .goal).allowsHitTesting(false)
                input("Hedef adı", $goalName, id: "guided-goal-name")
                input("Hedef tutarı", $target, id: "guided-goal-target", numeric: true, code: NativeCurrency.primary)
                Toggle(t("Hedef tarihi"), isOn: $hasDate).font(KesedarTypography.body(.subheadline))
                if hasDate { DatePicker(t("Hedef tarihi"), selection: $goalDate, in: Calendar.current.startOfDay(for: .now)..., displayedComponents: .date) }
                Text(t("Hedef koymak para ayırmaz. Birikimin 0’dan başlar."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            }
        }
    }

    private var homePage: some View {
        VStack(alignment: .leading, spacing: 12) {
            choiceRow([(reopened ? "Mevcut düzeni koru" : "Varsayılanı kullan", choice == nil, {
                choice = nil
            }), ("Özelleştir", choice != nil, { editingLayout = true })],
            ids: ["guided-layout-default", "guided-layout-custom"])
            actualPreview
            Text(t("Bu, Kesedar’daki gerçek Ana Sayfa bölümlerinin önizlemesi. Düzeni sonra da değiştirebilirsin."))
                .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
        }
    }

    private var actualPreview: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(t("Ana Sayfa önizlemesi"), systemImage: "rectangle.on.rectangle")
                .font(KesedarTypography.body(.footnote, weight: .semibold)).foregroundStyle(skin.accent)
                .padding(.horizontal, 10)
            preview(draft, nil).allowsHitTesting(false)
        }.padding(.vertical, 12).background(skin.canvas, in: RoundedRectangle(cornerRadius: 24))
            .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(skin.line).allowsHitTesting(false) }
            .padding(.horizontal, -2) // Match the real dashboard's 16-point side margins.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("guided-home-preview")
    }

    private func metric(_ label: String, value: String, code: String, symbol: String,
                        colors: (UInt32, UInt32)) -> some View {
        let amountLabel = amount(value, code, zero: true).map { NativeCurrency.display($0, code) } ?? "—"
        return VStack(alignment: .leading, spacing: 8) {
            Label(t(label), systemImage: symbol)
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
            Text(verbatim: amountLabel).font(KesedarNumberFont.font(.largeTitle))
                .lineLimit(1).minimumScaleFactor(0.55)
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(spring, value: amountLabel)
        }.foregroundStyle(.white)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(LinearGradient(colors: [WidgetPaint.color(colors.0), WidgetPaint.color(colors.1)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 24))
    }

    private func input(_ label: String, _ text: Binding<String>, id: String, numeric: Bool = false,
                       code: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(t(label)).font(KesedarTypography.body(.footnote, weight: .semibold))
            HStack(spacing: 5) {
                TextField(t(numeric ? "İsteğe bağlı" : label), text: text)
                    .font(numeric ? KesedarNumberFont.font(.body) : KesedarTypography.body(.body))
                    .keyboardType(numeric ? .decimalPad : .default)
                    .focused($focused, equals: id)
                    .accessibilityLabel(t(label)).accessibilityIdentifier(id)
                if let code {
                    Text(verbatim: code == "TRY" ? "₺" : code)
                        .font(KesedarNumberFont.font(.caption)).foregroundStyle(skin.soft).accessibilityHidden(true)
                }
            }.padding(.horizontal, 12).frame(minHeight: 48)
                .background(skin.fill, in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private func choiceRow(_ choices: [(String, Bool, () -> Void)], ids: [String]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                ForEach(choices.indices, id: \.self) { i in choiceButton(choices[i], id: ids[i]).fixedSize(horizontal: true, vertical: false) }
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(choices.indices, id: \.self) { i in choiceButton(choices[i], id: ids[i]) }
            }
        }
    }

    private func choiceButton(_ choice: (String, Bool, () -> Void), id: String) -> some View {
        Button(action: choice.2) {
            Text(t(choice.0)).font(KesedarTypography.body(.footnote, weight: .semibold))
                .padding(.horizontal, 10).frame(minHeight: 44)
                .foregroundStyle(choice.1 ? skin.canvas : skin.ink)
                .background(choice.1 ? skin.ink : skin.fill, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(KesedarPress())
            .accessibilityAddTraits(choice.1 ? .isSelected : [])
            .accessibilityIdentifier(id)
    }

    @ViewBuilder private var footer: some View {
        switch step {
        case .welcome:
            action("Yeni başla", id: "welcome-continue") { go(.balance) }
            if reopened { action("Vazgeç", id: "guided-cancel", strong: false, onCancel) }
            else {
                action("Yedekten geri yükle", id: "welcome-restore", strong: false, onRestore)
                action("Kurulumu atla", id: "welcome-skip", strong: false) { go(.skipped) }
            }
        case .ready:
            action("Ana Sayfaya geç", id: "welcome-finish") { finish(draft) }
            action("İlk harcamanı ekle", id: "welcome-first-expense", strong: false) { finish(draft, add: true) }
        case .skipped:
            action("Ana Sayfaya geç", id: "guided-confirm-skip") { finish(.init(currency: initialCurrency)) }
            action("Geri", id: "welcome-back", strong: false) { go(.welcome) }
        default: action("Devam et", id: "welcome-continue") { forward(skip: false) }
        }
    }

    private func action(_ label: String, id: String, strong: Bool = true, _ perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(t(label)).font(KesedarTypography.body(.headline))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 11).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: strong ? 50 : 44)
                .foregroundStyle(strong ? (skin.dark ? Color.black : Color.white) : skin.accent)
                .background(strong ? skin.accent : skin.fill, in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(KesedarPress()).disabled(saving).accessibilityIdentifier(id)
    }

    private func go(_ next: Step) {
        focused = nil
        note = nil
        withAnimation(spring) { step = next }
    }

    private func forward(skip: Bool) {
        if !skip {
            if let issue = issue(for: step) { note = issue; return }
            skipped.remove(step)
        }
        if let next = Step(rawValue: step.rawValue + 1) { go(next) }
    }

    private func issue(for current: Step) -> String? {
        switch current {
        case .balance:
            if name.count > 60 || name.utf8.count > 240 || clean(name).rangeOfCharacter(from: .controlCharacters) != nil {
                return "En fazla 60 karakterlik, tek satırlı bir ad yaz."
            }
            if canSetOpening, !clean(cash).isEmpty, amount(cash, currency, zero: true) == nil {
                return "Başlangıç bakiyesini kontrol et."
            }
        case .budget:
            if !clean(budget).isEmpty, amount(budget, currency) == nil { return "Aylık bütçe tutarını kontrol et." }
        case .card:
            if wantsCard {
                let raw = clean(cardName)
                let filled = [raw, clean(limit), clean(cutoff), clean(due), clean(debt)].contains { !$0.isEmpty }
                if !filled && !stagedCards.isEmpty { return nil }
                let usedNames = existingCardNames + stagedCards.map(\.name)
                if !NativeCreditSettings.validCardName(raw) || usedNames.map(NativeCreditSettings.nameKey).contains(NativeCreditSettings.nameKey(raw)) {
                    return "Her kart için geçerli ve farklı bir ad gir."
                }
                if !clean(limit).isEmpty, amount(limit, NativeCurrency.primary) == nil { return "Kart limitlerini kontrol et." }
                if [cutoff, due].contains(where: { !clean($0).isEmpty && KesedarInput.day(clean($0)) == nil }) {
                    return "Kesim ve son ödeme günleri 1–31 arasında olmalı."
                }
                if debtMode == .amount, amount(debt, NativeCurrency.primary, zero: true) == nil { return "Geçerli bir başlangıç borcu gir." }
            }
        case .goal:
            if wantsGoal, clean(goalName).isEmpty || clean(goalName).count > 80 || clean(goalName).rangeOfCharacter(from: .controlCharacters) != nil ||
                amount(target, NativeCurrency.primary) == nil { return "Hedef adını ve tutarını kontrol et." }
        default: break
        }
        return nil
    }

    private func finish(_ payload: KesedarGuidedDraft, add: Bool = false) {
        // Skipped fields are never committed, even if they contain an incomplete draft.
        if step != .skipped, let invalid = [Step.balance, .budget, .card, .goal].first(where: {
            !skipped.contains($0) && issue(for: $0) != nil
        }) {
            go(invalid)
            note = issue(for: invalid)
            return
        }
        focused = nil
        saving = true
        defer { saving = false }
        do { try onFinish(payload, add) }
        catch { note = "Ayarlar kaydedilemedi. Tekrar dene." }
    }
}
