import AppKit
import AuthenticationServices
import Charts
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

@MainActor
final class NativeNotificationCoordinator: ObservableObject {
    @Published var error: String?
    @Published var authorizationDenied = false
    private var generation = 0
    private var worker: Task<Void, Never>?
    private let presentation = NativeNotificationPresentation()

    init() {
        if !AppPreviewSession.isActive { UNUserNotificationCenter.current().delegate = presentation }
    }

    func updateAuthorization() async {
        authorizationDenied = await AssetNotificationService.authorizationStatus() == .denied
    }

    func refresh(context: ModelContext) {
        guard !AppPreviewSession.isActive else { return }
        generation += 1
        guard worker == nil else { return }
        worker = Task {
            repeat {
                let current = generation
                let defaults = UserDefaults.standard
                let enabled = defaults.bool(forKey: "app.notifications.enabled")
                let hours = defaults.object(forKey: "app.notifications.intervalHours") as? Double ?? 1
                let strategy = defaults.bool(forKey: "app.strategyNotifications.enabled")
                let selectedHour = defaults.object(forKey: "app.strategyNotifications.hour") as? Int ?? 9
                let selectedID = defaults.string(forKey: "app.strategyNotifications.templateID") ?? StrategyRebalanceDefaults.defaultTemplateID
                do {
                    var descriptor = FetchDescriptor<AssetSnapshot>(sortBy: [SortDescriptor(\.date, order: .reverse)])
                    descriptor.fetchLimit = 1
                    let snapshot = enabled ? try context.fetch(descriptor).first : nil
                    var financial = 0.0, physical = 0.0, liabilities = 0.0
                    for entry in snapshot?.entries ?? [] {
                        switch entry.item?.category?.group ?? .financial {
                        case .financial: financial += entry.resolvedAmount
                        case .physical: physical += entry.resolvedAmount
                        case .liability: liabilities += entry.resolvedAmount
                        }
                    }
                    let value = snapshot.map { _ in AssetNotificationSnapshot(totalAssets: financial + physical,
                        totalLiabilities: liabilities, financialAssets: financial, physicalAssets: physical) }
                    let granted = try await AssetNotificationService.refreshSchedule(isEnabled: enabled && value != nil,
                        intervalHours: hours, snapshot: value)
                    if enabled && !granted && current == generation { defaults.set(false, forKey: "app.notifications.enabled") }
                    error = enabled && value == nil ? AppLocalization.string("暂无记录") : nil
                } catch { self.error = error.localizedDescription }
                do {
                    let title = StrategyRebalanceDefaults.template(for: selectedID)?.title ?? AppLocalization.string("策略提醒")
                    let strategyGranted = try await AssetNotificationService.refreshStrategySchedule(isEnabled: strategy,
                        hour: selectedHour, strategyTitle: title)
                    if strategy && !strategyGranted && current == generation { defaults.set(false, forKey: "app.strategyNotifications.enabled") }
                    await updateAuthorization()
                } catch { self.error = error.localizedDescription }
                if current == generation { break }
            } while !Task.isCancelled
            worker = nil
        }
    }
}

private final class NativeNotificationPresentation: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

private enum NativePage: String, CaseIterable, Identifiable {
    case home = "首页", records = "记录", timeMachine = "时光机", quant = "量化", settings = "设置"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .home: "house"
        case .records: "square.and.pencil"
        case .timeMachine: "clock.arrow.circlepath"
        case .quant: "chart.xyaxis.line"
        case .settings: "gearshape"
        }
    }
}

private final class NativePreviewTokenStore: CloudTokenStore {
    func loadAccessToken() -> String? { nil }
    func loadRefreshToken() -> String? { nil }
    func save(accessToken: String, refreshToken: String?) throws {}
    func clear() throws {}
}

/// Test-only presentation barrier: includes the SwiftUI update and AppKit drawing turn.
private final class NativeHoverSamples: ObservableObject {
    var milliseconds: [Double] = []
}

private struct NativeHoverPresentationProbe: NSViewRepresentable {
    let startedAt: UInt64
    let samples: NativeHoverSamples

    final class ProbeView: NSView {
        var startedAt: UInt64 = 0
        var lastRequest: UInt64 = 0
        var samples: NativeHoverSamples?
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard startedAt != 0 else { return }
            samples?.milliseconds.append(Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000)
            startedAt = 0
        }
    }

    func makeNSView(context: Context) -> ProbeView { ProbeView() }
    func updateNSView(_ view: ProbeView, context: Context) {
        guard startedAt != 0, view.lastRequest != startedAt else { return }
        view.lastRequest = startedAt
        view.samples = samples
        view.startedAt = startedAt
        view.needsDisplay = true
    }
}

@MainActor
final class NativeHistoryModel: ObservableObject {
    @Published private(set) var summaries: [TimeMachineSnapshotProjection] = []
    @Published private(set) var generation = 0
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var requestedRevision: UInt64?

    func load(from container: ModelContainer, force: Bool = false) async {
        let revision = ModelStoreRevisionClock.shared.currentRevision()
        if !force, requestedRevision == revision { return }
        requestedRevision = revision
        loading = true
        error = nil
        do {
            summaries = try await BackgroundTaskWork.run {
                try await MacSnapshotSummaryCache.shared.projections(in: container, revision: revision)
            }
            guard NativeStaticTrendCanvas.validatesExtrema(summaries) else {
                throw NSError(domain: "NativeTrendSampler", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: AppLocalization.string("历史曲线采样校验失败")])
            }
            generation &+= 1
        } catch {
            self.error = error.localizedDescription
            requestedRevision = nil
        }
        loading = false
    }
}

struct NativeRootView: View {
    let startsOffline: Bool
    var isWorkspaceFixtureHost = false
    @Environment(\.modelContext) private var context
    @StateObject private var cloud = NativeRootView.makeCloudStore()
    @StateObject private var history = NativeHistoryModel()
    @StateObject private var quant = NativeQuantStore()
    @StateObject private var notifications = NativeNotificationCoordinator()
    @EnvironmentObject private var languageStore: AppLanguageStore
    @AppStorage("app.notifications.enabled") private var assetNotificationEnabled = false
    @AppStorage("app.notifications.intervalHours") private var notificationInterval = 1.0
    @AppStorage("app.strategyNotifications.enabled") private var strategyNotificationEnabled = false
    @AppStorage("app.strategyNotifications.hour") private var strategyNotificationHour = 9
    @AppStorage("app.strategyNotifications.templateID") private var strategyTemplateID = StrategyRebalanceDefaults.defaultTemplateID
    @State private var page: NativePage = .home
    @State private var recordEditor = NativeRecordEditor()
    @State private var requestedRecord: NativeRecordDestination?
    @State private var showsAccountChoice = false
    @State private var showsCloudSync = false
    @State private var showsOnboarding = false
    @AppStorage("nativeMac.onboarding.completed") private var completedOnboarding = false
    @State private var applicationIsActive = NSApp.isActive
    @State private var hasMadeAccountChoice = UserDefaults.standard.bool(forKey: "nativeMac.hasMadeAccountChoice")
    @Environment(\.scenePhase) private var scenePhase
    @State private var performanceTourStarted = false
    @Environment(\.accessibilityReduceMotion) private var systemReducedMotion
    private var reducedMotion: Bool {
        systemReducedMotion || (AppPreviewSession.isActive && ProcessInfo.processInfo.arguments.contains("-macHomeReduceMotion"))
    }

    private var allowsCloudRefresh: Bool {
        !AppPreviewSession.isActive && applicationIsActive && scenePhase == .active
            && cloud.hasToken && (!startsOffline || cloud.currentUser != nil)
    }

    private static func makeCloudStore() -> AssetTimeMachineCloudStore {
        guard AppPreviewSession.isActive else { return AssetTimeMachineCloudStore() }
        // Fixture tours must not read or migrate the signed-in user's credentials.
        let defaults = UserDefaults(suiteName: "com.flyingrtx.AssetTimeMachine.preview.\(UUID().uuidString)")!
        return AssetTimeMachineCloudStore(tokenStore: NativePreviewTokenStore(), defaults: defaults)
    }

