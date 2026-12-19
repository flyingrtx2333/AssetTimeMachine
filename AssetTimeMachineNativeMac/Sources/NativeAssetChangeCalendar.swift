import AppKit
import SwiftUI

struct NativeAssetChangeCalendar: View {
    let summaries: [TimeMachineSnapshotProjection]
    let revision: Int
    let selectedID: UUID?
    let selectedDate: Date?
    let select: (UUID) -> Void
    @AppStorage(AssetChangePreferences.key, store: AssetChangePreferences.defaults)
    private var colorRaw = AssetChangeColorScheme.region.rawValue
    @State private var data: AssetChangeYear?
    @State private var hovered: Date?
    @State private var builtYear: Int?
    @State private var builtRevision: Int?
    @State private var builtDay: Date?
    private var colors: AssetChangeColorScheme { AssetChangeColorScheme(rawValue: colorRaw) ?? .region }
    private var year: Int {
        Calendar.current.component(.year, from: selectedDate ?? summaries.last?.date ?? .now)
    }
    private var focused: AssetChangeDay? {
        guard let data else { return nil }
        if let hovered { return data.day(on: hovered) }
        return selectedID.flatMap { data.day(snapshotID: $0) }
            ?? data.days.last { $0.snapshotID != nil }
    }

    var body: some View {
        Group {
            if let data { calendar(data) }
            else { Color.clear.frame(height: NativeChangeMatrixStyle.gridHeight + 52) }
        }
        .onAppear { rebuildIfNeeded() }
        .onChange(of: revision) { _, _ in rebuildIfNeeded(force: true) }
        .onChange(of: year) { _, _ in rebuildIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in rebuildIfNeeded() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in rebuildIfNeeded() }
    }

    private func calendar(_ data: AssetChangeYear) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(yearLabel(for: data.year))
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(NativePalette.text)
                if let day = focused {
                    focusedReadout(day)
                }
                Spacer(minLength: 8)
                HStack(spacing: 14) {
                    NativeChangeRampLegend(label: AppLocalization.string("跌"), isPositive: false, colors: colors)
                    NativeChangeRampLegend(label: AppLocalization.string("涨"), isPositive: true, colors: colors)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(NativePalette.secondary.opacity(0.7))
            }
            NativeAssetChangeGrid(data: data, selectedID: selectedID, colors: colors,
                localeIdentifier: AppLocalization.currentLocale.identifier,
                select: select, hover: { hovered = $0 }).equatable()
        }
    }

    private func focusedReadout(_ day: AssetChangeDay) -> some View {
        let tint = day.change.map { NativeChangeMatrixStyle.semanticText(for: $0, scheme: colors) } ?? NativePalette.secondary
        let comparisonText = comparison(day)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("·")
                .foregroundStyle(NativePalette.secondary.opacity(0.45))
            Text(day.date.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale)))
                .font(.system(size: 12)).monospacedDigit()
                .foregroundStyle(NativePalette.secondary)
            if !comparisonText.isEmpty {
                Text(comparisonText)
                    .font(.system(size: 11.5)).monospacedDigit()
                    .foregroundStyle(NativePalette.secondary.opacity(0.75))
            }
            Text(amount(day))
                .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                .foregroundStyle(tint)
        }
        .lineLimit(1)
    }

    private func yearLabel(for year: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(year: year, month: 1, day: 1)) ?? .now
        return date.formatted(.dateTime.year().locale(AppLocalization.currentLocale))
    }

    private func amount(_ day: AssetChangeDay) -> String {
        guard day.snapshotID != nil else { return AppLocalization.string("无记录") }
        guard let change = day.change else { return AppLocalization.string("无对比记录") }
        if change == 0 { return change.formatted(.currency(code: "CNY").precision(.fractionLength(2))) }
        return change.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }
    private func comparison(_ day: AssetChangeDay) -> String {
        guard let previous = day.previousDate, day.change != nil else { return "" }
        return AppLocalization.format("较 %@", previous.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale)))
    }
    private func rebuildIfNeeded(force: Bool = false) {
        let today = Calendar.current.startOfDay(for: .now)
        if !force, data != nil, builtYear == year, builtRevision == revision, builtDay == today {
            return
        }
        builtYear = year
        builtRevision = revision
        builtDay = today
        data = AssetChangeYear(year: year, summaries: summaries)
        hovered = nil
    }
}

