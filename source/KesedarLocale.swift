import Foundation
import SwiftUI

/// Interface localization only. Stored ledger labels, numeric values, currency codes,
/// calendar calculations and backup fields do not depend on this setting.
enum KesedarLocale {
    struct Language: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        var isRTL: Bool { id == "ar" || id == "arz" || id == "ur" }
        var formattingLocale: Locale {
            switch id {
            case "arz": Locale(identifier: "ar-EG")
            case "pcm": Locale(identifier: "pcm-NG")
            case "pt": Locale(identifier: "pt-BR")
            case "sw": Locale(identifier: "sw-KE")
            case "ha": Locale(identifier: "ha-NG")
            default: Locale(identifier: id)
            }
        }
    }

    static let system = "system"
    static let storageKey = "kesedar.interfaceLanguage.v1"
    static let sourceLanguage = Language(id: "tr", name: "Türkçe")
    static let supported = [
        sourceLanguage,
        Language(id: "en", name: "English"),
        Language(id: "zh-Hans", name: "简体中文"),
        Language(id: "hi", name: "हिन्दी"),
        Language(id: "es", name: "Español"),
        Language(id: "ar", name: "العربية الفصحى"),
        Language(id: "fr", name: "Français"),
        Language(id: "bn", name: "বাংলা"),
        Language(id: "pt", name: "Português"),
        Language(id: "id", name: "Bahasa Indonesia"),
        Language(id: "ur", name: "اردو"),
        Language(id: "ru", name: "Русский"),
        Language(id: "de", name: "Deutsch"),
        Language(id: "ja", name: "日本語"),
        Language(id: "pcm", name: "Naijá (Nigerian Pidgin)"),
        Language(id: "arz", name: "العربية المصرية"),
        Language(id: "mr", name: "मराठी"),
        Language(id: "vi", name: "Tiếng Việt"),
        Language(id: "te", name: "తెలుగు"),
        Language(id: "sw", name: "Kiswahili"),
        Language(id: "ha", name: "Hausa"),
    ]

    private static let byID = Dictionary(uniqueKeysWithValues: supported.map { ($0.id.lowercased(), $0) })

    static var currentSelection: String { UserDefaults.standard.string(forKey: storageKey) ?? system }

    static func resolve(_ selection: String = system, preferredLanguages: [String] = Locale.preferredLanguages) -> Language {
        if selection != system, let exact = match(selection) { return exact }
        return preferredLanguages.lazy.compactMap(match).first ?? sourceLanguage
    }

    /// The exact language code is needed for SwiftUI to select the matching catalog
    /// (Egyptian Arabic is a separate translation, not a region of the standard Arabic copy).
    static func locale(for selection: String) -> Locale { Locale(identifier: resolve(selection).id) }

    static func formattingLocale(for selection: String) -> Locale { resolve(selection).formattingLocale }

    static func direction(for selection: String) -> LayoutDirection {
        resolve(selection).isRTL ? .rightToLeft : .leftToRight
    }

    static func text(_ key: String, language: String = currentSelection) -> String {
        let id = resolve(language).id
        guard id != sourceLanguage.id else { return key }
        return catalog[id]?[key].flatMap { $0.isEmpty ? nil : $0 }
            ?? catalog["en"]?[key].flatMap { $0.isEmpty ? nil : $0 }
            ?? key
    }

    /// `{0}`, `{1}`, etc. let translators safely reorder display values.
    /// This never treats translator content or a user's text as a printf format.
    static func interpolate(_ key: String, _ values: [String], language: String = currentSelection) -> String {
        let template = text(key, language: language)
        return template.replacing(#/\{([0-9]+)\}/#, with: { match in
            guard let index = Int(match.1), values.indices.contains(index) else { return String(match.0) }
            return values[index]
        })
    }

    /// Supports the positional printf placeholders emitted by Xcode (.stringsdata).
    /// Use only for trusted catalog strings paired with fixed argument types in source.
    static func format(_ key: String, _ arguments: CVarArg..., language: String = currentSelection) -> String {
        resolve(language).id == sourceLanguage.id && arguments.isEmpty ? key :
            String(format: text(key, language: language), locale: formattingLocale(for: language), arguments: arguments)
    }

    static func numericInput(_ text: String) -> String {
        text.map { ch -> String in
            if ch == "٫" || ch == "．" { return "." }
            if ch == "，" { return "," }
            if ch == "−" || ch == "－" { return "-" }
            if ch == "＋" { return "+" }
            if ch.unicodeScalars.count == 1, ch.unicodeScalars.first?.properties.numericType == .decimal,
               let digit = ch.wholeNumberValue { return String(digit) }
            return String(ch)
        }.joined()
    }

    private static func match(_ raw: String) -> Language? {
        let key = raw.replacingOccurrences(of: "_", with: "-").lowercased()
        if let exact = byID[key] { return exact }
        let base = key.split(separator: "-").first.map(String.init) ?? key
        if base == "zh" || base == "cmn" { return byID["zh-hans"] }
        if base == "in" { return byID["id"] } // legacy identifier for Indonesian
        return byID[base]
    }

    private static let catalog: [String: [String: String]] = {
        #if SWIFT_PACKAGE
        let bundle = Bundle.module
        #else
        let bundle = Bundle.main
        #endif
        guard let url = bundle.url(forResource: "LocalizationCatalog", withExtension: "json"),
              let bytes = try? Data(contentsOf: url),
              let translations = try? JSONDecoder().decode([String: [String: String]].self, from: bytes) else { return [:] }
        return translations
    }()
}

typealias L10n = KesedarLocale

/// Parses lira exactly, without converting through floating point.
enum KesedarInput {
    enum Rule { case positive, nonnegative, signed }

