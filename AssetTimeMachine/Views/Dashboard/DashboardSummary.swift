import SwiftUI
import Charts

struct DashboardAllocationDetail: Identifiable {
    let title: String
    let amount: Double

    var id: String { title }
}

struct DashboardAllocationSlice: Identifiable {
    let title: String
    let amount: Double
    let color: Color
    let details: [DashboardAllocationDetail]

    var id: String { title }
}

enum DashboardAllocationPalette {
    static let colors: [Color] = [
        AssetTheme.goldSoft,
        AssetTheme.accentBlue,
        AssetTheme.positive,
        AssetTheme.accentOrange,
        Color(red: 0.62, green: 0.55, blue: 0.71),
        Color(red: 0.61, green: 0.71, blue: 0.72)
    ]
}

enum DashboardPeriod: String, CaseIterable {
    case week = "7日"
    case month = "30日"
    case quarter = "3个月"
    case year = "1年"
    case all = "全部"

    var caption: String {
        switch self {
        case .week: AppLocalization.string("近7天")
        case .month: AppLocalization.string("近30日")
        case .quarter: AppLocalization.string("近3个月")
        case .year: AppLocalization.string("近1年")
        case .all: AppLocalization.string("全部")
        }
    }

    func start(before date: Date) -> Date {
        let offset: DateComponents
        switch self {
        case .week: offset = DateComponents(day: -7)
        case .month: offset = DateComponents(day: -30)
        case .quarter: offset = DateComponents(month: -3)
        case .year: offset = DateComponents(year: -1)
        case .all: return .distantPast
        }
        return Calendar.current.date(byAdding: offset, to: date) ?? date
    }
}

