#if !os(macOS) || targetEnvironment(macCatalyst)
import AssetTimeMachineBacktestCore
#endif
import ATMSync
import Foundation
import SwiftData

nonisolated struct ExportPayload: Codable, Sendable {
    let exportedAt: Date
    let categories: [CategoryPayload]
    let items: [ItemPayload]
    let snapshots: [SnapshotPayload]
    let deletions: [DeletionPayload]?
    var syncedPreferences = SyncedPreferences()

    var deletionRecords: [DeletionPayload] {
        deletions ?? []
    }

    nonisolated struct CategoryPayload: Codable, Sendable {
        let id: UUID
        let name: String
        let group: String
        let createdAt: Date
    }

    nonisolated struct ItemPayload: Codable, Sendable {
        let id: UUID
        let name: String
        let note: String
        let iconName: String?
        let valuationMethod: String
        let autoPricedAssetKind: String?
        let quantStrategyProxySymbol: String?
        let sortOrder: Int
        let isActive: Bool
        let createdAt: Date
        let updatedAt: Date
        let categoryID: UUID?
    }

    nonisolated struct SnapshotPayload: Codable, Sendable {
        let id: UUID
        let date: Date
        let note: String
        let createdAt: Date
        let updatedAt: Date
        let goldAnchorPriceCNY: Double?
        let goldAnchorPriceDate: Date?
        let btcAnchorPriceUSD: Double?
        let btcAnchorPriceDate: Date?
        let nasdaqAnchorPriceUSD: Double?
        let nasdaqAnchorPriceDate: Date?
        let usdPerCNY: Double?
        let usdPerCNYDate: Date?
        let marketAnchorsUpdatedAt: Date?
        let entries: [EntryPayload]
    }

    nonisolated struct EntryPayload: Codable, Sendable {
        let id: UUID
        let amount: Double?
        let quantity: Double?
        let unitPrice: Double?
        let note: String
        let createdAt: Date
        let updatedAt: Date
        let itemID: UUID?
        var inheritedFromEntryID: UUID? = nil
        var amountEditedAt: TimeInterval? = nil
        var quantityEditedAt: TimeInterval? = nil
        var unitPriceEditedAt: TimeInterval? = nil
        var noteEditedAt: TimeInterval? = nil
    }

    nonisolated struct DeletionPayload: Codable, Sendable {
        let entityID: UUID
        let entityKind: String
        let deletedAt: Date
        var snapshotDate: Date? = nil
        var itemID: UUID? = nil
    }
}

