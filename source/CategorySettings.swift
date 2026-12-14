import SwiftUI

struct LedgerCategory: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var iconOverride: String? = nil

    static let icons: [(symbol: String, name: String)] = [
        ("tag.fill", "Diğer"), ("cart.fill", "Market"), ("fork.knife", "Yemek"),
        ("cup.and.saucer.fill", "Kahve"), ("tram.fill", "Ulaşım"), ("house.fill", "Ev"),
        ("bolt.fill", "Faturalar"), ("bag.fill", "Alışveriş"), ("cross.case.fill", "Sağlık"),
        ("film.fill", "Eğlence"), ("airplane", "Seyahat"), ("graduationcap.fill", "Eğitim"),
        ("pawprint.fill", "Evcil hayvan"), ("gift.fill", "Hediye"), ("figure.run", "Spor"),
        ("tshirt.fill", "Giyim"), ("laptopcomputer", "Teknoloji"), ("sparkles", "Kişisel bakım"),
        ("arrow.clockwise", "Abonelikler"), ("heart.fill", "Kalp"), ("banknote.fill", "Para"),
        ("book.fill", "Kitap"), ("star.fill", "Yıldız"), ("wrench.and.screwdriver.fill", "Tamir")
    ]

    static func cleanName(_ value: String) -> String {
        value.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    static func nameKey(_ value: String) -> String {
        let locale = Locale(identifier: "tr_TR")
        return cleanName(value).lowercased(with: locale).replacingOccurrences(of: "ı", with: "i")
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: locale)
    }

    static func restoredDefaults(preserving current: [Self]) -> [Self] {
        let defaults = ["Market", "Yemek", "Kahve", "Ulaşım", "Ev", "Faturalar",
                        "Alışveriş", "Sağlık", "Eğlence", "Seyahat", "Eğitim", "Diğer"]
        return defaults.map { name in
            let key = nameKey(name)
            return Self(id: current.first(where: { nameKey($0.name) == key })?.id ?? UUID(), name: name)
        }
    }

    var transactionSymbol: String {
        if let iconOverride, Self.icons.contains(where: { $0.symbol == iconOverride }) { return iconOverride }
        let locale = Locale(identifier: "tr_TR")
        let normalized = name.lowercased(with: locale)
            .folding(options: .diacriticInsensitive, locale: locale)
            .replacingOccurrences(of: "ı", with: "i")
        let words = Set(normalized.split(whereSeparator: { !$0.isLetter }).map(String.init))
        func matches(_ candidates: String...) -> Bool { candidates.contains(where: words.contains) }
        if matches("market", "bakkal", "gida", "supermarket", "groceries") { return "cart.fill" }
        if matches("restoran", "yemek", "lokanta", "restaurant") { return "fork.knife" }
        if matches("kafe", "kahve", "cafe", "coffee") { return "cup.and.saucer.fill" }
        if matches("eglence", "sinema", "tiyatro", "oyun", "entertainment") { return "film.fill" }
        if matches("ulasim", "taksi", "metro", "otobus", "benzin", "otopark", "transport") { return "tram.fill" }
        if matches("bakim", "kozmetik", "kuafor", "parfum", "beauty") { return "sparkles" }
        if matches("saglik", "eczane", "hastane", "doktor", "health") { return "cross.case.fill" }
        if matches("seyahat", "tatil", "ucus", "otel", "travel") { return "airplane" }
        if matches("fatura", "faturalar", "elektrik", "dogalgaz", "su") { return "bolt.fill" }
        if matches("abonelik", "abonelikler", "subscription") { return "arrow.clockwise" }
        if matches("ev", "kira", "konut", "aidat", "home") { return "house.fill" }
        if matches("egitim", "kitap", "kurs", "okul", "education") { return "graduationcap.fill" }
        if matches("spor", "fitness", "gym") { return "figure.run" }
        if matches("hediye", "gift") { return "gift.fill" }
        if matches("giyim", "kiyafet", "clothing") { return "tshirt.fill" }
        if matches("teknoloji", "elektronik", "technology") { return "laptopcomputer" }
        if matches("alisveris", "shopping") { return "bag.fill" }
        if matches("evcil", "pet", "veteriner") { return "pawprint.fill" }
        return "tag.fill"
    }
}

/// Outline geometry from the V2 reference, in its original 24 × 24 coordinate space.
struct KesedarV2CategoryIcon: View {
    let symbol: String
    var size: CGFloat = 22

    var body: some View {
        Group {
            if let icon = KesedarV2CategoryGlyph(rawValue: symbol) {
                icon.shape
                    .stroke(style: StrokeStyle(lineWidth: 1.7 * size / 24, lineCap: .round, lineJoin: .round))
                    .frame(width: size, height: size)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: size * 0.83, weight: .medium))
                    .frame(width: size, height: size)
            }
        }
        .accessibilityHidden(true)
    }
}

/// V2 Settings paths, drawn on the reference SVG's 24 × 24 viewBox.
private let kesedarV2CircleK: CGFloat = 0.5522847498307936

