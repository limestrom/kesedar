import SwiftUI
import UniformTypeIdentifiers

private let kesedarWorkbookType = UTType(filenameExtension: "xlsx") ?? UTType("org.openxmlformats.spreadsheetml.sheet")!

private struct KesedarWorkbookFile: FileDocument {
    static var readableContentTypes: [UTType] { [kesedarWorkbookType] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else { throw BackupError.format }
        self.bytes = bytes
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

struct NativeDataExportScreen: View {
    let snapshot: NativeSnapshot
    let onBackup: () -> Void
    @State private var workbook: KesedarWorkbookFile?
    @State private var showingExporter = false
    @State private var confirmPlainExport = false
    @State private var busy = false
    @State private var notice = ""

    var body: some View {
        Form {
            Section {
                Button("Excel dosyası oluştur", systemImage: "tablecells") { confirmPlainExport = true }
                    .disabled(busy).accessibilityIdentifier("native-export-excel")
                if busy { ProgressView("Excel hazırlanıyor…") }
            } header: { Text("Aylık Excel raporu") } footer: {
                Text("Tüm işlemler tek dosyada, aylar ayrı sekmelerde. Taksitler ait oldukları ayda görünür. Excel parola korumalı değildir.")
            }
            Section {
                Button("Şifreli yedek oluştur", systemImage: "lock", action: onBackup)
                    .disabled(busy).accessibilityIdentifier("native-export-encrypted")
            } header: { Text("Tam yedek") } footer: {
                Text("İşlemlerle birlikte ayarlar ve widget düzeni de saklanır. Dosyalar’dan iCloud Drive’ı seçebilirsin.")
            }
            if !notice.isEmpty { Text(L10n.text(notice)).accessibilityAddTraits(.updatesFrequently) }
        }
        .navigationTitle("Dışa aktar").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        .alert(L10n.text("Şifresiz Excel dışa aktarılsın mı?"), isPresented: $confirmPlainExport) {
            Button(L10n.text("Şifresiz Excel oluştur"), action: export)
            Button(L10n.text("İptal"), role: .cancel) { workbook = nil }
        } message: {
            Text(L10n.text("Excel’i açabilen herkes finans verilerini okuyabilir. Güvenli aktarım için şifreli yedek kullan."))
        }
        .fileExporter(isPresented: $showingExporter, document: workbook, contentType: kesedarWorkbookType,
                      defaultFilename: "Kesedar-" + Date.now.formatted(.iso8601.year().month().day().dateSeparator(.dash))) { result in
            workbook = nil
            if case .success = result { notice = "Excel dosyası kaydedildi." }
            if case .failure = result { notice = "Excel dosyası kaydedilemedi." }
        }
        .onChange(of: showingExporter) { _, visible in
            if !visible { workbook = nil }
        }
    }

    private func export() {
        busy = true
        notice = ""
        let captured = snapshot
        Task {
            defer { busy = false }
            do {
                let bytes = try await Task.detached(priority: .userInitiated) {
                    try KesedarExcel.workbook(captured)
                }.value
                workbook = KesedarWorkbookFile(bytes: bytes)
                showingExporter = true
            } catch {
                notice = "Excel dosyası oluşturulamadı. Verilerin değiştirilmedi."
            }
        }
    }
}
