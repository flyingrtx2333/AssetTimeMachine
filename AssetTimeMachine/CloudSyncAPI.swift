import AuthenticationServices
import ATMSync
import Combine
import CryptoKit
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

nonisolated struct AssetTimeMachineCloudUser: Codable, Sendable {
    let id: Int
    let userName: String?
    let userEmail: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userName = "user_name"
        case userEmail = "user_email"
    }

    @MainActor
    var displayName: String {
        if let userName, !userName.isEmpty {
            return userName
        }
        if let userEmail, !userEmail.isEmpty {
            return userEmail
        }
        return AppLocalization.format("用户 #%d", id)
    }
}

nonisolated struct AssetTimeMachineCloudBackup: Codable, Identifiable, Sendable, Equatable {
    let id: Int
    let fileName: String?
    let fileSize: Int?
    let storageURL: URL?
    let uploadedAt: Date
    let lastDownloadedAt: Date?
    let isLatest: Int
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case fileName = "file_name"
        case fileSize = "file_size"
        case storageURL = "storage_url"
        case uploadedAt = "uploaded_at"
        case lastDownloadedAt = "last_downloaded_at"
        case isLatest = "is_latest"
        case note
    }
}

nonisolated struct AssetTimeMachineCloudLatestBackup: Codable, Sendable {
    let id: Int
    let uploadedAt: Date
    let payload: ExportPayload
    let note: String?

    enum CodingKeys: String, CodingKey {
        case id
        case uploadedAt = "uploaded_at"
        case payload
        case note
    }
}

nonisolated struct AssetTimeMachineCloudToken: Codable, Sendable {
    let accessToken: String
    let refreshToken: String?
    let tokenType: String

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case tokenType = "token_type"
    }
}

nonisolated private struct AssetTimeMachineCloudLoginRequest: Encodable, Sendable {
    let username: String
    let password: String
}

nonisolated private struct AssetTimeMachineCloudRefreshRequest: Encodable, Sendable {
    let refreshToken: String

    enum CodingKeys: String, CodingKey {
        case refreshToken = "refresh_token"
    }
}

nonisolated private struct AssetTimeMachineAppleLoginRequest: Encodable, Sendable {
    let identityToken: String
    let authorizationCode: String?
    let userName: String?
    let userEmail: String?

    enum CodingKeys: String, CodingKey {
        case identityToken = "identity_token"
        case authorizationCode = "authorization_code"
        case userName = "user_name"
        case userEmail = "user_email"
    }
}

nonisolated private struct AssetTimeMachineCloudUploadRequest: Encodable, Sendable {
    let payload: ExportPayload
    let fileName: String
    let dataKind: String
    let deviceName: String?
    let appVersion: String?
    let note: String?
    let baseBackupID: Int?

    enum CodingKeys: String, CodingKey {
        case payload
        case fileName = "file_name"
        case dataKind = "data_kind"
        case deviceName = "device_name"
        case appVersion = "app_version"
        case note
        case baseBackupID = "base_backup_id"
    }
}

nonisolated private struct AssetTimeMachineCloudErrorResponse: Codable, Sendable {
    let detail: String?
}

nonisolated struct CloudAccountDeletionInfo: Decodable, Sendable {
    let requiresAppleAuthorization: Bool
    let accountID: String
    let hasDeletionHistory: Bool
    enum CodingKeys: String, CodingKey {
        case requiresAppleAuthorization = "requires_apple_authorization"
        case accountID = "account_id"
        case hasDeletionHistory = "has_deletion_history"
    }
}

nonisolated private struct CloudAccountDeletionRequest: Encodable, Sendable {
    let confirmation = "DELETE_ASSET_TIME_MACHINE_ACCOUNT"
    let identityToken: String?
    let authorizationCode: String?
    enum CodingKeys: String, CodingKey {
        case confirmation
        case identityToken = "identity_token"
        case authorizationCode = "authorization_code"
    }
}

