#if !os(macOS) || targetEnvironment(macCatalyst)
import AssetTimeMachineBacktestCore
#endif
import ATMSync
import Foundation
import SwiftData

enum ImportExportService {
    @MainActor private static weak var cachedExportContainer: ModelContainer?
    @MainActor private static var cachedExport: VersionedExportPayload?

    @MainActor
    static func exportPayload(from context: ModelContext) throws -> ExportPayload {
        let categories = try context.fetch(FetchDescriptor<AssetCategory>())
        let items = try context.fetch(FetchDescriptor<AssetItem>())
        let snapshots = try context.fetch(FetchDescriptor<AssetSnapshot>())
        let tombstones = try context.fetch(FetchDescriptor<SyncDeletionTombstone>())

        return ExportPayload(
            exportedAt: .now,
            categories: categories.map {
                .init(
                    id: $0.id,
                    name: $0.name,
                    group: $0.group.rawValue,
                    createdAt: $0.createdAt
                )
            },
            items: items.map {
                .init(
                    id: $0.id,
                    name: $0.name,
                    note: $0.note,
                    iconName: (($0.iconName ?? "").isEmpty ? nil : $0.iconName),
                    valuationMethod: $0.valuationMethod.rawValue,
                    autoPricedAssetKind: $0.marketAssetSymbol,
                    quantStrategyProxySymbol: $0.quantStrategyProxySymbol,
                    sortOrder: $0.sortOrder,
                    isActive: $0.isActive,
                    createdAt: $0.createdAt,
                    updatedAt: $0.updatedAt,
                    categoryID: $0.category?.id
                )
            },
            snapshots: snapshots.map { snapshot in
                .init(
                    id: snapshot.id,
                    date: snapshot.date,
                    note: snapshot.note,
                    createdAt: snapshot.createdAt,
                    updatedAt: snapshot.updatedAt,
                    goldAnchorPriceCNY: snapshot.goldAnchorPriceCNY,
                    goldAnchorPriceDate: snapshot.goldAnchorPriceDate,
                    btcAnchorPriceUSD: snapshot.btcAnchorPriceUSD,
                    btcAnchorPriceDate: snapshot.btcAnchorPriceDate,
                    nasdaqAnchorPriceUSD: snapshot.nasdaqAnchorPriceUSD,
                    nasdaqAnchorPriceDate: snapshot.nasdaqAnchorPriceDate,
                    usdPerCNY: snapshot.usdPerCNY,
                    usdPerCNYDate: snapshot.usdPerCNYDate,
                    marketAnchorsUpdatedAt: snapshot.marketAnchorsUpdatedAt,
                    entries: snapshot.entries.map {
                        .init(
                            id: $0.id,
                            amount: $0.amount,
                            quantity: $0.quantity,
                            unitPrice: $0.unitPrice,
                            note: $0.note,
                            createdAt: $0.createdAt,
                            updatedAt: $0.updatedAt,
                            itemID: $0.item?.id,
                            inheritedFromEntryID: $0.inheritedFromEntryID,
                            amountEditedAt: $0.amountEditedAt,
                            quantityEditedAt: $0.quantityEditedAt,
                            unitPriceEditedAt: $0.unitPriceEditedAt,
                            noteEditedAt: $0.noteEditedAt
                        )
                    }
                )
            },
            deletions: tombstones.compactMap { tombstone in
                guard let entityKind = tombstone.entityKind else { return nil }
                return .init(
                    entityID: tombstone.entityID,
                    entityKind: entityKind.rawValue,
                    deletedAt: tombstone.deletedAt,
                        snapshotDate: tombstone.snapshotDate, itemID: tombstone.itemID
                )
            },
            monthlyExpenseEstimate: MonthlyExpenseSyncStore.currentPayload()
        )
    }

