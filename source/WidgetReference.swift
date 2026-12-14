import SwiftUI

struct WidgetReference {
    let title: String
    let explanation: String
    let category: String
    let sizes: [OverviewSize]
    let defaultSize: OverviewSize
    let inverted: Bool
    static let categories = ["Tümü", "Finansal özet", "Kartlar ve hesaplar", "Birikim ve hedefler", "Taksitler", "Analizler", "Hızlı işlemler"]

    static let catalog: [OverviewWidget] = [
        .classicSpending, .spending, .net, .combined, .budget, .favoriteCard, .allCards,
        .singleGoal, .goals, .futureInstallments, .categories, .recent, .quickExpense, .quickPanel,
        .natural, .income, .investing, .balance, .savings, .dailyAverage, .allowance,
        .monthEnd, .creditDebt, .creditLimit, .due, .cutoff, .bankFavorite, .allBanks,
        .assets, .goalCalendar, .goalQuick, .goalHistory, .emergency, .thisMonthInstallments, .remainingInstallments,
        .activeInstallments, .almostDone, .bills, .favoriteCategory, .topCategories, .wasteRadar, .trend,
        .dailyCalendar, .monthlyComparison, .categoryBudget, .quickIncome, .quickInvestment, .quickInstallments, .shortcut,
        .shortcuts,
    ]

    static let compactSummaries: Set<OverviewWidget> = [.combined, .balance, .goals, .futureInstallments, .categories, .recent, .monthEnd, .cutoff, .assets, .goalHistory, .activeInstallments, .almostDone, .trend, .monthlyComparison, .bills, .topCategories]

    static let presets: [(name: String, cards: [(OverviewWidget, OverviewSize)])] = [
        ("Minimal", [(.spending, .small), (.net, .small), (.quickExpense, .small)]),
        ("Günlük kullanım", [(.combined, .medium), (.favoriteCard, .medium), (.recent, .medium), (.quickPanel, .medium)]),
        ("Kredi kartı odaklı", [(.allCards, .large), (.due, .small), (.thisMonthInstallments, .small), (.futureInstallments, .medium)]),
        ("Birikim odaklı", [(.investing, .small), (.goals, .large), (.savings, .small), (.emergency, .medium)]),
        ("Analitik", [(.trend, .large), (.categories, .medium), (.monthlyComparison, .medium), (.dailyCalendar, .large), (.monthEnd, .medium)]),
        ("Boş tuval", [])
    ]
}

