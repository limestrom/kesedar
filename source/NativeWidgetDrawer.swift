import SwiftUI

struct NativeWidgetDrawer: View {
    private enum Page: Equatable { case gallery, catalog, presets, detail(OverviewWidget) }
    private static let recommended: [OverviewWidget] = [
        .classicSpending, .combined, .budget, .favoriteCard, .singleGoal, .categories
    ]

    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var searching: Bool
    @State private var search = ""
    @State private var page: Page = .gallery
    @State private var detailOrigin: Page = .gallery
    @State private var chosenPreset: String?
    @State private var sizes: [OverviewWidget: OverviewSize] = [:]

    let current: [OverviewWidget]
    let preview: (OverviewWidget, OverviewSize) -> AnyView
    let onAdd: (OverviewWidget, OverviewSize) -> Void
    let onPreset: ([(OverviewWidget, OverviewSize)]) -> Void

    private var dark: Bool { scheme == .dark }
    private var skin: MobileSkin { MobileSkin(dark: dark) }
    private var query: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var title: String {
        switch page {
        case .gallery: "Widget ekle"
        case .catalog: "Tüm widget’lar"
        case .presets: "Hazır düzenler"
        case .detail: "Widget önizlemesi"
        }
    }
    private var isBrowsing: Bool { page == .gallery || page == .catalog }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(skin.line).frame(width: 40, height: 4).frame(maxWidth: .infinity).accessibilityHidden(true)
            HStack(spacing: 8) {
                if page != .gallery {
                    Button { goBack() } label: {
                        Image(systemName: "chevron.left").frame(width: 36, height: 44)
                    }.buttonStyle(KesedarPress()).accessibilityLabel("Geri").accessibilityIdentifier("widget-gallery-back")
                }
                Text(L10n.text(title)).font(NativeTypeface.font(5, size: 23, relativeTo: .title2, fallback: .title2.bold()))
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 2)
                Button("Kapat") { dismiss() }.buttonStyle(drawerButton())
            }
            if isBrowsing { searchBar }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    switch page {
                    case .gallery where query.isEmpty: gallery
                    case .gallery, .catalog: catalog
                    case .presets: presets
                    case let .detail(widget): widgetDetail(widget)
                    }
                }.padding(.vertical, 3)
            }.id(pageKey)
                .scrollDismissesKeyboard(.interactively)
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .foregroundStyle(skin.ink).background(skin.canvas.ignoresSafeArea())
    }

    private var pageKey: Int {
        switch page { case .gallery: 0; case .catalog: 1; case .presets: 2; case .detail: 3 }
    }

    private var searchBar: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(skin.soft).accessibilityHidden(true)
            TextField("Widget ara", text: $search, prompt: Text("Widget ara").foregroundStyle(skin.soft))
                .submitLabel(.search).focused($searching).accessibilityIdentifier("reference-widget-search")
            if !search.isEmpty {
                Button { search = "" } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }.buttonStyle(KesedarPress()).foregroundStyle(skin.soft).accessibilityLabel("Aramayı temizle")
            }
        }.padding(.leading, 13).padding(.trailing, search.isEmpty ? 13 : 0)
            .frame(minHeight: 46).background(skin.paper, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(skin.line).allowsHitTesting(false))
    }

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 13) {
            heading("Önerilen")
            widgetList(Self.recommended)
            VStack(spacing: 0) {
                navigationRow("Tüm widget’lar", icon: "square.grid.2x2", id: "widget-gallery-all") { open(.catalog) }
                Divider().padding(.leading, 48)
                navigationRow("Hazır düzenler", icon: "rectangle.3.group", id: "widget-gallery-presets") { open(.presets) }
            }.background(skin.paper, in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private var catalog: some View {
        let matched = WidgetReference.catalog.filter { widget in
            query.isEmpty || normalized(L10n.text(widget.reference.title) + " " + L10n.text(widget.reference.explanation) + " " + L10n.text(widget.reference.category) + " " + widget.reference.title)
                .contains(normalized(query))
        }
        return Group {
            if matched.isEmpty {
                Text("Bu aramaya uyan widget yok.").foregroundStyle(skin.soft).padding(.vertical, 10)
            }
            if !query.isEmpty {
                heading("Arama sonuçları")
                widgetList(matched)
            } else {
                ForEach(WidgetReference.categories.dropFirst(), id: \.self) { category in
                    let rows = matched.filter { $0.reference.category == category }
                    if !rows.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            heading(category)
                            widgetList(rows)
                        }
                    }
                }
            }
        }
    }

    private func normalized(_ text: String) -> String {
        let locale = Locale(identifier: "tr_TR")
        return text.lowercased(with: locale).folding(options: [.diacriticInsensitive], locale: locale)
            .replacingOccurrences(of: "ı", with: "i")
    }

    private func widgetList(_ widgets: [OverviewWidget]) -> some View {
        VStack(spacing: 0) {
            ForEach(widgets) { widget in
                if widget != widgets.first { Divider().padding(.leading, 52) }
                let isAdded = current.contains(widget)
                let paint = WidgetPaint.overview(widget, dark: dark)
                Button {
                    detailOrigin = page
                    open(.detail(widget))
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: icon(widget.reference.category))
                            .font(.system(size: 14, weight: .semibold)).frame(width: 31, height: 31)
                            .foregroundStyle(paint.accent)
                            .background(paint.background,
                                        in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityHidden(true)
                        Text(L10n.text(widget.reference.title)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 5)
                        Image(systemName: isAdded ? "checkmark" : "chevron.right")
                            .font(KesedarTypography.body(.caption, weight: .semibold)).foregroundStyle(isAdded ? skin.accent : skin.soft)
                            .accessibilityHidden(true)
                    }.padding(.horizontal, 11).padding(.vertical, 7)
                        .frame(minHeight: 45).contentShape(Rectangle())
                }.buttonStyle(KesedarPress(scale: 0.985))
                    .accessibilityValue(isAdded ? "Ana ekrana eklendi" : "")
                    .accessibilityIdentifier("widget-gallery-row-" + widget.rawValue)
            }
        }.background(skin.paper, in: RoundedRectangle(cornerRadius: 16))
    }

    private func icon(_ category: String) -> String {
        switch category {
        case "Kartlar ve hesaplar": "creditcard"
        case "Birikim ve hedefler": "flag"
        case "Taksitler": "calendar"
        case "Analizler": "chart.bar"
        case "Hızlı işlemler": "bolt"
        default: "chart.pie"
        }
    }

    private func navigationRow(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(skin.accent)
                    .frame(width: 27).accessibilityHidden(true)
                Text(L10n.text(title)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                Spacer(minLength: 5)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(skin.soft).accessibilityHidden(true)
            }.padding(.horizontal, 11).frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(KesedarPress(scale: 0.985))
            .accessibilityIdentifier(id)
    }

    private func open(_ next: Page) {
        searching = false
        page = next
    }

    private func goBack() {
        switch page {
        case .detail: open(detailOrigin)
        case .presets:
            if chosenPreset != nil { chosenPreset = nil } else { open(.gallery) }
        case .catalog: search = ""; open(.gallery)
        case .gallery: break
        }
    }

    private func heading(_ text: String) -> some View {
        Text(L10n.text(text)).font(KesedarTypography.body(.headline)).accessibilityAddTraits(.isHeader)
    }

    private func widgetDetail(_ widget: OverviewWidget) -> some View {
        let ref = widget.reference
        let size = sizes[widget] ?? ref.defaultSize
        let added = current.contains(widget)
        return VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 5) {
                heading(ref.title)
                Text(L10n.text(ref.explanation)).font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
            }
            Group {
                if size == .small && !typeSize.isAccessibilitySize {
                    EqualWidgetColumns {
                        preview(widget, size)
                        Color.clear.frame(height: 0)
                    }
                } else {
                    preview(widget, size).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.allowsHitTesting(false).accessibilityHidden(true)
            if ref.sizes.count > 1 {
                heading("Boyut")
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 7) { sizeButtons(ref.sizes, active: size, widget: widget) }
                    VStack(alignment: .leading, spacing: 7) { sizeButtons(ref.sizes, active: size, widget: widget) }
                }
            }
            Button(L10n.text(added ? "Zaten ana ekranda" : "Widget’ı ekle")) { onAdd(widget, size) }
                .buttonStyle(drawerButton(primary: !added)).disabled(added)
                .accessibilityIdentifier("widget-gallery-add")
        }
    }

    private func sizeButtons(_ options: [OverviewSize], active: OverviewSize, widget: OverviewWidget) -> some View {
        ForEach(options) { option in
            Button(L10n.text(option.label)) {
                withAnimation(reducedMotion ? nil : KesedarMotion.settle) { sizes[widget] = option }
            }.buttonStyle(drawerButton(selected: option == active))
                .accessibilityAddTraits(option == active ? .isSelected : [])
                .accessibilityIdentifier("widget-gallery-size-" + option.rawValue)
        }
    }

    private var presets: some View {
        VStack(alignment: .leading, spacing: 11) {
            if let preset = WidgetReference.presets.first(where: { $0.name == chosenPreset }) {
                VStack(alignment: .leading, spacing: 10) {
                    heading(preset.name)
                    if preset.cards.isEmpty {
                        Text("Bu düzen widget içermez.").font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                    } else {
                        ForEach(preset.cards, id: \.0) { pair in
                            Label(L10n.text(pair.0.reference.title), systemImage: icon(pair.0.reference.category))
                                .font(KesedarTypography.body(.subheadline))
                        }
                    }
                    Text("Bu düzen mevcut widget diziliminin yerini alır.")
                        .font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { presetActions(preset.cards) }
                        VStack(alignment: .leading, spacing: 8) { presetActions(preset.cards) }
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(skin.paper, in: RoundedRectangle(cornerRadius: 16))
            } else {
                Text("Bir düzen seç, hangi widget’ların geleceğini önceden gör.")
                    .font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
                VStack(spacing: 0) {
                    ForEach(WidgetReference.presets, id: \.name) { preset in
                        if preset.name != WidgetReference.presets.first?.name { Divider().padding(.leading, 48) }
                        navigationRow(preset.name, icon: "rectangle.3.group", id: "widget-gallery-preset-" + preset.name) {
                            chosenPreset = preset.name
                        }
                    }
                }.background(skin.paper, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    @ViewBuilder private func presetActions(_ cards: [(OverviewWidget, OverviewSize)]) -> some View {
        Button("Vazgeç") { chosenPreset = nil }.buttonStyle(drawerButton())
        Button("Düzeni uygula") { onPreset(cards); chosenPreset = nil }.buttonStyle(drawerButton(primary: true))
    }

    private func drawerButton(primary: Bool = false, selected: Bool = false) -> ReferenceDrawerButton {
        ReferenceDrawerButton(top: primary, selected: selected, backdrop: skin.canvas,
                              surface: skin.paper, ink: skin.ink, line: skin.line)
    }
}

private struct ReferenceDrawerButton: ButtonStyle {
    var top: Bool
    var selected: Bool
    var backdrop: Color
    var surface: Color
    var ink: Color
    var line: Color
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var colorScheme
    private var actionAccent: Color { MobileSkin(dark: colorScheme == .dark).accent }
    private var actionInk: Color { MobileSkin(dark: colorScheme == .dark).paper }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(KesedarTypography.bodyFixed(14, weight: top || selected ? .bold : .medium))
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.center)
            .padding(.horizontal, 14).frame(minHeight: 44)
            .foregroundStyle(top || selected ? actionInk : ink)
            .background(top || selected ? actionAccent : surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(top || selected ? actionAccent : line))
            .opacity(configuration.isPressed ? 0.72 : 1)
    }
}
