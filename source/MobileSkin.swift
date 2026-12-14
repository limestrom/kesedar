import SwiftUI

struct MobileSkin {
    let dark: Bool
    var canvas: Color { WidgetPaint.color(dark ? 0x000000 : 0xF4F4F1) }
    var paper: Color { WidgetPaint.color(dark ? 0x121316 : 0xFFFFFF) }
    var ink: Color { WidgetPaint.color(dark ? 0xF4F5F6 : 0x101214) }
    var inactiveTab: Color { WidgetPaint.color(dark ? 0xA5ADBA : 0x515A68) }
    var soft: Color { WidgetPaint.color(dark ? 0xA0A8B3 : 0x5D646D) }
    var accent: Color { WidgetPaint.color(dark ? 0x9BC7A1 : 0x356449) }
    var fill: Color { WidgetPaint.color(dark ? 0x1C1E22 : 0xECECE8) }
    var blue: Color { WidgetPaint.color(dark ? 0x8BAEF7 : 0x3D6BE0) }
    var positive: Color { WidgetPaint.color(dark ? 0x5CC4B8 : 0x0B6B63) }
    var line: Color { WidgetPaint.color(dark ? 0x25262A : 0xE0E1DD) }
}

struct KesedarReferencePanel: ViewModifier {
    let skin: MobileSkin
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        content.padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(skin.paper, in: shape)
            .overlay { shape.strokeBorder(skin.line.opacity(skin.dark ? 0.9 : 0.55)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(skin.dark ? 0 : 0.055), radius: 13, y: 5)
    }
}

struct KesedarReferenceTabs: View {
    let leading: String
    let trailing: String
    @Binding var second: Bool
    let skin: MobileSkin
    let id: String
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        stack {
            item(leading, active: !second, value: false)
            item(trailing, active: second, value: true)
        }
        .padding(4)
        .background(skin.fill, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(id)
    }
    private func item(_ title: String, active: Bool, value: Bool) -> some View {
        Button { second = value } label: {
            Text(L10n.text(title)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                .foregroundStyle(active ? skin.ink : skin.inactiveTab)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 5)
                .background(active ? skin.paper : .clear, in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier(id + (value ? "-second" : "-first"))
    }
}

enum KesedarHeading {
    static func font(_ style: Font.TextStyle = .title2, weight: Font.Weight = .semibold) -> Font {
        KesedarTypography.heading(style, weight: weight)
    }
}

struct KesedarDashboardSection<Content: View>: View {
    let skin: MobileSkin
    private let content: Content

    init(skin: MobileSkin, @ViewBuilder content: () -> Content) {
        self.skin = skin
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle().fill(skin.line).frame(height: 1).accessibilityHidden(true)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(skin.ink)
    }
}

struct KesedarDashboardDisclosure<Content: View>: View {
    let title: String
    let symbol: String
    let id: String
    let skin: MobileSkin
    let content: () -> Content
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reduceMotion: Bool { systemReducedMotion || localReducedMotion }

    var body: some View {
        KesedarDashboardSection(skin: skin) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: symbol).font(.subheadline).foregroundStyle(skin.accent).accessibilityHidden(true)
                    Text(L10n.text(title)).font(KesedarHeading.font(.title3))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(KesedarTypography.body(.caption, weight: .semibold)).foregroundStyle(skin.soft).accessibilityHidden(true)
                }
                .foregroundStyle(skin.ink).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(KesedarPress(scale: 0.99))
            .accessibilityLabel(L10n.text(title)).accessibilityValue(expanded ? "Açık" : "Kapalı")
            .accessibilityIdentifier(id)
            if expanded {
                VStack(alignment: .leading, spacing: 14) { content() }.padding(.bottom, 8)
            }
        }
    }
}

enum KesedarMotion {
    static let glide = Animation.spring(response: 0.49, dampingFraction: 0.72)
    static let settle = Animation.spring(response: 0.43, dampingFraction: 0.79)
    static let tap = Animation.spring(response: 0.26, dampingFraction: 0.78)
    static let pressIn = Animation.easeOut(duration: 0.075)
    static let focus = Animation.easeOut(duration: 0.15)
    static let detail = Animation.spring(response: 0.29, dampingFraction: 0.88)
    static let openExpensePanel = Animation.timingCurve(0.22, 0.72, 0.24, 1.0, duration: 0.46)
    static let dismissPanel = Animation.easeOut(duration: 0.19)
    static let progress = Animation.timingCurve(0.20, 0.70, 0.30, 1, duration: 0.34)
    static let status = Animation.easeOut(duration: 0.18)
    static let shake = Animation.linear(duration: 0.26)

    static func press(_ down: Bool, reduced: Bool) -> Animation? {
        reduced ? nil : down ? pressIn : tap
    }
}

struct KesedarPress: ButtonStyle {
    var scale: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reducedMotion ? scale : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(KesedarMotion.press(configuration.isPressed, reduced: reducedMotion), value: configuration.isPressed)
    }
}

private struct KesedarReveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    @State private var ready = false
    var index: Int
    var axis: Axis? = nil

    func body(content: Content) -> some View {
        let show = ready || reducedMotion
        content
            .opacity(show || axis != nil ? 1 : 0)
            .offset(y: show || axis != nil ? 0 : 14)
            .scaleEffect(x: show ? 1 : axis == .horizontal ? 0.001 : axis == .vertical ? 1 : 0.98,
                         y: show ? 1 : axis == .vertical ? 0.001 : axis == .horizontal ? 1 : 0.98,
                         anchor: axis == .horizontal ? .leading : axis == .vertical ? .bottom : .center)
            .onAppear {
                guard !ready else { return }
                withAnimation(reducedMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: axis == nil ? 0.48 : 0.72)
                    .delay(Double(min(index, 7)) * 0.035)) {
                    ready = true
                }
            }
    }
}

