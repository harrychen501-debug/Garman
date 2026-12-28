// MARK: - Sources/GarminBar/Models/HealthAccountScope.swift

import Foundation

enum HealthAccountScope {
    static func resolve(region: GarminRegion, accountGUID: String, networkEnabled: Bool,
                        signedOut: Bool, preferences: AppPreferences) -> String {
        let key = "health.scope." + region.rawValue
        if networkEnabled && !accountGUID.isEmpty {
            let digest = GarminPrivateFile.digest(Data("\(region.rawValue):\(accountGUID)".utf8))
            if preferences.string(forKey: key) != digest { preferences.set(digest, forKey: key) }
            if region == .china {
                let legacy = GarminPrivateFile.digest(Data(accountGUID.utf8))
                if preferences.string(forKey: "health.legacy.china") != legacy { preferences.set(legacy, forKey: "health.legacy.china") }
            }
            return digest
        }
        guard !networkEnabled && !signedOut, let saved = preferences.string(forKey: key), valid(saved) else { return "" }
        return saved
    }
    static func valid(_ value: String) -> Bool {
        value.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

// MARK: - Sources/GarminBar/Models/MetricFreshness.swift

import Foundation

/// Valid historical measurements and current-state readings are different things.
/// All consumers use this policy; transport success never makes an old sample fresh.
struct MetricFreshness: Equatable {
    let recordedAt: Date
    let syncedAt: Date?
    let ageSeconds: TimeInterval
    let stale: Bool
    let suitableForCurrentState: Bool
    let temporalKind: String

    static func evaluate(_ sample: MetricSample, now: Date, connected: Bool, syncedAt: Date? = nil) -> Self {
        let age = max(0, now.timeIntervalSince(sample.timestamp))
        let future = sample.timestamp.timeIntervalSince(now) > 60
        let sameDay = Calendar.current.isDate(sample.timestamp, inSameDayAs: now)
        let overnight = sample.kind.isOvernightHRV
        let daily = sample.timestampIsMeasurement == false || sample.kind.group == .daily || sample.kind.group == .solar && sample.kind != .solarIntensity ||
            ["steps", "calories", "floors", "intensityMinutes", "activeTime", "pushes"].contains(sample.kind.rawValue)
        let stale: Bool
        if overnight {
            // Yesterday's night remains useful until the next nightly record is due.
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: sample.timestamp),
                                                       to: Calendar.current.startOfDay(for: now)).day ?? 0
            stale = future || days > 1
        } else if daily { stale = future || !sameDay }
        else { stale = future || age > sample.kind.definition.freshness || (sample.origin == .watch && !connected) }
        return Self(recordedAt: sample.timestamp, syncedAt: syncedAt, ageSeconds: age, stale: stale,
                    suitableForCurrentState: !stale && !overnight && !daily,
                    temporalKind: overnight ? "overnight" : daily ? "dailyAggregate" : "instant")
    }
}

// MARK: - Sources/GarminBar/Models/ChartSampling.swift

import Foundation