    var body: some View {
        Group {
                    switch page {
                    case .home: NativeHomeView(history: history, cloud: cloud, openRecords: { page = .records }, openRecord: { id in
                        requestedRecord = .snapshot(id)
                        page = .records
                    }, openCloudSync: { showsCloudSync = true })
                    case .records: NativeRecordsView(history: history, cloud: cloud, editor: recordEditor, requestedDestination: $requestedRecord)
                    case .timeMachine: NativeTimeMachineView(history: history)
                    case .quant: NativeQuantView(store: quant)
                    case .settings: NativeSettingsView(history: history, cloud: cloud, notifications: notifications,
                        openCloudSync: { showsCloudSync = true }, openOnboarding: { showsOnboarding = true })
                    }
        }
        .disabled(cloud.isApplyingLocalData)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NativePalette.canvas)
        .background(AppSwitcherPrivacyShield().allowsHitTesting(false))
        .background {
            NativeDraftWindowProtection(hasChanges: { recordEditor.isDirty }, save: {
                guard recordEditor.save(container: context.container) else {
                    page = .records
                    return false
                }
                Task {
                    await history.load(from: context.container, force: true)
                    cloud.scheduleAutoSync(from: context)
                }
                return true
            }, discard: { recordEditor.discard() })
                .frame(width: 0, height: 0)
        }
        .transition(.opacity)
        .background {
            NativeWindowToolbar(page: $page, cloudSymbol: cloud.indicatorState.cloudSymbolName,
                cloudColor: cloud.indicatorState.symbolColor,
                cloudLabel: cloud.indicatorLabel, isEnabled: !cloud.isApplyingLocalData,
                openCloud: { showsCloudSync = true }, newRecord: {
                    requestedRecord = .today
                    page = .records
                }).frame(width: 0, height: 0)
            ForEach(NativePage.allCases) { destination in
                Button(AppLocalization.string(destination.rawValue)) { page = destination }
                    .keyboardShortcut(KeyEquivalent(Character(String((NativePage.allCases.firstIndex(of: destination) ?? 0) + 1))), modifiers: .command)
                    .disabled(cloud.isApplyingLocalData)
                    .hidden().accessibilityHidden(true).frame(width: 0, height: 0)
            }
        }
        .animation(NativeStyle.Motion.home(reducedMotion), value: page)
        .frame(minWidth: NativeStyle.Layout.windowMinWidth, minHeight: NativeStyle.Layout.windowMinHeight)
        .tint(NativePalette.accent)
        .onAppear {
            if ProcessInfo.processInfo.arguments.contains("-openRecordsTab") { page = .records }
            if ProcessInfo.processInfo.arguments.contains("-openTimeMachineTab") { page = .timeMachine }
            if ProcessInfo.processInfo.arguments.contains("-openQuantTab") { page = .quant }
            if ProcessInfo.processInfo.arguments.contains("-openCloudSync") { showsCloudSync = true }
            if AppPreviewSession.isActive {
                NSApplication.shared.activate(ignoringOtherApps: true)
                if ProcessInfo.processInfo.arguments.contains("-macHomeSmallWindow") {
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        if let window = NSApp.windows.first(where: { $0.isVisible }) {
                            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: NativeStyle.Layout.windowMinWidth, height: 620)), display: true)
                        }
                    }
                }
            }
        }
        .task {
            await history.load(from: context.container)
            let captureArgs = ProcessInfo.processInfo.arguments
            if AppPreviewSession.isActive, captureArgs.contains("-macWorkspaceInMemory"),
               let i = captureArgs.firstIndex(of: "-macQuantProbe"), captureArgs.indices.contains(i + 1) {
                guard isWorkspaceFixtureHost else { return }
                let proof = await NativeQuantProbe.run(store: quant, context: context, fixture: URL(fileURLWithPath: captureArgs[i + 1]))
                if let data = try? JSONSerialization.data(withJSONObject: proof) {
                    FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
                }
                var transaction = Transaction(); transaction.disablesAnimations = true
                withTransaction(transaction) { page = .quant }
                if let window = NSApp.windows.first(where: { $0.title == "资产时光机 · 独立样例" }) {
                    await NativeQuantProbe.capture(window: window, store: quant)
                }
                return
            }
            if AppPreviewSession.isActive,
               let i = captureArgs.firstIndex(of: "-macWorkspaceCaptureDir"), captureArgs.indices.contains(i + 1) {
                if captureArgs.contains("-macWorkspaceInMemory") && !isWorkspaceFixtureHost { return }
                await captureWorkspace(to: URL(fileURLWithPath: captureArgs[i + 1], isDirectory: true))
            }
            let recordArguments = ProcessInfo.processInfo.arguments
            if AppPreviewSession.isActive,
               let index = recordArguments.firstIndex(of: "-macCloudSyncProbe"), recordArguments.indices.contains(index + 1) {
                let result = await NativeCloudSyncProbe.run()
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]) {
                    FileHandle.standardOutput.write(data)
                    FileHandle.standardOutput.write(Data([10]))
                    try? data.write(to: URL(fileURLWithPath: recordArguments[index + 1]))
                }
                return
            }
            if AppPreviewSession.isActive,
               let index = recordArguments.firstIndex(of: "-macRecordEditorProbe"),
               recordArguments.indices.contains(index + 1) {
                let result = NativeRecordEditorProbe.run(container: context.container)
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]) {
                    FileHandle.standardOutput.write(data); FileHandle.standardOutput.write(Data([10]))
                    try? data.write(to: URL(fileURLWithPath: recordArguments[index + 1]))
                }
                await history.load(from: context.container, force: true)
                page = .records
            } else if AppPreviewSession.isActive && recordArguments.contains("-macRecordsPreview") {
                page = .records
            }
            if !AppPreviewSession.isActive && !startsOffline {
                if !hasMadeAccountChoice && !cloud.hasToken { showsAccountChoice = true }
            }
            presentFirstRunIfNeeded()
            if ProcessInfo.processInfo.arguments.contains("-macPerfAutoBrowse"), !performanceTourStarted {
                performanceTourStarted = true
                Task { await runPerformanceTour() }
            }
            let arguments = ProcessInfo.processInfo.arguments
            if AppPreviewSession.isActive,
               let index = arguments.firstIndex(of: "-macPerfMutationOutput"),
               arguments.indices.contains(index + 1),
               let importIndex = arguments.firstIndex(of: "-macPerfImportJSON"),
               arguments.indices.contains(importIndex + 1) {
                let outcome = await NativeMutationProbe.run(
                    context: context, history: history,
                    importJSON: URL(fileURLWithPath: arguments[importIndex + 1])
                )
                if let data = try? JSONSerialization.data(withJSONObject: outcome, options: [.prettyPrinted]) {
                    try? data.write(to: URL(fileURLWithPath: arguments[index + 1]))
                }
            }
            if AppPreviewSession.isActive,
               let index = arguments.firstIndex(of: "-macPerfVideoOutput"),
               arguments.indices.contains(index + 1) {
                let destination = URL(fileURLWithPath: arguments[index + 1])
                do {
                    let temporary = try await NativeTrendVideoExporter.export(history.summaries)
                    try FileManager.default.copyItem(at: temporary, to: destination)
                    try? FileManager.default.removeItem(at: temporary)
                } catch {
                    NSLog("[NativeMac] video probe failed: %@", String(describing: error))
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            applicationIsActive = true
            if !AppPreviewSession.isActive { Task { await notifications.updateAuthorization() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            applicationIsActive = false
        }
        .task(id: "\(assetNotificationEnabled)|\(notificationInterval)|\(strategyNotificationEnabled)|\(strategyNotificationHour)|\(strategyTemplateID)|\(history.generation)|\(languageStore.language.rawValue)") {
            notifications.refresh(context: context)
        }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { notification in
            guard notification.object is ModelContext, !cloud.isApplyingLocalData else { return }
            notifications.refresh(context: context)
        }
        .onChange(of: allowsCloudRefresh, initial: true) { _, active in
            if !AppPreviewSession.isActive { cloud.setAutomaticSyncActive(active) }
        }
        .task(id: allowsCloudRefresh) {
            guard allowsCloudRefresh else { return }
            while !Task.isCancelled {
                if !cloud.isWorking && !cloud.requiresLocalOwnershipConfirmation {
                    await cloud.refreshIfNeeded(from: context)
                }
                do { try await Task.sleep(for: .seconds(AssetTimeMachineCloudStore.foregroundCheckInterval)) }
                catch { return }
            }
        }
        .onChange(of: cloud.localDataRevision) { _, _ in
            Task {
                await history.load(from: context.container, force: true)
                presentFirstRunIfNeeded()
                NSLog("[NativeMac] cloud records refreshed count=%ld latest=%@", history.summaries.count,
                      history.summaries.last?.date.ISO8601Format() ?? "none")
            }
        }
        .onChange(of: cloud.lastSyncAt) { _, date in
            guard let date else { return }
            NSLog("[NativeMac] cloud backup applied uploaded=%@", date.ISO8601Format())
        }
        .sheet(isPresented: $showsAccountChoice, onDismiss: presentFirstRunIfNeeded) {
            NativeAccountChoice(cloud: cloud) {
                hasMadeAccountChoice = true
                UserDefaults.standard.set(true, forKey: "nativeMac.hasMadeAccountChoice")
                showsAccountChoice = false
            }
            .environment(\.modelContext, context)
        }
        .sheet(isPresented: $showsCloudSync) {
            NativeCloudSyncView(cloud: cloud)
                .environment(\.modelContext, context)
        }
        .sheet(isPresented: $showsOnboarding) {
            NativeSheet("新手引导", width: 420, height: 240, close: { completedOnboarding = true; showsOnboarding = false }) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(AppLocalization.string("先录入一项资产")).font(NativeStyle.FontRole.sectionStrong)
                    Text(AppLocalization.string("选择一项资产，记录金额，即可开始查看资产变化。"))
                        .foregroundStyle(NativePalette.secondary)
                    Spacer()
                    HStack {
                        Spacer()
                        Button(AppLocalization.string("取消")) { completedOnboarding = true; showsOnboarding = false }
                        Button(AppLocalization.string("开始记录")) {
                            completedOnboarding = true
                            showsOnboarding = false
                            requestedRecord = .today
                            page = .records
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
    }

    private func presentFirstRunIfNeeded() {
        guard !AppPreviewSession.isActive, !completedOnboarding, !showsAccountChoice,
              !cloud.hasToken || cloud.hasCompletedInitialSync else { return }
        if history.summaries.isEmpty { showsOnboarding = true }
        else { completedOnboarding = true }
    }

    // Isolated fixture-only native capture: never operates an authenticated account.
    private func captureWorkspace(to directory: URL) async {
        let stdoutCapture = ProcessInfo.processInfo.arguments.contains("-macWorkspaceCaptureStdout")
        if !stdoutCapture {
            do { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            catch { NSLog("[WorkspaceCapture] directory: %@", error.localizedDescription); return }
        }
        try? await Task.sleep(for: .milliseconds(700))
        guard let window = NSApp.windows.first(where: { $0.title == "资产时光机 · 独立样例" })
                ?? NSApp.windows.first(where: { $0.isVisible }) else { return }
        let small = ProcessInfo.processInfo.arguments.contains("-macHomeSmallWindow")
        let args = ProcessInfo.processInfo.arguments
        func dimension(_ key: String, fallback: CGFloat) -> CGFloat {
            guard let i = args.firstIndex(of: key), args.indices.contains(i + 1),
                  let value = Double(args[i + 1]), value.isFinite else { return fallback }
            return max(key == "-macCaptureWidth" ? NativeStyle.Layout.windowMinWidth : 620, CGFloat(value))
        }
        window.setFrame(NSRect(origin: window.frame.origin,
            size: NSSize(width: dimension("-macCaptureWidth", fallback: small ? NativeStyle.Layout.windowMinWidth : 820),
                         height: dimension("-macCaptureHeight", fallback: small ? 620 : 660))), display: true)
        if ProcessInfo.processInfo.arguments.contains("-macCloudCapture") {
            let originalPage = page
            cloud.currentUser = AssetTimeMachineCloudUser(id: 42, userName: "示例账户", userEmail: nil)
            let now = Date()
            cloud.lastSyncAt = now
            cloud.backups = (0..<3).map { index in
                AssetTimeMachineCloudBackup(id: 3 - index, fileName: nil, fileSize: 2_200_000,
                    storageURL: nil, uploadedAt: now.addingTimeInterval(Double(-index) * 3600),
                    lastDownloadedAt: nil, isLatest: index == 0 ? 1 : 0, note: nil)
            }
            // Presentation fixtures use an isolated store; they never submit credentials or backups.
            if args.contains("-macCloudSyncingCapture") { cloud.isWorking = true }
            if args.contains("-macCloudErrorCapture") {
                cloud.errorMessage = URLError(.notConnectedToInternet).localizedDescription
            }
            showsCloudSync = true
            try? await Task.sleep(for: .seconds(1))
            if let view = window.attachedSheet?.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]),
                   let encoded = try? JSONSerialization.data(withJSONObject: [
                    "page": "cloud", "png": data.base64EncodedString(),
                    "keptCurrentPage": page == originalPage,
                    "fixtureOnly": true
                   ]) {
                    FileHandle.standardOutput.write(encoded); FileHandle.standardOutput.write(Data([10]))
                }
            }
            return
        }
        if AppPreviewSession.isActive, ProcessInfo.processInfo.arguments.contains("-macLoginCapture") {
            if args.contains("-macLoginErrorCapture") {
                cloud.errorMessage = URLError(.cannotConnectToHost).localizedDescription
            }
            page = .settings
            try? await Task.sleep(for: .seconds(1))
            if let view = window.attachedSheet?.contentView,
               let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: rep)
                if let data = rep.representation(using: .png, properties: [:]),
                   let encoded = try? JSONSerialization.data(withJSONObject: ["page": "login", "png": data.base64EncodedString()]) {
                    FileHandle.standardOutput.write(encoded); FileHandle.standardOutput.write(Data([10]))
                }
            }
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-macWorkspaceEditorCheck") {
            let result = NativeRecordEditorProbe.run(container: context.container)
            if let encoded = try? JSONSerialization.data(withJSONObject: ["recordEditorChecks": result]) {
                FileHandle.standardOutput.write(encoded); FileHandle.standardOutput.write(Data([10]))
            }
            await history.load(from: context.container, force: true)
            recordEditor.load(id: history.summaries.last?.id, container: context.container)
        }
        for destination in [NativePage.records, .timeMachine, .quant, .settings, .home] {
            page = destination
            try? await Task.sleep(for: .milliseconds(850))
            if let data = NativeWindowCapture.png(window) {
                if stdoutCapture {
                    let record = ["page": destination.rawValue, "png": data.base64EncodedString()]
                    if let encoded = try? JSONSerialization.data(withJSONObject: record) {
                        FileHandle.standardOutput.write(encoded); FileHandle.standardOutput.write(Data([10]))
                    }
                } else {
                    do { try data.write(to: directory.appending(path: "\(destination.rawValue).png"), options: .atomic) }
                    catch { NSLog("[WorkspaceCapture] file: %@", error.localizedDescription) }
                }
            }
        }
        page = .records

    }
    private func runPerformanceTour() async {
        let arguments = ProcessInfo.processInfo.arguments
        let rounds: Int = {
            guard let index = arguments.firstIndex(of: "-macPerfContinuousRounds"),
                  arguments.indices.contains(index + 1) else { return 1 }
            return min(max(Int(arguments[index + 1]) ?? 1, 1), 10)
        }()
        for round in 1...rounds {
            for destination in [NativePage.records, .timeMachine, .quant, .settings, .home] {
                page = destination
                try? await Task.sleep(for: destination == .timeMachine ? .seconds(5) : .seconds(1))
            }
            if let index = arguments.firstIndex(of: "-macPerfRoundMarkerPrefix"),
               arguments.indices.contains(index + 1) {
                try? "finished".write(toFile: "\(arguments[index + 1])-\(round).done",
                                      atomically: true, encoding: .utf8)
            }
            if round < rounds { try? await Task.sleep(for: .seconds(32)) }
        }
        if let index = arguments.firstIndex(of: "-macPerfCompletePath"), arguments.indices.contains(index + 1) {
            try? "finished".write(toFile: arguments[index + 1], atomically: true, encoding: .utf8)
        }
    }

}

