import AppKit
import AuthenticationServices
import Charts
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications


struct NativeTimeMachineComparison {
    let amount: Double?
    let percentage: Double?

    init(current: Double?, baseline: Double?) {
        guard let current, let baseline, current.isFinite, baseline.isFinite,
              (current - baseline).isFinite else {
            amount = nil; percentage = nil
            return
        }
        amount = current - baseline
        let ratio = baseline == 0 ? nil : amount.map { $0 / abs(baseline) }
        percentage = ratio.flatMap { $0.isFinite ? $0 : nil }
    }
}

struct NativeTimeMachineView: View {
    @AppStorage("dashboard.amountsVisible", store: AppPrivacyPreferences.defaults) private var amountsVisible = true
    private enum StageMode: String, CaseIterable, Identifiable {
        case trend = "资产走势"
        case calendar = "净资产变动"
        var id: String { rawValue }
    }
    private struct DetailRow: Identifiable {
        let id: UUID
        let name: String
        let amount: Double
        let order: Int
        let icon: String?
        let group: AssetGroup?
    }
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @ObservedObject var history: NativeHistoryModel
    @State private var mode: StageMode = .trend
    @State private var selectedIndex: Int?
    @State private var hoveredIndex: Int?
    @State private var hoveredAssetID: UUID?
    @State private var selectedSnapshot: AssetSnapshot?
    @State private var detailRows: [DetailRow] = []
    @State private var assetRows: [DetailRow] = []
    @State private var liabilityRows: [DetailRow] = []
    @State private var assetSlices: [NativeAssetDonut.Slice] = []
    @State private var summaryIndexByID: [UUID: Int] = [:]
    @State private var detailError: String?
    @State private var videoTask: Task<Void, Never>?
    @State private var isExportingVideo = false
    @State private var videoError: String?
    @State private var detailFetchSamples: [Double] = []
    @StateObject private var hoverSamples = NativeHoverSamples()
    @State private var hoverStartedAt: UInt64 = 0
    @State private var visibleMonths = 6
    @State private var chartData: [TimeMachineSnapshotProjection] = []
    @State private var chartStart = 0
    @State private var chartRevision = 0
    @State private var showsTotalAssets = true
    @State private var showsGoldEquivalent = false
    @AppStorage(AssetChangePreferences.key, store: AssetChangePreferences.defaults)
    private var changeColorRaw = AssetChangeColorScheme.region.rawValue
    private var changeColors: AssetChangeColorScheme { AssetChangeColorScheme(rawValue: changeColorRaw) ?? .region }

    private var summaries: [TimeMachineSnapshotProjection] { history.summaries }
    private var activeIndex: Int? { hoveredIndex ?? selectedIndex }
    private var active: TimeMachineSnapshotProjection? {
        guard let activeIndex, summaries.indices.contains(activeIndex) else { return nil }
        return summaries[activeIndex]
    }
    private var selectedSummary: TimeMachineSnapshotProjection? {
        guard let selectedIndex, summaries.indices.contains(selectedIndex) else { return nil }
        return summaries[selectedIndex]
    }
    private var chartSelectedIndex: Int? {
        guard let selectedIndex else { return nil }
        let translated = selectedIndex - chartStart
        return chartData.indices.contains(translated) ? translated : nil
    }
    private var isShowingLatest: Bool {
        guard let selectedIndex else { return true }
        return selectedIndex >= summaries.count - 1
    }
    private var dateRailIndices: [Int] {
        guard !summaries.isEmpty else { return [] }
        let center = selectedIndex ?? summaries.count - 1
        let lower = max(0, min(center - 4, summaries.count - 9))
        return Array(lower..<min(lower + 9, summaries.count))
    }

