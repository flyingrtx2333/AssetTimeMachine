import AssetTimeMachineBacktestCore
import SwiftUI
import SwiftData
import Charts
import UIKit
import Combine

import UniformTypeIdentifiers

struct SnapshotListLayout {
    let nonLiabilityCategoryItems: [SnapshotCategoryItems]
    let liabilityCategoryItems: [SnapshotCategoryItems]
    let displayEntriesByItemID: [UUID: AssetEntry]
    let displayedTotalAssets: Double
    let displayedTotalLiabilities: Double
    let displayedNetAssets: Double
}

enum SnapshotRecordLayoutBuilder {
    private static var liabilitySectionTitleMap: [String: String] { [
        AppLocalization.string("长期负债"): AppLocalization.string("长期负债"),
        AppLocalization.string("短期负债"): AppLocalization.string("短期负债")
    ] }

    static func categoryItemGroups(
        from categories: [AssetCategory],
        includingSnapshotItems snapshotItems: [AssetItem] = []
    ) -> (nonLiability: [SnapshotCategoryItems], liability: [SnapshotCategoryItems]) {
        let snapshotItemIDs = Set(snapshotItems.map(\.id))
        let categoryItems = categories.compactMap { category -> SnapshotCategoryItems? in
            let items = sortedRecordItems(in: category, includingSnapshotItemIDs: snapshotItemIDs)
            guard !items.isEmpty else { return nil }
            return SnapshotCategoryItems(category: category, items: items)
        }

        let nonLiability = categoryItems
            .filter { $0.category.group != .liability }
            .sorted {
                if $0.category.group.sortPriority == $1.category.group.sortPriority {
                    return $0.category.createdAt < $1.category.createdAt
                }
                return $0.category.group.sortPriority < $1.category.group.sortPriority
            }

        let liability = categoryItems
            .filter { $0.category.group == .liability }
            .sorted {
                let lhsPriority = $0.category.liabilitySortPriority(titleMap: liabilitySectionTitleMap)
                let rhsPriority = $1.category.liabilitySortPriority(titleMap: liabilitySectionTitleMap)
                if lhsPriority == rhsPriority {
                    return $0.category.createdAt < $1.category.createdAt
                }
                return lhsPriority < rhsPriority
            }

        return (nonLiability, liability)
    }

    private static func sortedRecordItems(
        in category: AssetCategory,
        includingSnapshotItemIDs snapshotItemIDs: Set<UUID>
    ) -> [AssetItem] {
        category.items
            .filter { item in item.isActive || snapshotItemIDs.contains(item.id) }
            .sorted { lhs, rhs in
                if lhs.sortOrder == rhs.sortOrder {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.sortOrder < rhs.sortOrder
            }
    }

    static func make(
        snapshot: AssetSnapshot,
        categories: [AssetCategory],
        includeInactiveSnapshotItems: Bool = false
    ) -> SnapshotListLayout {
        let snapshotEntriesByItemID: [UUID: AssetEntry] = snapshot.entries.reduce(into: [:]) { result, entry in
            guard let itemID = entry.item?.id else { return }
            if let existing = result[itemID], existing.updatedAt > entry.updatedAt {
                return
            }
            result[itemID] = entry
        }
        let snapshotItems = includeInactiveSnapshotItems
            ? snapshot.entries.compactMap(\.item)
            : []
        let categoryGroups = categoryItemGroups(from: categories, includingSnapshotItems: snapshotItems)
        let nonLiabilityCategoryItems = categoryGroups.nonLiability
        let liabilityCategoryItems = categoryGroups.liability
        let nonLiabilityItemGroups = nonLiabilityCategoryItems.map(\.items)
        let liabilityItemGroups = liabilityCategoryItems.map(\.items)
        let displayEntriesByItemID = snapshotEntriesByItemID
        let displayedTotalAssets = displayedTotalAmount(
            for: nonLiabilityItemGroups,
            entriesByItemID: displayEntriesByItemID
        )
        let displayedTotalLiabilities = displayedTotalAmount(
            for: liabilityItemGroups,
            entriesByItemID: displayEntriesByItemID
        )

        return SnapshotListLayout(
            nonLiabilityCategoryItems: nonLiabilityCategoryItems,
            liabilityCategoryItems: liabilityCategoryItems,
            displayEntriesByItemID: displayEntriesByItemID,
            displayedTotalAssets: displayedTotalAssets,
            displayedTotalLiabilities: displayedTotalLiabilities,
            displayedNetAssets: displayedTotalAssets - displayedTotalLiabilities
        )
    }

    private static func displayedTotalAmount(for itemGroups: [[AssetItem]], entriesByItemID: [UUID: AssetEntry]) -> Double {
        itemGroups
            .flatMap { $0 }
            .reduce(0) { partialResult, item in
                partialResult + (entriesByItemID[item.id]?.resolvedAmount ?? 0)
            }
    }

}

struct SnapshotListView: View {
    @Environment(\.modelContext) private var modelContext
    let marketStore: RemoteMarketStore
    let isActive: Bool
    let onboardingSessionID: UUID?
    let onOnboardingCompleted: () -> Void
    let onSkipOnboarding: () -> Void