/// AppKit owns the window chrome, so preview windows and restored application windows
/// share the same real toolbar without adding a second header to every page.
private struct NativeWindowToolbar: NSViewRepresentable {
    @Binding var page: NativePage
    let cloudSymbol: String
    let cloudColor: Color
    let cloudLabel: String
    let isEnabled: Bool
    let openCloud: () -> Void
    let newRecord: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Anchor {
        let view = Anchor()
        view.coordinator = context.coordinator
        return view
    }
    func updateNSView(_ view: Anchor, context: Context) {
        context.coordinator.owner = self
        if let window = view.window { context.coordinator.attach(to: window) }
        context.coordinator.update()
    }
    static func dismantleNSView(_ view: Anchor, coordinator: Coordinator) {
        if coordinator.window?.toolbar === coordinator.toolbar { coordinator.window?.toolbar = nil }
    }

    final class Anchor: NSView {
        weak var coordinator: Coordinator?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { coordinator?.attach(to: window) }
        }
    }

    final class Coordinator: NSObject, NSToolbarDelegate {
        static let brand = NSToolbarItem.Identifier("native.workspace.brand")
        static let navigation = NSToolbarItem.Identifier("native.workspace.navigation")
        static let cloud = NSToolbarItem.Identifier("native.workspace.cloud")
        static let add = NSToolbarItem.Identifier("native.workspace.add")
        var owner: NativeWindowToolbar
        weak var window: NSWindow?
        let toolbar = NSToolbar(identifier: "native.workspace.toolbar")
        private var navigation: NSSegmentedControl?
        private var cloud: NSButton?
        private var add: NSButton?
        private weak var brandTitle: NSTextField?

        init(_ owner: NativeWindowToolbar) {
            self.owner = owner
            super.init()
            toolbar.delegate = self
            toolbar.displayMode = .iconOnly
            toolbar.sizeMode = .regular
            toolbar.allowsUserCustomization = false
            toolbar.autosavesConfiguration = false
        }
        func attach(to window: NSWindow) {
            guard self.window !== window || window.toolbar !== toolbar else { update(); return }
            self.window = window
            window.toolbarStyle = .unifiedCompact
            window.titleVisibility = .hidden
            window.titlebarSeparatorStyle = .line
            window.toolbar = toolbar
            update()
        }
        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [Self.brand, .flexibleSpace, Self.navigation, .flexibleSpace, Self.cloud, Self.add]
        }
        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarDefaultItemIdentifiers(toolbar)
        }
        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                     willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.isBordered = false
            if #available(macOS 26.0, *) { item.style = .plain }
            switch identifier {
            case Self.brand:
                let mark = NSImageView(image: NSImage(named: "brand_logo")
                    ?? NSImage(systemSymbolName: "hourglass", accessibilityDescription: nil)!)
                mark.image?.isTemplate = false
                mark.imageScaling = .scaleProportionallyDown
                mark.translatesAutoresizingMaskIntoConstraints = false
                mark.widthAnchor.constraint(equalToConstant: 16).isActive = true
                mark.heightAnchor.constraint(equalToConstant: 16).isActive = true
                let title = NSTextField(labelWithString: AppLocalization.string("资产时光机"))
                brandTitle = title
                title.font = .systemFont(ofSize: 13, weight: .medium)
                let stack = NSStackView(views: [mark, title])
                stack.spacing = 6; stack.alignment = .centerY
                stack.frame = NSRect(x: 0, y: 0, width: 110, height: 28)
                item.view = stack
                item.visibilityPriority = .low
            case Self.navigation:
                let control = NSSegmentedControl(labels: NativePage.allCases.map { AppLocalization.string($0.rawValue) },
                    trackingMode: .selectOne, target: self, action: #selector(selectPage(_:)))
                control.segmentStyle = .rounded
                control.font = .systemFont(ofSize: 13)
                control.selectedSegmentBezelColor = NSColor(NativePalette.accent)
                for index in NativePage.allCases.indices { control.setWidth(58, forSegment: index) }
                control.frame = NSRect(x: 0, y: 0, width: 294, height: 28)
                control.setAccessibilityIdentifier("native.workspace.navigation")
                navigation = control; item.view = control
                item.visibilityPriority = .high
            case Self.cloud:
                item.label = AppLocalization.string("云同步")
                let button = NSButton(image: NSImage(systemSymbolName: owner.cloudSymbol, accessibilityDescription: AppLocalization.string("云同步"))!,
                                      target: self, action: #selector(showCloud))
                button.bezelStyle = .texturedRounded; button.isBordered = false
                button.frame = NSRect(x: 0, y: 0, width: 28, height: 28)
                cloud = button; item.view = button
                item.visibilityPriority = .high
            case Self.add:
                let button = NSButton(title: AppLocalization.string("新增记录"), target: self, action: #selector(createRecord))
                button.bezelStyle = .rounded; button.controlSize = .regular
                button.font = .systemFont(ofSize: 13, weight: .medium)
                button.bezelColor = AppPreviewSession.isActive ? nil : NSColor(NativePalette.accent)
                button.frame = NSRect(x: 0, y: 0, width: 86, height: 28)
                add = button; item.view = button
                item.visibilityPriority = .high
                if #available(macOS 26.0, *), !AppPreviewSession.isActive {
                    item.style = .prominent
                    item.backgroundTintColor = NSColor(NativePalette.accent)
                }
            default: return nil
            }
            update()
            return item
        }
        func update() {
            brandTitle?.stringValue = AppLocalization.string("资产时光机")
            let english = AppLocalization.currentLocale.language.languageCode?.identifier == "en"
            if let navigation {
                let width: CGFloat = english ? 105 : 58
                for index in NativePage.allCases.indices { navigation.setWidth(width, forSegment: index) }
                navigation.setFrameSize(NSSize(width: width * CGFloat(NativePage.allCases.count) + 4, height: 28))
            }
            for (index, page) in NativePage.allCases.enumerated() {
                navigation?.setLabel(AppLocalization.string(page.rawValue), forSegment: index)
            }
            add?.title = AppLocalization.string("新增记录")
            navigation?.selectedSegment = NativePage.allCases.firstIndex(of: owner.page) ?? 0
            navigation?.isEnabled = owner.isEnabled
            navigation?.selectedSegmentBezelColor = NSColor(NativePalette.accent)
            cloud?.image = NSImage(systemSymbolName: owner.cloudSymbol, accessibilityDescription: AppLocalization.string("云同步"))
            cloud?.contentTintColor = NSColor(owner.cloudColor)
            cloud?.toolTip = owner.cloudLabel
            cloud?.setAccessibilityLabel(AppLocalization.string("云同步") + "，" + owner.cloudLabel)
            cloud?.isEnabled = owner.isEnabled
            add?.isEnabled = owner.isEnabled
            let prominentAdd = owner.page == .home && !AppPreviewSession.isActive
            add?.bezelColor = prominentAdd ? NSColor(NativePalette.accent) : nil
            if #available(macOS 26.0, *),
               let item = toolbar.items.first(where: { $0.itemIdentifier == Self.add }) {
                item.style = prominentAdd ? .prominent : .plain
                item.backgroundTintColor = prominentAdd ? NSColor(NativePalette.accent) : nil
            }
        }
        @objc private func selectPage(_ sender: NSSegmentedControl) {
            guard owner.isEnabled, NativePage.allCases.indices.contains(sender.selectedSegment) else { return }
            owner.page = NativePage.allCases[sender.selectedSegment]
        }
        @objc private func showCloud() { if owner.isEnabled { owner.openCloud() } }
        @objc private func createRecord() { if owner.isEnabled { owner.newRecord() } }
    }
}

struct NativePageHeader: View {
    let title: String
    let subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(AppLocalization.string(title)).font(NativeStyle.FontRole.pageTitle)
            if let subtitle { Text(subtitle).font(NativeStyle.FontRole.caption).foregroundStyle(NativePalette.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NativeCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NativePalette.surface, in: RoundedRectangle(cornerRadius: NativeStyle.Radius.panel))
            .overlay(RoundedRectangle(cornerRadius: NativeStyle.Radius.panel).strokeBorder(NativePalette.line))
    }
}

private func money(_ value: Double) -> String {
    value.formatted(.currency(code: "CNY").precision(.fractionLength(2)))
}

private func displayDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle().year().month().day().locale(AppLocalization.currentLocale))
}

struct NativeTimeMachineComparison {
    let amount: Double?
    let percentage: Double?

    init(current: Double?, baseline: Double?) {
        guard let current, let baseline, current.isFinite, baseline.isFinite,
              (current - baseline).isFinite else {
            amount = nil; percentage = nil
            return
        }
        amount = current - baseline
        let ratio = baseline == 0 ? nil : amount.map { $0 / abs(baseline) }
        percentage = ratio.flatMap { $0.isFinite ? $0 : nil }
    }
}

struct NativeTimeMachineView: View {
    @AppStorage("dashboard.amountsVisible", store: AppPrivacyPreferences.defaults) private var amountsVisible = true
    private enum StageMode: String, CaseIterable, Identifiable {
        case trend = "资产走势"
        case calendar = "净资产变动"
        var id: String { rawValue }
    }
    private struct DetailRow: Identifiable {
        let id: UUID
        let name: String
        let amount: Double
        let order: Int
        let icon: String?
        let group: AssetGroup?
    }
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @ObservedObject var history: NativeHistoryModel
    @State private var mode: StageMode = .trend
    @State private var selectedIndex: Int?
    @State private var hoveredIndex: Int?
    @State private var hoveredAssetID: UUID?
    @State private var selectedSnapshot: AssetSnapshot?
    @State private var detailRows: [DetailRow] = []
    @State private var detailError: String?
    @State private var videoTask: Task<Void, Never>?
    @State private var isExportingVideo = false
    @State private var videoError: String?
    @State private var detailFetchSamples: [Double] = []
    @StateObject private var hoverSamples = NativeHoverSamples()
    @State private var hoverStartedAt: UInt64 = 0
    @State private var visibleMonths = 6
    @State private var chartData: [TimeMachineSnapshotProjection] = []
    @State private var chartStart = 0
    @State private var chartRevision = 0
    @State private var showsTotalAssets = true
    @State private var showsGoldEquivalent = false
    @AppStorage(AssetChangePreferences.key, store: AssetChangePreferences.defaults)
    private var changeColorRaw = AssetChangeColorScheme.region.rawValue
    private var changeColors: AssetChangeColorScheme { AssetChangeColorScheme(rawValue: changeColorRaw) ?? .region }

    private var summaries: [TimeMachineSnapshotProjection] { history.summaries }
    private var activeIndex: Int? { hoveredIndex ?? selectedIndex }
    private var active: TimeMachineSnapshotProjection? {
        guard let activeIndex, summaries.indices.contains(activeIndex) else { return nil }
        return summaries[activeIndex]
    }
    private var selectedSummary: TimeMachineSnapshotProjection? {
        guard let selectedIndex, summaries.indices.contains(selectedIndex) else { return nil }
        return summaries[selectedIndex]
    }
    private var chartSelectedIndex: Int? {
        guard let selectedIndex else { return nil }
        let translated = selectedIndex - chartStart
        return chartData.indices.contains(translated) ? translated : nil
    }
    private var isShowingLatest: Bool {
        guard let selectedIndex else { return true }
        return selectedIndex >= summaries.count - 1
    }
    private var dateRailIndices: [Int] {
        guard !summaries.isEmpty else { return [] }
        let center = selectedIndex ?? summaries.count - 1
        let lower = max(0, min(center - 4, summaries.count - 9))
        return Array(lower..<min(lower + 9, summaries.count))
    }

