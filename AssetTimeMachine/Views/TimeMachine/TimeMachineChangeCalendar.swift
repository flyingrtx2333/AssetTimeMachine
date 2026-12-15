import SwiftUI
import UIKit
import Combine

/// Recorded closing balances, independent of the trend chart's display range and live prices.
struct TimeMachineChangeCalendar: View {
    let summaries: [TimeMachineSnapshotProjection]
    let revision: Int
    let selection: TimeMachineSelection
    private var selectedDate: Date? {
        get { selection.date }
        nonmutating set { selection.select(newValue) }
    }
    let amountsVisible: Bool
    let onOpenRecord: (UUID) -> Void
    @AppStorage(AssetChangePreferences.key, store: AssetChangePreferences.defaults)
    private var colorRaw = AssetChangeColorScheme.region.rawValue
    @State private var data: AssetChangeYear?
    private let cellHeight: CGFloat = 24
    private let rowGap: CGFloat = 4
    private let headerHeight: CGFloat = 19
    private let columnGap = AssetChangeCellPresentation.gap
    private var colors: AssetChangeColorScheme { AssetChangeColorScheme(rawValue: colorRaw) ?? .region }
    private var year: Int {
        Calendar.current.component(.year, from: selectedDate ?? summaries.last?.date ?? .now)
    }
    private var focused: AssetChangeDay? {
        guard let data else { return nil }
        return selectedDate.flatMap { data.day(on: $0) }
            ?? data.days.last { $0.snapshotID != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let data {
                header
                detail
                grid(data)
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .padding(.top, 4)
            }
        }
        .onAppear(perform: rebuild)
        .onChange(of: revision) { _, _ in rebuild() }
        .onChange(of: summaries.count) { _, _ in rebuild() }
        .onChange(of: year) { _, _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in rebuild() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in rebuild() }
    }

    private func grid(_ data: AssetChangeYear) -> some View {
        let focusedDate = focused.map(\.date).map { Calendar.current.startOfDay(for: $0) }
        return GeometryReader { geometry in
            let cellWidth = AssetChangeCellPresentation.cellWidth(for: geometry.size.width - 28)
            let activeWeek = focusedWeek(data)
            let leadingWeek = AssetChangeCellPresentation.leadingWeek(for: activeWeek,
                totalWeeks: data.weeks, availableWidth: geometry.size.width - 28, recordedWeeks: data.recordedWeeks)
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: rowGap) {
                    Color.clear.frame(height: headerHeight)
                    ForEach(0..<7) { weekday in
                        Text(weekdayLabel(weekday, data: data))
                            .font(.caption2).foregroundStyle(AssetTheme.textSecondary)
                            .frame(width: 22, height: cellHeight)
                    }
                }.frame(width: 22).accessibilityHidden(true)
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        // At most 54 weeks; exact offsets keep edge amounts complete.
                        HStack(alignment: .top, spacing: columnGap) {
                            ForEach(0..<data.weeks, id: \.self) { week in
                                VStack(spacing: rowGap) {
                                    Text(data.weekStarts[week], format: .dateTime.month(.defaultDigits).day().locale(AppLocalization.currentLocale))
                                        .font(.caption2.weight(week == activeWeek ? .bold : .medium))
                                        .foregroundStyle(week == activeWeek ? AssetTheme.goldSoft : AssetTheme.textSecondary)
                                        .monospacedDigit().lineLimit(1).frame(width: cellWidth, height: headerHeight)
                                    ForEach(0..<7) { weekday in
                                        if let day = data.day(week: week, weekday: weekday) { TimeMachineChangeDayCell(revision: data.id, day: day, level: data.intensity(for: day.change), width: cellWidth, height: cellHeight,
                                                colors: colors, selected: focusedDate == day.date,
                                                amountsVisible: amountsVisible, localeIdentifier: AppLocalization.currentLocale.identifier) { id in
                                                selectedDate = summaries.first { $0.id == id }?.date
                                            }.equatable() }
                                        else { Color.clear.frame(width: cellWidth, height: cellHeight).accessibilityHidden(true) }
                                    }
                                }.frame(width: cellWidth).id(week)
                            }
                        }.scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 0, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .onAppear { reader.scrollTo(leadingWeek, anchor: .leading) }
                    .onChange(of: data.year) { _, _ in reader.scrollTo(leadingWeek, anchor: .leading) }
                    .onChange(of: leadingWeek) { _, week in reader.scrollTo(week, anchor: .leading) }
                    .onChange(of: cellWidth) { _, _ in reader.scrollTo(leadingWeek, anchor: .leading) }
                }
            }
        }.frame(height: headerHeight + 7 * (cellHeight + rowGap))
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(AppLocalization.string("净资产变动"))
                .font(.headline)
            Spacer(minLength: 0)
            if let day = focused {
                Text(amount(day))
                    .font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
                    .foregroundStyle(amountsVisible ? day.change.map(colors.color) ?? AssetTheme.textSecondary : AssetTheme.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }

    private var detail: some View {
        HStack(spacing: 8) {
            if let day = focused {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { dates(for: day) }
                    VStack(alignment: .leading, spacing: 2) { dates(for: day) }
                }
                .font(.caption).foregroundStyle(AssetTheme.textSecondary)
            } else {
                Text(AppLocalization.string("无记录")).foregroundStyle(AssetTheme.textSecondary)
            }
            Spacer(minLength: 0)
            if let id = focused?.snapshotID {
                Button { onOpenRecord(id) } label: {
                    HStack(spacing: 4) {
                        Text(AppLocalization.string("记录"))
                        Image(systemName: "chevron.right").font(.caption2.bold())
                    }
                    .font(.subheadline.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }.tint(AssetTheme.goldSoft)
            }
        }
    }

    @ViewBuilder
    private func dates(for day: AssetChangeDay) -> some View {
        Text(day.date.formatted(.dateTime.year().month().day().locale(AppLocalization.currentLocale)))
        if let previous = day.previousDate, day.change != nil {
            Text(AppLocalization.format("较 %@", previous.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale))))
        }
    }

    private func amount(_ day: AssetChangeDay) -> String {
        guard amountsVisible else { return "••••" }
        guard day.snapshotID != nil else { return AppLocalization.string("无记录") }
        guard let change = day.change else { return AppLocalization.string("无对比记录") }
        return change == 0
            ? change.formatted(.currency(code: "CNY").precision(.fractionLength(2)))
            : change.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }
    private func weekdayLabel(_ weekday: Int, data: AssetChangeYear) -> String {
        Calendar.current.date(byAdding: .day, value: weekday - data.leadingDays, to: data.days[0].date)!
            .formatted(.dateTime.weekday(.narrow).locale(AppLocalization.currentLocale))
    }
    private func focusedWeek(_ data: AssetChangeYear) -> Int {
        let target = focused?.date ?? Calendar.current.startOfDay(for: .now)
        let offset = Calendar.current.dateComponents([.day], from: data.days[0].date, to: target).day ?? 0
        return max(0, min(data.weeks - 1, (offset + data.leadingDays) / 7))
    }
    private func rebuild() {
        data = AssetChangeYear(year: year, summaries: summaries)
    }
}

