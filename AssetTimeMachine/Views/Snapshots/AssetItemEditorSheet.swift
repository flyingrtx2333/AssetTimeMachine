import AssetTimeMachineBacktestCore
import SwiftUI
import SwiftData
import Charts
import UIKit
import Combine

import UniformTypeIdentifiers


private enum AddAssetItemStep: Int {
    case asset
    case details
}

private struct RecordSecurityCatalogPagingState {
    private(set) var nextPageBySection = ["etf": 2, "a_share": 2]
    private(set) var hasMoreBySection = ["etf": false, "a_share": false]

    func canLoadMore(_ sectionID: String) -> Bool {
        hasMoreBySection[sectionID] == true
    }

    func nextPage(_ sectionID: String) -> Int {
        nextPageBySection[sectionID] ?? 2
    }

    mutating func reset(hasMore: [String: Bool]) {
        nextPageBySection = ["etf": 2, "a_share": 2]
        hasMoreBySection = [
            "etf": hasMore["etf"] == true,
            "a_share": hasMore["a_share"] == true
        ]
    }

    mutating func completePage(sectionID: String, hasMore: Bool) {
        nextPageBySection[sectionID] = nextPage(sectionID) + 1
        hasMoreBySection[sectionID] = hasMore
    }
}

private struct AddAssetStepIndicator: View {
    let step: AddAssetItemStep
    let onSelectAssetStep: () -> Void

    var body: some View {
        HStack(spacing: indicatorSpacing) {
            Button(action: onSelectAssetStep) {
                stepLabel(
                    number: 1,
                    title: AppLocalization.string("选择资产"),
                    isActive: step == .asset,
                    isCompleted: step == .details
                )
            }
            .buttonStyle(.plain)
            .disabled(step == .asset)

            Rectangle()
                .fill(step == .details ? AssetTheme.gold.opacity(0.72) : AssetTheme.border.opacity(0.48))
                .frame(maxWidth: indicatorLineWidth, maxHeight: 1)

            stepLabel(
                number: 2,
                title: AppLocalization.string("资产详情"),
                isActive: step == .details,
                isCompleted: false
            )
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }

    private func stepLabel(number: Int, title: String, isActive: Bool, isCompleted: Bool) -> some View {
        HStack(spacing: indicatorLabelSpacing) {
            ZStack {
                Circle()
                    .fill(isActive || isCompleted ? AssetTheme.gold : AssetTheme.overlaySubtle)
                if isCompleted {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.76))
                } else {
                    Text(String(number))
                        .font(AppTypography.captionStrong)
                        .foregroundStyle(isActive ? Color.black.opacity(0.76) : AssetTheme.textSecondary)
                }
            }
            .frame(width: indicatorCircleSize, height: indicatorCircleSize)

            Text(title)
                .font(AppTypography.captionStrong)
                .foregroundStyle(isActive || isCompleted ? AssetTheme.textPrimary : AssetTheme.textSecondary)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalization.format("步骤 %d：%@", number, title))
    }

    private var indicatorSpacing: CGFloat {
        #if targetEnvironment(macCatalyst)
        7
        #else
        10
        #endif
    }

    private var indicatorLineWidth: CGFloat {
        #if targetEnvironment(macCatalyst)
        30
        #else
        46
        #endif
    }

    private var indicatorLabelSpacing: CGFloat {
        #if targetEnvironment(macCatalyst)
        5
        #else
        7
        #endif
    }

    private var indicatorCircleSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        20
        #else
        24
        #endif
    }
}

