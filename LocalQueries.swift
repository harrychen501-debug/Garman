// MARK: - Sources/GarminBar/Developer/DeveloperQueryModel.swift

import Foundation

@MainActor extension AppModel {
    func developerSnapshot() -> DeveloperQuerySnapshot {
        reconcileHealthScope()
        activities.reconcile()
        let formatter = ISO8601DateFormatter()
        var status: [String: Any] = ["schemaVersion": 1, "watchConnected": bluetooth.isConnected,
            "fileChannelReady": bluetooth.canSyncFiles, "cloudConnected": cloud.isAuthenticated,
            "pendingFiles": uploads.pendingCount, "readOnly": true, "demo": preview,
            "storageIssues": storageIssues.sorted(), "connectionStage": bluetooth.connectionStage(now: now).rawValue,
            "lastReceivedAt": lastReceivedAt.map { formatter.string(from: $0) } as Any? ?? NSNull(),
            "lastSavedAt": lastLocalSavedAt.map { formatter.string(from: $0) } as Any? ?? NSNull(), "watchBattery": NSNull()]
        if let battery = metrics[.watchBattery], battery.value.isFinite, (0...100).contains(battery.value) {
            status["watchBattery"] = ["percent": battery.value, "recordedAt": formatter.string(from: battery.timestamp),
                "stale": isStale(.watchBattery), "charging": bluetooth.batteryCharging as Any? ?? NSNull()]
        }
        return DeveloperQuerySnapshot(metrics: metrics, freshness: metrics.mapValues { freshness($0) },
            hrvReport: hrvReport, history: seriesDays, reader: historyReader, activityIndex: activities.index,
            activityStore: activities.store, statusValue: status, observedAt: Date(),
            metadata: Dictionary(uniqueKeysWithValues: MetricKind.allCases.map { ($0, (title: $0.title, unit: $0.unit)) }),
            loadedDays: loadedHistoryDays, historyIssues: historyReadIssues)
    }
    // Used only for lightweight in-memory webhook snapshots. HTTP queries run on a utility task.
    func developerQuery(_ route: String, arguments: [String: Any]) throws -> Any {
        try developerSnapshot().query(route, arguments: arguments)
    }
}

// MARK: - Sources/GarminBar/Developer/HealthSummary.swift

import Foundation

