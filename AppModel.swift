import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    let bluetooth = WatchBluetooth()
    let cloud = GarminChinaCloud(automaticallyRestore: !PulseRuntime.isPreview, networkEnabled: !PulseRuntime.isPreview && AppPreferences.shared.cloudSyncEnabled)
    lazy var widgetPublisher = PulseWidgetPublisher()
    lazy var updater = PulseUpdater()
    lazy var developer = DeveloperAccess()
    lazy var weather = WatchWeatherController()
    lazy var activities = ActivityLibrary()
    lazy var connectIQ = ConnectIQLibrary()
    lazy var uploads: GarminUploadQueue = {
        let queue = GarminUploadQueue(cloud: cloud, directory: AppPaths.directory("UploadQueue"))
        // Preserve the upload opt-in even if a view accesses the queue before
        // deferred startup wiring, or authentication completes very quickly.
        queue.automaticSyncEnabled = cloudSyncEnabled && autoUpload && !preview
        queue.localDeviceID = watchUnitID
        return queue
    }()
    @Published var metrics: [MetricKind: MetricSample] = [:]
    @Published var bandHistory=BandRecoveryIndex(device:"",samples:[])
    var bandReadRevision=UUID()
    var panelTrail=PanelTrail()
    var bandMotion = StepFeedback()
    private var openingSamples = BandOpeningSamples()
    var bandReadTask:Task<BandRecoveryIndex,Never>?
    @Published var history: [MetricKind: [MetricSample]] = [:]
    var loadedHistoryDays: Set<String> = []
    var historyReadIssues: [String: [String]] = [:]
    @Published var seriesDays: [String: [MetricKind: MetricDaySeries]] = [:]
    @Published var seriesStatus = "等待读取全天趋势"
    @Published var loadingSeriesDays: Set<String> = []
    @Published var seriesNotes: [String: [MetricKind: String]] = [:]
    @Published var hrvReport: GarminHRVReport?
    @Published var hrvStatusMessage = ""
    @Published var hrvLoading = false
    var hrvRequestID = UUID()
    var hrvMessageDay: String?
    var hrvStore: GarminHRVStore?
    @Published var dailySummaryReport: DailySummaryReport?
    @Published var dailySummaryLoading = false
    var dailySummaryStore: DailySummaryStore?
    var dailySummaryRequestID = UUID()
    @Published var detailMetric: MetricKind? = nil {
        didSet { if let kind = detailMetric, kind != oldValue { scrollPositions.offsets.removeValue(forKey: "metric." + kind.rawValue) } }
    }
    @Published var detailDay = Date()
    @Published var metricNotes: [MetricKind: String] = [:]
    @Published var events: [ActivityLog] = []
    var now = Date()
    @Published var page = AppPage.overview
    @Published var connectIQScope = 0
    @Published var connectIQCatalogTab = 0
    @Published var connectIQSearchText = ""
    @Published var settingsPage = AppPage.settings
    @Published var selectedActivityID: String? {
        didSet { if let id = selectedActivityID, id != oldValue { scrollPositions.offsets.removeValue(forKey: "activity." + id) } }
    }
    @Published var activityBrowsing = ActivityBrowsingState()
    @Published var activitySearchRequest = 0
    let scrollPositions = ScrollPositions()
    @Published var showLogin = false
    @Published var language = PulseLanguage(rawValue: AppPreferences.shared.string(forKey: "language") ?? "system") ?? .system {
        didSet { L10n.language = language; AppPreferences.shared.set(language.rawValue, forKey: "language"); onAppearanceChange?() }
    }
    @Published var watchUnitID = "" { didSet { uploads.localDeviceID = watchUnitID } }
    @Published var fontScale = AppPreferences.shared.object(forKey: "fontScale") as? Double ?? 1.15 {
        didSet { PulseTheme.textScale = fontScale; AppPreferences.shared.set(fontScale, forKey: "fontScale"); onAppearanceChange?(); onFloatingLayoutChange?() }
    }
    @Published var appearance = PulseAppearance(rawValue: AppPreferences.shared.string(forKey: "appearance") ?? "system") ?? .system {
        didSet { AppPreferences.shared.set(appearance.rawValue, forKey: "appearance"); onAppearanceChange?() }
    }
    @Published var cardSize = PulseCardSize(rawValue: AppPreferences.shared.string(forKey: "cardSize") ?? "regular") ?? .regular {
        didSet { AppPreferences.shared.set(cardSize.rawValue, forKey: "cardSize") }
    }
    @Published var dashboardColumns = AppPreferences.shared.object(forKey: "dashboardColumns") as? Int ?? 0 {
        didSet { AppPreferences.shared.set(dashboardColumns, forKey: "dashboardColumns") }
    }
    @Published var dashboardGrouped = AppPreferences.shared.object(forKey: "dashboardGrouped") as? Bool ?? true {
        didSet { AppPreferences.shared.set(dashboardGrouped, forKey: "dashboardGrouped") }
    }
    @Published var dashboardMetrics = MetricLayout.selected("dashboardMetrics", fallback: MetricSelection.load("floatingMetrics", includeSolar: true)) {
        didSet { MetricSelection.save(dashboardMetrics, key: "dashboardMetrics") }
    }
    @Published var dashboardOrder = AppPreferences.shared.object(forKey: "dashboardOrder") as? [String] ?? [] {
        didSet { AppPreferences.shared.set(dashboardOrder, forKey: "dashboardOrder") }
    }
    @Published var floatingDetailed = AppPreferences.shared.object(forKey: "floatingDetailed") as? Bool ?? true {
        didSet { AppPreferences.shared.set(floatingDetailed, forKey: "floatingDetailed"); onFloatingLayoutChange?() }
    }
    @Published var floatingSize = PulsePanelSize(rawValue: AppPreferences.shared.string(forKey: "floatingSize") ?? "medium") ?? .medium {
        didSet { AppPreferences.shared.set(floatingSize.rawValue, forKey: "floatingSize"); onFloatingLayoutChange?() }
    }
    @Published var widgetMetrics = MetricLayout.selected("widgetMetrics", fallback: [.heartRate, .bodyBattery, .stress, .steps]) {
        didSet { MetricSelection.save(widgetMetrics, key: "widgetMetrics"); writeWidgetSnapshot(force: true) }
    }
    @Published var selectionDestination = MetricDestination.dashboard
    @Published var autoRefreshMetrics = AppPreferences.shared.object(forKey: "autoRefreshMetrics") as? Bool ?? true {
        didSet { AppPreferences.shared.set(autoRefreshMetrics, forKey: "autoRefreshMetrics") }
    }
    @Published var metricRefreshInterval = AppPreferences.shared.object(forKey: "metricRefreshInterval") as? Int ?? 5 {
        didSet { AppPreferences.shared.set(metricRefreshInterval, forKey: "metricRefreshInterval") }
    }
    @Published var floatingEnabled = AppPreferences.shared.object(forKey: "floatingEnabled") as? Bool ?? false {
        didSet { AppPreferences.shared.set(floatingEnabled, forKey: "floatingEnabled"); onFloatingChange?(floatingEnabled) }
    }
    @Published var floatingMetrics = MetricSelection.load("floatingMetrics", includeSolar: true) {
        didSet { MetricSelection.save(floatingMetrics, key: "floatingMetrics"); onFloatingLayoutChange?() }
    }
    @Published var menuMetrics = MetricSelection.load("menuMetrics", includeSolar: false) {
        didSet { MetricSelection.save(menuMetrics, key: "menuMetrics") }
    }
    @Published var sunlightThreshold = AppPreferences.shared.object(forKey: "sunlightThreshold") as? Double ?? 20 {
        didSet { AppPreferences.shared.set(sunlightThreshold, forKey: "sunlightThreshold"); Task { await refreshHealthMetrics(force: true) } }
    }
    @Published var healthStatus = AppPreferences.shared.cloudSyncEnabled ? "等待读取已同步健康指标" : "仅本地"
    @Published private(set) var isRefreshingHealth = false
    @Published var cloudSyncEnabled = AppPreferences.shared.cloudSyncEnabled {
        didSet {
            AppPreferences.shared.set(cloudSyncEnabled, forKey: "cloudSyncEnabled")
            if !cloudSyncEnabled { autoUpload = false; showLogin = false; healthStatus = "仅本地"; seriesStatus = "仅本地" }
            cloud.setNetworkEnabled(cloudSyncEnabled && !preview)
            uploads.automaticSyncEnabled = cloudSyncEnabled && autoUpload && !preview
        }
    }
    @Published var autoUpload = AppPreferences.shared.object(forKey: "autoUpload") as? Bool ?? AppPreferences.shared.bool(forKey: "autoSync") {
        didSet {
            AppPreferences.shared.set(autoUpload, forKey: "autoUpload")
            uploads.automaticSyncEnabled = cloudSyncEnabled && autoUpload && !preview
            if cloudSyncEnabled && autoUpload && !preview { Task { await uploads.syncNow(force: false) } }
        }
    }
    @Published var localDataSummary = LocalDataSummary()
    @Published var isReadingLocalStorage = false
    @Published var isMaintainingLocalStorage = false
    @Published var showLocalStorageReview = false
    var localStorageReview: [String:Int64] = [:]
    @Published var localExportStatus = ""
    @Published var isExportingLocalData = false
    @Published var autoSync = AppPreferences.shared.object(forKey: "autoSync") as? Bool ?? false {
        didSet { AppPreferences.shared.set(autoSync, forKey: "autoSync") }
    }
    @Published var syncInterval = AppPreferences.shared.object(forKey: "syncInterval") as? Int ?? 15 { didSet { AppPreferences.shared.set(syncInterval, forKey: "syncInterval") } }
    @Published var preview = PulseRuntime.isPreview
    @Published var previewSetup = PulseRuntime.previewsOnboarding
    var onOpenSettings: ((AppPage) -> Void)?
    var onFloatingChange: ((Bool) -> Void)?
    var onFloatingLayoutChange: (() -> Void)?
    var onAppearanceChange: (() -> Void)?
    var onShowMenu: (() -> Void)?
    var onQuit: (() -> Void)?
    let journal = TelemetryJournal()
    @Published var storageIssues: Set<String> = []
    @Published var lastReceivedAt: Date?
    @Published var lastLocalSavedAt: Date?
    var metricSyncedAt: [MetricKind: Date] = [:]
    var chartSaveRevisions: [String: UInt64] = [:]
    var pendingChartSaves: [String: [MetricKind: MetricDaySeries]] = [:]
    private var subscriptions: Set<AnyCancellable> = []
    private var startupTask: Task<Void, Never>?
    private var scheduledHealthRefresh: Task<Void, Never>?
    var lastSnapshotWrite = Date.distantPast
    private struct HealthRefreshKey: Equatable {
        var owner: String
        var device: String
        var threshold: Double
    }
    private var healthRefreshKey: HealthRefreshKey?
    var healthRefreshTask: Task<Void, Never>?
    var healthRefreshID = UUID()
    var lastAutoSync = Date.distantPast
    var manualFileSync = false
    var fileSyncRequested = false
    var recentSyncRequested = false
    var lastStatusWrite = Date.distantPast
    private var lastWidgetBuild = Date.distantPast
    var lastHealthRefresh = Date.distantPast
    var lastSeriesRefresh: [String: Date] = [:]
    var seriesStore: MetricSeriesStore?
    var seriesOwner = ""
    var localHistoryGeneration = UUID()
    var isClearingReadingHistory = false
    var lastControlRequest = ""
    @Published var menuPresented = false
    @Published var requestedUpdatePane = false
    var menuPopoverSize = CGSize.zero
    var previewProfileRendered = false

    init() {
        L10n.language = language
        PulseTheme.textScale = fontScale
        configureReceivers()
        if !preview {
            let owner = HealthAccountScope.resolve(region: cloud.region, accountGUID: cloud.accountGUID,
                networkEnabled: cloud.networkEnabled, signedOut: AppPreferences.shared.bool(forKey: "\(cloud.region.preferencePrefix).signedOut"), preferences: .shared)
            let samples = LatestMetricsSnapshot.load(file: AppPaths.directory("Charts").appendingPathComponent("Latest.bplist"), owner: owner)
            metrics = Dictionary(samples.map { ($0.kind, $0) }, uniquingKeysWith: { _, new in new })
        }
        log("Garman 已启动")
        // Let AppKit/SwiftUI present the first frame before scans, queue restoration,
        // developer services and subscriptions with immediate initial emissions.
        startupTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
            self?.startBackgroundWork()
        }
    }
    deinit { startupTask?.cancel(); scheduledHealthRefresh?.cancel(); healthRefreshTask?.cancel() }

    private var beatMeter=LiveHRVStreams()
    private var bandReadGate=BandReadGate()
    private var sleepReadGate=SleepReadGate()
    @Published private(set) var bandFileRevision=0
    func activityOmissionsChanged() { bandFileRevision &+= 1 }
    func refreshPendingSleep(device:String,link:Date?,waiting:Bool,at date:Date) {
        guard menuPresented,!preview,!isClearingReadingHistory,!updater.isInstalling,
              !autoSync,bluetooth.bandArchiveID==device,bluetooth.connectedSince==link,
              !hasActiveFileOperations,!manualFileSync,!fileSyncRequested,!recentSyncRequested else{return}
        guard sleepReadGate.take(device:device,confirmed:watchUnitID,link:link,at:date,
              waiting:waiting,ready:bluetooth.canReadBandFiles,blocked:bluetooth.profileBusy) else{return}
        bluetooth.requestFileSync()
    }
    func liveVariability(at now:Date)->LiveHRV.Display {
        guard !preview,!isMaintainingLocalStorage,!isClearingReadingHistory else {
            return .init(statusText:"实时 HRV 采集已暂停。")
        }
        guard bluetooth.isConnected,let start=bluetooth.connectedSince else {
            return .init(statusText:"手环已断开。")
        }
        guard let device=bluetooth.bandArchiveID else {
            return .init(statusText:"正在等待确认手环身份。")
        }
        return beatMeter.display(at:now,device:device,since:start)
    }
    func liveHRVStatus(at now:Date)->[String:Any] {
        guard !preview,!isMaintainingLocalStorage,!isClearingReadingHistory,
              bluetooth.isConnected,let start=bluetooth.connectedSince,
              let device=bluetooth.bandArchiveID else {return [:]}
        return beatMeter.diagnostics(at:now,device:device,since:start)
    }
    func clearIntervals(){
        beatMeter=LiveHRVStreams()
        openingSamples=BandOpeningSamples()
    }
    private func configureReceivers() {
        bluetooth.onInterval = { [weak self] value,bytes,source,date,counter in
            guard let self,!self.preview,!self.isMaintainingLocalStorage,!self.isClearingReadingHistory,
                  self.bluetooth.isConnected,let start=self.bluetooth.connectedSince,
                  let device=self.bluetooth.bandArchiveID else {return}
            self.beatMeter.observe(value,bytes:bytes,source:source,at:date,device:device,since:start,counter:counter)
            if source == .multiLink,let verified=self.beatMeter.verified(at:date) {
                self.journal.appendVerifiedMinute(verified,device:device)
            }
        }
        journal.onEvent = { [weak self] event in Task { @MainActor in
            guard let self else { return }
            switch event {
            case .saved(let date): self.lastLocalSavedAt = date; self.storageIssues.remove("telemetryWriteFailed")
            case .failed: self.storageIssues.insert("telemetryWriteFailed")
            }
        } }
        bluetooth.onSample = { [weak self] in self?.receive($0) }
        bluetooth.onUnavailable = { [weak self] kind, text in
            guard let self, self.metrics[kind]?.origin == .watch || self.metrics[kind] == nil else { return }
            self.metricNotes[kind] = text
        }
        bluetooth.onLog = { [weak self] in self?.log($0) }
        bluetooth.onFilesAvailable = { [weak self] in
            guard let self, self.autoSync, !self.preview, !self.isMaintainingLocalStorage else { return }
            self.lastAutoSync = Date()
            self.bluetooth.requestFileSync()
        }
        bluetooth.onDeviceID = { [weak self] value in
            guard let self else {return}
            if self.watchUnitID != value {
                self.bandReadTask?.cancel()
                self.bandHistory=BandRecoveryIndex(device:"",samples:[])
            }
            self.watchUnitID = value
            if !self.preview, !self.isClearingReadingHistory, self.bluetooth.isConnected,
               let device = self.bluetooth.bandArchiveID, device == value,
               let start = self.bluetooth.connectedSince {
                for sample in self.openingSamples.take(confirmed: device, since: start) {
                    self.journal.append(sample, device: device)
                    self.panelTrail.record(sample.kind.rawValue, value: sample.value,
                                           at: sample.timestamp, device: device)
                }
            }
            self.scheduleHealthRefresh()
        }
        bluetooth.onSyncFinished = { [weak self] success in
            guard let self else { return }
            self.manualFileSync = false
            if let device=self.bluetooth.bandArchiveID,let link=self.bluetooth.connectedSince {
                self.sleepReadGate.didRead(device:device,link:link,at:Date())
                // A small directory transfer can finish between two view updates.
                self.bandFileRevision &+= 1
            }
            // Some files may be valid even if a subsequent transfer failed.
            self.reloadBandArchive()
            if !self.preview && success && self.cloudSyncEnabled && self.autoUpload {
                Task { await self.uploads.syncNow(force: false) }
            }
        }
        bluetooth.onFile = { [weak self] url, metadata in
            guard let self else { return }
            self.lastReceivedAt = Date()
            guard self.bluetooth.archiveRegion == self.cloud.region else { self.log("账户区域已变化，原文件保留，等候同一区域恢复"); return }
            let id = metadata.deviceID > 0 ? String(metadata.deviceID) : (!self.watchUnitID.isEmpty ? self.watchUnitID : self.cloud.deviceId)
            let type = GarminDataType(fitSubtype: UInt8(clamping: metadata.subtype))
            do {
                try self.uploads.enqueue(fileURL: url, deviceID: id, dataType: type)
                self.lastLocalSavedAt = Date(); self.storageIssues.remove("fileQueueWriteFailed")
                self.log("已接收\(type.label)原始文件，已暂存在本机")
                self.refreshLocalDataSummary()
            }
            catch { self.storageIssues.insert("fileQueueWriteFailed"); self.log("文件入队失败：\(error.localizedDescription)") }
            if self.cloudSyncEnabled && self.autoUpload && !self.preview { Task { await self.uploads.syncNow(force: false) } }
        }
    }

    private func startBackgroundWork() {
        guard !preview else {return}
        uploads.$isSyncing.removeDuplicates().dropFirst().sink { [weak self] syncing in
            if !syncing { self?.scheduleHealthRefresh() }
        }.store(in: &subscriptions)
        bluetooth.$canSyncFiles.combineLatest($watchUnitID,$isMaintainingLocalStorage)
            .removeDuplicates {a,b in a.0==b.0 && a.1==b.1 && a.2==b.2}
            .receive(on: RunLoop.main).sink { [weak self] state in
            guard let self, state.0,!state.2,!self.preview,!self.isClearingReadingHistory,
                  !self.isMaintainingLocalStorage, self.watchUnitID==state.1,
                  self.bluetooth.canSyncFiles,self.bluetooth.isConnected else {return}
            let isBand = self.bluetooth.bandArchiveID != nil
            if isBand && self.bluetooth.bandArchiveID != self.watchUnitID {return}
            let readBand=self.bandReadGate.take(device:self.bluetooth.bandArchiveID,
                confirmed:self.watchUnitID,link:self.bluetooth.connectedSince,
                ready:self.bluetooth.canSyncFiles,blocked:self.bluetooth.isTransferringFiles)
            if readBand { self.reloadBandArchive() }
            if self.recentSyncRequested {
                self.recentSyncRequested = false; self.fileSyncRequested = false; self.manualFileSync = true
                self.bluetooth.requestRecentActivity()
                return
            }
            if self.fileSyncRequested {
                self.fileSyncRequested = false; self.manualFileSync = true
                self.bluetooth.requestFileSync()
                return
            }
            // One read-only pull on a ready CIRQA connection. Leave periodic
            // cloud sync, uploads and device archive flags untouched.
            guard (readBand || (!isBand && self.autoSync)), !self.bluetooth.isTransferringFiles else { return }
            self.lastAutoSync = Date()
            self.bluetooth.requestFileSync()
        }.store(in: &subscriptions)
        bluetooth.$registeredMetrics.combineLatest(bluetooth.$availableMetrics)
            .map { $0.union($1) }.removeDuplicates().dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        bluetooth.$isConnected.removeDuplicates().dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.objectWillChange.send()
        }.store(in: &subscriptions)
        bluetooth.$isConnected.removeDuplicates().sink { [weak self] connected in
            if !connected { self?.manualFileSync = false; self?.clearIntervals() }
        }.store(in: &subscriptions)
        cloud.$region.sink { [weak self] region in self?.bluetooth.updateCloudRegion(region) }.store(in: &subscriptions)
        cloud.$accountGUID.sink { [weak self] guid in
            guard let self else { return }
            self.bluetooth.updateAccountGUID(self.cloudSyncEnabled && !guid.isEmpty ? guid : nil)
            Task { @MainActor [weak self] in self?.reconcileHealthScope() }
        }.store(in: &subscriptions)
        cloud.$deviceId.removeDuplicates().sink { [weak self] id in
            if self?.watchUnitID.isEmpty == true { self?.watchUnitID = id }
            self?.scheduleHealthRefresh()
        }.store(in: &subscriptions)
        cloud.$devices.sink { [weak self] _ in
            self?.scheduleHealthRefresh()
        }.store(in: &subscriptions)
        cloud.$isAuthenticated.sink { [weak self] authenticated in
            guard let self else { return }
            if authenticated {
                self.showLogin = false
                self.log("\(self.cloud.region.title)账户已连接")
                if !self.preview { self.bluetooth.resumeRequestedConnection() }
                if self.cloudSyncEnabled && self.autoUpload && !self.preview { Task { await self.uploads.syncNow(force: false) } }
            }
        }.store(in: &subscriptions)
        if !preview { activities.attach(cloud); connectIQ.attach(cloud) }
        activities.$accountRevision.dropFirst().sink { [weak self] _ in self?.resetActivityBrowsing() }.store(in: &subscriptions)
        developer.attach(self)
        weather.attach(cloud: cloud, bluetooth: bluetooth)
        Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] date in
            self?.tickSynchronization(at: date)
        }.store(in: &subscriptions)
        if !preview { restoreSeries(day: Date()); refreshLocalDataSummary() }
        if !preview { Task { await retryReceivedFiles() } }
    }

    /// Merge startup device/account/upload bursts after publishers have committed.
    func scheduleHealthRefresh() {
        scheduledHealthRefresh?.cancel()
        scheduledHealthRefresh = Task { @MainActor [weak self] in
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            await self?.refreshHealthMetrics(force: true)
        }
    }

    var visibleMetrics: [MetricKind] {
        MetricKind.allCases.filter { floatingMetrics.contains($0) && availableMetricKinds.contains($0) }
    }
    var availableMetricKinds: Set<MetricKind> { MetricLayout.available(readings: Set(metrics.keys), registered: bluetooth.registeredMetrics, discovered: bluetooth.availableMetrics) }
    var dashboardVisibleMetrics: [MetricKind] { MetricLayout.ordered(selection: dashboardMetrics.intersection(availableMetricKinds), order: dashboardOrder) }
    var hasActiveFileOperations: Bool { uploads.isSyncing || bluetooth.isTransferringFiles || activities.busy || activities.managingDownloads || connectIQ.busy || isExportingLocalData || isMaintainingLocalStorage }
    var preferredColorScheme: ColorScheme? { appearance == .system ? nil : appearance == .light ? .light : .dark }
    var menuVisibleMetrics: [MetricKind] { MetricKind.allCases.filter { menuMetrics.contains($0) && availableMetricKinds.contains($0) } }
    var floatingColumns: Int { min(floatingSize.columns, max(1, visibleMetrics.count)) }
    var floatingWidth: CGFloat { min(500, floatingSize.width) * min(1.3, fontScale) }
    var floatingHeight: CGFloat { floatingDetailed ? 302 + 96 * (fontScale - 1) : 146 + 56 * (fontScale - 1) }
    func selectedMetrics(for destination: MetricDestination) -> Set<MetricKind> {
        switch destination { case .dashboard: return dashboardMetrics; case .floating: return floatingMetrics; case .menu: return menuMetrics }
    }
    func setMetrics(_ metrics: Set<MetricKind>, for destination: MetricDestination) {
        switch destination { case .dashboard: dashboardMetrics = metrics; case .floating: floatingMetrics = metrics; case .menu: menuMetrics = metrics }
    }
    func select(_ metrics: [MetricKind], enabled: Bool, destination: MetricDestination) {
        var selected = selectedMetrics(for: destination)
        if enabled { selected.formUnion(metrics) } else { selected.subtract(metrics) }
        setMetrics(selected, for: destination)
    }
    func refreshMetricsNow() { Task { await refreshHealthMetrics(force: true) } }
    func widgetSnapshot() -> PulseWidgetSnapshot {
        let day = Calendar.current.startOfDay(for: now)
        let readings = MetricKind.allCases.filter { $0.isDisplayMetric && widgetMetrics.contains($0) }.map { kind -> PulseWidgetReading in
            let sample = metrics[kind], series = series(for: kind)
            let canonical = kind.timelineKind ?? kind
            let fixedRange = ["solarIntensity", "bodyBattery", "stress", "spo2", "trainingReadiness"].contains(canonical.rawValue)
            let lower = fixedRange || canonical.seriesStyle == .bars ? 0 : max(0, (series?.minimum ?? 0) - 5)
            let upper = fixedRange ? 100 : max(lower + 1, (series?.maximum ?? 1) * 1.1 + 5)
            let segments = (series?.segments ?? []).map { segment in segment.map { PulseWidgetPoint(seconds: max(0, $0.timestamp.timeIntervalSince(day)), value: $0.value!, endSeconds: $0.end.map { $0.timeIntervalSince(day) }) } }
            return PulseWidgetReading(id: kind.rawValue, title: kind.title, symbol: kind.symbol, value: display(kind), unit: kind.unit,
                source: sample?.source ?? "等待同步", updatedAt: sample?.timestamp, stale: isStale(kind), category: kind.category.rawValue,
                segments: segments, lowerBound: lower, upperBound: upper, style: canonical.seriesStyle == .bars ? "bars" : canonical.seriesStyle == .area ? "area" : "line")
        }
        return PulseWidgetSnapshot(generatedAt: now, day: day, regionTitle: cloud.region.title, watchConnected: bluetooth.isConnected, readings: readings, appearance: appearance.rawValue)
    }
    func writeWidgetSnapshot(force: Bool = false) {
        guard !preview, force || Date().timeIntervalSince(lastWidgetBuild) >= 30 else { return }
        lastWidgetBuild = Date(); widgetPublisher.publish(widgetSnapshot(), force: force)
    }
    private var batterySource:String?
    private func resumeBattery(device:String,since:Date,hasFresh:Bool) {
        guard batterySource != device,!isMaintainingLocalStorage,!isClearingReadingHistory else{return}
        batterySource=device
        if hasFresh {return}
        let root=AppPaths.root,now=Date(),generation=localHistoryGeneration
        Task { @MainActor [weak self] in
            let previous=await Task.detached(priority:.utility) {
                ReviewArchive.recentBattery(root:root,device:device,now:now)
            }.value
            guard let self, self.batterySource==device,self.localHistoryGeneration==generation,
                  !self.preview,!self.isClearingReadingHistory,!self.isMaintainingLocalStorage else{return}
            guard self.bluetooth.bandArchiveID==device,self.bluetooth.isConnected,
                  self.bluetooth.connectedSince==since else {
                self.batterySource=nil;return
            }
            guard let previous,previous.date<since,
                  self.energyReading(at:Date()).map({$0.stamp>=previous.date}) != true else{return}
            self.panelTrail.record("bodyBattery",value:previous.value,at:previous.date,device:device)
            self.objectWillChange.send()
        }
    }
    func energyReading(at now:Date) -> PanelTrail.Energy? {
        guard !preview,bluetooth.isConnected,!isClearingReadingHistory else{return nil}
        return panelTrail.energy(metrics[.bodyBattery],device:bluetooth.bandArchiveID,
                                 since:bluetooth.connectedSince,now:now,unavailable:metricNotes[.bodyBattery] != nil)
    }
    func menuReading(_ kind:MetricKind) -> String {
        if kind.rawValue == "hrv" { return liveVariability(at: Date()).number }
        if kind == .bodyBattery,!preview {
            guard let p=energyReading(at:Date()) else{return "—"}
            return DayReview.number(p.value)
        }
        return display(kind)
    }
    var menuAccessibilityText: String {
        let readings = menuVisibleMetrics.prefix(5).map { kind in
            if kind.rawValue == "hrv" {return liveVariability(at:Date()).spoken}
            if kind == .bodyBattery,let p=energyReading(at:Date()),p.showTime {
                return "身体电量 \(menuReading(kind))%（\(p.stamp.formatted(date:.omitted,time:.shortened))）"
            }
            return "\(kind.title): \(menuReading(kind)) \(kind.unit)"
        }.joined(separator: "; ")
        return readings.isEmpty ? "Garman" : "Garman · " + readings
    }
    var invalidCalorieHint: String? {
        guard !preview,let device=bluetooth.bandArchiveID,let kind=MetricKind(rawValue:"calories"),
              let sample=metrics[kind],sample.origin == .watch,!isStale(kind),
              let link=bluetooth.connectedSince,sample.timestamp>=link,
              bandHistory.invalidCalorie(sample.value,at:sample.timestamp,for:device) else{return nil}
        return "手环的静息消耗有误，原读数"+DayReview.number(sample.value)+"千卡。请在健康档案的基本资料里同步年龄、身高和体重。"
    }
    func display(_ kind: MetricKind) -> String {
        guard let sample = metrics[kind], metricNotes[kind] == nil, kind.isOvernightHRV || !isStale(kind) else { return "—" }
        if kind.rawValue=="calories",invalidCalorieHint != nil {return "—"}
        if kind == .hrvStatus { return GarminHRVStatus(rawValue: Int(sample.value))?.title ?? "—" }
        return sample.formatted
    }
    func freshness(_ sample: MetricSample) -> MetricFreshness {
        MetricFreshness.evaluate(sample, now: now, connected: bluetooth.isConnected,
                                 syncedAt: sample.kind.isOvernightHRV ? hrvReport?.refreshedAt : metricSyncedAt[sample.kind])
    }
    func isStale(_ kind: MetricKind) -> Bool {
        guard let sample = metrics[kind] else { return true }
        return !preview && freshness(sample).stale
    }
    func detail(_ kind: MetricKind) -> String {
        if preview { return "演示数据" }
        if kind.isOvernightHRV, let sample = metrics[kind] {
            return L10n.format("夜间记录日期：{0}；最近同步：{1}", GarminHealthMetrics.calendarDate(sample.timestamp), hrvReport?.refreshedAt.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)) ?? "—")
        }
        if kind.rawValue=="calories",let message=invalidCalorieHint {return message}
        if let note = metricNotes[kind] { return note }
        if let sample = metrics[kind] {
            let time = sample.timestamp.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(L10n.locale))
            return isStale(kind) ? "上次 \(sample.formatted) · \(time) · 已过期" : "\(sample.source) · \(time)"
        }
        if kind.group != .live || kind.definition.dailyKey != nil { return "等待今日同步记录或手表读数" }
        if !bluetooth.isConnected { return "等待连接手表" }
        return bluetooth.availableMetrics.contains(kind) ? "已订阅 · 等待读数" : "当前服务未开放此指标"
    }
    func receive(_ sample: MetricSample) {
        if sample.origin == .watch { lastReceivedAt = Date() }
        if sample.origin != .watch, let current = metrics[sample.kind], current.origin == .watch, !isStale(sample.kind) { return }
        metricSyncedAt[sample.kind] = Date()
        metrics[sample.kind] = sample; metricNotes.removeValue(forKey: sample.kind)
        guard !sample.kind.isDeviceStatus else { return }
        if isClearingReadingHistory { if !preview { journal.append(sample, device: bluetooth.bandArchiveID) }; return }
        if !preview, sample.origin == .watch, sample.timestampIsMeasurement != false,
           let id=bluetooth.bandArchiveID,let since=bluetooth.connectedSince,sample.timestamp>=since {
            if sample.kind == .steps, bluetooth.isConnected, bluetooth.pairedBandID == id {
                bandMotion.observe(sample.value, date:sample.timestamp, device:id,
                                   now:Date(), connectedSince:since,
                                   target:ProfileSources.shared.stepTarget(for:id))
            }
            resumeBattery(device:id,since:since,hasFresh:sample.kind == .bodyBattery)
            panelTrail.record(sample.kind.rawValue,value:sample.value,at:sample.timestamp,device:id)
        }
        var points = history[sample.kind] ?? []; points.append(sample)
        if points.count > 240 { points.removeFirst(points.count - 240) }
        history[sample.kind] = points
        if sample.origin == .watch, sample.kind.acceptsLiveTimeline {
            let incoming = MetricDaySeries(kind: sample.kind, day: Calendar.current.startOfDay(for: sample.timestamp),
                points: [MetricSeriesPoint(timestamp: sample.timestamp, value: sample.value, origin: .watch)],
                source: "Mac 接收的手表读数 · 每分钟最近一次", refreshedAt: Date())
            mergeSeries([sample.kind: incoming], day: sample.timestamp)
        }
        if !preview {
            let device = bluetooth.bandArchiveID
            if device == nil, bluetooth.isConnected, let start = bluetooth.connectedSince,
               let paired = bluetooth.pairedBandID,
               openingSamples.hold(sample, since: start, paired: paired) { return }
            journal.append(sample, device: device)
        }
    }
    func log(_ text: String) {
        events.insert(ActivityLog(message: text), at: 0)
        if events.count > 150 { events.removeLast(events.count - 150) }
    }
    func refreshHealthMetrics(force: Bool = false) async {
        let key = HealthRefreshKey(owner: seriesOwner, device: watchUnitID.isEmpty ? cloud.deviceId : watchUnitID, threshold: sunlightThreshold)
        if let task = healthRefreshTask {
            let inFlightKey = healthRefreshKey
            await task.value
            if inFlightKey != key, !Task.isCancelled { await refreshHealthMetrics(force: force) }
            return
        }
        guard !preview, cloud.isAuthenticated, !Task.isCancelled, force || now.timeIntervalSince(lastHealthRefresh) >= 60 else { return }
        let requestID = UUID()
        healthRefreshID = requestID; healthRefreshKey = key
        let task = Task<Void, Never> { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if healthRefreshID == requestID { healthRefreshTask = nil; healthRefreshKey = nil }
            }
            await performHealthRefresh(force: force)
        }
        healthRefreshTask = task
        await task.value
    }

    private func performHealthRefresh(force: Bool) async {
        guard !preview, cloud.isAuthenticated, !Task.isCancelled else { return }
        let device = watchUnitID.isEmpty ? cloud.deviceId : watchUnitID
        guard !device.isEmpty, cloud.devices.contains(where: { $0.id == device }) else {
            if force { healthStatus = "请在设备账号中选择关联手表，再刷新健康数据。" }
            return
        }
        isRefreshingHealth = true; lastHealthRefresh = Date()
        let owner = seriesOwner, threshold = sunlightThreshold
        defer {
            isRefreshingHealth = false
            if owner != seriesOwner || device != (watchUnitID.isEmpty ? cloud.deviceId : watchUnitID) || threshold != sunlightThreshold { scheduleHealthRefresh() }
        }
        let snapshot = await cloud.healthMetrics(deviceID: device, sunlightThreshold: threshold)
        guard owner == seriesOwner, device == (watchUnitID.isEmpty ? cloud.deviceId : watchUnitID), threshold == sunlightThreshold, cloud.isAuthenticated else { return }
        if let report = snapshot.hrv { applyHRV(report) }
        for sample in snapshot.samples where !sample.kind.isOvernightHRV { receive(sample) }
        if !snapshot.samples.isEmpty {
            var report = dailySummaryReport ?? DailySummaryReport()
            report.merge(day: Date(), samples: snapshot.samples)
            dailySummaryReport = report
            dailySummaryStore?.save(report)
        }
        for (kind, note) in snapshot.notes where metrics[kind] == nil || isStale(kind) { metricNotes[kind] = note }
        healthStatus = snapshot.detail
        if let series = snapshot.solarSeries { mergeSeries([.solarIntensity: series], day: series.day) }
        await refreshSeries(day: Date(), force: force)
    }

    func applyHRV(_ incoming: GarminHRVReport) {
        var report = incoming
        // Preserve previously loaded nights for the same account and current window.
        for (key, points) in hrvReport?.nights ?? [:] where report.nights[key] == nil && report.summaries.contains(where: { GarminHealthMetrics.calendarDate($0.day) == key }) { report.nights[key] = points }
        hrvReport = report
        hrvStatusMessage = report.nightWarning ?? ""
        hrvMessageDay = report.latest.map { GarminHealthMetrics.calendarDate($0.day) }
        for kind in [MetricKind.hrvNight, .hrvWeekly, .hrvStatus, .hrvHigh] { metrics.removeValue(forKey: kind); metricNotes.removeValue(forKey: kind) }
        for sample in report.samples { receive(sample) }
        hrvStore?.save(report)
        if report.latest != nil, !AppPreferences.shared.bool(forKey: "overnightHRVIntroduced") {
            dashboardMetrics.formUnion([.hrvNight, .hrvWeekly, .hrvStatus])
            floatingMetrics.formUnion([.hrvNight, .hrvWeekly, .hrvStatus])
            AppPreferences.shared.set(true, forKey: "overnightHRVIntroduced")
        }
    }
    func hrvMessage(for day: Date) -> String {
        hrvMessageDay == GarminHealthMetrics.calendarDate(day) ? hrvStatusMessage : ""
    }
    func loadHRVNight(_ day: Date) async {
        guard !preview, cloud.isAuthenticated else { return }
        let owner = seriesOwner, key = GarminHealthMetrics.calendarDate(day), requestID = UUID()
        hrvRequestID = requestID; hrvLoading = true; hrvStatusMessage = ""; hrvMessageDay = key
        defer { if hrvRequestID == requestID { hrvLoading = false } }
        do {
            let (summary, points) = try await cloud.overnightHRVNight(day: day)
            guard owner == seriesOwner, hrvRequestID == requestID, !Task.isCancelled else { return }
            var report = hrvReport ?? GarminHRVReport(summaries: [], nights: [:], refreshedAt: Date())
            if let summary {
                report.summaries.removeAll { $0.day == summary.day }
                report.summaries.append(summary); report.summaries.sort { $0.day < $1.day }
            }
            report.nights[key] = points; report.nightWarning = nil
            applyHRV(report)
            hrvMessageDay = key
            hrvStatusMessage = points.contains(where: { $0.value != nil }) ? "" : "该夜间尚无 HRV 记录"
        } catch {
            if owner == seriesOwner, hrvRequestID == requestID, !Task.isCancelled {
                hrvStatusMessage = "夜间 HRV 暂时无法读取，请稍后重试。"
            }
        }
    }

    func openMetric(_ kind: MetricKind, day: Date? = nil) {
        if kind.isDeviceStatus { openSettings(.watch); return }
        guard kind.isDisplayMetric else { return }
        detailDay = day ?? Date(); openSettings(.overview); detailMetric = kind
        Task { await refreshSeries(day: detailDay) }
    }
    func openSettings(_ page: AppPage = .overview) {
        if page.isSettings { settingsPage = page }
        detailMetric = nil; self.page = page
        onOpenSettings?(page)
    }
    func enablePreview() {
        preview = true; cloud.setNetworkEnabled(false); uploads.automaticSyncEnabled = false
        log("已进入演示预览；蓝牙与上传暂停")
        floatingEnabled = false
        for (id, text) in zip(Instrument.ids, Instrument.demo) {
            guard let kind = MetricKind(rawValue: id), let value = Double(text) else { continue }
            metrics[kind] = MetricSample(kind: kind, value: value, source: "DEMO")
        }
        metrics[.watchBattery] = MetricSample(kind: .watchBattery, value: 84, source: "DEMO")
        healthStatus = "演示预览 · 所有数值均为模拟数据"
    }
}