enum KesedarV2SettingsIcon: Shape {
    case shield, cloud, sliders, wallet, grid, piggy, bell, calendar, book, info
    case home, card, plus, spark, bank

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        let ox = rect.midX - 12 * unit, oy = rect.midY - 12 * unit
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * unit, y: oy + y * unit) }
        return Path { p in
            func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x, y)) }
            func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x, y)) }
            func stroke(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) { move(x, y); line(x2, y2) }
            func curve(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ x: CGFloat, _ y: CGFloat) {
                p.addCurve(to: pt(x, y), control1: pt(a, b), control2: pt(c, d))
            }
            let k = kesedarV2CircleK
            switch self {
            case .shield:
                move(12, 3); line(20, 6); line(20, 12)
                curve(20, 17, 16.5, 20, 12, 21); curve(7.5, 20, 4, 17, 4, 12)
                line(4, 6); p.closeSubpath()
            case .cloud:
                move(7, 18)
                curve(5.5709, 18.0893, 4.2028, 17.4095, 3.4109, 16.2165)
                curve(2.619, 15.0236, 2.5237, 13.4988, 3.1609, 12.2165)
                curve(3.7981, 10.9342, 5.0709, 10.0893, 6.5, 10)
                curve(5.7678, 7.5435, 6.677, 4.8931, 8.763, 3.4034)
                curve(10.849, 1.9137, 13.651, 1.9137, 15.737, 3.4034)
                curve(17.823, 4.8931, 18.7322, 7.5435, 18, 10)
                curve(19.4291, 10.0893, 20.7019, 10.9342, 21.3391, 12.2165)
                curve(21.9763, 13.4988, 21.881, 15.0236, 21.0891, 16.2165)
                curve(20.2972, 17.4095, 18.9291, 18.0893, 17.5, 18)
                p.closeSubpath()
            case .sliders:
                stroke(4, 8, 14, 8); stroke(18, 8, 20, 8); stroke(4, 16, 6, 16)
                stroke(10, 16, 20, 16); stroke(16, 6, 16, 10); stroke(8, 14, 8, 18)
            case .wallet:
                move(4, 7); line(18, 7); curve(18 + 2*k, 7, 20, 9 - 2*k, 20, 9)
                line(20, 17); curve(20, 17 + 2*k, 18 + 2*k, 19, 18, 19); line(5, 19)
                curve(5 - k, 19, 4, 18 + k, 4, 18); p.closeSubpath()
                move(4, 7); line(16, 4); line(16, 7); stroke(16, 13, 16.01, 13)
            case .grid:
                for (x, y): (CGFloat, CGFloat) in [(4, 4), (14, 4), (4, 14), (14, 14)] {
                    move(x, y); line(x + 6, y); line(x + 6, y + 6); line(x, y + 6); p.closeSubpath()
                }
            case .piggy:
                move(4, 12.5); curve(4, 9, 7, 6.5, 11, 6.5); line(13.5, 6.5)
                curve(14.5, 6.5, 15.5, 6.8, 16.3, 7.3); line(19, 6); line(19, 9.3)
                curve(19.7, 10.1, 20, 11, 20, 12); line(18.5, 13); line(18.5, 16); line(16.3, 16)
                line(15.7, 14.5); line(10.3, 14.5); line(10, 16); line(7.5, 16); line(7.5, 13.6)
                curve(5.6, 13.2, 4, 13, 4, 12.5); p.closeSubpath(); stroke(15.5, 10.5, 15.51, 10.5)
            case .bell:
                move(6, 16); line(6, 11)
                curve(6, 11 - 6*k, 12 - 6*k, 5, 12, 5); curve(12 + 6*k, 5, 18, 11 - 6*k, 18, 11)
                line(18, 16); line(19.5, 18); line(4.5, 18); p.closeSubpath(); stroke(10, 21, 14, 21)
            case .calendar:
                move(5, 6); line(19, 6); curve(19 + k, 6, 20, 7 - k, 20, 7)
                line(20, 19); curve(20, 19 + k, 19 + k, 20, 19, 20)
                line(5, 20); curve(5 - k, 20, 4, 19 + k, 4, 19)
                line(4, 7); curve(4, 7 - k, 5 - k, 6, 5, 6); p.closeSubpath()
                stroke(4, 10, 20, 10); stroke(8, 4, 8, 8); stroke(16, 4, 16, 8)
            case .book:
                move(5, 4); line(15, 4); curve(15 + 3*k, 4, 18, 7 - 3*k, 18, 7)
                line(18, 20); line(8, 20); curve(8 - 3*k, 20, 5, 17 + 3*k, 5, 17); p.closeSubpath()
                move(5, 17); curve(5, 17 - 3*k, 8 - 3*k, 14, 8, 14); line(18, 14)
            case .info:
                p.addEllipse(in: CGRect(origin: pt(3, 3), size: CGSize(width: 18 * unit, height: 18 * unit)))
                stroke(12, 11, 12, 16); stroke(12, 8, 12.01, 8)
            case .home:
                move(4, 11); line(12, 4); line(20, 11); line(20, 19); curve(20, 19 + k, 19 + k, 20, 19, 20)
                line(15, 20); line(15, 15); line(9, 15); line(9, 20); line(5, 20)
                curve(5 - k, 20, 4, 19 + k, 4, 19); p.closeSubpath()
            case .card:
                move(3, 7); curve(3, 7 - 2*k, 5 - 2*k, 5, 5, 5); line(19, 5)
                curve(19 + 2*k, 5, 21, 7 - 2*k, 21, 7); line(21, 17)
                curve(21, 17 + 2*k, 19 + 2*k, 19, 19, 19); line(5, 19)
                curve(5 - 2*k, 19, 3, 17 + 2*k, 3, 17); p.closeSubpath()
                stroke(3, 10, 21, 10); stroke(7, 15, 11, 15)
            case .bank:
                move(3, 10); line(12, 4); line(21, 10)
                for x: CGFloat in [5, 9.5, 14.5, 19] { stroke(x, 10, x, 18) }
                stroke(3, 20, 21, 20)
            case .plus: stroke(12, 5, 12, 19); stroke(5, 12, 19, 12)
            case .spark:
                move(12, 3); line(13.8, 8.2); line(19, 10); line(13.8, 11.8)
                line(12, 17); line(10.2, 11.8); line(5, 10); line(10.2, 8.2); p.closeSubpath()
            }
        }
    }
}

