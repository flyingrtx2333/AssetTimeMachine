import AppKit
import AuthenticationServices
import Charts
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications


// MARK: - Cinema Palette & Liquid Glass Primitives

enum NativeTimeMachinePalette {
    static let cinemaDepth = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x14161A)
    static let inspector = NativePalette.adaptive(light: 0xFAFAFC, dark: 0x16181D)
    static let hairline = NativePalette.adaptive(light: 0xEAECEF, dark: 0x282B33)
    static let gridLine = NativePalette.adaptive(light: 0xEFF1F5, dark: 0x252831)
    static let glassFallback = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x23262F)
    static let glassInnerActive = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x353946)
    static let glassTrack = NativePalette.adaptive(light: 0xF1F2F6, dark: 0x23262F)
    static let iconWell = NativePalette.adaptive(light: 0xF2F3F7, dark: 0x21242D)
    static let hoverRow = NativePalette.adaptive(light: 0xF1F2F6, dark: 0x20232C)
    static let popoverSurface = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x22252F)

    static let roseSemantic = NativePalette.adaptive(light: 0xB03A3A, dark: 0xEB9494)
    static let sageSemantic = NativePalette.adaptive(light: 0x227851, dark: 0x7AD6AD)

    static func semanticColor(_ change: Double, scheme: AssetChangeColorScheme) -> Color {
        guard change != 0 else { return NativePalette.secondary }
        let red = change > 0 ? scheme.redIsUp() : !scheme.redIsUp()
        return red ? roseSemantic : sageSemantic
    }

    static let tonalRamp: [Color] = [
        NativePalette.accent,
        NativePalette.adaptive(light: 0xBEA26A, dark: 0xB5985F),
        NativePalette.adaptive(light: 0x8C877D, dark: 0x8A8F9B),
        NativePalette.adaptive(light: 0xA9A49A, dark: 0x6F7480),
        NativePalette.adaptive(light: 0xC6C2B9, dark: 0x585C68),
        NativePalette.adaptive(light: 0xDDDAD3, dark: 0x434752)
    ]
    static let liabilityTone = NativePalette.adaptive(light: 0xC0635E, dark: 0xD6817C)

    static func tonalSwatch(at index: Int) -> Color {
        tonalRamp[index % tonalRamp.count]
    }
}

/// Coordinates sibling Liquid Glass capsules on macOS 26 Tahoe; plain container elsewhere or in offscreen captures.
struct NativeGlassDockContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        if #available(macOS 26.0, *), !AppPreviewSession.isActive {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Applies native macOS 26 Liquid Glass to floating control capsules, with a specular frosted glass fallback.
struct NativeLiquidGlassCapsule: ViewModifier {
    var interactive = true
    @Environment(\.colorScheme) private var colorScheme

    init(interactive: Bool = true) {
        self.interactive = interactive
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 26.0, *), !AppPreviewSession.isActive {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    private func fallbackGlass(_ content: Content) -> some View {
        let rim = LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.16), Color.white.opacity(0.05)]
                : [Color.white.opacity(0.95), Color.black.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
        return content
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(NativeTimeMachinePalette.glassFallback.opacity(colorScheme == .dark ? 0.72 : 0.84)))
            }
            .overlay(Capsule().strokeBorder(rim, lineWidth: 0.6))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.06), radius: 14, y: 5)
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.03), radius: 2, y: 1)
    }
}

struct NativeGlassModeSwitcher<Mode: RawRepresentable & CaseIterable & Hashable & Identifiable>: View
where Mode.RawValue == String, Mode.AllCases: RandomAccessCollection {
    @Binding var selection: Mode
    let reducedMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases) { item in
                let isSelected = selection == item
                Button {
                    withAnimation(reducedMotion ? .easeOut(duration: 0.08) : .spring(response: 0.24, dampingFraction: 0.85)) {
                        selection = item
                    }
                } label: {
                    Text(AppLocalization.string(item.rawValue))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? NativePalette.text : NativePalette.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(NativeTimeMachinePalette.glassInnerActive)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "stageMode", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .frame(height: 30)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }
}

struct NativeGlassRangeCapsule: View {
    @Binding var selection: Int
    let reducedMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    private let options: [(months: Int, label: String)] = [
        (6, "6个月"), (12, "1年"), (60, "5年"), (1200, "全部")
    ]

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.months) { option in
                let isSelected = selection == option.months
                Button {
                    withAnimation(reducedMotion ? .easeOut(duration: 0.08) : .spring(response: 0.24, dampingFraction: 0.85)) {
                        selection = option.months
                    }
                } label: {
                    Text(AppLocalization.string(option.label))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? NativePalette.text : NativePalette.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(NativeTimeMachinePalette.glassInnerActive)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "dockRange", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 36)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }
}