    /// Reads SwiftData on a dedicated model actor and returns a value-only payload.
    /// The main actor only supplies the container, so a large automatic export cannot block UI work.
    @MainActor
    static func exportPayloadCooperatively(from context: ModelContext) async throws -> VersionedExportPayload {
        let container = context.container
        let revisionClock = ModelStoreRevisionClock.shared
        try Task.checkCancellation()
        guard !context.hasChanges else { throw ImportExportConsistencyError.storeChanged }
        // Keep one value snapshot. Every context's save advances the synchronous
        // revision clock, so idle polling avoids rebuilding the entire SwiftData graph.
        if cachedExportContainer === container, let cachedExport,
           cachedExport.storeRevision == revisionClock.currentRevision() {
            let payload = cachedExport.payload
            return VersionedExportPayload(payload: ExportPayload(exportedAt: .now,
                categories: payload.categories, items: payload.items,
                snapshots: payload.snapshots, deletions: payload.deletions,
                monthlyExpenseEstimate: MonthlyExpenseSyncStore.currentPayload()),
                storeRevision: cachedExport.storeRevision)
        }

        for attempt in 0..<4 {
            try Task.checkCancellation()
            guard !context.hasChanges else {
                throw ImportExportConsistencyError.storeChanged
            }
            let startingRevision = revisionClock.currentRevision()
            let payload = try await BackgroundTaskWork.run {
                let store = CloudExportProjectionStore(modelContainer: container)
                return try await store.exportPayload()
            }
            let endingRevision = revisionClock.currentRevision()

            guard !context.hasChanges, startingRevision == endingRevision else {
                if attempt < 3 { await Task.yield() }
                continue
            }

            do {
                _ = try await SyncPayloadWork.detached {
                    try ImportPayloadPreparer.prepare(payload, checksCancellation: true)
                }
            } catch let validationError as ImportPayloadValidationError {
                throw localizedValidationError(validationError)
            }
            let result = VersionedExportPayload(
                payload: payload,
                storeRevision: endingRevision
            )
            cachedExportContainer = container
            cachedExport = result
            return result
        }

        throw NSError(
            domain: "ImportExportService",
            code: 409,
            userInfo: [NSLocalizedDescriptionKey: AppLocalization.string("请稍后再试")]
        )
    }

    /// Incremental exports read the small catalogs and only the affected days.
    @MainActor
    static func exportDays(_ ids: Set<UUID>, from context: ModelContext) throws -> ExportPayload {
        let selected = Array(ids)
        let categories = try context.fetch(FetchDescriptor<AssetCategory>()).map {
            ExportPayload.CategoryPayload(id: $0.id, name: $0.name, group: $0.group.rawValue, createdAt: $0.createdAt)
        }
        let items = try context.fetch(FetchDescriptor<AssetItem>()).map {
            ExportPayload.ItemPayload(id: $0.id, name: $0.name, note: $0.note,
                iconName: (($0.iconName ?? "").isEmpty ? nil : $0.iconName),
                valuationMethod: $0.valuationMethod.rawValue, autoPricedAssetKind: $0.marketAssetSymbol,
                quantStrategyProxySymbol: $0.quantStrategyProxySymbol, sortOrder: $0.sortOrder,
                isActive: $0.isActive, createdAt: $0.createdAt, updatedAt: $0.updatedAt, categoryID: $0.category?.id)
        }
        let snapshots = try context.fetch(FetchDescriptor<AssetSnapshot>(predicate: #Predicate { selected.contains($0.id) })).map { snapshot in
            ExportPayload.SnapshotPayload(id: snapshot.id, date: snapshot.date, note: snapshot.note,
                createdAt: snapshot.createdAt, updatedAt: snapshot.updatedAt,
                goldAnchorPriceCNY: snapshot.goldAnchorPriceCNY, goldAnchorPriceDate: snapshot.goldAnchorPriceDate,
                btcAnchorPriceUSD: snapshot.btcAnchorPriceUSD, btcAnchorPriceDate: snapshot.btcAnchorPriceDate,
                nasdaqAnchorPriceUSD: snapshot.nasdaqAnchorPriceUSD, nasdaqAnchorPriceDate: snapshot.nasdaqAnchorPriceDate,
                usdPerCNY: snapshot.usdPerCNY, usdPerCNYDate: snapshot.usdPerCNYDate,
                marketAnchorsUpdatedAt: snapshot.marketAnchorsUpdatedAt,
                entries: snapshot.entries.map { entry in
                    ExportPayload.EntryPayload(id: entry.id, amount: entry.amount, quantity: entry.quantity,
                        unitPrice: entry.unitPrice, note: entry.note, createdAt: entry.createdAt, updatedAt: entry.updatedAt,
                        itemID: entry.item?.id, inheritedFromEntryID: entry.inheritedFromEntryID,
                        amountEditedAt: entry.amountEditedAt, quantityEditedAt: entry.quantityEditedAt,
                        unitPriceEditedAt: entry.unitPriceEditedAt, noteEditedAt: entry.noteEditedAt)
                })
        }
        let deletions = try context.fetch(FetchDescriptor<SyncDeletionTombstone>()).compactMap { tombstone -> ExportPayload.DeletionPayload? in
            guard let kind = tombstone.entityKind else { return nil }
            return .init(entityID: tombstone.entityID, entityKind: kind.rawValue, deletedAt: tombstone.deletedAt,
                         snapshotDate: tombstone.snapshotDate, itemID: tombstone.itemID)
        }
        return .init(exportedAt: .now, categories: categories, items: items, snapshots: snapshots,
                     deletions: deletions, monthlyExpenseEstimate: MonthlyExpenseSyncStore.currentPayload())
    }

    @MainActor
    static func exportJSON(from context: ModelContext, prettyPrinted: Bool = true) throws -> Data {
        let payload = try exportPayload(from: context)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if prettyPrinted {
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        }
        return try encoder.encode(payload)
    }

    @MainActor
    static func readLocalImportJSON(at url: URL) async throws -> ExportPayload {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try await SyncPayloadWork.detached {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var result = Data()
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                guard result.count + chunk.count <= 50 * 1_048_576 else {
                    throw NSError(domain: "LocalJSONImport", code: 413,
                        userInfo: [NSLocalizedDescriptionKey: AppLocalization.string("JSON 备份不能超过 50 MB")])
                }
                result.append(chunk)
            }
            return result
        }
        return try await prepareLocalImportJSON(data)
    }