    var body: some View {
        GeometryReader { geometry in
            let splitLayout = geometry.size.width >= 800
            let compact = geometry.size.width < 960
            let inspectorWidth = min(332, max(268, floor(geometry.size.width * 0.29)))
            let stageWidth = splitLayout ? max(1, geometry.size.width - inspectorWidth - 0.5) : geometry.size.width

            if splitLayout {
                HStack(spacing: 0) {
                    cinemaStage(width: stageWidth, compact: compact)
                        .frame(width: stageWidth, height: geometry.size.height)
                        .clipped()

                    Rectangle()
                        .fill(NativeTimeMachinePalette.hairline)
                        .frame(width: 0.5)

                    inspectorPane(embedded: false, compact: compact)
                        .frame(width: inspectorWidth, height: geometry.size.height)
                        .background(NativeTimeMachinePalette.inspector)
                        .clipped()
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        cinemaStage(width: stageWidth, compact: true)
                            .frame(minHeight: 540)
                        Rectangle()
                            .fill(NativeTimeMachinePalette.hairline)
                            .frame(height: 0.5)
                        inspectorPane(embedded: true, compact: true)
                            .background(NativeTimeMachinePalette.inspector)
                    }
                }
            }
        }
        .modifier(NativeWorkspaceSurface())
        .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: isExportingVideo)
        .overlay(alignment: .topLeading) {
            if AppPreviewSession.isActive,
               ProcessInfo.processInfo.arguments.contains("-macPerfInteractionOutput") {
                NativeHoverPresentationProbe(startedAt: hoverStartedAt, samples: hoverSamples)
                    .frame(width: 1, height: 1).allowsHitTesting(false)
            }
        }
        .onChange(of: selectedIndex) { _, newIndex in
            hoveredAssetID = nil
            loadDetail(at: newIndex)
        }
        .onChange(of: visibleMonths) { _, _ in rebuildChartData() }
        .onChange(of: history.generation) { _, _ in rebuildChartData() }
        .onChange(of: summaries.count) { _, count in
            if selectedIndex == nil, count > 0 { selectedIndex = count - 1 }
        }
        .onAppear {
            if AppPreviewSession.isActive, ProcessInfo.processInfo.arguments.contains("-openTimeMachineCalendar") {
                mode = .calendar
            }
            rebuildChartData()
            if selectedIndex == nil, !summaries.isEmpty { selectedIndex = summaries.count - 1 }
        }
        .onDisappear {
            selectedSnapshot = nil
            detailRows = []
            assetRows = []
            liabilityRows = []
            assetSlices = []
            summaryIndexByID = [:]
            chartData = []
            hoveredIndex = nil
            hoveredAssetID = nil
            videoTask?.cancel()
            videoTask = nil
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-macPerfAutoBrowse"), summaries.count > 1 else { return }
            visibleMonths = 1200
            try? await Task.sleep(for: .milliseconds(100))
            let step = max(1, summaries.count / 150)
            for (position, index) in stride(from: 0, to: summaries.count, by: step).enumerated() {
                guard !Task.isCancelled else { break }
                hoverStartedAt = DispatchTime.now().uptimeNanoseconds
                hoveredIndex = index
                if position.isMultiple(of: 15) { selectedIndex = index }
                try? await Task.sleep(for: .milliseconds(15))
            }
            hoveredIndex = nil
            selectedIndex = summaries.count - 1
            try? await Task.sleep(for: .milliseconds(100))
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-macPerfInteractionOutput"),
               arguments.indices.contains(index + 1), !detailFetchSamples.isEmpty {
                let sorted = detailFetchSamples.sorted()
                let position = min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)
                var result: [String: Double] = [
                    "detailFetchP95Milliseconds": sorted[position],
                    "sampleCount": Double(sorted.count)
                ]
                let hover = hoverSamples.milliseconds.sorted()
                if !hover.isEmpty {
                    let p95 = min(hover.count - 1, Int(ceil(Double(hover.count) * 0.95)) - 1)
                    result["hoverPresentationP95Milliseconds"] = hover[p95]
                    result["hoverSampleCount"] = Double(hover.count)
                }
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]) {
                    try? data.write(to: URL(fileURLWithPath: arguments[index + 1]))
                }
            }
        }
    }

    // MARK: - Left Cinema Stage

    private func cinemaStage(width: CGFloat, compact: Bool) -> some View {
        let padH: CGFloat = compact ? 24 : 36
        let padTop: CGFloat = compact ? 20 : 28
        return ZStack(alignment: .bottom) {
            stageBackdrop

            VStack(alignment: .leading, spacing: 0) {
                heroHeader(stageWidth: width, compact: compact)
                    .padding(.horizontal, padH)
                    .padding(.top, padTop)

                Group {
                    if mode == .trend {
                        trendStage(padH: padH, compact: compact)
                            .transition(.opacity)
                    } else {
                        calendarStage(padH: padH)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: mode)

                if let videoError {
                    Text(videoError)
                        .font(NativeStyle.FontRole.caption)
                        .foregroundStyle(AssetTheme.accentOrange)
                        .padding(.horizontal, padH)
                        .padding(.bottom, 6)
                }
            }
            .padding(.bottom, compact ? 68 : 78)

            floatingGlassDock(stageWidth: width, compact: compact)
                .padding(.horizontal, padH)
                .padding(.bottom, compact ? 18 : 24)
        }
    }

    private var stageBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [NativePalette.canvas, NativeTimeMachinePalette.cinemaDepth]
                    : [NativePalette.canvas, NativePalette.canvas],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [
                    NativePalette.accent.opacity(colorScheme == .dark ? 0.055 : 0.032),
                    .clear
                ],
                center: UnitPoint(x: 0.72, y: 0.42),
                startRadius: 20,
                endRadius: 420
            )
        }
        .allowsHitTesting(false)
    }

    private func heroHeader(stageWidth: CGFloat, compact: Bool) -> some View {
        let assets = active?.totalAssets ?? 0
        let liabilities = active?.totalLiabilities ?? 0
        let net = assets - liabilities
        let debtRatio = assets > 0 && liabilities > 0 ? liabilities / assets : nil
        let periodTint = periodComparison.amount.map { NativeTimeMachinePalette.semanticColor($0, scheme: changeColors) } ?? NativePalette.secondary
        let inlineHeroDelta = stageWidth < 660
        let dividerPad: CGFloat = compact ? 9 : 13

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(AppLocalization.string("主资产"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(NativePalette.secondary)
                            .fixedSize()
                        if hoveredIndex != nil, let active {
                            Circle()
                                .fill(NativePalette.accent)
                                .frame(width: 5.5, height: 5.5)
                            Text(active.date.formatted(Date.FormatStyle().year().month().day()
                                .locale(AppLocalization.currentLocale)))
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(NativePalette.accent)
                                .transition(.opacity)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        NativeEditorialMoney(
                            amount: assets,
                            heroSize: compact ? 38 : 46,
                            reducedMotion: reducedMotion || NativeHomeStyle.previewReduced,
                            animateNumericTransition: hoveredIndex == nil
                        )
                        if inlineHeroDelta, let amount = previousComparison.amount {
                            inlineDelta(amount: amount, percentage: previousComparison.percentage, compact: true)
                        }
                    }
                }

                Spacer(minLength: 10)

                NativeGlassModeSwitcher(
                    selection: $mode,
                    reducedMotion: reducedMotion || NativeHomeStyle.previewReduced
                )
                .fixedSize()
            }

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if !inlineHeroDelta, let amount = previousComparison.amount {
                    inlineDelta(amount: amount, percentage: previousComparison.percentage, compact: compact)
                    inlineDivider(padding: dividerPad)
                }
                inlineStat(label: "净资产", compact: compact) {
                    Text(money(net))
                        .font(.system(size: compact ? 12 : 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                        .financialPrivacy()
                }
                inlineDivider(padding: dividerPad)
                inlineStat(label: "负债", compact: compact) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(money(liabilities))
                            .font(.system(size: compact ? 12 : 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(NativePalette.text)
                            .financialPrivacy()
                        if !compact, let debtRatio {
                            Text(debtRatio.formatted(.percent.precision(.fractionLength(1))))
                                .font(.system(size: 11)).monospacedDigit()
                                .foregroundStyle(NativePalette.secondary.opacity(0.75))
                                .financialPrivacy()
                        }
                    }
                }
                inlineDivider(padding: dividerPad)
                inlineStat(label: "较期初", compact: compact) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(periodComparison.amount.map(signedMoney) ?? "—")
                            .font(.system(size: compact ? 12 : 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(periodTint)
                            .financialPrivacy()
                        if let pct = periodComparison.percentage {
                            Text(comparisonPercentage(pct))
                                .font(.system(size: compact ? 11 : 12, weight: .medium)).monospacedDigit()
                                .foregroundStyle(periodTint.opacity(0.85))
                                .financialPrivacy()
                        }
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(.top, 10)
        }
        .animation(hoveredIndex == nil ? NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced) : nil, value: selectedSummary?.id)
    }

    private func inlineDelta(amount: Double, percentage: Double?, compact: Bool) -> some View {
        let tint = NativeTimeMachinePalette.semanticColor(amount, scheme: changeColors)
        let arrow = amount > 0 ? "arrow.up.right" : (amount < 0 ? "arrow.down.right" : "minus")
        return HStack(alignment: .firstTextBaseline, spacing: 3.5) {
            Image(systemName: arrow)
                .font(.system(size: 9.5, weight: .bold))
            Text(signedMoney(amount))
                .monospacedDigit()
            if let percentage {
                Text(comparisonPercentage(percentage))
                    .monospacedDigit()
                    .opacity(0.85)
            }
        }
        .font(.system(size: compact ? 12 : 13, weight: .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.78)
        .financialPrivacy()
    }

    private func inlineStat<Content: View>(label: String, compact: Bool, @ViewBuilder value: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: compact ? 4 : 6) {
            Text(AppLocalization.string(label))
                .font(.system(size: compact ? 11 : 12))
                .foregroundStyle(NativePalette.secondary)
            value()
        }
    }

    private func inlineDivider(padding: CGFloat) -> some View {
        Rectangle()
            .fill(NativeTimeMachinePalette.hairline)
            .frame(width: 0.5, height: 11)
            .padding(.horizontal, padding)
    }

    private func trendStage(padH: CGFloat, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            seriesLegendBar
                .padding(.top, compact ? 18 : 26)

            NativeTimeMachineChart(
                summaries: chartData,
                revision: "\(chartRevision)-\(showsTotalAssets)",
                showsTotalAssets: showsTotalAssets,
                showsGoldEquivalent: showsGoldEquivalent,
                selection: chartSelectedIndex,
                onHover: { local in
                    let next = local.map { $0 + chartStart }
                    if next != hoveredIndex { hoveredIndex = next }
                },
                onSelect: { selectedIndex = $0 + chartStart; hoveredIndex = nil }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .financialPrivacy()
        }
        .padding(.horizontal, padH)
        .padding(.bottom, compact ? 14 : 20)
    }

    private var seriesLegendBar: some View {
        let emerald = NativeTimeMachinePalette.sageSemantic
        return HStack(spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(NativePalette.accent).frame(width: 6, height: 6)
                Text(AppLocalization.string("净资产"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NativePalette.text)
            }
            Button { showsTotalAssets.toggle() } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(showsTotalAssets ? NativePalette.chartSecondary : .clear)
                        .overlay(Circle().strokeBorder(NativePalette.chartSecondary.opacity(0.65), lineWidth: 1))
                        .frame(width: 6, height: 6)
                    Text(AppLocalization.string("总资产"))
                        .font(.system(size: 11.5, weight: showsTotalAssets ? .medium : .regular))
                        .foregroundStyle(showsTotalAssets ? NativePalette.secondary : NativePalette.secondary.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button { showsGoldEquivalent.toggle() } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(showsGoldEquivalent ? emerald : .clear)
                        .overlay(Circle().strokeBorder(showsGoldEquivalent ? emerald : NativePalette.secondary.opacity(0.5), lineWidth: 1))
                        .frame(width: 6, height: 6)
                    Text(AppLocalization.string("等值黄金"))
                        .font(.system(size: 11.5, weight: showsGoldEquivalent ? .medium : .regular))
                        .foregroundStyle(showsGoldEquivalent ? emerald : NativePalette.secondary.opacity(0.8))
                    if showsGoldEquivalent {
                        Text(active.flatMap(NativeGoldEquivalentPlot.value)
                            .map { $0.formatted(.number.precision(.fractionLength(0...4))) + " g" } ?? "—")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(emerald)
                            .financialPrivacy()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func calendarStage(padH: CGFloat) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(NativeTimeMachinePalette.hairline)
                    .frame(height: 0.5)
                    .padding(.vertical, 20)
                NativeAssetChangeCalendar(summaries: summaries, revision: history.generation,
                    selectedID: active?.id, selectedDate: active?.date) { id in
                    if let index = summaryIndexByID[id] ?? summaries.firstIndex(where: { $0.id == id }) {
                        selectedIndex = index; hoveredIndex = nil
                        if index < chartStart { visibleMonths = 1200 }
                    }
                }
                .financialPrivacy()
            }
            .padding(.horizontal, padH)
            .padding(.bottom, 16)
        }
    }

    // MARK: - Floating macOS 26 Liquid Glass Control Dock

    private func floatingGlassDock(stageWidth: CGFloat, compact: Bool) -> some View {
        let compactDate = stageWidth < 680
        let showsExportLabel = stageWidth >= 740
        return NativeGlassDockContainer(spacing: compact ? 8 : 10) {
            HStack(spacing: compact ? 8 : 10) {
                dockDateCapsule(compact: compactDate)
                if mode == .trend {
                    NativeGlassRangeCapsule(
                        selection: $visibleMonths,
                        reducedMotion: reducedMotion || NativeHomeStyle.previewReduced
                    )
                    .transition(.opacity)
                }
                dockUtilityCapsule(showsExportLabel: showsExportLabel)
            }
        }
        .animation(NativeStyle.Motion.home(reducedMotion), value: mode)
        .animation(NativeStyle.Motion.home(reducedMotion), value: isShowingLatest)
    }

    private func dockDateCapsule(compact: Bool) -> some View {
        HStack(spacing: 2) {
            NativeDockIconButton(systemName: "chevron.left", disabled: (selectedIndex ?? 0) <= 0) {
                stepDate(-1)
            }
            Menu {
                ForEach(dateRailIndices, id: \.self) { index in
                    Button {
                        selectedIndex = index
                        hoveredIndex = nil
                    } label: {
                        if index == selectedIndex {
                            Label(dateRailLabel(at: index), systemImage: "checkmark")
                        } else {
                            Text(dateRailLabel(at: index))
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if hoveredIndex != nil {
                        Circle()
                            .fill(NativePalette.accent)
                            .frame(width: 5, height: 5)
                    }
                    Text(activeDateLabel(compact: compact))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                }
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(summaries.isEmpty)

            NativeDockIconButton(systemName: "chevron.right", disabled: summaries.isEmpty || isShowingLatest) {
                stepDate(1)
            }

            if !summaries.isEmpty, !isShowingLatest {
                Rectangle()
                    .fill(NativeTimeMachinePalette.hairline)
                    .frame(width: 0.5, height: 14)
                    .padding(.horizontal, 2)
                Button {
                    selectedIndex = summaries.count - 1
                    hoveredIndex = nil
                } label: {
                    Text(AppLocalization.string("最新"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(NativePalette.accent)
                        .padding(.horizontal, 7)
                        .frame(height: 26)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }

    private func dockUtilityCapsule(showsExportLabel: Bool) -> some View {
        HStack(spacing: 2) {
            if history.loading {
                ProgressView().controlSize(.mini).padding(.horizontal, 4)
            }
            NativeDockHoverSlot {
                AmountPrivacyButton()
                    .foregroundStyle(NativePalette.text.opacity(0.82))
            }
            Rectangle()
                .fill(NativeTimeMachinePalette.hairline)
                .frame(width: 0.5, height: 14)
            NativeDockHoverAction(disabled: isExportingVideo || summaries.count < 2, helpText: AppLocalization.string("导出视频")) {
                startVideoExport()
            } label: {
                HStack(spacing: 5) {
                    if isExportingVideo {
                        ProgressView().controlSize(.mini).frame(width: 13, height: 13)
                    } else {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 12, weight: .medium))
                    }
                    if showsExportLabel {
                        Text(AppLocalization.string("导出视频"))
                            .font(.system(size: 11.5, weight: .medium))
                            .fixedSize()
                    }
                }
                .padding(.horizontal, showsExportLabel ? 9 : 7)
                .frame(minWidth: 28, minHeight: 28)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 36)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }

    private func activeDateLabel(compact: Bool) -> String {
        guard let active else { return AppLocalization.string("选择日期") }
        if compact {
            return active.date.formatted(Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)
                .locale(AppLocalization.currentLocale))
        }
        return active.date.formatted(Date.FormatStyle().year().month().day().weekday(.abbreviated)
            .locale(AppLocalization.currentLocale))
    }

    // MARK: - Right Native Inspector Pane (Donut + Minimalist Snapshot)

    private func inspectorPane(embedded: Bool, compact: Bool) -> some View {
        let padH: CGFloat = compact ? 18 : 22
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(AppLocalization.string("当天资产明细"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NativePalette.text)
                    Spacer()
                    Text(AppLocalization.format("%d 项", detailRows.count))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                }
                if let selectedSummary {
                    Text(selectedSummary.date.formatted(Date.FormatStyle().year().month().day().weekday(.abbreviated)
                        .locale(AppLocalization.currentLocale)))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                }
            }
            .padding(.horizontal, padH)
            .padding(.top, compact ? 20 : 26)
            .padding(.bottom, 12)

            if selectedSnapshot != nil, !assetSlices.isEmpty {
                NativeAssetDonut(
                    slices: assetSlices,
                    hoveredID: $hoveredAssetID,
                    diameter: compact ? 112 : 128
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 10 : 14)
            }

            Rectangle()
                .fill(NativeTimeMachinePalette.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, padH)

            if embedded {
                inspectorContent(assets: assetRows, liabilities: liabilityRows, padH: padH)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    inspectorContent(assets: assetRows, liabilities: liabilityRows, padH: padH)
                }
            }
        }
    }

    private func inspectorContent(assets: [DetailRow], liabilities: [DetailRow], padH: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if selectedSnapshot != nil {
                if !assets.isEmpty {
                    inspectorGroup(title: "资产", rows: assets, isLiability: false)
                }
                if !liabilities.isEmpty {
                    inspectorGroup(title: "负债", rows: liabilities, isLiability: true)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(NativePalette.secondary.opacity(0.5))
                    Text(detailError ?? AppLocalization.string("选择日期查看明细"))
                        .font(NativeStyle.FontRole.body)
                        .foregroundStyle(NativePalette.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .padding(.horizontal, max(10, padH - 8))
        .padding(.vertical, 16)
    }

    private func inspectorGroup(title: String, rows: [DetailRow], isLiability: Bool) -> some View {
        let total = rows.reduce(0) { $0 + abs($1.amount) }
        let signedTotal = rows.reduce(0) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(AppLocalization.string(title))
                Spacer()
                Text(money(signedTotal))
                    .monospacedDigit()
                    .financialPrivacy()
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(NativePalette.secondary.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            LazyVStack(spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                    let share = total > 0 ? min(1, abs(entry.amount) / total) : 0
                    let tone = isLiability
                        ? NativeTimeMachinePalette.liabilityTone
                        : NativeTimeMachinePalette.tonalSwatch(at: index)
                    NativeMinimalInspectorRow(
                        name: entry.name,
                        amountText: money(entry.amount),
                        share: share,
                        iconKey: entry.icon,
                        group: entry.group,
                        tone: tone,
                        highlighted: !isLiability && hoveredAssetID == entry.id,
                        onHover: { inside in
                            guard !isLiability else { return }
                            hoveredAssetID = inside ? entry.id : (hoveredAssetID == entry.id ? nil : hoveredAssetID)
                        }
                    )
                }
            }
        }
    }

    // MARK: - Data & Helpers

    private func signedMoney(_ value: Double) -> String {
        guard value != 0 else { return money(0) }
        return value.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }

    private var activeNetAssets: Double? {
        active.map { $0.totalAssets - $0.totalLiabilities }
    }
    private var previousComparison: NativeTimeMachineComparison {
        let previous = activeIndex.flatMap { index -> Double? in
            guard summaries.indices.contains(index - 1) else { return nil }
            return summaries[index - 1].totalAssets - summaries[index - 1].totalLiabilities
        }
        return NativeTimeMachineComparison(current: activeNetAssets, baseline: previous)
    }
    private var periodComparison: NativeTimeMachineComparison {
        let first = (activeIndex.map { $0 >= chartStart } == true)
            ? chartData.first.map { $0.totalAssets - $0.totalLiabilities } : nil
        return NativeTimeMachineComparison(current: activeNetAssets, baseline: first)
    }
    private func comparisonPercentage(_ value: Double?) -> String {
        value.map { $0.formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))) } ?? "—"
    }
    private func stepDate(_ delta: Int) {
        guard !summaries.isEmpty else { return }
        selectedIndex = min(summaries.count - 1, max(0, (selectedIndex ?? summaries.count - 1) + delta))
        hoveredIndex = nil
    }
    private func rebuildChartData() {
        chartRevision &+= 1
        hoveredIndex = nil
        guard !summaries.isEmpty else {
            chartStart = 0
            chartData = []
            summaryIndexByID = [:]
            return
        }
        if summaryIndexByID.count != summaries.count {
            summaryIndexByID = Dictionary(uniqueKeysWithValues: summaries.enumerated().map { ($0.element.id, $0.offset) })
        }
        chartStart = chartStartIndex
        chartData = Array(summaries[chartStart...])
    }
    private var chartStartIndex: Int {
        guard let last = summaries.last else { return 0 }
        let cutoff = Calendar.current.date(byAdding: .month, value: -visibleMonths, to: last.date) ?? .distantPast
        var lower = 0
        var upper = summaries.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if summaries[middle].date < cutoff { lower = middle + 1 } else { upper = middle }
        }
        return min(lower, summaries.count - 1)
    }
    private func dateRailLabel(at index: Int) -> String {
        let day = summaries[index].date
        let repeated = (index > 0 && Calendar.current.isDate(day, inSameDayAs: summaries[index - 1].date))
            || (index + 1 < summaries.count && Calendar.current.isDate(day, inSameDayAs: summaries[index + 1].date))
        if repeated { return day.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()) }
        return day.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }
    private func loadDetail(at index: Int?) {
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            if AppPreviewSession.isActive, ProcessInfo.processInfo.arguments.contains("-macPerfInteractionOutput") {
                let elapsed = DispatchTime.now().uptimeNanoseconds - started
                detailFetchSamples.append(Double(elapsed) / 1_000_000)
            }
        }
        selectedSnapshot = nil
        detailRows = []
        assetRows = []
        liabilityRows = []
        assetSlices = []
        detailError = nil
        guard let index, summaries.indices.contains(index) else { return }
        let id = summaries[index].id
        do {
            var descriptor = FetchDescriptor<AssetSnapshot>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            selectedSnapshot = try context.fetch(descriptor).first
            if let selectedSnapshot {
                let amounts = PortfolioCalculator.metrics(for: selectedSnapshot)
                let summary = summaries[index]
                if abs(amounts.totalAssets - summary.totalAssets) > 0.01
                    || abs(amounts.totalLiabilities - summary.totalLiabilities) > 0.01 {
                    detailError = AppLocalization.string("所选日期明细与历史汇总不一致，请重新载入。")
                    self.selectedSnapshot = nil
                } else {
                    let rows = selectedSnapshot.entries
                        .filter { abs($0.resolvedAmount) > 0.005 }
                        .map { DetailRow(id: $0.id, name: $0.item?.name ?? "未知资产",
                                         amount: $0.resolvedAmount, order: $0.item?.sortOrder ?? 0,
                                         icon: $0.item.map { AssetItemService.resolvedIconKey(for: $0) }, group: $0.item?.category?.group) }
                        .sorted { $0.order < $1.order }
                    let assets = rows.filter { $0.group != .liability }
                    detailRows = rows
                    assetRows = assets
                    liabilityRows = rows.filter { $0.group == .liability }
                    assetSlices = assets.enumerated().map { index, row in
                        .init(id: row.id, name: row.name, amount: max(0, row.amount), color: NativeTimeMachinePalette.tonalSwatch(at: index))
                    }
                }
            }
        } catch { detailError = error.localizedDescription }
    }

    private func startVideoExport() {
        guard videoTask == nil else { return }
        videoError = nil
        isExportingVideo = true
        let source = summaries
        videoTask = Task {
            do {
                let temporaryURL = try await NativeTrendVideoExporter.export(source)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                try Task.checkCancellation()
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.mpeg4Movie]
                panel.nameFieldStringValue = "AssetTimeMachine-Trend.mp4"
                if panel.runModal() == .OK, let destination = panel.url {
                    try FileManager.default.copyItem(at: temporaryURL, to: destination)
                    NSWorkspace.shared.open(destination)
                }
            } catch is CancellationError {
                // Leaving Time Machine cancels video generation and releases its frame buffers.
            } catch {
                videoError = error.localizedDescription
            }
            isExportingVideo = false
            videoTask = nil
        }
    }
}