struct NativeDockIconButton: View {
    let systemName: String
    let disabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(NativePalette.text)
                .frame(width: 26, height: 26)
                .background(hovered && !disabled ? NativeTimeMachinePalette.hoverRow : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.26 : (hovered ? 1 : 0.78))
        .onHover { hovered = $0 }
    }
}

struct NativeDockHoverSlot<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var hovered = false

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: 28, height: 28)
            .background(hovered ? NativeTimeMachinePalette.hoverRow : .clear, in: Circle())
            .onHover { hovered = $0 }
    }
}

struct NativeDockHoverAction<Label: View>: View {
    let disabled: Bool
    let helpText: String
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(hovered && !disabled ? NativePalette.text : NativePalette.text.opacity(0.8))
                .background(hovered && !disabled ? NativeTimeMachinePalette.hoverRow : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .help(helpText)
        .accessibilityLabel(helpText)
        .onHover { hovered = $0 }
    }
}

// MARK: - Editorial Typography & Minimalist Donut Inspector

struct NativeEditorialMoney: View {
    let amount: Double
    var heroSize: CGFloat = 46
    let reducedMotion: Bool
    var animateNumericTransition: Bool = true

    private var components: (prefix: String, integer: String, fraction: String) {
        let formatted = money(amount)
        let firstDigit = formatted.firstIndex { $0.isNumber } ?? formatted.endIndex
        let prefix = String(formatted[..<firstDigit])
        let rest = String(formatted[firstDigit...])
        if let dot = rest.lastIndex(where: { $0 == "." || $0 == "," }),
           rest.distance(from: dot, to: rest.endIndex) == 3 {
            return (prefix, String(rest[..<dot]), String(rest[dot...]))
        }
        return (prefix, rest, "")
    }

    var body: some View {
        let parts = components
        let subSize = round(heroSize * 0.56)
        (Text(parts.prefix)
            .font(.system(size: subSize, weight: .medium))
            .foregroundStyle(NativePalette.secondary.opacity(0.75))
        + Text(parts.integer)
            .font(.system(size: heroSize, weight: .semibold))
            .foregroundStyle(NativePalette.text)
        + Text(parts.fraction)
            .font(.system(size: subSize, weight: .regular))
            .foregroundStyle(NativePalette.secondary.opacity(0.48)))
            .tracking(-1.4)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .contentTransition(animateNumericTransition ? (reducedMotion ? .opacity : .numericText()) : .identity)
            .financialPrivacy()
    }
}

struct NativeAssetDonut: View {
    struct Slice: Identifiable {
        let id: UUID
        let name: String
        let amount: Double
        let color: Color
    }

    let slices: [Slice]
    @Binding var hoveredID: UUID?
    var diameter: CGFloat = 128
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    init(slices: [Slice], hoveredID: Binding<UUID?>, diameter: CGFloat = 128) {
        self.slices = slices
        self._hoveredID = hoveredID
        self.diameter = diameter
    }

    private struct ArcSegment: Identifiable {
        let slice: Slice
        let startFraction: CGFloat
        let endFraction: CGFloat
        var id: UUID { slice.id }
    }

    private func makeLayout() -> (total: Double, segments: [ArcSegment]) {
        let total = slices.reduce(0) { $0 + $1.amount }
        guard total > 0 else { return (0, []) }
        let positive = slices.filter { $0.amount > 0 }
        let gap: CGFloat = positive.count > 1 ? 0.0085 : 0
        var cursor: CGFloat = 0
        let segments = positive.map { slice in
            let span = CGFloat(slice.amount / total)
            let start = cursor + gap * 0.5
            let end = max(start + 0.004, cursor + span - gap * 0.5)
            cursor += span
            return ArcSegment(slice: slice, startFraction: start, endFraction: min(1, end))
        }
        return (total, segments)
    }

