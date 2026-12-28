// MARK: - Sources/GarminBar/Cloud/GarminDailySummaryHistory.swift

import Foundation

struct DailyMetricPoint: Identifiable, Equatable {
    let day: Date
    let value: Double
    var id: Date { day }
}

struct DailySummaryDay: Codable, Equatable, Identifiable {
    let date: String
    let day: Date
    var values: [String: Double]
    var id: String { date }
}

struct DailySummaryReport: Codable, Equatable {
    var days: [String: DailySummaryDay] = [:]
    var refreshedAt: Date = Date()

    mutating func merge(day: Date, samples: [MetricSample]) {
        let start = Calendar.current.startOfDay(for: day)
        let key = GarminHealthMetrics.calendarDate(start)
        var entry = days[key] ?? DailySummaryDay(date: key, day: start, values: [:])
        for sample in samples where !sample.kind.isDeviceStatus && !sample.kind.isOvernightHRV && sample.value.isFinite {
            entry.values[sample.kind.rawValue] = sample.value
        }
        if !entry.values.isEmpty {
            days[key] = entry
        }
        if days.count > 90 {
            let overflow = days.keys.sorted().prefix(days.count - 90)
            for old in overflow { days.removeValue(forKey: old) }
        }
        refreshedAt = Date()
    }

    func points(for kind: MetricKind, range: Int, endingAt endDate: Date = Date()) -> [DailyMetricPoint] {
        let end = Calendar.current.startOfDay(for: endDate)
        guard let cutoff = Calendar.current.date(byAdding: .day, value: -(max(1, range) - 1), to: end) else { return [] }
        return days.values
            .filter { $0.day >= cutoff && $0.day <= end }
            .sorted { $0.day < $1.day }
            .compactMap { entry in
                guard let v = entry.values[kind.rawValue], v.isFinite else { return nil }
                return DailyMetricPoint(day: entry.day, value: v)
            }
    }

    func cachedPastDates(before today: Date = Date()) -> Set<String> {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: today)) ?? today
        return Set(days.values.filter { $0.day < yesterday && !$0.values.isEmpty }.map(\.date))
    }
}

final class DailySummaryStore {
    private let file: URL
    init(file: URL) { self.file = file }
    func load() -> DailySummaryReport? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(DailySummaryReport.self, from: data)
    }
    func save(_ report: DailySummaryReport) {
        if let data = try? JSONEncoder().encode(report) {
            try? GarminPrivateFile.write(data, to: file)
        }
    }
}

// MARK: - Sources/GarminBar/Cloud/GarminDailySeries.swift

import Foundation
import CoreFoundation

enum GarminSeriesEndpoint: String, CaseIterable {
    case heartRate, stress, bodyBattery, steps, respiration, spo2, floors
    var kinds: [MetricKind] {
        switch self {
        case .stress: return [.stress, .bodyBattery]
        case .floors: return [MetricKind(rawValue: "floors")!, MetricKind(rawValue: "daily.floorsDescended")!]
        case .steps: return [.steps, MetricKind(rawValue: "pushes")!]
        default: return [MetricKind(rawValue: rawValue)!]
        }
    }
    func url(day: Date, profile: String, region: GarminRegion = .china) -> URL {
        let date = GarminHealthMetrics.calendarDate(day)
        var parts = URLComponents(string: region.apiBase)!
        switch self {
        case .heartRate:
            parts.path = "/wellness-service/wellness/dailyHeartRate/\(profile)"
            parts.queryItems = [URLQueryItem(name: "date", value: date)]
        case .stress: parts.path = "/wellness-service/wellness/dailyStress/\(date)"
        case .bodyBattery:
            parts.path = "/wellness-service/wellness/bodyBattery/reports/daily"
            parts.queryItems = [URLQueryItem(name: "startDate", value: date), URLQueryItem(name: "endDate", value: date)]
        case .steps:
            parts.path = "/wellness-service/wellness/dailySummaryChart/\(profile)"
            parts.queryItems = [URLQueryItem(name: "date", value: date)]
        case .respiration: parts.path = "/wellness-service/wellness/daily/respiration/\(date)"
        case .spo2: parts.path = "/wellness-service/wellness/daily/spo2/\(date)"
        case .floors: parts.path = "/wellness-service/wellness/floorsChartData/daily/\(date)"
        }
        return parts.url!
    }
}

