import Foundation

enum PulseRuntime {
    static var isDevelopmentBuild: Bool { Bundle.main.object(forInfoDictionaryKey: "WristBeamDevelopmentBuild") as? Bool == true }
    static var isPreview: Bool { CommandLine.arguments.contains("--preview") || Bundle.main.object(forInfoDictionaryKey: "GarminPulsePreview") as? Bool == true }
    static var previewsOnboarding: Bool { isPreview && (CommandLine.arguments.contains("--preview-onboarding") || Bundle.main.object(forInfoDictionaryKey: "WristBeamPreviewOnboarding") as? Bool == true) }
}

final class AppPreferences {
    // Foundation rejects using the app's own bundle identifier as a suite name.
    // Access its persistent domain directly so bundled and direct launches agree.
    static let shared = AppPreferences(domain: PulseRuntime.previewsOnboarding ? "local.cirqa.wristbeamtest.preview.onboarding" : PulseRuntime.isPreview ? "local.cirqa.wristbeamtest.preview" : "local.cirqa.wristbeamtest")
    private let domain: String
    private let defaults = UserDefaults.standard
    init(domain: String = "local.cirqa.wristbeamtest") { self.domain = domain }
    func object(forKey key: String) -> Any? { defaults.persistentDomain(forName: domain)?[key] }
    func string(forKey key: String) -> String? { object(forKey: key) as? String }
    func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    func bool(forKey key: String) -> Bool { (object(forKey: key) as? NSNumber)?.boolValue ?? false }
    func set(_ value: Any?, forKey key: String) {
        var values = defaults.persistentDomain(forName: domain) ?? [:]
        values[key] = value
        defaults.setPersistentDomain(values, forName: domain)
        defaults.synchronize()
    }
    func removeObject(forKey key: String) { set(nil, forKey: key) }
    var cloudSyncEnabled: Bool {
        if let saved = object(forKey: "cloudSyncEnabled") as? Bool { return saved }
        // Preserve existing cloud users; a fresh installation is local-first.
        return bool(forKey: "autoSync") || ["garmin.cn", "garmin.com"].contains {
            !(string(forKey: "\($0).selectedDeviceID") ?? "").isEmpty
        }
    }
    func prepareSetupDefaults() {
        // Freeze the migration once; receiving files later must not opt into cloud access.
        if object(forKey: "cloudSyncEnabled") == nil { set(cloudSyncEnabled, forKey: "cloudSyncEnabled") }
        guard object(forKey: "setupDefaultsVersion") == nil else { return }
        let legacyWatch = string(forKey: "watchIdentifier").flatMap(UUID.init(uuidString:)) != nil
        if object(forKey: "autoSync") == nil { set(legacyWatch, forKey: "autoSync") }
        if object(forKey: "floatingEnabled") == nil { set(legacyWatch, forKey: "floatingEnabled") }
        if object(forKey: "watchConnectOnLaunch") == nil { set(false, forKey: "watchConnectOnLaunch") }
        set(1, forKey: "setupDefaultsVersion")
    }
}

enum AppPaths {
    static let root: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(PulseRuntime.previewsOnboarding ? "WristBeamOnboardingPreview" : PulseRuntime.isPreview ? "GarminPulsePreview" : "WristBeamCirqaTest", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }()
    static func directory(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return url
    }
}

struct ActivityLog: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
}

final class TelemetryJournal {
    enum Event { case saved(Date), failed(Int) }
    var onEvent: ((Event) -> Void)?
    private let queue = DispatchQueue(label: "cn.wristbeam.telemetry", qos: .utility)
    private let directory: URL
    private let write: (Data, URL) throws -> Void
    private var lastSaved: [String: Date] = [:]
    private var pending: [(Date, Data)] = []
    private var attempts = 0
    private var scheduled = false
    private var dropped = 0
    init(directory: URL = AppPaths.directory("Telemetry"), writer: ((Data, URL) throws -> Void)? = nil) {
        self.directory = directory
        self.write = writer ?? { bytes, file in
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            if !FileManager.default.fileExists(atPath: file.path) {
                guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            }
            let handle = try FileHandle(forWritingTo: file)
            defer { try? handle.close() }
            let offset = try handle.seekToEnd()
            do { try handle.write(contentsOf: bytes); try handle.synchronize() }
            catch { try? handle.truncate(atOffset: offset); throw error }
        }
    }
    func append(_ sample: MetricSample, device: String? = nil) {
        // Latest MCP values live in AppModel.metrics. Cloud history has its own
        // account-scoped caches; the local journal reader consumes watch rows only.
        guard sample.origin == .watch, !sample.kind.isDeviceStatus, sample.value.isFinite else { return }
        enqueue(.init(kind:sample.kind.rawValue,value:sample.value,timestamp:sample.timestamp,
                      device:device,timestampIsMeasurement:sample.timestampIsMeasurement,origin:"watch"),
                spacing:1)
    }
    func appendVerifiedMinute(_ reading:LiveHRV.Reading, device:String) {
        guard let unit=UInt32(device),unit>0,String(unit)==device,
              let coverage=reading.coverage, (0.8...1).contains(coverage),
              let pairs=reading.pairs,pairs>=30,reading.value.isFinite,reading.value>0 else{return}
        enqueue(.init(kind:"rmssd60",value:reading.value,timestamp:reading.at,
                      device:device,timestampIsMeasurement:true,origin:"garman"),spacing:60)
    }
    private func enqueue(_ record:JournalRecord,spacing:TimeInterval) {
        queue.async { [self] in
            let identity = (record.device ?? "") + "|" + record.kind
            if let previous=lastSaved[identity],record.timestamp.timeIntervalSince(previous)<spacing {return}
            let encoder=JSONEncoder();encoder.dateEncodingStrategy = .iso8601
            guard var bytes = try? encoder.encode(record) else { onEvent?(.failed(pending.count + 1)); return }
            bytes.append(0x0A)
            guard pending.count < 4096 else { dropped += 1; onEvent?(.failed(pending.count + dropped)); return }
            lastSaved[identity] = record.timestamp
            pending.append((record.timestamp, bytes))
            if attempts < 3 && !scheduled { flush() }
        }
    }
    private struct JournalRecord: Encodable {
        let kind: String
        let value: Double
        let timestamp: Date
        let device: String?
        let timestampIsMeasurement: Bool?
        let origin: String
    }
    func retry() { queue.async { [self] in attempts = 0; if !scheduled { flush() } } }
    /// Serializes history maintenance with writes, including today's open journal.
    /// Appends queued after this operation resume into the new journal.
    func withExclusiveMutation<T>(_ operation: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                flush()
                guard pending.isEmpty else {
                    continuation.resume(throwing: CocoaError(.fileWriteUnknown)); return
                }
                do {
                    let result = try operation()
                    lastSaved = [:]
                    continuation.resume(returning: result)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
    private func flush() {
        while let item = pending.first {
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.calendar = Calendar(identifier: .gregorian); formatter.dateFormat = "yyyy-MM-dd"
            let file = directory.appendingPathComponent(formatter.string(from: item.0) + ".jsonl")
            do { try write(item.1, file); pending.removeFirst(); attempts = 0; onEvent?(.saved(Date())) }
            catch {
                attempts += 1; onEvent?(.failed(pending.count + dropped))
                if attempts < 3 {
                    scheduled = true
                    queue.asyncAfter(deadline: .now() + Double(attempts)) { [self] in scheduled = false; flush() }
                }
                return
            }
        }
        if dropped > 0 { onEvent?(.failed(dropped)) }
    }
}