private struct KesedarMenuReveal: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    @State private var ready = false

    func body(content: Content) -> some View {
        let show = ready || reducedMotion
        content
            .opacity(show ? 1 : 0)
            .offset(y: show ? 0 : 5)
            .onAppear {
                guard !ready else { return }
                withAnimation(reducedMotion ? nil : .easeOut(duration: 0.22).delay(Double(index) * 0.035)) {
                    ready = true
                }
            }
    }
}

extension View {
    func kesedarMenuReveal(_ index: Int) -> some View {
        modifier(KesedarMenuReveal(index: index))
    }

    @ViewBuilder func kesedarReveal(_ index: Int, enabled: Bool = true) -> some View {
        if enabled { modifier(KesedarReveal(index: index)) } else { self }
    }

    @ViewBuilder func kesedarGrow(_ axis: Axis, index: Int = 0, enabled: Bool = true) -> some View {
        if enabled { modifier(KesedarReveal(index: index, axis: axis)) } else { self }
    }

    @ViewBuilder func kesedarGlass<S: Shape>(_ shape: S, skin: MobileSkin, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorderCompat(skin.dark ? .white.opacity(0.17) : .white.opacity(0.70)).allowsHitTesting(false))
        }
    }
}

private extension Shape {
    func strokeBorderCompat(_ color: Color) -> some View { stroke(color, lineWidth: 1) }
}

struct MobileGlassButton: ButtonStyle {
    static let minimumHeight: CGFloat = 44
    let skin: MobileSkin
    var prominent = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(KesedarTypography.body(.subheadline, weight: .medium)).lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12).frame(minHeight: Self.minimumHeight)
            .foregroundStyle(prominent ? skin.paper : skin.ink)
            .background { if prominent { Capsule().fill(skin.accent) }
                else { Capsule().fill(.thinMaterial) } }
            .overlay(Capsule().strokeBorder(skin.line.opacity(0.80)))
            .opacity(configuration.isPressed ? 0.78 : 1)
            .scaleEffect(configuration.isPressed && !reducedMotion ? 0.96 : 1)
            .animation(KesedarMotion.press(configuration.isPressed, reduced: reducedMotion), value: configuration.isPressed)
    }
}

struct KesedarPeriodButton: View {
    let month: Date
    let periodDay: Int
    let skin: MobileSkin
    let id: String
    let open: () -> Void
    let select: (Date) -> Void
    @State private var choosingMonth = false
    @ScaledMetric(relativeTo: .subheadline) private var width: CGFloat = 110

    var body: some View {
        let locale = L10n.formattingLocale(for: L10n.currentSelection)
        let period = month.formatted(.dateTime.month(.wide).year().locale(locale)).capitalized(with: locale)
        let abbreviatedPeriod = month.formatted(.dateTime.month(.abbreviated).year().locale(locale)).capitalized(with: locale)
        Button {
            open()
            choosingMonth = true
        } label: {
            HStack(spacing: 5) {
                Text(abbreviatedPeriod).lineLimit(1).minimumScaleFactor(0.68)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).accessibilityHidden(true)
            }.frame(width: min(width, 110))
        }
        .buttonStyle(MobileGlassButton(skin: skin))
        .accessibilityLabel("Dönem").accessibilityValue(period)
        .accessibilityIdentifier(id)
        .sheet(isPresented: $choosingMonth) {
            KesedarMonthList(month: month, periodDay: periodDay, locale: locale) {
                select($0)
                choosingMonth = false
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}

private struct KesedarMonthList: View {
    let month: Date
    let periodDay: Int
    let locale: Locale
    let select: (Date) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var earlier = 0
    @State private var later = 0

    var body: some View {
        let calendar = Calendar.current
        let selectedMonth = FinancePeriod.start(month, day: periodDay, calendar: calendar)
        let now = FinancePeriod.start(.now, day: periodDay, calendar: calendar)
        let civilNow = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let civilSelected = calendar.dateInterval(of: .month, for: selectedMonth)?.start ?? selectedMonth
        let offset = calendar.dateComponents([.month], from: civilNow, to: civilSelected).month ?? 0
        let top = max(0, offset) + later
        let bottom = min(-23, offset - 5) - earlier
        NavigationStack {
            ScrollViewReader { reader in
                List {
                    Button("Daha yeni aylar") { later += 12 }
                        .accessibilityIdentifier("native-month-more-future")
                    ForEach((bottom...top).reversed(), id: \.self) { index in
                        let anchor = FinancePeriod.move(now, by: index, day: periodDay, calendar: calendar)
                        let selected = index == offset
                        let name = anchor.formatted(.dateTime.month(.wide).year().locale(locale)).capitalized(with: locale)
                        Button { select(anchor) } label: {
                            HStack {
                                Text(name)
                                Spacer(minLength: 16)
                                if selected {
                                    Image(systemName: "checkmark")
                                        .font(.body.weight(.semibold))
                                        .accessibilityHidden(true)
                                }
                            }
                            .frame(minHeight: 38)
                            .contentShape(Rectangle())
                        }
                        .foregroundStyle(.primary)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("native-month-choice-\(index)")
                        .id(index)
                    }
                    Button("Daha eski aylar") { earlier += 12 }
                        .accessibilityIdentifier("native-month-more-past")
                }
                .task {
                    if offset != 0 { reader.scrollTo(offset, anchor: .center) }
                }
            }
            .navigationTitle("Ay seç")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Kapat") { dismiss() } }
                if offset != 0 {
                    ToolbarItem(placement: .confirmationAction) { Button("Bu ay") { select(now) } }
                }
            }
        }
    }
}

struct KesedarHeaderControls: View {
    @Binding var hidden: Bool
    let month: Date
    let periodDay: Int
    let skin: MobileSkin
    let prefix: String
    let onHide: () -> Void
    let onOpen: () -> Void
    let onSelect: (Date) -> Void

