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
final class NativeHoverSamples: ObservableObject {
    var milliseconds: [Double] = []
}

struct NativeHoverPresentationProbe: NSViewRepresentable {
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

func money(_ value: Double) -> String {
    value.formatted(.currency(code: "CNY").precision(.fractionLength(2)))
}

private func displayDate(_ date: Date) -> String {
    date.formatted(Date.FormatStyle().year().month().day().locale(AppLocalization.currentLocale))
}