struct DashboardAssetHero: View {
    let totalAmount: Double
    let recentPoints: [TimeMachineTrendPoint]
    let change: Double?
    @Binding var period: DashboardPeriod
    @Binding var amountsVisible: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                amountsVisible.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text(AppLocalization.string("总资产") + " · CNY")
                    Image(systemName: amountsVisible ? "eye" : "eye.slash")
                }
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AssetTheme.textSecondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLocalization.string(amountsVisible ? "隐藏资产金额" : "显示资产金额"))

            Text(amountsVisible ? formattedAmount : AttributedString("••••••"))
                .font(.system(size: 41, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AssetTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            HStack(spacing: 9) {
                Text(changeText)
                    .font(.system(size: 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(changeColor)
                Text(period.caption)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AssetTheme.textSecondary)
            }
            .padding(.top, 5)

            if recentPoints.count > 1 {
                recentTrendChart
                    .frame(height: 119)
                    .padding(.vertical, 7)
            } else {
                Text(AppLocalization.string("暂无趋势数据"))
                    .font(.subheadline)
                    .foregroundStyle(AssetTheme.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: 90)
            }

            HStack(spacing: 0) {
                ForEach(DashboardPeriod.allCases, id: \.self) { option in
                    let selected = option == period
                    Button {
                        period = option
                    } label: {
                        Text(AppLocalization.string(option.rawValue))
                            .font(.system(size: 13, weight: selected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                            .foregroundStyle(selected ? AssetTheme.goldSoft : AssetTheme.textSecondary)
                            .frame(maxWidth: .infinity, minHeight: 31)
                            .background(AssetTheme.gold.opacity(selected ? 0.13 : 0), in: Capsule())
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private var formattedAmount: AttributedString {
        var result = AttributedString(totalAmount.currencyString())
        if let decimal = AppFormatterCache.currencyFormatter(code: "CNY").currencyDecimalSeparator,
           let range = result.range(of: decimal, options: .backwards) {
            result[range.lowerBound...].font = .system(size: 28, weight: .semibold, design: .rounded)
        }
        if let firstDigit = result.characters.firstIndex(where: { $0.isNumber }) {
            result[..<firstDigit].font = .system(size: 28, weight: .semibold, design: .rounded)
        }
        return result
    }

    private var recentTrendChart: some View {
        let yDomain = recentValueDomain
        return Chart {
            if let first = recentPoints.first {
                RuleMark(y: .value(AppLocalization.string("总资产"), first.mainAssets))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                    .foregroundStyle(AssetTheme.gold.opacity(0.32))
            }
            ForEach(recentPoints) { point in
                AreaMark(
                    x: .value(AppLocalization.string("日期"), point.date),
                    yStart: .value(AppLocalization.string("总资产"), yDomain.lowerBound),
                    yEnd: .value(AppLocalization.string("总资产"), point.mainAssets)
                )
                .interpolationMethod(.linear)
                .foregroundStyle(
                    LinearGradient(
                        colors: [AssetTheme.gold.opacity(0.24), AssetTheme.gold.opacity(0.015)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

                LineMark(
                    x: .value(AppLocalization.string("日期"), point.date),
                    y: .value(AppLocalization.string("总资产"), point.mainAssets)
                )
                .interpolationMethod(.linear)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .foregroundStyle(AssetTheme.goldSoft)
            }

            if let latest = recentPoints.last {
                PointMark(
                    x: .value(AppLocalization.string("日期"), latest.date),
                    y: .value(AppLocalization.string("总资产"), latest.mainAssets)
                )
                .foregroundStyle(AssetTheme.goldSoft)
                .symbolSize(36)
                PointMark(
                    x: .value(AppLocalization.string("日期"), latest.date),
                    y: .value(AppLocalization.string("总资产"), latest.mainAssets)
                )
                .foregroundStyle(AssetTheme.gold.opacity(0.16))
                .symbolSize(156)
            }
        }
        .chartXScale(range: .plotDimension(startPadding: 2, endPadding: 8))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartYScale(domain: yDomain)
        .chartLegend(.hidden)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var changeText: String {
        guard let change, change.isFinite else { return "--" }
        return change.formatted(
            .percent
                .sign(strategy: .always())
                .precision(.fractionLength(2))
        )
    }

    private var changeColor: Color {
        guard let change else { return AssetTheme.textSecondary }
        return change >= 0 ? AssetTheme.positive : AssetTheme.negative
    }

    private var recentValueDomain: ClosedRange<Double> {
        let values = recentPoints.map(\.mainAssets).filter(\.isFinite)
        guard let low = values.min(), let high = values.max(), high > low else {
            return ChartLayoutSupport.paddedValueDomain(values: values)
        }
        let padding = max((high - low) * 0.2, abs(high) * 0.002)
        return (low - padding)...(high + padding)
    }
}

struct DashboardAllocationChart: View {
    let slices: [DashboardAllocationSlice]
    let amountsVisible: Bool
    @State private var showsDetails = false
    @Environment(\.dynamicTypeSize) private var typeSize

    private var total: Double { slices.reduce(0) { $0 + $1.amount } }

    var body: some View {
        VStack(spacing: 12) {
            Button {
                showsDetails = true
            } label: {
                HStack {
                    Text(AppLocalization.string("资产分布"))
                        .font(.headline)
                        .foregroundStyle(AssetTheme.textPrimary)
                    Spacer()
                    Text(AppLocalization.string("明细"))
                        .font(.subheadline)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(AssetTheme.textSecondary)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            GeometryReader { proxy in
                HStack(spacing: 0) {
                    ForEach(slices.indices, id: \.self) { index in
                        let slice = slices[index]
                        slice.color
                            .frame(width: proxy.size.width * share(of: slice.amount))
                            .overlay(alignment: .trailing) {
                                if index != slices.count - 1 {
                                    Rectangle().fill(AssetTheme.surfaceRaised).frame(width: 2)
                                }
                            }
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            .accessibilityHidden(true)

            LazyVGrid(columns: [GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 250 : 146), spacing: 18)],
                      spacing: 12) {
                ForEach(slices.indices, id: \.self) { index in
                    let slice = slices[index]
                    HStack(spacing: 5) {
                        Circle().fill(slice.color).frame(width: 8, height: 8)
                        Text(slice.title)
                            .foregroundStyle(AssetTheme.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(amountsVisible ? slice.amount.dashboardCompactCurrencyString() : "••••")
                            .fontWeight(.semibold)
                            .foregroundStyle(AssetTheme.textPrimary)
                            .layoutPriority(1)
                        Text(percentage(slice.amount))
                            .foregroundStyle(AssetTheme.textSecondary)
                            .layoutPriority(1)
                    }
                    .font(.footnote)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.top, 4)
        }
        .sheet(isPresented: $showsDetails) {
            NavigationStack {
                List {
                    ForEach(slices.indices, id: \.self) { index in
                        let slice = slices[index]
                        ForEach(slice.details) { detail in
                            HStack(spacing: 8) {
                                Circle().fill(slice.color).frame(width: 9, height: 9)
                                Text(detail.title)
                                Spacer()
                                Text(amountsVisible ? detail.amount.currencyString() : "••••••")
                                    .fontWeight(.semibold)
                                    .monospacedDigit()
                                Text(percentage(detail.amount))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .font(.subheadline)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .navigationTitle(AppLocalization.string("资产分布"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(AppLocalization.string("完成")) { showsDetails = false }
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func share(of amount: Double) -> Double {
        total > 0 ? amount / total : 0
    }

    private func percentage(_ amount: Double) -> String {
        share(of: amount).formatted(.percent.precision(.fractionLength(0)))
    }
}
