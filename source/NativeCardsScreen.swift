import Foundation
import SwiftUI

enum CardPeriodSummary {
    struct Totals {
        var spending: Int64 = 0
        var installments: Int64 = 0
        var carryForward: Int64 = 0
    }

    static let order = ["Shop&Fly", "Bonus", "Wings"]

    static func totals(_ entries: [Entry], month: Date, calendar: Calendar = .current, cards: [String] = order) -> [String: Totals] {
        var result = Dictionary(uniqueKeysWithValues: cards.map { ($0, Totals()) })
        guard let current = calendar.dateInterval(of: .month, for: month)?.start,
              let following = calendar.date(byAdding: .month, value: 1, to: current) else { return result }
        let thisMonth = InstallmentSchedule.rows(entries, in: current, calendar: calendar)
        for row in thisMonth where row.isExpense {
            guard let card = row.card, result[card] != nil else { continue }
            result[card]?.spending += row.cents
            if InstallmentSchedule.isPostingFromPlan(row) { result[card]?.installments += row.cents }
        }
        let olderPlans = entries.filter {
            $0.isExpense && InstallmentSchedule.originDate($0, calendar: calendar) < following && InstallmentSchedule.count($0) > 1
        }
        for row in InstallmentSchedule.rows(olderPlans, in: following, calendar: calendar) {
            guard let card = row.card, result[card] != nil else { continue }
            result[card]?.carryForward += row.cents
        }
        return result
    }
}

struct NativeCardsScreen: View {
    var entries: [Entry]
    var accountEntries: [Entry] = []
    var hidden = false
    var month: Date
    var credit: NativeCreditSettings
    var banks: [NativeBankAccount]
    var paper: Color
    var accent: Color
    var loaded: Bool
    var previous: () -> Void
    var next: () -> Void
    var renameCredit: ((NativeCreditSettings, [String: String]) throws -> NativeCreditSettings)? = nil
    var saveCredit: (NativeCreditSettings) throws -> Void
    var saveBanks: ([NativeBankAccount]) throws -> Void

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme

    private var monthLabel: String {
        month.formatted(.dateTime.month(.wide).year().locale(L10n.formattingLocale(for: L10n.currentSelection))).capitalized
    }