    var body: some View {
        GeometryReader { geometry in
            let splitLayout = geometry.size.width >= 800
            let compact = geometry.size.width < 960
            let inspectorWidth = min(332, max(268, floor(geometry.size.width * 0.29)))
            let stageWidth = splitLayout ? max(1, geometry.size.width - inspectorWidth - 0.5) : geometry.size.width

            if splitLayout {
                HStack(spacing: 0) {
                    cinemaStage(width: stageWidth, compact: compact)
                        .frame(width: stageWidth, height: geometry.size.height)
                        .clipped()

                    Rectangle()
                        .fill(NativeTimeMachinePalette.hairline)
                        .frame(width: 0.5)

                    inspectorPane(embedded: false, compact: compact)
                        .frame(width: inspectorWidth, height: geometry.size.height)
                        .background(NativeTimeMachinePalette.inspector)
                        .clipped()
                }
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        cinemaStage(width: stageWidth, compact: true)
                            .frame(minHeight: 540)
                        Rectangle()
                            .fill(NativeTimeMachinePalette.hairline)
                            .frame(height: 0.5)
                        inspectorPane(embedded: true, compact: true)
                            .background(NativeTimeMachinePalette.inspector)
                    }
                }
            }
        }
        .modifier(NativeWorkspaceSurface())
        .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: isExportingVideo)
        .overlay(alignment: .topLeading) {
            if AppPreviewSession.isActive,
               ProcessInfo.processInfo.arguments.contains("-macPerfInteractionOutput") {
                NativeHoverPresentationProbe(startedAt: hoverStartedAt, samples: hoverSamples)
                    .frame(width: 1, height: 1).allowsHitTesting(false)
            }
        }
        .onChange(of: selectedIndex) { _, newIndex in
            hoveredAssetID = nil
            loadDetail(at: newIndex)
        }
        .onChange(of: visibleMonths) { _, _ in rebuildChartData() }
        .onChange(of: history.generation) { _, _ in rebuildChartData() }
        .onChange(of: summaries.count) { _, count in
            if selectedIndex == nil, count > 0 { selectedIndex = count - 1 }
        }
        .onAppear {
            if AppPreviewSession.isActive, ProcessInfo.processInfo.arguments.contains("-openTimeMachineCalendar") {
                mode = .calendar
            }
            rebuildChartData()
            if selectedIndex == nil, !summaries.isEmpty { selectedIndex = summaries.count - 1 }
        }
        .onDisappear {
            selectedSnapshot = nil
            detailRows = []
            chartData = []
            hoveredIndex = nil
            hoveredAssetID = nil
            videoTask?.cancel()
            videoTask = nil
        }
        .task {
            guard ProcessInfo.processInfo.arguments.contains("-macPerfAutoBrowse"), summaries.count > 1 else { return }
            visibleMonths = 1200
            try? await Task.sleep(for: .milliseconds(100))
            let step = max(1, summaries.count / 150)
            for (position, index) in stride(from: 0, to: summaries.count, by: step).enumerated() {
                guard !Task.isCancelled else { break }
                hoverStartedAt = DispatchTime.now().uptimeNanoseconds
                hoveredIndex = index
                if position.isMultiple(of: 15) { selectedIndex = index }
                try? await Task.sleep(for: .milliseconds(15))
            }
            hoveredIndex = nil
            selectedIndex = summaries.count - 1
            try? await Task.sleep(for: .milliseconds(100))
            let arguments = ProcessInfo.processInfo.arguments
            if let index = arguments.firstIndex(of: "-macPerfInteractionOutput"),
               arguments.indices.contains(index + 1), !detailFetchSamples.isEmpty {
                let sorted = detailFetchSamples.sorted()
                let position = min(sorted.count - 1, Int(ceil(Double(sorted.count) * 0.95)) - 1)
                var result: [String: Double] = [
                    "detailFetchP95Milliseconds": sorted[position],
                    "sampleCount": Double(sorted.count)
                ]
                let hover = hoverSamples.milliseconds.sorted()
                if !hover.isEmpty {
                    let p95 = min(hover.count - 1, Int(ceil(Double(hover.count) * 0.95)) - 1)
                    result["hoverPresentationP95Milliseconds"] = hover[p95]
                    result["hoverSampleCount"] = Double(hover.count)
                }
                if let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted]) {
                    try? data.write(to: URL(fileURLWithPath: arguments[index + 1]))
                }
            }
        }
    }

    // MARK: - Left Cinema Stage

    private func cinemaStage(width: CGFloat, compact: Bool) -> some View {
        let padH: CGFloat = compact ? 24 : 36
        let padTop: CGFloat = compact ? 20 : 28
        return ZStack(alignment: .bottom) {
            stageBackdrop

            VStack(alignment: .leading, spacing: 0) {
                heroHeader(stageWidth: width, compact: compact)
                    .padding(.horizontal, padH)
                    .padding(.top, padTop)

                Group {
                    if mode == .trend {
                        trendStage(padH: padH, compact: compact)
                            .transition(.opacity)
                    } else {
                        calendarStage(padH: padH)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: mode)

                if let videoError {
                    Text(videoError)
                        .font(NativeStyle.FontRole.caption)
                        .foregroundStyle(AssetTheme.accentOrange)
                        .padding(.horizontal, padH)
                        .padding(.bottom, 6)
                }
            }
            .padding(.bottom, compact ? 68 : 78)

            floatingGlassDock(stageWidth: width, compact: compact)
                .padding(.horizontal, padH)
                .padding(.bottom, compact ? 18 : 24)
        }
    }

    private var stageBackdrop: some View {
        ZStack {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [NativePalette.canvas, NativeTimeMachinePalette.cinemaDepth]
                    : [NativePalette.canvas, NativePalette.canvas],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [
                    NativePalette.accent.opacity(colorScheme == .dark ? 0.055 : 0.032),
                    .clear
                ],
                center: UnitPoint(x: 0.72, y: 0.42),
                startRadius: 20,
                endRadius: 420
            )
        }
        .allowsHitTesting(false)
    }

    private func heroHeader(stageWidth: CGFloat, compact: Bool) -> some View {
        let assets = active?.totalAssets ?? 0
        let liabilities = active?.totalLiabilities ?? 0
        let net = assets - liabilities
        let debtRatio = assets > 0 && liabilities > 0 ? liabilities / assets : nil
        let periodTint = periodComparison.amount.map { NativeTimeMachinePalette.semanticColor($0, scheme: changeColors) } ?? NativePalette.secondary
        let inlineHeroDelta = stageWidth < 660
        let dividerPad: CGFloat = compact ? 9 : 13

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(AppLocalization.string("主资产"))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(NativePalette.secondary)
                            .fixedSize()
                        if hoveredIndex != nil, let active {
                            Circle()
                                .fill(NativePalette.accent)
                                .frame(width: 5.5, height: 5.5)
                            Text(active.date.formatted(Date.FormatStyle().year().month().day()
                                .locale(AppLocalization.currentLocale)))
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(NativePalette.accent)
                                .transition(.opacity)
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        NativeEditorialMoney(
                            amount: assets,
                            heroSize: compact ? 38 : 46,
                            reducedMotion: reducedMotion || NativeHomeStyle.previewReduced
                        )
                        if inlineHeroDelta, let amount = previousComparison.amount {
                            inlineDelta(amount: amount, percentage: previousComparison.percentage, compact: true)
                        }
                    }
                }

                Spacer(minLength: 10)

                NativeGlassModeSwitcher(
                    selection: $mode,
                    reducedMotion: reducedMotion || NativeHomeStyle.previewReduced
                )
                .fixedSize()
            }

            HStack(alignment: .firstTextBaseline, spacing: 0) {
                if !inlineHeroDelta, let amount = previousComparison.amount {
                    inlineDelta(amount: amount, percentage: previousComparison.percentage, compact: compact)
                    inlineDivider(padding: dividerPad)
                }
                inlineStat(label: "净资产", compact: compact) {
                    Text(money(net))
                        .font(.system(size: compact ? 12 : 13, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                        .financialPrivacy()
                }
                inlineDivider(padding: dividerPad)
                inlineStat(label: "负债", compact: compact) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(money(liabilities))
                            .font(.system(size: compact ? 12 : 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(NativePalette.text)
                            .financialPrivacy()
                        if !compact, let debtRatio {
                            Text(debtRatio.formatted(.percent.precision(.fractionLength(1))))
                                .font(.system(size: 11)).monospacedDigit()
                                .foregroundStyle(NativePalette.secondary.opacity(0.75))
                                .financialPrivacy()
                        }
                    }
                }
                inlineDivider(padding: dividerPad)
                inlineStat(label: "较期初", compact: compact) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(periodComparison.amount.map(signedMoney) ?? "—")
                            .font(.system(size: compact ? 12 : 13, weight: .medium)).monospacedDigit()
                            .foregroundStyle(periodTint)
                            .financialPrivacy()
                        if let pct = periodComparison.percentage {
                            Text(comparisonPercentage(pct))
                                .font(.system(size: compact ? 11 : 12, weight: .medium)).monospacedDigit()
                                .foregroundStyle(periodTint.opacity(0.85))
                                .financialPrivacy()
                        }
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.72)
            .padding(.top, 10)
        }
        .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: active?.id)
    }

    private func inlineDelta(amount: Double, percentage: Double?, compact: Bool) -> some View {
        let tint = NativeTimeMachinePalette.semanticColor(amount, scheme: changeColors)
        let arrow = amount > 0 ? "arrow.up.right" : (amount < 0 ? "arrow.down.right" : "minus")
        return HStack(alignment: .firstTextBaseline, spacing: 3.5) {
            Image(systemName: arrow)
                .font(.system(size: 9.5, weight: .bold))
            Text(signedMoney(amount))
                .monospacedDigit()
            if let percentage {
                Text(comparisonPercentage(percentage))
                    .monospacedDigit()
                    .opacity(0.85)
            }
        }
        .font(.system(size: compact ? 12 : 13, weight: .semibold))
        .foregroundStyle(tint)
        .lineLimit(1)
        .minimumScaleFactor(0.78)
        .financialPrivacy()
    }

    private func inlineStat<Content: View>(label: String, compact: Bool, @ViewBuilder value: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: compact ? 4 : 6) {
            Text(AppLocalization.string(label))
                .font(.system(size: compact ? 11 : 12))
                .foregroundStyle(NativePalette.secondary)
            value()
        }
    }

    private func inlineDivider(padding: CGFloat) -> some View {
        Rectangle()
            .fill(NativeTimeMachinePalette.hairline)
            .frame(width: 0.5, height: 11)
            .padding(.horizontal, padding)
    }

    private func trendStage(padH: CGFloat, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            seriesLegendBar
                .padding(.top, compact ? 18 : 26)

            NativeTimeMachineChart(
                summaries: chartData,
                revision: "\(chartRevision)-\(showsTotalAssets)",
                showsTotalAssets: showsTotalAssets,
                showsGoldEquivalent: showsGoldEquivalent,
                selection: chartSelectedIndex,
                onHover: { local in hoveredIndex = local.map { $0 + chartStart } },
                onSelect: { selectedIndex = $0 + chartStart; hoveredIndex = nil }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .financialPrivacy()
        }
        .padding(.horizontal, padH)
        .padding(.bottom, compact ? 14 : 20)
    }

    private var seriesLegendBar: some View {
        let emerald = NativeTimeMachinePalette.sageSemantic
        return HStack(spacing: 16) {
            HStack(spacing: 6) {
                Circle().fill(NativePalette.accent).frame(width: 6, height: 6)
                Text(AppLocalization.string("净资产"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(NativePalette.text)
            }
            Button { showsTotalAssets.toggle() } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(showsTotalAssets ? NativePalette.chartSecondary : .clear)
                        .overlay(Circle().strokeBorder(NativePalette.chartSecondary.opacity(0.65), lineWidth: 1))
                        .frame(width: 6, height: 6)
                    Text(AppLocalization.string("总资产"))
                        .font(.system(size: 11.5, weight: showsTotalAssets ? .medium : .regular))
                        .foregroundStyle(showsTotalAssets ? NativePalette.secondary : NativePalette.secondary.opacity(0.5))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            Button { showsGoldEquivalent.toggle() } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(showsGoldEquivalent ? emerald : .clear)
                        .overlay(Circle().strokeBorder(showsGoldEquivalent ? emerald : NativePalette.secondary.opacity(0.5), lineWidth: 1))
                        .frame(width: 6, height: 6)
                    Text(AppLocalization.string("等值黄金"))
                        .font(.system(size: 11.5, weight: showsGoldEquivalent ? .medium : .regular))
                        .foregroundStyle(showsGoldEquivalent ? emerald : NativePalette.secondary.opacity(0.8))
                    if showsGoldEquivalent {
                        Text(active.flatMap(NativeGoldEquivalentPlot.value)
                            .map { $0.formatted(.number.precision(.fractionLength(0...4))) + " g" } ?? "—")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(emerald)
                            .financialPrivacy()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func calendarStage(padH: CGFloat) -> some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 0) {
                Rectangle()
                    .fill(NativeTimeMachinePalette.hairline)
                    .frame(height: 0.5)
                    .padding(.vertical, 20)
                NativeAssetChangeCalendar(summaries: summaries, revision: history.generation,
                    selectedID: active?.id, selectedDate: active?.date) { id in
                    if let index = summaries.firstIndex(where: { $0.id == id }) {
                        selectedIndex = index; hoveredIndex = nil
                        if index < chartStart { visibleMonths = 1200 }
                    }
                }
                .financialPrivacy()
            }
            .padding(.horizontal, padH)
            .padding(.bottom, 16)
        }
    }

    // MARK: - Floating macOS 26 Liquid Glass Control Dock

    private func floatingGlassDock(stageWidth: CGFloat, compact: Bool) -> some View {
        let compactDate = stageWidth < 680
        let showsExportLabel = stageWidth >= 740
        return NativeGlassDockContainer(spacing: compact ? 8 : 10) {
            HStack(spacing: compact ? 8 : 10) {
                dockDateCapsule(compact: compactDate)
                if mode == .trend {
                    NativeGlassRangeCapsule(
                        selection: $visibleMonths,
                        reducedMotion: reducedMotion || NativeHomeStyle.previewReduced
                    )
                    .transition(.opacity)
                }
                dockUtilityCapsule(showsExportLabel: showsExportLabel)
            }
        }
        .animation(NativeStyle.Motion.home(reducedMotion), value: mode)
        .animation(NativeStyle.Motion.home(reducedMotion), value: isShowingLatest)
    }

    private func dockDateCapsule(compact: Bool) -> some View {
        HStack(spacing: 2) {
            NativeDockIconButton(systemName: "chevron.left", disabled: (selectedIndex ?? 0) <= 0) {
                stepDate(-1)
            }
            Menu {
                ForEach(dateRailIndices, id: \.self) { index in
                    Button {
                        selectedIndex = index
                        hoveredIndex = nil
                    } label: {
                        if index == selectedIndex {
                            Label(dateRailLabel(at: index), systemImage: "checkmark")
                        } else {
                            Text(dateRailLabel(at: index))
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    if hoveredIndex != nil {
                        Circle()
                            .fill(NativePalette.accent)
                            .frame(width: 5, height: 5)
                    }
                    Text(activeDateLabel(compact: compact))
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                }
                .padding(.horizontal, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(summaries.isEmpty)

            NativeDockIconButton(systemName: "chevron.right", disabled: summaries.isEmpty || isShowingLatest) {
                stepDate(1)
            }

            if !summaries.isEmpty, !isShowingLatest {
                Rectangle()
                    .fill(NativeTimeMachinePalette.hairline)
                    .frame(width: 0.5, height: 14)
                    .padding(.horizontal, 2)
                Button {
                    selectedIndex = summaries.count - 1
                    hoveredIndex = nil
                } label: {
                    Text(AppLocalization.string("最新"))
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(NativePalette.accent)
                        .padding(.horizontal, 7)
                        .frame(height: 26)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 36)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }

    private func dockUtilityCapsule(showsExportLabel: Bool) -> some View {
        HStack(spacing: 2) {
            if history.loading {
                ProgressView().controlSize(.mini).padding(.horizontal, 4)
            }
            NativeDockHoverSlot {
                AmountPrivacyButton()
                    .foregroundStyle(NativePalette.text.opacity(0.82))
            }
            Rectangle()
                .fill(NativeTimeMachinePalette.hairline)
                .frame(width: 0.5, height: 14)
            NativeDockHoverAction(disabled: isExportingVideo || summaries.count < 2, helpText: AppLocalization.string("导出视频")) {
                startVideoExport()
            } label: {
                HStack(spacing: 5) {
                    if isExportingVideo {
                        ProgressView().controlSize(.mini).frame(width: 13, height: 13)
                    } else {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 12, weight: .medium))
                    }
                    if showsExportLabel {
                        Text(AppLocalization.string("导出视频"))
                            .font(.system(size: 11.5, weight: .medium))
                            .fixedSize()
                    }
                }
                .padding(.horizontal, showsExportLabel ? 9 : 7)
                .frame(minWidth: 28, minHeight: 28)
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 36)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }

    private func activeDateLabel(compact: Bool) -> String {
        guard let active else { return AppLocalization.string("选择日期") }
        if compact {
            return active.date.formatted(Date.FormatStyle().year().month(.twoDigits).day(.twoDigits)
                .locale(AppLocalization.currentLocale))
        }
        return active.date.formatted(Date.FormatStyle().year().month().day().weekday(.abbreviated)
            .locale(AppLocalization.currentLocale))
    }

    // MARK: - Right Native Inspector Pane (Donut + Minimalist Snapshot)

    private func inspectorPane(embedded: Bool, compact: Bool) -> some View {
        let assets = detailRows.filter { $0.group != .liability }
        let liabilities = detailRows.filter { $0.group == .liability }
        let padH: CGFloat = compact ? 18 : 22
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(AppLocalization.string("当天资产明细"))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(NativePalette.text)
                    Spacer()
                    Text(AppLocalization.format("%d 项", detailRows.count))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                }
                if let selectedSummary {
                    Text(selectedSummary.date.formatted(Date.FormatStyle().year().month().day().weekday(.abbreviated)
                        .locale(AppLocalization.currentLocale)))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                }
            }
            .padding(.horizontal, padH)
            .padding(.top, compact ? 20 : 26)
            .padding(.bottom, 12)

            if selectedSnapshot != nil, !assets.isEmpty {
                NativeAssetDonut(
                    slices: assets.enumerated().map { index, row in
                        .init(id: row.id, name: row.name, amount: max(0, row.amount), color: NativeTimeMachinePalette.tonalSwatch(at: index))
                    },
                    hoveredID: $hoveredAssetID,
                    diameter: compact ? 112 : 128
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 10 : 14)
            }

            Rectangle()
                .fill(NativeTimeMachinePalette.hairline)
                .frame(height: 0.5)
                .padding(.horizontal, padH)

            if embedded {
                inspectorContent(assets: assets, liabilities: liabilities, padH: padH)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    inspectorContent(assets: assets, liabilities: liabilities, padH: padH)
                }
            }
        }
    }

    private func inspectorContent(assets: [DetailRow], liabilities: [DetailRow], padH: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if selectedSnapshot != nil {
                if !assets.isEmpty {
                    inspectorGroup(title: "资产", rows: assets, isLiability: false)
                }
                if !liabilities.isEmpty {
                    inspectorGroup(title: "负债", rows: liabilities, isLiability: true)
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(NativePalette.secondary.opacity(0.5))
                    Text(detailError ?? AppLocalization.string("选择日期查看明细"))
                        .font(NativeStyle.FontRole.body)
                        .foregroundStyle(NativePalette.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .padding(.horizontal, max(10, padH - 8))
        .padding(.vertical, 16)
    }

    private func inspectorGroup(title: String, rows: [DetailRow], isLiability: Bool) -> some View {
        let total = rows.reduce(0) { $0 + abs($1.amount) }
        let signedTotal = rows.reduce(0) { $0 + $1.amount }
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(AppLocalization.string(title))
                Spacer()
                Text(money(signedTotal))
                    .monospacedDigit()
                    .financialPrivacy()
            }
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(NativePalette.secondary.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.bottom, 4)

            LazyVStack(spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, entry in
                    let share = total > 0 ? min(1, abs(entry.amount) / total) : 0
                    let tone = isLiability
                        ? NativeTimeMachinePalette.liabilityTone
                        : NativeTimeMachinePalette.tonalSwatch(at: index)
                    NativeMinimalInspectorRow(
                        name: entry.name,
                        amountText: money(entry.amount),
                        share: share,
                        iconKey: entry.icon,
                        group: entry.group,
                        tone: tone,
                        highlighted: !isLiability && hoveredAssetID == entry.id,
                        onHover: { inside in
                            guard !isLiability else { return }
                            hoveredAssetID = inside ? entry.id : (hoveredAssetID == entry.id ? nil : hoveredAssetID)
                        }
                    )
                }
            }
        }
    }

    // MARK: - Data & Helpers

    private func signedMoney(_ value: Double) -> String {
        guard value != 0 else { return money(0) }
        return value.formatted(.currency(code: "CNY").precision(.fractionLength(2)).sign(strategy: .always()))
    }

    private var activeNetAssets: Double? {
        active.map { $0.totalAssets - $0.totalLiabilities }
    }
    private var previousComparison: NativeTimeMachineComparison {
        let previous = activeIndex.flatMap { index -> Double? in
            guard summaries.indices.contains(index - 1) else { return nil }
            return summaries[index - 1].totalAssets - summaries[index - 1].totalLiabilities
        }
        return NativeTimeMachineComparison(current: activeNetAssets, baseline: previous)
    }
    private var periodComparison: NativeTimeMachineComparison {
        let first = (activeIndex.map { $0 >= chartStart } == true)
            ? chartData.first.map { $0.totalAssets - $0.totalLiabilities } : nil
        return NativeTimeMachineComparison(current: activeNetAssets, baseline: first)
    }
    private func comparisonPercentage(_ value: Double?) -> String {
        value.map { $0.formatted(.percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false))) } ?? "—"
    }
    private func stepDate(_ delta: Int) {
        guard !summaries.isEmpty else { return }
        selectedIndex = min(summaries.count - 1, max(0, (selectedIndex ?? summaries.count - 1) + delta))
        hoveredIndex = nil
    }
    private func rebuildChartData() {
        chartRevision &+= 1
        hoveredIndex = nil
        guard !summaries.isEmpty else {
            chartStart = 0
            chartData = []
            return
        }
        chartStart = chartStartIndex
        chartData = Array(summaries[chartStart...])
    }
    private var chartStartIndex: Int {
        guard let last = summaries.last else { return 0 }
        let cutoff = Calendar.current.date(byAdding: .month, value: -visibleMonths, to: last.date) ?? .distantPast
        var lower = 0
        var upper = summaries.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if summaries[middle].date < cutoff { lower = middle + 1 } else { upper = middle }
        }
        return min(lower, summaries.count - 1)
    }
    private func dateRailLabel(at index: Int) -> String {
        let day = summaries[index].date
        let repeated = (index > 0 && Calendar.current.isDate(day, inSameDayAs: summaries[index - 1].date))
            || (index + 1 < summaries.count && Calendar.current.isDate(day, inSameDayAs: summaries[index + 1].date))
        if repeated { return day.formatted(.dateTime.month(.twoDigits).day(.twoDigits).hour().minute()) }
        return day.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }
    private func loadDetail(at index: Int?) {
        let started = DispatchTime.now().uptimeNanoseconds
        defer {
            if AppPreviewSession.isActive, ProcessInfo.processInfo.arguments.contains("-macPerfInteractionOutput") {
                let elapsed = DispatchTime.now().uptimeNanoseconds - started
                detailFetchSamples.append(Double(elapsed) / 1_000_000)
            }
        }
        selectedSnapshot = nil
        detailRows = []
        detailError = nil
        guard let index, summaries.indices.contains(index) else { return }
        let id = summaries[index].id
        do {
            var descriptor = FetchDescriptor<AssetSnapshot>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            selectedSnapshot = try context.fetch(descriptor).first
            if let selectedSnapshot {
                let amounts = PortfolioCalculator.metrics(for: selectedSnapshot)
                let summary = summaries[index]
                if abs(amounts.totalAssets - summary.totalAssets) > 0.01
                    || abs(amounts.totalLiabilities - summary.totalLiabilities) > 0.01 {
                    detailError = AppLocalization.string("所选日期明细与历史汇总不一致，请重新载入。")
                    self.selectedSnapshot = nil
                } else {
                    detailRows = selectedSnapshot.entries
                        .filter { abs($0.resolvedAmount) > 0.005 }
                        .map { DetailRow(id: $0.id, name: $0.item?.name ?? "未知资产",
                                         amount: $0.resolvedAmount, order: $0.item?.sortOrder ?? 0,
                                         icon: $0.item.map { AssetItemService.resolvedIconKey(for: $0) }, group: $0.item?.category?.group) }
                        .sorted { $0.order < $1.order }
                }
            }
        } catch { detailError = error.localizedDescription }
    }

    private func startVideoExport() {
        guard videoTask == nil else { return }
        videoError = nil
        isExportingVideo = true
        let source = summaries
        videoTask = Task {
            do {
                let temporaryURL = try await NativeTrendVideoExporter.export(source)
                defer { try? FileManager.default.removeItem(at: temporaryURL) }
                try Task.checkCancellation()
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.mpeg4Movie]
                panel.nameFieldStringValue = "AssetTimeMachine-Trend.mp4"
                if panel.runModal() == .OK, let destination = panel.url {
                    try FileManager.default.copyItem(at: temporaryURL, to: destination)
                    NSWorkspace.shared.open(destination)
                }
            } catch is CancellationError {
                // Leaving Time Machine cancels video generation and releases its frame buffers.
            } catch {
                videoError = error.localizedDescription
            }
            isExportingVideo = false
            videoTask = nil
        }
    }
}

