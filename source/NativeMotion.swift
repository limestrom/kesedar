import SwiftUI

enum ExpenseDrawerPhase: Equatable {
    case closed, opening, shown, closing

    var showsForm: Bool { self == .opening || self == .shown }
    var blocksBackground: Bool { self != .closed }
}

enum ExpenseDrawerMotion {
    static let open = Animation.timingCurve(0.18, 0.67, 0.26, 1, duration: 0.34)
    static let close = Animation.easeIn(duration: 0.19)
    static let panel = AnyTransition.asymmetric(
        insertion: .offset(y: 42).combined(with: .opacity),
        removal: .offset(y: 24).combined(with: .opacity)
    )
}

/// Heights measured at the actual sheet width, including optional rows.
struct ExpenseDrawerContentHeight: Equatable {
    var fields: CGFloat = 0
    var footer: CGFloat = 0
    var total: CGFloat { fields + footer }
}

struct ExpenseDrawerHeightKey: PreferenceKey {
    static let defaultValue = ExpenseDrawerContentHeight()

    static func reduce(value: inout ExpenseDrawerContentHeight, nextValue: () -> ExpenseDrawerContentHeight) {
        let next = nextValue()
        value.fields = max(value.fields, next.fields)
        value.footer = max(value.footer, next.footer)
    }
}

struct ExpenseGlassDrawer<Form: View>: View {
    let phase: ExpenseDrawerPhase
    let skin: MobileSkin
    @ViewBuilder var form: () -> Form
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reduceMotion: Bool { systemReducedMotion || localReducedMotion }
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var contentHeight: CGFloat?

    var body: some View {
        GeometryReader { geo in
            let width = min(max(64, geo.size.width - 24), 540)
            let estimate: CGFloat = dynamicTypeSize.isAccessibilitySize ? 820 : 610
            let bottomInset: CGFloat = geo.size.height < 570 || verticalSizeClass == .compact ? 7 : 12
            let height = min(max(0, geo.size.height - bottomInset - 8), contentHeight ?? estimate)
            let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)

            ZStack(alignment: .bottomTrailing) {
                if phase.showsForm {
                    Color.black.opacity(skin.dark ? 0.43 : 0.21)
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                        .ignoresSafeArea()
                        .transition(reduceMotion ? .identity : .opacity)
                        .zIndex(0)
                }
                if phase.showsForm {
                    form()
                        .environment(\.colorScheme, skin.dark ? .dark : .light)
                        .frame(width: width, height: height)
                        .background(skin.canvas.opacity(skin.dark ? 0.82 : 0.77), in: shape)
                        .clipShape(shape)
                        .kesedarGlass(shape, skin: skin)
                        .transition(reduceMotion ? .identity : ExpenseDrawerMotion.panel)
                        .padding(.trailing, 12).padding(.bottom, bottomInset)
                        .zIndex(1)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .allowsHitTesting(phase.blocksBackground)
        .accessibilityHidden(!phase.showsForm)
        .onChange(of: phase) { _, value in
            if value == .closed { contentHeight = nil }
        }
        .onPreferenceChange(ExpenseDrawerHeightKey.self) { size in
            guard phase.showsForm, size.fields > 0, size.footer > 0 else { return }
            // Round up to avoid overflow on a fractional point. The first layout
            // must not compete with the entrance; only later form changes reflow.
            let fitted = size.total.rounded(.up) + 2
            guard abs((contentHeight ?? 610) - fitted) > 0.5 || contentHeight == nil else { return }
            withAnimation(reduceMotion || phase == .opening || contentHeight == nil ? nil : .easeInOut(duration: 0.20)) {
                contentHeight = fitted
            }
        }
    }
}

/// A brief transform-only error cue; the caller supplies the static alternative.
struct KesedarErrorShake: GeometryEffect {
    var phase: CGFloat
    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let t = phase - floor(phase)
        let x = 6 * sin(t * .pi * 4) * (1 - t)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

struct OverviewWidgetArrival: Equatable {
    let widget: OverviewWidget
    let id = UUID()
}

struct OverviewCardMotion: ViewModifier {
    let active: Bool
    let index: Int
    let widget: OverviewWidget
    let arrival: OverviewWidgetArrival?
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    @AppStorage("kesedar.display.reduceMotion.v1") private var localReducedMotion = false
    private var reduceMotion: Bool { systemReducedMotion || localReducedMotion }
    @State private var displacement: CGFloat = 0
    @State private var lastArrival: UUID?
    @State private var settleTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !active || reduceMotion)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * 20 + Double(index) * 0.77
            content
                .rotationEffect(.degrees(active && !reduceMotion ? sin(phase) * 0.72 : 0))
                .offset(y: displacement)
        }
        .onAppear { react() }
        .onChange(of: arrival) { _, _ in react() }
        .onChange(of: reduceMotion) { _, reduce in
            if reduce {
                settleTask?.cancel()
                displacement = 0
            }
        }
        .onDisappear { settleTask?.cancel(); displacement = 0 }
    }

    private func react() {
        guard active, !reduceMotion, let arrival, arrival.id != lastArrival else { return }
        lastArrival = arrival.id
        settleTask?.cancel()
        let landsHere = widget == arrival.widget
        if landsHere { displacement = -24 }
        settleTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(landsHere ? 235 : 340))
                if landsHere {
                    withAnimation(.spring(response: 0.43, dampingFraction: 0.53)) { displacement = 0 }
                } else {
                    withAnimation(.easeOut(duration: 0.085)) { displacement = index.isMultiple(of: 2) ? 5 : -4 }
                    try await Task.sleep(for: .milliseconds(82))
                    withAnimation(.spring(response: 0.31, dampingFraction: 0.70)) { displacement = 0 }
                }
            } catch {}
        }
    }
}