enum GarminDailySeries {
    // Endpoint and descriptor shapes were verified against the signed-in China
    // account. Descriptor indices, GMT timestamps and missing values are retained.
    static func parse(_ data: Data, endpoint: GarminSeriesEndpoint, day: Date, now: Date = Date()) throws -> [MetricKind: MetricDaySeries] {
        let root = try JSONSerialization.jsonObject(with: data)
        let date = GarminHealthMetrics.calendarDate(day)
        var object = root as? [String: Any] ?? [:]
        if endpoint == .bodyBattery {
            object = (root as? [[String: Any]])?.first { $0["date"] as? String == date } ?? [:]
        }
        if let returned = object["calendarDate"] as? String, returned != date { return [:] }
        var result: [MetricKind: MetricDaySeries] = [:]
        func add(_ kind: MetricKind, _ points: [MetricSeriesPoint], _ source: String = "佳明中国 · 全天已同步记录") {
            let series = MetricDaySeries(kind: kind, day: Calendar.current.startOfDay(for: day), points: normalized(points, day: day, now: now), source: source, refreshedAt: now)
            result[kind] = result[kind].map { $0.merging(series) } ?? series
        }
        func values(_ key: String, descriptors: String, value: String, bounds: ClosedRange<Double>) -> [MetricSeriesPoint] {
            rows(object[key] as? [[Any]] ?? [], descriptors: object[descriptors] as? [[String: Any]] ?? [], valueKey: value, bounds: bounds)
        }
        switch endpoint {
        case .heartRate:
            add(.heartRate, values("heartRateValues", descriptors: "heartRateValueDescriptors", value: "heartrate", bounds: 1...399))
        case .stress:
            add(.stress, values("stressValuesArray", descriptors: "stressValueDescriptorsDTOList", value: "stressLevel", bounds: 0...100))
            add(.bodyBattery, values("bodyBatteryValuesArray", descriptors: "bodyBatteryValueDescriptorsDTOList", value: "bodyBatteryLevel", bounds: 0...100))
        case .bodyBattery:
            add(.bodyBattery, values("bodyBatteryValuesArray", descriptors: "bodyBatteryValueDescriptorDTOList", value: "bodyBatteryLevel", bounds: 0...100))
        case .respiration:
            add(MetricKind(rawValue: "respiration")!, values("respirationValuesArray", descriptors: "respirationValueDescriptorsDTOList", value: "respiration", bounds: 0.1...100))
        case .spo2:
            let descriptors = object["spO2ValueDescriptorsDTOList"] as? [[String: Any]] ?? []
            var readings = rows(object["spO2SingleValues"] as? [[Any]] ?? [], descriptors: descriptors, valueKey: "spo2Reading", bounds: 1...100).map { point -> MetricSeriesPoint in var p = point; p.label = "单次测量"; return p }
            for continuous in object["continuousReadingDTOList"] as? [[String: Any]] ?? [] {
                readings += rows(continuous["spO2ContinuousValues"] as? [[Any]] ?? [], descriptors: [], valueKey: "spo2Reading", bounds: 1...100).map { point -> MetricSeriesPoint in var p = point; p.label = "连续测量"; return p }
            }
            // Hourly averages are distinct observations, never replacements for
            // a continuous reading in the same hour.
            let hours = Set(readings.filter { $0.value != nil }.map { Int($0.timestamp.timeIntervalSince1970 / 3600) })
            readings += rows(object["spO2HourlyAverages"] as? [[Any]] ?? [], descriptors: [], valueKey: "spo2Reading", bounds: 1...100).filter { !hours.contains(Int($0.timestamp.timeIntervalSince1970 / 3600)) }.map { point -> MetricSeriesPoint in var p = point; p.label = "小时均值"; return p }
            add(MetricKind(rawValue: "spo2")!, readings, "佳明中国 · 连续/单次测量与小时均值")
        case .steps:
            let rows = root as? [[String: Any]] ?? []
            for (key, kind) in [("steps", MetricKind.steps), ("pushes", MetricKind(rawValue: "pushes")!)] {
                let readings = rows.compactMap { row -> MetricSeriesPoint? in
                    guard let start = timestamp(row["startGMT"]), let end = timestamp(row["endGMT"]), end > start else { return nil }
                    return MetricSeriesPoint(timestamp: start, value: number(row[key], bounds: 0...1_000_000), end: min(end, now))
                }
                add(kind, readings, "佳明中国 · 分时新增数量")
            }
        case .floors:
            let descriptors = object["floorsValueDescriptorDTOList"] as? [[String: Any]] ?? []
            let rows = object["floorValuesArray"] as? [[Any]] ?? []
            for (key, kind) in [("floorsAscended", MetricKind(rawValue: "floors")!), ("floorsDescended", MetricKind(rawValue: "daily.floorsDescended")!)] {
                let readings = rows.compactMap { row -> MetricSeriesPoint? in
                    let startIndex = index("startTimeGMT", in: descriptors, fallback: 0)
                    let endIndex = index("endTimeGMT", in: descriptors, fallback: 1)
                    let valueIndex = index(key, in: descriptors, fallback: key == "floorsAscended" ? 2 : 3)
                    guard row.indices.contains(startIndex), row.indices.contains(endIndex), row.indices.contains(valueIndex),
                          let start = timestamp(row[startIndex]), let end = timestamp(row[endIndex]), end > start else { return nil }
                    return MetricSeriesPoint(timestamp: start, value: number(row[valueIndex], bounds: 0...10000), end: min(end, now))
                }
                add(kind, readings, "佳明中国 · 分时新增楼层")
            }
        }
        return result
    }