// MARK: - Cinema Palette & Liquid Glass Primitives

enum NativeTimeMachinePalette {
    static let cinemaDepth = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x14161A)
    static let inspector = NativePalette.adaptive(light: 0xFAFAFC, dark: 0x16181D)
    static let hairline = NativePalette.adaptive(light: 0xEAECEF, dark: 0x282B33)
    static let gridLine = NativePalette.adaptive(light: 0xEFF1F5, dark: 0x252831)
    static let glassFallback = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x23262F)
    static let glassInnerActive = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x353946)
    static let glassTrack = NativePalette.adaptive(light: 0xF1F2F6, dark: 0x23262F)
    static let iconWell = NativePalette.adaptive(light: 0xF2F3F7, dark: 0x21242D)
    static let hoverRow = NativePalette.adaptive(light: 0xF1F2F6, dark: 0x20232C)
    static let popoverSurface = NativePalette.adaptive(light: 0xFFFFFF, dark: 0x22252F)

    static let roseSemantic = NativePalette.adaptive(light: 0xB03A3A, dark: 0xEB9494)
    static let sageSemantic = NativePalette.adaptive(light: 0x227851, dark: 0x7AD6AD)

    static func semanticColor(_ change: Double, scheme: AssetChangeColorScheme) -> Color {
        guard change != 0 else { return NativePalette.secondary }
        let red = change > 0 ? scheme.redIsUp() : !scheme.redIsUp()
        return red ? roseSemantic : sageSemantic
    }

    static let tonalRamp: [Color] = [
        NativePalette.accent,
        NativePalette.adaptive(light: 0xBEA26A, dark: 0xB5985F),
        NativePalette.adaptive(light: 0x8C877D, dark: 0x8A8F9B),
        NativePalette.adaptive(light: 0xA9A49A, dark: 0x6F7480),
        NativePalette.adaptive(light: 0xC6C2B9, dark: 0x585C68),
        NativePalette.adaptive(light: 0xDDDAD3, dark: 0x434752)
    ]
    static let liabilityTone = NativePalette.adaptive(light: 0xC0635E, dark: 0xD6817C)

    static func tonalSwatch(at index: Int) -> Color {
        tonalRamp[index % tonalRamp.count]
    }
}

