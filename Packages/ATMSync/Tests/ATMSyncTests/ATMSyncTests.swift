import Foundation
import XCTest
@testable import ATMSync

final class ATMSyncTests: XCTestCase {
    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "com.flyingrtx.ATMSyncTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    func testStoreRoundTripAndAverageCalculation() {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertNil(MonthlyExpenseSyncStore.currentPayload(from: defaults))
        XCTAssertTrue(MonthlyExpenseSyncStore.currentPreferences(from: defaults).isEmpty)

        let id1 = UUID()
        let id2 = UUID()
        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let payload = MonthlyExpenseEstimatePayload(
            items: [
                MonthlyExpenseLinePayload(id: id1, name: "Rent", amountText: "4,800", frequency: "monthly"),
                MonthlyExpenseLinePayload(id: id2, name: "Insurance", amountText: "12000", frequency: "annual")
            ],
            updatedAt: t1
        )
        MonthlyExpenseSyncStore.applySyncedPayload(payload, in: defaults)

        let loaded = MonthlyExpenseSyncStore.currentPayload(from: defaults)
        XCTAssertEqual(loaded?.items, payload.items)
        XCTAssertEqual(loaded?.updatedAt?.timeIntervalSince1970 ?? 0, t1.timeIntervalSince1970, accuracy: 0.001)
        XCTAssertEqual(defaults.double(forKey: MonthlyExpenseSyncStore.dashboardMonthlyExpenseKey), 5800, accuracy: 0.01)
    }

    func testLegacyMonthlyAndAnnualKeysDecode() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }

        let id1 = UUID()
        let id2 = UUID()
        let legacyJSON = """
        {
          "monthlyItems": [{"id": "\(id1.uuidString)", "name": "Food", "amountText": "2000", "frequency": "monthly"}],
          "annualItems": [{"id": "\(id2.uuidString)", "name": "Travel", "amountText": "6000", "frequency": "annual"}]
        }
        """
        defaults.set(legacyJSON, forKey: MonthlyExpenseSyncStore.estimateKey)

        let loaded = try XCTUnwrap(MonthlyExpenseSyncStore.currentPayload(from: defaults))
        XCTAssertEqual(loaded.items.count, 2)
        XCTAssertEqual(MonthlyExpenseSyncStore.monthlyAverage(of: loaded.items), 2500, accuracy: 0.01)
    }

    func testThreeWayBaselineAndLWWMerge() {
        let baseItem = MonthlyExpenseLinePayload(id: UUID(), name: "Base", amountText: "3000", frequency: "monthly")
        let localItem = MonthlyExpenseLinePayload(id: UUID(), name: "Local", amountText: "4000", frequency: "monthly")
        let remoteItem = MonthlyExpenseLinePayload(id: UUID(), name: "Remote", amountText: "5000", frequency: "monthly")

        let base = MonthlyExpenseEstimatePayload(items: [baseItem], updatedAt: Date(timeIntervalSince1970: 100))
        let localSame = MonthlyExpenseEstimatePayload(items: [baseItem], updatedAt: Date(timeIntervalSince1970: 100))
        let remoteNew = MonthlyExpenseEstimatePayload(items: [remoteItem], updatedAt: Date(timeIntervalSince1970: 200))
        let localNewer = MonthlyExpenseEstimatePayload(items: [localItem], updatedAt: Date(timeIntervalSince1970: 300))

        // Only remote changed relative to baseline -> take remote
        XCTAssertEqual(
            SyncedPreferencesMerge.mergeMonthlyExpense(local: localSame, remote: remoteNew, baseline: base),
            remoteNew
        )
        // Only local changed relative to baseline -> take local
        XCTAssertEqual(
            SyncedPreferencesMerge.mergeMonthlyExpense(local: localNewer, remote: base, baseline: base),
            localNewer
        )
        // Both changed -> newer updatedAt wins
        XCTAssertEqual(
            SyncedPreferencesMerge.mergeMonthlyExpense(local: localNewer, remote: remoteNew, baseline: base),
            localNewer
        )
        // Legacy remote without payload preserves local
        XCTAssertEqual(
            SyncedPreferencesMerge.mergeMonthlyExpense(local: localNewer, remote: nil, baseline: nil),
            localNewer
        )
        // Top-level SyncedPreferences merge & JSON round-trip
        let merged = SyncedPreferencesMerge.merge(
            local: SyncedPreferences(monthlyExpenseEstimate: localSame),
            remote: SyncedPreferences(monthlyExpenseEstimate: remoteNew),
            baseline: SyncedPreferences(monthlyExpenseEstimate: base)
        )
        XCTAssertEqual(merged.monthlyExpenseEstimate, remoteNew)
        let encoded = try? JSONEncoder().encode(merged)
        let decoded = encoded.flatMap { try? JSONDecoder().decode(SyncedPreferences.self, from: $0) }
        XCTAssertEqual(decoded, merged)
    }
}