extension OverviewWidget {
    var reference: WidgetReference {
        switch self {
        case .classicSpending: .init(title: "Klasik harcama özeti", explanation: "İlk Kesedar tasarımı: aylık harcama, önceki ay farkı ve en çok harcanan kategori.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: true)
        case .spending: .init(title: "Aylık harcama", explanation: "Seçili ayın toplam harcaması ve geçen aya göre değişim.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: true)
        case .net: .init(title: "Net kalan para", explanation: "Gelir − harcama − yatırım. Negatifte uyarı simgesi çıkar.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .combined: .init(title: "Birleşik finansal özet", explanation: "Gelir, harcama, yatırım ve net kalan tek yerde.", category: "Finansal özet", sizes: [.small, .medium, .large], defaultSize: .large, inverted: false)
        case .budget: .init(title: "Bütçe ilerlemesi", explanation: "Aylık harcama bütçesinin ne kadarı kullanıldı.", category: "Analizler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .favoriteCard: .init(title: "Favori kredi kartı", explanation: "Seçtiğin kartın limiti ve kullanım oranı.", category: "Kartlar ve hesaplar", sizes: [.small, .medium], defaultSize: .medium, inverted: false)
        case .sharedLimit: .init(title: "Kaldırılan widget", explanation: "", category: "Kartlar ve hesaplar", sizes: [.small, .medium], defaultSize: .medium, inverted: false)
        case .allCards: .init(title: "Tüm kredi kartlarım", explanation: "Kartların limit kullanımını karşılaştır.", category: "Kartlar ve hesaplar", sizes: [.medium, .large], defaultSize: .large, inverted: false)
        case .singleGoal: .init(title: "Tek birikim hedefi", explanation: "Seçtiğin hedef kasasının ilerlemesi.", category: "Birikim ve hedefler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .goals: .init(title: "Birikim hedeflerim", explanation: "Her birikim hedefi için ayrı ilerleme çubuğu.", category: "Birikim ve hedefler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .futureInstallments: .init(title: "Gelecek altı ayın taksitleri", explanation: "Önümüzdeki altı ayın aylık taksit yükü.", category: "Taksitler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .categories: .init(title: "Kategori dağılımı", explanation: "Harcamaların kategorilere göre dağılımı.", category: "Analizler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .recent: .init(title: "Son işlemler", explanation: "Gelir, harcama ve yatırım — türler ayrışır.", category: "Analizler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .quickExpense: .init(title: "Hızlı harcama ekle", explanation: "Tek dokunuşla harcama formunu açar.", category: "Hızlı işlemler", sizes: [.small, .medium], defaultSize: .small, inverted: true)
        case .quickPanel: .init(title: "Birleşik hızlı işlem paneli", explanation: "Harcama, gelir, yatırım ve taksit tek yerde.", category: "Hızlı işlemler", sizes: [.medium], defaultSize: .medium, inverted: false)
        case .natural: .init(title: "Doğal dille işlem ekleme", explanation: "Açıklama ve tutarı yaz, işlem önizlemesini gör.", category: "Hızlı işlemler", sizes: [.medium], defaultSize: .medium, inverted: false)
        case .income: .init(title: "Aylık gelir", explanation: "Toplam gelir, önceki aya göre değişim ve mini trend.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .investing: .init(title: "Aylık yatırım", explanation: "Yatırıma ayrılan para, önceki dönem ve hedef ilerlemesi.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .balance: .init(title: "Gelir ve gider dengesi", explanation: "Gelirin ne kadarı harcandı, yatırıldı, kaldı.", category: "Finansal özet", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .savings: .init(title: "Tasarruf oranı", explanation: "(Yatırım + net kalan) ÷ gelir.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .dailyAverage: .init(title: "Günlük harcama ortalaması", explanation: "Bugüne kadarki günlük ortalama ve karşılaştırma.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .allowance: .init(title: "Günlük harcama hakkı", explanation: "Aylık bütçe ve kalan günlerden günlük bütçe.", category: "Finansal özet", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .monthEnd: .init(title: "Ay sonu tahmini", explanation: "Mevcut eğilimden tahmini ay sonu harcaması.", category: "Finansal özet", sizes: [.small, .medium, .large, .wide], defaultSize: .medium, inverted: false)
        case .creditDebt: .init(title: "Kredi kartı borcu", explanation: "Seçilen kartın toplam ve dönem borcu.", category: "Kartlar ve hesaplar", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .creditLimit: .init(title: "Kart limit göstergesi", explanation: "Kullanılabilir limit, halka göstergeyle.", category: "Kartlar ve hesaplar", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .due: .init(title: "Yaklaşan kart ödemesi", explanation: "En yakın kart ödeme tarihleri.", category: "Kartlar ve hesaplar", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .cutoff: .init(title: "Hesap kesim takvimi", explanation: "Kesim ve son ödeme tarihleri.", category: "Kartlar ve hesaplar", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .bankFavorite: .init(title: "Favori banka hesabı", explanation: "Seçilen hesabın kayıtlı bakiyesi.", category: "Kartlar ve hesaplar", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .allBanks: .init(title: "Tüm banka hesaplarım", explanation: "Hesaplar ve kayıtlı bakiyeler.", category: "Kartlar ve hesaplar", sizes: [.medium, .large], defaultSize: .medium, inverted: false)
        case .assets: .init(title: "Banka bakiyeleri", explanation: "Hesaplar ve kayıtlı bakiyeler.", category: "Kartlar ve hesaplar", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .goalCalendar: .init(title: "Birikim hedefi takvimi", explanation: "Kalan süre ve gerekli aylık birikim.", category: "Birikim ve hedefler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .goalQuick: .init(title: "Hedefe hızlı para ekle", explanation: "Seçilen kasaya tek dokunuşla birikim ayır.", category: "Birikim ve hedefler", sizes: [.medium], defaultSize: .medium, inverted: false)
        case .goalHistory: .init(title: "Birikim geçmişi", explanation: "Kasalara aylık katkılar.", category: "Birikim ve hedefler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .emergency: .init(title: "Acil durum fonu", explanation: "Fon tutarı ve kaç aylık gideri karşıladığı.", category: "Birikim ve hedefler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .thisMonthInstallments: .init(title: "Bu ayki taksitler", explanation: "Ay içinde ödenecek taksit toplamı.", category: "Taksitler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .remainingInstallments: .init(title: "Toplam kalan taksit borcu", explanation: "Gelecek aylara yayılan yük.", category: "Taksitler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .activeInstallments: .init(title: "Aktif taksitli alışverişler", explanation: "Aylık tutar, tamamlanan ve kalan taksit.", category: "Taksitler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .almostDone: .init(title: "Yakında bitecek taksitler", explanation: "Bitişle azalacak aylık ödeme yükü.", category: "Taksitler", sizes: [.small, .medium], defaultSize: .medium, inverted: false)
        case .bills: .init(title: "Yaklaşan ödemeler", explanation: "Kart ödemeleri ve planlı ödemeler, tarih sırasıyla.", category: "Taksitler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .favoriteCategory: .init(title: "Favori kategori takibi", explanation: "Seçilen kategorinin harcaması ve karşılaştırma.", category: "Analizler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .topCategories: .init(title: "En çok harcanan kategoriler", explanation: "İlk üç veya beş kategori.", category: "Analizler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .wasteRadar: .init(title: "Fuzuli harcama radarı", explanation: "Azaltılabilir dediğin harcamalar; yargısız dil.", category: "Analizler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .trend: .init(title: "Harcama trendi", explanation: "Son 3 veya 6 ayın harcama değişimi.", category: "Analizler", sizes: [.small, .medium, .large, .wide], defaultSize: .medium, inverted: false)
        case .dailyCalendar: .init(title: "Günlük harcama takvimi", explanation: "Hangi günler daha çok harcandı.", category: "Analizler", sizes: [.medium, .large], defaultSize: .medium, inverted: false)
        case .monthlyComparison: .init(title: "Aylık karşılaştırma", explanation: "Bu ay ile geçen ayın gelir, harcama, yatırımı.", category: "Analizler", sizes: [.small, .medium, .large], defaultSize: .medium, inverted: false)
        case .categoryBudget: .init(title: "Kategori bütçesi", explanation: "Bir kategoriye ayrılan bütçenin kullanımı.", category: "Analizler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .quickIncome: .init(title: "Hızlı gelir ekle", explanation: "Gelir formunu açar.", category: "Hızlı işlemler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .quickInvestment: .init(title: "Hızlı yatırım ekle", explanation: "Yatırım formunu açar.", category: "Hızlı işlemler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .quickInstallments: .init(title: "Hızlı taksitli alışveriş ekle", explanation: "Taksit formunu doğrudan açar.", category: "Hızlı işlemler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .shortcut: .init(title: "Özel işlem kısayolu", explanation: "Adı, tutarı, kategorisi, kartı, ikonu ve rengi senin.", category: "Hızlı işlemler", sizes: [.small, .medium], defaultSize: .small, inverted: false)
        case .shortcuts: .init(title: "Özel işlem kısayolları paneli", explanation: "Birden fazla kısayol bir arada.", category: "Hızlı işlemler", sizes: [.medium], defaultSize: .medium, inverted: false)
        case .summary: .init(title: "Harcama özeti", explanation: "Önceki mobil ana ekranın harcama özeti.", category: "Finansal özet", sizes: [.medium, .large], defaultSize: .medium, inverted: true)
        case .accounts: .init(title: "Hesaplar", explanation: "Kartlara göre aylık harcamalar.", category: "Kartlar ve hesaplar", sizes: [.medium, .large], defaultSize: .medium, inverted: false)
        }
    }
}

struct WidgetPaint {
    let background: Color
    let ink: Color
    let accent: Color
    let pattern: Int
    var editorial: Editorial? = nil
    var secondary: Color { ink.opacity(0.89) }
    var muted: Color { ink.opacity(0.86) }

    // Stable ordering by widget identity gives each card its own tone while preserving its family.
    private struct Tone { let light: UInt32; let lightInk: UInt32; let lightAccent: UInt32
        let dark: UInt32; let darkInk: UInt32; let darkAccent: UInt32; let pattern: Int }

    private static let tones: [String: [Tone]] = [
        "Finansal özet": [
            .init(light:0xE4F0E5,lightInk:0x183222,lightAccent:0x356449,dark:0x182A20,darkInk:0xF0F6F0,darkAccent:0x9BC7A1,pattern:2),
            .init(light:0xDDEBE2,lightInk:0x18352A,lightAccent:0x39705A,dark:0x1A2D27,darkInk:0xEFF7F3,darkAccent:0x91C9B0,pattern:0),
            .init(light:0xEAF0DF,lightInk:0x2E3820,lightAccent:0x65713C,dark:0x292E1D,darkInk:0xF6F7EE,darkAccent:0xC6D58A,pattern:4),
            .init(light:0xDCEBEC,lightInk:0x1D3538,lightAccent:0x397176,dark:0x1A2E31,darkInk:0xEFF7F7,darkAccent:0x92C8C9,pattern:1)],
        "Kartlar ve hesaplar": [
            .init(light:0xE8EDFC,lightInk:0x202A45,lightAccent:0x435585,dark:0x1B2238,darkInk:0xF0F2FA,darkAccent:0xA9B9F0,pattern:1),
            .init(light:0xDDEAF5,lightInk:0x1D3445,lightAccent:0x3F6A8A,dark:0x182A38,darkInk:0xEFF6FB,darkAccent:0x8EC1DF,pattern:4),
            .init(light:0xE4EEEE,lightInk:0x20393A,lightAccent:0x3D7375,dark:0x1C3031,darkInk:0xEFF7F5,darkAccent:0x91C9C5,pattern:2),
            .init(light:0xE4E8F3,lightInk:0x262F49,lightAccent:0x58698F,dark:0x242B40,darkInk:0xF2F3FA,darkAccent:0xAEBDE0,pattern:0)],
        "Birikim ve hedefler": [
            .init(light:0xE4F0E5,lightInk:0x183222,lightAccent:0x356449,dark:0x182A20,darkInk:0xF0F6F0,darkAccent:0x9BC7A1,pattern:2),
            .init(light:0xDDEBE2,lightInk:0x18352A,lightAccent:0x39705A,dark:0x1A2D27,darkInk:0xEFF7F3,darkAccent:0x91C9B0,pattern:0),
            .init(light:0xEAF0DF,lightInk:0x2E3820,lightAccent:0x65713C,dark:0x292E1D,darkInk:0xF6F7EE,darkAccent:0xC6D58A,pattern:4),
            .init(light:0xDCEBEC,lightInk:0x1D3538,lightAccent:0x397176,dark:0x1A2E31,darkInk:0xEFF7F7,darkAccent:0x92C8C9,pattern:1)],
        "Taksitler": [
            .init(light:0xFFF1CC,lightInk:0x3B2D0D,lightAccent:0x805015,dark:0x2D2610,darkInk:0xF7ECC9,darkAccent:0xF2C14E,pattern:3),
            .init(light:0xF7E8C9,lightInk:0x3E3016,lightAccent:0x866024,dark:0x302817,darkInk:0xF8F0DC,darkAccent:0xE6C579,pattern:0),
            .init(light:0xF4E5D6,lightInk:0x432A1B,lightAccent:0x96552F,dark:0x33241B,darkInk:0xFAEFE6,darkAccent:0xE4A77E,pattern:2)],
        "Analizler": [
            .init(light:0xF1E7FA,lightInk:0x382448,lightAccent:0x66398C,dark:0x2B1A35,darkInk:0xF1E5F6,darkAccent:0xDDA2EE,pattern:4),
            .init(light:0xE9E8F7,lightInk:0x292747,lightAccent:0x55548A,dark:0x24233B,darkInk:0xF1F0FB,darkAccent:0xB4B0EA,pattern:1),
            .init(light:0xF3E5EE,lightInk:0x42283A,lightAccent:0x8C4D70,dark:0x33212D,darkInk:0xF8EDF3,darkAccent:0xD99AB9,pattern:0),
            .init(light:0xE8EDF4,lightInk:0x263444,lightAccent:0x4C6C8A,dark:0x202C38,darkInk:0xF1F5F8,darkAccent:0x9FC3DF,pattern:2)],
        "Hızlı işlemler": [
            .init(light:0xFFF0E5,lightInk:0x432718,lightAccent:0x8E4928,dark:0x35251C,darkInk:0xFAEFE7,darkAccent:0xE7A681,pattern:5),
            .init(light:0xE5F0E6,lightInk:0x183222,lightAccent:0x356449,dark:0x182A20,darkInk:0xF0F6F0,darkAccent:0x9BC7A1,pattern:2),
            .init(light:0xE6EDF6,lightInk:0x223349,lightAccent:0x456788,dark:0x1D2938,darkInk:0xF0F4FA,darkAccent:0x9BBBDD,pattern:1)]
    ]

    static func make(_ widget: OverviewWidget, dark: Bool, forWidget: Bool = true) -> Self {
        make(widget.reference, widget: widget, dark: dark, forWidget: forWidget)
    }

    static func make(_ reference: WidgetReference, widget: OverviewWidget? = nil, dark: Bool, forWidget: Bool = true) -> Self {
        let category = reference.category
        if widget == .classicSpending || reference.title == OverviewWidget.classicSpending.reference.title {
            return Self(background: color(0x25275E), ink: .white, accent: color(0x8BAEF7), pattern: 0)
        }
        let orderedFamily = OverviewWidget.allCases.filter { $0 != .classicSpending && $0.reference.category == category }
        let identityIndex = widget.flatMap { orderedFamily.firstIndex(of: $0) }
        let referenceIndex = orderedFamily.firstIndex { $0.reference.title == reference.title }
        if forWidget, let family = tones[category], !family.isEmpty,
           let index = identityIndex ?? referenceIndex {
            let tone = family[index % family.count]
            // Subtle deterministic luminance offsets keep every card surface distinct,
            // including families containing more widgets than the palette's anchor tones.
            let offset = (index * 13 % 23 - 11) * 2
            return Self(background: color(adjust(dark ? tone.dark : tone.light, by: offset)),
                        ink: color(dark ? tone.darkInk : tone.lightInk),
                        accent: color(dark ? tone.darkAccent : adjust(tone.lightAccent, by: -10)), pattern: tone.pattern)
        }
        let values: (UInt32, UInt32, UInt32, Int)
        switch category {
        case "Kartlar ve hesaplar": values = dark ? (0x1B1C3A,0xEEEAF8,0xFFB48A,1) : (0x23224A,0xF2EEFA,0xFFB48A,1)
        case "Birikim ve hedefler": values = dark ? (0x15291D,0xDFF0E4,0x6FD39A,2) : (0xD8E8D6,0x11271A,0x1B7A48,2)
        case "Taksitler": values = dark ? (0x2D2610,0xF7ECC9,0xF2C14E,3) : (0xF4E3A8,0x2A2005,0x9A5700,3)
        case "Analizler": values = dark ? (0x2B1A35,0xF1E5F6,0xDDA2EE,4) : (0xE9D7EF,0x28112F,0x7A2E8E,4)
        case "Hızlı işlemler": values = dark ? (0xA33A0B,0xFFF1E6,0xFFD0A6,5) : (0xB8390D,0xFFF7F0,0xFFE0C2,5)
        default: values = dark ? (0x2E1A10,0xF7E7DB,0xFF9D66,0) : (0xF6DFD0,0x2B150A,0xB3380A,0)
        }
        let background = color(values.0), foreground = color(values.1), accent = color(values.2)
        return Self(background: reference.inverted ? foreground : background,
                    ink: reference.inverted ? background : foreground,
                    accent: reference.inverted ? mix(values.0, values.2) : accent, pattern: values.3)
    }

    struct Editorial {
        let bottom: Color
        let ornament: Color
        let motif: Motif
    }

    enum Motif: Int {
        case rings, waves, steps, fan, orbit, stack, grid, ribbon, rays, dots, contour, weave
    }

    // These are presentation-only tokens. The card's data, controls and sizing are shared between themes.
    static func overview(_ widget: OverviewWidget, dark: Bool) -> Self {
        let base = make(widget, dark: dark)
        guard widget != .classicSpending else { return base }
        let style: (Int, Motif)
        switch widget {
        case .spending: style = (0, .ribbon)
        case .net: style = (1, .orbit)
        case .combined: style = (2, .contour)
        case .budget: style = (3, .stack)
        case .favoriteCard: style = (4, .stack)
        case .sharedLimit: style = (5, .rings)
        case .allCards: style = (6, .weave)
        case .singleGoal: style = (1, .waves)
        case .goals: style = (7, .contour)
        case .futureInstallments: style = (8, .steps)
        case .categories: style = (9, .fan)
        case .recent: style = (10, .ribbon)
        case .quickExpense: style = (0, .rays)
        case .quickPanel: style = (6, .grid)
        case .natural: style = (11, .dots)
        case .income: style = (7, .rays)
        case .investing: style = (6, .waves)
        case .balance: style = (5, .ribbon)
        case .savings: style = (1, .rings)
        case .dailyAverage: style = (12, .dots)
        case .allowance: style = (3, .weave)
        case .monthEnd: style = (11, .contour)
        case .creditDebt: style = (13, .rings)
        case .creditLimit: style = (4, .rings)
        case .due: style = (14, .grid)
        case .cutoff: style = (10, .grid)
        case .bankFavorite: style = (6, .stack)
        case .allBanks: style = (2, .stack)
        case .assets: style = (3, .orbit)
        case .goalCalendar: style = (7, .grid)
        case .goalQuick: style = (1, .rays)
        case .goalHistory: style = (5, .steps)
        case .emergency: style = (6, .contour)
        case .thisMonthInstallments: style = (8, .steps)
        case .remainingInstallments: style = (0, .waves)
        case .activeInstallments: style = (3, .steps)
        case .almostDone: style = (14, .ribbon)
        case .bills: style = (12, .grid)
        case .favoriteCategory: style = (13, .fan)
        case .topCategories: style = (9, .steps)
        case .wasteRadar: style = (13, .orbit)
        case .trend: style = (4, .contour)
        case .dailyCalendar: style = (11, .grid)
        case .monthlyComparison: style = (9, .weave)
        case .categoryBudget: style = (5, .fan)
        case .quickIncome: style = (7, .dots)
        case .quickInvestment: style = (2, .rays)
        case .quickInstallments: style = (14, .steps)
        case .shortcut: style = (10, .orbit)
        case .shortcuts: style = (12, .stack)
        case .summary: style = (0, .contour)
        case .accounts: style = (4, .weave)
        case .classicSpending: return base
        }

        // (paper, colored edge, ink, data accent, decorative accent)
        let palettes: [(UInt32, UInt32, UInt32, UInt32, UInt32)] = dark ? [
            (0x35201C,0x67382C,0xFFF3E9,0xFFC09A,0xEE8C65), // terracotta
            (0x142A22,0x244B39,0xF0FBF2,0xABDFAC,0x75C897), // dollar green
            (0x142830,0x224856,0xEEFAFC,0xADE0E4,0x69BDC7), // fjord
            (0x332B15,0x57431F,0xFFF7DC,0xFFDA80,0xE4BA5E), // bronze
            (0x142143,0x233D71,0xF3F7FF,0xABCAFF,0x789DFF), // cobalt
            (0x142A30,0x27524F,0xEFFCF8,0x9EE6D4,0x66CBBA), // jade
            (0x182B35,0x284D60,0xEDF9FF,0xA5DBFF,0x72BDF2), // ink blue
            (0x222D1B,0x384D2B,0xF6FBE8,0xD4ECAF,0xA0C770), // olive
            (0x3A2618,0x582B17,0xFFF2DF,0xFFB368,0xFF9760), // amber
            (0x251A37,0x46275D,0xF9F2FF,0xD3ADF4,0xBB81EC), // plum
            (0x282343,0x443C68,0xF7F3FF,0xD4C6FF,0xAD9EF9), // iris
            (0x192435,0x364861,0xF1F8FF,0xC6DAFF,0x8BAEF4), // slate
            (0x2A2533,0x4B3D5E,0xFBF4FF,0xE6C9FE,0xC9A7E8), // mauve
            (0x36212D,0x622F46,0xFFF2F8,0xFFB4D2,0xF28AB4), // raspberry
            (0x38281C,0x63452D,0xFFF4E4,0xFFD0A2,0xE8AD76), // copper
        ] : [
            (0xFFF0E9,0xF4B299,0x411F17,0x862D20,0xBF552E),
            (0xEAF6EC,0xA3D2B0,0x152D20,0x255638,0x428A5D),
            (0xE6F4F5,0xA5D8DB,0x143139,0x225661,0x338D9B),
            (0xFFF5DA,0xEBC879,0x32270E,0x6F4617,0x9D6B25),
            (0xE7EFFF,0xA5C4FF,0x13254C,0x234895,0x376FCD),
            (0xE5F6F1,0xA2DCC9,0x122F28,0x235747,0x378776),
            (0xE3F3FC,0xA7D5EB,0x153142,0x22546F,0x387FAE),
            (0xF2F6E5,0xBED6A0,0x263217,0x475B22,0x628741),
            (0xFFF3DE,0xF2BD80,0x382006,0x823909,0xB75F26),
            (0xF4EAFF,0xDAB9F6,0x2D123E,0x633591,0x8C56BA),
            (0xEFEBFF,0xC4B7F0,0x282043,0x513E8D,0x7860C1),
            (0xEAF1FF,0xB9CBE8,0x20314A,0x385578,0x577DAE),
            (0xFAEEF9,0xDBC1EA,0x35213D,0x613F76,0x9670AD),
            (0xFFEBF2,0xF1B3CF,0x441E32,0x823352,0xBB527D),
            (0xFFF2E5,0xEDC2A1,0x3C2415,0x743C1B,0xAA6943),
        ]
        let tone = palettes[style.0]
        let ordinal = OverviewWidget.allCases.firstIndex(of: widget) ?? 0
        let offset = (ordinal * 7 % 13) - 6
        return Self(background: color(adjust(tone.0, by: offset)), ink: color(tone.2),
                    accent: color(tone.3), pattern: base.pattern,
                    editorial: Editorial(bottom: color(adjust(tone.1, by: offset)),
                                         ornament: color(tone.4), motif: style.1))
    }

    @ViewBuilder var overviewSurface: some View {
        if let editorial {
            LinearGradient(stops: [.init(color: background, location: 0),
                                   .init(color: background, location: 0.13),
                                   .init(color: editorial.bottom, location: 1)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { editorialOrnament(editorial) }
        } else {
            background.overlay { ornament }
        }
    }

    private func editorialOrnament(_ style: Editorial) -> some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let scale = min(w, h)
            guard scale > 0 else { return }
            let center = CGPoint(x: w + scale * 0.055, y: h + scale * 0.06)
            let hue = style.ornament
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: w + x * scale, y: h + y * scale)
            }
            func ring(_ c: CGPoint, _ r: CGFloat, _ thickness: CGFloat, _ opacity: Double) {
                context.stroke(Path(ellipseIn: CGRect(x: c.x-r, y: c.y-r, width: 2*r, height: 2*r)),
                               with: .color(hue.opacity(opacity)), lineWidth: thickness)
            }
            func panel(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ opacity: Double) {
                let p = point(x,y)
                context.fill(Path(roundedRect: CGRect(x: p.x, y: p.y, width: scale*width, height: scale*height),
                                  cornerRadius: scale*0.025), with: .color(hue.opacity(opacity)))
            }
            switch style.motif {
            case .rings, .orbit:
                for i in 0..<3 { ring(center, scale * (0.24 + CGFloat(i)*0.14), scale * 0.035, 0.19 - Double(i)*0.03) }
                if style.motif == .orbit {
                    let p = point(-0.35, -0.29)
                    context.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: 9, height: 9)), with: .color(hue.opacity(0.30)))
                }
            case .waves, .ribbon, .contour:
                for i in 0..<3 {
                    let d = CGFloat(i)*0.095
                    var path = Path()
                    path.move(to: point(-0.81+d, 0.03))
                    path.addCurve(to: point(0.04, -0.53+d), control1: point(-0.44, -0.27+d), control2: point(-0.17, -0.05+d))
                    if style.motif == .contour {
                        context.stroke(path, with: .color(hue.opacity(0.27)), lineWidth: 1.5)
                    } else {
                        path.addLine(to: point(0.04, 0.04)); path.closeSubpath()
                        context.fill(path, with: .color(hue.opacity(style.motif == .waves ? 0.15 : 0.19)))
                    }
                }
            case .steps, .stack:
                for i in 0..<4 {
                    let d = CGFloat(i)
                    if style.motif == .steps {
                        panel(-0.46+d*0.101, -0.12-d*0.09, 0.08, 0.20+d*0.1, 0.14+Double(i)*0.025)
                    } else {
                        panel(-0.56+d*0.09, -0.16-d*0.105, 0.46, 0.12, 0.13+Double(i)*0.027)
                    }
                }
            case .fan, .rays:
                let r = scale * (style.motif == .fan ? 0.61 : 0.47)
                for i in 0..<4 {
                    let angle = Double(i) * 22 + 182
                    var path = Path()
                    path.move(to: center)
                    path.addArc(center: center, radius: r, startAngle: .degrees(angle),
                                endAngle: .degrees(angle + (style.motif == .fan ? 18 : 7)), clockwise: false)
                    path.closeSubpath()
                    context.fill(path, with: .color(hue.opacity(0.13 + Double(i)*0.032)))
                }
            case .grid, .dots, .weave:
                for row in 0..<5 {
                    for col in 0..<6 {
                        let x = -0.48 + CGFloat(col)*0.078, y = -0.38 + CGFloat(row)*0.077
                        let alpha = 0.10 + Double(row + col)*0.016
                        if style.motif == .dots {
                            let p = point(x,y)
                            context.fill(Path(ellipseIn: CGRect(x: p.x, y: p.y, width: 4, height: 4)), with: .color(hue.opacity(alpha)))
                        } else if style.motif == .grid || (row+col).isMultiple(of: 2) {
                            panel(x,y,style.motif == .grid ? 0.048 : 0.074,style.motif == .grid ? 0.048 : 0.026,alpha)
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    static func color(_ hex: UInt32) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }

    private static func adjust(_ hex: UInt32, by amount: Int) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            UInt32(max(0, min(255, Int((hex >> shift) & 255) + amount)))
        }
        return (channel(16) << 16) | (channel(8) << 8) | channel(0)
    }

    private static func mix(_ a: UInt32, _ b: UInt32) -> Color {
        func channel(_ shift: UInt32) -> Double { (Double((a >> shift) & 255) * 0.55 + Double((b >> shift) & 255) * 0.45) / 255 }
        return Color(red: channel(16), green: channel(8), blue: channel(0))
    }

    @ViewBuilder var ornament: some View {
        switch pattern {
        case 0:
            Circle().fill(accent.opacity(0.13)).frame(width: 130, height: 130).offset(x: 34, y: -34)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        case 1:
            Circle().strokeBorder(accent.opacity(0.14), lineWidth: 22).frame(width: 140, height: 140).offset(x: 20, y: 50)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        case 2:
            Ellipse().fill(accent.opacity(0.13)).frame(width: 170, height: 120).offset(x: -30, y: 60)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        case 3:
            Canvas { context, size in
                for start in stride(from: -70.0, through: 160.0, by: 14.0) {
                    var line = Path()
                    line.move(to: CGPoint(x: start, y: 0))
                    line.addLine(to: CGPoint(x: start - size.height, y: size.height))
                    context.stroke(line, with: .color(accent.opacity(0.16)), lineWidth: 6)
                }
            }.frame(width: 90, height: 90).clipped().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        case 4:
            RoundedRectangle(cornerRadius: 30).fill(accent.opacity(0.13)).frame(width: 110, height: 110)
                .rotationEffect(.degrees(18)).offset(x: 26, y: -26)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        default:
            Circle().fill(accent.opacity(0.13)).frame(width: 120, height: 120).offset(x: -30, y: -30)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}