/// Coordinates sibling Liquid Glass capsules on macOS 26 Tahoe; plain container elsewhere or in offscreen captures.
struct NativeGlassDockContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        if #available(macOS 26.0, *), !AppPreviewSession.isActive {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// Applies native macOS 26 Liquid Glass to floating control capsules, with a specular frosted glass fallback.
struct NativeLiquidGlassCapsule: ViewModifier {
    var interactive = true
    @Environment(\.colorScheme) private var colorScheme

    init(interactive: Bool = true) {
        self.interactive = interactive
    }

    func body(content: Content) -> some View {
        #if os(macOS)
        if #available(macOS 26.0, *), !AppPreviewSession.isActive {
            content
                .glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            fallbackGlass(content)
        }
        #else
        fallbackGlass(content)
        #endif
    }

    private func fallbackGlass(_ content: Content) -> some View {
        let rim = LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.16), Color.white.opacity(0.05)]
                : [Color.white.opacity(0.95), Color.black.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
        return content
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule().fill(NativeTimeMachinePalette.glassFallback.opacity(colorScheme == .dark ? 0.72 : 0.84)))
            }
            .overlay(Capsule().strokeBorder(rim, lineWidth: 0.6))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.06), radius: 14, y: 5)
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.03), radius: 2, y: 1)
    }
}

private struct NativeGlassModeSwitcher<Mode: RawRepresentable & CaseIterable & Hashable & Identifiable>: View
where Mode.RawValue == String, Mode.AllCases: RandomAccessCollection {
    @Binding var selection: Mode
    let reducedMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases) { item in
                let isSelected = selection == item
                Button {
                    withAnimation(reducedMotion ? .easeOut(duration: 0.08) : .spring(response: 0.24, dampingFraction: 0.85)) {
                        selection = item
                    }
                } label: {
                    Text(AppLocalization.string(item.rawValue))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? NativePalette.text : NativePalette.secondary)
                        .padding(.horizontal, 12)
                        .frame(height: 24)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(NativeTimeMachinePalette.glassInnerActive)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "stageMode", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .frame(height: 30)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }
}

private struct NativeGlassRangeCapsule: View {
    @Binding var selection: Int
    let reducedMotion: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var namespace

    private let options: [(months: Int, label: String)] = [
        (6, "6个月"), (12, "1年"), (60, "5年"), (1200, "全部")
    ]

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.months) { option in
                let isSelected = selection == option.months
                Button {
                    withAnimation(reducedMotion ? .easeOut(duration: 0.08) : .spring(response: 0.24, dampingFraction: 0.85)) {
                        selection = option.months
                    }
                } label: {
                    Text(AppLocalization.string(option.label))
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? NativePalette.text : NativePalette.secondary)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(NativeTimeMachinePalette.glassInnerActive)
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.05), lineWidth: 0.5)
                                    )
                                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "dockRange", in: namespace)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 36)
        .modifier(NativeLiquidGlassCapsule(interactive: true))
    }
}

private struct NativeDockIconButton: View {
    let systemName: String
    let disabled: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(NativePalette.text)
                .frame(width: 26, height: 26)
                .background(hovered && !disabled ? NativeTimeMachinePalette.hoverRow : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.26 : (hovered ? 1 : 0.78))
        .onHover { hovered = $0 }
    }
}

struct NativeDockHoverSlot<Content: View>: View {
    @ViewBuilder var content: Content
    @State private var hovered = false

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: 28, height: 28)
            .background(hovered ? NativeTimeMachinePalette.hoverRow : .clear, in: Circle())
            .onHover { hovered = $0 }
    }
}

private struct NativeDockHoverAction<Label: View>: View {
    let disabled: Bool
    let helpText: String
    let action: () -> Void
    @ViewBuilder var label: Label
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            label
                .foregroundStyle(hovered && !disabled ? NativePalette.text : NativePalette.text.opacity(0.8))
                .background(hovered && !disabled ? NativeTimeMachinePalette.hoverRow : .clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .help(helpText)
        .accessibilityLabel(helpText)
        .onHover { hovered = $0 }
    }
}

// MARK: - Editorial Typography & Minimalist Donut Inspector

struct NativeEditorialMoney: View {
    let amount: Double
    var heroSize: CGFloat = 46
    let reducedMotion: Bool

    private var components: (prefix: String, integer: String, fraction: String) {
        let formatted = money(amount)
        let firstDigit = formatted.firstIndex { $0.isNumber } ?? formatted.endIndex
        let prefix = String(formatted[..<firstDigit])
        let rest = String(formatted[firstDigit...])
        if let dot = rest.lastIndex(where: { $0 == "." || $0 == "," }),
           rest.distance(from: dot, to: rest.endIndex) == 3 {
            return (prefix, String(rest[..<dot]), String(rest[dot...]))
        }
        return (prefix, rest, "")
    }

    var body: some View {
        let parts = components
        let subSize = round(heroSize * 0.56)
        (Text(parts.prefix)
            .font(.system(size: subSize, weight: .medium))
            .foregroundStyle(NativePalette.secondary.opacity(0.75))
        + Text(parts.integer)
            .font(.system(size: heroSize, weight: .semibold))
            .foregroundStyle(NativePalette.text)
        + Text(parts.fraction)
            .font(.system(size: subSize, weight: .regular))
            .foregroundStyle(NativePalette.secondary.opacity(0.48)))
            .tracking(-1.4)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.55)
            .contentTransition(reducedMotion ? .opacity : .numericText())
            .financialPrivacy()
    }
}

struct NativeAssetDonut: View {
    struct Slice: Identifiable {
        let id: UUID
        let name: String
        let amount: Double
        let color: Color
    }

    let slices: [Slice]
    @Binding var hoveredID: UUID?
    var diameter: CGFloat = 128
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

    init(slices: [Slice], hoveredID: Binding<UUID?>, diameter: CGFloat = 128) {
        self.slices = slices
        self._hoveredID = hoveredID
        self.diameter = diameter
    }

    private var total: Double { slices.reduce(0) { $0 + $1.amount } }
    private var hoveredSlice: Slice? { slices.first { $0.id == hoveredID } }

    private struct ArcSegment: Identifiable {
        let slice: Slice
        let startFraction: CGFloat
        let endFraction: CGFloat
        var id: UUID { slice.id }
    }

    private var segments: [ArcSegment] {
        guard total > 0 else { return [] }
        let positive = slices.filter { $0.amount > 0 }
        let gap: CGFloat = positive.count > 1 ? 0.0085 : 0
        var cursor: CGFloat = 0
        return positive.map { slice in
            let span = CGFloat(slice.amount / total)
            let start = cursor + gap * 0.5
            let end = max(start + 0.004, cursor + span - gap * 0.5)
            cursor += span
            return ArcSegment(slice: slice, startFraction: start, endFraction: min(1, end))
        }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke((colorScheme == .dark ? Color.white : Color.black).opacity(0.05), lineWidth: 10)
                .frame(width: diameter, height: diameter)

            ForEach(segments) { seg in
                let isFocused = hoveredID == seg.id
                let isDimmed = hoveredID != nil && !isFocused
                Circle()
                    .trim(from: seg.startFraction, to: seg.endFraction)
                    .stroke(seg.slice.color, style: StrokeStyle(lineWidth: isFocused ? 13 : 10, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .frame(width: diameter, height: diameter)
                    .opacity(isDimmed ? 0.34 : 1)
            }

            VStack(spacing: 2) {
                if let hoveredSlice, total > 0 {
                    Text(hoveredSlice.name)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(NativePalette.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: diameter - 34)
                    Text((hoveredSlice.amount / total).formatted(.percent.precision(.fractionLength(1))))
                        .font(.system(size: 18, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.accent)
                        .financialPrivacy()
                } else {
                    Text(AppLocalization.string("总资产"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(NativePalette.secondary)
                    Text("¥" + total.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(AppLocalization.currentLocale)))
                        .font(.system(size: 17, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.text)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: diameter - 28)
                        .financialPrivacy()
                }
            }
        }
        .frame(width: diameter + 14, height: diameter + 14)
        .contentShape(Circle())
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                let center = (diameter + 14) / 2
                let dx = location.x - center
                let dy = location.y - center
                let distance = hypot(dx, dy)
                let inner = diameter / 2 - 14
                let outer = diameter / 2 + 10
                guard distance >= inner, distance <= outer else {
                    hoveredID = nil
                    return
                }
                var angle = atan2(dy, dx) + .pi / 2
                if angle < 0 { angle += 2 * .pi }
                let fraction = angle / (2 * .pi)
                hoveredID = segments.first { fraction >= $0.startFraction && fraction <= $0.endFraction }?.id
            case .ended:
                hoveredID = nil
            }
        }
        .animation(NativeStyle.Motion.home(reducedMotion || NativeHomeStyle.previewReduced), value: hoveredID)
    }
}

struct NativeMinimalInspectorRow: View {
    let name: String
    let amountText: String
    let share: Double
    let iconKey: String?
    let group: AssetGroup?
    let tone: Color
    let highlighted: Bool
    let onHover: (Bool) -> Void
    @State private var localHover = false