private struct NativeChangeRampLegend: View {
    let label: String
    let isPositive: Bool
    let colors: AssetChangeColorScheme
    @Environment(\.colorScheme) private var appearance

    var body: some View {
        let sampleChange: Double = isPositive ? 1 : -1
        HStack(spacing: 4) {
            Text(label)
            HStack(spacing: 2.5) {
                ForEach(1...5, id: \.self) { level in
                    let tone = NativeChangeMatrixStyle.cellColors(change: sampleChange, hasSnapshot: true,
                        isFuture: false, level: level, scheme: colors, appearance: appearance)
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(tone.background)
                        .frame(width: 8, height: 8)
                }
            }
        }
    }
}

/// Spacious, whisper-quiet tonal matrix designed for dedicated full-stage calendar browsing.
private enum NativeChangeMatrixStyle {
    static let cellHeight: CGFloat = 30
    static let cellGap: CGFloat = 6
    static let headerHeight: CGFloat = 18
    static let gridHeight: CGFloat = headerHeight + 7 * (cellHeight + cellGap)
    static let cornerRadius: CGFloat = 8

    static let roseAccent = NativePalette.adaptive(light: 0xB03A3A, dark: 0xEB9494)
    static let sageAccent = NativePalette.adaptive(light: 0x227851, dark: 0x7AD6AD)

    static func semanticText(for change: Double, scheme: AssetChangeColorScheme) -> Color {
        guard change != 0 else { return NativePalette.secondary }
        let red = change > 0 ? scheme.redIsUp() : !scheme.redIsUp()
        return red ? roseAccent : sageAccent
    }

    private static let lightRedFill: [UInt32] = [0xFDF7F7, 0xFCEFEF, 0xFAE4E4, 0xF7D5D5, 0xF4C4C4]
    private static let lightRedText: [UInt32] = [0xA84444, 0x9C3939, 0x8F2D2D, 0x7F2222, 0x6E1919]

    private static let lightGreenFill: [UInt32] = [0xF4FBF7, 0xE9F6EF, 0xD8EFE2, 0xC2E6D3, 0xA9DBBF]
    private static let lightGreenText: [UInt32] = [0x26744E, 0x1F6945, 0x195C3B, 0x134F32, 0x0D4027]

    private static let darkRedFill: [UInt32] = [0x241B1E, 0x2D1E22, 0x382127, 0x45252C, 0x542A33]
    private static let darkRedText: [UInt32] = [0xE6A1A1, 0xECAEAE, 0xF2BCBC, 0xF7CDCD, 0xFCE0E0]

    private static let darkGreenFill: [UInt32] = [0x182520, 0x1B2E27, 0x1E3A2F, 0x22483A, 0x275746]
    private static let darkGreenText: [UInt32] = [0x89D4B2, 0x97DCBC, 0xAAE6C9, 0xBFF0D8, 0xD9F8E8]

    static func cellColors(change: Double?, hasSnapshot: Bool, isFuture: Bool, level: Int,
                           scheme: AssetChangeColorScheme, appearance: ColorScheme)
        -> (background: Color, foreground: Color) {
        let dark = appearance == .dark
        guard let change, change != 0 else {
            if hasSnapshot {
                return (
                    background: dark ? rgb(0x262930) : rgb(0xF1F2F5),
                    foreground: dark ? rgb(0x9FA6B2) : rgb(0x6B7280)
                )
            }
            return (background: .clear, foreground: .clear)
        }
        let red = change > 0 ? scheme.redIsUp() : !scheme.redIsUp()
        let index = max(0, min(4, level - 1))
        if dark {
            let fills = red ? darkRedFill : darkGreenFill
            let texts = red ? darkRedText : darkGreenText
            return (rgb(fills[index]), rgb(texts[index]))
        } else {
            let fills = red ? lightRedFill : lightGreenFill
            let texts = red ? lightRedText : lightGreenText
            return (rgb(fills[index]), rgb(texts[index]))
        }
    }