    var body: some View {
        let layout = makeLayout()
        let total = layout.total
        let segments = layout.segments
        let hoveredSlice = hoveredID.flatMap { id in slices.first { $0.id == id } }
        ZStack {
            Circle()
                .stroke((colorScheme == .dark ? Color.white : Color.black).opacity(0.05), lineWidth: 10)
                .frame(width: diameter, height: diameter)

            ForEach(segments) { seg in
                let isFocused = hoveredID == seg.id
                let isDimmed = hoveredID != nil && !isFocused
                Circle()
                    .trim(from: seg.startFraction, to: seg.endFraction)
                    .stroke(seg.slice.color, style: StrokeStyle(lineWidth: isFocused ? 13 : 10, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .frame(width: diameter, height: diameter)
                    .opacity(isDimmed ? 0.34 : 1)
            }

            VStack(spacing: 2) {
                if let hoveredSlice, total > 0 {
                    Text(hoveredSlice.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NativePalette.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: diameter - 34)
                    Text((hoveredSlice.amount / total).formatted(.percent.precision(.fractionLength(1))))
                        .font(.system(size: 18, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.accent)
                        .financialPrivacy()
                } else {
                    Text(AppLocalization.string("总资产"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(NativePalette.secondary)
                    Text("¥" + total.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(AppLocalization.currentLocale)))
                        .font(.system(size: 17, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: diameter - 28)
                        .financialPrivacy()
                }
            }
        }
        .frame(width: diameter + 14, height: diameter + 14)
        .contentShape(Circle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let center = (diameter + 14) / 2
                let dx = location.x - center
                let dy = location.y - center
                let distance = hypot(dx, dy)
                let inner = diameter / 2 - 14
                let outer = diameter / 2 + 10
                let nextID: UUID?
                if distance >= inner, distance <= outer {
                    var angle = atan2(dy, dx) + .pi / 2
                    if angle < 0 { angle += 2 * .pi }
                    let fraction = angle / (2 * .pi)
                    nextID = segments.first { fraction >= $0.startFraction && fraction <= $0.endFraction }?.id
                } else {
                    nextID = nil
                }
                if nextID != hoveredID { hoveredID = nextID }
            case .ended:
                if hoveredID != nil { hoveredID = nil }
            }
        }
        .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: hoveredID)
    }
}

struct NativeMinimalInspectorRow: View {
    let name: String
    let amountText: String
    let share: Double
    let iconKey: String?
    let group: AssetGroup?
    let tone: Color
    let highlighted: Bool
    let onHover: (Bool) -> Void
    @State private var localHover = false

    init(name: String, amountText: String, share: Double, iconKey: String?, group: AssetGroup?,
         tone: Color, highlighted: Bool, onHover: @escaping (Bool) -> Void) {
        self.name = name
        self.amountText = amountText
        self.share = share
        self.iconKey = iconKey
        self.group = group
        self.tone = tone
        self.highlighted = highlighted
        self.onHover = onHover
    }

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(NativeTimeMachinePalette.iconWell)
                .frame(width: 28, height: 28)
                .overlay {
                    NativeAssetIcon(key: iconKey, group: group, title: name, size: 15)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NativePalette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 5) {
                    Circle()
                        .fill(tone)
                        .frame(width: 5, height: 5)
                    Text(share.formatted(.percent.precision(.fractionLength(1))))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .financialPrivacy()
                }
            }

            Spacer(minLength: 6)

            Text(amountText)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NativePalette.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .financialPrivacy()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background((localHover || highlighted) ? NativeTimeMachinePalette.hoverRow : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { inside in
            localHover = inside
            onHover(inside)
        }
    }
}

// MARK: - Cinema Interactive Area Chart

struct NativeTimeMachineChart: View {
    let summaries: [TimeMachineSnapshotProjection]
    let revision: String
    let showsTotalAssets: Bool
    let showsGoldEquivalent: Bool
    let selection: Int?
    let onHover: (Int?) -> Void
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: Int?
    @State private var domain: (low: Double, span: Double) = (0, 1)
    @State private var sampled: [(offset: Int, element: TimeMachineSnapshotProjection)] = []
    @State private var goldPlot = NativeGoldEquivalentPlot([])

    init(summaries: [TimeMachineSnapshotProjection], revision: String, showsTotalAssets: Bool,
         showsGoldEquivalent: Bool, selection: Int?,
         onHover: @escaping (Int?) -> Void, onSelect: @escaping (Int) -> Void) {
        self.summaries = summaries
        self.revision = revision
        self.showsTotalAssets = showsTotalAssets
        self.showsGoldEquivalent = showsGoldEquivalent
        self.selection = selection
        self.onHover = onHover
        self.onSelect = onSelect
    }

    private var goldAxisVisible: Bool { showsGoldEquivalent && goldPlot.hasValues }
    private var goldColor: Color { NativeTimeMachinePalette.sageSemantic }

    var body: some View {
        GeometryReader { geometry in
            let topPad: CGFloat = 16
            let bottomPad: CGFloat = 24
            let leadingAxis: CGFloat = goldAxisVisible ? 52 : 0
            let trailingAxis: CGFloat = goldAxisVisible ? 64 : 56
            let plotRect = CGRect(
                x: leadingAxis,
                y: topPad,
                width: max(1, geometry.size.width - leadingAxis - trailingAxis),
                height: max(1, geometry.size.height - topPad - bottomPad)
            )
            ZStack(alignment: .topLeading) {
                if !summaries.isEmpty {
                    NativeTimeMachineChartCanvas(
                        revision: revision,
                        size: geometry.size,
                        plot: plotRect,
                        colorScheme: colorScheme,
                        showsTotalAssets: showsTotalAssets,
                        goldAxisVisible: goldAxisVisible,
                        domain: domain,
                        firstDate: summaries.first?.date,
                        lastDate: summaries.last?.date,
                        sampled: sampled,
                        goldPlot: goldPlot,
                        goldColor: goldColor
                    )
                    .equatable()
                    .allowsHitTesting(false)

                    if hovered == nil, let selection, summaries.indices.contains(selection) {
                        selectionAnchor(for: summaries[selection], plot: plotRect)
                            .allowsHitTesting(false)
                    }

                    if let index = hovered, summaries.indices.contains(index) {
                        hoverOverlay(for: summaries[index], plot: plotRect)
                            .allowsHitTesting(false)
                    }

                    Color.clear
                        .frame(width: plotRect.width, height: plotRect.height + topPad)
                        .offset(x: plotRect.minX, y: 0)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                let ratio = min(1, max(0, location.x / plotRect.width))
                                let next = nearest(ratio)
                                if next != hovered {
                                    hovered = next
                                    onHover(next)
                                }
                            case .ended:
                                hovered = nil
                                onHover(nil)
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let ratio = min(1, max(0, value.location.x / plotRect.width))
                                    if let next = nearest(ratio) {
                                        hovered = next
                                        onHover(next)
                                    }
                                }
                                .onEnded { value in
                                    let ratio = min(1, max(0, value.location.x / plotRect.width))
                                    if let next = nearest(ratio) {
                                        hovered = nil
                                        onSelect(next)
                                    }
                                }
                        )
                } else {
                    Text(AppLocalization.string("暂无资产记录"))
                        .font(NativeStyle.FontRole.body)
                        .foregroundStyle(NativePalette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear(perform: refreshPlot)
        .onChange(of: revision) { _, _ in refreshPlot() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalization.string("资产走势"))
        .accessibilityValue(summaries.last.map {
            AppLocalization.format("总资产 %@，净资产 %@", NativeHomeStyle.amount($0.totalAssets), NativeHomeStyle.amount($0.totalAssets - $0.totalLiabilities))
        } ?? AppLocalization.string("暂无资产记录"))
    }

    private func selectionAnchor(for summary: TimeMachineSnapshotProjection, plot: CGRect) -> some View {
        let netPt = screenPoint(for: summary, net: true, plot: plot)
        let totalPt = screenPoint(for: summary, net: false, plot: plot)
        let coreFill = colorScheme == .dark ? NativeTimeMachinePalette.cinemaDepth : NativePalette.canvas
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(LinearGradient(
                    colors: [NativePalette.accent.opacity(0.28), NativePalette.accent.opacity(0.03)],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(width: 1, height: plot.height)
                .offset(x: netPt.x - 0.5, y: plot.minY)

            if showsTotalAssets {
                Circle()
                    .fill(NativePalette.chartSecondary)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 6.5, height: 6.5)
                    .position(totalPt)
            }

            if goldAxisVisible, let goldVal = NativeGoldEquivalentPlot.value(summary) {
                let gy = plot.minY + (1 - (goldVal - goldPlot.low) / goldPlot.span) * plot.height
                Circle()
                    .fill(goldColor)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 6.5, height: 6.5)
                    .position(x: netPt.x, y: gy)
            }

            Circle()
                .fill(NativePalette.accent.opacity(0.14))
                .frame(width: 24, height: 24)
                .position(netPt)
            Circle()
                .fill(NativePalette.accent)
                .frame(width: 10, height: 10)
                .position(netPt)
            Circle()
                .fill(coreFill)
                .frame(width: 4.5, height: 4.5)
                .position(netPt)
        }
    }

    private func hoverOverlay(for summary: TimeMachineSnapshotProjection, plot: CGRect) -> some View {
        let netPt = screenPoint(for: summary, net: true, plot: plot)
        let totalPt = screenPoint(for: summary, net: false, plot: plot)
        let coreFill = colorScheme == .dark ? NativeTimeMachinePalette.cinemaDepth : NativePalette.canvas
        let tooltipWidth: CGFloat = 176
        let placeLeft = netPt.x + 16 + tooltipWidth > plot.maxX
        let tooltipX = placeLeft ? max(plot.minX + 4, netPt.x - 16 - tooltipWidth) : min(plot.maxX - tooltipWidth - 4, netPt.x + 16)

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(NativePalette.accent.opacity(0.45))
                .frame(width: 1, height: plot.height)
                .offset(x: netPt.x - 0.5, y: plot.minY)

            if showsTotalAssets {
                Circle()
                    .fill(NativePalette.chartSecondary)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 7.5, height: 7.5)
                    .position(totalPt)
            }

            if goldAxisVisible, let goldVal = NativeGoldEquivalentPlot.value(summary) {
                let gy = plot.minY + (1 - (goldVal - goldPlot.low) / goldPlot.span) * plot.height
                Circle()
                    .fill(goldColor)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 7.5, height: 7.5)
                    .position(x: netPt.x, y: gy)
            }

            Circle()
                .fill(NativePalette.accent.opacity(0.22))
                .frame(width: 24, height: 24)
                .position(netPt)
            Circle()
                .fill(NativePalette.accent)
                .overlay(Circle().strokeBorder(coreFill, lineWidth: 2))
                .frame(width: 10.5, height: 10.5)
                .position(netPt)

            VStack(alignment: .leading, spacing: 5) {
                Text(summary.date.formatted(.dateTime.year().month().day().locale(AppLocalization.currentLocale)))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NativePalette.text)
                    .monospacedDigit()
                tooltipRow(color: NativePalette.accent, label: "净资产", value: money(summary.totalAssets - summary.totalLiabilities))
                if showsTotalAssets {
                    tooltipRow(color: NativePalette.chartSecondary, label: "总资产", value: money(summary.totalAssets))
                }
                if showsGoldEquivalent {
                    let goldText = NativeGoldEquivalentPlot.value(summary)
                        .map { $0.formatted(.number.precision(.fractionLength(0...4))) + " g" } ?? "—"
                    tooltipRow(color: goldColor, label: "等值黄金", value: goldText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: tooltipWidth, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(NativeTimeMachinePalette.popoverSurface.opacity(0.96))
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NativeTimeMachinePalette.hairline, lineWidth: 0.6))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.32 : 0.08), radius: 8, y: 3)
            .offset(x: tooltipX, y: plot.minY + 4)
        }
    }

    private func tooltipRow(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 5.5, height: 5.5)
            Text(AppLocalization.string(label))
                .font(.system(size: 11))
                .foregroundStyle(NativePalette.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NativePalette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func screenPoint(for summary: TimeMachineSnapshotProjection, net: Bool, plot: CGRect) -> CGPoint {
        let first = summaries.first?.date.timeIntervalSinceReferenceDate ?? 0
        let last = summaries.last?.date.timeIntervalSinceReferenceDate ?? 1
        let xRatio = summaries.count == 1 ? 1 : (summary.date.timeIntervalSinceReferenceDate - first) / max(last - first, 1)
        let value = summary.totalAssets - (net ? summary.totalLiabilities : 0)
        let yRatio = 1 - (value - domain.low) / domain.span
        return CGPoint(x: plot.minX + xRatio * plot.width, y: plot.minY + yRatio * plot.height)
    }

    private func nearest(_ ratio: Double) -> Int? {
        guard let first = summaries.first, let last = summaries.last else { return nil }
        let target = first.date.timeIntervalSinceReferenceDate + ratio * last.date.timeIntervalSince(first.date)
        var low = 0, high = summaries.count
        while low < high {
            let mid = (low + high) / 2
            if summaries[mid].date.timeIntervalSinceReferenceDate < target { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return 0 }
        if low == summaries.count { return low - 1 }
        return abs(summaries[low - 1].date.timeIntervalSinceReferenceDate - target)
            <= abs(summaries[low].date.timeIntervalSinceReferenceDate - target) ? low - 1 : low
    }

    private func refreshPlot() {
        let values = summaries.flatMap {
            showsTotalAssets ? [$0.totalAssets, $0.totalAssets - $0.totalLiabilities] : [$0.totalAssets - $0.totalLiabilities]
        }.filter(\.isFinite)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let span = max(high - low, max(max(abs(low), abs(high)) * 0.02, 1))
        let paddedLow = low >= 0 ? max(0, low - span * 0.08) : low - span * 0.08
        let paddedHigh = high + span * 0.12
        func roundedStep(_ value: Double) -> Double {
            let magnitude = pow(10, floor(log10(value)))
            let fraction = value / magnitude
            return ([1.0, 2, 2.5, 5, 10].first { $0 >= fraction } ?? 10) * magnitude
        }
        var step = roundedStep((paddedHigh - paddedLow) / 3)
        var lower = floor(paddedLow / step) * step
        while lower + step * 3 < high {
            step = roundedStep(step * 1.01)
            lower = floor(paddedLow / step) * step
        }
        domain = (low: lower, span: step * 3)
        sampled = NativeStaticTrendCanvas.sample(summaries, limit: 600)
        goldPlot = NativeGoldEquivalentPlot(summaries)
        hovered = nil
    }

}

/// Static chart backdrop cached via Equatable so hover/scrub never redraws curves, area gradients, or axes.
private struct NativeTimeMachineChartCanvas: View, Equatable {
    let revision: String
    let size: CGSize
    let plot: CGRect
    let colorScheme: ColorScheme
    let showsTotalAssets: Bool
    let goldAxisVisible: Bool
    let domain: (low: Double, span: Double)
    let firstDate: Date?
    let lastDate: Date?
    let sampled: [(offset: Int, element: TimeMachineSnapshotProjection)]
    let goldPlot: NativeGoldEquivalentPlot
    let goldColor: Color

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision
            && lhs.size == rhs.size
            && lhs.plot == rhs.plot
            && lhs.colorScheme == rhs.colorScheme
            && lhs.showsTotalAssets == rhs.showsTotalAssets
            && lhs.goldAxisVisible == rhs.goldAxisVisible
            && lhs.firstDate == rhs.firstDate
            && lhs.lastDate == rhs.lastDate
            && lhs.sampled.count == rhs.sampled.count
    }

    var body: some View {
        Canvas { graphics, _ in
            drawGrid(in: &graphics, plot: plot)
            drawSeries(in: &graphics, plot: plot)
            drawAxes(in: &graphics, plot: plot)
        }
    }

    private func screenPoint(for summary: TimeMachineSnapshotProjection, net: Bool, plot: CGRect) -> CGPoint {
        let first = firstDate?.timeIntervalSinceReferenceDate ?? 0
        let last = lastDate?.timeIntervalSinceReferenceDate ?? 1
        let xRatio = sampled.count == 1 ? 1 : (summary.date.timeIntervalSinceReferenceDate - first) / max(last - first, 1)
        let value = summary.totalAssets - (net ? summary.totalLiabilities : 0)
        let yRatio = 1 - (value - domain.low) / domain.span
        return CGPoint(x: plot.minX + xRatio * plot.width, y: plot.minY + yRatio * plot.height)
    }

    private func drawGrid(in graphics: inout GraphicsContext, plot: CGRect) {
        let dashStyle = StrokeStyle(lineWidth: 0.5, dash: [2, 5])
        for tick in 0..<4 {
            let y = plot.minY + plot.height * CGFloat(tick) / 3
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            if tick == 3 {
                graphics.stroke(line, with: .color(NativeTimeMachinePalette.hairline), lineWidth: 0.6)
            } else {
                graphics.stroke(line, with: .color(NativeTimeMachinePalette.gridLine), style: dashStyle)
            }
        }
    }

    private func drawSeries(in graphics: inout GraphicsContext, plot: CGRect) {
        guard !sampled.isEmpty else { return }
        let netPoints = sampled.map { screenPoint(for: $0.element, net: true, plot: plot) }
        let totalPoints = sampled.map { screenPoint(for: $0.element, net: false, plot: plot) }

        if netPoints.count > 1 {
            let netCurve = Self.curvePath(points: netPoints)
            var area = netCurve
            area.addLine(to: CGPoint(x: netPoints.last!.x, y: plot.maxY))
            area.addLine(to: CGPoint(x: netPoints.first!.x, y: plot.maxY))
            area.closeSubpath()

            let topAlpha = colorScheme == .dark ? 0.30 : 0.20
            let midAlpha = colorScheme == .dark ? 0.08 : 0.055
            graphics.fill(
                area,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: NativePalette.accent.opacity(topAlpha), location: 0),
                        .init(color: NativePalette.accent.opacity(midAlpha), location: 0.62),
                        .init(color: NativePalette.accent.opacity(0), location: 1)
                    ]),
                    startPoint: CGPoint(x: plot.midX, y: plot.minY),
                    endPoint: CGPoint(x: plot.midX, y: plot.maxY)
                )
            )

            if showsTotalAssets {
                let totalCurve = Self.curvePath(points: totalPoints)
                graphics.stroke(
                    totalCurve,
                    with: .color(NativePalette.chartSecondary.opacity(colorScheme == .dark ? 0.52 : 0.58)),
                    style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
                )
            }

            graphics.stroke(
                netCurve,
                with: .color(NativePalette.accent.opacity(colorScheme == .dark ? 0.25 : 0.14)),
                style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            )
            graphics.stroke(
                netCurve,
                with: .color(NativePalette.accent),
                style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            )
        }

        if goldAxisVisible {
            let transform = CGAffineTransform(translationX: plot.minX, y: plot.minY)
                .scaledBy(x: plot.width, y: plot.height)
            graphics.stroke(
                goldPlot.path.applying(transform),
                with: .color(goldColor),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 3])
            )
        }
    }

    private func drawAxes(in graphics: inout GraphicsContext, plot: CGRect) {
        let labelFont = Font.system(size: 10.5).monospacedDigit()
        let labelColor = NativePalette.secondary.opacity(0.68)

        for tick in 0..<4 {
            let y = plot.minY + plot.height * CGFloat(tick) / 3
            let value = domain.low + domain.span * (1 - Double(tick) / 3)
            let formatted = "¥" + value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(AppLocalization.currentLocale))
            let text = Text(formatted).font(labelFont).foregroundStyle(labelColor)
            if goldAxisVisible {
                graphics.draw(text, at: CGPoint(x: plot.minX - 8, y: y), anchor: .trailing)
                let goldValue = goldPlot.low + goldPlot.span * (1 - Double(tick) / 3)
                let goldText = Text(goldValue.formatted(.number.precision(.significantDigits(1...4))) + " g")
                    .font(labelFont).foregroundStyle(goldColor)
                graphics.draw(goldText, at: CGPoint(x: plot.maxX + 12, y: y), anchor: .leading)
            } else {
                graphics.draw(text, at: CGPoint(x: plot.maxX + 14, y: y), anchor: .leading)
            }
        }

        guard let first = firstDate, let last = lastDate else { return }
        let span = last.timeIntervalSince(first)
        let tickCount = span <= 0 ? 1 : (plot.width >= 520 ? 4 : 3)
        let y = plot.maxY + 13
        for tick in 0..<tickCount {
            let ratio = tickCount == 1 ? 1.0 : Double(tick) / Double(tickCount - 1)
            let date = first.addingTimeInterval(span * ratio)
            let x = plot.minX + plot.width * ratio
            let anchor: UnitPoint = tickCount == 1 ? .trailing : (tick == 0 ? .leading : (tick == tickCount - 1 ? .trailing : .center))
            let formatted = date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(AppLocalization.currentLocale))
            graphics.draw(Text(formatted).font(labelFont).foregroundStyle(labelColor), at: CGPoint(x: x, y: y), anchor: anchor)
        }
    }

    /// Fritsch-Carlson monotone cubic spline for smooth, overshoot-free curves on moderate series.
    private static func curvePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        let n = points.count
        guard n > 1 else { return path }
        if n == 2 || n > 160 {
            for point in points.dropFirst() { path.addLine(to: point) }
            return path
        }
        var dx = [CGFloat](repeating: 0, count: n - 1)
        var slopes = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            dx[i] = max(points[i + 1].x - points[i].x, 1e-4)
            slopes[i] = (points[i + 1].y - points[i].y) / dx[i]
        }
        var m = [CGFloat](repeating: 0, count: n)
        m[0] = slopes[0]
        m[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            if slopes[i - 1] * slopes[i] <= 0 {
                m[i] = 0
            } else {
                m[i] = (slopes[i - 1] + slopes[i]) * 0.5
            }
        }
        for i in 0..<(n - 1) {
            if abs(slopes[i]) < 1e-6 {
                m[i] = 0; m[i + 1] = 0
            } else {
                let a = m[i] / slopes[i]
                let b = m[i + 1] / slopes[i]
                let norm = a * a + b * b
                if norm > 9 {
                    let tau = 3 / sqrt(norm)
                    m[i] = tau * a * slopes[i]
                    m[i + 1] = tau * b * slopes[i]
                }
            }
        }
        for i in 0..<(n - 1) {
            let third = dx[i] / 3
            let c1 = CGPoint(x: points[i].x + third, y: points[i].y + m[i] * third)
            let c2 = CGPoint(x: points[i + 1].x - third, y: points[i + 1].y - m[i + 1] * third)
            path.addCurve(to: points[i + 1], control1: c1, control2: c2)
        }
        return path
    }
}