    init(name: String, amountText: String, share: Double, iconKey: String?, group: AssetGroup?,
         tone: Color, highlighted: Bool, onHover: @escaping (Bool) -> Void) {
        self.name = name
        self.amountText = amountText
        self.share = share
        self.iconKey = iconKey
        self.group = group
        self.tone = tone
        self.highlighted = highlighted
        self.onHover = onHover
    }

    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(NativeTimeMachinePalette.iconWell)
                .frame(width: 28, height: 28)
                .overlay {
                    NativeAssetIcon(key: iconKey, group: group, title: name, size: 15)
                }

            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(NativePalette.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                HStack(spacing: 5) {
                    Circle()
                        .fill(tone)
                        .frame(width: 5, height: 5)
                    Text(share.formatted(.percent.precision(.fractionLength(1))))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(NativePalette.secondary.opacity(0.8))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .financialPrivacy()
                }
            }

            Spacer(minLength: 6)

            Text(amountText)
                .font(.system(size: 13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NativePalette.text)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .layoutPriority(1)
                .financialPrivacy()
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .background((localHover || highlighted) ? NativeTimeMachinePalette.hoverRow : .clear,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onHover { inside in
            localHover = inside
            onHover(inside)
        }
    }
}

// MARK: - Cinema Interactive Area Chart

struct NativeTimeMachineChart: View {
    let summaries: [TimeMachineSnapshotProjection]
    let revision: String
    let showsTotalAssets: Bool
    let showsGoldEquivalent: Bool
    let selection: Int?
    let onHover: (Int?) -> Void
    let onSelect: (Int) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovered: Int?
    @State private var domain: (low: Double, span: Double) = (0, 1)
    @State private var sampled: [(offset: Int, element: TimeMachineSnapshotProjection)] = []
    @State private var goldPlot = NativeGoldEquivalentPlot([])

    init(summaries: [TimeMachineSnapshotProjection], revision: String, showsTotalAssets: Bool,
         showsGoldEquivalent: Bool, selection: Int?,
         onHover: @escaping (Int?) -> Void, onSelect: @escaping (Int) -> Void) {
        self.summaries = summaries
        self.revision = revision
        self.showsTotalAssets = showsTotalAssets
        self.showsGoldEquivalent = showsGoldEquivalent
        self.selection = selection
        self.onHover = onHover
        self.onSelect = onSelect
    }

    private var goldAxisVisible: Bool { showsGoldEquivalent && goldPlot.hasValues }
    private var goldColor: Color { NativeTimeMachinePalette.sageSemantic }

    var body: some View {
        GeometryReader { geometry in
            let topPad: CGFloat = 16
            let bottomPad: CGFloat = 24
            let leadingAxis: CGFloat = goldAxisVisible ? 52 : 0
            let trailingAxis: CGFloat = goldAxisVisible ? 64 : 56
            let plotRect = CGRect(
                x: leadingAxis,
                y: topPad,
                width: max(1, geometry.size.width - leadingAxis - trailingAxis),
                height: max(1, geometry.size.height - topPad - bottomPad)
            )
            ZStack(alignment: .topLeading) {
                if !summaries.isEmpty {
                    Canvas { graphics, _ in
                        drawGrid(in: &graphics, plot: plotRect)
                        drawSeries(in: &graphics, plot: plotRect)
                        drawAxes(in: &graphics, plot: plotRect)
                    }
                    .allowsHitTesting(false)

                    if hovered == nil, let selection, summaries.indices.contains(selection) {
                        selectionAnchor(for: summaries[selection], plot: plotRect)
                            .allowsHitTesting(false)
                    }

                    if let index = hovered, summaries.indices.contains(index) {
                        hoverOverlay(for: summaries[index], plot: plotRect)
                            .allowsHitTesting(false)
                    }

                    Color.clear
                        .frame(width: plotRect.width, height: plotRect.height + topPad)
                        .offset(x: plotRect.minX, y: 0)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                let ratio = min(1, max(0, location.x / plotRect.width))
                                let next = nearest(ratio)
                                if next != hovered {
                                    hovered = next
                                    onHover(next)
                                }
                            case .ended:
                                hovered = nil
                                onHover(nil)
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    let ratio = min(1, max(0, value.location.x / plotRect.width))
                                    if let next = nearest(ratio) {
                                        hovered = next
                                        onHover(next)
                                    }
                                }
                                .onEnded { value in
                                    let ratio = min(1, max(0, value.location.x / plotRect.width))
                                    if let next = nearest(ratio) {
                                        hovered = nil
                                        onSelect(next)
                                    }
                                }
                        )
                } else {
                    Text(AppLocalization.string("暂无资产记录"))
                        .font(NativeStyle.FontRole.body)
                        .foregroundStyle(NativePalette.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear(perform: refreshPlot)
        .onChange(of: revision) { _, _ in refreshPlot() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(AppLocalization.string("资产走势"))
        .accessibilityValue(summaries.last.map {
            AppLocalization.format("总资产 %@，净资产 %@", NativeHomeStyle.amount($0.totalAssets), NativeHomeStyle.amount($0.totalAssets - $0.totalLiabilities))
        } ?? AppLocalization.string("暂无资产记录"))
    }

    private func drawGrid(in graphics: inout GraphicsContext, plot: CGRect) {
        let dashStyle = StrokeStyle(lineWidth: 0.5, dash: [2, 5])
        for tick in 0..<4 {
            let y = plot.minY + plot.height * CGFloat(tick) / 3
            var line = Path()
            line.move(to: CGPoint(x: plot.minX, y: y))
            line.addLine(to: CGPoint(x: plot.maxX, y: y))
            if tick == 3 {
                graphics.stroke(line, with: .color(NativeTimeMachinePalette.hairline), lineWidth: 0.6)
            } else {
                graphics.stroke(line, with: .color(NativeTimeMachinePalette.gridLine), style: dashStyle)
            }
        }
    }

    private func drawSeries(in graphics: inout GraphicsContext, plot: CGRect) {
        guard !sampled.isEmpty else { return }
        let netPoints = sampled.map { screenPoint(for: $0.element, net: true, plot: plot) }
        let totalPoints = sampled.map { screenPoint(for: $0.element, net: false, plot: plot) }

        if netPoints.count > 1 {
            let netCurve = Self.curvePath(points: netPoints)
            var area = netCurve
            area.addLine(to: CGPoint(x: netPoints.last!.x, y: plot.maxY))
            area.addLine(to: CGPoint(x: netPoints.first!.x, y: plot.maxY))
            area.closeSubpath()

            let topAlpha = colorScheme == .dark ? 0.30 : 0.20
            let midAlpha = colorScheme == .dark ? 0.08 : 0.055
            graphics.fill(
                area,
                with: .linearGradient(
                    Gradient(stops: [
                        .init(color: NativePalette.accent.opacity(topAlpha), location: 0),
                        .init(color: NativePalette.accent.opacity(midAlpha), location: 0.62),
                        .init(color: NativePalette.accent.opacity(0), location: 1)
                    ]),
                    startPoint: CGPoint(x: plot.midX, y: plot.minY),
                    endPoint: CGPoint(x: plot.midX, y: plot.maxY)
                )
            )

            if showsTotalAssets {
                let totalCurve = Self.curvePath(points: totalPoints)
                graphics.stroke(
                    totalCurve,
                    with: .color(NativePalette.chartSecondary.opacity(colorScheme == .dark ? 0.52 : 0.58)),
                    style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
                )
            }

            graphics.stroke(
                netCurve,
                with: .color(NativePalette.accent.opacity(colorScheme == .dark ? 0.25 : 0.14)),
                style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            )
            graphics.stroke(
                netCurve,
                with: .color(NativePalette.accent),
                style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round)
            )
        }

        if goldAxisVisible {
            let transform = CGAffineTransform(translationX: plot.minX, y: plot.minY)
                .scaledBy(x: plot.width, y: plot.height)
            graphics.stroke(
                goldPlot.path.applying(transform),
                with: .color(goldColor),
                style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [4, 3])
            )
        }
    }

    private func drawAxes(in graphics: inout GraphicsContext, plot: CGRect) {
        let labelFont = Font.system(size: 10.5).monospacedDigit()
        let labelColor = NativePalette.secondary.opacity(0.68)

        for tick in 0..<4 {
            let y = plot.minY + plot.height * CGFloat(tick) / 3
            let value = domain.low + domain.span * (1 - Double(tick) / 3)
            let formatted = "¥" + value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)).locale(AppLocalization.currentLocale))
            let text = Text(formatted).font(labelFont).foregroundStyle(labelColor)
            if goldAxisVisible {
                graphics.draw(text, at: CGPoint(x: plot.minX - 8, y: y), anchor: .trailing)
                let goldValue = goldPlot.low + goldPlot.span * (1 - Double(tick) / 3)
                let goldText = Text(goldValue.formatted(.number.precision(.significantDigits(1...4))) + " g")
                    .font(labelFont).foregroundStyle(goldColor)
                graphics.draw(goldText, at: CGPoint(x: plot.maxX + 12, y: y), anchor: .leading)
            } else {
                graphics.draw(text, at: CGPoint(x: plot.maxX + 14, y: y), anchor: .leading)
            }
        }

        guard let first = summaries.first?.date, let last = summaries.last?.date else { return }
        let span = last.timeIntervalSince(first)
        let tickCount = span <= 0 ? 1 : (plot.width >= 520 ? 4 : 3)
        let y = plot.maxY + 13
        for tick in 0..<tickCount {
            let ratio = tickCount == 1 ? 1.0 : Double(tick) / Double(tickCount - 1)
            let date = first.addingTimeInterval(span * ratio)
            let x = plot.minX + plot.width * ratio
            let anchor: UnitPoint = tickCount == 1 ? .trailing : (tick == 0 ? .leading : (tick == tickCount - 1 ? .trailing : .center))
            let formatted = date.formatted(.dateTime.month(.defaultDigits).day(.defaultDigits).locale(AppLocalization.currentLocale))
            graphics.draw(Text(formatted).font(labelFont).foregroundStyle(labelColor), at: CGPoint(x: x, y: y), anchor: anchor)
        }
    }

    private func selectionAnchor(for summary: TimeMachineSnapshotProjection, plot: CGRect) -> some View {
        let netPt = screenPoint(for: summary, net: true, plot: plot)
        let totalPt = screenPoint(for: summary, net: false, plot: plot)
        let coreFill = colorScheme == .dark ? NativeTimeMachinePalette.cinemaDepth : NativePalette.canvas
        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(LinearGradient(
                    colors: [NativePalette.accent.opacity(0.28), NativePalette.accent.opacity(0.03)],
                    startPoint: .top, endPoint: .bottom
                ))
                .frame(width: 1, height: plot.height)
                .offset(x: netPt.x - 0.5, y: plot.minY)

            if showsTotalAssets {
                Circle()
                    .fill(NativePalette.chartSecondary)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 6.5, height: 6.5)
                    .position(totalPt)
            }