private enum KesedarV2CategoryGlyph: String {
    case cart = "cart.fill"
    case fork = "fork.knife"
    case bus = "tram.fill"
    case cup = "cup.and.saucer.fill"
    case bag = "bag.fill"
    case bolt = "bolt.fill"
    case film = "film.fill"

    var shape: Glyph { Glyph(kind: self) }

    struct Glyph: Shape {
        let kind: KesedarV2CategoryGlyph
        func path(in rect: CGRect) -> Path {
            let unit = min(rect.width, rect.height) / 24
            let ox = rect.midX - 12 * unit
            let oy = rect.midY - 12 * unit
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: ox + x * unit, y: oy + y * unit)
            }
            return Path { p in
                func move(_ x: CGFloat, _ y: CGFloat) { p.move(to: pt(x, y)) }
                func line(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: pt(x, y)) }
                func stroke(_ x: CGFloat, _ y: CGFloat, _ x2: CGFloat, _ y2: CGFloat) { move(x, y); line(x2, y2) }
                func curve(_ x: CGFloat, _ y: CGFloat, _ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) {
                    p.addCurve(to: pt(x, y), control1: pt(a, b), control2: pt(c, d))
                }
                let k: CGFloat = 0.5522847498307936
                switch kind {
                case .cart:
                    move(3, 5); line(5, 5); line(7, 15); line(17, 15); line(19, 8); line(6, 8)
                    stroke(9.5, 19, 9.51, 19); stroke(16.5, 19, 16.51, 19)
                case .fork:
                    stroke(7, 4, 7, 11)
                    move(5, 4); line(5, 8); curve(9, 8, 5, 8 + 8.0 / 3.0, 9, 8 + 8.0 / 3.0); line(9, 4)
                    stroke(7, 11, 7, 20)
                    move(17, 4); curve(14, 11, 15, 5.5, 14, 8); line(17, 11); line(17, 20)
                case .bus:
                    move(6, 5); line(18, 5)
                    curve(19, 6, 18 + k, 5, 19, 6 - k)
                    line(19, 15); curve(18, 16, 19, 15 + k, 18 + k, 16)
                    line(6, 16); curve(5, 15, 6 - k, 16, 5, 15 + k)
                    line(5, 6); curve(6, 5, 5, 6 - k, 6 - k, 5)
                    p.closeSubpath()
                    stroke(5, 11, 19, 11)
                    stroke(8, 19, 8, 20); stroke(16, 19, 16, 20)
                    stroke(8.5, 14, 8.51, 14); stroke(15.5, 14, 15.51, 14)
                case .cup:
                    move(5, 8); line(16, 8); line(16, 14)
                    curve(12, 18, 16, 14 + 4 * k, 12 + 4 * k, 18)
                    line(9, 18); curve(5, 14, 9 - 4 * k, 18, 5, 14 + 4 * k)
                    p.closeSubpath()
                    move(16, 9); line(18, 9); curve(20, 11, 18 + 2 * k, 9, 20, 11 - 2 * k)
                    curve(18, 13, 20, 11 + 2 * k, 18 + 2 * k, 13); line(16, 13)
                    stroke(8, 4, 8, 6); stroke(12, 4, 12, 6)
                case .bag:
                    move(6, 8); line(18, 8); line(19, 20); line(5, 20); p.closeSubpath()
                    move(9, 8); line(9, 7)
                    curve(12, 4, 9, 7 - 3 * k, 12 - 3 * k, 4)
                    curve(15, 7, 12 + 3 * k, 4, 15, 7 - 3 * k); line(15, 8)
                case .bolt:
                    move(13, 3); line(5, 14); line(11, 14); line(10, 21); line(18, 10); line(12, 10); p.closeSubpath()
                case .film:
                    move(5, 5); line(19, 5); line(19, 19); line(5, 19); p.closeSubpath()
                    stroke(9, 5, 9, 19); stroke(15, 5, 15, 19)
                    stroke(5, 9, 9, 9); stroke(15, 9, 19, 9)
                    stroke(5, 15, 9, 15); stroke(15, 15, 19, 15)
                }
            }
        }
    }
}