    var body: some View {
        let totals = CardPeriodSummary.totals(entries, month: month, cards: credit.trackedCardNames)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Kartlar").font(KesedarHeading.font(.title))
                    .accessibilityAddTraits(.isHeader)
                Text("Kartların, ortak limitlerin ve banka hesapların").font(KesedarTypography.body(.subheadline)).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { monthPicker; Spacer(minLength: 5); settings }
                VStack(alignment: .leading, spacing: 6) { monthPicker; settings }
            }
            LazyVGrid(columns: [GridItem(typeSize.isAccessibilitySize ? .flexible(minimum: 0) : .adaptive(minimum: 290), spacing: 12)],
                      alignment: .leading, spacing: 12) {
                ForEach(credit.trackedCardNames, id: \.self) { name in
                    card(name, totals: totals[name] ?? .init())
                }
                if banks.isEmpty { bank(nil) }
                ForEach(banks) { item in bank(item) }
            }
            panel {
                Text("Kart özeti").font(KesedarTypography.body(.headline)).accessibilityAddTraits(.isHeader)
                Text("Harcama ve taksitler seçili aya, limit kullanımı bugünkü kayıtlara göredir.")
                    .font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                ForEach(credit.trackedCardNames, id: \.self) { name in
                    let subtotal = totals[name] ?? .init()
                    let key = groupKey(name)
                    let terms = credit.cards[key]
                    VStack(alignment: .leading, spacing: 7) {
                        Divider()
                        Text(name).font(KesedarTypography.body(.subheadline, weight: .bold))
                        if key == name { row("Limit", terms?.limit.map(money) ?? "Tanımlanmadı") }
                        if key == name, let opening = terms?.openingDebt, let date = terms?.openingDebtDate {
                            row("Başlangıç borcu (TL)", money(opening))
                            row("Başlangıç borcu tarihi", date.formatted(.dateTime.day().month(.abbreviated).year()
                                .locale(L10n.formattingLocale(for: L10n.currentSelection))))
                        }
                        row("Bu ay harcama", money(subtotal.spending))
                        row("Bu ay taksit", money(subtotal.installments))
                        row("Gelecek aya devreden", money(subtotal.carryForward))
                        if key == name {
                            row("Kesim / son ödeme", [dayLabel(terms?.cutoffDay), dayLabel(terms?.dueDay)].joined(separator: " / "))
                        }
                    }
                }

            }
        }
    }

    private var monthPicker: some View {
        HStack(spacing: 0) {
            Button(action: previous) {
                Image(systemName: "chevron.left").frame(width: 38, height: 44)
            }.accessibilityLabel("Önceki ay").buttonStyle(KesedarPress(scale: 0.98))
            Text(monthLabel).font(KesedarTypography.body(.subheadline, weight: .bold)).padding(.horizontal, 2)
            Button(action: next) {
                Image(systemName: "chevron.right").frame(width: 38, height: 44)
            }.accessibilityLabel("Sonraki ay").buttonStyle(KesedarPress(scale: 0.98))
        }.padding(.horizontal, 3).background(paper, in: RoundedRectangle(cornerRadius: 13))
    }

    private var settings: some View {
        NavigationLink {
            NativeCreditSettingsScreen(settings: credit, referencedCards: Set(entries.compactMap(\.card)), rename: renameCredit, save: saveCredit)
        } label: {
            Label("Kart ayarları", systemImage: "slider.horizontal.3").fixedSize()
        }.buttonStyle(.bordered).disabled(!loaded).accessibilityIdentifier("cards-settings")
    }

    private func groupKey(_ card: String) -> String {
        credit.settingsKey(for: card)
    }

    private func card(_ name: String, totals: CardPeriodSummary.Totals) -> some View {
        let key = groupKey(name)
        let isShared = key != name
        let status = credit.status(for: name, entries: entries)
        let brand = CardBrand(rawValue: name)
        return panel {
            heading(name, bank: brand?.bankLabel ?? L10n.text("Kredi kartı"))
            if let brand { KesedarV2CardFace(brand: brand, appearance: credit.cards[name]?.appearance) }
            row("Bu ay harcama", money(totals.spending))
            if isShared {
                Text(L10n.text("Ortak limit")).font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
            } else if let status {
                row("Tanımlı limit", money(status.limit))
                if let available = status.available {
                    let usage = max(0, Double(status.limit - available) / Double(status.limit))
                    row("Limit kullanımı · tahmini", usage.formatted(.percent.precision(.fractionLength(0)).locale(L10n.formattingLocale(for: L10n.currentSelection))))
                    ProgressView(value: min(1, usage)).tint(usage >= 1 ? .red : usage >= 0.85 ? .orange : accent)
                    row(isShared ? "Ortak kalan limit · tahmini" : "Kalan limit · tahmini", money(available))
                    Text("Bugüne kadarki kayıtlardan tahmin; banka ekranında farklı olabilir.")
                        .font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                } else {
                    row("Limit kullanımı", "—")
                    row(isShared ? "Ortak kalan limit" : "Kalan limit", "Bilinmiyor")
                    Text(L10n.text("Kalan limiti hesaplamak için Kart ayarları’ndan başlangıç borcunu gir."))
                        .font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
                }
            } else {
                row("Tanımlı limit", "Tanımlanmadı")
                row("Kalan limit", "Bilinmiyor")
            }
        }.accessibilityIdentifier("cards-" + name)
    }

    private func bank(_ account: NativeBankAccount?) -> some View {
        panel {
            let currency = account?.currency ?? NativeCurrency.preferred
            heading(account?.name ?? L10n.text("Banka hesabı"), bank: L10n.text("Vadesiz hesap") + " · " + currency)
            artwork(currency == NativeCurrency.primary ? "card-tl" : "", fallback: "banknote")
            row("Bakiye", account?.balance(entries: accountEntries).map { NativeCurrency.display($0, currency, hidden: hidden) } ?? "Bilinmiyor")
            if account?.opening == nil {
                NavigationLink {
                    NativeBankSettings(accounts: banks, entries: accountEntries, hidden: hidden, save: saveBanks)
                } label: {
                    Text(L10n.text(account == nil ? "Banka hesabı ekle" : "Başlangıç bakiyesini gir"))
                }.buttonStyle(.bordered).disabled(!loaded)
            }
        }.accessibilityIdentifier("cards-tl")
    }

    private func artwork(_ name: String, fallback: String) -> some View {
        Group {
            if let image = KesedarArtwork.cardImages[name] {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity)
            } else {
                Image(systemName: fallback).font(.title).frame(maxWidth: .infinity)
            }
        }.frame(height: 145).frame(maxWidth: .infinity)
            .background(scheme == .dark ? Color.white.opacity(0.03) : Color.black.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
    }

    private func heading(_ title: String, bank: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(KesedarTypography.body(.headline)).accessibilityAddTraits(.isHeader)
            Text(L10n.text(bank)).font(KesedarTypography.body(.caption)).foregroundStyle(.secondary)
        }
    }

    private func row(_ text: String, _ value: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline) {
                Text(L10n.text(text)).font(KesedarTypography.body(.subheadline)).foregroundStyle(.secondary).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                Text(L10n.text(value)).font(KesedarNumberFont.isFinancial(value) ? KesedarNumberFont.font(weight: .semibold) : KesedarTypography.body(.subheadline, weight: .semibold))
                    .multilineTextAlignment(.trailing).fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(text)).font(KesedarTypography.body(.subheadline)).foregroundStyle(.secondary)
                Text(L10n.text(value)).font(KesedarNumberFont.isFinancial(value) ? KesedarNumberFont.font(weight: .semibold) : KesedarTypography.body(.subheadline, weight: .semibold))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(paper, in: RoundedRectangle(cornerRadius: 20))
    }

    private func dayLabel(_ day: Int?) -> String { day.map { L10n.text("Gün") + " " + String($0) } ?? "—" }

    private func money(_ cents: Int64) -> String {
        if hidden { return "₺••••" }
        return KesedarNumberFont.money(cents, locale: L10n.formattingLocale(for: L10n.currentSelection))
    }
}

/// Bundled product artwork shared by the cards screen and in-app widgets.
enum KesedarArtwork {
    private static func bundled(_ name: String, _ ext: String) -> UIImage? {
        Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Artwork")
            .flatMap { UIImage(contentsOfFile: $0.path) }
    }

    static let logo = bundled("icon-512", "png")
    static let cardImages: [String: UIImage] = {
        let names = CardBrand.allCases.map(\.asset) + ["card-tl"]
        return Dictionary(uniqueKeysWithValues: names.compactMap { name in
            bundled(name, "jpg").map { (name, $0) }
        })
    }()
}

struct KesedarCardThumbnail: View {
    let brand: CardBrand
    let width: CGFloat

    var body: some View {
        Group {
            if let artwork = KesedarArtwork.cardImages[brand.asset] {
                Image(uiImage: artwork).resizable().scaledToFit()
            } else {
                Image(systemName: "creditcard").font(.caption)
            }
        }
        .frame(width: width, height: width * 0.64)
        .clipShape(RoundedRectangle(cornerRadius: width * 0.092, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
