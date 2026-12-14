import Foundation
import Security
import SwiftUI
import CoreText

/// Bundled typography shared by the app and its Home Screen widget.
enum NativeTypeface {
    static let resources: [Int: String] = [
        2: "KesedarDMSans-Regular", 5: "KesedarFraunces-Semibold", 7: "7",
        8: "SpaceMono-Bold", 9: "KesedarDMSans-Medium", 10: "KesedarDMSans-Semibold",
        11: "KesedarDMSans-Bold"
    ]

    static let names: [Int: String] = {
        var result: [Int: String] = [:]
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        for (key, resource) in resources {
            guard let url = bundle.url(forResource: resource, withExtension: "ttf", subdirectory: "Artwork")
                    ?? bundle.url(forResource: resource, withExtension: "ttf"),
                  let provider = CGDataProvider(url: url as CFURL), let font = CGFont(provider),
                  let name = font.postScriptName else { continue }
            _ = CTFontManagerRegisterGraphicsFont(font, nil)
            result[key] = name as String
        }
        return result
    }()

    static func font(_ number: Int, size: CGFloat, relativeTo style: Font.TextStyle, fallback: Font) -> Font {
        guard let name = names[number] else { return fallback }
        // CoreText supplies glyph fallback for scripts outside these Latin font families.
        return .custom(name, size: size, relativeTo: style)
    }

    static func fixed(_ number: Int, size: CGFloat, fallback: Font) -> Font {
        guard let name = names[number] else { return fallback }
        return .custom(name, fixedSize: size)
    }
}

enum KesedarTypography {
    static func size(_ style: Font.TextStyle) -> CGFloat {
        switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .headline, .body: 17
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
    }

    static func heading(_ style: Font.TextStyle = .title2, weight: Font.Weight = .semibold) -> Font {
        NativeTypeface.font(5, size: size(style), relativeTo: style, fallback: .system(style, design: .serif).weight(weight))
    }

    static func body(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        let face = bodyFace(style: style, weight: weight)
        return NativeTypeface.font(face, size: size(style), relativeTo: style, fallback: .system(style).weight(weight))
    }

    static func bodyFixed(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        NativeTypeface.fixed(bodyFace(style: .body, weight: weight), size: size, fallback: .system(size: size, weight: weight))
    }

    static func headingFixed(_ size: CGFloat) -> Font {
        NativeTypeface.fixed(5, size: size, fallback: .system(size: size, weight: .semibold, design: .serif))
    }

    private static func bodyFace(style: Font.TextStyle, weight: Font.Weight) -> Int {
        if weight == .bold || weight == .heavy || weight == .black { return 11 }
        if weight == .semibold || (weight == .regular && style == .headline) { return 10 }
        if weight == .medium { return 9 }
        return 2
    }
}

struct KesedarMoneyPresentation: Codable, Equatable {
    var numberStyle: String = "system"
    var fractions: Bool = true
    var marker: String = "system"

    static var current: Self {
        let defaults = UserDefaults.standard
        return .init(numberStyle: defaults.string(forKey: "kesedar.display.numberStyle.v1") ?? "system",
            fractions: defaults.object(forKey: "kesedar.display.fractions.v1") as? Bool ?? true,
            marker: defaults.string(forKey: "kesedar.display.currencyMarker.v1") ?? "system")
    }

    func amount(_ minor: Int64, code: String, scale: Int64, digits: Int, locale: Locale) -> String? {
        let usesTurkishLiraSuffix = marker == "system" && code == "TRY" &&
            locale.language.languageCode?.identifier == "tr"
        guard self != .init() || usesTurkishLiraSuffix else { return nil }
        let adjusted: Locale
        switch numberStyle {
        case "tr": adjusted = Locale(identifier: "tr_TR")
        case "en": adjusted = Locale(identifier: "en_US")
        case "fr": adjusted = Locale(identifier: "fr_FR")
        default: adjusted = locale
        }
        let value = Decimal(minor) / Decimal(scale)
        let precision = fractions ? digits : 0
        if usesTurkishLiraSuffix {
            return value.formatted(.number.precision(.fractionLength(precision)).locale(adjusted)) + "\u{00a0}₺"
        }
        if marker == "system", code == "TRY" {
            return value.formatted(.currency(code: code).precision(.fractionLength(precision)).locale(adjusted))
                .replacingOccurrences(of: "TRY[\u{00A0}\u{202F} ]*", with: "₺", options: .regularExpression)
        }
        let rendered = value.formatted(.number.precision(.fractionLength(precision)).locale(adjusted))
        let symbol: String
        if code == "TRY" { symbol = "₺" }
        else {
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .currency
            formatter.currencyCode = code
            symbol = formatter.currencySymbol ?? code
        }
        switch marker {
        case "leading": return symbol + "\u{00a0}" + rendered
        case "trailing": return rendered + "\u{00a0}" + symbol
        case "code": return code + "\u{00a0}" + rendered
        default: return rendered + "\u{00a0}" + code
        }
    }
}