    var body: some View {
        HStack(spacing: 4) {
            Button {
                onHide()
                hidden.toggle()
            } label: {
                Image(systemName: hidden ? "eye.slash" : "eye").frame(minWidth: 18)
            }.buttonStyle(MobileGlassButton(skin: skin))
                .accessibilityLabel(hidden ? "Tutarları göster" : "Tutarları gizle")
                .accessibilityIdentifier(prefix + "-hide-balance")
            KesedarPeriodButton(month: month, periodDay: periodDay, skin: skin, id: prefix + "-period",
                                open: onOpen, select: onSelect)
        }
    }
}

struct FloatingMobileTabs: View {
    let selected: String
    let skin: MobileSkin
    let choose: (String) -> Void
    @Namespace private var bar
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reducedMotion: Bool { systemReducedMotion || localReducedMotion }

    var body: some View {
        HStack(spacing: 0) {
            item("Özet", label: "Ana Sayfa", icon: "house")
            item("İşlemler", label: "İşlemler", icon: "list.bullet")
            item("Kartlar", label: "Cüzdan", icon: "creditcard")
            item("Ayarlar", label: "Ayarlar", icon: "gearshape")
        }.frame(minHeight: 68)
            .padding(.horizontal, 6)
            .background {
                if reduceTransparency || contrast == .increased {
                    Capsule().fill(skin.paper)
                } else {
                    Capsule().fill(.thinMaterial)
                }
            }
            .kesedarGlass(Capsule(), skin: skin, interactive: true)
            .animation(reducedMotion ? nil : KesedarMotion.glide, value: selected)
            .shadow(color: .black.opacity(skin.dark ? 0.23 : 0.10), radius: 12, y: 5)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Alt menü")
    }

    private func item(_ id: String, label: String, icon: String) -> some View {
        Button { choose(id) } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 17, weight: selected == id ? .semibold : .medium))
                    .offset(y: selected == id && !reducedMotion ? -1.5 : 0)
                Text(L10n.text(label)).font(KesedarTypography.bodyFixed(10.5, weight: .bold))
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(selected == id ? skin.ink : skin.inactiveTab)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background {
                    if selected == id {
                        Capsule().fill(skin.ink.opacity(0.10))
                            .overlay(Capsule().strokeBorder(.white.opacity(skin.dark ? 0.12 : 0.50)))
                            .matchedGeometryEffect(id: "selection", in: bar).padding(.horizontal, 2)
                    }
                }
        }.buttonStyle(KesedarPress())
            .accessibilityLabel(L10n.text(label))
            .accessibilityAddTraits(selected == id ? .isSelected : [])
    }
}

struct MobileField<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(L10n.text(title)).font(KesedarTypography.body(.caption, weight: .semibold))
                .foregroundStyle(MobileSkin(dark: scheme == .dark).soft)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
            content()
                .foregroundStyle(MobileSkin(dark: scheme == .dark).ink)
                .accessibilityLabel(L10n.text(title))
        }.padding(.vertical, 2)
    }
}

struct MobileLinkRow: View {
    let title: String
    let detail: String
    let icon: String
    let category: String
    let skin: MobileSkin
    var body: some View {
        let sample = WidgetReference(title: title, explanation: detail, category: category, sizes: [], defaultSize: .medium, inverted: false)
        let paint = WidgetPaint.make(sample, dark: skin.dark, forWidget: false)
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(paint.accent)
                .frame(width: 40, height: 40).background(paint.background, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(title)).font(KesedarTypography.body(.subheadline, weight: .bold)).foregroundStyle(skin.ink)
                if !detail.isEmpty {
                    Text(L10n.text(detail)).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.forward").font(.caption.weight(.semibold)).foregroundStyle(skin.soft)
                .accessibilityHidden(true)
        }.padding(.horizontal, 14).padding(.vertical, 9)
            .frame(minHeight: 64).contentShape(Rectangle())
    }
}

struct KesedarV2ActionLabel: View {
    let title: String
    let skin: MobileSkin
    var primary = false
    var symbol: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            if let symbol { Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).accessibilityHidden(true) }
            Text(L10n.text(title)).font(KesedarTypography.body(.headline, weight: .semibold))
        }
        .foregroundStyle(primary ? WidgetPaint.color(skin.dark ? 0x0B1A10 : 0xFFFFFF) : skin.ink)
        .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 52)
        .background(primary ? skin.accent : skin.paper, in: RoundedRectangle(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(primary ? .clear : skin.line).allowsHitTesting(false) }
        .contentShape(Rectangle())
    }
}

enum NativeWalletItem: Hashable, Identifiable {
    case account(UUID), card(String)
    var id: Self { self }
}

enum NativeWalletSheet: Identifiable {
    case cashSetup, bank, credit, editBank(UUID), editLimit(String), editCredit(String), topUp(UUID), count(UUID)
    var id: String {
        switch self {
        case .cashSetup: "cash"
        case .bank: "bank"
        case .credit: "credit"
        case .editBank(let id): "bank.edit." + id.uuidString
        case .editLimit(let name): "card.limit." + name
        case .editCredit(let name): "card.settings." + name
        case .topUp(let id): "add." + id.uuidString
        case .count(let id): "count." + id.uuidString
        }
    }
}

struct NativeWalletHome: View {
    let credit: NativeCreditSettings
    let accounts: [NativeBankAccount]
    let entries: [Entry]
    let categories: [LedgerCategory]
    let hidden: Bool
    let skin: MobileSkin
    @Binding var selection: NativeWalletItem?
    let onPayment: (String) -> Void
    let onSheet: (NativeWalletSheet) -> Void
    @State private var activity: Activity?
    @State private var scrollItem: NativeWalletItem?
    @State private var carouselReady = false
    @Environment(\.dynamicTypeSize) private var typeSize
    private struct Activity: Identifiable {
        let name: String
        let statement: NativeCreditSettings.OpenStatement
        var id: String { name }
    }

