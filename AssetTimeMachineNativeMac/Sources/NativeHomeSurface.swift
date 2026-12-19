import AppKit
import SwiftData
import SwiftUI

enum HomePreferences {
    // Parameter checks in the fixture app never write the user's production preferences.
    static let defaults: UserDefaults = AppPreviewSession.isActive
        ? UserDefaults(suiteName: "com.flyingrtx.AssetTimeMachine.home-preview.\(UUID().uuidString)")!
        : .standard
}

struct NativeHomeView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    private var reduced: Bool { systemReduced || NativeHomeStyle.previewReduced }
    @ObservedObject var history: NativeHistoryModel
    @ObservedObject var cloud: AssetTimeMachineCloudStore
    let openRecords: () -> Void
    let openRecord: (UUID) -> Void
    let openCloudSync: () -> Void
    @AppStorage("dashboard.monthlyExpense", store: HomePreferences.defaults) private var monthlyExpense = 3000.0
    @AppStorage("dashboard.monthlySalary", store: HomePreferences.defaults) private var monthlySalary = 10000.0
    @AppStorage("dashboard.annualReturnRate", store: HomePreferences.defaults) private var annualReturnRate = 0.03
    @AppStorage("dashboard.inflationRate", store: HomePreferences.defaults) private var inflationRate = 0.05
    @AppStorage(AssetChangePreferences.key, store: AssetChangePreferences.defaults)
    private var changeColorRaw = AssetChangeColorScheme.region.rawValue
    @State private var latestSnapshot: AssetSnapshot?
    @State private var latestSnapshotContext: ModelContext?
    @State private var compositionSlices: [HomeCompositionSlice] = []
    @State private var hoveredSliceID: UUID?
    @State private var hoveredTrendIndex: Int?
    @State private var showsTotalAssets = true
    @State private var range = 1
    @State private var parameters = false

    private struct HomeCompositionSlice: Identifiable {
        let id: UUID
        let name: String
        let amount: Double
        let icon: String?
        let group: AssetGroup?
    }

    private let labels = ["7天", "30天", "365天", "全部"]
    private var changeColors: AssetChangeColorScheme { AssetChangeColorScheme(rawValue: changeColorRaw) ?? .region }
    private var latest: TimeMachineSnapshotProjection? { history.summaries.last }
    private var visibleTrend: [TimeMachineSnapshotProjection] {
        Array(history.summaries.suffix([7, 30, 365, Int.max][range]))
    }
    private var activeSummary: TimeMachineSnapshotProjection? {
        if let hoveredTrendIndex, visibleTrend.indices.contains(hoveredTrendIndex) {
            return visibleTrend[hoveredTrendIndex]
        }
        return latest
    }
    private var activeTotal: Double { activeSummary?.totalAssets ?? 0 }
    private var activeDebt: Double { activeSummary?.totalLiabilities ?? 0 }
    private var activeNet: Double { activeTotal - activeDebt }
    private var latestNet: Double { (latest?.totalAssets ?? 0) - (latest?.totalLiabilities ?? 0) }
    private var monthlyPassiveIncome: Double { max(0, latestNet * annualReturnRate / 12) }
    private var freedom: Double { monthlyExpense > 0 ? max(0, monthlyPassiveIncome / monthlyExpense) : 0 }

    private var previousComparison: NativeTimeMachineComparison {
        let summaries = history.summaries
        guard !summaries.isEmpty else {
            return NativeTimeMachineComparison(current: nil, baseline: nil)
        }
        let fullIndex: Int
        if let hoveredTrendIndex {
            let visibleCount = min(summaries.count, [7, 30, 365, Int.max][range])
            let start = summaries.count - visibleCount
            fullIndex = start + hoveredTrendIndex
        } else {
            fullIndex = summaries.count - 1
        }
        guard summaries.indices.contains(fullIndex), fullIndex > 0 else {
            return NativeTimeMachineComparison(current: nil, baseline: nil)
        }
        let current = summaries[fullIndex]
        let prev = summaries[fullIndex - 1]
        return NativeTimeMachineComparison(
            current: current.totalAssets - current.totalLiabilities,
            baseline: prev.totalAssets - prev.totalLiabilities
        )
    }

    private var periodComparison: NativeTimeMachineComparison {
        guard let activeSummary, let first = visibleTrend.first, activeSummary.id != first.id else {
            return NativeTimeMachineComparison(current: nil, baseline: nil)
        }
        return NativeTimeMachineComparison(current: activeNet, baseline: first.totalAssets - first.totalLiabilities)
    }

    var body: some View {
        GeometryReader { geometry in
            let splitLayout = geometry.size.width >= 800
            let compact = geometry.size.width < 960
            let inspectorWidth = min(332, max(268, floor(geometry.size.width * 0.29)))
            let stageWidth = splitLayout ? max(1, geometry.size.width - inspectorWidth - 0.5) : geometry.size.width
            let chartHeight = min(232, max(160, geometry.size.height * 0.31))

            if splitLayout {
                HStack(spacing: 0) {
                    homeStage(width: stageWidth, chartHeight: chartHeight, compact: compact)
                        .frame(width: stageWidth, height: geometry.size.height)
                        .clipped()

                    Rectangle()
                        .fill(NativeTimeMachinePalette.hairline)
                        .frame(width: 0.5)

                    homeInspector(embedded: false, compact: compact)
                        .frame(width: inspectorWidth, height: geometry.size.height)
                        .background(NativeTimeMachinePalette.inspector)
                        .clipped()
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        homeStage(width: stageWidth, chartHeight: chartHeight, compact: true)
                        Rectangle()
                            .fill(NativeTimeMachinePalette.hairline)
                            .frame(height: 0.5)
                        homeInspector(embedded: true, compact: true)
                            .background(NativeTimeMachinePalette.inspector)
                    }
                }
            }
        }
        .modifier(NativeWorkspaceSurface())
        .sheet(isPresented: $parameters) {
            NativeHomeParameters(monthlyExpense: $monthlyExpense, monthlySalary: $monthlySalary,
                                 annualReturnRate: $annualReturnRate, inflationRate: $inflationRate) {
                parameters = false
            }
        }
        .task(id: history.generation) { loadLatestSnapshot() }
        .onChange(of: range) { _, _ in hoveredTrendIndex = nil }
        .onDisappear {
            latestSnapshot = nil
            latestSnapshotContext = nil
            hoveredSliceID = nil
            hoveredTrendIndex = nil
        }
        .animation(NativeStyle.Motion.home(reduced), value: history.generation)
    }

    // MARK: - Left Cinema Stage

    private func homeStage(width: CGFloat, chartHeight: CGFloat, compact: Bool) -> some View {
        let padH: CGFloat = compact ? 24 : 36
        let padTop: CGFloat = compact ? 20 : 28
        return ZStack {
            stageBackdrop
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    heroHeader(stageWidth: width, compact: compact)
                    chartSection(height: chartHeight, compact: compact)
                        .padding(.top, compact ? 16 : 22)
                    Rectangle()
                        .fill(NativeTimeMachinePalette.hairline)
                        .frame(height: 0.5)
                        .padding(.vertical, compact ? 16 : 20)
                    recentLedger(compact: compact)
                    if let error = history.error {
                        HStack(spacing: 8) {
                            Text(error).foregroundStyle(AssetTheme.negative)
                            Button("重试") { Task { await history.load(from: context.container, force: true) } }
                        }
                        .font(NativeStyle.FontRole.caption)
                        .padding(.top, 10)
                    }
                }
                .padding(.horizontal, padH)
                .padding(.top, padTop)
                .padding(.bottom, 24)
            }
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
                center: UnitPoint(x: 0.72, y: 0.34),
                startRadius: 20,
                endRadius: 420
            )
        }
        .allowsHitTesting(false)
    }

    private func heroHeader(stageWidth: CGFloat, compact: Bool) -> some View {
        let debtRatio = activeTotal > 0 && activeDebt > 0 ? activeDebt / activeTotal : nil
        let periodTint = periodComparison.amount.map { NativeTimeMachinePalette.semanticColor($0, scheme: changeColors) } ?? NativePalette.secondary
        let inlineHeroDelta = stageWidth < 660
        let dividerPad: CGFloat = compact ? 9 : 13

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                HStack(spacing: 6) {
                    Text(AppLocalization.string("主资产"))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(NativePalette.secondary)
                        .fixedSize()
                    if hoveredTrendIndex != nil, let activeSummary {
                        Circle()
                            .fill(NativePalette.accent)
                            .frame(width: 5.5, height: 5.5)
                        Text(activeSummary.date.formatted(Date.FormatStyle().year().month().day()
                            .locale(AppLocalization.currentLocale)))
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(NativePalette.accent)
                            .transition(.opacity)
                    } else if let latest {
                        Text("·")
                            .foregroundStyle(NativePalette.secondary.opacity(0.45))
                        Text(AppLocalization.format("截至 %@", latest.date.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale))))
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(NativePalette.secondary.opacity(0.8))
                            .lineLimit(1)
                    }
                    if history.loading {
                        ProgressView().controlSize(.mini).accessibilityLabel("加载资产记录")
                    }
                }

                Spacer(minLength: 8)

                NativeGlassDockContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        NativeHomeRangeCapsule(selection: $range, labels: labels, reducedMotion: reduced)
                        NativeDockHoverSlot {
                            AmountPrivacyButton()
                                .foregroundStyle(NativePalette.text.opacity(0.82))
                        }
                        .frame(width: 30, height: 30)
                        .modifier(NativeLiquidGlassCapsule(interactive: true))
                    }
                }
                .fixedSize()
            }

            HStack(alignment: .firstTextBaseline, spacing: 12) {
                NativeEditorialMoney(
                    amount: activeTotal,
                    heroSize: compact ? 38 : 44,
                    reducedMotion: reduced
                )
                if inlineHeroDelta, let amount = previousComparison.amount {
                    inlineDelta(amount: amount, percentage: previousComparison.percentage, compact: true)
                }
            }
            .padding(.top, 4)

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if !inlineHeroDelta, let amount = previousComparison.amount {
                    inlineDelta(amount: amount, percentage: previousComparison.percentage, compact: compact)
                    inlineDivider(padding: dividerPad)
                }
                inlineStat(label: "净资产", compact: compact) {
                    Text(NativeHomeStyle.amount(activeNet))
                        .font(.system(size: compact ? 12 : 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                        .financialPrivacy()
                }
                inlineDivider(padding: dividerPad)
                inlineStat(label: "负债", compact: compact) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(NativeHomeStyle.amount(activeDebt))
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
                if let periodAmount = periodComparison.amount {
                    inlineDivider(padding: dividerPad)
                    inlineStat(label: "较期初", compact: compact) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(signedAmount(periodAmount))
                                .font(.system(size: compact ? 12 : 13, weight: .medium)).monospacedDigit()
                                .foregroundStyle(periodTint)
                                .financialPrivacy()
                            if let pct = periodComparison.percentage {
                                Text(pct.formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))))
                                    .font(.system(size: compact ? 11 : 12, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(periodTint.opacity(0.85))
                                    .financialPrivacy()
                            }
                        }
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(.top, 10)
        }
        .animation(NativeStyle.Motion.home(reduced), value: activeSummary?.id)
    }

    private func inlineDelta(amount: Double, percentage: Double?, compact: Bool) -> some View {
        let tint = NativeTimeMachinePalette.semanticColor(amount, scheme: changeColors)
        let arrow = amount > 0 ? "arrow.up.right" : (amount < 0 ? "arrow.down.right" : "minus")
        return HStack(alignment: .firstTextBaseline, spacing: 3.5) {
            Image(systemName: arrow)
                .font(.system(size: 9.5, weight: .bold))
            Text(signedAmount(amount))
                .monospacedDigit()
            if let percentage {
                Text(percentage.formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))))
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

    private func chartSection(height: CGFloat, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 16) {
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
                Spacer(minLength: 0)
            }

            NativeTimeMachineChart(
                summaries: visibleTrend,
                revision: "\(history.generation)-\(range)-\(showsTotalAssets)",
                showsTotalAssets: showsTotalAssets,
                showsGoldEquivalent: false,
                selection: visibleTrend.isEmpty ? nil : visibleTrend.count - 1,
                onHover: { hoveredTrendIndex = $0 },
                onSelect: { index in
                    if visibleTrend.indices.contains(index) {
                        openRecord(visibleTrend[index].id)
                    }
                }
            )
            .frame(height: height)
            .financialPrivacy()
        }
    }

    private func recentLedger(compact: Bool) -> some View {
        let records = Array(history.summaries.suffix(5).reversed())
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(AppLocalization.string("最近记录"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(NativePalette.text)
                Spacer()
                Button(action: openRecords) {
                    HStack(spacing: 3) {
                        Text(AppLocalization.string("查看全部"))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NativePalette.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 4)

            if records.isEmpty {
                Text(AppLocalization.string("暂无资产记录"))
                    .font(NativeStyle.FontRole.body)
                    .foregroundStyle(NativePalette.secondary)
                    .frame(maxWidth: .infinity, minHeight: NativeStyle.Layout.emptyStateHeight)
            } else {
                HStack(spacing: 8) {
                    Text(AppLocalization.string("日期"))
                        .frame(width: compact ? 118 : 148, alignment: .leading)
                    Text(AppLocalization.string("总资产"))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(AppLocalization.string("净资产"))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Text(AppLocalization.string("负债"))
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Color.clear.frame(width: 14)
                }
                .font(.system(size: 11))
                .foregroundStyle(NativePalette.secondary.opacity(0.75))
                .padding(.horizontal, 10)
                .padding(.bottom, 2)

                VStack(spacing: 2) {
                    ForEach(records, id: \.id) { record in
                        NativeHomeLedgerRow(
                            record: record,
                            dateWidth: compact ? 118 : 148,
                            reduced: reduced,
                            action: { openRecord(record.id) }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Right Native Inspector (Donut + Composition + FIRE)

    private func homeInspector(embedded: Bool, compact: Bool) -> some View {
        let padH: CGFloat = compact ? 18 : 22
        let total = compositionSlices.reduce(0) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(AppLocalization.string("资产构成"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(NativePalette.text)
                Spacer()
                if !compositionSlices.isEmpty {
                    Text(AppLocalization.format("%d 项", compositionSlices.count))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                }
            }
            .padding(.horizontal, padH)
            .padding(.top, compact ? 20 : 26)
            .padding(.bottom, 10)

            if total > 0 {
                NativeAssetDonut(
                    slices: compositionSlices.enumerated().map { index, slice in
                        .init(id: slice.id, name: slice.name, amount: slice.amount, color: NativeTimeMachinePalette.tonalSwatch(at: index))
                    },
                    hoveredID: $hoveredSliceID,
                    diameter: compact ? 108 : 124
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 8 : 12)
            }

            Rectangle()
                .fill(NativeTimeMachinePalette.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, padH)

            if embedded {
                holdingsList(total: total, padH: padH)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    holdingsList(total: total, padH: padH)
                }
            }

            Rectangle()
                .fill(NativeTimeMachinePalette.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, padH)

            freedomFooter(padH: padH)
        }
    }

    private func holdingsList(total: Double, padH: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if total > 0 {
                ForEach(Array(compositionSlices.enumerated()), id: \.element.id) { index, slice in
                    NativeMinimalInspectorRow(
                        name: slice.name,
                        amountText: NativeHomeStyle.amount(slice.amount),
                        share: min(1, slice.amount / total),
                        iconKey: slice.icon,
                        group: slice.group,
                        tone: NativeTimeMachinePalette.tonalSwatch(at: index),
                        highlighted: hoveredSliceID == slice.id,
                        onHover: { inside in
                            hoveredSliceID = inside ? slice.id : (hoveredSliceID == slice.id ? nil : hoveredSliceID)
                        }
                    )
                }
            } else {
                Text(AppLocalization.string("暂无资产分布"))
                    .font(NativeStyle.FontRole.caption)
                    .foregroundStyle(NativePalette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 96)
            }
        }
        .padding(.horizontal, max(10, padH - 8))
        .padding(.vertical, 12)
    }

    private func freedomFooter(padH: CGFloat) -> some View {
        let clamped = min(max(freedom, 0), 1)
        let achieved = clamped >= 1
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                Text(AppLocalization.string("财务自由"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NativePalette.text)
                Spacer()
                Button { parameters = true } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(NativePalette.secondary)
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(AppLocalization.string("参数"))
                .accessibilityLabel(AppLocalization.string("参数"))
            }

            HStack(alignment: .firstTextBaseline) {
                Text("\(Int((clamped * 100).rounded()))%")
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(achieved ? NativePalette.accent : NativePalette.text)
                    .contentTransition(reduced ? .opacity : .numericText())
                    .financialPrivacy()
                Spacer(minLength: 6)
                Text("\(compactCurrency(monthlyPassiveIncome)) / \(compactCurrency(monthlyExpense))")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(NativePalette.secondary.opacity(0.85))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .financialPrivacy()
            }

            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill((colorScheme == .dark ? Color.white : Color.black).opacity(0.06))
                    if clamped > 0 {
                        Capsule()
                            .fill(LinearGradient(
                                colors: [NativePalette.accent.opacity(0.75), NativePalette.accent],
                                startPoint: .leading, endPoint: .trailing
                            ))
                            .frame(width: max(5, bar.size.width * clamped))
                    }
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, padH)
        .padding(.vertical, 16)
    }

    private func compactCurrency(_ value: Double) -> String {
        value.formatted(.currency(code: "CNY").precision(.fractionLength(0)))
    }

    private func signedAmount(_ value: Double) -> String {
        guard value != 0 else { return NativeHomeStyle.amount(0) }
        return value.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }

    private func loadLatestSnapshot() {
        guard let id = latest?.id else {
            latestSnapshot = nil
            latestSnapshotContext = nil
            compositionSlices = []
            return
        }
        do {
            var descriptor = FetchDescriptor<AssetSnapshot>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            let reader = ModelContext(context.container); reader.autosaveEnabled = false
            latestSnapshotContext = reader
            let fetched = try reader.fetch(descriptor).first
            latestSnapshot = fetched
            compositionSlices = Self.buildCompositionSlices(from: fetched)
        } catch {
            latestSnapshot = nil
            latestSnapshotContext = nil
            compositionSlices = []
        }
    }

    private static func buildCompositionSlices(from snapshot: AssetSnapshot?) -> [HomeCompositionSlice] {
        guard let snapshot else { return [] }
        let grouped = Dictionary(grouping: snapshot.entries.filter {
            $0.item?.category?.group != .liability && $0.resolvedAmount > 0
        }, by: { $0.item?.name ?? "其他" })
        let totals: [HomeCompositionSlice] = grouped.map { group in
            let entry = group.value.first
            let item = entry?.item
            return HomeCompositionSlice(
                id: item?.id ?? entry?.id ?? UUID(),
                name: group.key,
                amount: group.value.reduce(0) { $0 + $1.resolvedAmount },
                icon: item.map { AssetItemService.resolvedIconKey(for: $0) },
                group: item?.category?.group
            )
        }
        let ordered = totals.sorted { lhs, rhs in
            if lhs.amount == rhs.amount { return lhs.name < rhs.name }
            return lhs.amount > rhs.amount
        }
        if ordered.count <= 5 { return ordered }
        let otherTotal = ordered.dropFirst(5).reduce(0) { $0 + $1.amount }
        return Array(ordered.prefix(5)) + [
            HomeCompositionSlice(id: UUID(), name: AppLocalization.string("其他"),
                                 amount: otherTotal, icon: "square.grid.2x2", group: nil)
        ]
    }
}

private struct NativeHomeRangeCapsule: View {
    @Binding var selection: Int
    let labels: [String]
    let reducedMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 1) {
            ForEach(labels.indices, id: \.self) { index in
                let isSelected = selection == index
                Button {
                    withAnimation(reducedMotion ? .easeOut(duration: 0.08) : .spring(response: 0.24, dampingFraction: 0.85)) {
                        selection = index
                    }
                } label: {
                    Text(AppLocalization.string(labels[index]))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? NativePalette.text : NativePalette.secondary)
                        .padding(.horizontal, 9)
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
                                    .matchedGeometryEffect(id: "homeRange", in: namespace)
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

private struct NativeHomeLedgerRow: View {
    let record: TimeMachineSnapshotProjection
    let dateWidth: CGFloat
    let reduced: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        let formattedDate = record.date.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale))
        let weekday = record.date.formatted(.dateTime.weekday(.abbreviated).locale(AppLocalization.currentLocale))
        Button(action: action) {
            HStack(spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(formattedDate)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(NativePalette.text)
                    Text(weekday)
                        .font(.system(size: 11))
                        .foregroundStyle(NativePalette.secondary.opacity(0.7))
                }
                .monospacedDigit()
                .lineLimit(1)
                .frame(width: dateWidth, alignment: .leading)

                Text(NativeHomeStyle.amount(record.totalAssets))
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(NativePalette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .financialPrivacy()
                    .frame(maxWidth: .infinity, alignment: .trailing)

                Text(NativeHomeStyle.amount(record.totalAssets - record.totalLiabilities))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NativePalette.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .financialPrivacy()
                    .frame(maxWidth: .infinity, alignment: .trailing)

                Text(NativeHomeStyle.amount(record.totalLiabilities))
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(NativePalette.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .financialPrivacy()
                    .frame(maxWidth: .infinity, alignment: .trailing)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(NativePalette.secondary.opacity(hovered ? 0.85 : 0.25))
                    .frame(width: 14, alignment: .trailing)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(hovered ? NativeTimeMachinePalette.hoverRow : .clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentTransition(reduced ? .opacity : .numericText())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(AppLocalization.format("查看 %@ 的记录", formattedDate))
    }
}

struct NativeHomeHoverRow<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    private var reduced: Bool { systemReduced || NativeHomeStyle.previewReduced }
    @State private var hovered = false
    @ViewBuilder let content: Content
    var body: some View {
        content.padding(.horizontal, 3)
            .foregroundStyle(NativeHomeStyle.text)
            .background(NativeHomeStyle.accent.opacity(hovered ? 0.075 : 0), in: RoundedRectangle(cornerRadius: NativeStyle.Radius.control))
            .onHover { hovered = $0 }.animation(NativeStyle.Motion.home(reduced), value: hovered)
    }
}

private struct NativeHomeParameters: View {
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    private var reduced: Bool { systemReduced || NativeHomeStyle.previewReduced }
    @Binding var monthlyExpense: Double
    @Binding var monthlySalary: Double
    @Binding var annualReturnRate: Double
    @Binding var inflationRate: Double
    let close: () -> Void
    @State private var draft: [Double]
    init(monthlyExpense: Binding<Double>, monthlySalary: Binding<Double>, annualReturnRate: Binding<Double>, inflationRate: Binding<Double>, close: @escaping () -> Void) {
        _monthlyExpense = monthlyExpense; _monthlySalary = monthlySalary
        _annualReturnRate = annualReturnRate; _inflationRate = inflationRate
        _draft = State(initialValue: [monthlyExpense.wrappedValue, monthlySalary.wrappedValue, annualReturnRate.wrappedValue, inflationRate.wrappedValue])
        self.close = close
    }
    @FocusState private var focus: Int?
    @State private var invalid = false
    var body: some View {
        NativeSheet(title: "财务自由参数", width: 400, cancel: close) {
            VStack(spacing: 12) {
                field("月开销", $draft[0], 0)
                field("月薪", $draft[1], 1)
                field("年化收益率", $draft[2], 2, percent: true)
                field("通胀率", $draft[3], 3, percent: true)
                if invalid {
                    Text("请输入有效数值").font(NativeStyle.FontRole.caption).foregroundStyle(AssetTheme.negative)
                }
            }
        } footer: {
            NativeSheetActions(cancel: close, title: "保存", submit: finish)
        }
        .onAppear { focus = 0 }
        .onExitCommand(perform: close)
    }
    private func field(_ label: String, _ binding: Binding<Double>, _ index: Int, percent: Bool = false) -> some View {
        NativeFormRow(title: label) {
            Group {
                if percent { TextField(label, value: binding, format: .percent) }
                else { TextField(label, value: binding, format: .number) }
            }.textFieldStyle(.roundedBorder).monospacedDigit()
                .focused($focus, equals: index).onSubmit(finish)
        }
    }
    private func finish() {
        invalid = !draft.allSatisfy(\.isFinite) || draft[0] <= 0 || draft[1] < 0
        if !invalid {
            monthlyExpense = draft[0]; monthlySalary = draft[1]
            annualReturnRate = draft[2]; inflationRate = draft[3]
            close()
        }
    }
}

private struct NativePanoramaVector: VectorArithmetic {
    var values: [Double]
    static var zero: Self { .init(values: Array(repeating: 0, count: 1200)) }
    static func + (a: Self, b: Self) -> Self { .init(values: zip(a.values, b.values).map(+)) }
    static func - (a: Self, b: Self) -> Self { .init(values: zip(a.values, b.values).map(-)) }
    mutating func scale(by rhs: Double) { values = values.map { $0 * rhs } }
    var magnitudeSquared: Double { values.reduce(0) { $0 + $1 * $1 } }
}
private struct NativePanoramaLine: Shape {
    var vector: NativePanoramaVector
    var fillToBaseline = false
    var animatableData: NativePanoramaVector { get { vector } set { vector = newValue } }
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for i in stride(from: 0, to: vector.values.count, by: 2) {
            let point = CGPoint(x: vector.values[i] * rect.width, y: vector.values[i + 1] * rect.height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        if fillToBaseline, vector.values.count >= 2 {
            path.addLine(to: CGPoint(x: vector.values[vector.values.count - 2] * rect.width, y: rect.maxY))
            path.addLine(to: CGPoint(x: vector.values[0] * rect.width, y: rect.maxY))
            path.closeSubpath()
        }
        return path
    }
}
/// Gold uses the same total-assets / recorded CNY-per-gram price as iPhone.
/// Missing quotes split the line; per-bucket extrema keep long histories bounded.
struct NativeGoldEquivalentPlot {
    let values: [Double?]
    let low: Double
    let span: Double
    let path: Path
    var hasValues: Bool { values.contains { $0 != nil } }

    static func value(_ summary: TimeMachineSnapshotProjection) -> Double? {
        guard let price = summary.goldAnchorPriceCNY, price.isFinite, price > 0,
              summary.totalAssets.isFinite else { return nil }
        let value = summary.totalAssets / price
        return value.isFinite ? value : nil
    }

    init(_ summaries: [TimeMachineSnapshotProjection]) {
        let values = summaries.map(Self.value)
        self.values = values
        let valid = values.compactMap { $0 }
        let minimum = valid.min() ?? 0, maximum = valid.max() ?? 1
        let range = max(maximum - minimum, max(abs(maximum) * 0.02, 0.01))
        let low = minimum >= 0 ? max(0, minimum - range * 0.08) : minimum - range * 0.08
        self.low = low
        let span = max(maximum + range * 0.12 - low, 0.01)
        self.span = span
        let first = summaries.first?.date ?? .now
        let duration = max(summaries.last?.date.timeIntervalSince(first) ?? 1, 1)
        let bucketSize = max(1, Int(ceil(Double(summaries.count) / 150)))
        var path = Path()
        var segment: [Int] = []
        func appendSegment() {
            var startsLine = true
            for start in stride(from: 0, to: segment.count, by: bucketSize) {
                let bucket = Array(segment[start..<min(start + bucketSize, segment.count)])
                let indices = Set([bucket.first!, bucket.last!,
                    bucket.min { values[$0]! < values[$1]! }!, bucket.max { values[$0]! < values[$1]! }!]).sorted()
                for index in indices {
                    let x = summaries.count == 1 ? 1 : summaries[index].date.timeIntervalSince(first) / duration
                    let point = CGPoint(x: x, y: 1 - (values[index]! - low) / span)
                    if startsLine { path.move(to: point); startsLine = false }
                    else { path.addLine(to: point) }
                }
            }
            segment.removeAll(keepingCapacity: true)
        }
        for index in values.indices {
            if values[index] != nil { segment.append(index) }
            else { appendSegment() }
        }
        appendSegment()
        self.path = path
    }
}

struct NativePanoramaTrend: View {
    let summaries: [TimeMachineSnapshotProjection]
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    private var reduced: Bool { systemReduced || NativeHomeStyle.previewReduced }
    @State private var hovered: Int?
    let revision: String
    var compact = false
    var netOnly = false
    var showsGoldEquivalent = false
    var selection: Int? = nil
    var onHover: ((Int?) -> Void)? = nil
    var onSelect: ((Int) -> Void)? = nil
    @State private var domain: (low: Double, span: Double) = (0, 1)
    @State private var totalVector = NativePanoramaVector.zero
    @State private var netVector = NativePanoramaVector.zero
    @State private var goldPlot = NativeGoldEquivalentPlot([])
    private let goldColor = AssetTheme.positive
    private var goldAxisVisible: Bool { showsGoldEquivalent && !compact && goldPlot.hasValues }
    private func point(_ summary: TimeMachineSnapshotProjection, net: Bool,
                       scale: (low: Double, span: Double)? = nil) -> CGPoint {
        let scale = scale ?? domain
        let first = summaries.first?.date.timeIntervalSinceReferenceDate ?? 0
        let last = summaries.last?.date.timeIntervalSinceReferenceDate ?? 1
        let x = summaries.count == 1 ? 1 : (summary.date.timeIntervalSinceReferenceDate - first) / max(last - first, 1)
        let value = summary.totalAssets - (net ? summary.totalLiabilities : 0)
        return CGPoint(x: x, y: 1 - (value - scale.low) / scale.span)
    }
    private func refreshPlot() {
        let values = summaries.flatMap { netOnly ? [$0.totalAssets - $0.totalLiabilities] : [$0.totalAssets, $0.totalAssets - $0.totalLiabilities] }.filter(\.isFinite)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let span = max(high - low, max(max(abs(low), abs(high)) * 0.02, 1))
        // Four readable ticks; positive balances never acquire a negative axis from padding.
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
        let scale = (low: lower, span: step * 3)
        let sampled = NativeStaticTrendCanvas.sample(summaries, limit: 600)
        func vector(net: Bool) -> NativePanoramaVector {
            var points = sampled.map { point($0.element, net: net, scale: scale) }
            points += Array(repeating: points.last ?? .zero, count: 600 - points.count)
            return .init(values: points.flatMap { [Double($0.x), Double($0.y)] })
        }
        domain = scale
        totalVector = vector(net: false)
        netVector = vector(net: true)
        goldPlot = NativeGoldEquivalentPlot(compact ? [] : summaries)
        hovered = nil
    }
    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - (goldAxisVisible ? 128 : (compact ? 56 : 90)))
            let height = max(1, geometry.size.height - 25)
            let total = totalVector, net = netVector
            ZStack(alignment: .topLeading) {
                if let latest = summaries.last {
                    if compact {
                        ForEach(0..<4) { tick in
                            Path { p in
                                let y = height * CGFloat(tick) / 3
                                p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: width, y: y))
                            }.stroke(NativePalette.line.opacity(0.55), lineWidth: 0.5)
                        }
                    }
                    Group {
                        if compact {
                            NativePanoramaLine(vector: net, fillToBaseline: true)
                                .fill(NativePalette.accent.opacity(0.045))
                        }
                        if !netOnly { NativePanoramaLine(vector: total).stroke(NativePalette.chartSecondary, lineWidth: 1.15) }
                        NativePanoramaLine(vector: net).stroke(NativeHomeStyle.accent, lineWidth: 1.15)
                    }.frame(width: width, height: height)
                        .animation(reduced ? nil : NativeStyle.Motion.home(false), value: total)
                        .animation(reduced ? nil : NativeStyle.Motion.home(false), value: net)
                    if goldAxisVisible {
                        Canvas { graphics, _ in
                            graphics.stroke(goldPlot.path.applying(CGAffineTransform(scaleX: width, y: height)),
                                with: .color(goldColor), style: StrokeStyle(lineWidth: 1.4, dash: [5, 3]))
                        }.frame(width: width, height: height).allowsHitTesting(false)
                        ForEach(0..<4) { tick in
                            let value = goldPlot.low + goldPlot.span * (1 - Double(tick) / 3)
                            Text(value.formatted(.number.precision(.significantDigits(1...4))) + " g")
                                .font(NativeStyle.FontRole.caption).monospacedDigit().foregroundStyle(goldColor)
                                .lineLimit(1).minimumScaleFactor(0.75).frame(width: 60, alignment: .leading)
                                .offset(x: width + 8, y: height * CGFloat(tick) / 3 - 6)
                        }
                        if let value = goldPlot.values.last ?? nil {
                            Circle().fill(goldColor).frame(width: 6, height: 6)
                                .offset(x: width - 3, y: (1 - (value - goldPlot.low) / goldPlot.span) * height - 3)
                        }
                    }
                    let totalPoint = point(latest, net: false), netPoint = point(latest, net: true)
                    Path { p in p.move(to: CGPoint(x: width, y: 0)); p.addLine(to: CGPoint(x: width, y: height)) }
                        .stroke(NativeHomeStyle.text.opacity(0.3), style: StrokeStyle(lineWidth: 0.7, dash: [4, 4]))
                    if !compact && !goldAxisVisible {
                        let limit = max(0, height - 36)
                        let totalY = min(max(0, totalPoint.y * height - 23), limit)
                        let netY = min(max(0, netPoint.y * height - 23), limit)
                        let gap = min(42, limit)
                        let upper = min(min(totalY, netY), limit - gap)
                        let lower = max(max(totalY, netY), upper + gap)
                        let totalAbove = totalPoint.y <= netPoint.y
                        if !netOnly {
                            endpoint("总资产", latest.totalAssets, NativePalette.chartSecondary, point: totalPoint,
                                     width: width, height: height, labelY: totalAbove ? upper : lower)
                        }
                        endpoint("净资产", latest.totalAssets - latest.totalLiabilities, NativeHomeStyle.accent, point: netPoint,
                                 width: width, height: height, labelY: netOnly ? netY : (totalAbove ? lower : upper))
                    }
                    if hovered == nil, let selection, summaries.indices.contains(selection) {
                        Rectangle().fill(NativeHomeStyle.accent.opacity(0.45)).frame(width: 0.7, height: height)
                            .offset(x: point(summaries[selection], net: true).x * width)
                            .animation(reduced ? nil : NativeStyle.Motion.home(false), value: selection)
                    }
                    if let index = hovered, summaries.indices.contains(index) {
                        let summary = summaries[index]
                        let p = point(summary, net: false)
                        Rectangle().fill(NativeHomeStyle.accent.opacity(0.45)).frame(width: 0.7, height: height).offset(x: p.x * width)
                        ForEach((netOnly ? 1 : 0)..<2, id: \.self) { i in
                            let v = point(summary, net: i == 1)
                            Circle().fill(i == 0 ? NativePalette.chartSecondary : NativeHomeStyle.accent).frame(width: 5, height: 5)
                                .offset(x: v.x * width - 2.5, y: v.y * height - 2.5)
                        }
                        if goldAxisVisible, let value = NativeGoldEquivalentPlot.value(summary) {
                            Circle().fill(goldColor).frame(width: 5, height: 5)
                                .offset(x: p.x * width - 2.5, y: (1 - (value - goldPlot.low) / goldPlot.span) * height - 2.5)
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(summary.date.formatted(.dateTime.year().month().day().locale(AppLocalization.currentLocale)))
                            if !netOnly { Text(AppLocalization.format("总资产 %@", NativeHomeStyle.amount(summary.totalAssets))) }
                            Text(AppLocalization.format("净资产 %@", NativeHomeStyle.amount(summary.totalAssets - summary.totalLiabilities)))
                                .foregroundStyle(NativeHomeStyle.accent)
                            if showsGoldEquivalent {
                                Text(AppLocalization.string("等值黄金") + " " + (NativeGoldEquivalentPlot.value(summary)
                                    .map { $0.formatted(.number.precision(.fractionLength(0...4))) + " g" } ?? "—"))
                                    .foregroundStyle(goldColor)
                            }
                        }.font(NativeStyle.FontRole.micro).monospacedDigit().padding(9)
                            .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeStyle.Radius.control))
                            .overlay(RoundedRectangle(cornerRadius: NativeStyle.Radius.control).stroke(NativeHomeStyle.line, lineWidth: 0.7))
                            .offset(x: min(max(0, p.x * width + 10), max(0, width - 160)), y: 0)
                    }
                    HStack {
                        Text(axisDate(summaries.first!.date))
                        Spacer()
                        if compact, summaries.count > 2 {
                            let middle = summaries.first!.date.addingTimeInterval(latest.date.timeIntervalSince(summaries.first!.date) / 2)
                            Text(axisDate(middle))
                            Spacer()
                        }
                        Text(axisDate(latest.date))
                    }.font(NativeStyle.FontRole.micro).foregroundStyle(NativeHomeStyle.secondary)
                        .frame(width: width).offset(y: height + 11)
                } else {
                    Text("暂无资产记录").font(NativeStyle.FontRole.body).foregroundStyle(NativeHomeStyle.secondary)
                        .frame(width: width, height: height)
                }
                Rectangle().fill(NativeHomeStyle.line).frame(width: width, height: 0.7).offset(y: height)
                Color.clear.frame(width: width, height: height).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            let next = nearest(min(1, max(0, p.x / width)))
                            if next != hovered { hovered = next; onHover?(next) }
                        case .ended: hovered = nil; onHover?(nil)
                        }
                    }
            }
            .padding(.leading, compact || goldAxisVisible ? 56 : 0)
            .overlay(alignment: .topLeading) {
                if (compact || goldAxisVisible) && !summaries.isEmpty {
                    ForEach(0..<4) { tick in
                        Text((goldAxisVisible ? "¥" : "") + (domain.low + domain.span * (1 - Double(tick) / 3)).formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(AppLocalization.currentLocale)))
                            .font(NativeStyle.FontRole.caption).monospacedDigit().foregroundStyle(NativePalette.secondary)
                            .lineLimit(1).minimumScaleFactor(0.9).frame(width: 50, alignment: .trailing)
                            .offset(y: height * CGFloat(tick) / 3 - 6)
                    }
                }
            }
            .onTapGesture { if let hovered { onSelect?(hovered) } }
        }.onAppear(perform: refreshPlot)
            .onChange(of: revision) { _, _ in refreshPlot() }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("资产走势")
            .accessibilityValue(summaries.last.map {
                AppLocalization.format("总资产 %@，净资产 %@", NativeHomeStyle.amount($0.totalAssets), NativeHomeStyle.amount($0.totalAssets - $0.totalLiabilities))
                    + (showsGoldEquivalent ? "，" + AppLocalization.string("等值黄金") + " "
                        + (NativeGoldEquivalentPlot.value($0).map { $0.formatted(.number.precision(.fractionLength(0...4))) + " g" } ?? "—") : "")
            } ?? "暂无资产记录")
    }
    private func axisDate(_ date: Date) -> String {
        if compact {
            return date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(AppLocalization.currentLocale))
        }
        return date.formatted(.dateTime.month().day().locale(AppLocalization.currentLocale))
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
    private func endpoint(_ label: String, _ value: Double, _ color: Color, point: CGPoint,
                          width: Double, height: Double, labelY: Double) -> some View {
        ZStack(alignment: .topLeading) {
            Circle().fill(color).frame(width: 7, height: 7).offset(x: width - 3.5, y: point.y * height - 3.5)
            VStack(alignment: .leading, spacing: NativeStyle.Space.xxs) {
                Text(AppLocalization.string(label)).font(NativeStyle.FontRole.micro)
                Text(value.formatted(.number.precision(.fractionLength(2)))).font(NativeStyle.FontRole.inputStrong).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.75).contentTransition(reduced ? .opacity : .numericText())
            }.foregroundStyle(color).frame(width: 80, alignment: .leading)
                .offset(x: width + 13, y: labelY)
        }
    }
}

struct NativeWorkspaceMetric: View {
    let title: String
    let value: Double?
    var primary = false
    var detail: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(AppLocalization.string(title)).font(NativeStyle.FontRole.body).foregroundStyle(NativeHomeStyle.secondary)
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(value.map { primary ? NativeHomeStyle.amount($0) : $0.formatted(.number.precision(.fractionLength(2))) } ?? "—")
                .financialPrivacy()
                .font(primary ? NativeStyle.FontRole.display : NativeStyle.FontRole.metric).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .contentTransition(reduced || NativeHomeStyle.previewReduced ? .opacity : .numericText())
            if let detail {
                Text(detail).font(NativeStyle.FontRole.caption).foregroundStyle(NativeHomeStyle.secondary)
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    .financialPrivacy()
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .animation(NativeStyle.Motion.home(reduced || NativeHomeStyle.previewReduced), value: value)
    }
}
