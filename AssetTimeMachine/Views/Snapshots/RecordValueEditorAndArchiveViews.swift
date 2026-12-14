import AssetTimeMachineBacktestCore
import SwiftUI
import SwiftData
import Charts
import UIKit
import Combine

import UniformTypeIdentifiers


struct RecordValueEditorSheet: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title) private var scaledInputSize: CGFloat = 34
    @ScaledMetric(relativeTo: .title3) private var scaledUnitSize: CGFloat = 20
    @ScaledMetric(relativeTo: .title2) private var scaledCurrencySize: CGFloat = 25
    @ScaledMetric(relativeTo: .headline) private var scaledHeaderSize: CGFloat = 18
    @Environment(\.modelContext) private var modelContext

    private enum RecordValueField: Hashable {
        case primary
        case unitPrice
    }

    private struct RecordValueAutoFocusModifier: ViewModifier {
        @FocusState.Binding var focusedField: RecordValueField?

        func body(content: Content) -> some View {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-disableQuickEditAutoFocus") {
                content
            } else {
                content.defaultFocus($focusedField, .primary)
                    .task {
                        await focusPrimaryFieldAfterPresentation()
                    }
            }
            #else
            content.defaultFocus($focusedField, .primary)
                .task {
                    await focusPrimaryFieldAfterPresentation()
                }
            #endif
        }

        @MainActor
        private func focusPrimaryFieldAfterPresentation() async {
            await Task.yield()
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            focusedField = .primary
        }
    }

    let item: AssetItem
    let snapshot: AssetSnapshot?
    @ObservedObject private var marketStore: RemoteMarketStore
    let usesLiveMarketPrice: Bool
    let onCancel: () -> Void
    let onSaved: () -> Void

    @State private var amountText: String
    @State private var quantityText: String
    @State private var unitPriceText: String
    @State private var errorMessage: String?
    @State private var isRefreshingAutoPrice = false
    @State private var manualAutoPriceRefreshTask: Task<Void, Never>?
    @FocusState private var focusedField: RecordValueField?

    init(
        item: AssetItem,
        snapshot: AssetSnapshot?,
        marketStore: RemoteMarketStore? = nil,
        usesLiveMarketPrice: Bool = false,
        onCancel: @escaping () -> Void,
        onSaved: @escaping () -> Void
    ) {
        let resolvedMarketStore = marketStore ?? RemoteMarketStore()
        self.item = item
        self.snapshot = snapshot
        _marketStore = ObservedObject(wrappedValue: resolvedMarketStore)
        self.usesLiveMarketPrice = usesLiveMarketPrice
        self.onCancel = onCancel
        self.onSaved = onSaved

        let currentEntry = snapshot?.entries.first(where: { $0.item?.id == item.id })
        _amountText = State(initialValue: currentEntry?.amount?.recordInputString() ?? "")
        _quantityText = State(initialValue: currentEntry?.quantity?.recordInputString() ?? "")
        _unitPriceText = State(initialValue:
            currentEntry?.unitPrice?.recordInputString()
            ?? (usesLiveMarketPrice ? item.resolvedAutoUnitPrice(using: resolvedMarketStore)?.recordInputString() : nil)
            ?? ""
        )
    }

    private var isLiability: Bool {
        item.category?.group == .liability
    }

    private var primaryFieldTitle: String {
        switch item.valuationMethod {
        case .directAmount:
            return AppLocalization.string(isLiability ? "负债数额" : "资产数额")
        case .quantityAndUnitPrice:
            guard let unit = quantityUnitTitle, !unit.isEmpty else {
                return AppLocalization.string("数量")
            }
            return AppLocalization.format("数量（%@）", unit)
        }
    }

    private var usesAutomaticUnitPrice: Bool {
        usesLiveMarketPrice && item.marketAssetSymbol != nil
    }

    private var displayedUnitPriceText: String? {
        let trimmed = unitPriceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed
    }

    private var trailingUnitPriceTitle: String? {
        guard item.valuationMethod == .quantityAndUnitPrice else { return nil }
        return AppLocalization.string(usesAutomaticUnitPrice ? "参考单价" : "单价")
    }

    private var trailingUnitPriceValue: String? {
        guard item.valuationMethod == .quantityAndUnitPrice else { return nil }
        if usesAutomaticUnitPrice,
           let rate = item.resolvedAutoUnitPrice(using: marketStore) {
            return rate.currencyString()
        }
        return displayedUnitPriceText
    }

    private var trailingUnitPriceDate: String? {
        guard item.valuationMethod == .quantityAndUnitPrice,
              usesAutomaticUnitPrice else {
            return nil
        }
        guard let date = item.autoPriceDateString(using: marketStore) else { return nil }
        return AppLocalization.format("%@更新", date)
    }

    private var quantityUnitTitle: String? {
        guard item.valuationMethod == .quantityAndUnitPrice else { return nil }
        if usesAutomaticUnitPrice {
            return item.quantityUnitTitle(using: marketStore)
        }
        return item.persistedQuantityUnitTitle
    }

    private var inlinePrimaryTextFieldWidth: CGFloat {
        let text: String
        switch item.valuationMethod {
        case .directAmount:
            text = amountText
        case .quantityAndUnitPrice:
            text = quantityText
        }
        #if targetEnvironment(macCatalyst)
        return min(125, max(34, CGFloat(max(text.count, 1)) * 15))
        #else
        return min(170, max(34, CGFloat(max(text.count, 1)) * 21))
        #endif
    }

    private var currentMarketValue: Double? {
        switch item.valuationMethod {
        case .directAmount:
            guard let amount = normalizedReadonlyNumber(from: amountText), amount.isFinite else {
                return nil
            }
            return isLiability ? abs(amount) : amount
        case .quantityAndUnitPrice:
            guard let quantity = normalizedReadonlyNumber(from: quantityText),
                  let unitPrice = item.marketAssetSymbol == nil
                    || !usesAutomaticUnitPrice
                    ? normalizedReadonlyNumber(from: unitPriceText)
                    : item.resolvedAutoUnitPrice(using: marketStore),
                  quantity.isFinite,
                  unitPrice.isFinite else {
                return nil
            }
            return quantity * unitPrice
        }
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView { editorContent }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(maxWidth: quickEditorWidth)
                    .background(AssetTheme.surface)
            } else { editorContent }
        }
    }

    private var editorContent: some View {
        VStack(spacing: 0) {
            sheetHeader

            editorRow
                .padding(.horizontal, quickEditorPadding)
                .padding(.top, quickEditorTopPadding)
                .padding(.bottom, errorMessage == nil ? quickEditorBottomPadding : 12)

            if let errorMessage {
                Text(errorMessage)
                    .font(AppTypography.meta)
                    .foregroundStyle(AssetTheme.negative)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, quickEditorPadding)
                    .padding(.bottom, 14)
            }

            if item.valuationMethod == .quantityAndUnitPrice {
                Rectangle()
                    .fill(AssetTheme.border.opacity(0.55))
                    .frame(height: 1)
                    .padding(.horizontal, quickEditorPadding)

                marketValueRow
                    .padding(.horizontal, quickEditorPadding)
                    .padding(.top, marketValueTopPadding)
                    .padding(.bottom, marketValueBottomPadding)
            }
        }
        .frame(
            maxWidth: quickEditorWidth,
            minHeight: quickEditorMinHeight,
            alignment: .top
        )
        .background(panelShape.fill(AssetTheme.surface))
        .overlay {
            panelShape
                .stroke(
                    LinearGradient(
                        colors: [AssetTheme.border.opacity(0.75), AssetTheme.gold.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(color: .black.opacity(0.3), radius: 18, x: 0, y: 8)
        .contentShape(panelShape)
        .modifier(RecordValueAutoFocusModifier(focusedField: $focusedField))
        .onDisappear {
            manualAutoPriceRefreshTask?.cancel()
            manualAutoPriceRefreshTask = nil
            isRefreshingAutoPrice = false
        }
    }

    private var panelShape: UnevenRoundedRectangle {
        #if targetEnvironment(macCatalyst)
        UnevenRoundedRectangle(cornerRadii: .init(topLeading: 14, bottomLeading: 14, bottomTrailing: 14, topTrailing: 14))
        #else
        UnevenRoundedRectangle(cornerRadii: .init(topLeading: 28, bottomLeading: 0, bottomTrailing: 0, topTrailing: 28))
        #endif
    }

    private var quickEditorPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        18
        #else
        26
        #endif
    }

    private var quickEditorTopPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        20
        #else
        63
        #endif
    }

    private var quickEditorBottomPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        20
        #else
        44
        #endif
    }

    private var quickEditorWidth: CGFloat {
        #if targetEnvironment(macCatalyst)
        420
        #else
        540
        #endif
    }

    private var quickEditorMinHeight: CGFloat {
        #if targetEnvironment(macCatalyst)
        0
        #else
        item.valuationMethod == .directAmount ? 260 : 435
        #endif
    }

    private var marketValueTopPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        14
        #else
        24
        #endif
    }

    private var marketValueBottomPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        18
        #else
        30
        #endif
    }

    private var sheetHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
        if dynamicTypeSize.isAccessibilitySize {
            Text(AppLocalization.string(item.name))
                .font(.headline)
                .foregroundStyle(AssetTheme.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        HStack(spacing: 12) {
            Button(action: onCancel) {
                Image(systemName: "xmark")
                    .font(.system(size: quickHeaderIconSize, weight: .medium))
                    .foregroundStyle(AssetTheme.textPrimary)
                    .frame(width: quickHeaderButtonSize, height: quickHeaderButtonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(AppLocalization.string("取消"))

            Spacer(minLength: 4)

            if !dynamicTypeSize.isAccessibilitySize {
                Text(AppLocalization.string(item.name))
                .font(.system(size: quickHeaderTitleSize, weight: .semibold))
                .foregroundStyle(AssetTheme.textPrimary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                .minimumScaleFactor(0.78)

                Spacer(minLength: 4)
            }

            Button(action: save) {
                Text(AppLocalization.string("完成"))
                    .font(.system(size: quickHeaderTitleSize, weight: .semibold))
                    .foregroundStyle(AssetTheme.goldSoft)
                    .frame(minWidth: quickHeaderButtonSize, minHeight: quickHeaderButtonSize, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        }
        .padding(.horizontal, quickEditorPadding)
        .padding(.top, quickHeaderTopPadding)
    }

    private var quickHeaderIconSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        13
        #else
        19
        #endif
    }

    private var quickHeaderButtonSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        30
        #else
        44
        #endif
    }

    private var quickHeaderTitleSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        14
        #else
        scaledHeaderSize
        #endif
    }

    private var quickHeaderTopPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        12
        #else
        14
        #endif
    }

    private var editorRow: some View {
        ViewThatFits(in: .horizontal) {
            if !dynamicTypeSize.isAccessibilitySize { horizontalEditorRow }
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    AssetItemGlyph(item: item, accent: isLiability ? AssetTheme.negative : AssetTheme.goldSoft,
                        size: quickGlyphSize).frame(width: quickGlyphFrameSize, height: quickGlyphFrameSize)
                    inlinePrimaryField
                }
                if item.valuationMethod == .quantityAndUnitPrice {
                    inlineUnitPrice.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
    }

    private var horizontalEditorRow: some View {
        HStack(alignment: .center, spacing: 16) {
            AssetItemGlyph(
                item: item,
                accent: isLiability ? AssetTheme.negative : AssetTheme.goldSoft,
                size: quickGlyphSize
            )
            .frame(width: quickGlyphFrameSize, height: quickGlyphFrameSize)

            inlinePrimaryField

            if item.valuationMethod == .quantityAndUnitPrice {
                inlineUnitPrice
                    .frame(minWidth: 116, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
    }

    private var quickGlyphSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        26
        #else
        34
        #endif
    }

    private var quickGlyphFrameSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        36
        #else
        46
        #endif
    }

    private var inlinePrimaryField: some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            if item.valuationMethod == .directAmount {
                Text("¥")
                    .font(.system(size: primaryCurrencySize, weight: .medium))
                    .foregroundStyle(AssetTheme.textSecondary)
            }

            TextField(
                AppLocalization.format("输入%@", primaryFieldTitle),
                text: bindingForPrimaryField()
            )
            .keyboardType(.decimalPad)
            .textFieldStyle(.plain)
            .font(.system(size: primaryInputSize, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(AssetTheme.textPrimary)
            .focused($focusedField, equals: .primary)
            .minimumScaleFactor(0.65)
            .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : inlinePrimaryTextFieldWidth, alignment: .leading)

            if let quantityUnitTitle {
                Text(quantityUnitTitle)
                    .font(.system(size: primaryUnitSize, weight: .medium))
                    .foregroundStyle(AssetTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.bottom, 9)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(AssetTheme.goldSoft)
                .frame(height: 1)
        }
        .accessibilityLabel(primaryFieldTitle)
    }

    private var primaryCurrencySize: CGFloat {
        #if targetEnvironment(macCatalyst)
        18
        #else
        scaledCurrencySize
        #endif
    }

    private var primaryInputSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        25
        #else
        scaledInputSize
        #endif
    }

    private var primaryUnitSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        15
        #else
        scaledUnitSize
        #endif
    }

    @ViewBuilder
    private var inlineUnitPrice: some View {
        if usesAutomaticUnitPrice {
            VStack(alignment: .trailing, spacing: 8) {
                if let trailingUnitPriceValue {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(trailingUnitPriceValue)
                            .font(AppTypography.rowValue)
                            .monospacedDigit()
                            .foregroundStyle(AssetTheme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.76)

                        if let quantityUnitTitle {
                            Text("/ \(quantityUnitTitle)")
                                .font(AppTypography.meta)
                                .foregroundStyle(AssetTheme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Text(isRefreshingAutoPrice
                        ? AppLocalization.string("刷新中")
                        : trailingUnitPriceDate ?? "—")
                        .font(AppTypography.caption)
                        .monospacedDigit()
                        .foregroundStyle(AssetTheme.textSecondary)
                        .fixedSize(horizontal: !dynamicTypeSize.isAccessibilitySize, vertical: true)

                    refreshPriceButton
                }
            }
        } else {
            VStack(alignment: .trailing, spacing: 7) {
                Text(trailingUnitPriceTitle ?? AppLocalization.string("单价"))
                    .font(AppTypography.caption)
                    .foregroundStyle(AssetTheme.textSecondary)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("¥")
                        .font(AppTypography.meta)
                        .foregroundStyle(AssetTheme.textSecondary)
                    TextField(AppLocalization.string("单价"), text: $unitPriceText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16, weight: .medium))
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .foregroundStyle(AssetTheme.textPrimary)
                        .focused($focusedField, equals: .unitPrice)
                        .frame(maxWidth: 82)
                    if let quantityUnitTitle {
                        Text("/ \(quantityUnitTitle)")
                            .font(AppTypography.meta)
                            .foregroundStyle(AssetTheme.textSecondary)
                    }
                }
                .padding(.bottom, 5)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(AssetTheme.border.opacity(0.65))
                        .frame(height: 1)
                }
            }
        }
    }

    private var marketValueRow: some View {
        (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))) {
            Text(AppLocalization.string("本次市值"))
                .font(AppTypography.rowTitle)
                .foregroundStyle(AssetTheme.textSecondary)

            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 16) }

            Text(currentMarketValue?.currencyString() ?? "—")
                .font(AppTypography.panelHero)
                .monospacedDigit()
                .foregroundStyle(AssetTheme.goldSoft)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.72)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var refreshPriceButton: some View {
        Button(action: beginManualPriceRefresh) {
            Group {
                if isRefreshingAutoPrice {
                    ProgressView()
                        .controlSize(.small)
                        .tint(AssetTheme.goldSoft)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 15, weight: .medium))
                }
            }
            .foregroundStyle(AssetTheme.textSecondary)
            .frame(width: quickHeaderButtonSize, height: quickHeaderButtonSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isRefreshingAutoPrice)
        .accessibilityLabel(AppLocalization.string("手动刷新最新价格"))
    }

    private func beginManualPriceRefresh() {
        guard !isRefreshingAutoPrice else { return }
        manualAutoPriceRefreshTask?.cancel()
        isRefreshingAutoPrice = true
        errorMessage = nil
        let writeID = ModelContextMutationBarrier.shared.beginDeferredWrite()
        manualAutoPriceRefreshTask = Task {
            defer { ModelContextMutationBarrier.shared.finishDeferredWrite(writeID) }
            do {
                try await ModelContextMutationBarrier.shared.waitUntilWriteIsAllowed(writeID)
            } catch {
                return
            }
            await refreshAutoPriceManually()
            guard !Task.isCancelled else { return }
            manualAutoPriceRefreshTask = nil
        }
    }

    private func bindingForPrimaryField() -> Binding<String> {
        switch item.valuationMethod {
        case .directAmount:
            return $amountText
        case .quantityAndUnitPrice:
            return $quantityText
        }
    }

    @MainActor
    private func save() {
        guard let snapshot else {
            errorMessage = AppLocalization.string("记录数据不完整，暂时无法保存")
            return
        }

        do {
            try saveCurrentValues(into: snapshot)
            onSaved()
        } catch let error as RecordValueValidationError {
            errorMessage = error.message
        } catch {
            errorMessage = AppLocalization.string("保存失败，请稍后再试")
            print("[AssetTimeMachine] record value save failed: \(error)")
        }
    }

    @MainActor
    private func saveCurrentValues(into snapshot: AssetSnapshot) throws {
        switch item.valuationMethod {
        case .directAmount:
            let amount = try validatedNumber(from: amountText, forcePositive: isLiability, fieldName: primaryFieldTitle)
            try SnapshotService.upsertEntry(snapshot: snapshot, item: item, amount: amount, in: modelContext)
        case .quantityAndUnitPrice:
            let quantity = try validatedNumber(from: quantityText, fieldName: primaryFieldTitle)
            let unitPrice: Double?
            if usesAutomaticUnitPrice,
               let autoRate = item.resolvedAutoUnitPrice(using: marketStore) {
                unitPrice = autoRate
                unitPriceText = autoRate.recordInputString()
            } else {
                unitPrice = try validatedNumber(from: unitPriceText, fieldName: AppLocalization.string("参考单价"))
            }
            try SnapshotService.upsertEntry(snapshot: snapshot, item: item, quantity: quantity, unitPrice: unitPrice, in: modelContext)
        }
    }

    @MainActor
    private func refreshAutoPriceManually() async {
        defer {
            if !Task.isCancelled {
                isRefreshingAutoPrice = false
            }
        }
        guard usesAutomaticUnitPrice, !Task.isCancelled else { return }

        guard let symbol = item.marketAssetSymbol else { return }
        let didRefreshLiveData = await marketStore.refreshRecordPrice(for: symbol)
        guard !Task.isCancelled else { return }
        guard didRefreshLiveData else {
            errorMessage = marketStore.errorMessage ?? AppLocalization.string("暂时没拿到最新价格，稍后再试")
            return
        }

        guard let latestRate = item.resolvedAutoUnitPrice(using: marketStore) else {
            errorMessage = AppLocalization.string("暂时没拿到最新价格，稍后再试")
            return
        }

        unitPriceText = latestRate.recordInputString()

        guard let snapshot else { return }
        guard !Task.isCancelled else { return }
        do {
            // A quote refresh must not save the editor's pending quantity or turn
            // an inherited balance into a user-confirmed value.
            if let entry = snapshot.entries.first(where: { $0.item?.id == item.id }),
               entry.unitPrice != latestRate {
                entry.unitPrice = latestRate
                entry.updatedAt = .now
                snapshot.updatedAt = .now
                try modelContext.save()
            }
        } catch {
            errorMessage = AppLocalization.string("刷新后写入记录失败，请稍后再试")
            print("[AssetTimeMachine] manual auto price refresh failed: \(error)")
        }
    }

    private func validatedNumber(from text: String, forcePositive: Bool = false, fieldName: String) throws -> Double? {
        try validatedRecordValueNumber(from: text, forcePositive: forcePositive, fieldName: fieldName)
    }

    private func normalizedReadonlyNumber(from text: String) -> Double? {
        let raw = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        guard let value = Double(raw), value.isFinite else { return nil }
        return value
    }
}

