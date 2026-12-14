import Foundation
import CoreGraphics

/// Conservative first pass for text extracted on-device from transaction screenshots.
/// The candidate is never a ledger entry and must be reviewed before saving.
struct NativePhotoImportCandidate: Equatable, Identifiable {
    var id = UUID()
    let title: String
    let date: Date
    let minor: Int64
    let currency: String
    let sign: String
}

/// Conservative merchant hints. Ambiguous merchants remain unclassified.
enum NativePhotoCategoryHint {
    static func symbol(for title: String) -> String? {
        let normalized = title.lowercased(with: Locale(identifier: "tr_TR"))
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
        let words = Set(normalized.split(whereSeparator: { !$0.isLetter }).map(String.init))
        let groups: [(String, [String])] = [
            ("tram.fill", ["istanbulkart", "metro", "otobus", "taksi", "otopark", "ulasim", "tramvay", "taxi", "parking"]),
            ("cart.fill", ["market", "supermarket", "migros", "bakkal"]),
            ("fork.knife", ["restoran", "restorani", "restaurant", "lokanta", "lokantasi", "kebap"]),
            ("cup.and.saucer.fill", ["kahve", "coffee", "cafe", "kafe", "starbucks", "espresso"]),
            ("cross.case.fill", ["eczane", "eczanesi", "eczaneleri", "pharmacy", "hastane", "hastanesi"]),
            ("film.fill", ["sinema", "cinema", "tiyatro"]),
            ("graduationcap.fill", ["kirtasiye", "stationery"])
        ]
        let matches = groups.filter { $0.1.contains(where: words.contains) }
        return matches.count == 1 ? matches[0].0 : nil
    }
}

