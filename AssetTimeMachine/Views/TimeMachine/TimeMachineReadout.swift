import SwiftUI

extension Double {
    var timeMachineGoldText: String {
        formatted(.number.locale(AppLocalization.currentLocale).precision(.fractionLength(0...4))) + " g"
    }
}

/// Keep the selected values outside the plot so dragging never obscures a curve.
struct TimeMachineReadout: View {
    let point: TimeMachineTrendPoint
    let amountsVisible: Bool
    let showsGold: Bool
    let isProbing: Bool
    let canGenerateVideo: Bool
    let onToggleAmounts: () -> Void
    let onGenerateVideo: () -> Void
    let onReset: () -> Void
    let onStep: (AccessibilityAdjustmentDirection) -> Void
    let onOpenRecord: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: onToggleAmounts) {
                    HStack(spacing: 7) {
                        Text(AppLocalization.string("总资产") + " · CNY")
                            .lineLimit(1)
                            .minimumScaleFactor(0.78)
                        Image(systemName: amountsVisible ? "eye" : "eye.slash")
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(AppLocalization.string(amountsVisible ? "隐藏资产金额" : "显示资产金额"))
                Spacer(minLength: 4)
                dateControl
                    .padding(.trailing, isProbing ? 0 : 4)
                Button(action: onGenerateVideo) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!canGenerateVideo)
                .accessibilityLabel(AppLocalization.string("导出视频"))
            }
            .padding(.trailing, -10)
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(AssetTheme.textSecondary)
            .buttonStyle(.plain)

            Button { onOpenRecord?() } label: {
                VStack(alignment: .leading, spacing: 11) {
                    AssetTotalReadout(totalAmount: point.mainAssets, amountsVisible: amountsVisible)
                    HStack(spacing: 10) {
                        metric("净资产", value: point.netAssets.currencyString())
                        metric("负债", value: point.liabilities.currencyString())
                        if showsGold {
                            metric("黄金", value: goldText)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(onOpenRecord == nil)
            .accessibilityHint(onOpenRecord == nil ? "" : AppLocalization.string("查看当日记录"))
        }
    }

    private var dateControl: some View {
        HStack(spacing: 6) {
            Image(systemName: "calendar").accessibilityHidden(true)
            Text(point.date.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits)
                .locale(AppLocalization.currentLocale)))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityLabel(AppLocalization.string("选择历史日期"))
                .accessibilityValue(point.date.longDateString)
                .accessibilityAdjustableAction(onStep)
            if isProbing {
                Button(action: onReset) {
                    Image(systemName: "xmark.circle.fill")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .padding(.leading, -6)
                .accessibilityLabel(AppLocalization.string("最新"))
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(isProbing ? AssetTheme.goldSoft : AssetTheme.textSecondary)
    }

    private var goldText: String {
        guard let grams = TimeMachineGoldTrend.grams(in: point) else { return "—" }
        return grams.timeMachineGoldText
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(AppLocalization.string(title))
                .font(.caption.weight(.medium))
                .foregroundStyle(AssetTheme.textSecondary)
            Text(amountsVisible ? value : "••••••")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(AssetTheme.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct TimeMachineRangeStrip: View {
    @Binding var selectedRange: TimeMachineRange

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TimeMachineRange.allCases) { range in
                let selected = selectedRange == range
                Button { selectedRange = range } label: {
                    Text(shortTitle(range))
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? AssetTheme.goldSoft : AssetTheme.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 31)
                        .background(AssetTheme.gold.opacity(selected ? 0.13 : 0), in: Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(range.summaryLabel)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func shortTitle(_ range: TimeMachineRange) -> String {
        switch range {
        case .halfMonth: AppLocalization.string("15日")
        case .oneMonth: AppLocalization.format("%dM", 1)
        case .sixMonths: AppLocalization.format("%dM", 6)
        case .oneYear: AppLocalization.format("%dY", 1)
        case .threeYears: AppLocalization.format("%dY", 3)
        case .all: range.label
        }
    }
}
