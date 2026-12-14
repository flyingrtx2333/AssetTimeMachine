"""Verify monthly expense estimate sync serialization, storage, and three-way merge."""
from pathlib import Path
import subprocess
import tempfile


def extract_block(source: str, start: str) -> str:
    offset = source.index(start)
    opening = source.index("{", offset)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[offset:end]


def test_monthly_expense_sync():
    root = Path(__file__).resolve().parents[1]
    import_export = (root / "AssetTimeMachine/ImportExport.swift").read_text()
    delta_sync = (root / "AssetTimeMachine/CloudDeltaSync.swift").read_text()

    line_struct = extract_block(import_export, "nonisolated struct MonthlyExpenseLinePayload:")
    estimate_struct = extract_block(import_export, "nonisolated struct MonthlyExpenseEstimatePayload:")
    sync_store = extract_block(import_export, "nonisolated enum MonthlyExpenseSyncStore {")
    merge_fn = extract_block(import_export, "static func mergeMonthlyExpense(")
    cloud_json = extract_block(delta_sync, "nonisolated enum CloudJSON:")

    swift_source = f"""import Foundation

enum AppPreviewSession {{ static let isActive = true }}

struct ExportPayload {{
    {line_struct}
    {estimate_struct}
}}

{sync_store}

enum SyncMergeService {{
    {merge_fn}
}}

{cloud_json}

let suiteName = "com.flyingrtx.AssetTimeMachine.test.monthlyExpense.\\(UUID().uuidString)"
let defaults = UserDefaults(suiteName: suiteName)!
defer {{ defaults.removePersistentDomain(forName: suiteName) }}

// 1. Empty store returns nil and applying nil preserves nothing / existing state
precondition(MonthlyExpenseSyncStore.currentPayload(from: defaults) == nil)

let rent = ExportPayload.MonthlyExpenseLinePayload(id: UUID(), name: "房租", amountText: "3000", frequency: "monthly")
let insurance = ExportPayload.MonthlyExpenseLinePayload(id: UUID(), name: "保险", amountText: "12000", frequency: "annual")
let t1 = Date(timeIntervalSince1970: 1_700_000_000)
let t2 = Date(timeIntervalSince1970: 1_700_000_600)

let initial = ExportPayload.MonthlyExpenseEstimatePayload(items: [rent, insurance], updatedAt: t1)
MonthlyExpenseSyncStore.applySyncedPayload(initial, in: defaults)
let loaded = MonthlyExpenseSyncStore.currentPayload(from: defaults)
precondition(loaded?.items == [rent, insurance])
precondition(loaded?.updatedAt == t1)
precondition(abs(defaults.double(forKey: MonthlyExpenseSyncStore.dashboardMonthlyExpenseKey) - 4000) < 0.001)

// 2. Applying nil from an older backup never wipes existing local monthly expense estimate
MonthlyExpenseSyncStore.applySyncedPayload(nil, in: defaults)
precondition(MonthlyExpenseSyncStore.currentPayload(from: defaults)?.items == [rent, insurance])

// 3. Three-way and LWW merge semantics
let food = ExportPayload.MonthlyExpenseLinePayload(id: UUID(), name: "餐饮", amountText: "2000", frequency: "monthly")
let localEdited = ExportPayload.MonthlyExpenseEstimatePayload(items: [rent, food], updatedAt: t2)
let remoteEdited = ExportPayload.MonthlyExpenseEstimatePayload(items: [rent], updatedAt: t1)

precondition(SyncMergeService.mergeMonthlyExpense(local: nil, remote: initial) == initial)
precondition(SyncMergeService.mergeMonthlyExpense(local: initial, remote: nil) == initial)
// Only remote changed relative to baseline
precondition(SyncMergeService.mergeMonthlyExpense(local: initial, remote: remoteEdited, baseline: initial) == remoteEdited)
// Only local changed relative to baseline
precondition(SyncMergeService.mergeMonthlyExpense(local: localEdited, remote: initial, baseline: initial) == localEdited)
// Both changed: newer updatedAt wins
precondition(SyncMergeService.mergeMonthlyExpense(local: localEdited, remote: remoteEdited, baseline: initial) == localEdited)
// Legacy item without updatedAt loses to explicitly timestamped edit
let legacyRemote = ExportPayload.MonthlyExpenseEstimatePayload(items: [rent], updatedAt: nil)
precondition(SyncMergeService.mergeMonthlyExpense(local: localEdited, remote: legacyRemote, baseline: nil) == localEdited)

// 4. Header JSON round-trip matches backend header:root contract
let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; encoder.outputFormatting = [.sortedKeys]
let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
let wrapped = ["monthlyExpenseEstimate": initial]
let data = try encoder.encode(wrapped)
let decoded = try decoder.decode([String: ExportPayload.MonthlyExpenseEstimatePayload].self, from: data)
precondition(decoded["monthlyExpenseEstimate"] == initial)

print("PASS: monthly expense sync store, legacy preservation, three-way/LWW merge, and header JSON round-trip")
"""

    with tempfile.TemporaryDirectory(prefix="atm-monthly-expense-sync-") as directory:
        main = Path(directory) / "main.swift"
        main.write_text(swift_source)
        subprocess.run(["swift", str(main)], check=True)


if __name__ == "__main__":
    test_monthly_expense_sync()