// Backups and cloud headers share flat preference keys. Keep older exports readable
// and avoid introducing a nested "syncedPreferences" object for older clients.
nonisolated extension ExportPayload {
    private enum CodingKeys: String, CodingKey {
        case exportedAt, categories, items, snapshots, deletions
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        exportedAt = try fields.decode(Date.self, forKey: .exportedAt)
        categories = try fields.decode([CategoryPayload].self, forKey: .categories)
        items = try fields.decode([ItemPayload].self, forKey: .items)
        snapshots = try fields.decode([SnapshotPayload].self, forKey: .snapshots)
        deletions = try fields.decodeIfPresent([DeletionPayload].self, forKey: .deletions)
        syncedPreferences = try SyncedPreferences(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(exportedAt, forKey: .exportedAt)
        try fields.encode(categories, forKey: .categories)
        try fields.encode(items, forKey: .items)
        try fields.encode(snapshots, forKey: .snapshots)
        try fields.encodeIfPresent(deletions, forKey: .deletions)
        try syncedPreferences.encode(to: encoder)
    }
}

nonisolated struct VersionedExportPayload: Sendable {
    let payload: ExportPayload
    let storeRevision: UInt64
}

nonisolated enum ImportExportConsistencyError: Error, Sendable {
    case storeChanged
}

nonisolated enum SyncPayloadWork {
    static func detached<Value: Sendable>(
        priority: TaskPriority = .utility,
        operation: @escaping @Sendable () throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()

        let task = Task.detached(priority: priority) {
            try Task.checkCancellation()
            let value = try operation()
            try Task.checkCancellation()
            return value
        }

        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }
}

@ModelActor
actor CloudExportProjectionStore {
    private static let cancellationCheckInterval = 128
    private static let fetchBatchSize = 128

    func exportPayload() throws -> ExportPayload {
        var result: ExportPayload?

        // The caller compares a synchronous global save revision before and after
        // this materialization, discarding the payload if another context commits.
        do {
            try Task.checkCancellation()
            let categories = try modelContext.fetch(FetchDescriptor<AssetCategory>())
            let items = try modelContext.fetch(FetchDescriptor<AssetItem>())
            let tombstones = try modelContext.fetch(FetchDescriptor<SyncDeletionTombstone>())

            var categoryPayloads: [ExportPayload.CategoryPayload] = []
            categoryPayloads.reserveCapacity(categories.count)
            for (index, category) in categories.enumerated() {
                categoryPayloads.append(.init(
                    id: category.id,
                    name: category.name,
                    group: category.group.rawValue,
                    createdAt: category.createdAt
                ))
                try checkCancellation(afterProcessing: index + 1)
            }

            var itemPayloads: [ExportPayload.ItemPayload] = []
            itemPayloads.reserveCapacity(items.count)
            for (index, item) in items.enumerated() {
                itemPayloads.append(.init(
                    id: item.id,
                    name: item.name,
                    note: item.note,
                    iconName: ((item.iconName ?? "").isEmpty ? nil : item.iconName),
                    valuationMethod: item.valuationMethod.rawValue,
                    autoPricedAssetKind: item.marketAssetSymbol,
                    quantStrategyProxySymbol: item.quantStrategyProxySymbol,
                    sortOrder: item.sortOrder,
                    isActive: item.isActive,
                    createdAt: item.createdAt,
                    updatedAt: item.updatedAt,
                    categoryID: item.category?.id
                ))
                try checkCancellation(afterProcessing: index + 1)
            }

            var entryPayloadsBySnapshotID: [UUID: [ExportPayload.EntryPayload]] = [:]
            var entryOffset = 0
            while true {
                try Task.checkCancellation()
                var descriptor = FetchDescriptor<AssetEntry>(sortBy: [SortDescriptor(\AssetEntry.id)])
                descriptor.fetchLimit = Self.fetchBatchSize
                descriptor.fetchOffset = entryOffset
                let batch = try autoreleasepool { () throws -> (Int, [(UUID, ExportPayload.EntryPayload)]) in
                    let context = ModelContext(modelContainer)
                    let entries = try context.fetch(descriptor)
                    return (entries.count, entries.compactMap { entry in
                        guard let snapshotID = entry.snapshot?.id else { return nil }
                        return (snapshotID, .init(
                            id: entry.id,
                            amount: entry.amount,
                            quantity: entry.quantity,
                            unitPrice: entry.unitPrice,
                            note: entry.note,
                            createdAt: entry.createdAt,
                            updatedAt: entry.updatedAt,
                            itemID: entry.item?.id,
                            inheritedFromEntryID: entry.inheritedFromEntryID,
                            amountEditedAt: entry.amountEditedAt,
                            quantityEditedAt: entry.quantityEditedAt,
                            unitPriceEditedAt: entry.unitPriceEditedAt,
                            noteEditedAt: entry.noteEditedAt
                        ))
                    })
                }
                for (snapshotID, entry) in batch.1 {
                    entryPayloadsBySnapshotID[snapshotID, default: []].append(entry)
                }
                entryOffset += Self.fetchBatchSize
                if batch.0 < Self.fetchBatchSize { break }
            }

            var snapshotPayloads: [ExportPayload.SnapshotPayload] = []
            var snapshotOffset = 0
            while true {
                try Task.checkCancellation()
                var descriptor = FetchDescriptor<AssetSnapshot>(sortBy: [SortDescriptor(\AssetSnapshot.id)])
                descriptor.fetchLimit = Self.fetchBatchSize
                descriptor.fetchOffset = snapshotOffset
                let batch = try autoreleasepool { () throws -> [ExportPayload.SnapshotPayload] in
                    let context = ModelContext(modelContainer)
                    return try context.fetch(descriptor).map { snapshot in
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
                            entries: entryPayloadsBySnapshotID.removeValue(forKey: snapshot.id) ?? []
                        )
                    }
                }
                snapshotPayloads.append(contentsOf: batch)
                snapshotOffset += Self.fetchBatchSize
                if batch.count < Self.fetchBatchSize { break }
            }

            var deletionPayloads: [ExportPayload.DeletionPayload] = []
            deletionPayloads.reserveCapacity(tombstones.count)
            for (index, tombstone) in tombstones.enumerated() {
                if let entityKind = tombstone.entityKind {
                    deletionPayloads.append(.init(
                        entityID: tombstone.entityID,
                        entityKind: entityKind.rawValue,
                        deletedAt: tombstone.deletedAt,
                        snapshotDate: tombstone.snapshotDate, itemID: tombstone.itemID
                    ))
                }
                try checkCancellation(afterProcessing: index + 1)
            }

            try Task.checkCancellation()
            result = ExportPayload(
                exportedAt: .now,
                categories: categoryPayloads,
                items: itemPayloads,
                snapshots: snapshotPayloads,
                deletions: deletionPayloads,
                syncedPreferences: MonthlyExpenseSyncStore.currentPreferences()
            )
        }

        guard let result else { throw CancellationError() }
        return result
    }

    private func checkCancellation(afterProcessing count: Int) throws {
        if count.isMultiple(of: Self.cancellationCheckInterval) {
            try Task.checkCancellation()
        }
    }
}

