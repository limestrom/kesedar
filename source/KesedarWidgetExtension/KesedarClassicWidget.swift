import SwiftUI
import WidgetKit

private struct ClassicEntry: TimelineEntry {
    var date: Date
    var balance: KesedarWidgetBalance?
    var isPreview = false
    var language: String = L10n.system
}

private struct ClassicProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClassicEntry {
        ClassicEntry(date: Date(), balance: nil, isPreview: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (ClassicEntry) -> Void) {
        let now = Date.now
        let saved = KesedarWidgetStore.load()
        let language = saved?.language ?? L10n.system
        if context.isPreview {
            completion(ClassicEntry(date: now, balance: KesedarWidgetBalance(month: now, spent: 284_500,
                priorSpent: 389_500, comparableCurrentSpent: 284_500, leadCategory: L10n.text("Market", language: language), leadSpent: 126_700),
                isPreview: true, language: language))
        } else {
            let plan = KesedarWidgetTimelinePlan(saved: saved, now: now)
            completion(ClassicEntry(date: now, balance: plan.current, language: language))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClassicEntry>) -> Void) {
        let now = Date.now
        let saved = KesedarWidgetStore.load()
        let language = saved?.language ?? L10n.system
        let plan = KesedarWidgetTimelinePlan(saved: saved, now: now)
        let entries = [ClassicEntry(date: now, balance: plan.current, language: language)]
        completion(Timeline(entries: entries, policy: .after(plan.refreshAfter)))
    }
}