struct AssetItemEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var categories: [AssetCategory]
    let snapshot: AssetSnapshot?
    @ObservedObject var marketStore: RemoteMarketStore
    let editingItem: AssetItem?
    let onboardingSessionID: UUID?
    let onSaved: ((AssetItem) -> Void)?

    @State private var name = ""
    @State private var selectedCategoryID: UUID?
    @State private var selectedMarketAssetSymbol: String?
    @State private var selectedQuantStrategyProxySymbol: String?
    @State private var valuationMethod: ValuationMethod = .directAmount
    @State private var selectedIconName = ""
    @State private var marketAssetSearchText = ""
    @State private var isSearchingMarketAssets = false
    @State private var marketAssetSearchMessage: String?
    @State private var recordSecurityPaging = RecordSecurityCatalogPagingState()
    @State private var loadingMoreSecuritySectionID: String?
    @State private var errorMessage: String?
    @State private var step: AddAssetItemStep = .asset
    @State private var selectedOnboardingQuickChoice: AssetRecordingQuickChoice?
    @State private var showsOnboardingFullCatalog = false
    @State private var nameWasAutofilled = false
    @State private var hasCustomizedIcon = false
    @State private var recordAmountText = ""
    @State private var recordQuantityText = ""
    @State private var recordUnitPriceText = ""
    @State private var showsDeleteConfirmation = false
    @State private var showsMarketChangeConfirmation = false
    @State private var showsAdvancedOptions = false

    init(
        snapshot: AssetSnapshot? = nil,
        marketStore: RemoteMarketStore,
        editingItem: AssetItem? = nil,
        onboardingSessionID: UUID? = nil,
        onSaved: ((AssetItem) -> Void)? = nil
    ) {
        self.snapshot = snapshot
        self.marketStore = marketStore
        self.editingItem = editingItem
        self.onboardingSessionID = onboardingSessionID
        self.onSaved = onSaved

        guard let editingItem else { return }
        let storedIconName = (editingItem.iconName ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        _name = State(initialValue: editingItem.name)
        _selectedCategoryID = State(initialValue: editingItem.category?.id)
        _selectedMarketAssetSymbol = State(initialValue: editingItem.marketAssetSymbol)
        _selectedQuantStrategyProxySymbol = State(initialValue: editingItem.quantStrategyProxySymbol)
        _valuationMethod = State(initialValue: editingItem.valuationMethod)
        _selectedIconName = State(initialValue: storedIconName)
        _step = State(initialValue: .details)
        _hasCustomizedIcon = State(initialValue: !storedIconName.isEmpty && !storedIconName.hasPrefix("market_asset|"))
    }

    private var isEditing: Bool { editingItem != nil }
    private var isOnboarding: Bool { onboardingSessionID != nil && !isEditing }

    private var sortedCategories: [AssetCategory] {
        categories.sorted {
            if $0.group.sortPriority == $1.group.sortPriority {
                return $0.createdAt < $1.createdAt
            }
            return $0.group.sortPriority < $1.group.sortPriority
        }
    }

    private var canSave: Bool {
        !resolvedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && selectedCategory != nil
    }

    private var recordDraft: AssetEditorRecordDraft? {
        guard !isEditing else { return nil }
        return AssetEditorRecordDraftBuilder.make(
            usesQuantityAndUnitPrice: valuationMethod == .quantityAndUnitPrice,
            amountText: recordAmountText,
            quantityText: recordQuantityText,
            unitPrice: selectedUnitPrice,
            forcePositiveAmount: selectedCategory?.group == .liability
        )
    }

    private var canSaveOnboardingRecord: Bool {
        AssetRecordingOnboardingGate.canSave(
            resolvedName: resolvedName,
            hasCategory: selectedCategory != nil,
            hasSnapshot: snapshot != nil,
            recordDraft: recordDraft
        )
    }

    private var selectedCategory: AssetCategory? {
        guard let selectedCategoryID else { return sortedCategories.first }
        return sortedCategories.first(where: { $0.id == selectedCategoryID })
    }

    private var onboardingReusableItem: AssetItem? {
        guard isOnboarding,
              let preferredName = selectedOnboardingQuickChoice?.preferredExistingItemName else {
            return nil
        }
        return sortedCategories
            .flatMap(\.items)
            .first(where: { item in
                AssetRecordingOnboardingGate.canReuseSeededItem(
                    candidateName: item.name,
                    preferredName: preferredName,
                    isInSelectedCategory: item.category?.id == selectedCategory?.id,
                    hasRecordedEntries: item.entries.contains { entry in
                        !AssetRecordingOnboardingGate.isBlankRecord(
                            amount: entry.amount,
                            quantity: entry.quantity,
                            unitPrice: entry.unitPrice,
                            note: entry.note
                        )
                    },
                    usesDirectAmount: item.valuationMethod == .directAmount,
                    hasMarketSymbol: item.marketAssetSymbol != nil
                )
            })
    }

    private var selectedMarketAsset: MarketAssetDescriptor? {
        selectedMarketAssetSymbol.flatMap(marketStore.assetDescriptor(for:))
    }

    private var quantStrategyProxyOptions: [BacktestAssetOption] {
        BacktestDefaults.strategyAssetOptions
    }

    private var resolvedQuantStrategyProxySymbol: String? {
        selectedCategory?.group == .financial ? selectedQuantStrategyProxySymbol : nil
    }

    private var quantStrategyHoldingDisplayName: String {
        guard let selectedQuantStrategyProxySymbol else {
            return AppLocalization.format("%@（本身）", resolvedName)
        }
        return quantStrategyProxyOptions.first(where: {
            BacktestAssetSymbol.normalized($0.symbol) == BacktestAssetSymbol.normalized(selectedQuantStrategyProxySymbol)
        })?.title ?? selectedQuantStrategyProxySymbol
    }

    private var resolvedName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return selectedMarketAssetSymbol
            .flatMap(marketStore.assetDescriptor(for:))?
            .displayTitle ?? ""
    }

    private var resolvedIconName: String {
        let trimmed = selectedIconName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return AssetItemService.suggestedIconName(
            for: resolvedName,
            marketAsset: selectedMarketAssetSymbol.flatMap(marketStore.assetDescriptor(for:))
        )
    }

    private var editableName: Binding<String> {
        Binding(
            get: { name },
            set: { newValue in
                name = newValue
                nameWasAutofilled = false
            }
        )
    }

    private var displayedIconSymbolName: String {
        if let definition = AssetIconRegistry.definition(for: selectedIconName) {
            return definition.symbolName
        }
        if let selectedMarketAsset,
           selectedIconName.isEmpty || selectedIconName.hasPrefix("market_asset|") {
            return selectedMarketAsset.assetIconName
        }
        return AssetIconRegistry.symbolName(for: resolvedIconName, categoryGroup: selectedCategory?.group)
    }

    private var displayedIconColor: Color {
        if let selectedMarketAsset,
           selectedIconName.isEmpty || selectedIconName.hasPrefix("market_asset|") {
            return selectedMarketAsset.color
        }
        return AssetTheme.goldSoft
    }

    private var usesAutomaticMarketLogo: Bool {
        selectedMarketAsset != nil
            && (selectedIconName.isEmpty || selectedIconName.hasPrefix("market_asset|"))
    }

    private var selectedUnitTitle: String? {
        guard let selectedMarketAsset else { return nil }
        let unit = selectedMarketAsset.recordUnitTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !unit.isEmpty { return unit }
        let currency = selectedMarketAsset.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return currency.isEmpty ? nil : currency
    }

    private var selectedUnitPrice: Double? {
        if let selectedMarketAssetSymbol {
            return marketStore.recordUnitPriceInCNY(for: selectedMarketAssetSymbol)
        }
        return normalizedNumber(from: recordUnitPriceText)
    }

    private var currentMarketValue: Double? {
        guard let quantity = normalizedNumber(from: recordQuantityText),
              let selectedUnitPrice,
              quantity.isFinite,
              selectedUnitPrice.isFinite else {
            return nil
        }
        return quantity * selectedUnitPrice
    }

    private var primaryActionEnabled: Bool {
        switch step {
        case .asset:
            if isOnboarding && !showsOnboardingFullCatalog {
                return selectedOnboardingQuickChoice != nil
            }
            return true
        case .details:
            return isOnboarding ? canSaveOnboardingRecord : canSave
        }
    }

    private var editorTitle: String {
        AppLocalization.string(isEditing ? "编辑资产类型" : (isOnboarding ? "添加第一项资产" : "添加资产类型"))
    }

    private var editorContentSpacing: CGFloat {
        #if targetEnvironment(macCatalyst)
        12
        #else
        18
        #endif
    }

    private var editorKeyboardSpacer: CGFloat {
        #if targetEnvironment(macCatalyst)
        16
        #else
        TabScrollLayout.formKeyboardDismissSpacer
        #endif
    }

    private var editorBottomPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        12
        #else
        TabScrollLayout.sheetBottomPadding
        #endif
    }

    #if targetEnvironment(macCatalyst)
    private var macEditorHeight: CGFloat {
        isOnboarding && step == .asset && !showsOnboardingFullCatalog ? 430 : 540
    }
    #endif

    var body: some View {
        NavigationStack {
            ZStack {
                AssetTheme.pageGradient.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: editorContentSpacing) {
                        AddAssetStepIndicator(step: step) {
                            guard step != .asset else { return }
                            dismissActiveKeyboard()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                step = .asset
                            }
                        }

                        if step == .asset {
                            assetSelectionStep
                                .transition(.opacity.combined(with: .move(edge: .leading)))
                        } else {
                            assetDetailsStep
                                .transition(.opacity.combined(with: .move(edge: .trailing)))
                        }

                        if let errorMessage {
                            Text(errorMessage)
                                .font(AppTypography.meta)
                                .foregroundStyle(AssetTheme.negative)
                                .padding(.horizontal, 4)
                        }

                        Color.clear
                            .frame(height: editorKeyboardSpacer)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                dismissActiveKeyboard()
                            }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, editorHorizontalPadding)
                    .padding(.top, 0)
                    .padding(.bottom, editorBottomPadding)
                    .id(step)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        dismissActiveKeyboard()
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            #if targetEnvironment(macCatalyst)
            .navigationTitle("")
            #else
            .navigationTitle(editorTitle)
            #endif
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                #if targetEnvironment(macCatalyst)
                ToolbarItem(placement: .principal) {
                    Text(editorTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AssetTheme.textPrimary)
                }
                #endif
                ToolbarItem(placement: .topBarLeading) {
                    Button(AppLocalization.string("取消")) {
                        dismiss()
                    }
                    #if targetEnvironment(macCatalyst)
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    #endif
                    .foregroundStyle(AssetTheme.textSecondary)
                }

                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(AppLocalization.string("完成")) {
                        dismissActiveKeyboard()
                    }
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AssetTheme.gold)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                primaryActionBar
            }
            .task {
                if selectedCategoryID == nil {
                    selectedCategoryID = sortedCategories.first?.id
                }
                await marketStore.refreshAssetCatalogIfNeeded()
                await marketStore.loadRecordETFAssetCatalogIfNeeded()
                await marketStore.loadRecordAShareAssetCatalogIfNeeded()
                await searchETFs(keyword: nil)
            }
            .task(id: marketAssetSearchText) {
                let keyword = marketAssetSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !keyword.isEmpty else {
                    marketAssetSearchMessage = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(280))
                guard !Task.isCancelled else { return }
                await searchETFs(keyword: keyword)
            }
            .task(id: "\(selectedMarketAssetSymbol ?? "")|\(valuationMethod.rawValue)") {
                guard valuationMethod == .quantityAndUnitPrice,
                      let selectedMarketAssetSymbol else { return }
                await refreshSelectedMarketAsset(selectedMarketAssetSymbol)
            }
            .alert(
                AppLocalization.string("确认删除资产？"),
                isPresented: $showsDeleteConfirmation
            ) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("删除"), role: .destructive) {
                    deleteEditingItem()
                }
            } message: {
                Text(AppLocalization.format(
                    "将删除“%@”及其所有历史记录，此操作无法撤销。",
                    editingItem?.name ?? resolvedName
                ))
            }
            .alert(
                AppLocalization.string("更换市场标的？"),
                isPresented: $showsMarketChangeConfirmation
            ) {
                Button(AppLocalization.string("取消"), role: .cancel) {}
                Button(AppLocalization.string("继续保存")) {
                    save()
                }
            } message: {
                Text(AppLocalization.string("已有历史记录会保留原金额，但今后将按新的市场标的更新。"))
            }
        }
        #if targetEnvironment(macCatalyst)
        .frame(width: 460, height: macEditorHeight)
        .presentationSizing(.fitted)
        .controlSize(.small)
        #endif
    }

    private var editorHorizontalPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        18
        #else
        20
        #endif
    }

    @ViewBuilder
    private var assetSelectionStep: some View {
        if isOnboarding && !showsOnboardingFullCatalog {
            AssetRecordingQuickStartView(
                selectedChoice: selectedOnboardingQuickChoice,
                onSelect: { choice in
                    selectedOnboardingQuickChoice = choice
                    selectedMarketAssetSymbol = nil
                    valuationMethod = .directAmount
                    name = AppLocalization.string(choice.defaultNameLocalizationKey)
                    nameWasAutofilled = true
                    hasCustomizedIcon = false
                    selectedIconName = AssetItemService.suggestedIconName(
                        for: choice.defaultNameLocalizationKey,
                        autoPricedAssetKind: nil
                    )
                    selectedCategoryID = sortedCategories.first(where: {
                        $0.group.rawValue == choice.categoryGroupRawValue
                    })?.id
                    if recordAmountText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        recordAmountText = "0"
                    }
                },
                onSearchOtherAssets: {
                    selectedOnboardingQuickChoice = nil
                    if nameWasAutofilled {
                        name = ""
                        nameWasAutofilled = false
                    }
                    selectedIconName = ""
                    selectedMarketAssetSymbol = nil
                    valuationMethod = .directAmount
                    recordAmountText = ""
                    showsOnboardingFullCatalog = true
                }
            )
        } else {
            MarketAssetCatalogSelector(
                assets: marketStore.recordSelectableAssetCatalog,
                selectedSymbol: $selectedMarketAssetSymbol,
                searchText: $marketAssetSearchText,
                isLocked: false,
                isSearching: isSearchingMarketAssets,
                searchMessage: marketAssetSearchMessage,
                presentationStyle: .flat,
                canLoadMore: { recordSecurityPaging.canLoadMore($0) },
                isLoadingMore: { loadingMoreSecuritySectionID == $0 },
                onLoadMore: { sectionID in
                    Task { await loadMoreRecordSecurities(sectionID: sectionID) }
                },
                onSelect: handleMarketAssetSelection
            )
        }
    }

    private var assetDetailsStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            selectedAssetSummary

            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(AppLocalization.string("名称"))
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AssetTheme.textSecondary)

                    TextField(AppLocalization.string("自定义名称"), text: editableName)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AssetTheme.textPrimary)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 14)

                Divider().overlay(AssetTheme.border.opacity(0.32))

                Menu {
                    ForEach(sortedCategories) { category in
                        Button {
                            selectedCategoryID = category.id
                        } label: {
                            if selectedCategoryID == category.id || (selectedCategoryID == nil && category.id == sortedCategories.first?.id) {
                                Label(AppLocalization.string(category.name), systemImage: "checkmark")
                            } else {
                                Text(AppLocalization.string(category.name))
                            }
                        }
                    }
                } label: {
                    detailValueRow(
                        title: AppLocalization.string("归类"),
                        value: selectedCategory.map { AppLocalization.string($0.name) } ?? "—",
                        systemImage: "chevron.up.chevron.down"
                    )
                }

                if let selectedUnitTitle {
                    Divider().overlay(AssetTheme.border.opacity(0.32))
                    detailValueRow(
                        title: AppLocalization.string("单位"),
                        value: selectedUnitTitle,
                        systemImage: nil
                    )
                }

                if !isEditing, valuationMethod == .directAmount {
                    Divider().overlay(AssetTheme.border.opacity(0.32))

                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(AppLocalization.string(selectedCategory?.group == .liability ? "负债数额" : "资产数额"))
                            .font(AppTypography.rowTitle)
                            .foregroundStyle(AssetTheme.textSecondary)

                        Spacer(minLength: 10)

                        TextField(AppLocalization.string("输入金额"), text: $recordAmountText)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.plain)
                            .font(AppTypography.rowTitle)
                            .monospacedDigit()
                            .foregroundStyle(AssetTheme.textPrimary)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 160)
                    }
                    .padding(.vertical, 14)

                    if isOnboarding {
                        Text(AppLocalization.string("暂不确定可填 0，之后随时修改"))
                            .font(AppTypography.caption)
                            .foregroundStyle(AssetTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.bottom, 12)
                    }
                } else if !isEditing {
                    Divider().overlay(AssetTheme.border.opacity(0.32))

                    if selectedMarketAsset != nil {
                        detailValueRow(
                            title: AppLocalization.string("当前市场价"),
                            value: selectedUnitPrice?.currencyString() ?? "—",
                            systemImage: nil
                        )

                        Divider().overlay(AssetTheme.border.opacity(0.32))
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 16) {
                        Text(
                            selectedUnitTitle.map { AppLocalization.format("数量（%@）", $0) }
                                ?? AppLocalization.string("数量")
                        )
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AssetTheme.textSecondary)

                        Spacer(minLength: 10)

                        TextField("0", text: $recordQuantityText)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.plain)
                            .font(AppTypography.rowTitle)
                            .monospacedDigit()
                            .foregroundStyle(AssetTheme.textPrimary)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 160)
                    }
                    .padding(.vertical, 14)

                    if isOnboarding {
                        Text(AppLocalization.string("暂不确定可填 0，之后随时修改"))
                            .font(AppTypography.caption)
                            .foregroundStyle(AssetTheme.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.bottom, 12)
                    }

                    if selectedMarketAsset == nil {
                        Divider().overlay(AssetTheme.border.opacity(0.32))

                        HStack(alignment: .firstTextBaseline, spacing: 16) {
                            Text(AppLocalization.string("单价"))
                                .font(AppTypography.rowTitle)
                                .foregroundStyle(AssetTheme.textSecondary)

                            Spacer(minLength: 10)

                            TextField(AppLocalization.string("输入单价"), text: $recordUnitPriceText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.plain)
                                .font(AppTypography.rowTitle)
                                .monospacedDigit()
                                .foregroundStyle(AssetTheme.textPrimary)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 160)
                        }
                        .padding(.vertical, 14)
                    }

                    if let currentMarketValue {
                        Divider().overlay(AssetTheme.border.opacity(0.32))
                        detailValueRow(
                            title: AppLocalization.string("当前市值"),
                            value: currentMarketValue.currencyString(),
                            systemImage: nil
                        )
                    }
                }

                if !isOnboarding {
                    Divider().overlay(AssetTheme.border.opacity(0.32))
                    iconMenu
                }
            }

            if selectedMarketAsset == nil && !isOnboarding {
                VStack(alignment: .leading, spacing: 9) {
                    Text(AppLocalization.string("记录方式"))
                        .font(AppTypography.captionStrong)
                        .foregroundStyle(AssetTheme.textSecondary)

                    Picker(AppLocalization.string("记录方式"), selection: $valuationMethod) {
                        ForEach(ValuationMethod.allCases) { method in
                            Text(method.displayName).tag(method)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            if !isOnboarding, selectedCategory?.group == .financial {
                advancedOptionsSection
            }

            if isEditing {
                Button(role: .destructive) {
                    dismissActiveKeyboard()
                    showsDeleteConfirmation = true
                } label: {
                    Label(AppLocalization.string("删除资产"), systemImage: "trash")
                        .font(AppTypography.rowTitle)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.plain)
                .foregroundStyle(AssetTheme.negative)
            }
        }
    }

    private var selectedAssetSummary: some View {
        HStack(spacing: 13) {
            if let selectedMarketAsset, usesAutomaticMarketLogo {
                MarketAssetLogoView(asset: selectedMarketAsset, size: 42)
            } else {
                Image(systemName: displayedIconSymbolName)
                    .font(.system(size: 21, weight: .semibold))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(displayedIconColor)
                    .frame(width: 42, height: 42)
                    .background(displayedIconColor.opacity(0.12), in: Circle())
            }

            Text(selectedAssetSummaryTitle)
                .font(AppTypography.blockTitleBold)
                .foregroundStyle(AssetTheme.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                dismissActiveKeyboard()
                withAnimation(.easeInOut(duration: 0.2)) {
                    step = .asset
                }
            } label: {
                HStack(spacing: 4) {
                    Text(AppLocalization.string("更换"))
                    Image(systemName: "chevron.right")
                        .font(AppTypography.chartCaption)
                }
                .font(AppTypography.captionStrong)
                .foregroundStyle(AssetTheme.goldSoft)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
        .padding(.bottom, 14)
        .overlay(alignment: .bottom) {
            Divider().overlay(AssetTheme.border.opacity(0.32))
        }
    }

    private var selectedAssetSummaryTitle: String {
        if let selectedOnboardingQuickChoice {
            return AppLocalization.string(selectedOnboardingQuickChoice.titleLocalizationKey)
        }
        return selectedMarketAsset?.displayTitle ?? AppLocalization.string("不关联市场标的")
    }

    private var iconMenu: some View {
        Menu {
            Button {
                hasCustomizedIcon = false
                selectedIconName = selectedMarketAsset?.suggestedIconKey ?? ""
            } label: {
                Label(AppLocalization.string("自动"), systemImage: selectedMarketAsset?.assetIconName ?? "wand.and.stars")
            }

            Divider()

            ForEach(assetIconOptions) { option in
                Button {
                    hasCustomizedIcon = true
                    selectedIconName = option.key
                } label: {
                    Label(AppLocalization.string(option.label), systemImage: option.symbolName)
                }
            }
        } label: {
            HStack(spacing: 16) {
                Text(AppLocalization.string("图标"))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AssetTheme.textSecondary)

                Spacer(minLength: 10)

                if let selectedMarketAsset, usesAutomaticMarketLogo {
                    MarketAssetLogoView(asset: selectedMarketAsset, size: 24)
                } else {
                    Image(systemName: displayedIconSymbolName)
                        .font(AppTypography.rowTitle)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(displayedIconColor)
                        .frame(width: 24, height: 24)
                }

                Image(systemName: "chevron.up.chevron.down")
                    .font(AppTypography.chartCaption)
                    .foregroundStyle(AssetTheme.textSecondary)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
    }

    private var advancedOptionsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                dismissActiveKeyboard()
                withAnimation(.easeInOut(duration: 0.18)) {
                    showsAdvancedOptions.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Text(AppLocalization.string("高级选项"))
                        .font(AppTypography.rowTitle)
                        .foregroundStyle(AssetTheme.textPrimary)

                    Spacer(minLength: 10)

                    Image(systemName: "chevron.down")
                        .font(AppTypography.chartCaption)
                        .foregroundStyle(AssetTheme.textSecondary)
                        .rotationEffect(.degrees(showsAdvancedOptions ? 180 : 0))
                }
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showsAdvancedOptions {
                Divider().overlay(AssetTheme.border.opacity(0.32))

                Menu {
                    Button {
                        selectedQuantStrategyProxySymbol = nil
                    } label: {
                        if selectedQuantStrategyProxySymbol == nil {
                            Label(AppLocalization.format("%@（本身）", resolvedName), systemImage: "checkmark")
                        } else {
                            Text(AppLocalization.format("%@（本身）", resolvedName))
                        }
                    }

                    Divider()

                    ForEach(quantStrategyProxyOptions) { option in
                        Button {
                            selectedQuantStrategyProxySymbol = option.symbol
                        } label: {
                            if selectedQuantStrategyProxySymbol.map(BacktestAssetSymbol.normalized)
                                == BacktestAssetSymbol.normalized(option.symbol) {
                                Label(option.title, systemImage: "checkmark")
                            } else {
                                Text(option.title)
                            }
                        }
                    }
                } label: {
                    detailValueRow(
                        title: AppLocalization.string("量化策略持仓视作"),
                        value: quantStrategyHoldingDisplayName,
                        systemImage: "chevron.up.chevron.down"
                    )
                }

                Text(AppLocalization.string("仅影响每日量化持仓分析，不改变资产记录。"))
                    .font(AppTypography.caption)
                    .foregroundStyle(AssetTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 12)
            }
        }
    }

    private func detailValueRow(title: String, value: String, systemImage: String?) -> some View {
        HStack(spacing: 16) {
            Text(title)
                .font(AppTypography.rowTitle)
                .foregroundStyle(AssetTheme.textSecondary)

            Spacer(minLength: 10)

            Text(value)
                .font(AppTypography.rowTitle)
                .foregroundStyle(AssetTheme.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)

            if let systemImage {
                Image(systemName: systemImage)
                    .font(AppTypography.chartCaption)
                    .foregroundStyle(AssetTheme.textSecondary)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private var primaryActionBar: some View {
        VStack(spacing: 0) {
            Divider().overlay(AssetTheme.border.opacity(0.32))

            Button {
                dismissActiveKeyboard()
                if step == .asset {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        step = .details
                    }
                } else {
                    attemptSave()
                }
            } label: {
                Text(AppLocalization.string(
                    step == .asset ? "下一步" : (isOnboarding ? "保存第一项资产" : "保存")
                ))
                    #if targetEnvironment(macCatalyst)
                    .font(.system(size: 13, weight: .medium))
                    #else
                    .font(AppTypography.rowTitle)
                    #endif
                    .frame(maxWidth: .infinity)
                    .frame(height: primaryButtonHeight)
                    .foregroundStyle(primaryActionEnabled ? Color.black.opacity(0.82) : AssetTheme.textSecondary)
                    .background(
                        primaryActionEnabled ? AssetTheme.gold : AssetTheme.overlayStrong,
                        in: RoundedRectangle(cornerRadius: primaryButtonRadius, style: .continuous)
                    )
            }
            .buttonStyle(.plain)
            .disabled(!primaryActionEnabled)
            .padding(.horizontal, editorHorizontalPadding)
            .padding(.vertical, primaryBarPadding)
        }
        .background(AssetTheme.background.opacity(0.96))
    }

    private var primaryButtonHeight: CGFloat {
        #if targetEnvironment(macCatalyst)
        36
        #else
        48
        #endif
    }

    private var primaryButtonRadius: CGFloat {
        #if targetEnvironment(macCatalyst)
        8
        #else
        14
        #endif
    }

    private var primaryBarPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        8
        #else
        12
        #endif
    }

    private func handleMarketAssetSelection(_ asset: MarketAssetDescriptor?) {
        if let asset {
            if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nameWasAutofilled {
                name = asset.displayTitle
                nameWasAutofilled = true
            }
            if !hasCustomizedIcon {
                selectedIconName = asset.suggestedIconKey
            }
            valuationMethod = .quantityAndUnitPrice
        } else {
            if nameWasAutofilled {
                name = ""
                nameWasAutofilled = false
            }
            if !hasCustomizedIcon {
                selectedIconName = ""
            }
            valuationMethod = .directAmount
        }
    }

    @MainActor
    private func attemptSave() {
        guard let editingItem else {
            save()
            return
        }
        let oldSymbol = editingItem.marketAssetSymbol.map(BacktestAssetSymbol.normalized)
        let newSymbol = selectedMarketAssetSymbol.map(BacktestAssetSymbol.normalized)
        if !editingItem.entries.isEmpty, oldSymbol != newSymbol {
            showsMarketChangeConfirmation = true
        } else {
            save()
        }
    }

    @MainActor
    private func save() {
        guard let selectedCategory else { return }
        guard !isOnboarding || canSaveOnboardingRecord else { return }

        do {
            let item = try AssetRecordingOnboardingTransaction.perform(
                mutation: {
                    let item: AssetItem
                    if let editingItem {
                        try AssetItemService.updateItem(
                            editingItem,
                            name: resolvedName,
                            iconName: resolvedIconName,
                            valuationMethod: valuationMethod,
                            marketAssetSymbol: .some(selectedMarketAssetSymbol),
                            quantStrategyProxySymbol: .some(resolvedQuantStrategyProxySymbol),
                            category: selectedCategory,
                            saveChanges: !isOnboarding,
                            in: modelContext
                        )
                        item = editingItem
                    } else if let onboardingReusableItem {
                        if !nameWasAutofilled {
                            try AssetItemService.updateItem(
                                onboardingReusableItem,
                                name: resolvedName,
                                iconName: resolvedIconName,
                                valuationMethod: valuationMethod,
                                marketAssetSymbol: .some(selectedMarketAssetSymbol),
                                quantStrategyProxySymbol: .some(resolvedQuantStrategyProxySymbol),
                                category: selectedCategory,
                                saveChanges: false,
                                in: modelContext
                            )
                        }
                        item = onboardingReusableItem
                    } else {
                        item = try AssetItemService.createItem(
                            name: resolvedName,
                            category: selectedCategory,
                            valuationMethod: valuationMethod,
                            marketAssetSymbol: selectedMarketAssetSymbol,
                            quantStrategyProxySymbol: resolvedQuantStrategyProxySymbol,
                            iconName: resolvedIconName,
                            saveChanges: !isOnboarding,
                            in: modelContext
                        )
                    }
                    if !isEditing,
                       let snapshot,
                       let recordDraft {
                        switch recordDraft {
                        case let .directAmount(amount):
                            try SnapshotService.upsertEntry(
                                snapshot: snapshot,
                                item: item,
                                amount: amount,
                                saveChanges: !isOnboarding,
                                in: modelContext
                            )
                        case let .quantityAndUnitPrice(quantity, unitPrice):
                            try SnapshotService.upsertEntry(
                                snapshot: snapshot,
                                item: item,
                                quantity: quantity,
                                unitPrice: unitPrice,
                                saveChanges: !isOnboarding,
                                in: modelContext
                            )
                        }
                    }
                    return item
                },
                save: {
                    if isOnboarding {
                        try modelContext.save()
                    }
                },
                rollback: {
                    if isOnboarding {
                        modelContext.rollback()
                    }
                }
            )
            onSaved?(item)
            dismiss()
        } catch {
            errorMessage = AppLocalization.string("保存失败，请稍后再试")
            print("[AssetTimeMachine] save item failed: \(error)")
        }
    }

    @MainActor
    private func deleteEditingItem() {
        guard let editingItem else { return }
        do {
            try AssetItemService.deleteItem(editingItem, in: modelContext)
            dismiss()
        } catch {
            modelContext.rollback()
            errorMessage = AppLocalization.string("删除失败")
            print("[AssetTimeMachine] delete item failed: \(error)")
        }
    }

    private func normalizedNumber(from text: String) -> Double? {
        let raw = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, let value = Double(raw), value.isFinite else { return nil }
        return value
    }

    @MainActor
    private func searchETFs(keyword: String?) async {
        isSearchingMarketAssets = true
        marketAssetSearchMessage = nil
        defer { isSearchingMarketAssets = false }
        do {
            let hasMore = try await marketStore.refreshRecordSecurityCatalog(
                keyword: keyword,
                pageSize: keyword?.isEmpty == false ? 100 : 60
            )
            guard !Task.isCancelled else { return }
            if keyword?.isEmpty != false {
                recordSecurityPaging.reset(hasMore: hasMore)
            }
        } catch {
            guard !Task.isCancelled else { return }
            let hasCachedSecurities = !marketStore.recordETFAssetCatalog.isEmpty
                || !marketStore.recordAShareAssetCatalog.isEmpty
            if keyword?.isEmpty == false || !hasCachedSecurities {
                marketAssetSearchMessage = AppLocalization.string("股票或 ETF 行情暂时不可用")
            }
        }
    }

    @MainActor
    private func loadMoreRecordSecurities(sectionID: String) async {
        guard loadingMoreSecuritySectionID == nil,
              recordSecurityPaging.canLoadMore(sectionID) else { return }
        loadingMoreSecuritySectionID = sectionID
        defer { loadingMoreSecuritySectionID = nil }

        do {
            let page = recordSecurityPaging.nextPage(sectionID)
            let hasMore = try await marketStore.loadRecordSecurityCatalogPage(
                sectionID: sectionID,
                page: page,
                pageSize: 60
            )
            guard !Task.isCancelled else { return }
            recordSecurityPaging.completePage(sectionID: sectionID, hasMore: hasMore)
        } catch {
            guard !Task.isCancelled else { return }
            marketAssetSearchMessage = AppLocalization.string("股票或 ETF 行情暂时不可用")
        }
    }

    @MainActor
    private func refreshSelectedMarketAsset(_ symbol: String) async {
        if symbol.hasPrefix(MarketAssetDescriptor.recordETFPrefix)
            || symbol.hasPrefix(MarketAssetDescriptor.recordASharePrefix) {
            do {
                try await marketStore.refreshRecordSecurityHistory(symbol: symbol)
                guard !Task.isCancelled else { return }
            } catch {
                errorMessage = AppLocalization.string("股票或 ETF 行情暂时不可用")
            }
            return
        }
        async let liveRefresh: Bool = marketStore.refreshLiveData()
        async let historyRefresh: Bool = marketStore.refreshHistory(for: Set([symbol]))
        _ = await (liveRefresh, historyRefresh)
    }
}