nonisolated struct CloudAccountDeletionResult: Decodable, Sendable { let deleted: Bool }

enum AssetTimeMachineCloudAPI {
    private static let productionSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 90
        return URLSession(configuration: configuration)
    }()
    nonisolated(unsafe) private static var isolatedSession: URLSession?
    static var hasIsolatedTransport: Bool { isolatedSession != nil }
    static func installIsolatedTransport(_ protocolClass: URLProtocol.Type) {
        precondition(AppPreviewSession.isActive && ProcessInfo.processInfo.arguments.contains("-macCloudSyncProbe"))
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [protocolClass]
        config.urlCache = nil
        config.timeoutIntervalForRequest = 5
        isolatedSession = URLSession(configuration: config)
    }
    static func removeIsolatedTransport() {
        isolatedSession?.invalidateAndCancel()
        isolatedSession = nil
    }
    private static var requestSession: URLSession { isolatedSession ?? productionSession }

    static let baseURL = RemoteMarketClient.baseURL

    static func login(username: String, password: String) async throws -> AssetTimeMachineCloudToken {
        let response: AssetTimeMachineCloudToken = try await request(
            path: "/api/v1/asset-time-machine/account/login",
            method: "POST",
            body: AssetTimeMachineCloudLoginRequest(username: username, password: password)
        )
        return response
    }

    static func loginWithApple(identityToken: String, authorizationCode: String?, userName: String?, userEmail: String?) async throws -> AssetTimeMachineCloudToken {
        let response: AssetTimeMachineCloudToken = try await request(
            path: "/api/v1/asset-time-machine/account/apple/login",
            method: "POST",
            body: AssetTimeMachineAppleLoginRequest(
                identityToken: identityToken,
                authorizationCode: authorizationCode,
                userName: userName,
                userEmail: userEmail
            )
        )
        return response
    }

    static func refresh(refreshToken: String) async throws -> AssetTimeMachineCloudToken {
        try await request(
            path: "/api/v1/auth/refresh",
            method: "POST",
            body: AssetTimeMachineCloudRefreshRequest(refreshToken: refreshToken)
        )
    }

    static func fetchCurrentUser(token: String) async throws -> AssetTimeMachineCloudUser {
        try await request(path: "/api/v1/users/me", token: token)
    }

    static func accountInfo(token: String) async throws -> CloudAccountDeletionInfo {
        try await request(path: "/api/v1/asset-time-machine/account", token: token)
    }

    static func deleteAccount(token: String, identityToken: String?, authorizationCode: String?) async throws -> CloudAccountDeletionResult {
        try await request(path: "/api/v1/asset-time-machine/account", method: "DELETE", token: token,
                          body: CloudAccountDeletionRequest(identityToken: identityToken, authorizationCode: authorizationCode))
    }

    static func fetchHistory(token: String, limit: Int = 10, materialize: Bool = false) async throws -> [AssetTimeMachineCloudBackup] {
        try await request(path: "/api/v1/asset-time-machine/cloud/history?limit=\(limit)&materialize=\(materialize ? "true" : "false")", token: token)
    }

    static func deltaBootstrap(token: String) async throws -> CloudDeltaBootstrap {
        try await request(path: "/api/v1/asset-time-machine/cloud/sync/bootstrap", token: token)
    }

    static func deltaPull(token: String, accountID: String, since: Int64, through: Int64? = nil) async throws -> CloudDeltaPull {
        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "account_id", value: accountID), URLQueryItem(name: "since", value: String(since))]
        if let through { components.queryItems?.append(URLQueryItem(name: "through", value: String(through))) }
        return try await request(path: "/api/v1/asset-time-machine/cloud/sync/changes?" + (components.percentEncodedQuery ?? ""), token: token)
    }

    static func deltaCommit(token: String, body: CloudDeltaRequest) async throws -> CloudDeltaAck {
        try await request(path: "/api/v1/asset-time-machine/cloud/sync/commit", method: "POST", token: token, body: body)
    }

    static func deltaRequest(accountID: String, cursor: Int64, changes: [CloudDeltaChange]) -> CloudDeltaRequest {
        .init(protocol: 2, accountID: accountID, cursor: cursor, requestID: UUID().uuidString,
              changes: changes, deviceName: deviceName, appVersion: appVersion)
    }

    static func backupPayload(token: String, id: Int) async throws -> ExportPayload {
        try await request(path: "/api/v1/asset-time-machine/cloud/sync/backups/\(id)", token: token)
    }

    static func downloadBackupPayload(at url: URL) async throws -> ExportPayload {
        guard url.scheme == "https", url.user == nil, url.password == nil else { throw URLError(.badURL) }
        // URLs come from this account's authenticated history. Never forward its token to storage.
        return try await request(url: url)
    }

    static func upload(token: String, payload: ExportPayload, note: String?, baseBackupID: Int? = nil) async throws -> AssetTimeMachineCloudBackup {
        try await request(
            path: "/api/v1/asset-time-machine/cloud/upload",
            method: "POST",
            token: token,
            body: AssetTimeMachineCloudUploadRequest(
                payload: payload,
                fileName: backupFileName,
                dataKind: "snapshot_bundle",
                deviceName: deviceName,
                appVersion: appVersion,
                note: note,
                baseBackupID: baseBackupID
            )
        )
    }

    static func recoveryArchive(token: String) async throws -> [(String, Data)] {
        func get(_ url: URL, authenticated: Bool) async throws -> Data {
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            if authenticated { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            let (data, response) = try await requestSession.data(for: request)
            try validate(response: response, data: data)
            return data
        }
        let base = RemoteMarketClient.baseURL
        let history = try await get(base.appendingPathComponent("api/v1/asset-time-machine/cloud/history")
            .appending(queryItems: [URLQueryItem(name: "limit", value: "100")]), authenticated: true)
        var result = [("history.json", history)]
        let latest = try await get(base.appendingPathComponent("api/v1/asset-time-machine/cloud/latest"), authenticated: true)
        result.append(("latest.json", latest))
        if let records = try JSONSerialization.jsonObject(with: history) as? [[String: Any]] {
            for record in records {
                guard let id = record["id"] as? Int,
                      let address = record["storage_url"] as? String,
                      let url = URL(string: address), url.scheme == "https" else { continue }
                do {
                    let data = try await get(url, authenticated: false)
                    result.append(("backup-\(id).json", data))
                } catch {
                    result.append(("backup-\(id)-unavailable.txt", Data("Download unavailable".utf8)))
                }
            }
        }
        return result
    }

    static func downloadLatest(token: String) async throws -> AssetTimeMachineCloudLatestBackup {
        try await request(path: "/api/v1/asset-time-machine/cloud/latest", token: token)
    }

    private static var backupFileName: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "asset-time-machine-\(formatter.string(from: .now)).json"
    }

    private static var appVersion: String? {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String

        switch (version, build) {
        case let (.some(version), .some(build)) where !version.isEmpty && !build.isEmpty:
            return "\(version) (\(build))"
        case let (.some(version), _):
            return version
        default:
            return nil
        }
    }

    private static var deviceName: String? {
        #if canImport(UIKit)
        return UIDevice.current.name
        #else
        return Host.current().localizedName
        #endif
    }

    private static func request<T: Decodable & Sendable>(path: String, method: String = "GET", token: String? = nil) async throws -> T {
        try await request(path: path, method: method, token: token, bodyData: nil)
    }

    private static func request<T: Decodable & Sendable>(url: URL, token: String? = nil) async throws -> T {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await requestSession.data(for: request)
        try validate(response: response, data: data)
        return try await SyncPayloadWork.detached {
            try decoder().decode(T.self, from: data)
        }
    }

    private static func request<T: Decodable & Sendable, Body: Encodable & Sendable>(path: String, method: String, token: String? = nil, body: Body) async throws -> T {
        let bodyData = try await SyncPayloadWork.detached {
            try encoder().encode(body)
        }
        return try await request(path: path, method: method, token: token, bodyData: bodyData)
    }

    private static func request<T: Decodable & Sendable>(path: String, method: String, token: String?, bodyData: Data?) async throws -> T {
        var request = URLRequest(url: url(for: path))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if bodyData != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = bodyData
        }
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let (data, response) = try await requestSession.data(for: request)
        try validate(response: response, data: data)
        return try await SyncPayloadWork.detached {
            try decoder().decode(T.self, from: data)
        }
    }

    private static func validate(response: URLResponse, data: Data) throws {
        guard let httpResponse = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }

        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            let detail = (try? decoder().decode(AssetTimeMachineCloudErrorResponse.self, from: data).detail) ?? String(data: data, encoding: .utf8)
            throw NSError(
                domain: "AssetTimeMachineCloudAPI",
                code: httpResponse.statusCode,
                userInfo: [
                    NSLocalizedDescriptionKey: detail?.isEmpty == false ? AppLocalization.string(detail!) : AppLocalization.string("云同步请求失败"),
                    "cloudRawDetail": detail ?? ""
                ]
            )
        }
    }

    private static func url(for path: String) -> URL {
        URL(string: path, relativeTo: baseURL)!.absoluteURL
    }

    nonisolated private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    nonisolated private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        let dateParser = FlexibleAPIDateParser()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            if let date = dateParser.date(from: value) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported date format: \(value)")
        }
        return decoder
    }
}