extension MetricDaySeries {
    /// Keep chronological endpoints and extrema in each screen column. Breaks and
    /// interval totals keep their original semantics. Cursor queries use the source.
    func sampled(width: Double, domain: ClosedRange<Date>) -> MetricDaySeries {
        guard width.isFinite, width > 0, domain.upperBound > domain.lowerBound else { return self }
        let columns = max(1, Int(min(4096, width)))
        guard points.count > columns * 4, !points.contains(where: { $0.end != nil }) else { return self }
        let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
        var output: [MetricSeriesPoint] = [], bucket: [MetricSeriesPoint] = []
        var column: Int?, previous: MetricSeriesPoint?
        func flush() {
            guard let first = bucket.first, let last = bucket.last else { return }
            let minimum = bucket.min { ($0.value ?? 0) < ($1.value ?? 0) }!
            let maximum = bucket.max { ($0.value ?? 0) < ($1.value ?? 0) }!
            var seen = Set<Date>()
            output += [first, minimum, maximum, last].sorted { $0.timestamp < $1.timestamp }.filter { seen.insert($0.timestamp).inserted }
            bucket.removeAll(keepingCapacity: true)
        }
        for point in points {
            // Include edge neighbors so the line still intersects zoom boundaries.
            if point.timestamp < domain.lowerBound { previous = point; continue }
            if let before = previous, before.timestamp < domain.lowerBound { output.append(before); previous = nil }
            if point.timestamp > domain.upperBound { flush(); output.append(point); break }
            let nextColumn = Int(point.timestamp.timeIntervalSince(domain.lowerBound) / duration * Double(columns))
            if point.value == nil {
                flush(); output.append(point); previous = point; column = nil; continue
            }
            if let previous, point.timestamp.timeIntervalSince(previous.timestamp) > gapLimit || point.label != previous.label { flush(); column = nil }
            if let first = bucket.first, point.timestamp.timeIntervalSince(first.timestamp) > gapLimit / 2 { flush() }
            if nextColumn != column { flush(); column = nextColumn }
            bucket.append(point); previous = point
        }
        flush()
        var result = self; result.points = output
        return result
    }
}

/// Bounded, exact-value cache. A corrected middle point invalidates even when the
/// provider leaves refreshedAt and point count unchanged. Safe for Canvas callbacks.
final class ChartSamplingCache {
    private struct Entry {
        var source: MetricDaySeries
        var width: Double
        var domain: ClosedRange<Date>
        var result: MetricDaySeries
    }
    private let lock = NSLock()
    private var entries: [Entry] = []
    func sampled(_ source: MetricDaySeries, width: Double, domain: ClosedRange<Date>) -> MetricDaySeries {
        lock.lock(); defer { lock.unlock() }
        if let index = entries.firstIndex(where: { $0.width == width && $0.domain == domain && $0.source == source }) {
            let entry = entries.remove(at: index); entries.append(entry)
            return entry.result
        }
        let result = source.sampled(width: width, domain: domain)
        entries.append(Entry(source: source, width: width, domain: domain, result: result))
        if entries.count > 8 { entries.removeFirst() }
        return result
    }
}

// MARK: - Sources/GarminBar/Models/DashboardSharing.swift

import Foundation

struct DashboardShareRequest: Identifiable {
    let id = UUID()
    let kinds: [MetricKind]
    var valueOnly = false
}

// Explicit allowlist: no account, device identifiers, credentials, paths or raw
// source strings cross the rendering boundary. Values are frozen on opening.
struct SharedMetric: Identifiable {
    let kind: MetricKind
    let value: String
    let updatedAt: Date?
    let unavailable: Bool
    let series: MetricDaySeries?
    var id: String { kind.rawValue }
}

enum DashboardSharing {
    static let basicMetrics: Set<MetricKind> = [.heartRate, .bodyBattery, .stress, .steps, .solarIntensity, .sunlightMinutes, .hrvNight, .hrvWeekly, .hrvStatus, MetricKind(rawValue: "hrv")!]
    static func selected(_ metrics: [SharedMetric], ids: Set<MetricKind>, valueOnly: Bool) -> [SharedMetric] {
        var seen: Set<MetricKind> = []
        let chosen = metrics.filter { !$0.kind.isDeviceStatus && ids.contains($0.kind) && seen.insert($0.kind).inserted }
        return valueOnly ? Array(chosen.prefix(1)).map {
            SharedMetric(kind: $0.kind, value: $0.value, updatedAt: $0.updatedAt, unavailable: $0.unavailable, series: nil)
        } : chosen
    }
    static func sanitizedSeries(_ series: MetricDaySeries?) -> MetricDaySeries? {
        guard let series else { return nil }
        return MetricDaySeries(kind: series.kind, day: series.day, points: series.points.map {
            MetricSeriesPoint(timestamp: $0.timestamp, value: $0.value, end: $0.end, origin: $0.origin, charging: $0.charging)
        }, source: "", refreshedAt: series.refreshedAt)
    }
}
