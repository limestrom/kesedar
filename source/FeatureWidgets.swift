import SwiftUI

enum FeatureWidgetKind: String {
    case limit, installments, goal, categories

    init?(_ widget: OverviewWidget) {
        switch widget {
        case .creditLimit: self = .limit
        case .thisMonthInstallments: self = .installments
        case .singleGoal: self = .goal
        case .categories: self = .categories
        default: return nil
        }
    }
}

/// Formatting and financial values are independent of the visual theme.
struct FeatureWidgetContent: Codable, Equatable {
    struct Detail: Codable, Equatable {
        var label: String
        var value: String
        var share: String? = nil
        var fill: Double? = nil
    }

    var heading: String
    var subtitle: String
    var amount: String
    var smallPrimary: String
    var smallSecondary: String? = nil
    var progress: Double? = nil
    var progressText: String? = nil
    var details: [Detail] = []
    var cardName: String? = nil
}

private struct FeatureWidgetPalette {
    let top: Color
    let bottom: Color
    let ink: Color
    let muted: Color
    let accent: Color
    let mark: Color

    static func make(_ kind: FeatureWidgetKind, dark: Bool) -> Self {
        let keys: (UInt32, UInt32, UInt32, UInt32, UInt32, UInt32)
        switch kind {
        case .limit:
            keys = dark ? (0x142144, 0x152E61, 0xF2F6FF, 0xBBCBEB, 0x8EB5FF, 0x6A96FF)
                        : (0xE0EBFF, 0x91B9FF, 0x102448, 0x294875, 0x2256BD, 0x3167D6)
        case .installments:
            keys = dark ? (0x3A2618, 0x582B17, 0xFFF2DF, 0xE7C7A3, 0xFFB368, 0xFF9760)
                        : (0xFFE9C7, 0xF4AD64, 0x382006, 0x5C3311, 0x9F370D, 0xBE551F)
        case .goal:
            keys = dark ? (0x152A22, 0x1F4434, 0xF1F8EE, 0xBBD6BF, 0xA0D8AE, 0x6EC691)
                        : (0xE0F0E5, 0x97CCA7, 0x152D20, 0x314F3C, 0x235D40, 0x438863)
        case .categories:
            keys = dark ? (0x251A37, 0x46275D, 0xF9F2FF, 0xDED0EB, 0xD3ADF4, 0xBB81EC)
                        : (0xF1E5FF, 0xCBA0F3, 0x2D123E, 0x503467, 0x703CB0, 0x8750B6)
        }
        return .init(top: WidgetPaint.color(keys.0), bottom: WidgetPaint.color(keys.1), ink: WidgetPaint.color(keys.2),
                     muted: WidgetPaint.color(keys.3), accent: WidgetPaint.color(keys.4), mark: WidgetPaint.color(keys.5))
    }
}

