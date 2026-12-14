import Foundation

/// Transaction workbook. This is a readable report, not the restorable backup format.
enum KesedarExcel {
    private typealias Row = [Cell]
    private enum Cell {
        case text(String), money(Int64), amount(Int64, String), integer(Int), date(Date)
    }

    private struct Month: Hashable, Comparable {
        let start: Date
        static func < (lhs: Month, rhs: Month) -> Bool { lhs.start < rhs.start }
    }

    private struct Posting {
        let entry: Entry
        let date: Date
        let amount: Int64
        let part: Int
        let count: Int
    }

    private enum Kind: String {
        case expense = "Harcama", income = "Gelir", investment = "Yatırım", payment = "Kart ödemesi", refund = "Kart iadesi"
        case transfer = "ATM’den nakit çekme", adjustment = "Nakit bakiye düzeltmesi", topUp = "Nakit ekleme"
        static func label(_ entry: Entry) -> String { entry.walletMovement?.title ?? Kind(entry).rawValue }
        init(_ entry: Entry) {
            switch entry.walletMovement {
            case .atmWithdrawal: self = .transfer
            case .cashTopUp: self = .topUp
            case .countSurplus: self = .adjustment
            case .countShortage: self = .expense
            case nil: self = entry.income ? .income : entry.isInvestment ? .investment : entry.isCardPayment ? .payment : entry.isCardRefund ? .refund : .expense
            }
        }
    }