extension DeveloperQuerySnapshot {
    func healthSummary(_ arguments: [String: Any]) throws -> [String: Any] {
        guard Set(arguments.keys).isSubset(of: ["startDate", "endDate", "metrics"]),
              let startText = arguments["startDate"] as? String, let endText = arguments["endDate"] as? String,
              let start = GarminHRV.date(startText), let end = GarminHRV.date(endText),
              start <= end, end <= observedAt,
              let span = Calendar.current.dateComponents([.day], from: start, to: end).day, span < 31 else {
            throw DeveloperError.invalid("Use startDate/endDate (YYYY-MM-DD), ordered, non-future, at most 31 days")
        }
        let defaults: [MetricKind] = [.heartRate, .stress, .bodyBattery, .steps]
        let kinds: [MetricKind]
        if let raw = arguments["metrics"] {
            let names = (raw as? [String]) ?? (raw as? String)?.components(separatedBy: ",")
            guard let names, !names.isEmpty, names.count <= 12 else { throw DeveloperError.invalid("Select 1–12 timeline metrics") }
            kinds = try names.map {
                guard let kind = MetricKind(rawValue: $0), kind.timelineKind == kind, !kind.isOvernightHRV else {
                    throw DeveloperError.invalid("Use canonical timeline metric IDs")
                }
                return kind
            }
            guard Set(kinds).count == kinds.count else { throw DeveloperError.invalid("Duplicate metric") }
        } else { kinds = defaults }
        let formatter = ISO8601DateFormatter()
        var days: [[String: Any]] = []
        for offset in 0...span {
            let day = Calendar.current.date(byAdding: .day, value: offset, to: start)!, key = GarminHealthMetrics.calendarDate(day)
            let loaded = cachedHistory(day: day)
            let collection = loaded.series
            let summaries: [[String: Any]] = kinds.map { kind in
                let series = collection[kind], points = series?.values ?? []
                let covered = Set(points.map { Int($0.timestamp.timeIntervalSince1970 / 60) }).count
                var row: [String: Any] = ["metric": kind.rawValue, "unit": metadata[kind]?.unit ?? "", "available": !points.isEmpty,
                    "sampleCount": points.count, "observedMinuteCount": covered,
                    "firstRecordedAt": points.first.map { formatter.string(from: $0.timestamp) } as Any? ?? NSNull(),
                    "lastRecordedAt": points.last.map { formatter.string(from: $0.timestamp) } as Any? ?? NSNull(),
                    "sources": Array(Set(points.map { $0.origin.rawValue })).sorted()]
                // Empty data must never become zero. A sample mean is not a time-weighted daily mean.
                row["minimum"] = series?.minimum as Any? ?? NSNull()
                row["maximum"] = series?.maximum as Any? ?? NSNull()
                row["sampleMean"] = series?.mean as Any? ?? NSNull()
                if kind.seriesStyle == .bars && kind != .stress { row["recordedIntervalTotal"] = series?.total as Any? ?? NSNull() }
                return row
            }
            let workouts = activityIndex.activities.filter { $0.startTimeLocal?.hasPrefix(key) == true }
            let nightly = hrvReport?.summaries.first { Calendar.current.isDate($0.day, inSameDayAs: day) }
            days.append(["date": key, "metrics": summaries, "missingMetrics": kinds.filter { collection[$0]?.values.isEmpty != false }.map(\.rawValue),
                "issues": loaded.issues, "cachedWorkoutCount": workouts.count,
                "workoutDurationSeconds": workouts.compactMap { $0.statistics["duration"] }.reduce(0, +),
                "nightlyHRV": nightly?.night as Any? ?? NSNull(), "weeklyHRV": nightly?.weekly as Any? ?? NSNull()])
        }
        return ["schemaVersion": 1, "startDate": startText, "endDate": endText, "timezone": TimeZone.current.identifier,
            "generatedAt": formatter.string(from: observedAt), "source": "localCache", "days": days,
            "activityHistoryComplete": activityIndex.reachedEnd,
            "coverageNote": "Observed minutes count samples, not continuous monitoring. Missing intervals remain unknown. Workout history may be partial. No network refresh was triggered."]
    }
}

// MARK: - Sources/GarminBar/Developer/ActivityQueries.swift

import Foundation
import CoreFoundation