enum TransactionCategoryColors {
    // The two tones of each pair keep the same identity in both themes.
    private static let palette: [(light: UInt32, dark: UInt32)] = [
        (0x6652C7, 0xA99BFF), // V2 market · violet
        (0xE2823A, 0xF5A25F), // V2 restaurant · orange
        (0xA8693B, 0xD9A06E), // V2 coffee · brown
        (0x3D6BE0, 0x8BAEF7), // V2 entertainment · blue
        (0x2F9E8F, 0x5FD0C0), // V2 transport · teal
        (0x94345C, 0xF3A4D0), // Personal care · rose
        (0x9C2940, 0xFF9EA8), // Health · red
        (0x3D469E, 0xB9B7FF), // Travel · indigo
        (0xC99A1E, 0xF2D36B), // V2 bills · amber
        (0x3A596E, 0xA8C8DF), // Subscriptions · slate
        (0x59551C, 0xD3CF89), // Home · olive
        (0x136170, 0x8CD9E7), // Education · turquoise
        (0x326222, 0xA4D98B), // Sport · leaf green
        (0x963A35, 0xFFADA2), // Gifts · coral
        (0x823176, 0xF1AAE7), // Clothing · magenta
        (0x515883, 0xB7C3F2), // Technology · steel lilac
        (0xD1507A, 0xF083A6), // V2 shopping · rose
        (0x795619, 0xE9C58E), // Pets · ochre
        (0x5B4C72, 0xCDBDE1), (0x225E65, 0x97CAD0),
        (0x8E433D, 0xDFA09D), (0x58672B, 0xC2D190),
        (0x3F567C, 0xAFCFF6), (0x6F453A, 0xDEB2A4)
    ]
    private static let preferred: [String: Int] = [
        "cart.fill": 0, "fork.knife": 1, "cup.and.saucer.fill": 2, "film.fill": 3, "tram.fill": 4,
        "sparkles": 5, "cross.case.fill": 6, "airplane": 7, "bolt.fill": 8, "arrow.clockwise": 9,
        "house.fill": 10, "graduationcap.fill": 11, "figure.run": 12, "gift.fill": 13, "tshirt.fill": 14,
        "laptopcomputer": 15, "bag.fill": 16, "pawprint.fill": 17
    ]

    static func tones(for categories: [LedgerCategory], dark: Bool) -> [UUID: Color] {
        var slots: [UUID: Int] = [:]
        var used: Set<Int> = []
        let ordered = categories.sorted { $0.id.uuidString < $1.id.uuidString }
        for category in ordered {
            if let index = preferred[category.transactionSymbol], used.insert(index).inserted { slots[category.id] = index }
        }
        for category in ordered where slots[category.id] == nil {
            // Select a consistent slot for custom categories and avoid duplicates.
            let key = category.id.uuidString.utf8.reduce(UInt64(0)) { ($0 &* 31) &+ UInt64($1) }
            let start = Int(key % UInt64(palette.count))
            let index = (0..<palette.count).lazy.map { (start + $0) % palette.count }
                .first { !used.contains($0) } ?? used.count
            used.insert(index)
            slots[category.id] = index
        }
        return slots.mapValues { index in
            if index < palette.count {
                let pair = palette[index]
                return WidgetPaint.color(dark ? pair.dark : pair.light)
            }
            let hue = (Double(index) * 0.618_033_988).truncatingRemainder(dividingBy: 1)
            return Color(hue: hue, saturation: dark ? 0.38 : 0.70, brightness: dark ? 0.91 : 0.45)
        }
    }
}

struct CategorySettings: View {
    let categories: [LedgerCategory]
    let skin: MobileSkin
    var save: ([LedgerCategory]) throws -> Void
    var remove: (UUID) throws -> Void
    var reset: () throws -> Void

    private struct Edit: Identifiable {
        var id: UUID = UUID()
        var selected: UUID? = nil
        var name = ""
        var icon: String? = nil
    }
    @State private var editor: Edit?
    @State private var deleting: LedgerCategory?
    @State private var deferredDeletion: LedgerCategory?
    @State private var confirmReset = false
    @State private var failed = false

