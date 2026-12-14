import Foundation
import SwiftUI

struct NativeGoal: Codable, Identifiable {
    var id = UUID()
    var title: String
    var target: Int64
    var due: Date?
    var closed = false
    var amounts: [UUID: Int64] = [:]
    var saved: Int64 { amounts.values.reduce(0, +) }
}

enum GoalRuleError: LocalizedError {
    case invalid
    var errorDescription: String? {
        "Yatırım tutarı kasalara zaten ayrılmış. Önce ilgili ayırmaları azalt veya kaldır."
    }
}

enum GoalRules {
    static func validate(_ goals: [NativeGoal], entries: [Entry]) throws {
        let funds = Dictionary(entries.filter(\.isInvestment).map { ($0.id, $0.cents) },
                               uniquingKeysWith: { first, _ in first })
        var used: [UUID: Int64] = [:]
        var ids = Set<UUID>()
        for goal in goals {
            guard ids.insert(goal.id).inserted, goal.target > 0,
                  !goal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw GoalRuleError.invalid
            }
            for (id, value) in goal.amounts {
                let (next, overflow) = (used[id] ?? 0).addingReportingOverflow(value)
                guard value > 0, !overflow, let fund = funds[id], next <= fund else { throw GoalRuleError.invalid }
                used[id] = next
            }
        }
    }

    static func available(_ entry: Entry, in goals: [NativeGoal], excluding goal: UUID) -> Int64 {
        guard entry.isInvestment else { return 0 }
        let allocated = goals.lazy.filter { $0.id != goal }.reduce(Int64.zero) { total, other in
            total + (other.amounts[entry.id] ?? 0)
        }
        return max(0, entry.cents - allocated)
    }
}

private func goalMoney(_ value: Int64) -> String {
    KesedarNumberFont.money(value, locale: L10n.formattingLocale(for: L10n.currentSelection))
}

private func goalCents(_ value: String) -> Int64? { KesedarInput.cents(value, .nonnegative) }


