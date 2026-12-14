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


struct CloudSyncEntryReviewView: View {
    let review: CloudSyncEntryReview
    let busy: Bool
    let cancel: () -> Void
    let confirm: ([String: SyncMergeService.EntryChoice]) async -> Void
    @State private var choices: [String: SyncMergeService.EntryChoice] = [:]

    var body: some View {
        VStack(spacing: 16) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(review.conflicts) { conflict in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(conflict.itemID.flatMap { review.itemNames[$0] } ?? AppLocalization.string("资产"))
                                    .font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                Spacer(minLength: 8)
                                Text(conflict.date.formatted(date: .numeric, time: .omitted))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            Text(fieldTitle(conflict.field)).font(.system(size: 12)).foregroundStyle(.secondary)
                            HStack(alignment: .top, spacing: 8) {
                                option(.local, conflict: conflict, data: conflict.localValue)
                                option(.remote, conflict: conflict, data: conflict.remoteValue)
                            }
                            Divider()
                        }
                    }
                }
            }
            HStack {
                Button(AppLocalization.string("返回"), action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(AppLocalization.string("确认并同步")) { Task { await confirm(choices) } }
                    .buttonStyle(.borderedProminent).tint(AssetTheme.gold)
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || choices.count != review.conflicts.count)
            }.disabled(busy)
        }
    }

    private func option(_ side: SyncMergeService.EntryChoice, conflict: SyncMergeService.EntryConflict, data: Data) -> some View {
        let selected = choices[conflict.id] == side
        return Button { choices[conflict.id] = side } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(AppLocalization.string(side == .local ? "本机" : "云端"))
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                }.font(.system(size: 12))
                Text(displayValue(data, conflict: conflict)).font(.system(size: 14, weight: .medium))
                    .monospacedDigit().lineLimit(conflict.field == .note ? nil : 1).minimumScaleFactor(0.65)
                    .fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
                .background(selected ? AssetTheme.gold.opacity(0.12) : Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? AssetTheme.gold : Color.secondary.opacity(0.2)))
        }.buttonStyle(.plain).disabled(busy)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func fieldTitle(_ field: SyncMergeService.EntryField) -> String {
        switch field {
        case .amount: AppLocalization.string("金额")
        case .quantity: AppLocalization.string("数量")
        case .unitPrice: AppLocalization.string("单价")
        case .note: AppLocalization.string("备注")
        }
    }

    private func displayValue(_ data: Data, conflict: SyncMergeService.EntryConflict) -> String {
        // Formatting must never hide the very difference the user is reviewing.
        let exact = display(conflict.localValue, field: conflict.field) == display(conflict.remoteValue, field: conflict.field)
        return display(data, field: conflict.field, exact: exact)
    }

    private func display(_ data: Data, field: SyncMergeService.EntryField, exact: Bool = false) -> String {
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]), !(value is NSNull) else {
            return AppLocalization.string("未填写")
        }
        if let number = value as? NSNumber {
            if exact {
                return (field == .amount || field == .unitPrice ? "CNY " : "") + number.stringValue
            }
            if field == .amount || field == .unitPrice {
                return number.doubleValue.formatted(.currency(code: "CNY").precision(.fractionLength(2...8)))
            }
            return number.doubleValue.formatted(.number.precision(.fractionLength(0...8)))
        }
        let string = value as? String ?? ""
        return string.isEmpty ? AppLocalization.string("未填写") : string
    }
}