    static func rows(_ rows: [[Any]], descriptors: [[String: Any]], valueKey: String, bounds: ClosedRange<Double>) -> [MetricSeriesPoint] {
        let timeIndex = index("timestamp", in: descriptors, fallback: 0)
        let valueIndex = index(valueKey, in: descriptors, fallback: 1)
        return rows.compactMap { row in
            guard row.indices.contains(timeIndex), row.indices.contains(valueIndex), let date = timestamp(row[timeIndex]) else { return nil }
            let value = number(row[valueIndex], bounds: bounds)
            return MetricSeriesPoint(timestamp: date, value: value, unavailable: value == nil ? "不可测 / 缺测" : nil)
        }
    }
    private static func index(_ key: String, in descriptors: [[String: Any]], fallback: Int) -> Int {
        for descriptor in descriptors {
            if descriptor.values.contains(where: { ($0 as? String)?.lowercased() == key.lowercased() }) {
                for (name, value) in descriptor where name.lowercased().hasSuffix("index") {
                    if let index = value as? Int, (0..<32).contains(index) { return index }
                }
            }
        }
        return descriptors.isEmpty ? fallback : -1
    }
    private static func timestamp(_ value: Any?) -> Date? {
        if let text = value as? String { return GarminHealthMetrics.gmtDate(text) }
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite else { return nil }
        let seconds = n.doubleValue > 100_000_000_000 ? n.doubleValue / 1000 : n.doubleValue
        return Date(timeIntervalSince1970: seconds)
    }
    private static func number(_ value: Any?, bounds: ClosedRange<Double>) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, bounds.contains(n.doubleValue) else { return nil }
        return n.doubleValue
    }
    private static func normalized(_ points: [MetricSeriesPoint], day: Date, now: Date) -> [MetricSeriesPoint] {
        let filtered = points.filter { Calendar.current.isDate($0.timestamp, inSameDayAs: day) && $0.timestamp <= now && ($0.end == nil || $0.end! > $0.timestamp) }
        return Dictionary(filtered.map { ($0.timestamp, $0) }, uniquingKeysWith: { old, new in new.value == nil && old.value != nil ? old : new }).values.sorted { $0.timestamp < $1.timestamp }
    }
}