struct GoalsScreen: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    let goals: [NativeGoal]
    let entries: [Entry]
    var hidden = false
    var save: ([NativeGoal]) throws -> Void
    var delete: (UUID) throws -> Void
    @State private var deleteCandidate: NativeGoal?
    @State private var deleteFailed = false
    @State private var editing: NativeGoal?
    @State private var allocation: NativeGoal?
    @State private var adding = false

    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }
    private func money(_ cents: Int64) -> String { hidden ? "••••" : goalMoney(cents) }

    var body: some View {
        MobileScrollTitlePage(title: "Birikim hedefleri", skin: skin) {
            GoalHeading(label: "BİRİKİM VE HEDEFLER", title: "Birikim hedefleri", symbol: "flag.fill",
                        detail: "Ayırdığın yatırımları ve hedeflerine ne kadar kaldığını takip et.", skin: skin)
        } content: {
            Button("Hedef oluştur", systemImage: "plus") { adding = true }
                .buttonStyle(MobileGlassButton(skin: skin, prominent: true))
                .accessibilityIdentifier("goal-create")
            if goals.isEmpty {
                KesedarDashboardSection(skin: skin) {
                    VStack(spacing: 5) {
                        savingsPiggy(fraction: 0)
                        Text("Henüz birikim hedefin yok.")
                            .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("goal-piggy-empty")
                }
            }
            ForEach(goals) { goal in
                goalRow(goal).contextMenu {
                    Button(L10n.text("Hedefi sil"), systemImage: "trash", role: .destructive) { deleteCandidate = goal }
                }.accessibilityAction(named: Text(L10n.text("Hedefi sil"))) { deleteCandidate = goal }
            }
        }
        .alert(L10n.text("Hedef silinsin mi?"), isPresented: Binding(get: { deleteCandidate != nil }, set: {
            if !$0 { deleteCandidate = nil }
        }), presenting: deleteCandidate) { goal in
            Button("İptal", role: .cancel) {}
            Button("Sil", role: .destructive) {
                do { try delete(goal.id) } catch { deleteFailed = true }
            }
        } message: { _ in
            Text(L10n.text("Yatırım işlemleri silinmez. Yalnızca hedef ve ayırmaları kaldırılır."))
        }
        .alert(L10n.text("Hedef silinemedi."), isPresented: $deleteFailed) { Button("Tamam", role: .cancel) {} }
        .sheet(isPresented: $adding) { GoalEditor(goal: nil, save: store) }
        .sheet(item: $editing) { GoalEditor(goal: $0, save: store) }
        .sheet(item: $allocation) { goal in
            GoalAllocationEditor(goal: goal, goals: goals, entries: entries.filter(\.isInvestment),
                                 hidden: hidden, save: store)
        }
    }

    private func goalRow(_ goal: NativeGoal) -> some View {
        KesedarDashboardSection(skin: skin) {
            ViewThatFits(in: .horizontal) {
                HStack { Text(goal.title).font(KesedarHeading.font()).fixedSize(); Spacer(); status(goal) }
                VStack(alignment: .leading, spacing: 5) { Text(goal.title).font(KesedarHeading.font()); status(goal) }
            }
            .accessibilityAddTraits(.isHeader)
            VStack(spacing: 5) {
                let proportion = hidden ? 0 : min(1, max(0, Double(goal.saved) / Double(max(1, goal.target))))
                savingsPiggy(fraction: proportion)
                savingsAmount(goal)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("goal-piggy-progress")
            if !hidden {
                ProgressView(value: Double(min(goal.saved, goal.target)), total: Double(max(1, goal.target)))
                    .tint(skin.accent).accessibilityLabel("Hedef ilerlemesi")
            }
            Text(L10n.interpolate("Hedef {0} · Kalan {1}", [money(goal.target), money(max(0, goal.target - goal.saved))]))
                .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
            if let due = goal.due {
                Label(due.formatted(.dateTime.day().month(.wide).year().locale(L10n.formattingLocale(for: L10n.currentSelection))),
                      systemImage: "calendar")
                    .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            }
            ForEach(entries.filter { goal.amounts[$0.id] != nil }) { entry in
                LabeledContent {
                    Text(money(goal.amounts[entry.id] ?? 0)).font(KesedarNumberFont.font(.caption))
                } label: { Text(entry.title).font(KesedarTypography.body(.caption)) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions(goal).fixedSize() }
                VStack(alignment: .leading, spacing: 8) { actions(goal) }
            }
        }.modifier(KesedarReferencePanel(skin: skin)).padding(.vertical, 5)
    }

    private func savingsAmount(_ goal: NativeGoal) -> some View {
        Text(L10n.interpolate("{0} ayrıldı", [money(goal.saved)]))
            .font(KesedarNumberFont.font(.title3, weight: .semibold))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func savingsPiggy(fraction: Double) -> some View {
        KesedarV2Piggy(fraction: fraction, skin: skin, reduceMotion: systemReducedMotion || localReducedMotion)
            .aspectRatio(5.0 / 4.0, contentMode: .fit)
            .frame(maxWidth: 216)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }

    private func status(_ goal: NativeGoal) -> some View {
        Text(goal.closed ? "Kapalı" : "Açık")
            .font(KesedarTypography.body(.caption, weight: .medium)).foregroundStyle(goal.closed ? skin.soft : skin.accent)
    }

    @ViewBuilder private func actions(_ goal: NativeGoal) -> some View {
        Button("Düzenle", systemImage: "pencil") { editing = goal }
            .buttonStyle(MobileGlassButton(skin: skin))
        if !goal.closed {
            Button("Yatırımdan ayır", systemImage: "arrow.down.to.line") { allocation = goal }
                .buttonStyle(MobileGlassButton(skin: skin))
        }
    }

    private func store(_ goal: NativeGoal) throws {
        var next = goals
        if let i = next.firstIndex(where: { $0.id == goal.id }) { next[i] = goal }
        else { next.append(goal) }
        try save(next)
    }
}

private struct GoalHeading: View {
    let label: String
    let title: String
    let symbol: String
    let detail: String
    var translatesDetail = true
    let skin: MobileSkin

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(L10n.text(label), systemImage: symbol).font(KesedarTypography.body(.caption2, weight: .semibold)).tracking(1.6)
                .foregroundStyle(skin.accent)
            Text(L10n.text(title)).font(KesedarHeading.font(.largeTitle)).foregroundStyle(skin.ink)
                .accessibilityAddTraits(.isHeader)
            Text(translatesDetail ? L10n.text(detail) : detail).font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 5)
    }
}