    var body: some View {
        MobileScrollTitlePage(title: "Kategoriler", skin: skin) {
            Text(L10n.text("Kategoriler")).font(KesedarHeading.font(.largeTitle))
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("native-category-settings-heading")
        } content: {
            Button {
                editor = Edit()
            } label: {
                KesedarV2ActionLabel(title: "Kategori ekle", skin: skin, primary: true, symbol: "plus")
            }.buttonStyle(KesedarPress()).accessibilityIdentifier("category-settings-add")
            let tones = TransactionCategoryColors.tones(for: categories, dark: skin.dark)
            if !categories.isEmpty {
                LazyVStack(spacing: 0) {
                    ForEach(categories) { category in
                        if category.id != categories.first?.id { Divider().padding(.leading, 56) }
                        categoryRow(category, tone: tones[category.id] ?? skin.accent)
                    }
                }.modifier(KesedarReferencePanel(skin: skin, padding: 8))
            }
            Button {
                confirmReset = true
            } label: {
                KesedarV2ActionLabel(title: "Varsayılan kategorileri geri yükle", skin: skin, symbol: "arrow.counterclockwise")
            }.buttonStyle(KesedarPress()).accessibilityIdentifier("category-settings-reset")
        }
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $editor, onDismiss: {
            if let deferredDeletion { deleting = deferredDeletion; self.deferredDeletion = nil }
        }) { draft in
            EditCategorySheet(skin: skin, initialName: draft.name, initialIcon: draft.icon,
                              existing: categories, editing: draft.selected) { name, icon in
                var rows = categories
                if let id = draft.selected, let index = rows.firstIndex(where: { $0.id == id }) {
                    rows[index].name = name
                    rows[index].iconOverride = icon
                } else {
                    rows.append(LedgerCategory(name: name, iconOverride: icon))
                }
                try save(rows)
                editor = nil
            } onDelete: {
                guard let id = draft.selected, let category = categories.first(where: { $0.id == id }) else { return }
                deferredDeletion = category
                editor = nil
            }
        }
        .alert(L10n.text("Kategoriyi sil"), isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { category in
            Button("İptal", role: .cancel) {}
            Button("Sil", role: .destructive) { perform { try remove(category.id) } }
        } message: { category in
            Text(category.name + "\n" + L10n.text("İşlemler silinmez. Bu kategoriye bağlı işlemler kategorisiz kalır."))
        }
        .alert(L10n.text("Varsayılan kategorileri geri yükle"), isPresented: $confirmReset) {
            Button("İptal", role: .cancel) {}
            Button("Geri yükle", role: .destructive) { perform(reset) }
        } message: {
            Text(L10n.text("Özel kategoriler kaldırılır ve varsayılan simgeler geri gelir. İşlemlerin silinmez."))
        }
        .alert(L10n.text("Kategori kaydedilemedi"), isPresented: $failed) {
            Button("Tamam", role: .cancel) {}
        }
    }

    private func categoryRow(_ category: LedgerCategory, tone: Color) -> some View {
        Button {
            editor = Edit(selected: category.id, name: category.name, icon: category.iconOverride)
        } label: {
            HStack(spacing: 12) {
                KesedarV2CategoryIcon(symbol: category.transactionSymbol, size: 21)
                    .foregroundStyle(tone).frame(width: 39, height: 39)
                    .background(tone.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
                Text(verbatim: category.name).font(KesedarTypography.body(.body, weight: .semibold))
                    .foregroundStyle(skin.ink).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                    .foregroundStyle(skin.soft).accessibilityHidden(true)
            }.padding(.horizontal, 8).padding(.vertical, 7).contentShape(Rectangle())
        }.buttonStyle(KesedarPress(scale: 0.985))
            .accessibilityLabel(category.name)
            .accessibilityIdentifier("category-settings-row-" + category.id.uuidString)
            .contextMenu {
                Button("Kategoriyi sil", systemImage: "trash", role: .destructive) { deleting = category }
            }
            .accessibilityAction(named: Text("Kategoriyi sil")) { deleting = category }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { failed = true }
    }
}

private struct EditCategorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    let skin: MobileSkin
    let existing: [LedgerCategory]
    let editing: UUID?
    var save: (String, String?) throws -> Void
    var onDelete: () -> Void
    @State private var name: String
    @State private var icon: String?
    @State private var failed = false

    init(skin: MobileSkin, initialName: String, initialIcon: String?, existing: [LedgerCategory],
         editing: UUID?, save: @escaping (String, String?) throws -> Void, onDelete: @escaping () -> Void) {
        self.skin = skin; self.existing = existing; self.editing = editing; self.save = save; self.onDelete = onDelete
        _name = State(initialValue: initialName); _icon = State(initialValue: initialIcon)
    }

