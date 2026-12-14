import Foundation

public enum SyncedPreferencesMerge {
    public static func merge(
        local: SyncedPreferences,
        remote: SyncedPreferences,
        baseline: SyncedPreferences? = nil
    ) -> SyncedPreferences {
        SyncedPreferences(
            monthlyExpenseEstimate: mergeMonthlyExpense(
                local: local.monthlyExpenseEstimate,
                remote: remote.monthlyExpenseEstimate,
                baseline: baseline?.monthlyExpenseEstimate
            )
        )
    }

    public static func mergeMonthlyExpense(
        local: MonthlyExpenseEstimatePayload?,
        remote: MonthlyExpenseEstimatePayload?,
        baseline: MonthlyExpenseEstimatePayload? = nil
    ) -> MonthlyExpenseEstimatePayload? {
        if local == remote { return local }
        guard let local else { return remote }
        guard let remote else { return local }
        if let baseline {
            if local.items == baseline.items { return remote }
            if remote.items == baseline.items { return local }
        }
        switch (local.updatedAt, remote.updatedAt) {
        case let (l?, r?):
            return l > r ? local : remote
        case (_?, nil):
            return local
        case (nil, _?):
            return remote
        case (nil, nil):
            return remote
        }
    }
}
