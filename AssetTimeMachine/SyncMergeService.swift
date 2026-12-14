#if !os(macOS) || targetEnvironment(macCatalyst)
import AssetTimeMachineBacktestCore
#endif
import ATMSync
import Foundation
import SwiftData

nonisolated enum SyncMergeService {
    nonisolated struct InheritedRebaseResult: Sendable {
        let payload: ExportPayload
        let changedSnapshotIDs: Set<UUID>
    }

    /// Rebase only copies proven against a real earlier version, before any
    /// source is updated. Retaining those edges lets offline chains follow once.
    static func rebasedInheritance(in payload: ExportPayload, provenBy: [ExportPayload]) -> InheritedRebaseResult {
        typealias Row = (snapshot: Int, entry: Int, date: Date, value: ExportPayload.EntryPayload)
        let automaticItems = automaticPriceItemIDs(in: [payload] + provenBy)
        let liveIDs = Set(payloadApplyingDeletions(payload).snapshots.flatMap(\.entries).map(\.id))
        var grouped: [UUID: [Row]] = [:]
        for (snapshotIndex, snapshot) in payload.snapshots.enumerated() {
            for (entryIndex, entry) in snapshot.entries.enumerated() where liveIDs.contains(entry.id) {
                grouped[entry.id, default: []].append((snapshotIndex, entryIndex, snapshot.date, entry))
            }
        }
        // Ambiguous duplicate IDs cannot establish a safe copy edge.
        let rows = grouped.compactMapValues { $0.count == 1 ? $0.first : nil }
        var versions: [UUID: [(date: Date, entry: ExportPayload.EntryPayload)]] = [:]
        for context in [payload] + provenBy {
            let candidates = payloadApplyingDeletions(context).snapshots.flatMap { snapshot in
                snapshot.entries.map { (date: snapshot.date, entry: $0) }
            }
            for (id, candidates) in Dictionary(grouping: candidates, by: { $0.entry.id }) where candidates.count == 1 {
                versions[id, default: []].append(candidates[0])
            }
        }
        func sameCopy(_ left: ExportPayload.EntryPayload, _ right: ExportPayload.EntryPayload, automatic: Bool) -> Bool {
            left.amount == right.amount && left.quantity == right.quantity && left.note == right.note
                && left.amountEditedAt == right.amountEditedAt && left.quantityEditedAt == right.quantityEditedAt
                && left.noteEditedAt == right.noteEditedAt
                && (automatic || (left.unitPrice == right.unitPrice && left.unitPriceEditedAt == right.unitPriceEditedAt))
        }
        // Malformed provenance must not become a partially accepted cycle merely
        // because one of its edges happens to point to an earlier day.
        var invalidAncestry: Set<UUID> = [], visited: Set<UUID> = []
        for id in rows.keys {
            var path: [UUID] = [], positions: [UUID: Int] = [:], cursor: UUID? = id
            while let id = cursor, let row = rows[id] {
                if invalidAncestry.contains(id) || positions[id] != nil {
                    invalidAncestry.formUnion(path); break
                }
                if visited.contains(id) { break }
                positions[id] = path.count; path.append(id)
                cursor = row.value.inheritedFromEntryID
            }
            visited.formUnion(path)
        }
        var edges: [UUID: UUID] = [:]
        for (id, row) in rows {
            guard !invalidAncestry.contains(id), let sourceID = row.value.inheritedFromEntryID,
                  !invalidAncestry.contains(sourceID), let source = rows[sourceID], source.date < row.date,
                  let itemID = row.value.itemID, source.value.itemID == itemID else { continue }
            let automatic = automaticItems.contains(itemID)
            if versions[sourceID, default: []].contains(where: {
                $0.date < row.date && $0.entry.itemID == itemID && sameCopy(row.value, $0.entry, automatic: automatic)
            }) { edges[id] = sourceID }
        }
        var entries = payload.snapshots.map(\.entries), changed: Set<UUID> = []
        for (id, row) in rows.sorted(by: {
            $0.value.date == $1.value.date ? $0.key.uuidString < $1.key.uuidString : $0.value.date < $1.value.date
        }) {
            guard let sourceID = edges[id], let location = rows[sourceID] else { continue }
            let source = entries[location.snapshot][location.entry], entry = entries[row.snapshot][row.entry]
            let automatic = entry.itemID.map { automaticItems.contains($0) } == true
            guard !sameCopy(entry, source, automatic: automatic) else { continue }
            entries[row.snapshot][row.entry] = .init(id: entry.id, amount: source.amount, quantity: source.quantity,
                unitPrice: automatic ? entry.unitPrice : source.unitPrice, note: source.note,
                createdAt: entry.createdAt, updatedAt: max(entry.updatedAt, source.updatedAt, payload.exportedAt), itemID: entry.itemID,
                inheritedFromEntryID: entry.inheritedFromEntryID, amountEditedAt: source.amountEditedAt,
                quantityEditedAt: source.quantityEditedAt,
                unitPriceEditedAt: automatic ? entry.unitPriceEditedAt : source.unitPriceEditedAt,
                noteEditedAt: source.noteEditedAt)
            changed.insert(payload.snapshots[row.snapshot].id)
        }
        guard !changed.isEmpty else { return .init(payload: payload, changedSnapshotIDs: []) }
        let snapshots = payload.snapshots.enumerated().map { index, snapshot in
            guard changed.contains(snapshot.id) else { return snapshot }
            return ExportPayload.SnapshotPayload(id: snapshot.id, date: snapshot.date, note: snapshot.note,
                createdAt: snapshot.createdAt, updatedAt: max(snapshot.updatedAt, entries[index].map(\.updatedAt).max() ?? snapshot.updatedAt),
                goldAnchorPriceCNY: snapshot.goldAnchorPriceCNY, goldAnchorPriceDate: snapshot.goldAnchorPriceDate,
                btcAnchorPriceUSD: snapshot.btcAnchorPriceUSD, btcAnchorPriceDate: snapshot.btcAnchorPriceDate,
                nasdaqAnchorPriceUSD: snapshot.nasdaqAnchorPriceUSD, nasdaqAnchorPriceDate: snapshot.nasdaqAnchorPriceDate,
                usdPerCNY: snapshot.usdPerCNY, usdPerCNYDate: snapshot.usdPerCNYDate,
                marketAnchorsUpdatedAt: snapshot.marketAnchorsUpdatedAt, entries: entries[index])
        }
        return .init(payload: .init(exportedAt: payload.exportedAt, categories: payload.categories, items: payload.items,
                                   snapshots: snapshots, deletions: payload.deletions,
                                   syncedPreferences: payload.syncedPreferences), changedSnapshotIDs: changed)
    }

    static func mergeSyncedPreferences(
        local: SyncedPreferences,
        remote: SyncedPreferences,
        baseline: SyncedPreferences? = nil
    ) -> SyncedPreferences {
        SyncedPreferencesMerge.merge(local: local, remote: remote, baseline: baseline)
    }

    static func mergedPayload(local: ExportPayload, remote: ExportPayload, baseline: ExportPayload? = nil) -> ExportPayload {
        let localNormalized = normalized(local)
        let remoteNormalized = normalized(remote)
        let deletions = mergeDeletions(
            local: localNormalized.deletionRecords,
            remote: remoteNormalized.deletionRecords
        )

        let categories = mergeCategories(local: localNormalized.categories, remote: remoteNormalized.categories, baseline: baseline?.categories)
        let items = mergeByUpdatedAt(local: localNormalized.items, remote: remoteNormalized.items, baseline: baseline?.items, id: \.id, updatedAt: \.updatedAt)
        let snapshots = mergeSnapshots(local: localNormalized.snapshots, remote: remoteNormalized.snapshots, baseline: baseline?.snapshots)
        let mergedPrefs = mergeSyncedPreferences(
            local: localNormalized.syncedPreferences,
            remote: remoteNormalized.syncedPreferences,
            baseline: baseline?.syncedPreferences
        )

        return normalized(payloadApplyingDeletions(ExportPayload(
            exportedAt: max(local.exportedAt, remote.exportedAt, Date()),
            categories: categories,
            items: items,
            snapshots: snapshots,
            deletions: deletions,
            syncedPreferences: mergedPrefs
        )))
    }

    enum Conflict: LocalizedError {
        case divergentEdits
        var errorDescription: String? {
            "同一条数据在两端都有不同修改，已暂停同步以保留两端数据。请核对后选择恢复云端，或导出本机数据。"
        }
    }

    enum EntryField: String, Codable, Sendable { case amount, quantity, unitPrice, note }
    enum EntryChoice: String, Codable, Sendable { case local, remote }

    nonisolated struct EntryConflict: Identifiable, Sendable {
        let entryID: UUID
        let itemID: UUID?
        let date: Date
        let field: EntryField
        let localValue: Data
        let remoteValue: Data
        var id: String { entryID.uuidString + ":" + field.rawValue }
    }

    nonisolated struct EntryConflicts: LocalizedError, Sendable {
        let conflicts: [EntryConflict]
        var errorDescription: String? { Conflict.divergentEdits.errorDescription }
    }

    nonisolated struct EntryReviewResult: Sendable {
        // A diagnostic traversal can contain provisional values. Never expose a
        // candidate until every conflicting field has an explicit choice.
        let payload: ExportPayload?
        let conflicts: [EntryConflict]
    }

    nonisolated private final class EntryReviewContext {
        let choices: [String: EntryChoice]
        var conflicts: [EntryConflict] = []
        var unresolved = false
        init(choices: [String: EntryChoice]) { self.choices = choices }

        func value<T: Equatable & Encodable>(_ local: T, _ remote: T, _ baseline: T?,
            entry: ExportPayload.EntryPayload, date: Date, field: EntryField) throws -> T {
            do { return try mergeValue(local, remote, baseline) }
            catch Conflict.divergentEdits {
                let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
                let conflict = EntryConflict(entryID: entry.id, itemID: entry.itemID, date: date,
                    field: field, localValue: try encoder.encode(local), remoteValue: try encoder.encode(remote))
                conflicts.append(conflict)
                switch choices[conflict.id] {
                case .local: return local
                case .remote: return remote
                case nil: unresolved = true; return local
                }
            }
        }
    }

    /// Equal records on both replicas are evidence of shared history even when
    /// an older client has lost its local baseline. Never infer an edited value.
    static func sharedHistoryBaseline(local: ExportPayload, remote: ExportPayload) -> ExportPayload? {
        func common<T: Encodable, ID: Hashable>(_ left: [T], _ right: [T], id: KeyPath<T, ID>) -> [T] {
            let others = keyedByID(right, id: id)
            return left.filter { value in
                others[value[keyPath: id]].map { sameSemanticContent(value, $0) } == true
            }
        }
        let empty = ExportPayload(exportedAt: .now, categories: [], items: [], snapshots: [], deletions: [])
        let automaticItems = automaticPriceItemIDs(local: local, remote: remote, baseline: empty)
        let remoteSnapshots = keyedByID(remote.snapshots, id: \.id)
        let snapshots = local.snapshots.filter { snapshot in
            remoteSnapshots[snapshot.id].map { sameUserSnapshot(snapshot, $0, automaticItems: automaticItems) } == true
        }
        guard snapshots.contains(where: { !$0.entries.isEmpty }) else { return nil }
        let deletions = local.deletionRecords.filter { left in
            remote.deletionRecords.contains { right in
                left.entityID == right.entityID && left.entityKind == right.entityKind
                    && sameSemanticContent(left, right)
            }
        }
        return .init(exportedAt: .now,
            categories: common(local.categories, remote.categories, id: \.id),
            items: common(local.items, remote.items, id: \.id),
            snapshots: snapshots, deletions: deletions,
            syncedPreferences: local.syncedPreferences == remote.syncedPreferences ? local.syncedPreferences : .init())
    }

    static func reviewedPayload(local: ExportPayload, remote: ExportPayload, baseline: ExportPayload,
        choices: [String: EntryChoice] = [:]) throws -> EntryReviewResult {
        let review = EntryReviewContext(choices: choices)
        let payload = try reconciledPayload(local: local, remote: remote, baseline: baseline, entryReview: review)
        guard Set(choices.keys).isSubset(of: Set(review.conflicts.map(\.id))) else { throw Conflict.divergentEdits }
        let conflicts = review.conflicts.sorted {
            if $0.date != $1.date { return $0.date < $1.date }
            return $0.id < $1.id
        }
        return EntryReviewResult(payload: review.unresolved ? nil : payload, conflicts: conflicts)
    }

    static func reconciledPayload(local: ExportPayload, remote: ExportPayload, baseline: ExportPayload) throws -> ExportPayload {
        try reconciledPayload(local: local, remote: remote, baseline: baseline, entryReview: nil)
    }

    private static func reconciledPayload(local: ExportPayload, remote: ExportPayload, baseline: ExportPayload,
        entryReview: EntryReviewContext?) throws -> ExportPayload {
        // Snapshot/day and account/day are logical records. Independently created
        // UUIDs must not double balances; preserve existing intra-device duplicates.
        let (local, remote, baseline) = alignedRecords(local: local, remote: remote, baseline: baseline)
        guard unresolvedDeletionIdentities(in: local, knownBy: [baseline]).isEmpty,
              unresolvedDeletionIdentities(in: remote, knownBy: [baseline]).isEmpty else { throw Conflict.divergentEdits }
        // Agreement is already a common ancestor, including legacy duplicate rows.
        // An older baseline must not turn identical replicas into a false conflict.
        if isSameContent(local, remote) {
            return normalized(rebasedInheritance(in: payloadApplyingDeletions(remote), provenBy: [local, remote, baseline]).payload)
        }
        let automaticItems = automaticPriceItemIDs(local: local, remote: remote, baseline: baseline)
        let localInheritance = inheritedEntries(in: local, automaticItems: automaticItems)
        let remoteInheritance = inheritedEntries(in: remote, automaticItems: automaticItems)
        let baselineEntries = keyedByID(baseline.snapshots.flatMap(\.entries), id: \.id)
        let categories = try reconcileRecords(local.categories, remote.categories, baseline.categories, id: \.id) { l, r, b in
            ExportPayload.CategoryPayload(id: l.id,
                name: try mergeValue(l.name, r.name, b.map { $0.name }),
                group: try mergeValue(l.group, r.group, b.map { $0.group }),
                createdAt: min(l.createdAt, r.createdAt))
        }
        let items = try reconcileRecords(local.items, remote.items, baseline.items, id: \.id, merge: reconcileItem)
        let snapshots = try reconcileRecords(local.snapshots, remote.snapshots, baseline.snapshots, id: \.id,
            excluding: ["marketAnchorsUpdatedAt"]) { l, r, b in
            try reconcileSnapshot(l, r, b, automaticItems: automaticItems,
                localInheritance: localInheritance, remoteInheritance: remoteInheritance, baselineEntries: baselineEntries,
                entryReview: entryReview)
        }
        let remotes = keyedByID(remote.snapshots, id: \.id), bases = keyedByID(baseline.snapshots, id: \.id)
        // Different UUIDs do not make two entries for the same account/day safe
        // to add together. Preserve legacy duplicates but stop newly introduced ones.
        let calendar = Calendar.current
        let baselineDays = Dictionary(grouping: baseline.snapshots, by: { calendar.startOfDay(for: $0.date) })
        let combinedSnapshots = keyedByID(local.snapshots + remote.snapshots, id: \.id)
        for (day, snapshots) in Dictionary(grouping: Array(combinedSnapshots.values), by: { calendar.startOfDay(for: $0.date) }) {
            if snapshots.count > max(baselineDays[day]?.count ?? 0, 1) { throw Conflict.divergentEdits }
        }
        for snapshot in local.snapshots {
            guard let other = remotes[snapshot.id] else { continue }
            let priorEntries = bases[snapshot.id]?.entries ?? []
            let priorCounts = Dictionary(grouping: priorEntries.filter { $0.itemID != nil }, by: { $0.itemID! })
            let union = keyedByID(snapshot.entries + other.entries, id: \.id)
            for (itemID, entries) in Dictionary(grouping: Array(union.values).filter { $0.itemID != nil }, by: { $0.itemID! }) {
                if entries.count > max(priorCounts[itemID]?.count ?? 0, 1) { throw Conflict.divergentEdits }
            }
        }
        func checkDeletedEdits(deleting: ExportPayload, other: ExportPayload) throws {
            let priorItems = keyedByID(baseline.items, id: \.id)
            let priorEntries = keyedByID(baseline.snapshots.flatMap(\.entries), id: \.id)
            for deletion in deleting.deletionRecords {
                switch SyncDeletedEntityKind(rawValue: deletion.entityKind) {
                case .category:
                    if let value = other.categories.first(where: { $0.id == deletion.entityID }) {
                        guard let prior = baseline.categories.first(where: { $0.id == deletion.entityID }),
                              sameSemanticContent(prior, value) else { throw Conflict.divergentEdits }
                    }
                    for item in other.items where item.categoryID == deletion.entityID {
                        guard let prior = priorItems[item.id], sameSemanticContent(prior, item) else { throw Conflict.divergentEdits }
                        for entry in other.snapshots.flatMap(\.entries) where entry.itemID == item.id {
                            guard let prior = priorEntries[entry.id], sameUserEntry(prior, entry, automaticItems: automaticItems) else { throw Conflict.divergentEdits }
                        }
                    }
                case .item:
                    if let value = other.items.first(where: { $0.id == deletion.entityID }) {
                        guard let prior = priorItems[value.id], sameSemanticContent(prior, value) else { throw Conflict.divergentEdits }
                    }
                    for entry in other.snapshots.flatMap(\.entries) where entry.itemID == deletion.entityID {
                        guard let prior = priorEntries[entry.id], sameUserEntry(prior, entry, automaticItems: automaticItems) else { throw Conflict.divergentEdits }
                    }
                case .snapshot:
                    if let value = other.snapshots.first(where: { $0.id == deletion.entityID }) {
                        guard let prior = bases[value.id], sameUserSnapshot(prior, value, automaticItems: automaticItems) else { throw Conflict.divergentEdits }
                    }
                case .entry:
                    if let value = other.snapshots.flatMap(\.entries).first(where: { $0.id == deletion.entityID }) {
                        guard let prior = priorEntries[value.id], sameUserEntry(prior, value, automaticItems: automaticItems) else { throw Conflict.divergentEdits }
                    }
                case nil: break
                }
            }
        }
        try checkDeletedEdits(deleting: local, other: remote)
        try checkDeletedEdits(deleting: remote, other: local)
        let mergedPrefs = mergeSyncedPreferences(
            local: local.syncedPreferences,
            remote: remote.syncedPreferences,
            baseline: baseline.syncedPreferences
        )
        let payload = payloadApplyingDeletions(ExportPayload(
            exportedAt: max(local.exportedAt, remote.exportedAt), categories: categories,
            items: items, snapshots: snapshots,
            deletions: mergeDeletions(local: local.deletionRecords, remote: remote.deletionRecords),
            syncedPreferences: mergedPrefs))
        return normalized(rebasedInheritance(in: payload, provenBy: [local, remote, baseline]).payload)
    }

    /// A common ancestor allows independent fields to merge without a device-clock
    /// winner. A divergent user value still requires a choice; never discard it.
    private static func mergeValue<T: Equatable>(_ local: T, _ remote: T, _ baseline: T?) throws -> T {
        if local == remote { return local }
        if let baseline {
            if local == baseline { return remote }
            if remote == baseline { return local }
        }
        throw Conflict.divergentEdits
    }

    private static func reconcileRecords<T: Encodable, ID: Hashable>(_ local: [T], _ remote: [T], _ baseline: [T],
        id: KeyPath<T, ID>, excluding: Set<String> = [], merge: (T, T, T?) throws -> T) throws -> [T] {
        let locals = keyedByID(local, id: id), remotes = keyedByID(remote, id: id), bases = keyedByID(baseline, id: id)
        return try Set(locals.keys).union(remotes.keys).map { key in
            if let left = locals[key], let right = remotes[key] {
                let result = try merge(left, right, bases[key])
                // Reuse the matching side's metadata. A stale device's later clock
                // must not turn a pure pull into an otherwise unnecessary upload.
                if sameSemanticContent(result, right, excluding: excluding) { return right }
                if sameSemanticContent(result, left, excluding: excluding) { return left }
                return result
            }
            return locals[key] ?? remotes[key]!
        }
    }

    private static func reconcileItem(_ l: ExportPayload.ItemPayload, _ r: ExportPayload.ItemPayload,
        _ b: ExportPayload.ItemPayload?) throws -> ExportPayload.ItemPayload {
        // The valuation mode and market binding form one setting, not two independent fields.
        let valuation = try mergeValue([l.valuationMethod, l.autoPricedAssetKind],
            [r.valuationMethod, r.autoPricedAssetKind], b.map { [$0.valuationMethod, $0.autoPricedAssetKind] })
        return .init(id: l.id,
            name: try mergeValue(l.name, r.name, b.map { $0.name }),
            note: try mergeValue(l.note, r.note, b.map { $0.note }),
            iconName: try mergeValue(l.iconName, r.iconName, b.map { $0.iconName }),
            valuationMethod: valuation[0]!, autoPricedAssetKind: valuation[1],
            quantStrategyProxySymbol: try mergeValue(l.quantStrategyProxySymbol, r.quantStrategyProxySymbol, b.map { $0.quantStrategyProxySymbol }),
            sortOrder: try mergeValue(l.sortOrder, r.sortOrder, b.map { $0.sortOrder }),
            isActive: try mergeValue(l.isActive, r.isActive, b.map { $0.isActive }),
            createdAt: min(l.createdAt, r.createdAt), updatedAt: max(l.updatedAt, r.updatedAt),
            categoryID: try mergeValue(l.categoryID, r.categoryID, b.map { $0.categoryID }))
    }

    private static func automaticPriceItemIDs(local: ExportPayload, remote: ExportPayload, baseline: ExportPayload) -> Set<UUID> {
        automaticPriceItemIDs(in: [local, remote, baseline])
    }

    private static func automaticPriceItemIDs(in payloads: [ExportPayload]) -> Set<UUID> {
        let groups = Dictionary(grouping: payloads.flatMap(\.items), by: \.id)
        return Set(groups.compactMap { id, versions in
            guard let first = versions.first, first.valuationMethod == "quantityAndUnitPrice",
                  let symbol = first.autoPricedAssetKind, !symbol.isEmpty,
                  versions.allSatisfy({ $0.valuationMethod == first.valuationMethod && $0.autoPricedAssetKind == symbol }) else { return nil }
            return id
        })
    }

    private static let anchorFields: Set<String> = ["goldAnchorPriceCNY", "goldAnchorPriceDate",
        "btcAnchorPriceUSD", "btcAnchorPriceDate", "nasdaqAnchorPriceUSD", "nasdaqAnchorPriceDate",
        "usdPerCNY", "usdPerCNYDate", "marketAnchorsUpdatedAt"]

    private static func sameUserEntry(_ l: ExportPayload.EntryPayload, _ r: ExportPayload.EntryPayload,
        automaticItems: Set<UUID>) -> Bool {
        let derivedPrice = l.itemID == r.itemID && l.itemID.map { automaticItems.contains($0) } == true
        var excluded: Set<String> = ["inheritedFromEntryID", "amountEditedAt", "quantityEditedAt", "unitPriceEditedAt", "noteEditedAt"]
        if derivedPrice { excluded.insert("unitPrice") }
        return sameSemanticContent(l, r, excluding: excluded)
    }

    private static func sameUserSnapshot(_ l: ExportPayload.SnapshotPayload, _ r: ExportPayload.SnapshotPayload,
        automaticItems: Set<UUID>) -> Bool {
        guard sameSemanticContent(l, r, excluding: anchorFields.union(["entries"])) else { return false }
        let right = keyedByID(r.entries, id: \.id)
        return l.entries.count == r.entries.count && l.entries.allSatisfy { entry in
            right[entry.id].map { sameUserEntry(entry, $0, automaticItems: automaticItems) } == true
        }
    }

    /// A marker alone is not permission to overwrite a balance. Verify the copied
    /// user values against its actual earlier source; legacy rows remain unknown.
    private struct InheritedEntrySource {
        let date: Date
        let entryID: UUID
    }

    private static func inheritedEntries(in payload: ExportPayload, automaticItems: Set<UUID>) -> [UUID: InheritedEntrySource] {
        var sources: [UUID: (Date, ExportPayload.EntryPayload)] = [:]
        for snapshot in payload.snapshots {
            for entry in snapshot.entries { sources[entry.id] = (snapshot.date, entry) }
        }
        var inherited: [UUID: InheritedEntrySource] = [:]
        for snapshot in payload.snapshots {
            for entry in snapshot.entries {
                guard let sourceID = entry.inheritedFromEntryID, let (day, source) = sources[sourceID],
                      day < snapshot.date, entry.itemID == source.itemID else { continue }
                var excluded: Set<String> = ["id", "inheritedFromEntryID", "amountEditedAt", "quantityEditedAt", "unitPriceEditedAt", "noteEditedAt"]
                if entry.itemID.map({ automaticItems.contains($0) }) == true { excluded.insert("unitPrice") }
                if sameSemanticContent(entry, source, excluding: excluded) {
                    inherited[entry.id] = .init(date: day, entryID: sourceID)
                }
            }
        }
        // Compare the last confirmed ancestor, not the day an automatic copy was
        // made. Two copies made today can originate from different user edits.
        var originDates: [UUID: Date] = [:]
        for id in inherited.keys {
            var cursor = id
            var path: [UUID] = []
            var origin = Date.distantPast
            while let source = inherited[cursor] {
                if let cached = originDates[cursor] { origin = cached; break }
                path.append(cursor)
                origin = source.date
                cursor = source.entryID
            }
            for entryID in path { originDates[entryID] = origin }
        }
        return inherited.reduce(into: [:]) { result, pair in
            result[pair.key] = InheritedEntrySource(date: originDates[pair.key] ?? pair.value.date,
                entryID: pair.value.entryID)
        }
    }

    private static func inheritedBaselineEntry(
        left: ExportPayload.EntryPayload, right: ExportPayload.EntryPayload,
        localInheritance: [UUID: InheritedEntrySource], remoteInheritance: [UUID: InheritedEntrySource],
        baselineEntries: [UUID: ExportPayload.EntryPayload]
    ) -> ExportPayload.EntryPayload? {
        guard left.itemID == right.itemID,
              localInheritance[left.id] != nil, remoteInheritance[right.id] != nil else { return nil }
        // Follow only verified copy edges. Intermediate offline days need not have
        // reached the cloud, but their common acknowledged source must exist.
        var localAncestors: Set<UUID> = []
        var cursor = localInheritance[left.id]?.entryID
        while let id = cursor, localAncestors.insert(id).inserted {
            cursor = localInheritance[id]?.entryID
        }
        var visited: Set<UUID> = []
        cursor = remoteInheritance[right.id]?.entryID
        while let id = cursor, visited.insert(id).inserted {
            if localAncestors.contains(id), let baseline = baselineEntries[id], baseline.itemID == left.itemID {
                return baseline
            }
            cursor = remoteInheritance[id]?.entryID
        }
        return nil
    }

    private static func reconcileSnapshot(_ l: ExportPayload.SnapshotPayload, _ r: ExportPayload.SnapshotPayload,
        _ b: ExportPayload.SnapshotPayload?, automaticItems: Set<UUID>,
        localInheritance: [UUID: InheritedEntrySource], remoteInheritance: [UUID: InheritedEntrySource],
        baselineEntries: [UUID: ExportPayload.EntryPayload], entryReview: EntryReviewContext?) throws -> ExportPayload.SnapshotPayload {
        let lSnapshotDate = l.date
        let entries = try reconcileRecords(l.entries, r.entries, b?.entries ?? [], id: \.id) { left, right, prior in
            func editClock(_ entry: ExportPayload.EntryPayload, _ field: EntryField) -> TimeInterval? {
                switch field {
                case .amount: return entry.amountEditedAt
                case .quantity: return entry.quantityEditedAt
                case .unitPrice: return entry.unitPriceEditedAt
                case .note: return entry.noteEditedAt
                }
            }
            func value<T: Equatable & Encodable>(_ field: EntryField, _ l: T, _ r: T, _ base: T?, preferred: T? = nil) throws -> T {
                let leftEdit = editClock(left, field), rightEdit = editClock(right, field)
                let leftTracksEdits = [left.amountEditedAt, left.quantityEditedAt, left.unitPriceEditedAt, left.noteEditedAt].contains { $0 != nil }
                let rightTracksEdits = [right.amountEditedAt, right.quantityEditedAt, right.unitPriceEditedAt, right.noteEditedAt].contains { $0 != nil }
                if let leftEdit, let rightEdit, leftEdit != rightEdit { return leftEdit > rightEdit ? l : r }
                if leftEdit != nil && rightEdit == nil && rightTracksEdits { return l }
                if rightEdit != nil && leftEdit == nil && leftTracksEdits { return r }
                do { return try mergeValue(l, r, base) }
                catch Conflict.divergentEdits {
                    if let preferred { return preferred }
                    if let entryReview {
                        return try entryReview.value(l, r, base, entry: left, date: lSnapshotDate, field: field)
                    }
                    throw Conflict.divergentEdits
                }
            }
            let automatic = left.itemID == right.itemID && left.itemID.map { automaticItems.contains($0) } == true
            let leftSource = localInheritance[left.id], rightSource = remoteInheritance[right.id]
            let userBase = prior ?? inheritedBaselineEntry(left: left, right: right,
                localInheritance: localInheritance, remoteInheritance: remoteInheritance, baselineEntries: baselineEntries)
            let userValues: ExportPayload.EntryPayload?
            switch (leftSource, rightSource) {
            case (.some, .none): userValues = right
            case (.none, .some): userValues = left
            case (.some, .some) where userBase != nil: userValues = nil
            case let (a?, b?) where a.date != b.date: userValues = a.date > b.date ? left : right
            default: userValues = nil
            }
            let price: Double?
            if automatic {
                if let prior, left.unitPrice == prior.unitPrice { price = right.unitPrice ?? left.unitPrice }
                else if let prior, right.unitPrice == prior.unitPrice { price = left.unitPrice ?? right.unitPrice }
                else { price = isStrictlyNewer(left.updatedAt, than: right.updatedAt)
                    ? (left.unitPrice ?? right.unitPrice) : (right.unitPrice ?? left.unitPrice) }
            } else { price = try value(.unitPrice, left.unitPrice, right.unitPrice,
                userBase.map { $0.unitPrice }, preferred: userValues.map { $0.unitPrice }) }
            let inheritedSource = userValues?.inheritedFromEntryID
                ?? (leftSource != nil && rightSource != nil ? left.inheritedFromEntryID : nil)
            var mergedEntry = ExportPayload.EntryPayload(id: left.id,
                amount: try value(.amount, left.amount, right.amount, userBase.map { $0.amount }, preferred: userValues.map { $0.amount }),
                quantity: try value(.quantity, left.quantity, right.quantity, userBase.map { $0.quantity }, preferred: userValues.map { $0.quantity }),
                unitPrice: price, note: try value(.note, left.note, right.note, userBase.map { $0.note }, preferred: userValues.map { $0.note }),
                createdAt: min(left.createdAt, right.createdAt), updatedAt: max(left.updatedAt, right.updatedAt),
                itemID: try mergeValue(left.itemID, right.itemID, prior.map { $0.itemID }),
                inheritedFromEntryID: inheritedSource)
            // Preserve only clocks belonging to the value actually selected for
            // each field. Quotes and note edits cannot advance a quantity's clock.
            func clock<T: Equatable>(_ field: EntryField, _ result: T, _ l: T, _ r: T) -> TimeInterval? {
                [result == l ? editClock(left, field) : nil, result == r ? editClock(right, field) : nil]
                    .compactMap { $0 }.max()
            }
            mergedEntry.amountEditedAt = clock(.amount, mergedEntry.amount, left.amount, right.amount)
            mergedEntry.quantityEditedAt = clock(.quantity, mergedEntry.quantity, left.quantity, right.quantity)
            mergedEntry.unitPriceEditedAt = automatic ? nil : clock(.unitPrice, mergedEntry.unitPrice, left.unitPrice, right.unitPrice)
            mergedEntry.noteEditedAt = clock(.note, mergedEntry.note, left.note, right.note)
            return mergedEntry
        }
        // Keep each quote and its date together. Prefer source-date freshness, then
        // refresh time; a partial cache must not erase a populated anchor.
        func quote(_ value: KeyPath<ExportPayload.SnapshotPayload, Double?>,
                   _ date: KeyPath<ExportPayload.SnapshotPayload, Date?>) -> (Double?, Date?) {
            if l[keyPath: value] == nil { return (r[keyPath: value], r[keyPath: date]) }
            if r[keyPath: value] == nil { return (l[keyPath: value], l[keyPath: date]) }
            let ld = l[keyPath: date] ?? .distantPast, rd = r[keyPath: date] ?? .distantPast
            let source = ld == rd
                ? (isStrictlyNewer(l.marketAnchorsUpdatedAt ?? l.updatedAt, than: r.marketAnchorsUpdatedAt ?? r.updatedAt) ? l : r)
                : (ld > rd ? l : r)
            return (source[keyPath: value], source[keyPath: date])
        }
        let gold = quote(\.goldAnchorPriceCNY, \.goldAnchorPriceDate)
        let btc = quote(\.btcAnchorPriceUSD, \.btcAnchorPriceDate)
        let nasdaq = quote(\.nasdaqAnchorPriceUSD, \.nasdaqAnchorPriceDate)
        let fx = quote(\.usdPerCNY, \.usdPerCNYDate)
        return .init(id: l.id,
            date: try mergeValue(l.date, r.date, b.map { $0.date }),
            note: try mergeValue(l.note, r.note, b.map { $0.note }),
            createdAt: min(l.createdAt, r.createdAt), updatedAt: max(l.updatedAt, r.updatedAt),
            goldAnchorPriceCNY: gold.0, goldAnchorPriceDate: gold.1,
            btcAnchorPriceUSD: btc.0, btcAnchorPriceDate: btc.1,
            nasdaqAnchorPriceUSD: nasdaq.0, nasdaqAnchorPriceDate: nasdaq.1,
            usdPerCNY: fx.0, usdPerCNYDate: fx.1,
            marketAnchorsUpdatedAt: maxOptional(l.marketAnchorsUpdatedAt, r.marketAnchorsUpdatedAt), entries: entries)
    }

    static func enrichingDeletionIdentities(in payload: ExportPayload, using contexts: [ExportPayload]) -> ExportPayload {
        var days: [UUID: Date] = [:], rows: [UUID: (Date, UUID?)] = [:]
        var identities: [String: ExportPayload.DeletionPayload] = [:]
        for context in contexts + [payload] {
            for deletion in context.deletionRecords where deletion.snapshotDate != nil {
                identities[deletion.entityKind + ":" + deletion.entityID.uuidString] = deletion
            }
            for snapshot in context.snapshots {
                days[snapshot.id] = snapshot.date
                for entry in snapshot.entries { rows[entry.id] = (snapshot.date, entry.itemID) }
            }
        }
        let deletions = payload.deletionRecords.map { original in
            var value = original
            if let known = identities[value.entityKind + ":" + value.entityID.uuidString] {
                value.snapshotDate = value.snapshotDate ?? known.snapshotDate
                value.itemID = value.itemID ?? known.itemID
            }
            if value.entityKind == "snapshot" { value.snapshotDate = value.snapshotDate ?? days[value.entityID] }
            if value.entityKind == "entry", let row = rows[value.entityID] {
                value.snapshotDate = value.snapshotDate ?? row.0
                value.itemID = value.itemID ?? row.1
            }
            return value
        }
        return .init(exportedAt: payload.exportedAt, categories: payload.categories, items: payload.items,
                     snapshots: payload.snapshots, deletions: deletions, syncedPreferences: payload.syncedPreferences)
    }

    /// Previously acknowledged opaque tombstones are harmless to leave untouched.
    /// A new unknown deletion must be hydrated from history before alias merging.
    static func unresolvedDeletionIdentities(in payload: ExportPayload, knownBy contexts: [ExportPayload]) -> Set<UUID> {
        let known = Set(contexts.flatMap(\.deletionRecords).map { $0.entityKind + ":" + $0.entityID.uuidString })
        return Set(payload.deletionRecords.filter {
            ($0.entityKind == "snapshot" || $0.entityKind == "entry") && $0.snapshotDate == nil
                && !known.contains($0.entityKind + ":" + $0.entityID.uuidString)
        }.map(\.entityID))
    }

    private static func alignedRecords(local: ExportPayload, remote: ExportPayload, baseline: ExportPayload)
        -> (ExportPayload, ExportPayload, ExportPayload) {
        let originals = [local, remote, baseline]
        let payloads = originals.map { enrichingDeletionIdentities(in: $0, using: originals) }
        let tombstones = payloads.flatMap(\.deletionRecords)
        let days = payloads.map { Dictionary(grouping: $0.snapshots, by: { Calendar.current.startOfDay(for: $0.date) }) }
        func canAlign(_ versions: [[UUID]], kind: String, deletedIDs: Set<UUID>) -> Bool {
            let ids = Set(versions.flatMap { $0 }).union(deletedIDs)
            for index in payloads.indices {
                let deleted = Set(payloads[index].deletionRecords.filter { $0.entityKind == kind }.map(\.entityID)).intersection(ids)
                if !deleted.isEmpty && versions[index].contains(where: { !deleted.contains($0) }) { return false }
            }
            return true
        }
        var snapshotAliases: [UUID: UUID] = [:], entryAliases: [UUID: UUID] = [:]
        let deletionDays = tombstones.compactMap { $0.snapshotDate.map { Calendar.current.startOfDay(for: $0) } }
        for day in Set(days.flatMap { $0.keys }).union(deletionDays) {
            let dayDeletions = tombstones.filter { $0.snapshotDate.map { Calendar.current.startOfDay(for: $0) } == day }
            let deletedDays = Set(dayDeletions.filter { $0.entityKind == "snapshot" }.map(\.entityID))
            let versions = days.map { $0[day] ?? [] }
            guard versions.allSatisfy({ $0.count <= 1 }) else { continue }
            let snapshots = versions.flatMap { $0 }
            // A delete followed by a new live record on the same side is a new
            // user intent, not an alias. Never apply its old tombstone to the new value.
            // One total order across all replicas prevents identity-only upload loops.
            guard canAlign(versions.map { $0.map(\.id) }, kind: "snapshot", deletedIDs: deletedDays),
                  let canonical = Set(snapshots.map(\.id)).union(deletedDays).min(by: { $0.uuidString < $1.uuidString }) else { continue }
            for id in Set(snapshots.map(\.id)).union(deletedDays) { snapshotAliases[id] = canonical }
            let entries = versions.map { Dictionary(grouping: $0.flatMap(\.entries).filter { $0.itemID != nil }, by: { $0.itemID! }) }
            let deletedItemIDs = dayDeletions.filter { $0.entityKind == "entry" }.compactMap(\.itemID)
            for itemID in Set(entries.flatMap { $0.keys }).union(deletedItemIDs) {
                let deletedRows = Set(dayDeletions.filter { $0.entityKind == "entry" && $0.itemID == itemID }.map(\.entityID))
                let rows = entries.map { $0[itemID] ?? [] }
                guard rows.allSatisfy({ $0.count <= 1 }),
                      canAlign(rows.map { $0.map(\.id) }, kind: "entry", deletedIDs: deletedRows),
                      let canonicalRow = Set(rows.flatMap({ $0 }).map(\.id)).union(deletedRows).min(by: { $0.uuidString < $1.uuidString }) else { continue }
                for id in Set(rows.flatMap({ $0 }).map(\.id)).union(deletedRows) { entryAliases[id] = canonicalRow }
            }
        }
        func aligned(_ payload: ExportPayload) -> ExportPayload {
            let snapshots = payload.snapshots.map { s in
                ExportPayload.SnapshotPayload(id: snapshotAliases[s.id] ?? s.id, date: s.date, note: s.note,
                    createdAt: s.createdAt, updatedAt: s.updatedAt,
                    goldAnchorPriceCNY: s.goldAnchorPriceCNY, goldAnchorPriceDate: s.goldAnchorPriceDate,
                    btcAnchorPriceUSD: s.btcAnchorPriceUSD, btcAnchorPriceDate: s.btcAnchorPriceDate,
                    nasdaqAnchorPriceUSD: s.nasdaqAnchorPriceUSD, nasdaqAnchorPriceDate: s.nasdaqAnchorPriceDate,
                    usdPerCNY: s.usdPerCNY, usdPerCNYDate: s.usdPerCNYDate, marketAnchorsUpdatedAt: s.marketAnchorsUpdatedAt,
                    entries: s.entries.map { e in
                        .init(id: entryAliases[e.id] ?? e.id, amount: e.amount, quantity: e.quantity,
                              unitPrice: e.unitPrice, note: e.note, createdAt: e.createdAt, updatedAt: e.updatedAt, itemID: e.itemID,
                              inheritedFromEntryID: e.inheritedFromEntryID.map { entryAliases[$0] ?? $0 },
                              amountEditedAt: e.amountEditedAt,
                              quantityEditedAt: e.quantityEditedAt,
                              unitPriceEditedAt: e.unitPriceEditedAt,
                              noteEditedAt: e.noteEditedAt)
                    })
            }
            let deletions = payload.deletionRecords.map { d in
                ExportPayload.DeletionPayload(entityID: (d.entityKind == "snapshot" ? snapshotAliases[d.entityID]
                    : (d.entityKind == "entry" ? entryAliases[d.entityID] : nil)) ?? d.entityID,
                    entityKind: d.entityKind, deletedAt: d.deletedAt, snapshotDate: d.snapshotDate, itemID: d.itemID)
            }
            return .init(exportedAt: payload.exportedAt, categories: payload.categories, items: payload.items,
                         snapshots: snapshots, deletions: deletions, syncedPreferences: payload.syncedPreferences)
        }
        return (aligned(payloads[0]), aligned(payloads[1]), aligned(payloads[2]))
    }

    private static func sameSemanticContent<T: Encodable>(_ lhs: T, _ rhs: T, excluding: Set<String> = []) -> Bool {
        func content(_ value: T) -> Data? {
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
            guard let data = try? encoder.encode(value),
                  var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
            for key in excluding.union(["updatedAt", "createdAt"]) { object.removeValue(forKey: key) }
            if let entries = object["entries"] as? [[String: Any]] {
                object["entries"] = entries.sorted { ($0["id"] as? String ?? "") < ($1["id"] as? String ?? "") }
            }
            return try? JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        }
        guard let left = content(lhs), let right = content(rhs) else { return false }
        return left == right
    }

    static func canonicalData(for payload: ExportPayload) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let contentPayload = ExportPayload(
            exportedAt: Date(timeIntervalSince1970: 0),
            categories: payload.categories,
            items: payload.items,
            snapshots: payload.snapshots,
            deletions: payload.deletionRecords,
            syncedPreferences: payload.syncedPreferences
        )
        return try encoder.encode(normalized(contentPayload))
    }

    static func isSameContent(_ lhs: ExportPayload, _ rhs: ExportPayload) -> Bool {
        (try? canonicalData(for: lhs)) == (try? canonicalData(for: rhs))
    }

    /// Binds an explicit choice to user intent, while allowing an automatic quote
    /// refresh during review. Provenance is retained: confirming an unchanged
    /// inherited value is a user action and must invalidate an older review.
    static func userContentData(for payload: ExportPayload) throws -> Data {
        let data = try canonicalData(for: payload)
        var object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let automatic = Set(automaticPriceItemIDs(local: payload, remote: payload, baseline: payload).map(\.uuidString))
        object.removeValue(forKey: "exportedAt")
        func stripDates(_ row: [String: Any]) -> [String: Any] {
            var row = row; row.removeValue(forKey: "createdAt"); row.removeValue(forKey: "updatedAt"); return row
        }
        for collection in ["categories", "items"] {
            object[collection] = (object[collection] as? [[String: Any]] ?? []).map(stripDates)
        }
        object["snapshots"] = (object["snapshots"] as? [[String: Any]] ?? []).map { original in
            var snapshot = stripDates(original)
            for key in anchorFields { snapshot.removeValue(forKey: key) }
            snapshot["entries"] = (snapshot["entries"] as? [[String: Any]] ?? []).map { original in
                var entry = stripDates(original)
                if let itemID = entry["itemID"] as? String, automatic.contains(itemID) { entry.removeValue(forKey: "unitPrice") }
                return entry
            }
            return snapshot
        }
        if var estimate = object["monthlyExpenseEstimate"] as? [String: Any] {
            estimate.removeValue(forKey: "updatedAt")
            object["monthlyExpenseEstimate"] = estimate
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func looksLikeSeedOnly(_ payload: ExportPayload) -> Bool {
        guard payload.snapshots.isEmpty, payload.deletionRecords.isEmpty,
              payload.syncedPreferences.isEmpty else { return false }
        let categoryGroups = Set(payload.categories.map(\.group))
        guard categoryGroups.isSubset(of: [AssetGroup.financial.rawValue, AssetGroup.physical.rawValue, AssetGroup.liability.rawValue]) else {
            return false
        }
        let seedItemNames: Set<String> = [
            "微信", "支付宝", "银行卡", "现金",
            "房产", "车辆", "车位",
            "花呗", "白条", "房贷",
        ]
        let itemNames = Set(payload.items.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) })
        let seedNotes: Set<String> = ["", "默认资金项目，可编辑或删除", "示例项目，可编辑或删除", "默认负债项目，可编辑或删除"]
        return itemNames.isSubset(of: seedItemNames) && payload.categories.count <= 3 && payload.items.count <= seedItemNames.count
            && payload.items.allSatisfy { seedNotes.contains($0.note) && $0.valuationMethod == "directAmount"
                && $0.autoPricedAssetKind == nil && $0.quantStrategyProxySymbol == nil && $0.isActive }
    }

    static func isEmptyUserData(_ payload: ExportPayload) -> Bool {
        payload.snapshots.isEmpty
            && payload.items.isEmpty
            && payload.categories.isEmpty
            && payload.deletionRecords.isEmpty
    }

    static func payloadApplyingDeletions(_ payload: ExportPayload) -> ExportPayload {
        let deletions = mergeDeletions(local: payload.deletionRecords, remote: [])
        let deletionKeys = Set(deletions.compactMap { deletion -> DeletionKey? in
            guard let kind = SyncDeletedEntityKind(rawValue: deletion.entityKind) else { return nil }
            return DeletionKey(kind: kind, entityID: deletion.entityID)
        })

        let categories = payload.categories.filter {
            !deletionKeys.contains(DeletionKey(kind: .category, entityID: $0.id))
        }
        let categoryIDs = Set(categories.map(\.id))
        let items = payload.items.filter { item in
            !deletionKeys.contains(DeletionKey(kind: .item, entityID: item.id))
                && item.categoryID.map { categoryIDs.contains($0) } != false
        }
        let itemIDs = Set(items.map(\.id))
        let snapshots = payload.snapshots.compactMap { snapshot -> ExportPayload.SnapshotPayload? in
            guard !deletionKeys.contains(DeletionKey(kind: .snapshot, entityID: snapshot.id)) else {
                return nil
            }
            let entries = snapshot.entries.filter { entry in
                !deletionKeys.contains(DeletionKey(kind: .entry, entityID: entry.id))
                    && entry.itemID.map { itemIDs.contains($0) } != false
            }
            return ExportPayload.SnapshotPayload(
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
                entries: entries
            )
        }

        return ExportPayload(
            exportedAt: payload.exportedAt,
            categories: categories,
            items: items,
            snapshots: snapshots,
            deletions: deletions,
            syncedPreferences: payload.syncedPreferences
        )
    }

    private static func mergeCategories(local: [ExportPayload.CategoryPayload], remote: [ExportPayload.CategoryPayload], baseline: [ExportPayload.CategoryPayload]?) -> [ExportPayload.CategoryPayload] {
        var merged: [UUID: ExportPayload.CategoryPayload] = [:]
        for category in remote {
            merged[category.id] = category
        }
        let bases = keyedByID(baseline ?? [], id: \.id)
        for category in local {
            if let remoteValue = merged[category.id], let base = bases[category.id],
               sameSemanticContent(category, base) {
                merged[category.id] = remoteValue
            } else { merged[category.id] = category }
        }
        return Array(merged.values)
    }

    private static func mergeSnapshots(local: [ExportPayload.SnapshotPayload], remote: [ExportPayload.SnapshotPayload], baseline: [ExportPayload.SnapshotPayload]?) -> [ExportPayload.SnapshotPayload] {
        let remoteByID = keyedByID(remote, id: \.id)
        let localByID = keyedByID(local, id: \.id)
        let allIDs = Set(remoteByID.keys).union(localByID.keys)
        let baselineByID = keyedByID(baseline ?? [], id: \.id)

        return allIDs.compactMap { id in
            switch (localByID[id], remoteByID[id]) {
            case let (local?, remote?):
                let prior = baselineByID[id]
                let localHeaderUnchanged = prior.map { sameSemanticContent(local, $0, excluding: ["entries"]) } ?? false
                let remoteHeaderUnchanged = prior.map { sameSemanticContent(remote, $0, excluding: ["entries"]) } ?? false
                let base = localHeaderUnchanged ? remote : (remoteHeaderUnchanged ? local
                    : (isStrictlyNewer(local.updatedAt, than: remote.updatedAt) ? local : remote))
                let entries = mergeEntries(local: local.entries, remote: remote.entries, baseline: prior?.entries)
                return ExportPayload.SnapshotPayload(
                    id: base.id,
                    date: base.date,
                    note: base.note,
                    createdAt: min(local.createdAt, remote.createdAt),
                    updatedAt: max(local.updatedAt, remote.updatedAt),
                    goldAnchorPriceCNY: newerOptional(localValue: local.goldAnchorPriceCNY, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.goldAnchorPriceCNY, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    goldAnchorPriceDate: newerOptional(localValue: local.goldAnchorPriceDate, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.goldAnchorPriceDate, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    btcAnchorPriceUSD: newerOptional(localValue: local.btcAnchorPriceUSD, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.btcAnchorPriceUSD, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    btcAnchorPriceDate: newerOptional(localValue: local.btcAnchorPriceDate, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.btcAnchorPriceDate, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    nasdaqAnchorPriceUSD: newerOptional(localValue: local.nasdaqAnchorPriceUSD, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.nasdaqAnchorPriceUSD, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    nasdaqAnchorPriceDate: newerOptional(localValue: local.nasdaqAnchorPriceDate, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.nasdaqAnchorPriceDate, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    usdPerCNY: newerOptional(localValue: local.usdPerCNY, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.usdPerCNY, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    usdPerCNYDate: newerOptional(localValue: local.usdPerCNYDate, localUpdatedAt: local.marketAnchorsUpdatedAt ?? local.updatedAt, remoteValue: remote.usdPerCNYDate, remoteUpdatedAt: remote.marketAnchorsUpdatedAt ?? remote.updatedAt),
                    marketAnchorsUpdatedAt: maxOptional(local.marketAnchorsUpdatedAt, remote.marketAnchorsUpdatedAt),
                    entries: entries
                )
            case let (local?, nil):
                return local
            case let (nil, remote?):
                return remote
            default:
                return nil
            }
        }
    }

    private static func mergeEntries(local: [ExportPayload.EntryPayload], remote: [ExportPayload.EntryPayload], baseline: [ExportPayload.EntryPayload]?) -> [ExportPayload.EntryPayload] {
        mergeByUpdatedAt(local: local, remote: remote, baseline: baseline, id: \.id, updatedAt: \.updatedAt)
    }

    private static func mergeByUpdatedAt<T: Encodable, ID: Hashable>(local: [T], remote: [T], baseline: [T]?, id: KeyPath<T, ID>, updatedAt: KeyPath<T, Date>) -> [T] {
        var merged: [ID: T] = [:]
        for value in remote {
            let key = value[keyPath: id]
            if let existing = merged[key] {
                merged[key] = isStrictlyNewer(value[keyPath: updatedAt], than: existing[keyPath: updatedAt]) ? value : existing
            } else {
                merged[key] = value
            }
        }
        let bases = keyedByID(baseline ?? [], id: id)
        for value in local {
            let key = value[keyPath: id]
            if let existing = merged[key] {
                if let base = bases[key], sameSemanticContent(value, base) {
                    merged[key] = existing
                } else if let base = bases[key], sameSemanticContent(existing, base) {
                    merged[key] = value
                } else {
                    merged[key] = isStrictlyNewer(value[keyPath: updatedAt], than: existing[keyPath: updatedAt]) ? value : existing
                }
            } else {
                merged[key] = value
            }
        }
        return Array(merged.values)
    }

    private static func keyedByID<T, ID: Hashable>(_ values: [T], id: KeyPath<T, ID>) -> [ID: T] {
        values.reduce(into: [:]) { result, value in
            result[value[keyPath: id]] = value
        }
    }

    private static func mergeDeletions(
        local: [ExportPayload.DeletionPayload],
        remote: [ExportPayload.DeletionPayload]
    ) -> [ExportPayload.DeletionPayload] {
        var merged: [DeletionKey: ExportPayload.DeletionPayload] = [:]
        for deletion in remote + local {
            guard let kind = SyncDeletedEntityKind(rawValue: deletion.entityKind) else { continue }
            let key = DeletionKey(kind: kind, entityID: deletion.entityID)
            if let existing = merged[key] {
                merged[key] = .init(entityID: deletion.entityID, entityKind: deletion.entityKind,
                    deletedAt: max(existing.deletedAt, deletion.deletedAt),
                    snapshotDate: deletion.snapshotDate ?? existing.snapshotDate,
                    itemID: deletion.itemID ?? existing.itemID)
            } else { merged[key] = deletion }
        }
        return Array(merged.values)
    }

    private static func isStrictlyNewer(_ local: Date, than remote: Date) -> Bool {
        // Cloud JSON encodes ISO 8601 timestamps to seconds. A local fractional
        // timestamp must not make an otherwise tied old value win against the cloud.
        local.timeIntervalSince1970.rounded(.down) > remote.timeIntervalSince1970.rounded(.down)
    }

    private static func newerOptional<T>(localValue: T?, localUpdatedAt: Date, remoteValue: T?, remoteUpdatedAt: Date) -> T? {
        isStrictlyNewer(localUpdatedAt, than: remoteUpdatedAt) ? localValue : remoteValue
    }

    private static func maxOptional(_ lhs: Date?, _ rhs: Date?) -> Date? {
        switch (lhs, rhs) {
        case let (left?, right?): return max(left, right)
        case let (left?, nil): return left
        case let (nil, right?): return right
        default: return nil
        }
    }

    private static func normalized(_ payload: ExportPayload) -> ExportPayload {
        ExportPayload(
            exportedAt: payload.exportedAt,
            categories: payload.categories.sorted { $0.id.uuidString < $1.id.uuidString },
            items: payload.items.sorted { $0.id.uuidString < $1.id.uuidString },
            snapshots: payload.snapshots
                .map { snapshot in
                    ExportPayload.SnapshotPayload(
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
                        entries: snapshot.entries.sorted { $0.id.uuidString < $1.id.uuidString }
                    )
                }
                .sorted { $0.id.uuidString < $1.id.uuidString },
            deletions: payload.deletionRecords.sorted {
                if $0.entityKind == $1.entityKind {
                    return $0.entityID.uuidString < $1.entityID.uuidString
                }
                return $0.entityKind < $1.entityKind
            },
            syncedPreferences: payload.syncedPreferences
        )
    }

    private struct DeletionKey: Hashable {
        let kind: SyncDeletedEntityKind
        let entityID: UUID
    }
}