struct KesedarFeatureWidget: View {
    let kind: FeatureWidgetKind
    let model: FeatureWidgetContent
    let size: OverviewSize
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    private var palette: FeatureWidgetPalette { .make(kind, dark: scheme == .dark) }
    private var compact: Bool { size == .small && !typeSize.isAccessibilitySize }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            HStack(alignment: .center, spacing: 6) {
                Circle().fill(palette.mark).frame(width: 6, height: 6).accessibilityHidden(true)
                Text(L10n.text(model.heading)).font(compact ? .caption.bold() : .subheadline.bold())
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if let name = model.cardName, let brand = CardBrand(rawValue: name) {
                    KesedarCardThumbnail(brand: brand, width: compact ? 35 : 50)
                }
                if !compact && !typeSize.isAccessibilitySize && kind == .installments {
                    Text(model.smallPrimary).font(KesedarTypography.body(.caption2, weight: .semibold)).foregroundStyle(palette.muted)
                        .lineLimit(1).minimumScaleFactor(0.85)
                }
            }
            if compact {
                metrics
                Spacer(minLength: 1)
                compactFooter
            } else {
                HStack(alignment: .center, spacing: 12) {
                    metrics
                    if kind == .limit, !typeSize.isAccessibilitySize, let progress = model.progress {
                        Spacer(minLength: 0)
                        progressRing(progress, diameter: 62, labelled: true)
                    }
                }
                if kind == .goal, let progress = model.progress {
                    HStack(spacing: 8) {
                        bar(progress)
                        Text(model.progressText ?? "").font(KesedarTypography.body(.caption2).monospacedDigit()).foregroundStyle(palette.muted)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(L10n.interpolate("Hedef ilerlemesi: {0}", [model.progressText ?? ""]))
                }
                if typeSize.isAccessibilitySize && (kind == .limit || kind == .installments) {
                    Text(model.smallPrimary).font(KesedarTypography.body(.caption)).foregroundStyle(palette.muted)
                }
                Spacer(minLength: 0)
                mediumFooter
            }
        }
        .foregroundStyle(palette.ink)
        .padding(compact ? 13 : 17)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: typeSize.isAccessibilitySize ? nil : size.standardHeight, alignment: .topLeading)
        .background {
            LinearGradient(colors: [palette.top, palette.bottom], startPoint: .top, endPoint: .bottom)
                .overlay {
                    if kind == .goal || kind == .categories {
                        ornament.allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(palette.mark.opacity(0.32), lineWidth: 0.7).allowsHitTesting(false).accessibilityHidden(true) }
    }

    private var metrics: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(compact && kind == .limit ? model.subtitle.replacingOccurrences(of: L10n.interpolate("Kullanılabilir · {0}", [""]), with: L10n.interpolate("Kalan · {0}", [""])) : model.subtitle)
                .font(compact ? .caption2 : .caption)
                .foregroundStyle(palette.muted).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.82)
                .accessibilityLabel(model.subtitle)
            Text(model.amount)
                .font(KesedarNumberFont.fixed(compact ? 23 : 29))
                .lineLimit(1).minimumScaleFactor(0.54)
                .accessibilityLabel(model.amount)
        }
    }

    private var compactFooter: some View {
        HStack(alignment: .bottom, spacing: 6) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.smallPrimary).font(KesedarTypography.body(.caption2, weight: .semibold)).lineLimit(2)
                    .minimumScaleFactor(0.82).layoutPriority(1)
                if let detail = model.smallSecondary {
                    Text(detail).font(KesedarTypography.body(.caption2).monospacedDigit()).foregroundStyle(palette.muted)
                        .lineLimit(1).minimumScaleFactor(0.70)
                }
            }
            Spacer(minLength: 0)
            if kind == .limit, let progress = model.progress {
                progressRing(progress, diameter: 30, labelled: false)
            } else if kind == .installments, let fill = model.details.first?.fill, fill > 0 {
                steps
            }
        }
    }

    @ViewBuilder private var mediumFooter: some View {
        if model.details.isEmpty {
            if !model.smallPrimary.isEmpty {
                Text(model.smallPrimary).font(KesedarTypography.body(.caption)).foregroundStyle(palette.muted)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            }
        } else if kind == .categories {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(model.details.enumerated()), id: \.offset) { offset, item in
                    HStack(spacing: 6) {
                        Circle().fill(categoryColor(offset)).frame(width: 5, height: 5).accessibilityHidden(true)
                        Text(item.label).font(KesedarTypography.body(.caption)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1).truncationMode(.tail)
                        Spacer(minLength: 3)
                        Text(item.value).font(KesedarNumberFont.font(.caption2, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.68).layoutPriority(1)
                        if let share = item.share {
                            Text(share).font(KesedarTypography.body(.caption2).monospacedDigit()).foregroundStyle(palette.muted)
                                .frame(minWidth: 32, alignment: .trailing)
                        }
                    }.accessibilityElement(children: .ignore)
                        .accessibilityLabel([item.label, item.value, item.share].compactMap { $0 }.joined(separator: ", "))
                }
            }
            .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 273, alignment: .leading)
        } else {
            Rectangle().fill(palette.ink.opacity(0.18)).frame(height: 1).accessibilityHidden(true)
            if kind == .installments {
                Text("ÖDEME TAKVİMİ").font(KesedarTypography.body(.caption2, weight: .bold)).foregroundStyle(palette.muted).accessibilityAddTraits(.isHeader)
            }
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.details.indices, id: \.self) { index in detailCell(model.details[index]) }
                }
            } else {
                HStack(alignment: .top, spacing: 9) {
                    ForEach(model.details.indices, id: \.self) { index in detailCell(model.details[index]) }
                }
            }
        }
    }

    private func detailCell(_ item: FeatureWidgetContent.Detail) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(item.label).font(KesedarTypography.body(.caption2)).foregroundStyle(palette.muted).lineLimit(2)
            Text(item.value).font(KesedarNumberFont.font(.caption)).lineLimit(1).minimumScaleFactor(0.60)
            if let fill = item.fill { bar(fill) }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func progressRing(_ value: Double, diameter: CGFloat, labelled: Bool) -> some View {
        let fraction = min(1, max(0, value))
        let thickness: CGFloat = labelled ? 6 : 4
        return ZStack {
            Circle().strokeBorder(palette.accent.opacity(0.22), lineWidth: thickness)
            if fraction > 0 {
                Circle().inset(by: thickness / 2).trim(from: 0, to: fraction)
                    .stroke(palette.accent, style: StrokeStyle(lineWidth: thickness, lineCap: .round)).rotationEffect(.degrees(-90))
            }
            if labelled {
                Text(model.progressText ?? "").font(.caption2.monospacedDigit().weight(.bold))
                    .lineLimit(1).minimumScaleFactor(0.66).padding(7)
            }
        }.frame(width: diameter, height: diameter)
            .accessibilityHidden(!labelled)
            .accessibilityLabel(model.progressText ?? "")
    }

    private func bar(_ progress: Double) -> some View {
        GeometryReader { geo in
            Capsule().fill(palette.accent.opacity(0.23))
                .overlay(alignment: .leading) {
                    Capsule().fill(palette.accent).frame(width: geo.size.width * min(1, max(0, progress)))
                }
        }.frame(height: 4).accessibilityHidden(true)
    }

    private var steps: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<3) { index in
                RoundedRectangle(cornerRadius: 2)
                    .fill(palette.mark.opacity(0.48 + Double(index) * 0.19))
                    .frame(width: 7, height: CGFloat(9 + index * 5))
            }
        }.accessibilityHidden(true)
    }

    private func categoryColor(_ index: Int) -> Color {
        let colors = [palette.accent,
                      WidgetPaint.color(scheme == .dark ? 0xF3A9CE : 0xA44882),
                      WidgetPaint.color(scheme == .dark ? 0xB8BCFF : 0x425BC5)]
        return colors[index % colors.count]
    }

    private var ornament: some View {
        Canvas { context, size in
            if kind == .goal {
                let w = size.width
                let h = size.height
                for layer in 0..<2 {
                    let start: CGFloat = w * (0.35 + Double(layer) * 0.10)
                    var wave = Path()
                    wave.move(to: CGPoint(x: start, y: h))
                    wave.addQuadCurve(to: CGPoint(x: w, y: h * (0.53 + CGFloat(layer) * 0.16)),
                                      control: CGPoint(x: w * 0.78, y: h))
                    wave.addLine(to: CGPoint(x: w, y: h))
                    wave.closeSubpath()
                    context.fill(wave, with: .color(palette.mark.opacity(layer == 0 ? 0.19 : 0.26)))
                }
            } else {
                let center = CGPoint(x: size.width + 6, y: size.height + 18)
                let r: CGFloat = compact ? 64 : 79
                for i in 0..<3 {
                    var part = Path()
                    part.move(to: center)
                    part.addArc(center: center, radius: r, startAngle: .degrees(186 + Double(i) * 33),
                                endAngle: .degrees(215 + Double(i) * 33), clockwise: false)
                    part.closeSubpath()
                    context.fill(part, with: .color(categoryColor(i).opacity(compact ? 0.28 : 0.23)))
                }
            }
        }.accessibilityHidden(true)
    }
}