            if goldAxisVisible, let goldVal = NativeGoldEquivalentPlot.value(summary) {
                let gy = plot.minY + (1 - (goldVal - goldPlot.low) / goldPlot.span) * plot.height
                Circle()
                    .fill(goldColor)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 6.5, height: 6.5)
                    .position(x: netPt.x, y: gy)
            }

            Circle()
                .fill(NativePalette.accent.opacity(0.14))
                .frame(width: 24, height: 24)
                .position(netPt)
            Circle()
                .fill(NativePalette.accent)
                .frame(width: 10, height: 10)
                .position(netPt)
            Circle()
                .fill(coreFill)
                .frame(width: 4.5, height: 4.5)
                .position(netPt)
        }
    }

    private func hoverOverlay(for summary: TimeMachineSnapshotProjection, plot: CGRect) -> some View {
        let netPt = screenPoint(for: summary, net: true, plot: plot)
        let totalPt = screenPoint(for: summary, net: false, plot: plot)
        let coreFill = colorScheme == .dark ? NativeTimeMachinePalette.cinemaDepth : NativePalette.canvas
        let tooltipWidth: CGFloat = 176
        let placeLeft = netPt.x + 16 + tooltipWidth > plot.maxX
        let tooltipX = placeLeft ? max(plot.minX + 4, netPt.x - 16 - tooltipWidth) : min(plot.maxX - tooltipWidth - 4, netPt.x + 16)

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(NativePalette.accent.opacity(0.45))
                .frame(width: 1, height: plot.height)
                .offset(x: netPt.x - 0.5, y: plot.minY)

            if showsTotalAssets {
                Circle()
                    .fill(NativePalette.chartSecondary)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 7.5, height: 7.5)
                    .position(totalPt)
            }

            if goldAxisVisible, let goldVal = NativeGoldEquivalentPlot.value(summary) {
                let gy = plot.minY + (1 - (goldVal - goldPlot.low) / goldPlot.span) * plot.height
                Circle()
                    .fill(goldColor)
                    .overlay(Circle().strokeBorder(coreFill, lineWidth: 1.5))
                    .frame(width: 7.5, height: 7.5)
                    .position(x: netPt.x, y: gy)
            }

            Circle()
                .fill(NativePalette.accent.opacity(0.22))
                .frame(width: 24, height: 24)
                .position(netPt)
            Circle()
                .fill(NativePalette.accent)
                .overlay(Circle().strokeBorder(coreFill, lineWidth: 2))
                .frame(width: 10.5, height: 10.5)
                .position(netPt)

            VStack(alignment: .leading, spacing: 5) {
                Text(summary.date.formatted(.dateTime.year().month().day().locale(AppLocalization.currentLocale)))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(NativePalette.text)
                    .monospacedDigit()
                tooltipRow(color: NativePalette.accent, label: "净资产", value: money(summary.totalAssets - summary.totalLiabilities))
                if showsTotalAssets {
                    tooltipRow(color: NativePalette.chartSecondary, label: "总资产", value: money(summary.totalAssets))
                }
                if showsGoldEquivalent {
                    let goldText = NativeGoldEquivalentPlot.value(summary)
                        .map { $0.formatted(.number.precision(.fractionLength(0...4))) + " g" } ?? "—"
                    tooltipRow(color: goldColor, label: "等值黄金", value: goldText)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(width: tooltipWidth, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(NativeTimeMachinePalette.popoverSurface.opacity(0.82)))
            }
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(NativeTimeMachinePalette.hairline, lineWidth: 0.6))
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.10), radius: 16, y: 6)
            .offset(x: tooltipX, y: plot.minY + 4)
        }
    }

    private func tooltipRow(color: Color, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 5.5, height: 5.5)
            Text(AppLocalization.string(label))
                .font(.system(size: 11))
                .foregroundStyle(NativePalette.secondary)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(NativePalette.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func screenPoint(for summary: TimeMachineSnapshotProjection, net: Bool, plot: CGRect) -> CGPoint {
        let first = summaries.first?.date.timeIntervalSinceReferenceDate ?? 0
        let last = summaries.last?.date.timeIntervalSinceReferenceDate ?? 1
        let xRatio = summaries.count == 1 ? 1 : (summary.date.timeIntervalSinceReferenceDate - first) / max(last - first, 1)
        let value = summary.totalAssets - (net ? summary.totalLiabilities : 0)
        let yRatio = 1 - (value - domain.low) / domain.span
        return CGPoint(x: plot.minX + xRatio * plot.width, y: plot.minY + yRatio * plot.height)
    }

    private func nearest(_ ratio: Double) -> Int? {
        guard let first = summaries.first, let last = summaries.last else { return nil }
        let target = first.date.timeIntervalSinceReferenceDate + ratio * last.date.timeIntervalSince(first.date)
        var low = 0, high = summaries.count
        while low < high {
            let mid = (low + high) / 2
            if summaries[mid].date.timeIntervalSinceReferenceDate < target { low = mid + 1 } else { high = mid }
        }
        if low == 0 { return 0 }
        if low == summaries.count { return low - 1 }
        return abs(summaries[low - 1].date.timeIntervalSinceReferenceDate - target)
            <= abs(summaries[low].date.timeIntervalSinceReferenceDate - target) ? low - 1 : low
    }

    private func refreshPlot() {
        let values = summaries.flatMap {
            showsTotalAssets ? [$0.totalAssets, $0.totalAssets - $0.totalLiabilities] : [$0.totalAssets - $0.totalLiabilities]
        }.filter(\.isFinite)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let span = max(high - low, max(max(abs(low), abs(high)) * 0.02, 1))
        let paddedLow = low >= 0 ? max(0, low - span * 0.08) : low - span * 0.08
        let paddedHigh = high + span * 0.12
        func roundedStep(_ value: Double) -> Double {
            let magnitude = pow(10, floor(log10(value)))
            let fraction = value / magnitude
            return ([1.0, 2, 2.5, 5, 10].first { $0 >= fraction } ?? 10) * magnitude
        }
        var step = roundedStep((paddedHigh - paddedLow) / 3)
        var lower = floor(paddedLow / step) * step
        while lower + step * 3 < high {
            step = roundedStep(step * 1.01)
            lower = floor(paddedLow / step) * step
        }
        domain = (low: lower, span: step * 3)
        sampled = NativeStaticTrendCanvas.sample(summaries, limit: 600)
        goldPlot = NativeGoldEquivalentPlot(summaries)
        hovered = nil
    }

    /// Fritsch-Carlson monotone cubic spline for smooth, overshoot-free curves on moderate series.
    private static func curvePath(points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        let n = points.count
        guard n > 1 else { return path }
        if n == 2 || n > 160 {
            for point in points.dropFirst() { path.addLine(to: point) }
            return path
        }
        var dx = [CGFloat](repeating: 0, count: n - 1)
        var slopes = [CGFloat](repeating: 0, count: n - 1)
        for i in 0..<(n - 1) {
            dx[i] = max(points[i + 1].x - points[i].x, 1e-4)
            slopes[i] = (points[i + 1].y - points[i].y) / dx[i]
        }
        var m = [CGFloat](repeating: 0, count: n)
        m[0] = slopes[0]
        m[n - 1] = slopes[n - 2]
        for i in 1..<(n - 1) {
            if slopes[i - 1] * slopes[i] <= 0 {
                m[i] = 0
            } else {
                m[i] = (slopes[i - 1] + slopes[i]) * 0.5
            }
        }
        for i in 0..<(n - 1) {
            if abs(slopes[i]) < 1e-6 {
                m[i] = 0; m[i + 1] = 0
            } else {
                let a = m[i] / slopes[i]
                let b = m[i + 1] / slopes[i]
                let norm = a * a + b * b
                if norm > 9 {
                    let tau = 3 / sqrt(norm)
                    m[i] = tau * a * slopes[i]
                    m[i + 1] = tau * b * slopes[i]
                }
            }
        }
        for i in 0..<(n - 1) {
            let third = dx[i] / 3
            let c1 = CGPoint(x: points[i].x + third, y: points[i].y + m[i] * third)
            let c2 = CGPoint(x: points[i + 1].x - third, y: points[i + 1].y - m[i + 1] * third)
            path.addCurve(to: points[i + 1], control1: c1, control2: c2)
        }
        return path
    }
}

struct NativeStaticTrendCanvas: View, Equatable {
    let summaries: [TimeMachineSnapshotProjection]
    let revision: UInt64
    private let gold = NativePalette.chartSecondary
    private let green = NativePalette.accent

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.revision == rhs.revision
            && lhs.summaries.count == rhs.summaries.count
            && lhs.summaries.first?.id == rhs.summaries.first?.id
            && lhs.summaries.last?.id == rhs.summaries.last?.id
    }

    var body: some View {
        Canvas { graphics, size in
            guard summaries.count > 1 else { return }
            let sampled = Self.sample(summaries, limit: 600)
            let allValues = sampled.flatMap { [$0.element.totalAssets, $0.element.totalAssets - $0.element.totalLiabilities] }
            let low = (allValues.min() ?? 0) * 0.95
            let high = max((allValues.max() ?? 1) * 1.05, low + 1)
            let start = summaries[0].date.timeIntervalSinceReferenceDate
            let end = summaries[summaries.count - 1].date.timeIntervalSinceReferenceDate
            let plot = CGRect(x: 48, y: 6, width: max(size.width - 56, 1), height: max(size.height - 30, 1))
            for tick in 0...3 {
                let fraction = Double(tick) / 3
                let y = plot.maxY - fraction * plot.height
                var grid = Path()
                grid.move(to: CGPoint(x: plot.minX, y: y))
                grid.addLine(to: CGPoint(x: plot.maxX, y: y))
                graphics.stroke(grid, with: .color(.secondary.opacity(0.22)), lineWidth: 0.7)
                let amount = low + fraction * (high - low)
                let label = amount.formatted(.number.notation(.compactName).precision(.fractionLength(0)))
                graphics.draw(Text(label).font(NativeStyle.FontRole.chartLabel).foregroundStyle(NativePalette.secondary),
                              at: CGPoint(x: 0, y: y), anchor: .leading)
            }
            for tick in 0...3 {
                let ratio = Double(tick) / 3
                let x = plot.minX + ratio * plot.width
                let date = Date(timeIntervalSinceReferenceDate: start + ratio * (end - start))
                graphics.draw(Text(date.formatted(.dateTime.month(.abbreviated).year()))
                    .font(NativeStyle.FontRole.chartLabel).foregroundStyle(NativePalette.secondary),
                              at: CGPoint(x: x, y: plot.maxY + 11),
                              anchor: tick == 0 ? .leading : (tick == 3 ? .trailing : .center))
            }
            func point(_ entry: (offset: Int, element: TimeMachineSnapshotProjection), net: Bool) -> CGPoint {
                let x = plot.minX + (entry.element.date.timeIntervalSinceReferenceDate - start)
                    / max(end - start, 1) * plot.width
                let value = net ? entry.element.totalAssets - entry.element.totalLiabilities : entry.element.totalAssets
                return CGPoint(x: x, y: plot.maxY - (value - low) / (high - low) * plot.height)
            }
            for net in [false, true] {
                var path = Path()
                for (position, entry) in sampled.enumerated() {
                    let p = point(entry, net: net)
                    if position == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                graphics.stroke(path, with: .color(net ? green : gold), lineWidth: 1.6)
            }
        }
    }

    /// Keeps the first, last, and both extrema of each bucket; at most 600 points.
    static func validatesExtrema(_ source: [TimeMachineSnapshotProjection]) -> Bool {
        guard !source.isEmpty else { return true }
        let reduced = sample(source, limit: 600).map(\.element)
        guard reduced.count <= 600,
              reduced.first?.id == source.first?.id,
              reduced.last?.id == source.last?.id else { return false }
        let sourceAssets = source.map(\.totalAssets)
        let reducedAssets = reduced.map(\.totalAssets)
        let sourceNet = source.map { $0.totalAssets - $0.totalLiabilities }
        let reducedNet = reduced.map { $0.totalAssets - $0.totalLiabilities }
        return sourceAssets.min() == reducedAssets.min()
            && sourceAssets.max() == reducedAssets.max()
            && sourceNet.min() == reducedNet.min()
            && sourceNet.max() == reducedNet.max()
    }

    /// Keeps the first, last, and both extrema of each bucket; at most 600 points.
    static func sample(_ source: [TimeMachineSnapshotProjection], limit: Int) -> [EnumeratedSequence<[TimeMachineSnapshotProjection]>.Element] {
        if source.count <= limit { return Array(source.enumerated()) }
        let interior = source.count - 2
        let buckets = max(1, (limit - 2) / 4)
        var indices = [0]
        for bucket in 0..<buckets {
            let start = 1 + interior * bucket / buckets
            let end = min(source.count - 1, 1 + interior * (bucket + 1) / buckets)
            guard start < end else { continue }
            let slice = start..<end
            let assetsLow = slice.min(by: { source[$0].totalAssets < source[$1].totalAssets })!
            let assetsHigh = slice.max(by: { source[$0].totalAssets < source[$1].totalAssets })!
            let netLow = slice.min(by: { source[$0].totalAssets - source[$0].totalLiabilities < source[$1].totalAssets - source[$1].totalLiabilities })!
            let netHigh = slice.max(by: { source[$0].totalAssets - source[$0].totalLiabilities < source[$1].totalAssets - source[$1].totalLiabilities })!
            indices.append(contentsOf: Set([assetsLow, assetsHigh, netLow, netHigh]).sorted())
        }
        indices.append(source.count - 1)
        return indices.map { (offset: $0, element: source[$0]) }
    }
}
