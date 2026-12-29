// MARK: - Sources/GarminBar/Models/WatchDiscovery.swift

import Foundation

struct NearbyWatch: Identifiable, Equatable {
    let id: UUID
    var name: String
    var rssi: Int
    var lastSeen: Date
    var offersHeartRate: Bool
    var offersGarmin: Bool
    var serviceSummary: String { offersGarmin ? "Garmin 蓝牙服务" : offersHeartRate ? "仅心率广播，未用于同步" : "其他蓝牙设备" }
    var shortID: String { String(id.uuidString.suffix(8)) }
}

struct WatchDiscoveryStore {
    private var records: [UUID: NearbyWatch] = [:]
    let capacity: Int
    let lifetime: TimeInterval
    init(capacity: Int = 40, lifetime: TimeInterval = 20) { self.capacity = max(1, capacity); self.lifetime = max(1, lifetime) }
    func contains(_ id: UUID) -> Bool { records[id] != nil }
    func knowsGarmin(_ id: UUID) -> Bool { records[id]?.offersGarmin == true }
    mutating func reset() { records.removeAll() }
    mutating func insert(_ incoming: NearbyWatch, now: Date) {
        var watch = incoming
        if let previous = records[watch.id] {
            if watch.name == "未命名设备" { watch.name = previous.name }
            watch.offersGarmin = watch.offersGarmin || previous.offersGarmin
            watch.offersHeartRate = watch.offersHeartRate || previous.offersHeartRate
        }
        records[watch.id] = watch
        _ = visible(now: now)
    }
    mutating func visible(now: Date) -> [NearbyWatch] {
        records = records.filter { now.timeIntervalSince($0.value.lastSeen) <= lifetime }
        let sorted = records.values.sorted {
            if $0.offersGarmin != $1.offersGarmin { return $0.offersGarmin }
            if $0.rssi != $1.rssi { return $0.rssi > $1.rssi }
            return $0.id.uuidString < $1.id.uuidString
        }
        let result = Array(sorted.prefix(capacity))
        records = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })
        return result
    }
}

// MARK: - Sources/GarminBar/Models/ConnectionPolicy.swift

import Foundation

enum BluetoothAccess: Int, CaseIterable {
    case notDetermined = 0, restricted, denied, allowed
}

enum ConnectionStartupPolicy {
    enum WakeAction { case none, reconnect, checkStream }
    static func canConnect(automatically: Bool, savedWatch: Bool, access: BluetoothAccess, preview: Bool) -> Bool {
        automatically && savedWatch && access == .allowed && !preview
    }
    static func canResume(activated: Bool, requested: Bool, automatic: Bool, connected: Bool, connecting: Bool) -> Bool {
        activated && requested && automatic && !connected && !connecting
    }
    static func afterWake(activated: Bool, requested: Bool, automatic: Bool, connected: Bool, connecting: Bool) -> WakeAction {
        guard activated && requested && automatic else { return .none }
        if connected { return .checkStream }
        return connecting ? .none : .reconnect
    }
}

enum WatchConnectionStage: String, CaseIterable {
    case permission, bluetoothOff, idle, discovering, discovered, connecting, negotiating, ready, receiving
    var title: String {
        switch self {
        case .permission: return "等待蓝牙授权"
        case .bluetoothOff: return "蓝牙已关闭"
        case .idle: return "等待连接手表"
        case .discovering: return "正在寻找手表"
        case .discovered: return "已发现手表"
        case .connecting: return "正在建立蓝牙连接"
        case .negotiating: return "正在准备数据通道"
        case .ready: return "数据通道已就绪"
        case .receiving: return "正在接收手表数据"
        }
    }
    static func resolve(access: BluetoothAccess, powered: Bool?, scanning: Bool, discovered: Bool,
                        connecting: Bool, connected: Bool, protocolReady: Bool, lastSample: Date?, now: Date) -> Self {
        if access != .allowed { return .permission }
        if powered == false { return .bluetoothOff }
        if connected {
            if protocolReady {
                return lastSample.map { now.timeIntervalSince($0) < 90 } == true ? .receiving : .ready
            }
            return .negotiating
        }
        if connecting { return .connecting }
        if scanning { return .discovering }
        return discovered ? .discovered : .idle
    }
}

/// Setup progress follows transport readiness, not the arrival of optional sensors.
enum WatchSetupStep: Int, CaseIterable {
    case prepare, choose, confirm, sync
    var title: String {
        switch self {
        case .prepare: return "准备手表"
        case .choose: return "选择设备"
        case .confirm: return "确认连接"
        case .sync: return "选择同步方式"
        }
    }
    static func resolve(scanning: Bool, discovered: Bool, connecting: Bool, connected: Bool, filesReady: Bool) -> Self {
        if connected { return filesReady ? .sync : .confirm }
        if connecting { return .confirm }
        return scanning || discovered ? .choose : .prepare
    }
}

/// A BLE connection alone is not a stream. Only a previously identified CIRQA
/// that sent no protocol response is eligible for an automatic transport reset.
struct BandLinkPolicy {
    enum State: String { case offline, opening, waiting, receiving, quiet, retrying }
    private(set) var retries = 0
    private(set) var retryAt: Date?
    private(set) var requestAt: Date?
    private(set) var answered = false
    private(set) var wake: Date?
    mutating func opened() { requestAt = nil; answered = false; retryAt = nil; wake = nil }
    mutating func woke(at now: Date, last: Date?) {
        // Do not move an existing deadline on each short maintenance wake.
        guard last != nil, retryAt == nil, wake == nil else { return }
        wake = now
    }
    mutating func stalledAfterWake(at now: Date, last: Date?, busy: Bool) -> Bool {
        guard let wake, let last else { return false }
        guard last < wake, now >= wake else { self.wake = nil; return false }
        guard !busy, now.timeIntervalSince(wake) >= 15, now.timeIntervalSince(last) >= 20 else { return false }
        self.wake = nil
        return true
    }
    mutating func registered(at time: Date) { requestAt = time }
    mutating func received() { answered = true; retries = 0; retryAt = nil }
    mutating func reset() { self = Self() }
    func state(at now: Date, connected: Bool, connecting: Bool, lastSample: Date?) -> State {
        if retryAt != nil { return .retrying }
        guard connected else { return connecting ? .opening : .offline }
        guard let lastSample else { return .waiting }
        return (0...90).contains(now.timeIntervalSince(lastSample)) ? .receiving : .quiet
    }
    func silent(at time: Date, saved: Bool, idle: Bool) -> Bool {
        guard let requestAt, saved, idle, !answered, retryAt == nil else { return false }
        return time.timeIntervalSince(requestAt) >= 30
    }
    mutating func begin(at time: Date, saved: Bool, idle: Bool, automatic: Bool, manual: Bool = false) -> Bool {
        guard silent(at: time, saved: saved, idle: idle), let requestAt else { return false }
        guard manual || (automatic && retries < 2 &&
            time.timeIntervalSince(requestAt) >= (retries == 0 ? 30 : 60)) else { return false }
        retries += 1
        self.requestAt = nil
        retryAt = time.addingTimeInterval(3)
        return true
    }
    mutating func resume(at now: Date) -> Bool {
        guard let retryAt, now >= retryAt || retryAt.timeIntervalSince(now) > 5 else { return false }
        self.retryAt = nil
        return true
    }
}