nonisolated enum ImportPayloadValidationError: Error, Sendable {
    case duplicateCategory
    case duplicateItem
    case duplicateSnapshot
    case duplicateEntry
    case duplicateItemReference
    case unknownCategoryReference
    case unknownItemReference
}

nonisolated enum ImportPayloadPreparer {
    private static let cancellationCheckInterval = 256

    static func prepare(_ rawPayload: ExportPayload, checksCancellation: Bool) throws -> ExportPayload {
        try checkCancellation(if: checksCancellation)
        let payload = SyncMergeService.payloadApplyingDeletions(rawPayload)
        try checkCancellation(if: checksCancellation)
        try validate(payload, checksCancellation: checksCancellation)
        try checkCancellation(if: checksCancellation)
        return payload
    }

    private static func validate(_ payload: ExportPayload, checksCancellation: Bool) throws {
        var categoryIDs: Set<UUID> = []
        categoryIDs.reserveCapacity(payload.categories.count)
        for (index, category) in payload.categories.enumerated() {
            guard categoryIDs.insert(category.id).inserted else {
                throw ImportPayloadValidationError.duplicateCategory
            }
            try checkCancellation(afterProcessing: index + 1, if: checksCancellation)
        }

        var itemIDs: Set<UUID> = []
        itemIDs.reserveCapacity(payload.items.count)
        for (index, item) in payload.items.enumerated() {
            guard itemIDs.insert(item.id).inserted else {
                throw ImportPayloadValidationError.duplicateItem
            }
            if let categoryID = item.categoryID, !categoryIDs.contains(categoryID) {
                throw ImportPayloadValidationError.unknownCategoryReference
            }
            try checkCancellation(afterProcessing: index + 1, if: checksCancellation)
        }

        var snapshotIDs: Set<UUID> = []
        snapshotIDs.reserveCapacity(payload.snapshots.count)
        var entryIDs: Set<UUID> = []
        entryIDs.reserveCapacity(payload.snapshots.reduce(into: 0) { $0 += $1.entries.count })
        var processedEntryCount = 0

        for (snapshotIndex, snapshot) in payload.snapshots.enumerated() {
            guard snapshotIDs.insert(snapshot.id).inserted else {
                throw ImportPayloadValidationError.duplicateSnapshot
            }

            var referencedItemIDs: Set<UUID> = []
            referencedItemIDs.reserveCapacity(snapshot.entries.count)
            for entry in snapshot.entries {
                guard entryIDs.insert(entry.id).inserted else {
                    throw ImportPayloadValidationError.duplicateEntry
                }
                if let itemID = entry.itemID {
                    guard itemIDs.contains(itemID) else {
                        throw ImportPayloadValidationError.unknownItemReference
                    }
                    guard referencedItemIDs.insert(itemID).inserted else {
                        throw ImportPayloadValidationError.duplicateItemReference
                    }
                }
                processedEntryCount += 1
                try checkCancellation(afterProcessing: processedEntryCount, if: checksCancellation)
            }
            try checkCancellation(afterProcessing: snapshotIndex + 1, if: checksCancellation)
        }
    }

    private static func checkCancellation(afterProcessing count: Int? = nil, if enabled: Bool) throws {
        guard enabled else { return }
        if let count, !count.isMultiple(of: cancellationCheckInterval) {
            return
        }
        try Task.checkCancellation()
    }
}