    private static func rgb(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double((value >> 16) & 255) / 255,
              green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, opacity: 1)
    }
}

/// Hover changes only the summary; a new selection updates just the two affected cells.
private struct NativeAssetChangeGrid: View, Equatable {
    let data: AssetChangeYear
    let selectedID: UUID?
    let colors: AssetChangeColorScheme
    let localeIdentifier: String
    let select: (UUID) -> Void
    let hover: (Date?) -> Void
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.data.id == rhs.data.id && lhs.selectedID == rhs.selectedID
            && lhs.colors == rhs.colors && lhs.localeIdentifier == rhs.localeIdentifier
    }
    var body: some View {
        GeometryReader { geometry in
            let available = max(1, geometry.size.width - 26)
            let gap = NativeChangeMatrixStyle.cellGap
            let columns = max(1, floor((available + gap) / (AssetChangeCellPresentation.width + gap)))
            let cellWidth = max(1, (available - (columns - 1) * gap) / columns)
            let leadingWeek = AssetChangeCellPresentation.leadingWeek(for: focusedWeek,
                totalWeeks: data.weeks, availableWidth: available, recordedWeeks: data.recordedWeeks, gap: gap)
            let lastRecordedWeek = data.recordedWeeks?.upperBound ?? (data.weeks - 1)
            HStack(alignment: .top, spacing: 6) {
                VStack(spacing: gap) {
                    Color.clear.frame(height: NativeChangeMatrixStyle.headerHeight)
                    ForEach(0..<7, id: \.self) { weekday in
                        Text(weekdayLabel(weekday))
                            .font(.system(size: 10.5))
                            .foregroundStyle(NativePalette.secondary.opacity(0.6))
                            .frame(width: 20, height: NativeChangeMatrixStyle.cellHeight, alignment: .leading)
                    }
                }.frame(width: 20).accessibilityHidden(true)
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        // At most 54 weeks; exact offsets keep edge amounts complete.
                        HStack(alignment: .top, spacing: gap) {
                            ForEach(0..<data.weeks, id: \.self) { week in
                                let isFutureWeek = week > lastRecordedWeek
                                VStack(spacing: gap) {
                                    Text(data.weekStarts[week], format: .dateTime.month(.defaultDigits).day().locale(AppLocalization.currentLocale))
                                        .font(.system(size: 10.5)).monospacedDigit()
                                        .foregroundStyle(NativePalette.secondary.opacity(isFutureWeek ? 0.25 : 0.7))
                                        .frame(width: cellWidth, height: NativeChangeMatrixStyle.headerHeight)
                                    ForEach(0..<7, id: \.self) { weekday in
                                        if let day = data.day(week: week, weekday: weekday) {
                                            NativeAssetChangeCell(day: day, level: data.intensity(for: day.change), width: cellWidth, colors: colors,
                                                selected: day.snapshotID != nil && day.snapshotID == selectedID,
                                                localeIdentifier: localeIdentifier, select: select, hover: hover).equatable()
                                        } else {
                                            Color.clear.frame(width: cellWidth, height: NativeChangeMatrixStyle.cellHeight)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                }.frame(width: cellWidth).id(week)
                            }
                        }
                        .padding(.vertical, 3)
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, 0, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .onAppear { reader.scrollTo(leadingWeek, anchor: .leading) }
                    .onChange(of: data.id) { _, _ in reader.scrollTo(leadingWeek, anchor: .leading) }
                    .onChange(of: data.year) { _, _ in reader.scrollTo(leadingWeek, anchor: .leading) }
                    .onChange(of: leadingWeek) { _, week in reader.scrollTo(week, anchor: .leading) }
                    .onChange(of: cellWidth) { _, _ in reader.scrollTo(leadingWeek, anchor: .leading) }
                }
            }
        }.frame(height: NativeChangeMatrixStyle.gridHeight + 6)
    }
    private var focusedWeek: Int {
        let day = selectedID.flatMap { data.day(snapshotID: $0) } ?? data.days.last { $0.snapshotID != nil }
        let offset = Calendar.current.dateComponents([.day], from: data.days[0].date, to: day?.date ?? .now).day ?? 0
        return max(0, min(data.weeks - 1, (offset + data.leadingDays) / 7))
    }
    private func weekdayLabel(_ index: Int) -> String {
        return Calendar.current.date(byAdding: .day, value: index - data.leadingDays, to: data.days[0].date)!
            .formatted(.dateTime.weekday(.narrow).locale(AppLocalization.currentLocale))
    }
}