enum NativePhotoImportParser {
    private static let rowPattern = #"^\s*(\d{2}[./]\d{2}[./]\d{4})\s+(.+?)\s+([+−-]?)\s*(?:₺\s*([0-9.,]+)|([0-9.,]+)\s*(TL|TRY|EUR|USD|GBP))\s*$"#
    private static let excludedWords: Set<String> = ["bakiye", "toplam", "limit", "available", "balance", "odeme", "iade", "refund", "payment", "transfer", "virman", "havale", "eft"]
    private static let totalLabels: Set<String> = [
        "total", "grand total", "subtotal", "total amount", "total due", "amount total",
        "total spending", "total expenses", "total purchases", "total transactions",
        "total debits", "total credits", "statement total", "total tax", "total fees"
    ]
    static func parse(_ text: String, calendar: Calendar = .current) -> [NativePhotoImportCandidate] {
        guard text.utf8.count <= 200_000, !isRejectedDocument(text),
              let regex = try? NSRegularExpression(pattern: rowPattern, options: [.caseInsensitive]) else { return [] }
        var output: [NativePhotoImportCandidate] = []
        for line in text.components(separatedBy: .newlines).prefix(500) {
            let ns = line as NSString
            guard let m = regex.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
            func part(_ i: Int) -> String { m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i)) }
            let title = part(2).trimmingCharacters(in: .whitespaces)
            // A regex can absorb a leading thousands group, sign or second
            // price into the merchant. Never propose only the trailing amount.
            guard title.range(of: #"(?:^|\s)(?:[+−-]?\s*[₺$€£]?\d[\d.,]*|[+−-]|[₺$€£])$|\d[.,]\d{2}\s*(?:TL|TRY|EUR|USD|GBP)\b"#,
                              options: [.regularExpression, .caseInsensitive]) == nil else { continue }
            let lowered = title.lowercased(with: Locale(identifier: "tr_TR")).folding(options: .diacriticInsensitive, locale: Locale(identifier: "tr_TR")).replacingOccurrences(of: "ı", with: "i")
            let tokens = lowered.split(whereSeparator: { !$0.isLetter }).map(String.init)
            guard (2...150).contains(title.count), title.contains(where: { $0.isLetter }),
                  excludedWords.isDisjoint(with: tokens), !totalLabels.contains(tokens.joined(separator: " ")),
                  let date = parseDate(part(1), calendar: calendar) else { continue }
            let currency = part(5).isEmpty || part(6).uppercased() == "TL" ? "TRY" : part(6).uppercased()
            let amount = part(4).isEmpty ? part(5) : part(4)
            guard let minor = parseMoney(amount), minor > 0, minor <= 99_999_999_999 else { continue }
            output.append(.init(title: title, date: date, minor: minor, currency: currency, sign: part(3)))
        }
        return output
    }

    static func folded(_ value: String) -> String {
        value.lowercased(with: Locale(identifier: "tr_TR"))
            .folding(options: .diacriticInsensitive, locale: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
    }

    /// Inspect whole-image context before bank reconstruction can discard a status banner.
    static func isRejectedDocument(_ text: String) -> Bool {
        let words = folded(text).split(whereSeparator: { !$0.isLetter }).joined(separator: " ")
        let rejected = #"(?:^| )(?:(?:islem|odeme) (?:onaylanmadi|kabul edilmedi|reddedildi|basarisiz)|(?:transaction|payment) (?:was )?(?:declined|failed|rejected|unsuccessful|not approved)|hesabinizdan tutar cekilmedi|no amount was charged)(?: |$)"#
        return words.range(of: rejected, options: .regularExpression) != nil
    }

    static func normalizedNoteDate(_ input: String) -> String? {
        if input.range(of: #"^\d{2}[./]\d{2}[./]\d{4}$"#, options: .regularExpression) != nil { return input }
        let parts = folded(input).split(whereSeparator: \.isWhitespace)
        let names = ["ocak", "subat", "mart", "nisan", "mayis", "haziran",
                     "temmuz", "agustos", "eylul", "ekim", "kasim", "aralik"]
        guard parts.count == 3, let day = Int(parts[0]), (1...31).contains(day),
              let month = names.firstIndex(of: String(parts[1])), parts[2].count == 4,
              let year = Int(parts[2]), (1900...2100).contains(year) else { return nil }
        return String(format: "%02d.%02d.%04d", day, month + 1, year)
    }

    /// A narrow Turkish cash-receipt format: dated merchant header, separate fiscal
    /// markers and a final, unique total validated against cash tender minus change.
    /// Never accept a statement's summary as a receipt or infer from a lone "TOPLAM".
    static func cashReceiptRow(_ observations: [(String, CGRect)], calendar: Calendar = .current) -> String? {
        let ordered = observations.sorted { $0.1.midY > $1.1.midY }
        guard (7...100).contains(ordered.count) else { return nil }
        // Vision can emit two boxes for a label and its value on the same baseline.
        var bands: [[(String, CGRect)]] = []
        for box in ordered {
            if let previous = bands.last?.first,
               abs(previous.1.midY - box.1.midY) <= min(0.012, max(previous.1.height, box.1.height) * 0.55) {
                bands[bands.count - 1].append(box)
            } else {
                bands.append([box])
            }
        }
        let lines = bands.map { $0.sorted { $0.1.minX < $1.1.minX }.map(\.0).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        let context = folded(lines.joined(separator: " "))
        guard !isRejectedDocument(context),
              context.range(of: #"\b(?:hesap hareketleri|ekstre|bakiye|kullanilabilir limit|usd|eur|gbp|dolar|euro|sterlin)\b|[$€£]"#, options: .regularExpression) == nil,
              lines.count >= 6, let first = lines.first, first.range(of: #"[0-9.,]+\s*$"#, options: .regularExpression) == nil,
              let marker = lines[1].range(of: #"^\d{2}[./]\d{2}[./]\d{4}(?=\s|$)"#, options: .regularExpression) else { return nil }
        func fields(_ label: String) -> [(Int, Int64)] {
            let pattern = "^" + label + #"\s*[:=]?\s*\*?\s*₺?\s*([0-9.]+,[0-9]{2})(?:\s*(?:tl|try))?$"#
            return lines.enumerated().compactMap { index, line in
                let value = folded(line)
                guard value.range(of: pattern, options: .regularExpression) != nil,
                      let range = value.range(of: #"[0-9.]+,[0-9]{2}"#, options: .regularExpression),
                      let amount = parseMoney(String(value[range])), (0...99_999_999_999).contains(amount) else { return nil }
                return (index, amount)
            }
        }
        let tax = fields("(?:topkdv|toplam kdv|kdv)")
        let total = fields("toplam")
        let tender = fields("nakit")
        let change = fields("para ustu")
        guard tax.count == 1, total.count == 1, tender.count == 1, change.count == 1,
              tax[0].0 > 1, tax[0].0 != total[0].0, tax[0].0 < tender[0].0,
              total[0].0 < tender[0].0, tender[0].0 < change[0].0,
              total[0].1 > 0, tax[0].1 <= total[0].1,
              tender[0].1 - change[0].1 == total[0].1 else { return nil }
        let day = String(lines[1][marker])
        let minor = total[0].1
        let row = "\(day) \(first) \(minor / 100),\(String(format: "%02lld", minor % 100)) TL"
        return parse(row, calendar: calendar).count == 1 ? row : nil
    }

    private static func parseDate(_ input: String, calendar: Calendar) -> Date? {
        let pieces = input.replacingOccurrences(of: "/", with: ".").split(separator: ".").compactMap { Int($0) }
        guard pieces.count == 3, (1900...2100).contains(pieces[2]),
              let date = calendar.date(from: DateComponents(year: pieces[2], month: pieces[1], day: pieces[0])) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        return actual.year == pieces[2] && actual.month == pieces[1] && actual.day == pieces[0] ? date : nil
    }

    /// Require exactly two decimals; grouping must be valid and never guess an ambiguous integer.
    static func parseMoney(_ input: String) -> Int64? {
        let comma = input.lastIndex(of: ",")
        let dot = input.lastIndex(of: ".")
        guard let decimal = [comma, dot].compactMap({ $0 }).max() else { return nil }
        let grouping: Character = input[decimal] == "," ? "." : ","
        let whole = input[..<decimal], fraction = input[input.index(after: decimal)...]
        guard fraction.count == 2, fraction.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let chunks = whole.split(separator: grouping, omittingEmptySubsequences: false)
        guard !chunks.isEmpty, chunks.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              chunks.count == 1 || ((1...3).contains(chunks[0].count) && chunks.dropFirst().allSatisfy({ $0.count == 3 })),
              let minor = Int64(chunks.joined() + fraction) else { return nil }
        return minor
    }
}
/// Reconstruct bank rows from Vision observations. Keep separate rows even if identical.
enum NativePhotoBankRows {
    /// Only accept an unambiguous, tightly aligned date / merchant / amount group.
    /// Do not infer a date, currency or amount across unrelated receipt sections.
    static func verticalCandidate(_ observations: [(String, CGRect)], calendar: Calendar = .current) -> String? {
        let rows = observations.map { ($0.0.trimmingCharacters(in: .whitespacesAndNewlines), $0.1) }
            .filter { !$0.0.isEmpty }
            .sorted { $0.1.midY > $1.1.midY }
        guard (3...500).contains(rows.count) else { return nil }
        let amount = #"^[+−-]?\s*(?:₺\s*[0-9][0-9.,]*|[0-9][0-9.,]*\s*(?:TL|TRY|EUR|USD|GBP))$"#
        guard !NativePhotoImportParser.isRejectedDocument(rows.map(\.0).joined(separator: "\n")) else { return nil }
        var result: String?
        for i in 0...(rows.count - 3) {
            guard let day = NativePhotoImportParser.normalizedNoteDate(rows[i].0) else { continue }
            let merchant = rows[i + 1].0
            guard merchant.contains(where: \.isLetter) else { continue }
            for last in (i+2)...min(i+3, rows.count-1) {
                let money = rows[last].0
                if last == i + 3 {
                    let detail = rows[i+2].0
                    guard detail.contains(where: \.isLetter), !detail.contains(where: \.isNumber),
                          !["bakiye", "toplam", "limit", "iade", "odeme", "transfer", "kdv"].contains(where: {
                              NativePhotoImportParser.folded(detail).split(whereSeparator: { !$0.isLetter }).contains(Substring($0))
                          }) else { continue }
                }
                guard money.range(of: amount, options: [.regularExpression, .caseInsensitive]) != nil else { continue }
                let boxes = rows[i...last].map(\.1)
                guard boxes.allSatisfy({ abs($0.minX - boxes[0].minX) <= 0.03 }) else { continue }
                let gaps = zip(boxes, boxes.dropFirst()).map { $0.midY - $1.midY }
                let spacing = min(0.055, max(0.032, (boxes.map(\.height).max() ?? 0) * 3))
                guard let smallest = gaps.min(), let largest = gaps.max(),
                      smallest > 0.005, largest <= spacing, largest <= smallest * 2 else { continue }
                let row = [day, merchant, money].joined(separator: " ")
                guard NativePhotoImportParser.parse(row, calendar: calendar).count == 1 else { continue }
                if result != nil { return nil }
                result = row
            }
        }
        return result
    }

    static func assemble(_ observations: [(String, CGRect)], calendar: Calendar = .current) -> [String] {
        let months = ["oca", "şub", "mar", "nis", "may", "haz", "tem", "ağu", "eyl", "eki", "kas", "ara"]
        let amountPattern = #"^[+−-]?[0-9][0-9.,]*\s*(TL|TRY|USD|EUR|GBP)$"#
        let amounts = observations.filter { $0.1.midX > 0.63 &&
            $0.0.range(of: amountPattern, options: [.regularExpression, .caseInsensitive]) != nil }
            .sorted { $0.1.midY > $1.1.midY }
        var group: (date: String, lastY: CGFloat)?
        var lines: [String] = []
        for (index, amount) in amounts.enumerated() {
            let y = amount.1.midY
            let bottom = index + 1 < amounts.count ? amounts[index + 1].1.midY + 0.018 : y - 0.065
            let band = observations.filter { $0.1.midY <= y + 0.018 && $0.1.midY > bottom }
            let left = band.filter { $0.1.midX < 0.16 }.map(\.0)
            if !left.isEmpty {
                // Any partial/new date ends the old grouping rather than attaching a wrong day.
                group = nil
                let text = left.joined(separator: " ").lowercased(with: Locale(identifier: "tr_TR"))
                if let day = left.compactMap({ part -> Int? in
                    guard let range = part.range(of: #"^\s*[0-9]{1,2}(?=\s|$)"#, options: .regularExpression) else { return nil }
                    return Int(part[range].trimmingCharacters(in: .whitespaces))
                }).first(where: { (1...31).contains($0) }),
                   let month = months.firstIndex(where: { text.contains($0) }),
                   let year = text.range(of: #"20[0-9]{2}"#, options: .regularExpression) {
                    let date = String(format: "%02d.%02d.%@", day, month + 1, String(text[year]))
                    if !NativePhotoImportParser.parse(date + " Market 1,00 TL", calendar: calendar).isEmpty {
                        group = (date, y)
                    }
                }
            }
            guard let current = group, current.lastY - y <= 0.12 else {
                group = nil; continue
            }
            let merchant = band.filter { $0.1.midX >= 0.16 && $0.1.midX <= 0.63 }
                .sorted { $0.1.midY > $1.1.midY }
                .map(\.0)
                .filter { $0.range(of: #"^[0-9]+\s*Mil$"#, options: [.regularExpression, .caseInsensitive]) == nil }
            let marker = band.filter { $0.1.midX > 0.63 &&
                $0.0.range(of: #"^\([0-9]+/[0-9]+\)$"#, options: .regularExpression) != nil }.map(\.0)
            guard merchant.contains(where: { $0.contains(where: \.isLetter) }) else {
                group = nil; continue
            }
            let line = current.date + " " + (merchant + marker).joined(separator: " ") + " " + amount.0
            guard !NativePhotoImportParser.parse(line, calendar: calendar).isEmpty else {
                group = nil; continue
            }
            lines.append(line)
            group = (current.date, y)
        }
        return lines.isEmpty ? observations.map(\.0) : lines
    }
}

#if canImport(Vision) && os(iOS)
import Vision
import ImageIO
import UIKit
import SwiftUI
import PhotosUI

enum NativePhotoOCR {
    private enum InputError: Error { case unsupportedImage }

    /// Decode a bounded, correctly oriented first frame off the main actor.
    static func readImageData(_ data: Data) throws -> [String] {
        guard !data.isEmpty, data.count <= 25_000_000,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 4096,
                kCGImageSourceShouldCacheImmediately: true
              ] as CFDictionary) else { throw InputError.unsupportedImage }
        try Task.checkCancellation()
        return try recognizedLines(in: image)
    }

    static func recognizedLines(in image: CGImage) throws -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let preferred = ["tr-TR", "en-US"].filter { supported.contains($0) }
        if !preferred.isEmpty { request.recognitionLanguages = preferred }
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.001
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var observations = (request.results ?? []).compactMap { item -> (String, CGRect)? in
            guard let text = item.topCandidates(1).first?.string else { return nil }
            return (text, item.boundingBox)
        }
        let originalObservations = observations
        guard !NativePhotoImportParser.isRejectedDocument(originalObservations.map(\.0).joined(separator: "\n")) else { return [] }
        if let receipt = NativePhotoImportParser.cashReceiptRow(originalObservations) { return [receipt] }
        // Bank screenshots often render month and year too small for full-screen OCR.
        // Re-read only the left date column at increased scale; never infer a missing date.
        // Independently read the date and amount columns, with greater pixel density.
        // A focused read avoids merging the day with the merchant or misreading digits.
        func column(_ start: CGFloat, _ end: CGFloat, top: CGFloat = 0, bottom: CGFloat = 1) throws -> [(String, CGRect)] {
            let x = Int(CGFloat(image.width) * start)
            let width = Int(CGFloat(image.width) * end) - x
            let y = Int(CGFloat(image.height) * top)
            let height = Int(CGFloat(image.height) * bottom) - y
            guard width > 0, height > 0, image.height <= 5000, image.width <= 5000,
                  let crop = image.cropping(to: CGRect(x: x, y: y, width: width, height: height)),
                  let context = CGContext(data: nil, width: width * 3, height: height * 3,
                                          bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
            context.interpolationQuality = .high
            context.draw(crop, in: CGRect(x: 0, y: 0, width: width * 3, height: height * 3))
            guard let enlarged = context.makeImage() else { return [] }
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            req.minimumTextHeight = 0.001
            if !preferred.isEmpty { req.recognitionLanguages = preferred }
            try VNImageRequestHandler(cgImage: enlarged).perform([req])
            let fraction = CGFloat(width) / CGFloat(image.width)
            let offset = CGFloat(x) / CGFloat(image.width)
            return (req.results ?? []).compactMap { item in
                guard let value = item.topCandidates(1).first?.string else { return nil }
                let r = item.boundingBox
                let vertical = CGFloat(height) / CGFloat(image.height)
                let lower = 1 - CGFloat(y + height) / CGFloat(image.height)
                return (value, CGRect(x: offset + r.minX * fraction, y: lower + r.minY * vertical, width: r.width * fraction, height: r.height * vertical))
            }
        }
        var leftRead = try column(0.035, 0.135)
        var rightRead = try column(0.64, 0.88)
        for top in stride(from: CGFloat(0), to: CGFloat(1), by: CGFloat(0.20)) {
            try Task.checkCancellation()
            let bottom = min(1, top + 0.28)
            leftRead += try column(0.035, 0.135, top: top, bottom: bottom)
            rightRead += try column(0.64, 0.88, top: top, bottom: bottom)
        }
        for item in leftRead {
            if !observations.contains(where: { abs($0.1.midY - item.1.midY) < 0.004 && $0.1.midX < 0.16 && $0.0 == item.0 }) {
                observations.append(item)
            }
        }
        func moneyText(_ value: String) -> String {
            value.replacingOccurrences(of: "−", with: "-")
                .replacingOccurrences(of: "–", with: "-")
                .replacingOccurrences(of: #"^\s*([+-])\s*"#, with: "$1", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        let moneyPattern = #"^[+−-]?[0-9][0-9.,]*\s*(TL|TRY|USD|EUR|GBP)$"#
        var focusedRows: [CGFloat] = []
        for item in rightRead {
            let normalized = moneyText(item.0)
            // Prefer focused money observations only when they have a complete supported amount.
            if normalized.range(of: moneyPattern, options: [.regularExpression,.caseInsensitive]) != nil, !focusedRows.contains(where: { abs($0 - item.1.midY) < 0.012 }) {
                focusedRows.append(item.1.midY)
                observations.removeAll { $0.1.midX > 0.63 && abs($0.1.midY - item.1.midY) < 0.012 && moneyText($0.0).range(of: moneyPattern, options: [.regularExpression,.caseInsensitive]) != nil }
                observations.append((normalized, item.1))
            }
        }
        let lines = NativePhotoBankRows.assemble(observations)
        if NativePhotoImportParser.parse(lines.joined(separator: "\n")).isEmpty,
           let row = NativePhotoBankRows.verticalCandidate(originalObservations) {
            return [row]
        }
        return lines

    }
}
struct NativePhotoImportPreview: View {
    let categories: [LedgerCategory]
    let categoryRules: [NativeCategoryRule]
    let availableCards: [String]
    var useInExpense: ((NativePhotoImportCandidate, UUID?, String?) -> Void)? = nil
    var saveExpenses: (([Entry]) throws -> Void)? = nil
    @State private var selectedIDs: Set<UUID> = []
    @State private var editableIDs: Set<UUID> = []
    @State private var editing: NativePhotoImportCandidate?
    @State private var saving = false
    @State private var saveFailed = false
    @State private var savedCount = 0
    private var selectedCount: Int { selectedIDs.count }
    private var allSelected: Bool { !editableIDs.isEmpty && selectedIDs == editableIDs }
    @State private var cameraPresented = false
    private struct ReadRequest: Identifiable {
        let id = UUID()
        let source: Source
        enum Source { case camera(Data), gallery(PhotosPickerItem) }
    }
    @State private var request: ReadRequest?
    @State private var editedIDs: Set<UUID> = []
    @State private var keepUnsavedRows = false
    @State private var replacement: [NativePhotoImportCandidate]?
    @State private var confirmReplacement = false
    @State private var confirmClose = false
    private var hasChanges: Bool { !selectedIDs.isEmpty || !editedIDs.isEmpty || keepUnsavedRows }
    @State private var chosenCategories: [UUID: UUID] = [:]
    @State private var chosenCards: [UUID: String] = [:]
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    @State private var resultPulse = 0
    @State private var failurePulse = 0

    private func suggestedCategory(for row: NativePhotoImportCandidate) -> UUID? {
        if let rule = NativeCategoryRule.suggestion(for: row.title, rules: categoryRules),
           categories.contains(where: { $0.id == rule }) { return rule }
        guard let symbol = NativePhotoCategoryHint.symbol(for: row.title) else { return nil }
        let matches = categories.filter { $0.transactionSymbol == symbol }
        if matches.count == 1 { return matches.first?.id }
        guard matches.isEmpty, symbol == "cup.and.saucer.fill" else { return nil }
        // Some ledgers use one combined category, e.g. "Restoran & Kafe".
        let coffeeWords: Set<String> = ["kahve", "kafe", "coffee", "cafe"]
        let byName = categories.filter {
            !coffeeWords.isDisjoint(with: LedgerCategory.nameKey($0.name).split(whereSeparator: { !$0.isLetter }).map(String.init))
        }
        return byName.count == 1 ? byName.first?.id : nil
    }
    @Environment(\.dismiss) private var dismiss
    @State private var rows: [NativePhotoImportCandidate] = []
    @State private var working = false
    @State private var failed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }
    @State private var readFinished = false
    private var showingResults: Bool { working || failed || readFinished }
    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera) &&
        Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    private func sourceLabel(_ title: LocalizedStringKey, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(skin.accent)
                .frame(width: 32, height: 32)
                .background(skin.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            Text(title)
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
                .foregroundStyle(skin.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .padding(.horizontal, 10)
        .background(skin.paper, in: RoundedRectangle(cornerRadius: 18))
        .kesedarGlass(RoundedRectangle(cornerRadius: 18), skin: skin, interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 18))
    }

    private var sourceButtons: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            if cameraAvailable {
                Button { cameraPresented = true } label: {
                    sourceLabel("Fotoğraf çek", icon: "camera")
                }
                .buttonStyle(KesedarPress(scale: 0.97))
                .accessibilityIdentifier("native-photo-source-camera")
            }
            PhotosPicker(selection: Binding<PhotosPickerItem?>(get: { nil }, set: { item in
                if let item { request = .init(source: .gallery(item)) }
            }), matching: .images) {
                sourceLabel("Galeriden seç", icon: "photo.on.rectangle")
            }
            .buttonStyle(KesedarPress(scale: 0.97))
            .accessibilityIdentifier("native-photo-source-gallery")
        }
        .disabled(working || saving)
    }

    private var sourceMenu: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Fotoğraftan aktar")
                        .font(KesedarHeading.font(.title))
                        .foregroundStyle(skin.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Fotoğraf cihazda okunur.")
                        .font(KesedarTypography.body(.subheadline))
                        .foregroundStyle(skin.soft)
                }
                Spacer(minLength: 8)
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .foregroundStyle(skin.ink)
                        .kesedarGlass(Circle(), skin: skin, interactive: true)
                }
                .buttonStyle(KesedarPress(scale: 0.96))
                .accessibilityLabel("Kapat")
                .accessibilityIdentifier("native-photo-source-close")
            }
            sourceButtons
        }
        .padding(.horizontal, 22)
        .padding(.top, 22)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    var body: some View {
        Group {
            if showingResults { resultView }
            else if typeSize.isAccessibilitySize { ScrollView { sourceMenu } }
            else { sourceMenu }
        }
        .animation(reducedMotion ? nil : KesedarMotion.status, value: working)
        .sensoryFeedback(.success, trigger: resultPulse) { _, _ in UserDefaults.standard.object(forKey: NativeAppearancePrefs.hapticsKey) as? Bool ?? true }
        .sensoryFeedback(.error, trigger: failurePulse) { _, _ in UserDefaults.standard.object(forKey: NativeAppearancePrefs.hapticsKey) as? Bool ?? true }
        .onChange(of: failed) { _, value in if value { failurePulse += 1 } }
        .presentationDetents(showingResults ? [.large] : [typeSize.isAccessibilitySize ? .large : .height(225)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(hasChanges || working || saving)
        .confirmationDialog("Kaydedilmemiş harcamalar var.", isPresented: $confirmReplacement,
                            titleVisibility: .visible) {
            Button("Fotoğrafı değiştir", role: .destructive) {
                if let replacement { applyRows(replacement) }
                replacement = nil
            }
            Button("İncelemeye dön", role: .cancel) { replacement = nil }
        }
        .alert("Kaydedilmemiş harcamalar var.", isPresented: $confirmClose) {
            Button("İncelemeye dön", role: .cancel) {}
            Button("Kapat", role: .destructive) { dismiss() }
        }
        .sheet(item: $editing) { row in
            NativePhotoExpenseEditor(row: row, categories: categories, category: chosenCategories[row.id],
                                     availableCards: availableCards, card: chosenCards[row.id]) { updated, category, card in
                if let index = rows.firstIndex(where: { $0.id == updated.id }) {
                    rows[index] = updated
                    chosenCategories[updated.id] = category
                    chosenCards[updated.id] = card
                    editedIDs.insert(updated.id)
                }
            }
        }
        .alert("İşlem kaydedilemedi", isPresented: $saveFailed) {
            Button("Tamam", role: .cancel) {}
        } message: {
            Text("İşlem değiştirilmedi. Tekrar deneyebilirsin.")
        }
        #if targetEnvironment(simulator)
        .task {
            guard Bundle.main.bundleIdentifier == "local.kesedar.nativewidgetqa", !readFinished else { return }
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--qa-photo-turkish-image") {
                // A synthetic image in the isolated simulator container exercises real Vision.
                await read { try Data(contentsOf: URL.documentsDirectory.appendingPathComponent("QA-Turkish-expense.png")) }
                return
            }
            guard arguments.contains("--qa-photo-review") else { return }
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "dd.MM.yyyy"
            let day = formatter.string(from: .now)
            applyRead(["\(day) QA Market 12,50 TL", "\(day) QA Coffee 19,25 EUR", "\(day) QA Credit + 50,00 TL"])
        }
        #endif
        .fullScreenCover(isPresented: $cameraPresented) {
            NativePhotoCamera { image in
                cameraPresented = false
                if let image { request = .init(source: .camera(image)) }
            }.ignoresSafeArea()
        }
        .task(id: request?.id) {
            guard let request else { return }
            await read {
                switch request.source {
                case .camera(let data): return data
                case .gallery(let item):
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                    return data
                }
            }
        }
    }

    private var reviewable: [NativePhotoImportCandidate] { rows.filter { editableIDs.contains($0.id) } }
    private var excludedCount: Int { rows.count - reviewable.count }

    private var resultView: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if working {
                        statusPanel("Fotoğraf okunuyor", detail: "Fotoğraf cihazda okunur.",
                                    icon: "viewfinder", busy: !reducedMotion)
                    } else {
                        if failed {
                            statusPanel("Görüntü okunamadı.", detail: "Daha net bir fotoğrafla tekrar dene.",
                                        icon: "exclamationmark.circle")
                                .modifier(KesedarErrorShake(phase: reducedMotion ? 0 : CGFloat(failurePulse)))
                                .animation(reducedMotion ? nil : KesedarMotion.shake, value: failurePulse)
                        }
                        if savedCount > 0 {
                            statusPanel(L10n.interpolate("{0} harcama eklendi.", [String(savedCount)]),
                                        detail: "Kayıtların İşlemler’de.", icon: "checkmark.circle.fill")
                                .accessibilityIdentifier("native-photo-saved")
                        }
                        if !reviewable.isEmpty {
                            reviewHeader
                            ForEach(reviewable) { row in resultRow(row) }
                            if excludedCount > 0 { excludedNote }
                            if saveExpenses != nil {
                                Text(verbatim: L10n.text(availableCards.isEmpty ? "Kart veya hesap otomatik bağlanmaz." : "Kartı Düzenle’den seçebilirsin. Hesap otomatik bağlanmaz."))
                                    .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
                                    .padding(.horizontal, 4)
                            }
                        } else if !failed && savedCount == 0 {
                            statusPanel("Harcama bulunamadı.", detail: "Tutarların göründüğü net bir fotoğraf seç.",
                                        icon: "doc.viewfinder")
                            if excludedCount > 0 { excludedNote }
                        }
                        sourceButtons.padding(.top, 2)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 16)
            }
            .background(skin.canvas.ignoresSafeArea())
            .navigationTitle("Fotoğraftan aktar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Kapat") {
                        if hasChanges { confirmClose = true } else { dismiss() }
                    }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if saveExpenses != nil && !editableIDs.isEmpty && !working { saveBar }
            }
        }
    }

    private func statusPanel(_ title: String, detail: String, icon: String, busy: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Group {
                if busy { ProgressView().tint(skin.accent) }
                else { Image(systemName: icon).font(.title2.weight(.medium)).foregroundStyle(skin.accent) }
            }
            .frame(width: 48, height: 48)
            .background(skin.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 15))
            .accessibilityHidden(true)
            Text(verbatim: L10n.text(title)).font(KesedarHeading.font(.title2))
                .foregroundStyle(skin.ink).accessibilityAddTraits(.isHeader)
            Text(verbatim: L10n.text(detail)).font(KesedarTypography.body(.subheadline))
                .foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
        }
        .modifier(KesedarReferencePanel(skin: skin))
        .accessibilityElement(children: .combine)
    }

    private var reviewHeader: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: L10n.text("Harcamaları kontrol et"))
                .font(KesedarHeading.font(.title))
                .foregroundStyle(skin.ink).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if saveExpenses != nil {
                Text(verbatim: L10n.text("Eklemek istediklerini seç. İstersen önce düzenle."))
                    .font(KesedarTypography.body(.subheadline))
                    .foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
                Button {
                    selectedIDs = allSelected ? [] : editableIDs
                } label: {
                    Label(allSelected ? L10n.text("Seçimi temizle") : L10n.text("Tümünü seç"),
                          systemImage: allSelected ? "square" : "checkmark.square")
                        .font(KesedarTypography.body(.subheadline, weight: .semibold))
                        .foregroundStyle(skin.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("native-photo-select-all")
            }
        }
        .padding(.horizontal, 4)
    }

    private var excludedNote: some View {
        Label {
            Text(verbatim: L10n.interpolate("Bu görselde doğrudan eklenemeyen {0} satır var.", [String(excludedCount)]))
                .fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: "info.circle").accessibilityHidden(true) }
            .font(KesedarTypography.body(.footnote)).foregroundStyle(skin.soft)
            .padding(.horizontal, 4)
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
            Button(action: commitSelection) {
                HStack(spacing: 8) {
                    Image(systemName: "plus").accessibilityHidden(true)
                    Text(verbatim: selectedCount == 0 ? L10n.text("Seçilenleri ekle")
                         : L10n.interpolate("{0} harcamayı ekle", [String(selectedCount)]))
                }
                .frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(MobileGlassButton(skin: skin, prominent: true))
            .opacity(selectedCount == 0 || saving ? 0.52 : 1)
            .disabled(selectedCount == 0 || saving)
            .accessibilityIdentifier("native-photo-save-selected")
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .background(.regularMaterial)
    }

    private func resultRow(_ row: NativePhotoImportCandidate) -> some View {
        let selected = selectedIDs.contains(row.id)
        let category = categories.first { $0.id == chosenCategories[row.id] }
        return VStack(alignment: .leading, spacing: 0) {
            if saveExpenses != nil {
                Button {
                    if selected { selectedIDs.remove(row.id) } else { selectedIDs.insert(row.id) }
                } label: {
                    rowSummary(row, category: category, selected: selected)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("native-photo-select-" + row.id.uuidString)
                Divider().padding(.top, 7)
                let actions = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 16))
                actions {
                    Button {
                        editing = row
                    } label: {
                        Label("Düzenle", systemImage: "pencil")
                            .frame(minHeight: 44)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(skin.ink)
                    .accessibilityIdentifier("native-photo-edit-" + row.id.uuidString)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    if let useInExpense { openEntryForm(row, useInExpense) }
                }
                .font(KesedarTypography.body(.subheadline, weight: .semibold))
            } else {
                rowSummary(row, category: category, selected: nil)
                if let useInExpense { openEntryForm(row, useInExpense) }
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 12)
        .padding(.bottom, saveExpenses == nil ? 12 : 2)
        .background(skin.paper, in: RoundedRectangle(cornerRadius: 21))
        .overlay {
            RoundedRectangle(cornerRadius: 21)
                .strokeBorder(selected ? skin.accent : skin.line, lineWidth: selected ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }

    private func openEntryForm(_ row: NativePhotoImportCandidate,
                               _ action: @escaping (NativePhotoImportCandidate, UUID?, String?) -> Void) -> some View {
        Button {
            action(row, chosenCategories[row.id], chosenCards[row.id])
            dismiss()
        } label: {
            Label {
                Text(verbatim: L10n.text("Forma aktar"))
            } icon: {
                Image(systemName: "arrow.forward").accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(skin.accent)
        .accessibilityLabel(L10n.text("Harcama formuna aktar"))
    }

    private func rowSummary(_ row: NativePhotoImportCandidate, category: LedgerCategory?, selected: Bool?) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: category?.transactionSymbol ?? "receipt")
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(skin.accent)
                .frame(width: 40, height: 40)
                .background(skin.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: row.title).font(KesedarTypography.body(.subheadline, weight: .semibold))
                    .foregroundStyle(skin.ink).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: NativeCurrency.display(row.minor, row.currency))
                    .font(KesedarHeading.font(.title3)).foregroundStyle(skin.ink)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.date, style: .date)
                    if let category { Text(verbatim: category.name) }
                    if let card = chosenCards[row.id] { Label(card, systemImage: "creditcard") }
                }
                .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            }
            Spacer(minLength: 3)
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 23, weight: .medium))
                    .foregroundStyle(selected ? skin.accent : skin.soft)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func commitSelection() {
        guard let saveExpenses, !saving, !working, selectedCount > 0 else { return }
        let savingIDs = selectedIDs.intersection(editableIDs)
        let batch = rows.filter { savingIDs.contains($0.id) }.map { row in
            Entry(title: row.title, cents: row.minor, date: row.date, income: false,
                  card: row.currency == NativeCurrency.primary ? chosenCards[row.id] : nil,
                  categoryID: chosenCategories[row.id], currencyCode: row.currency == NativeCurrency.primary ? nil : row.currency)
        }
        guard !batch.isEmpty else { return }
        saving = true
        defer { saving = false }
        do {
            try saveExpenses(batch)
            savedCount += batch.count
            rows.removeAll { savingIDs.contains($0.id) }
            selectedIDs.subtract(savingIDs)
            editableIDs.subtract(savingIDs)
            editedIDs.subtract(savingIDs)
            for id in savingIDs {
                chosenCategories[id] = nil
                chosenCards[id] = nil
            }
            keepUnsavedRows = !editableIDs.isEmpty
            resultPulse += 1
        } catch { saveFailed = true }
    }

    private func applyRead(_ found: [String]) {
        let parsed = NativePhotoImportParser.parse(found.joined(separator: "\n"))
        if !editableIDs.isEmpty && Self.editableRows(in: parsed).isEmpty {
            failed = true
            return
        }
        if hasChanges {
            replacement = parsed
            confirmReplacement = true
        } else {
            applyRows(parsed)
        }
    }

    private func applyRows(_ parsed: [NativePhotoImportCandidate]) {
        readFinished = true
        rows = parsed
        selectedIDs = []; chosenCategories = [:]; chosenCards = [:]
        editedIDs = []; keepUnsavedRows = false; savedCount = 0
        editableIDs = Self.editableRows(in: rows)
        for row in rows where editableIDs.contains(row.id) { chosenCategories[row.id] = suggestedCategory(for: row) }
        if !rows.isEmpty { resultPulse += 1 }
    }

    private static func editableRows(in rows: [NativePhotoImportCandidate]) -> Set<UUID> {
        Set(rows.filter {
            $0.sign != "+" && $0.title.range(of: #"\(\s*[0-9]+\s*/\s*[0-9]+\s*\)"#,
                                              options: .regularExpression) == nil
        }.map(\.id))
    }

    @MainActor
    private func read(_ load: () async throws -> Data) async {
        failed = false; working = true
        defer { working = false }
        do {
            let data = try await load()
            try Task.checkCancellation()
            let worker = Task.detached(priority: .userInitiated) { try NativePhotoOCR.readImageData(data) }
            let found = try await withTaskCancellationHandler {
                try await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled else { return }
            applyRead(found)
        } catch { if !Task.isCancelled { failed = true } }
    }
}

