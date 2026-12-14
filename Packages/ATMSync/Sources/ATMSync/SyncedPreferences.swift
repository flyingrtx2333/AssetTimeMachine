import Foundation

public struct MonthlyExpenseLinePayload: Codable, Sendable, Equatable {
    public let id: UUID
    public let name: String
    public let amountText: String
    public let frequency: String

    public init(id: UUID, name: String, amountText: String, frequency: String) {
        self.id = id
        self.name = name
        self.amountText = amountText
        self.frequency = frequency
    }
}

public struct MonthlyExpenseEstimatePayload: Codable, Sendable, Equatable {
    public var items: [MonthlyExpenseLinePayload]
    public var updatedAt: Date?

    public init(items: [MonthlyExpenseLinePayload], updatedAt: Date? = nil) {
        self.items = items
        self.updatedAt = updatedAt
    }
}

/// Declarative cross-platform synced preferences schema carried in cloud `header:root`
/// and full export/import payloads. Add future synced preferences here to keep iOS and
/// Native Mac schema, serialization, and merge logic in one place.
public struct SyncedPreferences: Codable, Sendable, Equatable {
    public var monthlyExpenseEstimate: MonthlyExpenseEstimatePayload?

    public init(monthlyExpenseEstimate: MonthlyExpenseEstimatePayload? = nil) {
        self.monthlyExpenseEstimate = monthlyExpenseEstimate
    }

    public var isEmpty: Bool {
        monthlyExpenseEstimate == nil
    }
}