    init(
        marketStore: RemoteMarketStore,
        isActive: Bool,
        onboardingSessionID: UUID?,
        onOnboardingCompleted: @escaping () -> Void,
        onSkipOnboarding: @escaping () -> Void
    ) {
        self.marketStore = marketStore
        self.isActive = isActive
        self.onboardingSessionID = onboardingSessionID
        self.onOnboardingCompleted = onOnboardingCompleted
        self.onSkipOnboarding = onSkipOnboarding

        var snapshotDescriptor = FetchDescriptor<AssetSnapshot>(
            sortBy: [SortDescriptor(\AssetSnapshot.date, order: .reverse)]
        )
        snapshotDescriptor.fetchLimit = 8
        _snapshots = Query(snapshotDescriptor)
    }

    @Query(sort: \AssetSnapshot.date, order: .reverse) private var snapshots: [AssetSnapshot]
    @Query private var categories: [AssetCategory]

    @State private var currentSnapshotID: UUID?
    @State private var lastPreparedDay: Date?
    private var didPrepare: Bool { lastPreparedDay != nil }
    @State private var isPreparingInitialSnapshot = false
    @State private var showsSnapshotArchive = false
    @State private var showsAddAssetItemSheet = false
    @State private var editingAssetItem: AssetItem?
    @State private var pendingDeletionAssetItem: AssetItem?
    @State private var assetEditorDraftID: UUID?
    @State private var editingRecordItem: AssetItem?
    @State private var recordEditorDraftID: UUID?
    @State private var pendingAutoRateSyncTask: Task<Void, Never>?
    @State private var cachedListLayout: SnapshotListLayout?
    @State private var cachedItemsByID: [UUID: AssetItem] = [:]
    @State private var itemsByIDCacheToken: String = ""
    @State private var assetDeletionErrorMessage: String?
    @State private var marketLogoRevision = 0
    @State private var lastPresentedOnboardingSessionID: UUID?
    @State private var onboardingSavedItemID: UUID?
    @AppStorage("app.records.showsZeroBalanceAssets") private var showsZeroBalanceAssets = true

    private var currentSnapshot: AssetSnapshot? {
        if let currentSnapshotID,
           let snapshot = snapshots.first(where: { $0.id == currentSnapshotID }) {
            return snapshot
        }
        return snapshots.first(where: { Calendar.current.isDateInToday($0.date) }) ?? snapshots.first
    }

    #if DEBUG
    private var debugAutoPricedItem: AssetItem? {
        let groups = SnapshotRecordLayoutBuilder.categoryItemGroups(from: categories)
        return groups.nonLiability
            .flatMap(\.items)
            .first(where: { $0.marketAssetSymbol != nil })
        ?? groups.liability
            .flatMap(\.items)
            .first(where: { $0.marketAssetSymbol != nil })
    }