private struct ClassicWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: ClassicEntry
    private var locale: Locale { L10n.formattingLocale(for: entry.language) }
    private let subtitle = Color(red: 208/255.0, green: 211/255.0, blue: 237/255.0)
    private let blue = Color(red: 126/255.0, green: 162/255.0, blue: 249/255.0)
    private var compact: Bool { family == .systemSmall }

    private func money(_ cents: Int64) -> String {
        let presentation = entry.balance?.presentation ?? .init()
        if let unit = entry.balance?.foreignCurrency {
            if let styled = presentation.amount(cents, code: unit.code, scale: unit.scale, digits: unit.digits, locale: locale) {
                return styled
            }
            let value = Decimal(cents) / Decimal(unit.scale)
            return value.formatted(.number.precision(.fractionLength(unit.digits)).locale(locale)) + " " + unit.code
        }
        return KesedarNumberFont.money(cents, locale: locale, fractionDigits: entry.balance?.presentation == nil ? 0 : 2, presentation: presentation)
    }

    private var current: Int64? { entry.balance?.spent }
    private var comparison: (symbol: String, value: String, color: Color)? {
        guard let current = entry.balance?.comparableCurrentSpent, let prior = entry.balance?.priorSpent, prior > 0 else { return nil }
        let delta = Double(current - prior) / Double(prior)
        let number = abs(delta).formatted(.percent.precision(.fractionLength(1)).locale(locale))
        let down = Color(red: 143/255.0, green: 249/255.0, blue: 187/255.0)
        let up = Color(red: 255/255.0, green: 186/255.0, blue: 151/255.0)
        return (delta < 0 ? "↘" : delta > 0 ? "↗" : "→", number, delta < 0 ? down : delta > 0 ? up : subtitle)
    }

    private static var swatch: UIImage? {
        guard let url = Bundle.main.url(forResource: "KesedarClassicBackground", withExtension: "png") else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    @ViewBuilder private var referenceArtwork: some View {
        if let image = Self.swatch {
            let artwork = Image(uiImage: image).resizable()
            if #available(iOS 18.0, *) {
                artwork.widgetAccentedRenderingMode(.fullColor)
            } else {
                artwork
            }
        }
    }

    var body: some View {
        content.padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .containerBackground(for: .widget) {
            ZStack {
                sampledGradient
                if renderingMode == .fullColor {
                    referenceArtwork.accessibilityHidden(true)
                }
            }
        }
        .widgetURL(URL(string: "kesedar://home"))
        .environment(\.locale, L10n.locale(for: entry.language))
        .environment(\.layoutDirection, L10n.direction(for: entry.language))
    }

    // System fonts also resolve when WidgetKit renders this view outside the extension process.
    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Circle().fill(Color(red: 1, green: 119/255.0, blue: 38/255.0))
                    .frame(width: compact ? 7 : 8, height: compact ? 7 : 8).accessibilityHidden(true)
                Text("kesedar").font(.system(size: compact ? 12 : 15, weight: .semibold, design: .serif))
                if !compact {
                    Spacer(minLength: 3)
                    Text((entry.balance?.month ?? entry.date).formatted(.dateTime.month(.wide).year().locale(locale)).capitalized(with: locale))
                        .font(.caption).foregroundStyle(subtitle).lineLimit(1)
                }
            }.padding(.bottom, compact ? 8 : 6)

            Text(entry.balance.map { $0.activeUntil(at: entry.date) == nil ? $0.month.formatted(.dateTime.month(.wide).year().locale(locale)) : L10n.text("Bu ay harcama", language: entry.language) } ?? L10n.text("Bu ay harcama", language: entry.language))
                .font(.system(size: compact ? 9.5 : 12)).foregroundStyle(subtitle).lineLimit(1)
            Text(current.map(money) ?? entry.balance?.foreignCurrency.map { "•••• " + $0.code } ?? "₺••••")
                .font(.system(size: compact ? 23 : 29, weight: .semibold, design: .serif))
                .lineLimit(1).minimumScaleFactor(0.46)
                .privacySensitive()
                .accessibilityLabel(L10n.interpolate("Bu ayki harcama: {0}", [current.map(money) ?? L10n.text("gizli", language: entry.language)], language: entry.language))
                .padding(.bottom, compact ? 4 : 3)
            if let comparison {
                Text(L10n.interpolate("{0} geçen dönemin aynı günlerine göre", [comparison.symbol + " " + comparison.value], language: entry.language))
                    .font(.system(size: compact ? 8.5 : 11, weight: .bold))
                    .foregroundStyle(comparison.color).lineLimit(1).minimumScaleFactor(0.65)
                    .privacySensitive()
            } else if current != nil {
                Text(L10n.text("Geçen dönem karşılaştırması yok", language: entry.language))
                    .font(.system(size: compact ? 8 : 10)).foregroundStyle(subtitle)
                    .lineLimit(1).minimumScaleFactor(0.72)
            }

            Spacer(minLength: compact ? 2 : 5)
            if let category = entry.balance?.leadCategory, let spent = entry.balance?.leadSpent,
               let current, current > 0 {
                VStack(alignment: .leading, spacing: compact ? 4 : 5) {
                    HStack(spacing: 3) {
                        Text(category).font(.system(size: compact ? 9.5 : 12)).lineLimit(1)
                        Text(money(spent)).font(.system(size: compact ? 10 : 13, weight: .bold, design: .monospaced))
                            .lineLimit(1).minimumScaleFactor(0.62).layoutPriority(1)
                    }
                    GeometryReader { proxy in
                        let share = min(1, max(0, Double(spent) / Double(current)))
                        ZStack(alignment: .leading) {
                            Capsule().fill(blue.opacity(0.18))
                            Capsule().fill(blue).frame(width: proxy.size.width * share)
                        }
                    }.frame(height: compact ? 4 : 5).accessibilityHidden(true)
                }
                .privacySensitive()
            } else if current == 0 {
                Text(L10n.text("Bu ay kayıtlı harcama yok", language: entry.language))
                    .font(.caption2).foregroundStyle(subtitle).lineLimit(1).minimumScaleFactor(0.72)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(.white)
    }

    private var sampledGradient: some View {
            LinearGradient(stops: [
                .init(color: Color(.sRGB, red: 30/255.0, green: 28/255.0, blue: 75/255.0), location: 0),
                .init(color: Color(.sRGB, red: 35/255.0, green: 35/255.0, blue: 91/255.0), location: 0.25),
                .init(color: Color(.sRGB, red: 38/255.0, green: 43/255.0, blue: 109/255.0), location: 0.50),
                .init(color: Color(.sRGB, red: 42/255.0, green: 51/255.0, blue: 127/255.0), location: 0.75),
                .init(color: Color(.sRGB, red: 49/255.0, green: 56/255.0, blue: 141/255.0), location: 1)
            ], startPoint: .top, endPoint: .bottom)
    }
}

@main
struct KesedarClassicWidget: Widget {
    private var galleryLanguage: String { KesedarWidgetStore.load()?.language ?? L10n.system }
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: KesedarWidgetStore.kind, provider: ClassicProvider()) { entry in
            ClassicWidgetView(entry: entry)
        }
        .configurationDisplayName(L10n.text("Klasik Kesedar", language: galleryLanguage))
        .description(L10n.text("Bu ayki harcamanı, geçen aya göre değişimi ve en çok harcadığın kategoriyi gör.", language: galleryLanguage))
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