    private var items: [NativeWalletItem] {
        accounts.filter { !$0.isArchived }.sorted { $0.isWalletCash && !$1.isWalletCash }
            .map { .account($0.id) } + credit.trackedCardNames.map { .card($0) }
    }
    private var active: NativeWalletItem? {
        selection.flatMap { items.contains($0) ? $0 : nil } ?? items.first
    }
    private var locale: Locale { L10n.formattingLocale(for: L10n.currentSelection) }
    private let tileHeight: CGFloat = 164
    private var walletPanel: Color { WidgetPaint.color(skin.dark ? 0x141418 : 0xFFFFFF) }
    private var walletMuted: Color { WidgetPaint.color(skin.dark ? 0xA1A1AA : 0x555761) }
    private var walletRail: Color { WidgetPaint.color(skin.dark ? 0x2A2A31 : 0xE1E3EA) }
    private var walletBlue: Color { WidgetPaint.color(skin.dark ? 0x8FAEF7 : 0x395DAE) }
    private var walletOrange: Color { WidgetPaint.color(skin.dark ? 0xF5A25D : 0xA84A0C) }

    var body: some View {
        VStack(spacing: 14) {
            if let active {
                carousel
                if typeSize.isAccessibilitySize {
                    Picker(L10n.text("Cüzdan"), selection: $selection) {
                        ForEach(items) { item in Text(verbatim: label(item)).tag(Optional(item)) }
                    }
                    .accessibilityIdentifier("native-wallet-accessible-picker")
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: label(active))
                            .font(KesedarHeading.font(.title3))
                            .accessibilityAddTraits(.isHeader)
                        let value = faceValue(active)
                        if !value.isEmpty {
                            Text(verbatim: value).font(KesedarTypography.body(.body))
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("native-wallet-accessible-summary")
                }
                switch active {
                case .card(let name): cardDetail(name)
                case .account(let id):
                    if let account = accounts.first(where: { $0.id == id }) { accountDetail(account) }
                }
            } else {
                Label(L10n.text("Cüzdanın boş."), systemImage: "wallet.bifold")
                    .font(KesedarHeading.font(.title3))
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { if active != selection { selection = active } }
        .onChange(of: items) { _, _ in if active != selection { selection = active } }
        .sheet(item: $activity) { item in cardActivity(item) }
    }

    private func label(_ item: NativeWalletItem) -> String {
        switch item {
        case .card(let name): return name
        case .account(let id):
            guard let account = accounts.first(where: { $0.id == id }) else { return "" }
            return account.isWalletCash ? L10n.text("Nakit · TL") : account.name
        }
    }

    private var carousel: some View {
        GeometryReader { proxy in
            let width = min(310, max(1, proxy.size.width - 27))
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        Button { selection = item } label: {
                            face(item).frame(width: width, height: tileHeight)
                        }.buttonStyle(KesedarPress(scale: 0.98))
                            .accessibilityLabel(Text(verbatim: label(item)))
                            .accessibilityValue(Text(verbatim: faceValue(item)))
                            .accessibilityAddTraits(active == item ? .isSelected : [])
                            .accessibilityIdentifier(itemIdentifier(item))
                            .id(item)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.trailing, max(0, proxy.size.width - width), for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $scrollItem, anchor: .leading)
            .task {
                await Task.yield()
                scrollItem = active
                carouselReady = true
            }
            .onChange(of: active) { _, item in
                if scrollItem != item { scrollItem = item }
            }
            .onChange(of: scrollItem) { _, item in
                if carouselReady, let item, items.contains(item), selection != item { selection = item }
            }
            .onDisappear { carouselReady = false }
            .accessibilityIdentifier("native-card-carousel")
        }.frame(height: tileHeight)
    }

    private func itemIdentifier(_ item: NativeWalletItem) -> String {
        switch item {
        case .card(let name): return "native-card-face-" + name
        case .account(let id):
            if accounts.first(where: { $0.id == id })?.isWalletCash == true { return "native-wallet-cash" }
            return "native-wallet-bank-" + id.uuidString
        }
    }

    private func faceValue(_ item: NativeWalletItem) -> String {
        if case .account(let id) = item,
           let account = accounts.first(where: { $0.id == id }),
           let balance = account.balance(entries: entries) {
            return L10n.text(account.isWalletCash ? "Cebindeki para" : "Hesap bakiyesi") + ": "
                + money(Decimal(balance), code: account.currency)
        }
        return ""
    }

    @ViewBuilder private func face(_ item: NativeWalletItem) -> some View {
        switch item {
        case .card(let name):
            if let brand = CardBrand(rawValue: name) {
                let colors = credit.cards[name]?.appearance?.colors ??
                    (brand == .shop ? (0x1F1D4D, 0x47478A) : brand == .bonus ? (0x1E3D2B, 0x3F6E50) : (0x153854, 0x335E86))
                walletFace(name, right: brand.bankLabel, leftFoot: "••••", rightFoot: L10n.text("Kredi kartı"), colors: colors) {
                    RoundedRectangle(cornerRadius: 7).fill(WidgetPaint.color(0xD4C28E)).frame(width: 40, height: 30)
                }
            }
        case .account(let id):
            if let account = accounts.first(where: { $0.id == id }) {
                if account.isWalletCash {
                    walletFace(L10n.text("Nakit"), right: "TL", leftFoot: L10n.text("Cebindeki para"),
                               rightFoot: account.balance(entries: entries).map { money(Decimal($0)) } ?? "",
                               colors: (0x1E3D2B, 0x3F6E50)) {
                        Text(verbatim: "₺").font(KesedarTypography.body(.subheadline, weight: .semibold))
                            .foregroundStyle(WidgetPaint.color(0x9BC7A1))
                            .frame(width: 58, height: 32)
                            .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(WidgetPaint.color(0x9BC7A1), lineWidth: 2) }
                    }
                } else {
                    walletFace(account.name, right: account.currency, leftFoot: L10n.text("Hesap bakiyesi"),
                               rightFoot: account.balance(entries: entries).map { money(Decimal($0), code: account.currency) } ?? "",
                               colors: (0x143755, 0x2A597A)) {
                        RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.46)).frame(width: 40, height: 30)
                    }
                }
            }
        }
    }

    private func walletFace<Symbol: View>(_ title: String, right: String, leftFoot: String, rightFoot: String,
                                           colors: (UInt32, UInt32), @ViewBuilder symbol: () -> Symbol) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(verbatim: title).font(KesedarTypography.headingFixed(26)).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 4)
                Text(verbatim: right).font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            symbol()
            Spacer(minLength: 0)
            HStack {
                Text(verbatim: leftFoot)
                Spacer(minLength: 4)
                Text(verbatim: rightFoot)
            }
            .font(.system(size: 13)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [WidgetPaint.color(colors.0), WidgetPaint.color(colors.1)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 22))
        .accessibilityHidden(true)
    }

    private func money(_ minor: Decimal, code: String = "TRY") -> String {
        NativeCurrency.display(NSDecimalNumber(decimal: minor).int64Value, code, hidden: hidden)
    }

    private func heading(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarHeading.font(.title3)).accessibilityAddTraits(.isHeader)
    }

    private func hint(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarTypography.body(.caption)).foregroundStyle(skin.soft)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func amountRow(_ title: String, _ minor: Decimal, code: String = "TRY", amountColor: Color? = nil) -> some View {
        LabeledContent {
            Text(verbatim: money(minor, code: code)).font(KesedarNumberFont.font(weight: .semibold))
                .foregroundStyle(amountColor ?? skin.ink)
                .multilineTextAlignment(.trailing)
        } label: {
            Text(L10n.text(title)).font(KesedarTypography.body(.subheadline)).foregroundStyle(skin.soft)
        }.accessibilityElement(children: .combine)
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 14, content: content)
            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(walletPanel, in: RoundedRectangle(cornerRadius: 24))
    }

    private func smallLabel(_ title: String) -> some View {
        Text(L10n.text(title)).font(KesedarTypography.body(.footnote)).foregroundStyle(walletMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func walletPeriodLabel(_ scope: String, from start: Date, through end: Date) -> some View {
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        return Text(verbatim: L10n.text(scope) + " · " + start.formatted(style) + " – " + end.formatted(style))
            .font(KesedarTypography.body(.caption))
            .foregroundStyle(walletMuted)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func walletDetailAction(_ title: String, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(L10n.text(title), systemImage: icon)
                .font(KesedarTypography.body(.footnote, weight: .semibold))
                .foregroundStyle(skin.accent)
                .frame(minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(KesedarPress())
        .accessibilityIdentifier(id)
    }

    private func cardDetail(_ name: String) -> some View {
        let now = Date.now
        let limit = credit.status(for: name, entries: entries, now: now)
        let statement = credit.openStatement(for: name, entries: entries, now: now)
        return VStack(alignment: .leading, spacing: 14) {
            panel {
                if let limit, let balance = limit.available {
                    walletLimit(limit.limit, balance: balance)
                        .contextMenu {
                            Button(L10n.text("Kalan limiti güncelle"), systemImage: "pencil") { onSheet(.editLimit(name)) }
                        }
                        .accessibilityAction(named: L10n.text("Kalan limiti güncelle")) { onSheet(.editLimit(name)) }
                    walletDetailAction("Kalan limiti güncelle", icon: "pencil", id: "native-wallet-limit-update") {
                        onSheet(.editLimit(name))
                    }
                } else {
                    pendingLimit(name: name, total: limit?.limit)
                }
                    if let statement {
                        walletPeriodLabel("Ekstre dönemi", from: statement.starts, through: statement.cutoff)
                        let arrangement = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 9))
                            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
                        arrangement {
                            VStack(alignment: .leading, spacing: 2) {
                                smallLabel(statement.debt == nil ? "Dönemde kaydedilen harcama" : "Güncel dönem borcu")
                                Text(verbatim: money(statement.debt ?? (statement.groupPurchases + statement.groupInstallments)))
                                    .font(KesedarTypography.body(.headline, weight: .bold))
                                    .accessibilityIdentifier("native-wallet-statement-debt")
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            Button {
                                activity = .init(name: name, statement: statement)
                            } label: {
                                Text(L10n.text("Harcamaları gör"))
                                    .font(KesedarTypography.body(.footnote, weight: .medium))
                                    .padding(.horizontal, 16).padding(.vertical, 6).frame(minHeight: 44)
                                    .background(skin.dark ? WidgetPaint.color(0x26262C) : WidgetPaint.color(0xF0F1F4), in: Capsule())
                            }
                            .buttonStyle(KesedarPress())
                            .accessibilityIdentifier("native-wallet-statement-activity")
                        }
                        if !hidden { dailyChart(values: statement.dailyPurchaseMinor, starts: statement.starts, now: now, accent: walletBlue) }
                    }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-wallet-current-statement")
            if let statement {
                panel { billingTimeline(statement, now: now) }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    smallLabel("Ekstre dönemini görmek için kartın hesap kesim gününü gir.")
                    walletDetailAction("Kart ayarları", icon: "gearshape", id: "native-wallet-card-settings") {
                        onSheet(.editCredit(name))
                    }
                }
            }
            Button { onPayment(name) } label: {
                Text(L10n.text("Kart ödemesi kaydet"))
                    .font(KesedarTypography.body(.body, weight: .semibold))
                    .foregroundStyle(skin.dark ? WidgetPaint.color(0x0E2417) : .white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .background(skin.accent, in: Capsule())
            }.buttonStyle(KesedarPress()).accessibilityIdentifier("native-wallet-record-payment")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-card-limit-panel")
    }

    private func pendingLimit(name: String, total: Int64?) -> some View {
        let arrangement = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return arrangement {
            VStack(alignment: .leading, spacing: 3) {
                smallLabel("Kalan limit")
                if let total {
                    Text(L10n.interpolate("Toplam limit: {0}", [money(Decimal(total))]))
                        .font(KesedarTypography.body(.footnote, weight: .medium))
                } else {
                    smallLabel("Bankandaki güncel limiti bir kez gir.")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button { onSheet(.editLimit(name)) } label: {
                Text(L10n.text("Kalan limiti gir"))
                    .font(KesedarTypography.body(.footnote, weight: .semibold))
                    .foregroundStyle(skin.accent)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 44)
                    .background(skin.dark ? WidgetPaint.color(0x26262C) : WidgetPaint.color(0xF0F1F4), in: Capsule())
            }
            .buttonStyle(KesedarPress())
            .accessibilityIdentifier("native-wallet-limit-enter")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-wallet-limit-pending")
    }

    private func walletLimit(_ limit: Int64, balance: Int64) -> some View {
        let fraction = min(1, max(0, (Decimal(limit) - Decimal(balance)) / Decimal(limit)))
        let percent = fraction.formatted(.percent.precision(.fractionLength(0)).locale(locale))
        let arrangement = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        return VStack(alignment: .leading, spacing: 14) {
            arrangement {
                VStack(alignment: .leading, spacing: 0) {
                    smallLabel("Kalan limit (tahmini)")
                    Text(verbatim: money(Decimal(balance))).font(KesedarHeading.font(.title))
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !hidden { smallLabel(L10n.interpolate("{0} dolu", [percent])) }
            }
            if !hidden {
                GeometryReader { proxy in
                    Capsule().fill(walletRail).overlay(alignment: .leading) {
                        Capsule().fill(walletBlue).frame(width: proxy.size.width * CGFloat(truncating: NSDecimalNumber(decimal: fraction)))
                    }
                }.frame(height: 10).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-wallet-available-limit")
    }

    private func billingTimeline(_ statement: NativeCreditSettings.OpenStatement, now: Date) -> some View {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: now)
        let days = max(0, calendar.dateComponents([.day], from: start, to: statement.cutoff).day ?? 0)
        let last = statement.due ?? statement.cutoff
        let span = max(1, calendar.dateComponents([.day], from: start, to: last).day ?? 1)
        let stop: CGFloat = statement.due == nil ? 1 : min(0.86, max(0.14, CGFloat(days) / CGFloat(span)))
        let cutoffText = statement.cutoff.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        let dueText = statement.due?.formatted(.dateTime.day().month(.abbreviated).locale(locale))
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 5))
        return VStack(alignment: .leading, spacing: 14) {
            layout {
                Text(days == 0 ? L10n.text("Kesim bugün") : L10n.interpolate("Kesime {0} gün", [days.formatted(.number.locale(locale))]))
                    .font(KesedarTypography.body(.subheadline, weight: .bold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("native-wallet-cutoff-countdown")
                smallLabel(statement.groupInstallments == 0 ? "Taksit yok" :
                    L10n.interpolate("Dönem taksiti: {0}", [money(statement.groupInstallments)]))
            }
            if !typeSize.isAccessibilitySize {
                GeometryReader { geo in
                    let x = max(0, geo.size.width - 12)
                    Capsule().fill(walletRail).frame(height: 4).offset(y: 4)
                    Circle().fill(skin.accent).frame(width: 12, height: 12)
                    Circle().fill(walletBlue).frame(width: 12, height: 12).offset(x: x * stop)
                    if dueText != nil { Circle().fill(walletOrange).frame(width: 12, height: 12).offset(x: x) }
                }
                .frame(height: 12)
                .accessibilityHidden(true)
            }
            layout {
                timelineLabel(L10n.text("Bugün"), tone: skin.accent, id: "today")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 5) }
                timelineLabel(L10n.text("Kesim") + " " + cutoffText, tone: walletBlue, id: "cutoff")
                if let dueText {
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 5) }
                    timelineLabel(L10n.text("Son ödeme") + " " + dueText, tone: walletOrange, id: "due")
                }
            }
            layout {
                smallLabel("Asgari ödeme").frame(maxWidth: .infinity, alignment: .leading)
                Text(L10n.text("Kesimde belli olur")).font(KesedarTypography.body(.footnote))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("native-wallet-minimum-payment")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-wallet-billing-timeline")
    }

    private func timelineLabel(_ label: String, tone: Color, id: String) -> some View {
        HStack(spacing: 8) {
            if typeSize.isAccessibilitySize {
                Circle().fill(tone).frame(width: 12, height: 12).accessibilityHidden(true)
            }
            Text(verbatim: label).font(KesedarTypography.body(.footnote)).foregroundStyle(walletMuted)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.78)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("native-wallet-milestone-" + id)
    }

    private func cardActivity(_ item: Activity) -> some View {
        let month = item.statement.cutoff.formatted(.dateTime.month(.wide).locale(locale))
        let title = L10n.interpolate("{0} · {1} harcamaları", [item.name, month])
        let dateStyle = Date.FormatStyle.dateTime.day().month(.abbreviated).locale(locale)
        let rows = item.statement.selectedPostings.filter { $0.kind == .purchase || $0.kind == .installment }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).font(KesedarTypography.body(.subheadline, weight: .bold))
                        .accessibilityAddTraits(.isHeader)
                    Text(verbatim: item.statement.starts.formatted(dateStyle) + " – " + item.statement.cutoff.formatted(dateStyle))
                        .font(KesedarTypography.body(.caption)).foregroundStyle(walletMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(L10n.text("Kapat")) { activity = nil }
                    .font(KesedarTypography.body(.footnote, weight: .semibold)).foregroundStyle(skin.accent)
                    .frame(minHeight: 44)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if rows.isEmpty { smallLabel("Harcama kaydı yok.") }
                    ForEach(rows) { row in
                        let category = row.entry.categoryID.flatMap { id in categories.first { $0.id == id }?.name }
                        let metadata = [row.day.formatted(dateStyle), category ?? row.entry.title,
                                        row.kind == .installment ? L10n.text("Taksit") : nil]
                            .compactMap { $0 }.joined(separator: " · ")
                        let arrangement = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 7))
                        arrangement {
                            Text(verbatim: metadata).font(KesedarTypography.body(.footnote))
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: money(row.minor)).font(KesedarTypography.body(.footnote, weight: .bold))
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.vertical, 4)
            }
            Divider().overlay(walletRail)
            amountRow("Toplam harcama", item.statement.selectedSpending)
        }
        .padding(20)
        .background(skin.dark ? WidgetPaint.color(0x1B1B20) : .white)
        .foregroundStyle(skin.ink)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        .presentationCornerRadius(28)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("native-wallet-activity-sheet")
    }

    @ViewBuilder private func accountDetail(_ account: NativeBankAccount) -> some View {
        if account.isWalletCash { cashDetail(account) }
        else { bankDetail(account) }
    }

    private func bankDetail(_ account: NativeBankAccount) -> some View {
        let now = Date.now
        let month = Calendar.current.dateInterval(of: .month, for: now)
        let snapshot = NativeWalletCashLedger.bankMonth(account: account, entries: entries, now: now)
        let daily = Dictionary(uniqueKeysWithValues: snapshot.days.map { ($0.date, $0.total) })
        let balance = account.balance(entries: entries, now: now)
        return VStack(alignment: .leading, spacing: 14) {
            panel {
                VStack(alignment: .leading, spacing: 2) {
                    smallLabel("Bu ay hesaptan harcama")
                    if let month { walletPeriodLabel("Takvim ayı", from: month.start, through: now) }
                    Text(verbatim: money(snapshot.spending, code: account.currency)).font(KesedarHeading.font(.title))
                        .accessibilityIdentifier("native-wallet-bank-spending")
                }
                if !hidden, let month {
                    dailyChart(values: daily, starts: month.start, now: now, accent: skin.accent, code: account.currency)
                }
                if snapshot.spending == 0 { smallLabel("Bu ay hesaptan harcama kaydı yok.") }
                amountRow("Hesaba giren gelir", snapshot.income, code: account.currency)
                    .accessibilityIdentifier("native-wallet-bank-income")
                if snapshot.atm > 0 {
                    amountRow("Nakde aktarılan (ATM)", snapshot.atm, code: account.currency)
                        .accessibilityIdentifier("native-wallet-bank-atm")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("native-wallet-bank-summary")
            if balance == nil {
                cashAction("Başlangıç bakiyesi ekle", primary: false) { onSheet(.editBank(account.id)) }
                    .accessibilityIdentifier("native-wallet-bank-opening-action")
            }
        }
    }

    private func cashDetail(_ account: NativeBankAccount) -> some View {
        let now = Date.now
        let days = NativeWalletCashLedger.spending(cash: account, entries: entries, now: now)
        let recorded = days.reduce(Decimal.zero) { $0 + $1.recorded }
        let unrecorded = days.reduce(Decimal.zero) { $0 + $1.unrecorded }
        let byDay = Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0.total) })
        let balance = account.balance(entries: entries, now: now)
        return VStack(alignment: .leading, spacing: 14) {
            panel {
                VStack(alignment: .leading, spacing: 0) {
                    smallLabel("Bu ay nakit harcama")
                    if let month = Calendar.current.dateInterval(of: .month, for: now) {
                        walletPeriodLabel("Takvim ayı", from: month.start, through: now)
                    }
                    Text(verbatim: money(recorded + unrecorded)).font(KesedarHeading.font(.title))
                        .accessibilityIdentifier("native-wallet-cash-spending")
                }
                if !hidden, let month = Calendar.current.dateInterval(of: .month, for: now) {
                    dailyChart(values: byDay, starts: month.start, now: now, accent: skin.accent)
                }
                if unrecorded > 0 {
                    amountRow("Kaydedilen", recorded)
                    amountRow("Kayıtsız (sayım farkı)", unrecorded, amountColor: walletOrange)
                    if !hidden {
                        let share = recorded / (recorded + unrecorded)
                        GeometryReader { geo in
                            Capsule().fill(walletRail).overlay(alignment: .leading) {
                                Capsule().fill(skin.accent).frame(width: geo.size.width * CGFloat(truncating: NSDecimalNumber(decimal: share)))
                            }
                        }.frame(height: 10).accessibilityHidden(true)
                    }
                }
            }
            let actions = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            actions {
                cashAction("Para ekle", primary: true) { onSheet(.topUp(account.id)) }
                    .accessibilityIdentifier("native-wallet-cash-add")
                cashAction("Sayımı düzelt", primary: false) { onSheet(.count(account.id)) }
                    .disabled(balance == nil)
                    .accessibilityIdentifier("native-wallet-cash-count")
            }
        }
    }

    private func cashAction(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(L10n.text(title)).font(KesedarTypography.body(.subheadline, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(primary ? (skin.dark ? WidgetPaint.color(0x0E2417) : .white) : skin.ink)
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(primary ? skin.accent : WidgetPaint.color(skin.dark ? 0x1F1F23 : 0xE9EBEE), in: Capsule())
        }.buttonStyle(KesedarPress())
    }

    @ViewBuilder private func dailyChart(values: [Date: Decimal], starts: Date, now: Date, accent: Color, code: String = "TRY") -> some View {
        if let maxValue = values.values.max(), maxValue > 0 {
            let calendar = Calendar.current
            let count = min(32, max(0, (calendar.dateComponents([.day], from: starts, to: now).day ?? -1) + 1))
            if count > 0 {
                HStack(alignment: .bottom, spacing: count > 21 ? 3 : 6) {
                    ForEach(0..<count, id: \.self) { offset in
                        let day = calendar.date(byAdding: .day, value: offset, to: starts) ?? starts
                        let value = values[day] ?? 0
                        let height = CGFloat(truncating: NSDecimalNumber(decimal: 56 * value / maxValue))
                        RoundedRectangle(cornerRadius: 4)
                            .fill(offset == count - 1 && value > 0 ? accent :
                                  WidgetPaint.color(skin.dark ? 0x3A3A44 : 0xC7CCD9))
                            .frame(height: value > 0 ? max(5, height) : 2)
                    }
                }
                .frame(height: 56, alignment: .bottom)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L10n.text("Günlük harcama grafiği"))
                .accessibilityValue(values.keys.sorted().map { day in
                    day.formatted(.dateTime.day().month(.abbreviated).locale(locale)) + ": " + money(values[day] ?? 0, code: code)
                }.joined(separator: ", "))
                .accessibilityIdentifier("native-wallet-daily-chart")
            }
        }
    }
}

struct KesedarV2CardFace: View {
    let brand: CardBrand
    var compact = false
    var appearance: KesedarSetupCardAppearance? = nil
    private let aspect: CGFloat = 300 / 188

    private func palette(_ brand: CardBrand) -> (UInt32, UInt32) {
        switch brand {
        case .shop: (0x1E1C4B, 0x313889)
        case .bonus: (0x12402B, 0x2A6B4A)
        case .wings: (0x0F2F57, 0x2B5E99)
        default: (0x24355C, 0x425C93)
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 12 : 22)
        let pair = appearance?.colors ?? palette(brand)
        return shape
            .fill(LinearGradient(colors: [WidgetPaint.color(pair.0), WidgetPaint.color(pair.1)],
                                 startPoint: UnitPoint(x: 0.25, y: -0.06), endPoint: UnitPoint(x: 0.75, y: 1.06)))
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                RadialGradient(colors: [.white.opacity(0.16), .clear],
                               center: UnitPoint(x: 0.92, y: 1.18), startRadius: 0, endRadius: compact ? 83 : 166)
                    .clipShape(shape)
            }
            .overlay {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(brand.rawValue)
                            .font(KesedarTypography.headingFixed(compact ? 12 : 22))
                            .lineLimit(1).minimumScaleFactor(0.75)
                        Spacer(minLength: 4)
                        KesedarCardContactless()
                            .stroke(.white, style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
                            .frame(width: compact ? 12 : 22, height: compact ? 12 : 22)
                    }
                    Spacer(minLength: compact ? 2 : 7)
                    RoundedRectangle(cornerRadius: compact ? 4 : 7)
                        .fill(LinearGradient(colors: [WidgetPaint.color(0xE8D7A5), WidgetPaint.color(0xB8A06A)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: compact ? 20 : 38, height: compact ? 15 : 28)
                    Spacer(minLength: compact ? 2 : 7)
                    HStack(alignment: .bottom) {
                        // No card digits are stored by Kesedar. Never show demo digits.
                        Text(verbatim: "••••").tracking(2).font(.system(size: compact ? 8 : 15))
                        Spacer(minLength: 6)
                        Text(verbatim: brand.bankLabel).font(.system(size: compact ? 8 : 12))
                            .foregroundStyle(.white.opacity(0.82)).lineLimit(1)
                    }
                }.foregroundStyle(.white).padding(compact ? 10 : 20)
            }
            .overlay { shape.strokeBorder(.white.opacity(0.16)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(compact ? 0 : 0.26), radius: 10, x: 0, y: 6)
            .accessibilityHidden(true)
    }
}

private struct KesedarCardContactless: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 24
        let sy = rect.height / 24
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * sx, y: rect.minY + y * sy)
        }
        var path = Path()
        path.move(to: p(8, 8)); path.addQuadCurve(to: p(8, 16), control: p(11.2, 12))
        path.move(to: p(12, 6)); path.addQuadCurve(to: p(12, 18), control: p(16.5, 12))
        path.move(to: p(16, 4)); path.addQuadCurve(to: p(16, 20), control: p(22.3, 12))
        return path
    }
}