private struct GoalEditShell<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    let title: String
    let detail: String
    var translatesDetail = true
    let symbol: String
    let canSave: Bool
    let commit: () throws -> Bool
    @ViewBuilder let content: (MobileSkin) -> Content
    @State private var error: String?

    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    GoalHeading(label: "BİRİKİM HEDEFLERİ", title: title, symbol: symbol, detail: detail, translatesDetail: translatesDetail, skin: skin)
                    content(skin)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 16).padding(.vertical, 14)
            }
            .accessibilityIdentifier("goal-editor-scroll")
            .scrollDismissesKeyboard(.interactively)
            .foregroundStyle(skin.ink)
            .background(skin.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Kaydet") {
                        do { if try commit() { dismiss() } }
                        catch { self.error = (error as? GoalRuleError)?.localizedDescription ?? "Cihaz kaydı yazılamadı." }
                    }.disabled(!canSave)
                }
            }
            .alert("Hedef kaydedilemedi", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("Tamam", role: .cancel) { error = nil }
            } message: { Text(L10n.text(error ?? "")) }
        }
        .tint(skin.accent)
        .presentationDragIndicator(.visible)
    }
}

private struct GoalField: View {
    let label: String
    let hint: String
    let id: String
    let skin: MobileSkin
    let money: Bool
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(L10n.text(label)).font(KesedarTypography.body(.subheadline, weight: .medium)).foregroundStyle(skin.ink).accessibilityHidden(true)
            TextField(L10n.text(label), text: $text, prompt: Text(L10n.text(hint)).foregroundStyle(skin.soft))
                .font(money ? KesedarNumberFont.font(.body) : .body)
                .keyboardType(money ? .decimalPad : .default)
                .accessibilityLabel(L10n.text(label))
                .accessibilityIdentifier(id)
                .padding(.horizontal, 13).padding(.vertical, 11).frame(minHeight: 48)
                .background(skin.paper, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(skin.line).allowsHitTesting(false))
        }
    }
}

private struct GoalEditor: View {
    let original: NativeGoal?
    @State private var title: String
    @State private var amount: String
    @State private var hasDue: Bool
    @State private var due: Date
    @State private var closed: Bool
    let save: (NativeGoal) throws -> Void