struct CloudAccountDeletionView: View {
    @ObservedObject var store: AssetTimeMachineCloudStore
    let close: () -> Void
    @State private var requirements: CloudAccountDeletionInfo?
    @State private var errorMessage: String?
    @State private var confirmsDeletion = false
    @State private var isDeleting = false
    @State private var identityToken: String?
    @State private var authorizationCode: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(AppLocalization.string("账户和云端备份将永久删除。本机记录、网站账户及其他产品数据保留。"))
                        .font(.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(AssetTheme.textSecondary)
                    if let error = errorMessage ?? store.errorMessage, !error.isEmpty {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .font(.callout)
                            .foregroundStyle(AssetTheme.negative)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    controls
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(24)
        .foregroundStyle(AssetTheme.textPrimary)
        #if os(macOS)
        .background(NativePalette.canvas)
        #else
        .background(AssetTheme.background)
        #endif
        .interactiveDismissDisabled(isDeleting)
        .task { await loadRequirements() }
        .alert(AppLocalization.string("永久删除资产时光机账户？"), isPresented: $confirmsDeletion) {
            Button(AppLocalization.string("取消"), role: .cancel) { clearAuthorization() }
            Button(AppLocalization.string("永久删除"), role: .destructive) { Task { await delete() } }
        } message: {
            Text(AppLocalization.string("此操作不可撤销。"))
        }
    }

    private var header: some View {
        HStack {
            Text(AppLocalization.string("删除资产时光机账户")).font(.title2.weight(.semibold))
            Spacer()
            Button(AppLocalization.string("取消"), action: close).disabled(isDeleting)
        }
    }

    @ViewBuilder private var controls: some View {
        if isDeleting {
            ProgressView(AppLocalization.string("正在删除账户")).frame(maxWidth: .infinity)
        } else if let requirements {
            if requirements.requiresAppleAuthorization {
                Text(AppLocalization.string("使用 Apple ID 确认身份后删除")).font(.callout)
                appleConfirmationButton
            } else {
                Button(AppLocalization.string("删除账户"), role: .destructive) { confirmsDeletion = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(AssetTheme.negative)
                    .disabled(store.isWorking)
            }
        } else if errorMessage != nil {
            Button(AppLocalization.string("重试")) { Task { await loadRequirements() } }
        } else {
            ProgressView().frame(maxWidth: .infinity)
        }
    }

    private var appleConfirmationButton: some View {
        SignInWithAppleButton(.continue) { request in
            request.requestedScopes = []
        } onCompletion: { result in
            handleAppleAuthorization(result)
        }
        .frame(height: 44)
        .disabled(store.isWorking)
    }

    private func handleAppleAuthorization(_ result: Result<ASAuthorization, any Error>) {
        switch result {
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken,
                  let code = credential.authorizationCode,
                  let tokenString = String(data: token, encoding: .utf8),
                  let codeString = String(data: code, encoding: .utf8) else {
                errorMessage = AppLocalization.string("未获取到 Apple 登录凭证")
                return
            }
            identityToken = tokenString
            authorizationCode = codeString
            errorMessage = nil
            confirmsDeletion = true
        case let .failure(error):
            if (error as? ASAuthorizationError)?.code != .canceled { errorMessage = error.localizedDescription }
        }
    }

    private func delete() async {
        isDeleting = true
        defer { isDeleting = false }
        let deleted = await store.deleteAccount(identityToken: identityToken, authorizationCode: authorizationCode)
        clearAuthorization()
        if deleted { close() }
    }

    private func clearAuthorization() {
        identityToken = nil
        authorizationCode = nil
    }

    private func loadRequirements() async {
        errorMessage = nil
        store.errorMessage = nil
        do { requirements = try await store.accountDeletionInfo() }
        catch { errorMessage = error.localizedDescription }
    }
}

struct CloudBackupRecoveryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @ObservedObject var store: AssetTimeMachineCloudStore
    let recovery: CloudBackupRecovery
    @State private var isRestoring = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text(AppLocalization.string("确认恢复")).font(.headline)
                Spacer()
                Button(AppLocalization.string("取消")) { dismiss() }.disabled(isRestoring)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(recovery.backup.uploadedAt.formatted(.dateTime.year().month().day().hour().minute().locale(locale)))
                        .font(.headline)
                    LabeledContent(AppLocalization.string("资产项目"), value: String(recovery.payload.items.count))
                    LabeledContent(AppLocalization.string("历史记录"), value: String(recovery.payload.snapshots.count))
                    if let first = recovery.payload.snapshots.map(\.date).min(),
                       let last = recovery.payload.snapshots.map(\.date).max() {
                        Text(first.formatted(.dateTime.year().month().day().locale(locale)) + " – "
                            + last.formatted(.dateTime.year().month().day().locale(locale)))
                            .foregroundStyle(.secondary)
                    }
                    Divider()
                    Text(AppLocalization.string("将替换本机资产记录，并保留恢复前的 JSON 备份。"))
                    Text(AppLocalization.string("云端记录不会被替换；自动同步将暂停，待你核对后重新关联。"))
                    if let error { Text(error).foregroundStyle(AssetTheme.negative) }
                    Button(role: .destructive) {
                        isRestoring = true; error = nil
                        Task {
                            defer { isRestoring = false }
                            do {
                                try await store.restoreBackup(recovery, into: context)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    } label: {
                        HStack {
                            if isRestoring { ProgressView() }
                            Text(AppLocalization.string("恢复这些记录"))
                        }.frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRestoring || store.isWorking)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(20)
        .interactiveDismissDisabled(isRestoring)
        #if os(macOS)
        .frame(width: 448, height: 440)
        #endif
    }
}

#if !os(macOS)
private struct AssetTimeMachineCloudStatusSymbol: View {
    let state: AssetTimeMachineCloudIndicatorState
    let size: CGFloat

    var body: some View {
        ZStack {
            Image(systemName: state == .checking ? "icloud" : state.cloudSymbolName)
                .font(.system(size: size, weight: .semibold))

            if state == .checking {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: size * 0.38, weight: .bold))
                    .foregroundStyle(state.symbolColor.opacity(0.85))
                    .symbolEffect(.rotate, options: .repeat(.continuous))
            }
        }
        .foregroundStyle(state.symbolColor)
    }
}