    @MainActor
    static func prepareLocalImportJSON(_ data: Data) async throws -> ExportPayload {
        let payload = try await SyncPayloadWork.detached {
            let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ExportPayload.self, from: data)
        }
        return try await prepareLocalImportPayload(payload)
    }

    @MainActor
    static func prepareLocalImportPayload(_ decoded: ExportPayload) async throws -> ExportPayload {
        do {
            return try await SyncPayloadWork.detached {
                let payload = try ImportPayloadPreparer.prepare(decoded, checksCancellation: true)
                guard payload.categories.allSatisfy({ ["financial", "physical", "liability"].contains($0.group) }),
                      payload.items.allSatisfy({ ["directAmount", "quantityAndUnitPrice"].contains($0.valuationMethod) }),
                      payload.snapshots.allSatisfy({ snapshot in
                          snapshot.entries.allSatisfy { entry in
                              [entry.amount, entry.quantity, entry.unitPrice].compactMap { $0 }.allSatisfy(\.isFinite)
                                  && ((entry.quantity ?? 0) * (entry.unitPrice ?? 0)).isFinite
                          }
                      }) else {
                    throw NSError(domain: "LocalJSONImport", code: 400,
                        userInfo: [NSLocalizedDescriptionKey: AppLocalization.string("JSON 备份格式或数值无效")])
                }
                return payload
            }
        } catch is ImportPayloadValidationError {
            throw NSError(domain: "LocalJSONImport", code: 400,
                userInfo: [NSLocalizedDescriptionKey: AppLocalization.string("JSON 备份格式或数值无效")])
        }
    }

    @MainActor
    static func importJSON(
        _ data: Data,
        into context: ModelContext,
        replaceExisting: Bool = false
    ) async throws {
        let payload = try await SyncPayloadWork.detached {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode(ExportPayload.self, from: data)
        }
        _ = try await importPayloadCooperatively(
            payload,
            into: context,
            replaceExisting: replaceExisting
        )
    }

    /// Validates and normalizes value-only data off the UI actor, then performs an in-place,
    /// single-save graph reconciliation on the view's ModelContext. Keeping existing models with
    /// matching IDs avoids leaving SwiftUI with stale objects after a background-context replace.
    @MainActor
    @discardableResult
    static func importPayloadCooperatively(
        _ payload: ExportPayload,
        into context: ModelContext,
        replaceExisting: Bool = false,
        expectedStoreRevision: UInt64? = nil,
        replacingSnapshotIDs: Set<UUID>? = nil,
        saveChanges: Bool = true
    ) async throws -> UInt64 {
        let preparedPayload: ExportPayload
        do {
            preparedPayload = try await SyncPayloadWork.detached {
                try ImportPayloadPreparer.prepare(payload, checksCancellation: true)
            }
        } catch let validationError as ImportPayloadValidationError {
            throw localizedValidationError(validationError)
        }

        try Task.checkCancellation()
        // Let a caller publish its loading barrier before this atomic MainActor mutation begins.
        await Task.yield()
        try Task.checkCancellation()
        guard !context.hasChanges else {
            throw ImportExportConsistencyError.storeChanged
        }
        let validatedStoreRevision = ModelStoreRevisionClock.shared.currentRevision()
        if let expectedStoreRevision,
           validatedStoreRevision != expectedStoreRevision {
            throw ImportExportConsistencyError.storeChanged
        }
        try await applyPreparedPayload(
            preparedPayload,
            into: context,
            replaceExisting: replaceExisting,
            expectedStoreRevision: validatedStoreRevision,
            replacingSnapshotIDs: replacingSnapshotIDs,
            saveChanges: saveChanges
        )
        MacMemoryRelief.scheduleAfterHeavyOperation()
        // Capture the exact revision synchronously after the atomic save. Callers must
        // not sample the global clock after another actor suspension, because a newer
        // local save would then be mistaken for data included in this payload.
        return ModelStoreRevisionClock.shared.currentRevision()
    }

    @MainActor
    private static func applyPreparedPayload(
        _ payload: ExportPayload,
        into context: ModelContext,
        replaceExisting: Bool,
        expectedStoreRevision: UInt64,
        replacingSnapshotIDs: Set<UUID>? = nil,
        saveChanges: Bool = true
    ) async throws {
        let previousAutosaveSetting = context.autosaveEnabled
        context.autosaveEnabled = false
        defer { context.autosaveEnabled = previousAutosaveSetting }

        do {
            var processedObjectCount = 0
            try Task.checkCancellation()
            let existingCategories = try context.fetch(FetchDescriptor<AssetCategory>())
            if !existingCategories.isEmpty && !replaceExisting {
                return
            }
            let existingItems = try context.fetch(FetchDescriptor<AssetItem>())
            let existingSnapshots: [AssetSnapshot]
            let existingEntries: [AssetEntry]
            if let replacingSnapshotIDs {
                let ids = Array(replacingSnapshotIDs)
                existingSnapshots = try context.fetch(FetchDescriptor<AssetSnapshot>(predicate: #Predicate { ids.contains($0.id) }))
                existingEntries = try context.fetch(FetchDescriptor<AssetEntry>(predicate: #Predicate {
                    if let snapshot = $0.snapshot { return ids.contains(snapshot.id) }
                    else { return false }
                }))
            } else {
                existingSnapshots = try context.fetch(FetchDescriptor<AssetSnapshot>())
                existingEntries = try context.fetch(FetchDescriptor<AssetEntry>())
            }
            let existingTombstones = try context.fetch(FetchDescriptor<SyncDeletionTombstone>())
            try Task.checkCancellation()

            var categoryMap: [UUID: AssetCategory] = [:]
            for category in existingCategories {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                if let current = categoryMap[category.id], current.createdAt >= category.createdAt {
                    continue
                }
                categoryMap[category.id] = category
            }
            var itemMap: [UUID: AssetItem] = [:]
            for item in existingItems {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                if let current = itemMap[item.id], current.updatedAt >= item.updatedAt {
                    continue
                }
                itemMap[item.id] = item
            }
            var snapshotMap: [UUID: AssetSnapshot] = [:]
            for snapshot in existingSnapshots {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                if let current = snapshotMap[snapshot.id], current.updatedAt >= snapshot.updatedAt {
                    continue
                }
                snapshotMap[snapshot.id] = snapshot
            }
            var entryMap: [UUID: AssetEntry] = [:]
            for entry in existingEntries {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                if let current = entryMap[entry.id], current.updatedAt >= entry.updatedAt {
                    continue
                }
                entryMap[entry.id] = entry
            }

            for categoryPayload in payload.categories {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                let category: AssetCategory
                if let existing = categoryMap[categoryPayload.id] {
                    category = existing
                    let targetGroupRawValue = (AssetGroup(rawValue: categoryPayload.group) ?? .financial).rawValue
                    if category.name != categoryPayload.name {
                        category.name = categoryPayload.name
                    }
                    if category.groupRawValue != targetGroupRawValue {
                        category.groupRawValue = targetGroupRawValue
                    }
                    if category.createdAt != categoryPayload.createdAt {
                        category.createdAt = categoryPayload.createdAt
                    }
                } else {
                    category = AssetCategory(
                        id: categoryPayload.id,
                        name: categoryPayload.name,
                        group: AssetGroup(rawValue: categoryPayload.group) ?? .financial,
                        createdAt: categoryPayload.createdAt
                    )
                    context.insert(category)
                    categoryMap[category.id] = category
                }
            }

            for itemPayload in payload.items {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                let item: AssetItem
                if let existing = itemMap[itemPayload.id] {
                    item = existing
                    let targetIconName = itemPayload.iconName ?? ""
                    let targetValuationMethodRawValue = (
                        ValuationMethod(rawValue: itemPayload.valuationMethod) ?? .directAmount
                    ).rawValue
                    let targetAutoPricedAssetKindRawValue = itemPayload.autoPricedAssetKind
                        .map(BacktestAssetSymbol.normalized)
                    let targetQuantStrategyProxySymbolRawValue = itemPayload.quantStrategyProxySymbol
                        .map(BacktestAssetSymbol.normalized)
                    let targetCategory = itemPayload.categoryID.flatMap { categoryMap[$0] }

                    if item.name != itemPayload.name {
                        item.name = itemPayload.name
                    }
                    if item.note != itemPayload.note {
                        item.note = itemPayload.note
                    }
                    // Nil and an empty icon name serialize identically. Preserve nil when both
                    // represent "no custom icon" so a no-op restore does not dirty the item.
                    if (item.iconName ?? "") != targetIconName {
                        item.iconName = targetIconName
                    }
                    if item.valuationMethodRawValue != targetValuationMethodRawValue {
                        item.valuationMethodRawValue = targetValuationMethodRawValue
                    }
                    if item.autoPricedAssetKindRawValue != targetAutoPricedAssetKindRawValue {
                        item.autoPricedAssetKindRawValue = targetAutoPricedAssetKindRawValue
                    }
                    if item.quantStrategyProxySymbolRawValue != targetQuantStrategyProxySymbolRawValue {
                        item.quantStrategyProxySymbolRawValue = targetQuantStrategyProxySymbolRawValue
                    }
                    if item.sortOrder != itemPayload.sortOrder {
                        item.sortOrder = itemPayload.sortOrder
                    }
                    if item.isActive != itemPayload.isActive {
                        item.isActive = itemPayload.isActive
                    }
                    if item.createdAt != itemPayload.createdAt {
                        item.createdAt = itemPayload.createdAt
                    }
                    if item.updatedAt != itemPayload.updatedAt {
                        item.updatedAt = itemPayload.updatedAt
                    }
                    if item.category !== targetCategory {
                        item.category = targetCategory
                    }
                } else {
                    item = AssetItem(
                        id: itemPayload.id,
                        name: itemPayload.name,
                        note: itemPayload.note,
                        iconName: itemPayload.iconName ?? "",
                        valuationMethod: ValuationMethod(rawValue: itemPayload.valuationMethod) ?? .directAmount,
                        autoPricedAssetKind: itemPayload.autoPricedAssetKind.flatMap(AutoPricedAssetKind.init(rawValue:)),
                        quantStrategyProxySymbol: itemPayload.quantStrategyProxySymbol,
                        sortOrder: itemPayload.sortOrder,
                        isActive: itemPayload.isActive,
                        createdAt: itemPayload.createdAt,
                        updatedAt: itemPayload.updatedAt,
                        category: itemPayload.categoryID.flatMap { categoryMap[$0] }
                    )
                    item.marketAssetSymbol = itemPayload.autoPricedAssetKind
                    context.insert(item)
                    itemMap[item.id] = item
                }
            }

            for snapshotPayload in payload.snapshots {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                let snapshot: AssetSnapshot
                if let existing = snapshotMap[snapshotPayload.id] {
                    snapshot = existing
                    if snapshot.date != snapshotPayload.date {
                        snapshot.date = snapshotPayload.date
                    }
                    if snapshot.note != snapshotPayload.note {
                        snapshot.note = snapshotPayload.note
                    }
                    if snapshot.createdAt != snapshotPayload.createdAt {
                        snapshot.createdAt = snapshotPayload.createdAt
                    }
                    if snapshot.updatedAt != snapshotPayload.updatedAt {
                        snapshot.updatedAt = snapshotPayload.updatedAt
                    }
                    if snapshot.goldAnchorPriceCNY != snapshotPayload.goldAnchorPriceCNY {
                        snapshot.goldAnchorPriceCNY = snapshotPayload.goldAnchorPriceCNY
                    }
                    if snapshot.goldAnchorPriceDate != snapshotPayload.goldAnchorPriceDate {
                        snapshot.goldAnchorPriceDate = snapshotPayload.goldAnchorPriceDate
                    }
                    if snapshot.btcAnchorPriceUSD != snapshotPayload.btcAnchorPriceUSD {
                        snapshot.btcAnchorPriceUSD = snapshotPayload.btcAnchorPriceUSD
                    }
                    if snapshot.btcAnchorPriceDate != snapshotPayload.btcAnchorPriceDate {
                        snapshot.btcAnchorPriceDate = snapshotPayload.btcAnchorPriceDate
                    }
                    if snapshot.nasdaqAnchorPriceUSD != snapshotPayload.nasdaqAnchorPriceUSD {
                        snapshot.nasdaqAnchorPriceUSD = snapshotPayload.nasdaqAnchorPriceUSD
                    }
                    if snapshot.nasdaqAnchorPriceDate != snapshotPayload.nasdaqAnchorPriceDate {
                        snapshot.nasdaqAnchorPriceDate = snapshotPayload.nasdaqAnchorPriceDate
                    }
                    if snapshot.usdPerCNY != snapshotPayload.usdPerCNY {
                        snapshot.usdPerCNY = snapshotPayload.usdPerCNY
                    }
                    if snapshot.usdPerCNYDate != snapshotPayload.usdPerCNYDate {
                        snapshot.usdPerCNYDate = snapshotPayload.usdPerCNYDate
                    }
                    if snapshot.marketAnchorsUpdatedAt != snapshotPayload.marketAnchorsUpdatedAt {
                        snapshot.marketAnchorsUpdatedAt = snapshotPayload.marketAnchorsUpdatedAt
                    }
                } else {
                    snapshot = AssetSnapshot(
                        id: snapshotPayload.id,
                        date: snapshotPayload.date,
                        note: snapshotPayload.note,
                        createdAt: snapshotPayload.createdAt,
                        updatedAt: snapshotPayload.updatedAt,
                        goldAnchorPriceCNY: snapshotPayload.goldAnchorPriceCNY,
                        goldAnchorPriceDate: snapshotPayload.goldAnchorPriceDate,
                        btcAnchorPriceUSD: snapshotPayload.btcAnchorPriceUSD,
                        btcAnchorPriceDate: snapshotPayload.btcAnchorPriceDate,
                        nasdaqAnchorPriceUSD: snapshotPayload.nasdaqAnchorPriceUSD,
                        nasdaqAnchorPriceDate: snapshotPayload.nasdaqAnchorPriceDate,
                        usdPerCNY: snapshotPayload.usdPerCNY,
                        usdPerCNYDate: snapshotPayload.usdPerCNYDate,
                        marketAnchorsUpdatedAt: snapshotPayload.marketAnchorsUpdatedAt
                    )
                    context.insert(snapshot)
                    snapshotMap[snapshot.id] = snapshot
                }

                for entryPayload in snapshotPayload.entries {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    let item = entryPayload.itemID.flatMap { itemMap[$0] }
                    if let entry = entryMap[entryPayload.id] {
                        if entry.amount != entryPayload.amount {
                            entry.amount = entryPayload.amount
                        }
                        if entry.quantity != entryPayload.quantity {
                            entry.quantity = entryPayload.quantity
                        }
                        if entry.unitPrice != entryPayload.unitPrice {
                            entry.unitPrice = entryPayload.unitPrice
                        }
                        if entry.note != entryPayload.note {
                            entry.note = entryPayload.note
                        }
                        if entry.inheritedFromEntryID != entryPayload.inheritedFromEntryID {
                            entry.inheritedFromEntryID = entryPayload.inheritedFromEntryID
                        }
                        if entry.amountEditedAt != entryPayload.amountEditedAt { entry.amountEditedAt = entryPayload.amountEditedAt }
                        if entry.quantityEditedAt != entryPayload.quantityEditedAt { entry.quantityEditedAt = entryPayload.quantityEditedAt }
                        if entry.unitPriceEditedAt != entryPayload.unitPriceEditedAt { entry.unitPriceEditedAt = entryPayload.unitPriceEditedAt }
                        if entry.noteEditedAt != entryPayload.noteEditedAt { entry.noteEditedAt = entryPayload.noteEditedAt }
                        if entry.createdAt != entryPayload.createdAt {
                            entry.createdAt = entryPayload.createdAt
                        }
                        if entry.updatedAt != entryPayload.updatedAt {
                            entry.updatedAt = entryPayload.updatedAt
                        }
                        // Identity comparison is intentional: duplicate-ID cleanup below keeps
                        // only the canonical model object, so relationships must point to that
                        // exact instance even when the old related object's domain ID matches.
                        if entry.snapshot !== snapshot {
                            entry.snapshot = snapshot
                        }
                        if entry.item !== item {
                            entry.item = item
                        }
                    } else {
                        let entry = AssetEntry(
                            id: entryPayload.id,
                            amount: entryPayload.amount,
                            quantity: entryPayload.quantity,
                            unitPrice: entryPayload.unitPrice,
                            note: entryPayload.note,
                            createdAt: entryPayload.createdAt,
                            updatedAt: entryPayload.updatedAt,
                            snapshot: snapshot,
                            item: item,
                            inheritedFromEntryID: entryPayload.inheritedFromEntryID,
                            amountEditedAt: entryPayload.amountEditedAt,
                            quantityEditedAt: entryPayload.quantityEditedAt,
                            unitPriceEditedAt: entryPayload.unitPriceEditedAt,
                            noteEditedAt: entryPayload.noteEditedAt
                        )
                        context.insert(entry)
                        entryMap[entry.id] = entry
                    }
                }
            }

            var tombstoneMap: [String: SyncDeletionTombstone] = [:]
            for tombstone in existingTombstones {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                tombstoneMap[tombstoneKey(entityID: tombstone.entityID, kind: tombstone.entityKindRawValue)] = tombstone
            }
            var payloadTombstoneKeys: Set<String> = []
            for deletion in payload.deletionRecords {
                processedObjectCount &+= 1
                try await cooperativeImportCheckpoint(
                    after: processedObjectCount,
                    expectedStoreRevision: expectedStoreRevision
                )
                guard let kind = SyncDeletedEntityKind(rawValue: deletion.entityKind) else { continue }
                let key = tombstoneKey(entityID: deletion.entityID, kind: deletion.entityKind)
                payloadTombstoneKeys.insert(key)
                if let tombstone = tombstoneMap[key] {
                    if tombstone.deletedAt != deletion.deletedAt {
                        tombstone.deletedAt = deletion.deletedAt
                    }
                    tombstone.snapshotDate = deletion.snapshotDate ?? tombstone.snapshotDate
                    tombstone.itemID = deletion.itemID ?? tombstone.itemID
                } else {
                    context.insert(SyncDeletionTombstone(
                        entityID: deletion.entityID,
                        entityKind: kind,
                        deletedAt: deletion.deletedAt,
                        snapshotDate: deletion.snapshotDate, itemID: deletion.itemID
                    ))
                }
            }

            if replaceExisting {
                var categoryIDs = Set<UUID>()
                categoryIDs.reserveCapacity(payload.categories.count)
                for category in payload.categories {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    categoryIDs.insert(category.id)
                }

                var itemIDs = Set<UUID>()
                itemIDs.reserveCapacity(payload.items.count)
                for item in payload.items {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    itemIDs.insert(item.id)
                }

                var snapshotIDs = Set<UUID>()
                snapshotIDs.reserveCapacity(payload.snapshots.count)
                var entryIDs = Set<UUID>()
                entryIDs.reserveCapacity(existingEntries.count)
                for snapshot in payload.snapshots {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    snapshotIDs.insert(snapshot.id)
                    for entry in snapshot.entries {
                        processedObjectCount &+= 1
                        try await cooperativeImportCheckpoint(
                            after: processedObjectCount,
                            expectedStoreRevision: expectedStoreRevision
                        )
                        entryIDs.insert(entry.id)
                    }
                }

                for entry in existingEntries {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    if !entryIDs.contains(entry.id) || entryMap[entry.id] !== entry {
                        context.delete(entry)
                    }
                }
                for snapshot in existingSnapshots {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    if !snapshotIDs.contains(snapshot.id) || snapshotMap[snapshot.id] !== snapshot {
                        context.delete(snapshot)
                    }
                }
                for item in existingItems {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    if !itemIDs.contains(item.id) || itemMap[item.id] !== item {
                        context.delete(item)
                    }
                }
                for category in existingCategories {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    if !categoryIDs.contains(category.id) || categoryMap[category.id] !== category {
                        context.delete(category)
                    }
                }
                for tombstone in existingTombstones {
                    processedObjectCount &+= 1
                    try await cooperativeImportCheckpoint(
                        after: processedObjectCount,
                        expectedStoreRevision: expectedStoreRevision
                    )
                    let key = tombstoneKey(entityID: tombstone.entityID, kind: tombstone.entityKindRawValue)
                    if !payloadTombstoneKeys.contains(key) {
                        context.delete(tombstone)
                    }
                }
            }

            try Task.checkCancellation()
            guard ModelStoreRevisionClock.shared.currentRevision() == expectedStoreRevision else {
                throw ImportExportConsistencyError.storeChanged
            }
            if context.hasChanges && saveChanges {
                try context.save()
            }
            if saveChanges, let monthlyExpenseEstimate = payload.monthlyExpenseEstimate {
                MonthlyExpenseSyncStore.applySyncedPreferences(SyncedPreferences(monthlyExpenseEstimate: monthlyExpenseEstimate))
            }
        } catch {
            context.rollback()
            throw error
        }
    }

    @MainActor
    private static func cooperativeImportCheckpoint(
        after processedObjectCount: Int,
        expectedStoreRevision: UInt64
    ) async throws {
        guard processedObjectCount.isMultiple(of: 128) else { return }
        try Task.checkCancellation()
        await Task.yield()
        try Task.checkCancellation()
        guard ModelStoreRevisionClock.shared.currentRevision() == expectedStoreRevision else {
            throw ImportExportConsistencyError.storeChanged
        }
    }

    nonisolated private static func tombstoneKey(entityID: UUID, kind: String) -> String {
        "\(kind):\(entityID.uuidString)"
    }

    @MainActor
    private static func localizedValidationError(_ error: ImportPayloadValidationError) -> NSError {
        let description: String
        switch error {
        case .duplicateCategory:
            description = AppLocalization.format("云端数据中存在重复的%@", AppLocalization.string("资产分类"))
        case .duplicateItem:
            description = AppLocalization.format("云端数据中存在重复的%@", AppLocalization.string("资产项目"))
        case .duplicateSnapshot:
            description = AppLocalization.format("云端数据中存在重复的%@", AppLocalization.string("资产记录"))
        case .duplicateEntry:
            description = AppLocalization.format("云端数据中存在重复的%@", AppLocalization.string("资产条目"))
        case .duplicateItemReference:
            description = AppLocalization.format("云端数据中存在重复的%@", AppLocalization.string("资产项目引用"))
        case .unknownCategoryReference:
            description = AppLocalization.string("云端数据中存在无法识别的资产分类引用")
        case .unknownItemReference:
            description = AppLocalization.string("云端数据中存在无法识别的资产项目引用")
        }

        return NSError(
            domain: "ImportExportService",
            code: 422,
            userInfo: [NSLocalizedDescriptionKey: description]
        )
    }
}