enum ActivityQueries {
    static func query(_ route: String, arguments: [String: Any], index: GarminActivityIndex,
                      detail: (String) -> GarminActivityDetail?, formats: (String) -> [String], hasDetail: ((String) -> Bool)? = nil) throws -> [String: Any] {
        let allowed: Set<String> = route == "activities" ? ["offset", "limit", "startDate", "endDate", "type"] : route == "activity" ? ["id", "lapOffset", "lapLimit"] : ["id", "metric", "offset", "limit"]
        guard Set(arguments.keys).isSubset(of: allowed) else { throw DeveloperError.invalid("Unknown query parameter") }
        func integer(_ key: String, fallback: Int, maximum: Int) throws -> Int {
            guard let raw = arguments[key] else { return fallback }
            guard let number = GarminActivities.number(raw), number.rounded() == number,
                  (Double(key == "limit" || key == "lapLimit" ? 1 : 0)...Double(maximum)).contains(number) else { throw DeveloperError.invalid("Invalid " + key) }
            return Int(number)
        }
        func day(_ key: String) throws -> String? {
            guard let raw = arguments[key] else { return nil }
            guard let value = raw as? String, GarminHRV.date(value) != nil else { throw DeveloperError.invalid("Use YYYY-MM-DD for " + key) }
            return value
        }
        let stamp = ISO8601DateFormatter()
        func row(_ activity: GarminActivity) -> [String: Any] {
            ["id": activity.id, "name": activity.name, "type": activity.type,
             "startTimeGMT": activity.startTimeGMT as Any? ?? NSNull(), "startTimeLocal": activity.startTimeLocal as Any? ?? NSNull(),
             "statistics": activity.statistics, "fetchedAt": stamp.string(from: activity.fetchedAt)]
        }
        if route == "activities" {
            let start = try day("startDate"), end = try day("endDate")
            if let start, let end, start > end { throw DeveloperError.invalid("startDate must not follow endDate") }
            var type: String?
            if let raw = arguments["type"] {
                guard let value = raw as? String, !value.isEmpty, value.count <= 80 else { throw DeveloperError.invalid("Invalid activity type") }
                type = value
            }
            let offset = try integer("offset", fallback: 0, maximum: 1_000_000), limit = try integer("limit", fallback: 20, maximum: 100)
            let selected = index.activities.filter { activity in
                let date = activity.startTimeLocal.map { String($0.prefix(10)) }
                return (type == nil || activity.type == type) && (start == nil || (date != nil && date! >= start!)) && (end == nil || (date != nil && date! <= end!))
            }
            let page = selected.dropFirst(offset).prefix(limit).map { item -> [String: Any] in
                var result = row(item)
                result["detailCached"] = hasDetail?(item.id) ?? (detail(item.id) != nil)
                result["downloadedFormats"] = formats(item.id)
                return result
            }
            return ["schemaVersion": 1, "source": "localCache", "activities": page, "totalCachedMatches": selected.count,
                    "nextOffset": offset + page.count < selected.count ? offset + page.count as Any : NSNull(),
                    "historyEndReached": index.reachedEnd, "refreshedAt": index.refreshedAt.map { stamp.string(from: $0) } as Any? ?? NSNull()]
        }
        guard let id = arguments["id"] as? String, GarminActivities.validID(id) else { throw DeveloperError.invalid("id must be a positive decimal string") }
        guard let summary = index.activities.first(where: { $0.id == id }) else {
            return ["schemaVersion": 1, "id": id, "cached": false]
        }
        let cached = detail(id)
        if route == "activity" {
            let lapOffset = try integer("lapOffset", fallback: 0, maximum: 5000)
            let lapLimit = try integer("lapLimit", fallback: 100, maximum: 100)
            let laps = cached?.laps ?? []
            let lapPage: [[String: Any]] = laps.dropFirst(lapOffset).prefix(lapLimit).map { ["index": $0.index, "statistics": $0.statistics] }
            let zones: [[String: Any]] = (cached?.heartRateZones ?? []).map {
                ["zone": $0.number, "seconds": $0.seconds, "lowerBPM": $0.lowerBPM as Any? ?? NSNull()]
            }
            return ["schemaVersion": 1, "cached": true, "activity": row(cached?.summary ?? summary), "detailCached": cached != nil,
                    "detailFetchedAt": cached.map { stamp.string(from: $0.fetchedAt) } as Any? ?? NSNull(),
                    "chartAvailable": cached?.chartAvailable ?? false, "chartPointLimit": cached?.chartPointLimit as Any? ?? NSNull(),
                    "seriesMetrics": cached?.series.map(\.key) ?? [], "downloadedFormats": formats(id), "completeRecording": false,
                    "heartRateZones": zones, "heartRateZonesCached": cached?.heartRateZones != nil,
                    "laps": lapPage, "lapsCached": cached?.laps != nil, "lapCount": laps.count,
                    "nextLapOffset": lapOffset + lapPage.count < laps.count ? lapOffset + lapPage.count as Any : NSNull(),
                    "unavailableSections": cached?.unavailableSections ?? []]
        }
        guard route == "activity_series", let metric = arguments["metric"] as? String, GarminActivities.seriesKeys.contains(metric) else { throw DeveloperError.invalid("Invalid chart metric") }
        let offset = try integer("offset", fallback: 0, maximum: 100_000), limit = try integer("limit", fallback: 250, maximum: 500)
        let series = cached?.series.first { $0.key == metric }, values = series?.values ?? []
        let page: [Any] = values.dropFirst(offset).prefix(limit).map { $0 as Any? ?? NSNull() }
        return ["schemaVersion": 1, "id": id, "metric": metric, "cached": series != nil, "values": page,
                "offset": offset, "total": values.count, "nextOffset": offset + page.count < values.count ? offset + page.count as Any : NSNull(),
                "unit": series?.unit as Any? ?? NSNull(), "factor": series?.factor as Any? ?? NSNull(),
                "valueEncoding": "Garmin chart values with original descriptor; no unit conversion applied",
                "completeRecording": false, "fetchedAt": cached.map { stamp.string(from: $0.fetchedAt) } as Any? ?? NSNull()]
    }
}