struct SettingsReferenceReveal: ViewModifier {
    let index: Int
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reduceMotion: Bool { systemReducedMotion || localReducedMotion }
    func body(content: Content) -> some View {
        let shown = appeared || reduceMotion
        content.opacity(shown ? 1 : 0).offset(y: shown ? 0 : 16)
            .scaleEffect(shown ? 1 : 0.98)
            .onAppear {
                guard !appeared else { return }
                withAnimation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.55)
                    .delay(Double(min(index, 9)) * 0.05)) { appeared = true }
            }
    }
}

struct SettingsReferencePress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reduceMotion: Bool { systemReducedMotion || localReducedMotion }
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct SettingsReferenceSwitch: ToggleStyle {
    let skin: MobileSkin
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reduceMotion: Bool { systemReducedMotion || localReducedMotion }
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                ZStack(alignment: .leading) {
                    Capsule().fill(configuration.isOn ? skin.positive : skin.line)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: configuration.isOn)
                    Circle().fill(.white).frame(width: 27, height: 27)
                        .shadow(color: .black.opacity(0.30), radius: 4, y: 2)
                        .offset(x: configuration.isOn ? 22 : 2)
                        .animation(reduceMotion ? nil : .timingCurve(0.3, 1.5, 0.5, 1, duration: 0.4), value: configuration.isOn)
                }.frame(width: 51, height: 31).accessibilityHidden(true)
            }.frame(minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