struct CloudRecordsDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

struct AssetTimeMachineCloudPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: AssetTimeMachineCloudStore
    @State private var exportDocument: CloudRecordsDocument?
    @State private var showsExport = false
    @State private var isExporting = false
    @State private var recovery: CloudBackupRecovery?
    @State private var showOwnershipConfirm = false
    @State private var showsEntryReview = false
    @State private var showsPasswordLogin = false

    var body: some View {
        ZStack {
            AssetTheme.pageGradient.ignoresSafeArea()

            if showsEntryReview, let review = store.entryConflictReview {
                CloudSyncEntryReviewView(review: review, busy: store.isWorking,
                    cancel: { showsEntryReview = false }) { choices in
                    if await store.confirmEntryConflicts(reviewID: review.id, choices: choices, from: modelContext) {
                        showsEntryReview = false
                    }
                }.id(review.id).padding(20)
            } else { ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: cloudContentSpacing) {
                    statusHero
                    mainCard
                }
                .frame(maxWidth: cloudContentWidth)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, cloudHorizontalPadding)
                .padding(.top, cloudTopPadding)
                .padding(.bottom, cloudBottomPadding)
            } }
        }
        .navigationTitle(AppLocalization.string(showsEntryReview ? "同步差异" : "云同步"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(AppLocalization.string("完成")) {
                    if showsEntryReview { showsEntryReview = false } else { dismiss() }
                }
            }
        }
        .task {
            await store.refreshIfNeeded(from: modelContext)
        }
        .onChange(of: store.entryConflictReview?.id) { _, id in
            if id == nil { showsEntryReview = false }
        }
        .sheet(isPresented: $showsPasswordLogin) {
            VStack(alignment: .leading, spacing: 16) {
                Text(AppLocalization.string("使用已有账号密码登录"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(AssetTheme.textPrimary)
                CloudPasswordLoginForm(cloudStore: store) {
                    showsPasswordLogin = false
                } onBack: {
                    showsPasswordLogin = false
                }
            }
            .padding(20)
            #if targetEnvironment(macCatalyst)
            .frame(width: 390, height: 205)
            .background(AssetTheme.background)
            .presentationSizing(.fitted)
            #else
            .presentationDetents([.height(280)])
            .presentationDragIndicator(.visible)
            #endif
        }
        .fileExporter(isPresented: $showsExport, document: exportDocument, contentType: .json,
                      defaultFilename: "AssetTimeMachine-Local") { result in
            if case let .failure(error) = result, (error as NSError).code != NSUserCancelledError {
                store.errorMessage = error.localizedDescription
            }
        }
        .alert(AppLocalization.format("确认关联至 %@？", store.currentUser?.displayName ?? "—"), isPresented: $showOwnershipConfirm) {
            Button(AppLocalization.string("取消"), role: .cancel) {}
            Button(AppLocalization.string("确认并同步")) { Task { await store.authorizeLocalDataForCurrentAccount(from: modelContext) } }
        } message: { Text(AppLocalization.string("确认本机记录属于当前账户？合并前会保留备份；冲突时暂停，不覆盖两端记录。")) }
        .sheet(item: $recovery) { candidate in
            CloudBackupRecoveryView(store: store, recovery: candidate)
        }
    }

    private var cloudContentSpacing: CGFloat {
        #if targetEnvironment(macCatalyst)
        16
        #else
        20
        #endif
    }

    private var cloudContentWidth: CGFloat {
        #if targetEnvironment(macCatalyst)
        430
        #else
        .infinity
        #endif
    }

    private var cloudHorizontalPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        18
        #else
        20
        #endif
    }

    private var cloudTopPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        14
        #else
        20
        #endif
    }

    private var cloudBottomPadding: CGFloat {
        #if targetEnvironment(macCatalyst)
        14
        #else
        TabScrollLayout.sheetBottomPadding
        #endif
    }

    private var statusHero: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                ZStack {
                    Circle()
                        .fill(AssetTheme.surfaceRaised.opacity(0.96))
                        .frame(width: cloudHeroSize, height: cloudHeroSize)
                        .overlay(
                            Circle()
                                .stroke(AssetTheme.border.opacity(0.9), lineWidth: 1)
                        )

                    AssetTimeMachineCloudStatusSymbol(state: store.indicatorState, size: 18)
                        .frame(width: 24, height: 24)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(heroTitle)
                        .font(AppTypography.blockTitle)
                        .foregroundStyle(AssetTheme.textPrimary)

                    if let heroSubtitle, !heroSubtitle.isEmpty {
                        Text(heroSubtitle)
                            .font(AppTypography.meta)
                            .foregroundStyle(AssetTheme.textSecondary)
                    }
                }

                Spacer(minLength: 10)
            }

            if let statusNotice {
                Label(statusNotice.text, systemImage: statusNotice.systemImage)
                    .font(AppTypography.meta)
                    .foregroundStyle(statusNotice.color)
            }
            if store.errorMessage?.isEmpty == false, store.hasToken {
                Button(AppLocalization.string("重试同步")) { Task { await store.retrySync(from: modelContext) } }
                    .disabled(store.isWorking)
            }
        }
    }

    private var cloudHeroSize: CGFloat {
        #if targetEnvironment(macCatalyst)
        38
        #else
        48
        #endif
    }

    private var statusNotice: (text: String, systemImage: String, color: Color)? {
        if let errorMessage = store.errorMessage, !errorMessage.isEmpty {
            return (errorMessage, "exclamationmark.triangle.fill", AssetTheme.negative)
        }
        if let statusMessage = store.statusMessage,
           !statusMessage.isEmpty,
           !statusMessage.contains(AppLocalization.string("同步")),
           !statusMessage.contains(AppLocalization.string("登录成功")) {
            return (statusMessage, "checkmark.circle.fill", AssetTheme.positive)
        }
        return nil
    }

    private var mainCard: some View {
        VStack(alignment: .leading, spacing: 22) {
            if store.currentUser != nil {
                loggedInSection
            } else if store.isSessionPending {
                sessionLoadingSection
            } else {
                appleLoginSection
            }
        }
    }

    private var appleLoginSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            #if os(macOS) && ATM_DIRECT_DISTRIBUTION
            NativeWebLoginButton(cloud: store)
                .frame(height: cloudLoginButtonHeight)
            #else
            SignInWithAppleButton(.signIn) { request in
                request.requestedScopes = [.fullName, .email]
            } onCompletion: { result in
                Task {
                    await store.handleAppleSignIn(result, from: modelContext)
                }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: cloudLoginButtonHeight)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .disabled(store.isWorking || AppPreviewSession.isActive)
            #endif

            Button(AppLocalization.string("使用已有账号密码登录")) {
                store.errorMessage = nil
                showsPasswordLogin = true
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(AssetTheme.goldSoft)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
        }
    }

    private var cloudLoginButtonHeight: CGFloat {
        #if targetEnvironment(macCatalyst)
        42
        #else
        52
        #endif
    }

    private var sessionLoadingSection: some View {
        HStack(spacing: 10) {
            ProgressView()
                .tint(AssetTheme.gold)
            Text(AppLocalization.string("正在恢复云同步状态…"))
                .font(AppTypography.body)
                .foregroundStyle(AssetTheme.textSecondary)
        }
    }

    private var loggedInSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            if store.entryConflictReview != nil {
                Button(AppLocalization.string("查看差异")) { showsEntryReview = true }
                    .buttonStyle(ATMActionButtonStyle())
                    .disabled(store.isWorking || isExporting)
            }
            if store.requiresLocalOwnershipConfirmation {
                Button(AppLocalization.string("关联并同步本机记录")) {
                    showOwnershipConfirm = true
                }
                .buttonStyle(ATMActionButtonStyle())
                .disabled(store.isWorking || isExporting)
            }

            HStack {
                Text(AppLocalization.string("最近备份"))
                    .font(AppTypography.rowTitle)
                    .foregroundStyle(AssetTheme.textPrimary)

                Spacer(minLength: 8)

                Button {
                    Task {
                        await store.refreshBackupHistory()
                    }
                } label: {
                    Label(AppLocalization.string("刷新"), systemImage: "arrow.clockwise")
                        .font(AppTypography.meta)
                        .foregroundStyle(AssetTheme.textSecondary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.isWorking || isExporting)
            }

            if store.backups.isEmpty {
                Text(AppLocalization.string("暂无云端备份"))
                    .font(AppTypography.meta)
                    .foregroundStyle(AssetTheme.textSecondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(store.backups.enumerated()), id: \.element.id) { index, backup in
                        Button { previewBackup(backup) } label: { cloudBackupRow(backup) }
                            .buttonStyle(.plain)
                            .disabled(store.isWorking || isExporting)

                        if index < store.backups.count - 1 {
                            Rectangle()
                                .fill(AssetTheme.border.opacity(0.32))
                                .frame(height: 1)
                                .padding(.leading, 2)
                        }
                    }
                }

            }

            VStack(spacing: 10) {
                Button {
                    isExporting = true
                    Task {
                        defer { isExporting = false }
                        do {
                            exportDocument = CloudRecordsDocument(data: try await store.exportLocalRecords(from: modelContext))
                            showsExport = true
                        } catch { store.errorMessage = error.localizedDescription }
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isExporting { ProgressView().tint(AssetTheme.textPrimary) }
                        Label(AppLocalization.string("导出本机记录"), systemImage: "square.and.arrow.up")
                    }
                }
                .buttonStyle(ATMActionButtonStyle(prominence: .secondary))
                .disabled(store.isWorking || isExporting)

                if !store.backups.isEmpty {
                    Button { if let latest = store.backups.first(where: { $0.isLatest == 1 }) { previewBackup(latest) } } label: {
                        Label(AppLocalization.string("恢复最近一次备份"), systemImage: "arrow.clockwise.icloud")
                    }
                    .buttonStyle(ATMActionButtonStyle(prominence: .secondary))
                    .disabled(store.isWorking || isExporting)
                }
            }
        }
    }

    private func cloudBackupRow(_ backup: AssetTimeMachineCloudBackup) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                Circle()
                    .fill(AssetTheme.surfaceRaised.opacity(0.85))
                    .frame(width: 30, height: 30)

                Image(systemName: backup.isLatest == 1 ? "icloud.fill" : "clock.arrow.circlepath")
                    .font(AppTypography.microValue)
                    .foregroundStyle(backup.isLatest == 1 ? AssetTheme.gold : AssetTheme.textSecondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(backup.uploadedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(AppTypography.meta)
                    .foregroundStyle(AssetTheme.textPrimary)

                Text(backupFileSizeLabel(for: backup))
                    .font(AppTypography.caption)
                    .foregroundStyle(AssetTheme.textSecondary)
            }

            Spacer(minLength: 8)

            if backup.isLatest == 1 {
                Text(AppLocalization.string("最新"))
                    .font(AppTypography.chartCaptionStrong)
                    .foregroundStyle(AssetTheme.goldSoft)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(AssetTheme.gold.opacity(0.12), in: Capsule())
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func backupFileSizeLabel(for backup: AssetTimeMachineCloudBackup) -> String {
        guard let fileSize = backup.fileSize else {
            return AppLocalization.string("未知大小")
        }
        return ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file)
    }

    private var heroTitle: String {
        store.indicatorState == .idle ? AppLocalization.string("启用云同步") : store.indicatorLabel
    }

    private func previewBackup(_ backup: AssetTimeMachineCloudBackup) {
        Task {
            do { recovery = try await store.prepareBackupRecovery(backup) }
            catch { store.errorMessage = error.localizedDescription }
        }
    }

    private var heroSubtitle: String? {
        switch store.indicatorState {
        case .idle:
            return nil
        case .checking:
            return nil
        case .healthy:
            return store.lastSyncAt.map { AppLocalization.format("最近同步 %@", $0.formatted(date: .abbreviated, time: .shortened)) }
        case .warning:
            if store.currentUser != nil && store.backups.isEmpty {
                return AppLocalization.string("首次同步尚未完成")
            }
            return nil
        }
    }
}

#endif