enum KesedarNumberFont {
    static func font(_ style: Font.TextStyle = .subheadline, weight: Font.Weight = .bold) -> Font {
        if [.largeTitle, .title, .title2].contains(style) { return KesedarTypography.heading(style, weight: weight) }
        return NativeTypeface.font(8, size: KesedarTypography.size(style), relativeTo: style,
                                   fallback: .system(style, design: .monospaced).weight(weight))
    }

    static func fixed(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        if size >= 23 { return KesedarTypography.headingFixed(size) }
        return NativeTypeface.fixed(8, size: size, fallback: .system(size: size, weight: weight, design: .monospaced))
    }

    static func money(_ cents: Int64, locale: Locale, fractionDigits: Int = 2,
                      presentation: KesedarMoneyPresentation = .current) -> String {
        if let styled = presentation.amount(cents, code: "TRY", scale: 100, digits: fractionDigits, locale: locale) { return styled }
        let money = (Decimal(cents) / 100).formatted(.currency(code: "TRY")
            .precision(.fractionLength(fractionDigits)).locale(locale))
        // Keep the original Kesedar sign even when Foundation expands it to the ISO code.
        return money.replacingOccurrences(of: "TRY[\u{00A0}\u{202F} ]*", with: "₺", options: .regularExpression)
    }

    static func isFinancial(_ display: String) -> Bool {
        if display.contains("₺") || display.contains("%") || display.contains("٪") || display.contains("TRY") { return true }
        if let code = display.split(whereSeparator: \.isWhitespace).last, code.utf8.count == 3,
           code.utf8.allSatisfy({ (65...90).contains($0) }), display.rangeOfCharacter(from: .decimalDigits) != nil { return true }
        return false
    }
}

struct KesedarWidgetBalance: Codable, Equatable {
    let month: Date
    let spent: Int64?
    var priorSpent: Int64?
    var comparableCurrentSpent: Int64? = nil
    var leadCategory: String?
    var leadSpent: Int64?
    var language: String?
    var periodEnd: Date?
    var presentation: KesedarMoneyPresentation?
    var currencyCode: String? = nil
    var currencyDigits: Int? = nil

    var foreignCurrency: (code: String, digits: Int, scale: Int64)? {
        guard let code = currencyCode, code != "TRY", code.utf8.count == 3,
              code.utf8.allSatisfy({ (65...90).contains($0) }),
              let digits = currencyDigits, (0...3).contains(digits) else { return nil }
        return (code, digits, [1, 10, 100, 1_000][digits])
    }

    func activeUntil(at date: Date, calendar: Calendar = .current) -> Date? {
        if let periodEnd { return month <= date && date < periodEnd ? periodEnd : nil }
        // Older snapshots may not include a custom financial-period boundary.
        guard calendar.isDate(month, equalTo: date, toGranularity: .month) else { return nil }
        return calendar.dateInterval(of: .month, for: date)?.end
    }
}

struct KesedarWidgetTimelinePlan {
    let current: KesedarWidgetBalance?
    let expiresAt: Date?
    let refreshAfter: Date

    init(saved: KesedarWidgetBalance?, now: Date, calendar: Calendar = .current) {
        let end = saved?.activeUntil(at: now, calendar: calendar)
        current = saved
        expiresAt = nil
        let periodic = now.addingTimeInterval(45 * 60)
        refreshAfter = end.map { min($0, periodic) } ?? periodic
    }
}

enum KesedarWidgetStore {
    static let kind = "KesedarClassicBalance"
    private static func query(version: String = "v2") -> [String: Any]? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "KesedarWidgetAccessGroup") as? String,
              !group.isEmpty, !group.contains("$(") else { return nil }
        return [kSecClass as String: kSecClassGenericPassword,
                kSecAttrAccessGroup as String: group,
                kSecAttrService as String: "local.kesedar.home-widget-summary." + version,
                kSecAttrAccount as String: "month-balance"]
    }

    static func load() -> KesedarWidgetBalance? {
        guard var attributes = query() else { return nil }
        attributes[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(attributes as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data, data.count <= 2048 else { return nil }
        return try? JSONDecoder().decode(KesedarWidgetBalance.self, from: data)
    }

    @discardableResult static func removeLegacy() -> Bool {
        guard let previous = query(version: "v1") else { return false }
        return SecItemDelete(previous as CFDictionary) == errSecSuccess
    }

    @discardableResult static func clearAll() -> Bool {
        // A missing app-group configuration cannot have published an item in this build.
        let lookups = ["v1", "v2"].compactMap { query(version: $0) }
        return lookups.map {
            let status = SecItemDelete($0 as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }.allSatisfy { $0 }
    }

    // Only the displayed aggregates are shared, never entries or the ledger key.
    @discardableResult static func publish(_ snapshot: KesedarWidgetBalance) -> Bool {
        guard var attributes = query(),
              let data = try? JSONEncoder().encode(snapshot) else { return false }
        let fields: [String: Any] = [kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        switch SecItemUpdate(attributes as CFDictionary, fields as CFDictionary) {
        case errSecSuccess: return true
        case errSecItemNotFound:
            attributes[kSecValueData as String] = data
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
        default: return false
        }
    }
}