    init(goal: NativeGoal?, save: @escaping (NativeGoal) throws -> Void) {
        original = goal
        self.save = save
        _title = State(initialValue: goal?.title ?? "")
        _amount = State(initialValue: goal.map { NSDecimalNumber(decimal: Decimal($0.target) / 100).stringValue } ?? "")
        _hasDue = State(initialValue: goal?.due != nil)
        _due = State(initialValue: goal?.due ?? .now)
        _closed = State(initialValue: goal?.closed ?? false)
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var target: Int64? { goalCents(amount).flatMap { $0 > 0 ? $0 : nil } }

    var body: some View {
        GoalEditShell(title: original == nil ? "Yeni birikim hedefi" : "Birikim hedefini düzenle",
                      detail: "Hedefine bir ad ve tutar ver. İstersen bir tarih de belirle.",
                      symbol: "flag.fill", canSave: target != nil && !name.isEmpty, commit: commit) { skin in
            KesedarDashboardSection(skin: skin) {
                GoalField(label: "Hedef adı", hint: "Örn. Tatil", id: "goal-name", skin: skin, money: false, text: $title)
                GoalField(label: "Hedef tutarı (TL)", hint: "0,00", id: "goal-target", skin: skin, money: true, text: $amount)
            }
            KesedarDashboardSection(skin: skin) {
                Toggle("Hedef tarihi ekle", isOn: $hasDue).frame(minHeight: 44).tint(skin.accent)
                if hasDue {
                    DatePicker("Hedef tarihi", selection: $due, displayedComponents: .date)
                        .accessibilityIdentifier("goal-due-date")
                }
                if original != nil {
                    Toggle("Hedefi kapat", isOn: $closed).frame(minHeight: 44).tint(skin.accent)
                }
            }
        }
    }

    private func commit() throws -> Bool {
        guard let target, !name.isEmpty else { return false }
        var goal = original ?? NativeGoal(title: name, target: target)
        goal.title = name; goal.target = target; goal.due = hasDue ? due : nil; goal.closed = closed
        try save(goal)
        return true
    }
}

struct GoalAllocationEditor: View {
    let goal: NativeGoal
    let goals: [NativeGoal]
    let entries: [Entry]
    var hidden = false
    var save: (NativeGoal) throws -> Void
    @State private var selected: UUID?
    @State private var value = ""

    private var entry: Entry? { entries.first { $0.id == selected } }
    private var candidate: Int64? {
        guard let entry, let amount = goalCents(value),
              amount <= GoalRules.available(entry, in: goals, excluding: goal.id) else { return nil }
        return amount
    }

    var body: some View {
        GoalEditShell(title: "Yatırımdan ayır", detail: goal.title, translatesDetail: false, symbol: "arrow.down.to.line",
                      canSave: candidate != nil, commit: commit) { skin in
            KesedarDashboardSection(skin: skin) {
                if entries.isEmpty {
                    Label("Önce Yeni Kayıt ekranından bir yatırım kaydı ekle.", systemImage: "info.circle")
                        .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                } else {
                    Text("Yatırım kaydı").font(KesedarTypography.body(.subheadline, weight: .medium))
                    Menu {
                        ForEach(entries) { investment in
                            Button {
                                selected = investment.id
                            } label: {
                                Label(investment.title + (hidden ? "" : " · " + goalMoney(investment.cents)),
                                      systemImage: selected == investment.id ? "checkmark" : "chart.line.uptrend.xyaxis")
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Text(entry?.title ?? L10n.text("Yatırım seç")).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                                .foregroundStyle(skin.accent).accessibilityHidden(true)
                        }
                        .padding(.horizontal, 13).padding(.vertical, 11).frame(minHeight: 48)
                        .foregroundStyle(skin.ink)
                        .background(skin.paper, in: RoundedRectangle(cornerRadius: 13))
                        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(skin.line).allowsHitTesting(false))
                    }
                    .accessibilityLabel("Yatırım kaydı")
                    .accessibilityValue(entry?.title ?? "Seçilmedi")
                    .accessibilityIdentifier("goal-investment-picker")
                    .onChange(of: selected) { _, id in
                        value = id.flatMap { goal.amounts[$0] }.map { NSDecimalNumber(decimal: Decimal($0) / 100).stringValue } ?? ""
                    }
                    if let entry {
                        GoalField(label: "Ayrılacak tutar (TL)", hint: "0,00", id: "goal-allocation-amount",
                                  skin: skin, money: true, text: $value)
                        if !hidden {
                            Text(L10n.interpolate("Ayrılabilir: {0}", [goalMoney(GoalRules.available(entry, in: goals, excluding: goal.id))]))
                                .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                        }
                        Text("Ayırmayı kaldırmak için 0 gir. Bu işlem yeni harcama oluşturmaz.")
                            .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                    }
                }
            }
        }
    }

    private func commit() throws -> Bool {
        guard let entry, let cents = candidate else { return false }
        var changed = goal
        changed.amounts[entry.id] = cents == 0 ? nil : cents
        try save(changed)
        return true
    }
}