enum AppPage: String, CaseIterable, Identifiable {
    static var navigationPages: [Self] { [.overview, .activities, .connectIQ, .watch, .sync] }
    static var settingsPages: [Self] { [.settings, .appearance, .metricSelection, .refresh, .developer, .updates, .about] }
    var isSettings: Bool { Self.settingsPages.contains(self) }
    var navigationPage: Self { self == .account ? .watch : isSettings ? .settings : self }
    case overview, activities, watch, account, connectIQ, sync, settings, appearance, metricSelection, refresh, developer, updates, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overview: return L10n.text("健康看板")
        case .activities: return L10n.text("运动记录")
        case .connectIQ: return "Connect IQ"
        case .watch: return L10n.text("设备")
        case .account: return L10n.text("设备账号")
        case .sync: return L10n.text("同步记录")
        case .settings: return L10n.text("设置")
        case .appearance: return L10n.text("显示设置")
        case .updates: return L10n.text("软件更新")
        case .metricSelection: return L10n.text("指标选择")
        case .refresh: return L10n.text("网络与刷新")
        case .developer: return L10n.text("开发者集成")
        case .about: return L10n.text("关于")
        }
    }
    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .activities: return "figure.run"
        case .connectIQ: return "watchface.applewatch.case"
        case .watch: return "applewatch"
        case .account: return "person.crop.circle"
        case .sync: return "arrow.triangle.2.circlepath"
        case .settings: return "gearshape"
        case .appearance: return "menubar.rectangle"
        case .updates: return "arrow.down.circle"
        case .metricSelection: return "checklist"
        case .refresh: return "arrow.clockwise"
        case .developer: return "curlybraces"
        case .about: return "info.circle"
        }
    }
}