/// Structured, bounded concurrency with stable output order. Cancellation stops
/// refilling the pool; all children finish or cancel before the caller returns.
enum GarminRequestPool {
    @MainActor static func map<Input, Output>(_ inputs: [Input], limit: Int,
        operation: @escaping @MainActor (Input) async -> Output) async -> [Output] {
        guard !inputs.isEmpty, !Task.isCancelled else { return [] }
        return await withTaskGroup(of: (Int, Output).self) { group in
            var next = 0, results: [(Int, Output)] = []
            func enqueue() {
                guard next < inputs.count, !Task.isCancelled else { return }
                let index = next, input = inputs[index]
                next += 1
                group.addTask { @MainActor in (index, await operation(input)) }
            }
            for _ in 0..<min(max(1, limit), inputs.count) { enqueue() }
            for await result in group {
                if Task.isCancelled { group.cancelAll(); break }
                results.append(result); enqueue()
            }
            return results.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }
}

// MARK: - Sources/GarminBar/Cloud/GarminHealthMetrics.swift

import Foundation
import CoreFoundation

struct GarminHealthRefresh {
    var samples: [MetricSample] = []
    var notes: [MetricKind: String] = [:]
    var detail = ""
    var hrv: GarminHRVReport? = nil
    var solarSeries: MetricDaySeries? = nil
}

enum GarminHealthMetrics {
    static func calendarDate(_ date: Date) -> String {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"; return formatter.string(from: date)
    }

    static func daily(_ data: Data, now: Date = Date()) throws -> [MetricSample] {
        try daily(data, targetDay: now, now: now)
    }

    static func daily(_ data: Data, targetDay: Date, now: Date = Date()) throws -> [MetricSample] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw GarminCloudError.invalidResponse("今日汇总格式不正确") }
        guard object["calendarDate"] as? String == calendarDate(targetDay) else { return [] }
        let stamp = Calendar.current.isDate(targetDay, inSameDayAs: now) ? now : Calendar.current.startOfDay(for: targetDay)
        var samples: [MetricSample] = []
        for kind in MetricKind.allCases {
            guard let key = kind.definition.dailyKey, let number = object[key] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() else { continue }
            let value = number.doubleValue
            guard value.isFinite, value >= 0 || key == "netRemainingKilocalories" else { continue }
            if key.localizedCaseInsensitiveContains("HeartRate"), value <= 0 || value >= 400 { continue }
            if key.localizedCaseInsensitiveContains("Spo2"), value <= 0 || value > 100 { continue }
            if key.hasPrefix("bodyBattery"), value > 100 { continue }
            samples.append(MetricSample(kind: kind, value: value * kind.definition.scale, source: "佳明中国 · 今日已同步", timestamp: stamp, origin: .cloud, timestampIsMeasurement: false))
        }
        if let moderate = object["moderateIntensityMinutes"] as? NSNumber, let vigorous = object["vigorousIntensityMinutes"] as? NSNumber,
           moderate.doubleValue >= 0, vigorous.doubleValue >= 0, let kind = MetricKind(rawValue: "intensityMinutes") {
            samples.append(MetricSample(kind: kind, value: moderate.doubleValue + 2 * vigorous.doubleValue, source: "佳明中国 · 今日已同步", timestamp: stamp, origin: .cloud, timestampIsMeasurement: false))
        }
        return samples
    }

    // APK in1/a and jn1/{c,d,e,f}: one-minute solarInputReadings, percentage 0...100.
    // A light threshold is an explicit estimate; it does not identify outdoor exposure.
    static func solar(_ data: Data, threshold: Double = 20, now: Date = Date()) throws -> [MetricSample] {
        let series = try solarTimeline(data, day: now, now: now)
        return solarSamples(series, threshold: threshold)
    }

    static func solarSamples(_ series: MetricDaySeries, threshold: Double = 20) -> [MetricSample] {
        guard let latest = series.latest, let value = latest.value else { return [] }
        let cutoff = min(100, max(0, threshold))
        let sunlight = series.values.filter { ($0.value ?? 0) >= cutoff && ($0.value ?? 0) > 0 }.count
        let charging = series.values.filter { $0.charging == true && ($0.value ?? 0) > 0 }.count
        return [
            MetricSample(kind: .solarIntensity, value: value, source: "佳明中国 · 最近光照记录", timestamp: latest.timestamp, origin: .cloud),
            MetricSample(kind: .sunlightMinutes, value: sunlight, source: "佳明中国 · 今日强度 ≥ \(Int(cutoff))% 的分钟记录（估算）", timestamp: latest.timestamp, origin: .estimated),
            MetricSample(kind: .solarChargingMinutes, value: charging, source: "佳明中国 · 今日有太阳能输入且充电的分钟记录（估算）", timestamp: latest.timestamp, origin: .estimated)
        ]
    }

    static func solarTimeline(_ data: Data, day target: Date, now: Date = Date()) throws -> MetricDaySeries {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw GarminCloudError.invalidResponse("太阳能记录格式不正确") }
        let solar = object["deviceSolarInput"] as? [String: Any]
        let days = solar?["solarDailyDataDTOs"] as? [[String: Any]] ?? []
        var minutes: [Int: MetricSeriesPoint] = [:]
        for day in days where day["localConnectDate"] as? String == calendarDate(target) {
            for point in day["solarInputReadings"] as? [[String: Any]] ?? [] {
                guard point["interpolated"] as? Bool != true,
                      let number = point["solarUtilization"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      let text = point["readingTimestampGmt"] as? String, let date = gmtDate(text),
                      date <= now, Calendar.current.isDate(date, inSameDayAs: target) else { continue }
                let value = number.doubleValue
                guard value.isFinite, (0...100).contains(value) else { continue }
                let minute = Int(date.timeIntervalSince1970 / 60)
                let candidate = MetricSeriesPoint(timestamp: date, value: value, charging: point["charging"] as? Bool)
                if minutes[minute]?.timestamp ?? .distantPast <= date { minutes[minute] = candidate }
            }
        }
        return MetricDaySeries(kind: .solarIntensity, day: Calendar.current.startOfDay(for: target), points: minutes.values.sorted { $0.timestamp < $1.timestamp }, source: "佳明中国 · 分钟光照记录", refreshedAt: now)
    }

    static func gmtDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let text = value.hasSuffix("Z") || value.range(of: #"[+-]\d\d:\d\d$"#, options: .regularExpression) != nil ? value : value + "Z"
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime]; return formatter.date(from: text)
    }
}