// MARK: - Sources/GarminBar/Developer/DeveloperQueries.swift

import Foundation
import CoreFoundation

struct DeveloperQuerySnapshot {
    var metrics: [MetricKind: MetricSample]
    var freshness: [MetricKind: MetricFreshness]
    var hrvReport: GarminHRVReport?
    var history: [String: [MetricKind: MetricDaySeries]]
    var reader: HealthHistoryReader
    var activityIndex: GarminActivityIndex
    var activityStore: GarminActivityStore?
    var statusValue: [String: Any]
    var observedAt: Date
    var metadata: [MetricKind: (title: String, unit: String)]
    var loadedDays: Set<String> = []
    var historyIssues: [String: [String]] = [:]

    func cachedHistory(day: Date) -> HealthHistoryResult {
        let key = GarminHealthMetrics.calendarDate(day)
        if loadedDays.contains(key) { return HealthHistoryResult(series: history[key] ?? [:], issues: historyIssues[key] ?? []) }
        var result = reader.read(day: day, now: observedAt)
        for (kind, series) in history[key] ?? [:] { result.series[kind] = result.series[kind].map { $0.merging(series) } ?? series }
        return result
    }

    func query(_ route: String, arguments: [String:Any]) throws -> Any {
        if route == "summary" { return try healthSummary(arguments) }
        if ["activities", "activity", "activity_series"].contains(route) {
            return try ActivityQueries.query(route, arguments: arguments, index: activityIndex,
                detail: { activityStore?.detail($0) }, formats: { activityStore?.formats($0) ?? [] },
                hasDetail: { activityStore?.hasDetail($0) ?? false })
        }
        let allowed: Set<String> = route == "series" ? ["metric","date","offset","limit"] : route == "hrv" ? ["date"] : []
        guard Set(arguments.keys).isSubset(of:allowed) else { throw DeveloperError.invalid("Unknown query parameter") }
        let formatter = ISO8601DateFormatter()
        func stamp(_ date: Date) -> String { formatter.string(from:date) }
        func dateArgument(_ required: Bool = true) throws -> Date? {
            guard let raw = arguments["date"] else { if required { throw DeveloperError.invalid("date is required") }; return nil }
            guard let text = raw as? String, let date = GarminHRV.date(text), date <= Date() else { throw DeveloperError.invalid("date must be a non-future YYYY-MM-DD") }; return date
        }
        func points(_ values: [MetricSeriesPoint]) -> [[String:Any]] {
            values.map { ["time":stamp($0.timestamp),"value":$0.value as Any? ?? NSNull(),"origin":$0.origin.rawValue,"end":$0.end.map(stamp) as Any? ?? NSNull()] }
        }
        func integer(_ key: String, fallback: Int, range: ClosedRange<Int>) throws -> Int {
            guard let raw = arguments[key] else { return fallback }
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue.rounded() == number.doubleValue, range.contains(number.intValue) else { throw DeveloperError.invalid("Invalid " + key) }
            return number.intValue
        }
        switch route {
        case "status":
            return statusValue
        case "metrics":
            let rows: [[String:Any]] = MetricKind.allCases.compactMap { kind in
                guard let sample = metrics[kind], sample.value.isFinite else { return nil }
                var row: [String:Any] = ["id":kind.rawValue,"name":metadata[kind]?.title ?? kind.rawValue,"value":sample.value,"unit":metadata[kind]?.unit ?? "","origin":sample.origin.rawValue,"recordedAt":stamp(sample.timestamp),"stale":freshness[kind]?.stale ?? true]
                if let timing = freshness[kind] {
                    row["syncedAt"] = timing.syncedAt.map(stamp) as Any? ?? NSNull()
                    row["ageSeconds"] = sample.timestampIsMeasurement == false ? NSNull() : timing.ageSeconds as Any
                    if sample.timestampIsMeasurement == false {
                        row["recordedAt"] = NSNull()
                        row["recordDate"] = GarminHealthMetrics.calendarDate(sample.timestamp)
                    }
                    row["suitableForCurrentState"] = timing.suitableForCurrentState
                    row["temporalKind"] = timing.temporalKind
                }
                row["deviceStatus"] = kind.isDeviceStatus
                if kind == .hrvStatus { row["status"] = GarminHRVStatus(rawValue:Int(sample.value)).map { String(describing:$0) } ?? "unknown" }
                if kind.rawValue == "hrv" { row["limitation"] = "Provisional service-12 reading; not a validated continuous RR stream or realtime HRV." }
                if kind.isOvernightHRV { row["recordDate"] = GarminHealthMetrics.calendarDate(sample.timestamp); row["syncedAt"] = hrvReport.map { stamp($0.refreshedAt) } ?? "" }
                return row
            }
            return ["schemaVersion":1,"observedAt":stamp(observedAt),"metrics":rows]
        case "catalog":
            return ["schemaVersion":1,"metrics":MetricKind.allCases.map { kind -> [String:Any] in
                ["id":kind.rawValue,"name":metadata[kind]?.title ?? kind.rawValue,"unit":metadata[kind]?.unit ?? "","available":metrics[kind] != nil,"timeline":kind.timelineKind != nil || kind.isOvernightHRV,"overnightHRV":kind.isOvernightHRV,"deviceStatus":kind.isDeviceStatus]
            }]
        case "series":
            guard let raw = arguments["metric"] as? String, let kind = MetricKind(rawValue:raw), !kind.isOvernightHRV else { throw DeveloperError.invalid("Use a valid time-series metric ID; use hrv for overnight HRV") }
            guard kind.timelineKind != nil else { throw DeveloperError.invalid("Metric is a daily scalar, not a time series") }
            let day = try dateArgument()!, offset = try integer("offset",fallback:0,range:0...100000), limit = try integer("limit",fallback:1440,range:1...1440)
            let result = cachedHistory(day: day)
            let series = result.series[kind.timelineKind ?? kind]
            let all = series?.points ?? []
            let slice = Array(all.dropFirst(offset).prefix(limit))
            return ["schemaVersion":1,"metric":raw,"timelineMetric":(kind.timelineKind ?? kind).rawValue,"date":GarminHealthMetrics.calendarDate(day),"timezone":TimeZone.current.identifier,"unit":metadata[kind.timelineKind ?? kind]?.unit ?? "","points":points(slice),"total":all.count,"nextOffset":offset + slice.count < all.count ? offset + slice.count as Any : NSNull(),"cached":series != nil,"issues":result.issues]
        case "hrv":
            let day = try dateArgument(false), summaries = (hrvReport?.summaries ?? []).filter { day == nil || Calendar.current.isDate($0.day,inSameDayAs:day!) }
            let rows: [[String:Any]] = summaries.map { item in
                ["date":GarminHealthMetrics.calendarDate(item.day),"nightlyAverage":item.night as Any? ?? NSNull(),"weeklyAverage":item.weekly as Any? ?? NSNull(),"highestFiveMinutes":item.high as Any? ?? NSNull(),"baselineLow":item.baselineLow as Any? ?? NSNull(),"baselineHigh":item.baselineHigh as Any? ?? NSNull(),"status":item.status.map { String(describing:$0) } as Any? ?? NSNull()]
            }
            let night = day.flatMap { hrvReport?.nights[GarminHealthMetrics.calendarDate($0)] }
            return ["schemaVersion":1,"unit":"ms","summaries":rows,"nightPoints":points(night ?? []),"nightCached":night != nil,"refreshedAt":hrvReport.map{stamp($0.refreshedAt)} as Any? ?? NSNull()]
        default: throw DeveloperError.invalid("Unknown query")
        }
    }
}