private struct NativeAssetChangeCell: View, Equatable {
    let day: AssetChangeDay
    let level: Int
    let width: CGFloat
    let colors: AssetChangeColorScheme
    let selected: Bool
    let localeIdentifier: String
    let select: (UUID) -> Void
    let hover: (Date?) -> Void
    @Environment(\.colorScheme) private var appearance
    @State private var isHovered = false
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.day == rhs.day && lhs.level == rhs.level && lhs.width == rhs.width && lhs.colors == rhs.colors
            && lhs.selected == rhs.selected && lhs.localeIdentifier == rhs.localeIdentifier
    }
    var body: some View {
        let dateText: String = day.date.formatted(Date.FormatStyle(date: .complete, time: .omitted).locale(AppLocalization.currentLocale))
        let amountText: String = amount
        let comparisonText: String = comparison
        let detailText = amountText + " " + comparisonText
        let tooltip = dateText + "\n" + amountText + (comparisonText.isEmpty ? "" : "\n" + comparisonText)
        return Button { if let id = day.snapshotID { select(id) } } label: { glyph }
            .buttonStyle(.plain).disabled(day.snapshotID == nil)
            .onHover { inside in
                isHovered = inside && day.snapshotID != nil
                hover(inside ? day.date : nil)
            }
            .help(Text(tooltip))
            .accessibilityLabel(Text(dateText))
            .accessibilityValue(Text(detailText))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
    @ViewBuilder
    private var glyph: some View {
        let shape = RoundedRectangle(cornerRadius: NativeChangeMatrixStyle.cornerRadius, style: .continuous)
        if day.snapshotID != nil {
            let tone = NativeChangeMatrixStyle.cellColors(
                change: day.change, hasSnapshot: true, isFuture: false,
                level: level, scheme: colors, appearance: appearance
            )
            shape
                .fill(tone.background)
                .overlay {
                    Text(day.change.map { AssetChangeCellPresentation.text($0, locale: Locale(identifier: localeIdentifier)) } ?? "—")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .foregroundStyle(tone.foreground)
                        .lineLimit(1).minimumScaleFactor(0.78)
                        .padding(.horizontal, 4)
                }
                .overlay(
                    shape.strokeBorder(
                        selected ? NativePalette.accent : (isHovered ? NativePalette.text.opacity(0.24) : .clear),
                        lineWidth: selected ? 1.5 : 1
                    )
                )
                .modifier(SelectedCellShadow(selected: selected))
                .frame(width: width, height: NativeChangeMatrixStyle.cellHeight)
        } else if !day.isFuture {
            Circle()
                .fill((appearance == .dark ? Color.white : Color.black).opacity(0.11))
                .frame(width: 3, height: 3)
                .frame(width: width, height: NativeChangeMatrixStyle.cellHeight)
        } else {
            Color.clear
                .frame(width: width, height: NativeChangeMatrixStyle.cellHeight)
        }
    }
    private var amount: String {
        guard day.snapshotID != nil else { return AppLocalization.string("无记录") }
        guard let change = day.change else { return AppLocalization.string("无对比记录") }
        return change == 0 ? change.formatted(.currency(code: "CNY").precision(.fractionLength(2)))
            : change.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }
    private var comparison: String {
        guard let previous = day.previousDate, day.change != nil else { return "" }
        return AppLocalization.format("较 %@", previous.formatted(Date.FormatStyle(date: .numeric, time: .omitted).locale(AppLocalization.currentLocale)))
    }
}

private struct SelectedCellShadow: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        if selected {
            content.shadow(color: NativePalette.accent.opacity(0.22), radius: 5, y: 1)
        } else {
            content
        }
    }
}