enum AssetTimeMachineCloudIndicatorState {
    case idle
    case checking
    case healthy
    case warning

    var cloudSymbolName: String {
        switch self {
        case .idle:
            return "exclamationmark.icloud"
        case .checking:
            return "arrow.triangle.2.circlepath.icloud"
        case .healthy:
            return "checkmark.icloud.fill"
        case .warning:
            return "exclamationmark.icloud.fill"
        }
    }

    var symbolColor: Color {
        switch self {
        case .healthy:
            return AssetTheme.positive
        case .warning:
            return AssetTheme.negative
        case .idle, .checking:
            return AssetTheme.gold
        }
    }
}

enum CloudSyncPhase: Hashable {
    case idle, queued, waitingForEdits, checking, downloading, applying, uploading, retrying
}

struct CloudBackupRecovery: Identifiable {
    let id = UUID()
    let backup: AssetTimeMachineCloudBackup
    let payload: ExportPayload
    let userID: Int
    let accountID: String
}

enum CloudOperationResult {
    case completed
    case skippedBusy
    case cancelled
    case failed
    case retryableFailure
}

nonisolated struct PendingCloudUpload: Codable, Sendable {
    let userID: Int
    let baseBackupID: Int?
    let baselineSignature: String?
    let signature: String
    let payload: ExportPayload
    let confirmation: PendingEntryConfirmation?
}

nonisolated struct PendingEntryConfirmation: Codable, Sendable {
    let originalLocalUserSignature: String
    let candidateUserSignature: String
    let remoteSignature: String
    let choices: [String: SyncMergeService.EntryChoice]
}

nonisolated struct CloudSyncEntryReview: Identifiable, Sendable {
    var id = UUID()
    let userID: Int
    let backupID: Int
    let localUserSignature: String
    let remoteSignature: String
    let baselineSignature: String?
    let conflicts: [SyncMergeService.EntryConflict]
    let itemNames: [UUID: String]
}

nonisolated struct EntryConfirmationRequest: Sendable {
    let review: CloudSyncEntryReview
    let choices: [String: SyncMergeService.EntryChoice]
}

nonisolated struct CloudPayloadFingerprint: Sendable {
    let signature: String
    let canonicalData: Data?
}

nonisolated enum CloudPayloadReconciliation: Sendable {
    case restoreRemote(payload: ExportPayload, signature: String)
    case merge(
        payload: ExportPayload,
        needsLocalImport: Bool,
        matchesRemote: Bool,
        signature: String
    )
}