enum SyncDeletionService {
    @MainActor
    static func record(
        entityID: UUID,
        kind: SyncDeletedEntityKind,
        deletedAt: Date = .now,
        in context: ModelContext
    ) throws {
        var snapshotDate: Date?
        var itemID: UUID?
        if kind == .snapshot {
            var request = FetchDescriptor<AssetSnapshot>(predicate: #Predicate { $0.id == entityID })
            request.fetchLimit = 1
            snapshotDate = try context.fetch(request).first?.date
        } else if kind == .entry {
            var request = FetchDescriptor<AssetEntry>(predicate: #Predicate { $0.id == entityID })
            request.fetchLimit = 1
            if let entry = try context.fetch(request).first {
                snapshotDate = entry.snapshot?.date
                itemID = entry.item?.id
            }
        }
        let kindRawValue = kind.rawValue
        let predicate = #Predicate<SyncDeletionTombstone> { tombstone in
            tombstone.entityID == entityID && tombstone.entityKindRawValue == kindRawValue
        }
        var descriptor = FetchDescriptor<SyncDeletionTombstone>(predicate: predicate)
        descriptor.fetchLimit = 1

        if let existing = try context.fetch(descriptor).first {
            existing.deletedAt = max(existing.deletedAt, deletedAt)
            existing.snapshotDate = existing.snapshotDate ?? snapshotDate
            existing.itemID = existing.itemID ?? itemID
        } else {
            context.insert(SyncDeletionTombstone(
                entityID: entityID,
                entityKind: kind,
                deletedAt: deletedAt,
                snapshotDate: snapshotDate,
                itemID: itemID
            ))
        }
    }
}