struct NativeStaticTrendCanvas: View, Equatable {
    let summaries: [TimeMachineSnapshotProjection]
    let revision: UInt64
    private let gold = NativePalette.chartSecondary
    private let green = NativePalette.accent

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision
            && lhs.summaries.count == rhs.summaries.count
            && lhs.summaries.first?.id == rhs.summaries.first?.id
            && lhs.summaries.last?.id == rhs.summaries.last?.id
    }

    var body: some View {
        Canvas { graphics, size in
            guard summaries.count > 1 else { return }
            let sampled = Self.sample(summaries, limit: 600)
            let allValues = sampled.flatMap { [$0.element.totalAssets, $0.element.totalAssets - $0.element.totalLiabilities] }
            let low = (allValues.min() ?? 0) * 0.95
            let high = max((allValues.max() ?? 1) * 1.05, low + 1)
            let start = summaries[0].date.timeIntervalSinceReferenceDate
            let end = summaries[summaries.count - 1].date.timeIntervalSinceReferenceDate
            let plot = CGRect(x: 48, y: 6, width: max(size.width - 56, 1), height: max(size.height - 30, 1))
            for tick in 0...3 {
                let fraction = Double(tick) / 3
                let y = plot.maxY - fraction * plot.height
                var grid = Path()
                grid.move(to: CGPoint(x: plot.minX, y: y))
                grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                graphics.stroke(grid, with: .color(.secondary.opacity(0.22)), lineWidth: 0.7)
                let amount = low + fraction * (high - low)
                let label = amount.formatted(.number.notation(.compactName).precision(.fractionLength(0)))
                graphics.draw(Text(label).font(NativeStyle.FontRole.chartLabel).foregroundStyle(NativePalette.secondary),
                              at: CGPoint(x: 0, y: y), anchor: .leading)
            }
            for tick in 0...3 {
                let ratio = Double(tick) / 3
                let x = plot.minX + ratio * plot.width
                let date = Date(timeIntervalSinceReferenceDate: start + ratio * (end - start))
                graphics.draw(Text(date.formatted(.dateTime.month(.abbreviated).year()))
                    .font(NativeStyle.FontRole.chartLabel).foregroundStyle(NativePalette.secondary),
                              at: CGPoint(x: x, y: plot.maxY + 11),
                              anchor: tick == 0 ? .leading : (tick == 3 ? .trailing : .center))
            }
            func point(_ entry: (offset: Int, element: TimeMachineSnapshotProjection), net: Bool) -> CGPoint {
                let x = plot.minX + (entry.element.date.timeIntervalSinceReferenceDate - start)
                    / max(end - start, 1) * plot.width
                let value = net ? entry.element.totalAssets - entry.element.totalLiabilities : entry.element.totalAssets
                return CGPoint(x: x, y: plot.maxY - (value - low) / (high - low) * plot.height)
            }
            for net in [false, true] {
                var path = Path()
                for (position, entry) in sampled.enumerated() {
                    let p = point(entry, net: net)
                    if position == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                graphics.stroke(path, with: .color(net ? green : gold), lineWidth: 1.6)
            }
        }
    }

    /// Keeps the first, last, and both extrema of each bucket; at most 600 points.
    static func validatesExtrema(_ source: [TimeMachineSnapshotProjection]) -> Bool {
        guard !source.isEmpty else { return true }
        let reduced = sample(source, limit: 600).map(\.element)
        guard reduced.count <= 600,
              reduced.first?.id == source.first?.id,
              reduced.last?.id == source.last?.id else { return false }
        let sourceAssets = source.map(\.totalAssets)
        let reducedAssets = reduced.map(\.totalAssets)
        let sourceNet = source.map { $0.totalAssets - $0.totalLiabilities }
        let reducedNet = reduced.map { $0.totalAssets - $0.totalLiabilities }
        return sourceAssets.min() == reducedAssets.min()
            && sourceAssets.max() == reducedAssets.max()
            && sourceNet.min() == reducedNet.min()
            && sourceNet.max() == reducedNet.max()
    }

    /// Keeps the first, last, and both extrema of each bucket; at most 600 points.
    static func sample(_ source: [TimeMachineSnapshotProjection], limit: Int) -> [EnumeratedSequence<[TimeMachineSnapshotProjection]>.Element] {
        if source.count <= limit { return Array(source.enumerated()) }
        let interior = source.count - 2
        let buckets = max(1, (limit - 2) / 4)
        var indices = [0]
        for bucket in 0..<buckets {
            let start = 1 + interior * bucket / buckets
            let end = min(source.count - 1, 1 + interior * (bucket + 1) / buckets)
            guard start < end else { continue }
            let slice = start..<end
            let assetsLow = slice.min(by: { source[$0].totalAssets < source[$1].totalAssets })!
            let assetsHigh = slice.max(by: { source[$0].totalAssets < source[$1].totalAssets })!
            let netLow = slice.min(by: { source[$0].totalAssets - source[$0].totalLiabilities < source[$1].totalAssets - source[$1].totalLiabilities })!
            let netHigh = slice.max(by: { source[$0].totalAssets - source[$0].totalLiabilities < source[$1].totalAssets - source[$1].totalLiabilities })!
            indices.append(contentsOf: Set([assetsLow, assetsHigh, netLow, netHigh]).sorted())
        }
        indices.append(source.count - 1)
        return indices.map { (offset: $0, element: source[$0]) }
    }
}