// MARK: - Sources/GarminBar/Cloud/GarminHRV.swift

import Foundation
import CoreFoundation
import CryptoKit

extension MetricKind {
    static let hrvNight = Self(rawValue: "hrv.lastNight")!
    static let hrvWeekly = Self(rawValue: "hrv.weeklyAverage")!
    static let hrvStatus = Self(rawValue: "hrv.status")!
    static let hrvHigh = Self(rawValue: "hrv.lastNightHigh")!
    var isOvernightHRV: Bool { rawValue.hasPrefix("hrv.") }
}

enum GarminHRVStatus: Int, Codable, CaseIterable {
    case none, balanced, invalid, low, poor, unbalanced, unbalancedLow, unbalancedUpper
    init?(wire: String) {
        switch wire {
        case "NONE", "NO_STATUS": self = .none
        case "BALANCED": self = .balanced
        case "INVALID": self = .invalid
        case "LOW": self = .low
        case "POOR": self = .poor
        case "UNBALANCED": self = .unbalanced
        case "UNBALANCED_LOW": self = .unbalancedLow
        case "UNBALANCED_UPPER": self = .unbalancedUpper
        default: return nil
        }
    }
    var title: String {
        switch self {
        case .none: return L10n.text("暂无状态")
        case .balanced: return L10n.text("平衡")
        case .invalid: return L10n.text("数据不足")
        case .low: return L10n.text("偏低")
        case .poor: return L10n.text("较差")
        case .unbalanced: return L10n.text("不平衡")
        case .unbalancedLow: return L10n.text("不平衡（偏低）")
        case .unbalancedUpper: return L10n.text("不平衡（偏高）")
        }
    }
}

struct GarminHRVSummary: Codable, Equatable, Identifiable {
    let day: Date
    var night: Double?
    var weekly: Double?
    var high: Double?
    var baselineLow: Double?
    var baselineHigh: Double?
    var status: GarminHRVStatus?
    var id: Date { day }
    func value(for kind: MetricKind) -> Double? {
        switch kind { case .hrvNight: return night; case .hrvWeekly: return weekly; case .hrvHigh: return high; case .hrvStatus: return status.map { Double($0.rawValue) }; default: return nil }
    }
    var hasMeasurements: Bool { night != nil || weekly != nil || high != nil }
}