/// Only the previous and new selection rebuild their date/amount accessibility text.
private struct TimeMachineChangeDayCell: View, Equatable {
    let revision: UUID
    let day: AssetChangeDay
    let level: Int
    let width: CGFloat
    let height: CGFloat
    let colors: AssetChangeColorScheme
    let selected: Bool
    let amountsVisible: Bool
    let localeIdentifier: String
    let select: (UUID) -> Void
    @Environment(\.colorScheme) private var appearance
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision && lhs.day == rhs.day && lhs.level == rhs.level && lhs.width == rhs.width && lhs.height == rhs.height && lhs.colors == rhs.colors
            && lhs.selected == rhs.selected && lhs.amountsVisible == rhs.amountsVisible
            && lhs.localeIdentifier == rhs.localeIdentifier
    }
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let style = cellColors
        Button { if let id = day.snapshotID { select(id) } } label: {
            shape.fill(style.background)
                .overlay {
                    Text(cellText)
                        .font(.system(size: 12, weight: selected ? .bold : .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(style.foreground)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .padding(.horizontal, 3)
                }
                .overlay {
                    if selected {
                        shape.strokeBorder(AssetTheme.goldSoft, lineWidth: 2)
                    }
                }
                .frame(width: width, height: height)
                .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(day.snapshotID == nil)
            .accessibilityLabel(day.date.formatted(date: .complete, time: .omitted))
            .accessibilityValue(amount(day))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    private var cellColors: (background: Color, foreground: Color) {
        guard let change = day.change, level > 0 else {
            return AssetChangeCellPresentation.colors(day: day, level: level, scheme: colors, appearance: appearance)
        }
        let tint = colors.color(change)
        let strength = 0.08 + 0.09 * Double(level - 1)
        return (tint.opacity(strength), AssetTheme.textPrimary)
    }

    private var cellText: String {
        guard day.snapshotID != nil else { return "" }
        guard amountsVisible else { return "•••" }
        return day.change.map { AssetChangeCellPresentation.text($0, locale: Locale(identifier: localeIdentifier)) } ?? "—"
    }
    private func amount(_ day: AssetChangeDay) -> String {
        guard amountsVisible else { return "••••" }
        guard day.snapshotID != nil else { return AppLocalization.string("无记录") }
        guard let change = day.change else { return AppLocalization.string("无对比记录") }
        return change == 0 ? change.formatted(.currency(code: "CNY").precision(.fractionLength(2)))
            : change.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }
}