    static func workbook(_ snapshot: NativeSnapshot, calendar: Calendar = .current) throws -> Data {
        try snapshot.validate()
        let appCalendar = calendar
        let categories = Dictionary(snapshot.categories.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let accounts = Dictionary((snapshot.bankAccounts ?? []).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let months = DateFormatter()
        months.locale = L10n.formattingLocale(for: L10n.currentSelection)
        months.calendar = appCalendar
        months.timeZone = appCalendar.timeZone
        months.dateFormat = "MMMM yyyy"

        let periodDay = snapshot.periodStartDay ?? 1
        let shortDate = DateFormatter()
        shortDate.locale = Locale(identifier: "en_US_POSIX")
        shortDate.calendar = appCalendar
        shortDate.timeZone = appCalendar.timeZone
        shortDate.dateFormat = "yyyy-MM-dd"
        func monthName(_ m: Month) -> String {
            guard periodDay != 1 else { return months.string(from: m.start).capitalized(with: months.locale) }
            let end = FinancePeriod.end(m.start, day: periodDay, calendar: appCalendar)
            let lastDay = appCalendar.date(byAdding: .day, value: -1, to: end) ?? m.start
            return shortDate.string(from: m.start) + " – " + shortDate.string(from: lastDay)
        }
        let periodHeader = periodDay == 1 ? "Ay" : "Dönem"
        var grouped: [Month: [Posting]] = [:]
        for e in snapshot.entries {
            let count = InstallmentSchedule.count(e)
            for part in 0..<count {
                guard let date = InstallmentSchedule.postingDate(e, index: part, calendar: appCalendar)
                else { throw BackupError.format }
                let start = FinancePeriod.start(date, day: periodDay, calendar: appCalendar)
                grouped[Month(start: start), default: []].append(.init(entry: e, date: date,
                    amount: InstallmentSchedule.amount(e, index: part), part: part + 1, count: count))
            }
        }
        var package = Zip()
        var sheetNames: [String] = []
        func addSheet(_ title: String, header: [String], widths: [Int], rows: [Row]) throws {
            let clean = L10n.text(title).map { "[]:/\\?*".contains($0) ? "_" : String($0) }.joined()
                .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            let base = clean.isEmpty ? "Sheet" : clean
            var name = String(base.prefix(31))
            var suffix = 2
            while sheetNames.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) {
                let end = " " + String(suffix)
                name = String(base.prefix(31 - end.count)) + end
                suffix += 1
            }
            sheetNames.append(name)
            try package.add("xl/worksheets/sheet\(sheetNames.count).xml", sheet(header: header.map { L10n.text($0) }, widths: widths, rows: rows, calendar: appCalendar))
        }
        let sorted = grouped.keys.sorted()
        let hasForeign = snapshot.entries.contains { !$0.isPrimaryCurrency }
        let monthlySummary: [Row] = sorted.compactMap { key in
            var sums: [Kind: Int64] = [:]
            let values = grouped[key, default: []].filter { $0.entry.isPrimaryCurrency }
            guard !values.isEmpty else { return nil }
            for value in values { sums[Kind(value.entry), default: 0] += value.amount }
            let income = sums[.income, default: 0], expense = sums[.expense, default: 0], investing = sums[.investment, default: 0]
            return [.text(monthName(key)), .integer(values.count), .money(expense), .money(income), .money(investing),
                    .money(sums[.payment, default: 0]), .money(income - expense - investing)]
        }
        try addSheet("Aylık özet", header: [periodHeader, "İşlem sayısı", "Harcama (TL)", "Gelir (TL)", "Yatırım (TL)",
                    "Kart ödemesi (TL)", "Net kalan (TL)"], widths: [23,18,23,23,23,23,23], rows: monthlySummary)
        if hasForeign {
            let currencyRows: [Row] = sorted.flatMap { key in
                let postings = grouped[key, default: []].map { posting -> Entry in
                    var row = posting.entry; row.cents = posting.amount; return row
                }
                return NativeCurrency.totals(postings).map { row -> Row in
                    [.text(monthName(key)), .text(row.id), .amount(row.spending, row.id),
                     .amount(row.income, row.id), .amount(row.investing, row.id), .amount(row.net, row.id)]
                }
            }
            try addSheet("Para birimi özeti", header: [periodHeader, "Para birimi", "Harcama", "Gelir", "Yatırım", "Net kalan"],
                         widths: [24, 18, 22, 22, 22, 22], rows: currencyRows)
        }
        try addSheet("Okuma kılavuzu", header: ["Bölüm", "Açıklama"], widths: [25,120], rows: [
            [.text(L10n.text("Aylık özet")), .text(L10n.text(hasForeign ? "Aylık özet yalnızca TL’dir. Dövizli toplamlar için Para birimi özeti sekmesine bak." : "Taksitler kendi ayına paylaştırılır. Kart ödemeleri harcamaya ikinci kez eklenmez."))],
            [.text(L10n.text("Aylık sekmeler")), .text(L10n.text(hasForeign ? "Para birimi sütununu kullan. Farklı para birimlerini toplama." : "Her işlem ve taksit, ayına ait sekmede yer alır. Tutarlar Türk lirasıdır."))],
            [.text(L10n.text("Tüm kayıtlar")), .text(L10n.text("Girilen her özgün kayıt burada bir kez bulunur. Aylık sekmelerle birlikte toplanmamalıdır."))],
            [.text(L10n.text("Yedekleme")), .text(L10n.text("Excel şifreli değildir. Cihaza geri yükleme için Kesedar şifreli yedek dosyasını kullan."))],
        ] + (periodDay == 1 ? [] : [[.text(L10n.text("Dönem")), .text(L10n.text("Sekmeler, Kesedar’da seçili hesap dönemine göre ayrılır."))]]))
        let headers = ["Tarih", "İşlem", "Tür", "Kategori", "Kart", "Hesap", hasForeign ? "Tutar" : "Tutar (TL)", "Taksit", "İşlem notu", "Kayıt ID"]
            + (hasForeign ? ["Para birimi"] : [])
        let widths = [15,34,20,24,18,25,20,13,42,40] + (hasForeign ? [18] : [])
        func transaction(_ e: Entry, date: Date, cents: Int64, part: String) -> Row {
            let source = e.cashAccountID.flatMap { accounts[$0] } ?? ""
            let destination = e.receivingAccountID.flatMap { accounts[$0] }
            return [Cell.date(date), .text(e.title), .text(L10n.text(Kind.label(e))),
             .text(e.categoryID.flatMap { categories[$0] } ?? ""), .text(e.card ?? ""),
             .text(destination.map { source + " → " + $0 } ?? source), hasForeign ? .amount(cents, e.currency) : .money(cents), .text(part),
             .text(e.note ?? ""), .text(e.id.uuidString)] + (hasForeign ? [.text(e.currency)] : [])
        }
        func rowOrder(_ lhs: Entry, _ rhs: Entry) -> Bool {
            lhs.date == rhs.date ? lhs.id.uuidString < rhs.id.uuidString : lhs.date < rhs.date
        }
        try addSheet("Tüm kayıtlar", header: headers, widths: widths, rows: snapshot.entries.sorted(by: rowOrder).map { e in
            let count = InstallmentSchedule.count(e)
            return transaction(e, date: e.date, cents: e.cents, part: count > 1 ? L10n.interpolate("{0} taksit", [String(count)]) : "")
        })
        for key in sorted {
            let values = grouped.removeValue(forKey: key) ?? []
            let rows = values.sorted { lhs, rhs in
                lhs.date == rhs.date ? lhs.entry.id.uuidString < rhs.entry.id.uuidString : lhs.date < rhs.date
            }.map { p in
                transaction(p.entry, date: p.date, cents: p.amount, part: p.count > 1 ? "\(p.part)/\(p.count)" : "")
            }
            try addSheet(monthName(key), header: headers, widths: widths, rows: rows)
        }

        // Preserve the established transaction sheets; settings and balances are
        // exported separately and never merged across currencies.
        let configuredBudgets = snapshot.overviewOptions?.configuredBudgets ?? [:]
        if !configuredBudgets.isEmpty {
            let budgetRows: [Row] = configuredBudgets.keys.sorted().map { code in
                let budget = configuredBudgets[code] ?? NativeAssignedBudget()
                let favorite = snapshot.overviewOptions?.budgetCategory(for: code).flatMap { categories[$0] } ?? ""
                return [.text(code), budget.monthly.map { .amount($0, code) } ?? .text(""),
                        .text(budget.category == nil ? "" : favorite),
                        budget.category.map { .amount($0, code) } ?? .text("")]
            }
            try addSheet("Bütçe ayarları", header: ["Para birimi", "Aylık bütçe", "Kategori", "Kategori bütçesi"],
                         widths: [18,24,30,24], rows: budgetRows)
        }
        if let bankRecords = snapshot.bankAccounts, !bankRecords.isEmpty {
            let asOf = Date.now
            let bankRows: [Row] = bankRecords.map { account in
                let code = account.currency
                let current = account.balance(entries: snapshot.entries, now: asOf, calendar: appCalendar)
                return [.text(account.name), .text(code), .date(account.openingDate),
                        account.opening.map { .amount($0, code) } ?? .text(""), .date(asOf),
                        current.map { .amount($0, code) } ?? .text("")]
            }
            try addSheet("Banka hesapları", header: ["Hesap adı", "Para birimi", "Bakiye tarihi", "Başlangıç bakiyesi", "Rapor tarihi", "Güncel bakiye"],
                         widths: [28,18,18,24,18,24], rows: bankRows)
        }

        let names = sheetNames.enumerated().map { i, name in
            #"<sheet name="\#(escape(name))" sheetId="\#(i+1)" r:id="rId\#(i+1)"/>"#
        }.joined()
        let types = sheetNames.indices.map { i in
            #"<Override PartName="/xl/worksheets/sheet\#(i+1).xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>"#
        }.joined()
        let relationships = sheetNames.indices.map { i in
            #"<Relationship Id="rId\#(i+1)" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet\#(i+1).xml"/>"#
        }.joined()
        try package.add("[Content_Types].xml", header + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>"# + types + "</Types>")
        try package.add("_rels/.rels", header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#)
        try package.add("xl/workbook.xml", header + #"<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>"# + names + "</sheets></workbook>")
        try package.add("xl/_rels/workbook.xml.rels", header + #"<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">"# + relationships + #"<Relationship Id="rIdStyle" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>"#)
        try package.add("xl/styles.xml", styles)
        return try package.finish()
    }

    private static let header = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#

    private static func escape(_ input: String) -> String {
        // Disallow invalid XML control characters; text never becomes an Excel formula.
        let allowed = input.unicodeScalars.filter { unit in
            let n = unit.value
            return n == 9 || n == 10 || n == 13 || (n >= 32 && n <= 0xD7FF) || (n >= 0xE000 && n <= 0xFFFD) || n >= 0x10000
        }
        return String(String.UnicodeScalarView(allowed))
            .replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static func sheet(header titles: [String], widths: [Int], rows: [Row], calendar: Calendar) -> String {
        let end = String(UnicodeScalar(64 + titles.count)!)
        var out = header + #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><dimension ref="A1:\#(end)\#(rows.count+1)"/><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols>"#
        for (i, width) in widths.enumerated() {
            out += #"<col min="\#(i+1)" max="\#(i+1)" width="\#(width)" customWidth="1"/>"#
        }
        out += "</cols><sheetData>"
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let epoch = gregorian.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        func append(_ row: Row, index: Int) {
            out += #"<row r="\#(index)">"#
            for (column, cell) in row.enumerated() {
                let ref = String(UnicodeScalar(65 + column)!) + String(index)
                switch cell {
                case .text(let value):
                    out += #"<c r="\#(ref)" s="\#(index == 1 ? 1 : 0)" t="inlineStr"><is><t xml:space="preserve">\#(escape(value))</t></is></c>"#
                case .money(let cents):
                    let sign = cents < 0 ? "-" : ""
                    let abs = cents.magnitude, fraction = abs % 100
                    let formatted = sign + String(abs / 100) + "." + (fraction < 10 ? "0" : "") + String(fraction)
                    out += #"<c r="\#(ref)" s="2"><v>\#(formatted)</v></c>"#
                case .amount(let minor, let code):
                    let scale = UInt64(NativeCurrency.scale(code))
                    let magnitude = minor.magnitude
                    let sign = minor < 0 ? "-" : ""
                    let digits = NativeCurrency.digits(code)
                    let fraction = String(magnitude % scale)
                    let adjusted = digits == 0 ? "" : "." + String(repeating: "0", count: digits - fraction.count) + fraction
                    let style = digits == 2 ? " s=\"2\"" : ""
                    out += #"<c r="\#(ref)"\#(style)><v>\#(sign)\#(magnitude / scale)\#(adjusted)</v></c>"#
                case .integer(let value):
                    out += #"<c r="\#(ref)"><v>\#(value)</v></c>"#
                case .date(let date):
                    let serial = gregorian.dateComponents([.day], from: epoch, to: gregorian.startOfDay(for: date)).day ?? 0
                    out += #"<c r="\#(ref)" s="3"><v>\#(serial)</v></c>"#
                }
            }
            out += "</row>"
        }
        append(titles.map(Cell.text), index: 1)
        for (i, row) in rows.enumerated() { append(row, index: i+2) }
        return out + "</sheetData>" + #"<autoFilter ref="A1:\#(end)\#(rows.count+1)"/>"# + "</worksheet>"
    }

    private static let styles = header + #"<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="1"><numFmt numFmtId="164" formatCode="dd.mm.yyyy"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF356449"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="4"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/><xf numFmtId="4" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>"#

    private struct Zip {
        private var bytes = Data()
        private var directory = Data()
        private var count: UInt16 = 0
        private static let crcTable: [UInt32] = (0..<256).map { index in
            (0..<8).reduce(UInt32(index)) { c, _ in (c & 1) == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        }

        mutating func add(_ path: String, _ xml: String) throws {
            let name = Data(path.utf8), data = Data(xml.utf8)
            // Keep the offline exporter within a practical iPhone memory budget.
            guard count < UInt16.max, bytes.count + data.count < 128 * 1024 * 1024,
                  bytes.count <= Int(UInt32.max), data.count <= Int(UInt32.max), name.count <= UInt16.max else { throw BackupError.format }
            let size = UInt32(data.count), offset = UInt32(bytes.count), length = UInt16(name.count)
            let crc = data.reduce(UInt32.max) { c, unit in Self.crcTable[Int((c ^ UInt32(unit)) & 255)] ^ (c >> 8) } ^ UInt32.max
            bytes.le(UInt32(0x04034b50)); bytes.le(UInt16(20)); bytes.le(UInt16(0x800)); bytes.le(UInt16(0))
            bytes.le(UInt16(0)); bytes.le(UInt16(33)); bytes.le(crc); bytes.le(size); bytes.le(size)
            bytes.le(length); bytes.le(UInt16(0)); bytes.append(name); bytes.append(data)
            directory.le(UInt32(0x02014b50)); directory.le(UInt16(20)); directory.le(UInt16(20)); directory.le(UInt16(0x800))
            directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(33))
            directory.le(crc); directory.le(size); directory.le(size); directory.le(length)
            for _ in 0..<4 { directory.le(UInt16(0)) }
            directory.le(UInt32(0)); directory.le(offset); directory.append(name)
            count += 1
        }

        mutating func finish() throws -> Data {
            guard bytes.count <= Int(UInt32.max), directory.count <= Int(UInt32.max) else { throw BackupError.format }
            let offset = UInt32(bytes.count)
            bytes.append(directory)
            bytes.le(UInt32(0x06054b50)); bytes.le(UInt16(0)); bytes.le(UInt16(0))
            bytes.le(count); bytes.le(count); bytes.le(UInt32(directory.count)); bytes.le(offset); bytes.le(UInt16(0))
            return bytes
        }
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ n: T) {
        var value = n.littleEndian
        Swift.withUnsafeBytes(of: &value) { append(contentsOf: $0) }
    }
}