    private var cleaned: String { LedgerCategory.cleanName(name) }
    private var duplicate: Bool {
        existing.contains { $0.id != editing && LedgerCategory.nameKey($0.name) == LedgerCategory.nameKey(cleaned) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Kategori adı").font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                        TextField(L10n.text("Kategori adı"), text: $name)
                            .textInputAutocapitalization(.sentences)
                            .accessibilityIdentifier("category-settings-name")
                        if duplicate {
                            Text(L10n.text("Bu kategori adı zaten var.")).font(.footnote).foregroundStyle(.red)
                        }
                    }.modifier(KesedarReferencePanel(skin: skin, padding: 14))
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Kategori simgesi").font(KesedarTypography.body(.headline)).accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 65 : 51), spacing: 8)], spacing: 8) {
                            iconButton(nil, "Otomatik")
                            ForEach(LedgerCategory.icons, id: \.symbol) { option in
                                iconButton(option.symbol, option.name)
                            }
                        }
                    }.modifier(KesedarReferencePanel(skin: skin, padding: 14))
                    if editing != nil {
                        Button("Kategoriyi sil", systemImage: "trash", role: .destructive, action: onDelete)
                            .font(KesedarTypography.body(.subheadline, weight: .semibold))
                            .tint(.red).accessibilityIdentifier("category-settings-delete")
                    }
                }.padding(16)
            }.scrollDismissesKeyboard(.interactively).background(skin.canvas.ignoresSafeArea())
                .navigationTitle(editing == nil ? "Kategori ekle" : "Kategoriyi düzenle").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("İptal") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Kaydet") {
                            do { try save(cleaned, icon) } catch { failed = true }
                        }.disabled(cleaned.isEmpty || cleaned.utf8.count > 512 || duplicate)
                            .accessibilityIdentifier("category-settings-save")
                    }
                }.alert(L10n.text("Kategori kaydedilemedi"), isPresented: $failed) {
                    Button("Tamam", role: .cancel) {}
                }
        }
    }

    private func iconButton(_ value: String?, _ title: String) -> some View {
        let selected = icon == value
        return Button { icon = value } label: {
            KesedarV2CategoryIcon(symbol: value ?? "sparkles", size: 23)
                .foregroundStyle(selected ? skin.accent : skin.ink)
                .frame(maxWidth: .infinity, minHeight: 49)
                .background(selected ? skin.accent.opacity(0.16) : skin.soft.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(KesedarPress())
            .accessibilityLabel(L10n.text(title))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("category-settings-icon-" + (value ?? "automatic"))
    }
}


extension NativeSnapshot {
    mutating func detachShortcutCategories(excluding retained: Set<UUID>) {
        shortcuts = shortcuts?.map { item in
            guard let category = item.homeExpense?.categoryID, !retained.contains(category) else { return item }
            var updated = item
            updated.homeExpense?.categoryID = nil
            return updated
        }
    }

    func restoringDefaultCategories() -> Self {
        var next = self
        let defaults = LedgerCategory.restoredDefaults(preserving: categories)
        let retained = Set(defaults.map(\.id))
        next.categories = defaults
        for i in next.entries.indices {
            if let category = next.entries[i].categoryID, !retained.contains(category) { next.entries[i].categoryID = nil }
        }
        next.categoryRules = next.categoryRules?.filter { retained.contains($0.category) }
        for category in categories where !retained.contains(category.id) {
            next.overviewOptions?.remapCategory(category.id, to: nil)
        }
        next.detachShortcutCategories(excluding: retained)
        return next
    }
}

/// Presentation for the dedicated analysis screen, separate from category settings.
struct KesedarCategoryAnalysis: View {
    let rows: [Entry]
    let priorRows: [Entry]
    let categories: [LedgerCategory]
    let options: OverviewOptions
    let month: Date
    let hidden: Bool
    let skin: MobileSkin
    let onBack: () -> Void
    let onMoveMonth: (Int) -> Void
    let onCurrentMonth: () -> Void
    let onEdit: () -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private struct Line: Identifiable {
        let id: UUID?
        let name: String
        let symbol: String
        let tint: Color
        let amount: Int64
    }

    private var locale: Locale { L10n.formattingLocale(for: L10n.currentSelection) }
    private var panelFill: Color { skin.dark ? WidgetPaint.color(0x111518) : skin.paper }

    var body: some View {
        let totals = spendingByCategory(rows)
        let total = totals.values.reduce(0, +)
        let lines = categoryLines(totals)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Button(action: onBack) {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(skin.fill, in: Circle())
                            .overlay { Circle().strokeBorder(skin.line).allowsHitTesting(false) }
                    }
                    .buttonStyle(KesedarPress())
                    .accessibilityLabel(L10n.text("Geri"))
                    .accessibilityIdentifier("native-categories-back")
                    Text(L10n.text("Kategoriler"))
                        .font(KesedarHeading.font(.title))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        monthControl.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 0)
                        editControl.fixedSize(horizontal: true, vertical: false)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        monthControl
                        editControl
                    }
                }
                distribution(lines, total: total)
                insights(totals)
            }
            .frame(maxWidth: 550)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(skin.canvas.ignoresSafeArea())
        .foregroundStyle(skin.ink)
        .accessibilityAction(.escape, onBack)
    }

    private var monthControl: some View {
        let name = month.formatted(.dateTime.month(.wide).year().locale(locale)).capitalized(with: locale)
        return HStack(spacing: 0) {
            monthArrow(-1, title: "Önceki ay", symbol: "chevron.backward", id: "previous")
            Menu {
                Button(L10n.text("Önceki ay")) { onMoveMonth(-1) }
                Button(L10n.text("Bu ay"), action: onCurrentMonth)
                Button(L10n.text("Sonraki ay")) { onMoveMonth(1) }
            } label: {
                Text(name).font(KesedarTypography.body(.subheadline, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .foregroundStyle(skin.ink)
            }
            .accessibilityIdentifier("native-categories-month")
            monthArrow(1, title: "Sonraki ay", symbol: "chevron.forward", id: "next")
        }
        .background(skin.fill, in: Capsule())
        .overlay { Capsule().strokeBorder(skin.line).allowsHitTesting(false) }
    }

    private func monthArrow(_ offset: Int, title: String, symbol: String, id: String) -> some View {
        Button { onMoveMonth(offset) } label: {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(KesedarPress())
        .accessibilityLabel(L10n.text(title))
        .accessibilityIdentifier("native-categories-" + id)
    }

    private var editControl: some View {
        Button(action: onEdit) {
            Text(L10n.text("Kategorileri düzenle"))
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
                .foregroundStyle(skin.accent)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(skin.fill, in: Capsule())
                .overlay { Capsule().strokeBorder(skin.line).allowsHitTesting(false) }
        }
        .buttonStyle(KesedarPress())
        .accessibilityIdentifier("native-categories-edit")
    }

    private func spendingByCategory(_ items: [Entry]) -> [UUID?: Int64] {
        items.lazy.filter(\.isExpense).reduce(into: [:]) { $0[$1.categoryID, default: 0] += $1.cents }
    }

    private func categoryLines(_ totals: [UUID?: Int64]) -> [Line] {
        let labels = Dictionary(categories.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let tones = TransactionCategoryColors.tones(for: categories, dark: skin.dark)
        return totals.map { id, amount in
            let category = id.flatMap { labels[$0] }
            return Line(id: id, name: category?.name ?? L10n.text("Kategorisiz"),
                        symbol: category?.transactionSymbol ?? "tag.fill",
                        tint: id.flatMap { tones[$0] } ?? skin.soft, amount: amount)
        }.sorted { a, b in
            if !hidden, a.amount != b.amount { return a.amount > b.amount }
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame { return order == .orderedAscending }
            return (a.id?.uuidString ?? "") < (b.id?.uuidString ?? "")
        }
    }

    private func distribution(_ lines: [Line], total: Int64) -> some View {
        let visibleLines = hidden ? [] : lines
        let segments = KesedarDonutSweep.segments(visibleLines.map(\.amount))
        let numbered = Set(segments.filter { $0.index < 8 && $0.end - $0.start >= 0.30 }.map(\.index))
        return panel {
            VStack(spacing: 12) {
                ZStack {
                    ring(visibleLines, segments: segments, numbered: numbered)
                        .aspectRatio(1, contentMode: .fit)
                        .frame(maxWidth: 232)
                    if !typeSize.isAccessibilitySize { ringLabel(total) }
                }
                .frame(maxWidth: .infinity)
                if typeSize.isAccessibilitySize { ringLabel(total) }
            }
            .padding(.vertical, 7)
            if lines.isEmpty {
                Text(L10n.text("Bu ay için harcama kaydı yok."))
                    .font(KesedarTypography.body(.body)).foregroundStyle(skin.soft)
                    .accessibilityIdentifier("native-categories-empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        categoryRow(line, total: total, marker: numbered.contains(index) ? index + 1 : nil)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.text("Kategori dağılımı"))
        .accessibilityIdentifier("native-categories-distribution")
    }

    private func ring(_ lines: [Line], segments: [KesedarDonutSweep.Segment], numbered: Set<Int>) -> some View {
        Canvas { context, size in
            let diameter = min(size.width, size.height)
            let width: CGFloat = 13
            let radius = max(1, (diameter - width) / 2 - 4)
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let circle = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
            if segments.isEmpty {
                context.stroke(Path(ellipseIn: circle), with: .color(skin.line), lineWidth: width)
            } else {
                for segment in segments {
                    let span = segment.end - segment.start
                    let gap = segments.count > 1 ? min(2.25 / Double(radius), span * 0.23) : 0
                    let start = segment.start - .pi / 2 + gap
                    let end = segment.end - .pi / 2 - gap
                    let path = segments.count == 1 ? Path(ellipseIn: circle) : Path { arc in
                        arc.addArc(center: center, radius: radius, startAngle: .radians(start),
                                   endAngle: .radians(end), clockwise: false)
                    }
                    context.stroke(path, with: .color(lines[segment.index].tint), lineWidth: width)
                }
                // Matching numbers identify wide slices even without color. Tiny slices
                // stay legible as arcs; the full amounts remain in the category list.
                for segment in segments where numbered.contains(segment.index) {
                    let middle = (segment.start + segment.end) / 2 - .pi / 2
                    let point = CGPoint(x: center.x + cos(middle) * radius, y: center.y + sin(middle) * radius)
                    let badge = CGRect(x: point.x - 9, y: point.y - 9, width: 18, height: 18)
                    context.fill(Path(ellipseIn: badge), with: .color(skin.ink))
                    context.stroke(Path(ellipseIn: badge), with: .color(skin.paper), lineWidth: 1)
                    context.draw(Text(verbatim: (segment.index + 1).formatted(.number.locale(locale)))
                        .font(.system(size: 11, weight: .bold)).foregroundStyle(skin.paper), at: point)
                }
            }
        }.accessibilityHidden(true)
    }

    private func ringLabel(_ total: Int64) -> some View {
        VStack(spacing: 4) {
            Text(L10n.text("Toplam harcama")).font(KesedarTypography.body(.subheadline, weight: .medium))
                .foregroundStyle(skin.soft)
            Text(formatted(total))
                .font(NativeTypeface.font(5, size: 24, relativeTo: .title2,
                                          fallback: .system(.title2, design: .serif).weight(.semibold)))
                .monospacedDigit()
                .lineLimit(1)
                .allowsTightening(true)
                .minimumScaleFactor(0.55)
                .multilineTextAlignment(.center)
                .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 172)
                .accessibilityLabel(hidden ? L10n.text("Tutarlar gizli.") : formatted(total))
                .accessibilityIdentifier("native-categories-total")
        }
    }

    private func categoryRow(_ line: Line, total: Int64, marker: Int?) -> some View {
        let share = Double(line.amount) / Double(max(total, 1))
        return HStack(spacing: 12) {
            if let marker {
                Text(marker.formatted(.number.locale(locale)))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(skin.paper)
                    .frame(width: 22, height: 22)
                    .background(skin.ink, in: Circle())
                    .accessibilityHidden(true)
            }
            KesedarV2CategoryIcon(symbol: line.symbol, size: 20)
                .foregroundStyle(line.tint)
                .frame(width: 40, height: 40)
                .background(line.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 13))
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
            layout {
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.name).font(KesedarTypography.body(.body, weight: .semibold))
                    if !hidden {
                        Text(share.formatted(.percent.precision(.fractionLength(0)).locale(locale)))
                            .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !hidden { amountText(line.amount) }
            }
        }
        .frame(minHeight: 60)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-categories-row")
    }

    private func insights(_ totals: [UUID?: Int64]) -> some View {
        panel {
            let favorite = categories.first { $0.id == options.favoriteCategory }
            valuePair(L10n.text("Favori kategori"), detail: favorite?.name ?? L10n.text("Bir favori kategori seç."),
                      tint: skin.soft)
            if let favorite, !hidden {
                amountText(totals[favorite.id] ?? 0).frame(maxWidth: .infinity, alignment: .trailing)
            }
            budgetInfo(totals)
            radarInfo(totals)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-categories-insights")
    }

    @ViewBuilder private func budgetInfo(_ totals: [UUID?: Int64]) -> some View {
        let code = NativeCurrency.primary
        if let category = categories.first(where: { $0.id == options.budgetCategory(for: code) }),
           let cap = options.budget(for: code).category {
            let spent = totals[category.id] ?? 0
            VStack(alignment: .leading, spacing: 7) {
                moneyPair(category.name + " · " + L10n.text("Bütçe"), value: cap)
                if !hidden {
                    ProgressView(value: min(1, max(0, Double(spent) / Double(max(1, cap)))))
                        .tint(spent > cap ? .orange : skin.accent)
                        .accessibilityLabel(L10n.text("Bütçe kullanımı"))
                    moneyPair(L10n.text("Harcanan"), value: spent)
                    moneyPair(L10n.text(spent > cap ? "Bütçe aşımı" : "Kalan"),
                              value: spent > cap ? spent - cap : cap - spent)
                }
            }.padding(.vertical, 4)
        } else {
            Text(L10n.text("Bir kategori ve kategori bütçesi seç."))
                .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        }
    }

    @ViewBuilder private func radarInfo(_ totals: [UUID?: Int64]) -> some View {
        Text(L10n.text("Harcama radarı"))
            .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        if hidden {
            Text(L10n.text("Tutarlar gizli.")).font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        } else {
            let prior = spendingByCategory(priorRows)
            let increases = categoryLines(totals.reduce(into: [UUID?: Int64]()) { result, row in
                let increase = row.value - (prior[row.key] ?? 0)
                if increase > 0 { result[row.key] = increase }
            })
            if increases.isEmpty {
                Text(L10n.text("Önceki aya göre artan kategori yok."))
                    .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            } else {
                ForEach(increases.prefix(3)) { line in moneyPair(line.name, value: line.amount) }
                Text(L10n.text("Önceki aya göre artış; harcamanın gerekli olup olmadığını değerlendirmez."))
                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            }
        }
    }

    private func valuePair(_ title: String, detail: String, tint: Color) -> some View {
        pair {
            Text(title).font(KesedarTypography.body(.subheadline)).foregroundStyle(tint)
        } trailing: {
            Text(detail).font(KesedarTypography.body(.body, weight: .semibold))
        }
    }

    private func moneyPair(_ title: String, value: Int64) -> some View {
        pair {
            Text(title).font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        } trailing: {
            if !hidden { amountText(value) }
        }
    }

    private func pair<A: View, B: View>(@ViewBuilder _ leading: () -> A, @ViewBuilder trailing: () -> B) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return layout {
            leading().frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
    }

    private func formatted(_ amount: Int64) -> String {
        hidden ? "••••" : NativeCurrency.display(amount, NativeCurrency.primary)
    }

    private func amountText(_ amount: Int64) -> some View {
        Text(formatted(amount)).font(KesedarNumberFont.font(.body)).monospacedDigit()
            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
    }

    private func panel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        return VStack(alignment: .leading, spacing: 12, content: content)
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(panelFill, in: shape)
            .overlay { shape.strokeBorder(skin.line).allowsHitTesting(false) }
    }
}