struct RecordValueValidationError: Error {
    let message: String
}

private func validatedRecordValueNumber(from text: String, forcePositive: Bool = false, fieldName: String) throws -> Double? {
    let raw = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !raw.isEmpty else { return nil }
    guard let value = Double(raw), value.isFinite else {
        throw RecordValueValidationError(message: AppLocalization.format("%@请输入有效数字", fieldName))
    }
    return forcePositive ? abs(value) : value
}

struct SnapshotArchiveView: View {
    @Environment(\.modelContext) private var modelContext
    @State private var archiveProjections: [SnapshotArchiveProjection] = []
    @State private var isLoadingArchive = true
    @State private var pendingDeletionProjection: SnapshotArchiveProjection?
    @State private var deletionErrorMessage: String?
    @State private var projectionRevision = 0

    var body: some View {
        ZStack {
            AssetTheme.pageGradient.ignoresSafeArea()

            if isLoadingArchive && archiveProjections.isEmpty {
                LoadingStateCard(title: AppLocalization.string("记录加载中"))
                    .padding(.horizontal, 20)
            } else if archiveProjections.isEmpty {
                EmptyStateCard(
                    title: AppLocalization.string("暂无记录"),
                    systemImage: "calendar.badge.plus"
                )
                .padding(.horizontal, 20)
            } else {
                List {
                    ForEach(archiveProjections) { projection in
                        NavigationLink(value: projection.id) {
                            SnapshotArchiveRow(projection: projection)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                pendingDeletionProjection = projection
                            } label: {
                                Label(AppLocalization.string("删除"), systemImage: "trash")
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(AssetTheme.surface.opacity(0.94))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarRole(.editor)
        .navigationDestination(for: UUID.self) { snapshotID in
            SnapshotArchiveDetailDestination(snapshotID: snapshotID)
        }
        .task(id: projectionRevision) {
            let container = modelContext.container
            do {
                let projections = try await BackgroundTaskWork.run {
                    let store = TimeMachineSnapshotProjectionStore(modelContainer: container)
                    return try await store.fetchArchiveProjections()
                }
                guard !Task.isCancelled else { return }
                archiveProjections = projections
                isLoadingArchive = false
            } catch is CancellationError {
                return
            } catch {
                isLoadingArchive = false
                print("[AssetTimeMachine] fetch archive projections failed: \(error)")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { notification in
            guard PortfolioSaveNotificationFilter.affectsPortfolio(notification) else { return }
            projectionRevision &+= 1
        }
        .alert(
            AppLocalization.string("确认删除这条记录？"),
            isPresented: Binding(
                get: { pendingDeletionProjection != nil },
                set: { if !$0 { pendingDeletionProjection = nil } }
            ),
            presenting: pendingDeletionProjection
        ) { projection in
            Button(AppLocalization.string("取消"), role: .cancel) {
                pendingDeletionProjection = nil
            }
            Button(AppLocalization.string("删除"), role: .destructive) {
                delete(projection: projection)
                pendingDeletionProjection = nil
            }
        } message: { projection in
            Text(AppLocalization.format(
                "将删除 %@ 的资产记录，删除后无法恢复。",
                projection.date.longDateString
            ))
        }
        .alert(AppLocalization.string("删除失败"), isPresented: Binding(
            get: { deletionErrorMessage != nil },
            set: { if !$0 { deletionErrorMessage = nil } }
        )) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(deletionErrorMessage ?? AppLocalization.string("请稍后再试"))
        }
    }

    @MainActor
    private func delete(projection: SnapshotArchiveProjection) {
        do {
            let snapshotID = projection.id
            var descriptor = FetchDescriptor<AssetSnapshot>(
                predicate: #Predicate<AssetSnapshot> { snapshot in
                    snapshot.id == snapshotID
                }
            )
            descriptor.fetchLimit = 1
            guard let snapshot = try modelContext.fetch(descriptor).first else { return }
            try SyncDeletionService.record(entityID: snapshotID, kind: .snapshot, in: modelContext)
            modelContext.delete(snapshot)
            try modelContext.save()
        } catch {
            modelContext.rollback()
            deletionErrorMessage = AppLocalization.string("这条记录未被删除，请稍后重试。")
            print("[AssetTimeMachine] delete snapshot failed: \(error)")
        }
    }
}

struct SnapshotArchiveRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let projection: SnapshotArchiveProjection

    var body: some View {
        (dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))) {
            VStack(alignment: .leading, spacing: 4) {
                Text(projection.date.longDateString)
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AssetTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(AppLocalization.format(
                    "%d 项 · 负债 %@",
                    projection.entryCount,
                    projection.totalLiabilities.currencyString()
                ))
                    .financialPrivacy()
                    .font(AppTypography.caption)
                    .foregroundStyle(AssetTheme.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            Text(projection.netAssets.currencyString())
                .financialPrivacy()
                .font(AppTypography.rowTitle)
                .foregroundStyle(AssetTheme.goldSoft)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.vertical, 2)
    }
}

private struct SnapshotArchiveDetailDestination: View {
    @Environment(\.modelContext) private var modelContext
    let snapshotID: UUID
    @State private var snapshot: AssetSnapshot?
    @State private var didLoad = false

    var body: some View {
        Group {
            if let snapshot {
                SnapshotDetailView(snapshot: snapshot)
            } else if didLoad {
                ContentUnavailableView(
                    AppLocalization.string("记录不存在"),
                    systemImage: "calendar.badge.exclamationmark"
                )
            } else {
                ZStack {
                    AssetTheme.pageGradient.ignoresSafeArea()
                    ProgressView()
                        .tint(AssetTheme.gold)
                }
            }
        }
        .task(id: snapshotID) {
            var descriptor = FetchDescriptor<AssetSnapshot>(
                predicate: #Predicate<AssetSnapshot> { snapshot in
                    snapshot.id == snapshotID
                }
            )
            descriptor.fetchLimit = 1
            snapshot = try? modelContext.fetch(descriptor).first
            didLoad = true
        }
    }
}

struct SnapshotDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var categories: [AssetCategory]
    let snapshot: AssetSnapshot
    @State private var editingEntry: AssetEntry?
    @State private var entryEditorDraftID: UUID?

    private var layout: SnapshotListLayout {
        SnapshotRecordLayoutBuilder.make(
            snapshot: snapshot,
            categories: categories,
            includeInactiveSnapshotItems: true
        )
    }

    var body: some View {
        let layout = layout

        ZStack {
            AssetTheme.pageGradient.ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 16) {
                    HStack {
                        ATMBackButton {
                            dismiss()
                        }
                        Spacer(minLength: 0)
                    }

                    RecordPageHero(
                        snapshot: snapshot,
                        totalAssets: layout.displayedTotalAssets,
                        netAssets: layout.displayedNetAssets,
                        totalLiabilities: layout.displayedTotalLiabilities,
                        showsActionChips: false,
                        onAddAsset: {}
                    )
                    .padding(.bottom, 2)

                    RecordSnapshotSections(
                        layout: layout,
                        onEdit: { _ in },
                        onEditValue: { _ in },
                        isReadOnly: true,
                        onReadOnlyEdit: { entry in
                            presentEntryEditor(entry)
                        }
                    )

                    Color.clear.frame(height: 32)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 18)
                .padding(.bottom, TabScrollLayout.bottomPadding)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(editingEntry == nil ? .visible : .hidden, for: .tabBar)
        .overlay {
            if let entry = editingEntry,
               let item = entry.item {
                ZStack {
                    Rectangle()
                        .fill(Color.clear)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissEntryEditor()
                        }

                    VStack(spacing: 0) {
                        Spacer(minLength: 0)

                        RecordValueEditorSheet(
                            item: item,
                            snapshot: snapshot,
                            usesLiveMarketPrice: false,
                            onCancel: {
                                dismissEntryEditor()
                            },
                            onSaved: {
                                dismissEntryEditor()
                            }
                        )
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .zIndex(10)
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.92), value: editingEntry?.id)
        .onDisappear {
            finishEntryEditorDraft()
        }
    }

    @MainActor
    private func presentEntryEditor(_ entry: AssetEntry) {
        guard entryEditorDraftID == nil else {
            editingEntry = entry
            return
        }
        guard let draftID = ModelContextMutationBarrier.shared.beginEditorDraft() else { return }
        entryEditorDraftID = draftID
        editingEntry = entry
    }

    @MainActor
    private func finishEntryEditorDraft() {
        guard let entryEditorDraftID else { return }
        ModelContextMutationBarrier.shared.finishEditorDraft(entryEditorDraftID)
        self.entryEditorDraftID = nil
    }

    @MainActor
    private func dismissEntryEditor() {
        dismissActiveKeyboard()
        editingEntry = nil
        finishEntryEditorDraft()
    }
}