    private var forcedDebugRecordEditorItem: AssetItem? {
        guard ProcessInfo.processInfo.arguments.contains("-showDebugQuickEditPreview") else { return nil }
        return debugAutoPricedItem
    }
    #endif

    private var listLayoutCacheToken: String {
        let snapshotID = currentSnapshotID?.uuidString ?? "none"
        let snapshotUpdate = currentSnapshot?.updatedAt.timeIntervalSince1970 ?? 0
        return [
            snapshotID,
            String(snapshotUpdate.bitPattern),
            String(categories.count),
            String(cachedItemsByID.count),
            String(snapshots.count)
        ].joined(separator: ":")
    }

    private var marketRefreshToken: Int {
        marketStore.liveMarketCacheToken()
    }

    private var canAutoSyncMarketRates: Bool {
        isActive && editingRecordItem == nil && editingAssetItem == nil
    }

    @ViewBuilder
    var body: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-previewAddAssetEditor") {
            AssetItemEditorSheet(marketStore: marketStore)
        } else if ProcessInfo.processInfo.arguments.contains("-openSnapshotArchive") {
            SnapshotArchiveView()
        } else {
            snapshotListBody
        }
        #else
        snapshotListBody
        #endif
    }

    private var snapshotListBody: some View {
        let currentSnapshotValue = currentSnapshot
        let layout = cachedListLayout

        return NavigationStack {
            ZStack {
                AssetTheme.pageGradient.ignoresSafeArea()

                List {
                    if let onboardingSavedItemID {
                        AssetRecordingOnboardingSuccessBanner {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                self.onboardingSavedItemID = nil
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        .accessibilityIdentifier("asset-recording-onboarding-success-\(onboardingSavedItemID.uuidString)")
                    } else if let onboardingSessionID,
                              lastPresentedOnboardingSessionID == onboardingSessionID,
                              !showsAddAssetItemSheet {
                        AssetRecordingOnboardingResumeBanner(
                            onContinue: presentAddAssetItemEditor,
                            onSkip: onSkipOnboarding
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 10, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    if let currentSnapshot = currentSnapshotValue, let layout {
                        RecordPageHero(
                            snapshot: currentSnapshot,
                            totalAssets: layout.displayedTotalAssets,
                            netAssets: layout.displayedNetAssets,
                            totalLiabilities: layout.displayedTotalLiabilities,
                            showsZeroBalanceAssets: showsZeroBalanceAssets,
                            onToggleZeroBalanceAssets: {
                                dismissKeyboard()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showsZeroBalanceAssets.toggle()
                                }
                            },
                            onOpenHistory: {
                                dismissKeyboard()
                                showsSnapshotArchive = true
                            },
                            onAddAsset: {
                                dismissKeyboard()
                                presentAddAssetItemEditor()
                            }
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 14, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)

                        RecordSnapshotSections(
                            layout: layout,
                            highlightedItemID: onboardingSavedItemID,
                            onEdit: { item in
                                dismissKeyboard()
                                presentAssetItemEditor(item)
                            },
                            onEditValue: { item in
                                presentRecordEditor(for: item)
                            },
                            onDelete: requestAssetItemDeletion,
                            showsZeroBalanceAssets: showsZeroBalanceAssets,
                            marketLogoRevision: marketLogoRevision
                        )
                    } else if isPreparingInitialSnapshot || !didPrepare || currentSnapshotValue != nil {
                        LoadingStateCard(title: AppLocalization.string("记录加载中"))
                            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    } else {
                        EmptyStateCard(
                            title: AppLocalization.string("暂无记录"),
                            systemImage: "calendar.badge.plus"
                        )
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                    }

                    Color.clear
                        .frame(height: TabScrollLayout.keyboardDismissSpacer)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissKeyboard()
                        }
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.never)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showsSnapshotArchive) {
                SnapshotArchiveView()
            }
        }
        .toolbar(editingRecordItem == nil ? .visible : .hidden, for: .tabBar)
        .sheet(isPresented: $showsAddAssetItemSheet, onDismiss: handleAddAssetEditorDismissed) {
            AssetItemEditorSheet(
                snapshot: currentSnapshot,
                marketStore: marketStore,
                onboardingSessionID: onboardingSessionID,
                onSaved: handleOnboardingAssetSaved
            )
        }
        .sheet(item: $editingAssetItem, onDismiss: finishAssetEditorDraft) { item in
            AssetItemEditorSheet(
                snapshot: currentSnapshot,
                marketStore: marketStore,
                editingItem: item,
                onSaved: handleAssetItemSaved
            )
        }
        .overlay {
            #if DEBUG
            let presentedItem = editingRecordItem ?? forcedDebugRecordEditorItem
            #else
            let presentedItem = editingRecordItem
            #endif

            if let item = presentedItem {
                ZStack {
                    Rectangle()
                        .fill(Color.clear)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            dismissKeyboard()
                            finishRecordEditorDraft()
                            editingRecordItem = nil
                        }

                    VStack(spacing: 0) {
                        Spacer(minLength: 0)

                        RecordValueEditorSheet(
                            item: item,
                            snapshot: currentSnapshot,
                            marketStore: marketStore,
                            usesLiveMarketPrice: true,
                            onCancel: {
                                dismissKeyboard()
                                finishRecordEditorDraft()
                                editingRecordItem = nil
                            },
                            onSaved: {
                                dismissKeyboard()
                                finishRecordEditorDraft()
                                editingRecordItem = nil
                            }
                        )
                        #if targetEnvironment(macCatalyst)
                        Spacer(minLength: 0)
                        #endif
                    }
                    .ignoresSafeArea(.container, edges: .bottom)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                .zIndex(10)
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.92), value: editingRecordItem?.id)
        .onChange(of: listLayoutCacheToken) { _, _ in
            refreshCachedListLayout()
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave).receive(on: RunLoop.main)) { notification in
            guard isActive, PortfolioSaveNotificationFilter.affectsPortfolio(notification) else { return }
            Task { @MainActor in
                await Task.yield()
                guard isActive else { return }
                refreshCachedListLayout()
            }
        }
        .task(id: "\(isActive)|\(onboardingSessionID?.uuidString ?? "none")") {
            guard isActive else {
                pendingAutoRateSyncTask?.cancel()
                pendingAutoRateSyncTask = nil
                return
            }

            // ContentView activates feature work after the tab transition completes.
            // Keep SwiftData normalization and layout hydration outside that transition.
            await Task.yield()
            guard !Task.isCancelled, isActive else { return }
            await prepareSnapshotIfNeeded()
            guard !Task.isCancelled, isActive else { return }
            refreshCachedListLayout()
            if let onboardingSessionID,
               lastPresentedOnboardingSessionID != onboardingSessionID {
                lastPresentedOnboardingSessionID = onboardingSessionID
                presentAddAssetItemEditor()
            }
            await marketStore.refreshAssetCatalogIfNeeded()
            guard !Task.isCancelled, isActive else { return }
            marketLogoRevision &+= 1
            #if DEBUG
            await ensureDebugAutoPricedItemIfNeeded()
            if ProcessInfo.processInfo.arguments.contains("-openFirstAutoPricedQuickEdit"),
               let debugAutoPricedItem,
               editingRecordItem == nil {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, isActive else { return }
                presentRecordEditor(for: debugAutoPricedItem)
            }
            #endif
            scheduleAutoRateSync(delayNanoseconds: 180_000_000)
        }
        .onDisappear {
            pendingAutoRateSyncTask?.cancel()
            pendingAutoRateSyncTask = nil
            finishAssetEditorDraft()
            finishRecordEditorDraft()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            guard isActive else { return }
            Task {
                await prepareSnapshotIfNeeded()
                refreshCachedListLayout()
            }
        }
        #if DEBUG
        .task(id: debugAutoPricedItem?.id) {
            guard isActive else { return }
            await ensureDebugAutoPricedItemIfNeeded()
            guard ProcessInfo.processInfo.arguments.contains("-openFirstAutoPricedQuickEdit"),
                  editingRecordItem == nil,
                  let debugAutoPricedItem else { return }
            try? await Task.sleep(for: .milliseconds(250))
            presentRecordEditor(for: debugAutoPricedItem)
        }
        #endif
        .onChange(of: isActive ? marketRefreshToken : 0) { _, _ in
            guard canAutoSyncMarketRates else { return }
            scheduleAutoRateSync(delayNanoseconds: 300_000_000)
        }
        .onReceive(marketStore.$overview.combineLatest(marketStore.$exchangeRates).dropFirst()) { _ in
            guard canAutoSyncMarketRates else { return }
            scheduleAutoRateSync(delayNanoseconds: 300_000_000)
        }
        .alert(
            AppLocalization.string("确认删除资产？"),
            isPresented: Binding(
                get: { pendingDeletionAssetItem != nil },
                set: { if !$0 { pendingDeletionAssetItem = nil } }
            ),
            presenting: pendingDeletionAssetItem
        ) { item in
            Button(AppLocalization.string("取消"), role: .cancel) {
                pendingDeletionAssetItem = nil
            }
            Button(AppLocalization.string("删除"), role: .destructive) {
                deleteAssetItem(item)
            }
        } message: { item in
            Text(AppLocalization.format(
                "将删除“%@”及其所有历史记录，此操作无法撤销。",
                item.name
            ))
        }
        .alert(AppLocalization.string("删除失败"), isPresented: Binding(
            get: { assetDeletionErrorMessage != nil },
            set: { if !$0 { assetDeletionErrorMessage = nil } }
        )) {
            Button(AppLocalization.string("知道了"), role: .cancel) {}
        } message: {
            Text(assetDeletionErrorMessage ?? AppLocalization.string("请稍后再试"))
        }
    }

    @MainActor
    private func presentAddAssetItemEditor() {
        guard beginAssetEditorDraft() else { return }
        showsAddAssetItemSheet = true
    }

    @MainActor
    private func presentAssetItemEditor(_ item: AssetItem) {
        guard beginAssetEditorDraft() else { return }
        editingAssetItem = item
    }

    @MainActor
    private func requestAssetItemDeletion(_ item: AssetItem) {
        dismissKeyboard()
        pendingDeletionAssetItem = item
    }

    @MainActor
    private func deleteAssetItem(_ item: AssetItem) {
        let itemID = item.id
        pendingDeletionAssetItem = nil

        let writeID = ModelContextMutationBarrier.shared.beginDeferredWrite()
        Task { @MainActor in
            defer { ModelContextMutationBarrier.shared.finishDeferredWrite(writeID) }
            do {
                try await ModelContextMutationBarrier.shared.waitUntilWriteIsAllowed(writeID)

                var descriptor = FetchDescriptor<AssetItem>(
                    predicate: #Predicate<AssetItem> { candidate in
                        candidate.id == itemID
                    }
                )
                descriptor.fetchLimit = 1
                guard let storedItem = try modelContext.fetch(descriptor).first else { return }

                try AssetItemService.deleteItem(storedItem, in: modelContext)

                cachedItemsByID[itemID] = nil
                itemsByIDCacheToken = ""
                refreshCachedListLayout()
            } catch is CancellationError {
                return
            } catch {
                modelContext.rollback()
                assetDeletionErrorMessage = AppLocalization.string("请稍后再试")
                print("[AssetTimeMachine] delete item from record row failed: \(error)")
            }
        }
    }

    @MainActor
    private func beginAssetEditorDraft() -> Bool {
        guard assetEditorDraftID == nil else { return true }
        guard let draftID = ModelContextMutationBarrier.shared.beginEditorDraft() else { return false }
        assetEditorDraftID = draftID
        return true
    }

    @MainActor
    private func finishAssetEditorDraft() {
        guard let assetEditorDraftID else { return }
        ModelContextMutationBarrier.shared.finishEditorDraft(assetEditorDraftID)
        self.assetEditorDraftID = nil
    }

    @MainActor
    private func handleAddAssetEditorDismissed() {
        finishAssetEditorDraft()
        refreshCachedListLayout()
    }

    @MainActor
    private func handleAssetItemSaved(_: AssetItem) {
        refreshCachedListLayout()
    }

    @MainActor
    private func handleOnboardingAssetSaved(_ item: AssetItem) {
        guard onboardingSessionID != nil else { return }
        onboardingSavedItemID = item.id
        refreshCachedListLayout()
        onOnboardingCompleted()
    }

    @MainActor
    private func presentRecordEditor(for item: AssetItem) {
        guard recordEditorDraftID != nil || beginRecordEditorDraft() else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            dismissKeyboard()
            editingRecordItem = item
        }
    }

    @MainActor
    @discardableResult
    private func beginRecordEditorDraft() -> Bool {
        guard recordEditorDraftID == nil else { return true }
        guard let draftID = ModelContextMutationBarrier.shared.beginEditorDraft() else { return false }
        recordEditorDraftID = draftID
        return true
    }

    @MainActor
    private func finishRecordEditorDraft() {
        guard let recordEditorDraftID else { return }
        ModelContextMutationBarrier.shared.finishEditorDraft(recordEditorDraftID)
        self.recordEditorDraftID = nil
    }

    @MainActor
    private func refreshCachedListLayout() {
        refreshItemsByIDCache()
        cachedListLayout = buildListLayout(for: currentSnapshot)
    }

    @MainActor
    private func refreshItemsByIDCache() {
        var hasher = Hasher()
        hasher.combine(categories.count)
        for category in categories {
            hasher.combine(category.id)
            hasher.combine(category.items.count)
            if let latestItem = category.items.max(by: { $0.updatedAt < $1.updatedAt }) {
                hasher.combine(latestItem.updatedAt.timeIntervalSince1970)
            }
        }
        let token = String(hasher.finalize())
        guard token != itemsByIDCacheToken else { return }
        cachedItemsByID = categories.flatMap(\.items).reduce(into: [:]) { result, item in
            if let existing = result[item.id], existing.updatedAt > item.updatedAt {
                return
            }
            result[item.id] = item
        }
        itemsByIDCacheToken = token
    }

    private func buildListLayout(for snapshot: AssetSnapshot?) -> SnapshotListLayout? {
        guard let snapshot else { return nil }
        // Today's snapshot is created with all missing entries populated. Avoid walking
        // every item's full inverse-entry history while rendering the editable record page.
        return SnapshotRecordLayoutBuilder.make(
            snapshot: snapshot,
            categories: categories
        )
    }

    @MainActor
    private func dismissKeyboard() {
        dismissActiveKeyboard()
    }

    @MainActor
    private func prepareSnapshotIfNeeded() async {
        if let lastPreparedDay, Calendar.current.isDateInToday(lastPreparedDay) {
            return
        }
        lastPreparedDay = .now
        isPreparingInitialSnapshot = true
        defer { isPreparingInitialSnapshot = false }

        do {
            try SeedDataService.seedDefaultCategoriesIfNeeded(in: modelContext)
            let snapshot = try SnapshotService.createSnapshot(on: .now, inheritPrevious: true, createMissingEntries: true, in: modelContext)
            if currentSnapshotID == nil || !(currentSnapshot.map { Calendar.current.isDateInToday($0.date) } ?? false) {
                currentSnapshotID = snapshot.id
            }
            refreshCachedListLayout()
            await SnapshotAnchorService.captureLiveAnchorsIfPossible(for: snapshot, marketStore: marketStore, in: modelContext)
        } catch {
            lastPreparedDay = nil
            print("[AssetTimeMachine] prepare snapshot failed: \(error)")
        }
    }

    #if DEBUG
    @MainActor
    private func ensureDebugAutoPricedItemIfNeeded() async {
        guard ProcessInfo.processInfo.arguments.contains("-ensureDebugAutoPricedAsset"),
              let snapshot = currentSnapshot else { return }

        let shouldOpenQuickEdit = ProcessInfo.processInfo.arguments.contains("-openFirstAutoPricedQuickEdit")

        if let debugAutoPricedItem {
            if snapshot.entries.first(where: { $0.item?.id == debugAutoPricedItem.id }) == nil {
                let unitPrice = debugAutoPricedItem.resolvedAutoUnitPrice(using: marketStore)
                try? SnapshotService.upsertEntry(
                    snapshot: snapshot,
                    item: debugAutoPricedItem,
                    quantity: 1,
                    unitPrice: unitPrice,
                    in: modelContext
                )
            }
            if shouldOpenQuickEdit {
                presentRecordEditor(for: debugAutoPricedItem)
            }
            return
        }

        guard let targetCategory = categories.first(where: { $0.group == .financial }) ?? categories.first else { return }

        do {
            let item = try AssetItemService.createItem(
                name: AppLocalization.string("黄金"),
                category: targetCategory,
                valuationMethod: .quantityAndUnitPrice,
                autoPricedAssetKind: .gold,
                note: "DEBUG",
                in: modelContext
            )
            let unitPrice = item.resolvedAutoUnitPrice(using: marketStore)
            try SnapshotService.upsertEntry(
                snapshot: snapshot,
                item: item,
                quantity: 1,
                unitPrice: unitPrice,
                in: modelContext
            )
            if shouldOpenQuickEdit {
                presentRecordEditor(for: item)
            }
        } catch {
            print("[AssetTimeMachine] debug auto-priced asset setup failed: \(error)")
        }
    }
    #endif

    @MainActor
    private func scheduleAutoRateSync(delayNanoseconds: UInt64) {
        pendingAutoRateSyncTask?.cancel()
        let writeID = ModelContextMutationBarrier.shared.beginDeferredWrite()
        pendingAutoRateSyncTask = Task {
            defer { ModelContextMutationBarrier.shared.finishDeferredWrite(writeID) }
            do {
                try await ModelContextMutationBarrier.shared.waitUntilWriteIsAllowed(writeID)
            } catch {
                return
            }
            if delayNanoseconds == 0 {
                await Task.yield()
            } else {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled,
                  isActive,
                  editingRecordItem == nil,
                  editingAssetItem == nil,
                  !showsAddAssetItemSheet else { return }
            await syncAutoRatesIfPossible()
        }
    }

    @MainActor
    private func syncAutoRatesIfPossible() async {
        guard let snapshot = currentSnapshot,
              Calendar.current.isDateInToday(snapshot.date) else { return }
        guard snapshot.entries.contains(where: { entry in
            entry.item?.autoPricedMarketSymbol != nil
        }) else { return }

        var didMutateEntries = false

        for entry in snapshot.entries {
            guard let item = entry.item else {
                continue
            }

            let liveUnitPrice = item.resolvedAutoUnitPrice(using: marketStore)

            guard let rate = liveUnitPrice else {
                continue
            }

            let currentRate = entry.unitPrice ?? 0
            if abs(currentRate - rate) > 0.0001 {
                entry.unitPrice = rate
                entry.updatedAt = .now
                item.updatedAt = .now
                didMutateEntries = true
            }
        }

        if didMutateEntries {
            snapshot.updatedAt = .now
            do {
                try modelContext.save()
                refreshCachedListLayout()
                await SnapshotAnchorService.captureLiveAnchorsIfPossible(for: snapshot, marketStore: marketStore, in: modelContext)
            } catch {
                print("[AssetTimeMachine] sync auto rate failed: \(error)")
            }
        }
    }

    private func normalizedNumber(from text: String?, forcePositive: Bool = false) -> Double? {
        guard let raw = text?.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              let value = Double(raw),
              value.isFinite else {
            return nil
        }
        return forcePositive ? abs(value) : value
    }
}

@MainActor
func dismissActiveKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