    static func clean(_ input: String) -> String {
        // Formatters sometimes emit these invisible directional marks in RTL text.
        let marks: Set<UInt32> = [0x061C, 0x200E, 0x200F, 0x2066, 0x2067, 0x2068, 0x2069]
        return String(String.UnicodeScalarView(input.unicodeScalars.filter { !marks.contains($0.value) }))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func peelCurrency(_ input: String, leading: Bool) -> String? {
        let text = clean(input)
        if leading && text.hasPrefix("₺") { return clean(String(text.dropFirst())) }
        if !leading && text.hasSuffix("₺") { return clean(String(text.dropLast())) }
        for code in ["TRY", "TL"] {
            if leading && text.prefix(code.count).uppercased() == code {
                let rest = text.dropFirst(code.count)
                if let first = rest.first, first.isWhitespace || first.wholeNumberValue != nil || "+-−".contains(first) {
                    return clean(String(rest))
                }
            }
            if !leading && text.suffix(code.count).uppercased() == code {
                let rest = text.dropLast(code.count)
                if let last = rest.last, last.isWhitespace || last.wholeNumberValue != nil {
                    return clean(String(rest))
                }
            }
        }
        return nil
    }

    static func cents(_ input: String, _ rule: Rule = .positive, groupingAllowed: Bool = true,
                      fractionDigits: Int = 2, allowsLiraLabels: Bool = true,
                      locale: Locale = L10n.formattingLocale(for: L10n.currentSelection)) -> Int64? {
        guard input.utf8.count <= 160, (0...3).contains(fractionDigits) else { return nil }
        var value = L10n.numericInput(clean(input))
        var sign: Character?
        if let first = value.first, first == "-" || first == "+" {
            sign = first
            value = clean(String(value.dropFirst()))
        }
        if allowsLiraLabels { value = peelCurrency(value, leading: true) ?? peelCurrency(value, leading: false) ?? value }
        if sign == nil, let first = value.first, first == "-" || first == "+" {
            sign = first
            value = clean(String(value.dropFirst()))
        }
        guard sign != "-" || rule == .signed else { return nil }

        // Use distinct decimal and grouping marks and validate each group's width.
        for mark in ["٬", "\u{00a0}", "\u{202f}", "\u{2009}", "'", "’"] {
            value = value.replacingOccurrences(of: mark, with: " ")
        }
        let periods = value.filter { $0 == "." }.count
        let commas = value.filter { $0 == "," }.count
        var decimal: Character?
        var grouping: Character? = value.contains(" ") ? " " : nil
        if periods > 0 && commas > 0 {
            guard grouping == nil, let last = value.last(where: { $0 == "." || $0 == "," }) else { return nil }
            decimal = last
            grouping = last == "." ? "," : "."
        } else if let mark: Character = periods > 0 ? "." : commas > 0 ? "," : nil {
            let count = periods + commas
            if let last = value.lastIndex(of: mark), count == 1,
               (1...max(2, fractionDigits)).contains(value.distance(from: value.index(after: last), to: value.endIndex)) {
                let width = value.distance(from: value.index(after: last), to: value.endIndex)
                let localDecimal = L10n.numericInput(locale.decimalSeparator ?? ".")
                // In free-form fields, a single non-local mark followed by three
                // digits could mean thousands or decimals. Require ungrouped
                // digits or an explicit decimal part rather than guessing.
                if groupingAllowed, grouping == nil, fractionDigits == 3, width == 3,
                   String(mark) != localDecimal { return nil }
                decimal = mark
            } else {
                guard grouping == nil,
                      count > 1 || (locale.groupingSeparator == String(mark) && locale.decimalSeparator != String(mark))
                else { return nil }
                grouping = mark
            }
        }
        guard groupingAllowed || grouping == nil else { return nil }
        let parts = decimal.map { value.split(separator: $0, omittingEmptySubsequences: false) } ?? [value[...]]
        guard parts.count == (decimal == nil ? 1 : 2), let whole = parts.first else { return nil }
        let fraction = parts.count == 2 ? String(parts[1]) : ""
        guard decimal == nil || (!fraction.isEmpty && fraction.utf8.count <= fractionDigits),
              fraction.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let groups = grouping.map { whole.split(separator: $0, omittingEmptySubsequences: false) } ?? [whole]
        let digits = groups.joined()
        guard (1...9).contains(digits.utf8.count), groups.allSatisfy({ !$0.isEmpty }),
              digits.utf8.allSatisfy({ (48...57).contains($0) }), let units = Int64(digits) else { return nil }
        if groups.count > 1 {
            let conventional = (1...3).contains(groups[0].count) && groups.dropFirst().allSatisfy { $0.count == 3 }
            let formatter = NumberFormatter()
            formatter.locale = locale
            formatter.numberStyle = .decimal
            let southAsian = formatter.secondaryGroupingSize == 2 && groups.last?.count == 3
                && (1...2).contains(groups[0].count)
                && groups.dropFirst().dropLast().allSatisfy { $0.count == 2 }
            guard conventional || southAsian else { return nil }
        }
        let scale: [Int64] = [1, 10, 100, 1_000]
        let result = units * scale[fractionDigits] + (Int64(fraction) ?? 0) * scale[fractionDigits - fraction.count]
        guard result <= 99_999_999_999 else { return nil }
        guard result != 0 || rule != .positive else { return nil }
        return sign == "-" ? -result : result
    }

    static func day(_ input: String) -> Int? {
        let text = L10n.numericInput(clean(input))
        guard (1...2).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }),
              let day = Int(text), (1...31).contains(day) else { return nil }
        return day
    }
}