struct GarminHRVReport: Codable, Equatable {
    var summaries: [GarminHRVSummary]
    var nights: [String: [MetricSeriesPoint]]
    var refreshedAt: Date
    var nightWarning: String? = nil
    var latest: GarminHRVSummary? { summaries.last(where: \.hasMeasurements) }
    var samples: [MetricSample] {
        guard let latest else { return [] }
        return [.hrvNight, .hrvWeekly, .hrvHigh, .hrvStatus].compactMap { kind in
            latest.value(for: kind).map { MetricSample(kind: kind, value: $0, source: "佳明云 · 夜间 HRV", timestamp: latest.day, origin: .cloud) }
        }
    }
    func trend(_ kind: MetricKind) -> MetricDaySeries? {
        guard kind != .hrvStatus, let first = summaries.first else { return nil }
        return MetricDaySeries(kind: kind, day: first.day, points: summaries.map { MetricSeriesPoint(timestamp: $0.day, value: $0.value(for: kind)) }, source: "佳明云 · 夜间 HRV", refreshedAt: refreshedAt)
    }
}

enum GarminHRV {
    static func date(_ text: String) -> Date? {
        let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.dateFormat = "yyyy-MM-dd"; formatter.isLenient = false
        guard let date = formatter.date(from: text), formatter.string(from: date) == text else { return nil }; return date
    }
    static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite, number.doubleValue > 0 else { return nil }
        return number.doubleValue
    }
    static func summary(_ object: [String: Any], now: Date = Date()) -> GarminHRVSummary? {
        guard let text = object["calendarDate"] as? String, let day = date(text), day <= now else { return nil }
        let baseline = object["baseline"] as? [String: Any] ?? [:]
        let low = number(baseline["balancedLow"]), high = number(baseline["balancedUpper"])
        let validBaseline = low != nil && high != nil && low! <= high!
        return GarminHRVSummary(day: day, night: number(object["lastNightAvg"]), weekly: number(object["weeklyAvg"]), high: number(object["lastNight5MinHigh"]), baselineLow: validBaseline ? low : nil, baselineHigh: validBaseline ? high : nil, status: (object["status"] as? String).flatMap(GarminHRVStatus.init(wire:)))
    }
    static func history(_ data: Data, now: Date = Date()) throws -> [GarminHRVSummary] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let rows = object["hrvSummaries"] as? [[String: Any]] else { throw GarminCloudError.invalidResponse("HRV 历史格式不正确") }
        var days: [Date: GarminHRVSummary] = [:]
        for row in rows { if let item = summary(row, now: now) { days[item.day] = item } }
        return days.values.sorted { $0.day < $1.day }
    }
    static func night(_ data: Data, expectedDay: Date, now: Date = Date()) throws -> (GarminHRVSummary?, [MetricSeriesPoint]) {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let raw = object["hrvSummary"] as? [String: Any], let item = summary(raw, now: now), Calendar.current.isDate(item.day, inSameDayAs: expectedDay) else { throw GarminCloudError.invalidResponse("HRV 夜间日期不匹配") }
        let lower = Calendar.current.date(byAdding: .day, value: -1, to: item.day)!
        let upper = Calendar.current.date(byAdding: .day, value: 1, to: item.day)!
        var points: [Date: MetricSeriesPoint] = [:]
        for reading in object["hrvReadings"] as? [[String: Any]] ?? [] {
            guard let stamp = reading["readingTimeGMT"] as? String, let time = GarminHealthMetrics.gmtDate(stamp), time >= lower, time < upper, time <= now else { continue }
            points[time] = MetricSeriesPoint(timestamp: time, value: number(reading["hrvValue"]), origin: .cloud)
        }
        return (item, points.values.sorted { $0.timestamp < $1.timestamp })
    }
}

final class GarminHRVStore {
    private let file: URL
    init(file: URL) { self.file = file }
    init(owner: String, root: URL = AppPaths.directory("HRV")) {
        let hash = SHA256.hash(data: Data(owner.utf8)).map { String(format: "%02x", $0) }.joined()
        file = root.appendingPathComponent(hash + ".json")
    }
    func load() -> GarminHRVReport? { guard let data = try? Data(contentsOf: file) else { return nil }; return try? JSONDecoder().decode(GarminHRVReport.self, from: data) }
    func save(_ report: GarminHRVReport) { if let data = try? JSONEncoder().encode(report) { try? GarminPrivateFile.write(data, to: file) } }
}