private struct NativePhotoCamera: UIViewControllerRepresentable {
    let finish: (Data?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finish: finish) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let finish: (Data?) -> Void
        init(finish: @escaping (Data?) -> Void) { self.finish = finish }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { finish(nil) }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let image = info[.originalImage] as? UIImage else { finish(nil); return }
            let maxDimension = max(image.size.width, image.size.height)
            guard maxDimension > 0 else { finish(nil); return }
            let scale = min(1, 2800 / maxDimension)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let normalized = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            finish(normalized.jpegData(compressionQuality: 0.9))
        }
    }
}

private struct NativePhotoExpenseEditor: View {
    let row: NativePhotoImportCandidate
    let categories: [LedgerCategory]
    let availableCards: [String]
    let apply: (NativePhotoImportCandidate, UUID?, String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var amount: String
    @State private var date: Date
    @State private var currency: String
    @State private var category: UUID?
    @State private var card: String?

    init(row: NativePhotoImportCandidate, categories: [LedgerCategory], category: UUID?,
         availableCards: [String], card: String?,
         apply: @escaping (NativePhotoImportCandidate, UUID?, String?) -> Void) {
        self.row = row; self.categories = categories; self.apply = apply; self.availableCards = availableCards
        _card = State(initialValue: card)
        _title = State(initialValue: row.title)
        let separator = L10n.formattingLocale(for: L10n.currentSelection).decimalSeparator ?? "."
        let displayAmount = NativeCurrency.input(row.minor, row.currency).replacingOccurrences(of: ".", with: separator)
        _amount = State(initialValue: displayAmount)
        _date = State(initialValue: row.date)
        _currency = State(initialValue: row.currency)
        _category = State(initialValue: category)
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var minor: Int64? {
        KesedarInput.cents(amount, .positive, groupingAllowed: false, fractionDigits: NativeCurrency.digits(currency),
                           allowsLiraLabels: false)
    }
    private var validName: Bool {
        !name.isEmpty && name.count <= 150 && name.rangeOfCharacter(from: .controlCharacters) == nil
    }

    @Environment(\.colorScheme) private var scheme
    private var skin: MobileSkin { MobileSkin(dark: scheme == .dark) }

    private func field<Content: View>(_ label: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(KesedarTypography.body(.caption, weight: .semibold))
                .foregroundStyle(skin.soft).accessibilityHidden(true)
            content()
        }
        .padding(.horizontal, 13).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(skin.fill, in: RoundedRectangle(cornerRadius: 13))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(verbatim: L10n.text("Harcama bilgileri"))
                        .font(KesedarHeading.font(.title2)).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 10) {
                        field("İşyeri veya açıklama") {
                            TextField("İşyeri veya açıklama", text: $title)
                                .font(KesedarTypography.body(.body))
                                .accessibilityIdentifier("native-photo-edit-title")
                        }
                        field("Tutar") {
                            TextField("Tutar", text: $amount).keyboardType(.decimalPad)
                                .font(KesedarHeading.font(.title2))
                                .accessibilityIdentifier("native-photo-edit-amount")
                        }
                        NativeCurrencyField(title: "Para birimi", value: $currency, identifier: "native-photo-edit-currency")
                            .frame(minHeight: 44)
                        Divider()
                        DatePicker("Tarih", selection: $date, displayedComponents: .date)
                            .frame(minHeight: 44)
                        Divider()
                        LabeledContent("Kategori") {
                            Picker("Kategori", selection: $category) {
                                Text("Seçim yok").tag(nil as UUID?)
                                ForEach(categories) { item in Text(verbatim: item.name).tag(Optional(item.id)) }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .accessibilityLabel(L10n.text("Kategori"))
                        }
                        .frame(minHeight: 44)
                        if currency == NativeCurrency.primary && !availableCards.isEmpty {
                            Divider()
                            LabeledContent {
                                Picker(L10n.text("Kart"), selection: $card) {
                                    Text(L10n.text("Kart seçilmedi")).tag(nil as String?)
                                    ForEach(availableCards, id: \.self) { name in
                                        Text(verbatim: name).tag(Optional(name))
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .accessibilityIdentifier("native-photo-edit-card")
                                .accessibilityLabel(L10n.text("Kart"))
                            } label: { Text(L10n.text("Kart")) }
                            .frame(minHeight: 44)
                        }
                    }
                    .font(KesedarTypography.body(.subheadline))
                    .modifier(KesedarReferencePanel(skin: skin))
                }
                .padding(18)
            }
            .foregroundStyle(skin.ink)
            .onChange(of: currency) { _, code in if code != NativeCurrency.primary { card = nil } }
            .tint(skin.accent)
            .background(skin.canvas.ignoresSafeArea())
            .navigationTitle("Harcamayı düzenle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Uygula") {
                        guard validName, let minor else { return }
                        let picked = currency == NativeCurrency.primary ? card.flatMap { availableCards.contains($0) ? $0 : nil } : nil
                        apply(.init(id: row.id, title: name, date: date, minor: minor, currency: currency, sign: row.sign), category, picked)
                        dismiss()
                    }
                    .disabled(!validName || minor == nil)
                    .accessibilityIdentifier("native-photo-edit-apply")
                }
            }
        }
    }
}
#endif
