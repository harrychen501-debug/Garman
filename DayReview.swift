import Foundation

/// One absolute timeline for the live plot, its in-memory cache and HRV.
/// The newest slot is still being sampled. Only completed slots become dots,
/// so all points advance together and new samples cannot move older ones.
struct TrendGrid: Sendable {
  static let count = 82
  static let interval = 900.0 / Double(count)
  private let first: Int
  static func slot(_ date: Date) -> Int {
    Int(floor(date.timeIntervalSince1970 * Double(count) / 900))
  }
  init(_ now: Date) { first = Self.slot(now) - Self.count }
  var start: Date {
    Date(timeIntervalSince1970: Double(first) * 900 / Double(Self.count))
  }
  func column(_ date: Date) -> Int? {
    let index = Self.slot(date) - first
    return (0..<Self.count).contains(index) ? index : nil
  }
}

/// A local civil day. Using two midnights avoids treating DST days as 24 hours.
struct ReviewWindow: Equatable, Sendable {
  let start: Date
  let end: Date
  let zone: TimeZone
  var minutes: Int { Int(end.timeIntervalSince(start) / 60) }

  init(yesterdayOf now: Date, timeZone: TimeZone = .current) {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let midnight = calendar.startOfDay(for: now)
    end = midnight
    start = calendar.startOfDay(for: calendar.date(byAdding: .day, value: -1, to: midnight)!)
    zone = timeZone
  }
  init(containing date: Date, timeZone: TimeZone = .current) {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = timeZone
    let interval = cal.dateInterval(of: .day, for: date)!
    start = interval.start
    end = interval.end
    zone = timeZone
  }
  func contains(_ stamp: Date) -> Bool { stamp >= start && stamp < end }
  func display(_ date: Date, format: String) -> String {
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "zh_CN")
    clock.calendar = Calendar(identifier: .gregorian)
    clock.timeZone = zone
    clock.dateFormat = format
    return clock.string(from: date)
  }
  func dateLabel(yesterday: Bool) -> String {
    display(yesterday ? start : end, format: "MM/dd  E")
  }
  /// Use elapsed time for columns even when a local hour is repeated.
  func index(_ date: Date, columns: Int) -> Int? {
    guard contains(date), columns > 0 else { return nil }
    return min(
      columns - 1,
      Int(date.timeIntervalSince(start) * Double(columns) / end.timeIntervalSince(start)))
  }
  func axis(at quarter: Int) -> String {
    if quarter == 4 { return "24" }
    let stamp = start.addingTimeInterval(end.timeIntervalSince(start) * Double(quarter) / 4)
    return display(stamp, format: minutes == 1440 ? "HH" : "HH:mm")
  }
}

/// FIT 346 (sleep_assessment). Slots 11 and 15 are a count and an average,
/// respectively. The other fields are independent scores supplied by the band.
/// Do not compute missing subscores from one another.
enum SleepAssessment {
  struct Field: Sendable {
    let number: Int
    let key: String
    let name: String
    var unit: String { number == 11 ? "次" : "%" }
    var scale: Int { number == 15 ? 100 : 1 }
    var maximum: Int { number == 11 ? 254 : 100 }
    init(_ number: Int, _ key: String, _ name: String) {
      self.number = number
      self.key = key
      self.name = name
    }
    func decoded(_ raw: Int) -> Double? {
      guard (0...maximum * scale).contains(raw) else { return nil }
      return Double(raw) / Double(scale)
    }
  }
  static let fields: [Field] = [
    Field(6, "sleepScore", "睡眠总分"),
    Field(7, "sleepQuality", "睡眠质量"),
    Field(8, "sleepRecovery", "睡眠恢复"),
    Field(4, "sleepDurationScore", "睡眠时长分"),
    Field(3, "deepSleepScore", "深睡评分"),
    Field(5, "lightSleepScore", "浅睡评分"),
    Field(9, "remSleepScore", "快速眼动分"),
    Field(0, "combinedAwakeScore", "清醒综合分"),
    Field(1, "awakeTimeScore", "清醒时长分"),
    Field(2, "awakeningsCountScore", "醒来次数分"),
    Field(10, "sleepRestlessnessScore", "睡眠躁动分"),
    Field(14, "interruptionsScore", "睡眠中断分"),
    Field(11, "awakenings", "醒来次数"),
    Field(15, "sleepStress", "睡眠压力"),
  ]
  // Preserve the original FIT fields for longitudinal analysis, including
  // assessments that should never appear as extra readings on screen.
  static let detailFields = fields.filter { [0,1,2,3,4,5,9,10,14].contains($0.number) }
  static let byKey = Dictionary(uniqueKeysWithValues: fields.map { ($0.key, $0) })
}

/// Only the requested band and the selected date feed this projection.
/// Recovered samples stay local to this struct. They never enter AppModel.metrics.
struct DayReview: Sendable {
  struct Reading: Equatable, Sendable {
    let date: Date
    let value: Double
    let recovered: Bool
    func supersedes(_ old: Reading) -> Bool {
      if recovered != old.recovered { return !recovered }
      return date >= old.date
    }
  }

  struct Track: Sendable {
    fileprivate(set) var points = [Int: Reading]()
    var size: Int { points.count }
    var fromBand: Int { points.values.lazy.filter { $0.recovered }.count }
    var mean: Double? {
      guard !points.isEmpty else { return nil }
      // Stable summation order keeps a half-pixel trend from shifting on redraw.
      return points.keys.sorted().reduce(0.0) { $0 + points[$1]!.value } / Double(size)
    }
    var bounds: (low: Double, high: Double)? {
      guard let lo = points.values.map(\.value).min(), let hi = points.values.map(\.value).max()
      else { return nil }
      return (lo, hi)
    }
    func plot(window: ReviewWindow, columns: Int) -> [Int: Reading] {
      var bins = [Int: Reading]()
      for item in points.values {
        guard let key = window.index(item.date, columns: columns) else { continue }
        // Direct priority has already been resolved within the minute.
        if let old = bins[key], old.date > item.date { continue }
        bins[key] = item
      }
      return bins
    }
  }

  struct Activity: Sendable {
    let start: Date
    let end: Date
    let sport: Int?
    let timerSeconds: Int?
    let metres: Double?
    var workout = BandWorkout()
    var name: String {
      [1: "跑步", 2: "骑行", 5: "游泳", 10: "训练", 11: "步行", 17: "徒步", 21: "电助力骑行"][sport ?? -1] ?? "运动"
    }
  }

  let window: ReviewWindow
  init(window: ReviewWindow) { self.window = window }
  private(set) var tracks = [String: Track]()
  private(set) var last = [String: Reading]()
  private(set) var rejectedCalories = Track()
  private(set) var lastRejectedCalorie: Date?
  mutating func rejectCalories(at date:Date, value:Double) {
    guard window.contains(date),value.isFinite else{return}
    let minute=Int(date.timeIntervalSince(window.start)/60)
    let point=Reading(date:date,value:value,recovered:false)
    if let old=rejectedCalories.points[minute],!point.supersedes(old){return}
    rejectedCalories.points[minute]=point
    lastRejectedCalorie=max(lastRejectedCalorie ?? date,date)
    if let old=last["calories"],old.date<=date {last.removeValue(forKey:"calories")}
  }
  private(set) var sleep = [Int: Reading]()
  private(set) var recordedSleep:RecordedSleep?
  var hasSleep:Bool {recordedSleep != nil || !sleep.isEmpty}
  var needsSleepFile:Bool {
    if last["sleepScore"]==nil {return true}
    if let record=recordedSleep {return record.totals==nil}
    return sleep.isEmpty
  }
  mutating func add(_ record:RecordedSleep) {
    guard window.contains(record.end) else{return}
    if let old=recordedSleep {
      // Deterministically pick a revised file, regardless of directory order.
      let a=(old.revision,old.end,old.segments.count,old.assessment.count)
      let b=(record.revision,record.end,record.segments.count,record.assessment.count)
      guard b>a else{return}
      for key in old.assessment.keys where last[key]?.date==old.end {last[key]=nil}
    }
    recordedSleep=record
    for (key,value) in record.assessment {
      add(key,at:record.end,value:value,recovered:true)
    }
  }
  private(set) var activities = [Date: Activity]()
  private var sawShortActivity = false
  private var napRevisions = [Date: BandNap]()
  var naps: [BandNap] {
    napRevisions.values.filter { !$0.deleted && $0.duration != nil }.sorted { $0.start < $1.start }
  }
  private func visible(_ key: String) -> Bool {
    key != "pushes" && key != "fitPushes" && key != "rmssd60"
  }
  var hasData: Bool {
    !naps.isEmpty || tracks.keys.contains(where: visible) || last.keys.contains(where: visible)
      || hasSleep || !activities.isEmpty
  }
  /// A suggestion (e.g. sleep need) alone is not an observed day.
  var hasEventCoverage: Bool {
    hasSleep || last["sleepScore"] != nil || !activities.isEmpty || sawShortActivity ||
      !napRevisions.isEmpty || tracks.keys.contains(where: visible)
  }
  private static let ranges: [String: ClosedRange<Double>] = [
    "heartRate": 1...254, "respiration": 1...126, "hrv": 1...32766, "rmssd60": 0.00001...512,
    "spo2": 1...100, "bodyBattery": 0...100, "stress": 0...100,
  ]
  private static let counters: [String: ClosedRange<Double>] = [
    "steps": 0...999999, "calories": 0...999999, "intensityMinutes": 0...32766,
    "daily.vigorousIntensityMinutes": 0...1440,
    "floors": 0...32766, "activeTime": 0...999999, "pushes": 0...999999,
    "trainingReadiness": 0...100,
  ]
  private static let fileTracks: [String: ClosedRange<Double>] = [
    "hrvPoint": 0.001...512, "wristTemp": 0.001...65.534, "disruption": 0...3,
    "walkSteps": 0...999999, "runSteps": 0...999999, "fitSteps": 0...999999,
    "moderateMinutes": 0...1440, "vigorousMinutes": 0...1440, "fitPushes": 0...999999,
  ]
  private static let nights: [String: ClosedRange<Double>] = [
    "nightHRV": 0.00001...512, "skinDelta": (-20)...20,
    "sleepNeed": 1...1440,
    "weeklyHRV": 0.001...512, "highHRV": 0.001...512,
    "balancedHRVLow": 0.001...512, "balancedHRVHigh": 0.001...512, "hrvStatus": 1...4,
    "restingHR": 1...254, "dayRestingHR": 1...254, "skinWeekDelta": (-20)...20,
    "disruptionSeverity": 0...3,
  ].merging(SleepAssessment.byKey.mapValues { 0.0...Double($0.maximum) }) { _, bound in bound }
  mutating func add(_ id: String, at date: Date, value: Double, recovered: Bool) {
    guard window.contains(date), value.isFinite else { return }
    let minute = Int(date.timeIntervalSince(window.start) / 60)
    let point = Reading(date: date, value: value, recovered: recovered)
    if let range = Self.ranges[id] {
      guard range.contains(value), !((id == "hrv" || id == "rmssd60") && recovered) else { return }
      if let old = tracks[id]?.points[minute], !point.supersedes(old) { return }
      tracks[id, default: Track()].points[minute] = point
    } else if let range = Self.fileTracks[id] {
      guard recovered, range.contains(value) else { return }
      if let old = tracks[id]?.points[minute], old.date > date { return }
      tracks[id, default: Track()].points[minute] = point
    } else if id == "stage" {
      // FIT 275.0 = 0 is unmeasurable. Never stretch a stage across a gap.
      guard recovered, (1...4).contains(value), value.rounded() == value else { return }
      if let old = sleep[minute], old.date > date { return }
      sleep[minute] = point
    } else if (!recovered && Self.counters[id]?.contains(value) == true)
      || (recovered && Self.nights[id]?.contains(value) == true)
    {
      // Last reported cumulative counter, not a sum of successive totals.
      if !recovered {
        if let old = tracks[id]?.points[minute], !point.supersedes(old) { return }
        tracks[id, default: Track()].points[minute] = point
      }
      if id=="calories",let rejected=lastRejectedCalorie,date<rejected {return}
      if let old = last[id], old.date > date { return }
      last[id] = point
    }
  }
  mutating func add(_ nap: BandNap) {
    guard window.contains(nap.start),
      nap.deleted || (nap.duration != nil && (nap.end ?? .distantFuture) <= window.end)
    else { return }
    if let old = napRevisions[nap.start],
      old.updated > nap.updated || (old.updated == nap.updated && old.deleted)
    {
      return
    }
    napRevisions[nap.start] = nap
  }
  mutating func add(_ session: Activity) {
    guard window.contains(session.start), session.end > session.start, session.end <= window.end
    else { return }
    // Ignore accidental taps in the review and its derived statistics only.
    // A valid timer excludes pauses. Elapsed time is the fallback when absent.
    let seconds = session.timerSeconds.map { Double($0) } ?? session.end.timeIntervalSince(session.start)
    guard seconds >= 30 else {
      if seconds > 0 { sawShortActivity = true }
      return
    }
    activities[session.start] = session
  }
  func stageColumns(_ count: Int) -> [Int: Int] {
    var columns = [Int: Reading]()
    for point in sleep.values {
      guard let col = window.index(point.date, columns: count) else { continue }
      if let old = columns[col], old.date > point.date { continue }
      columns[col] = point
    }
    return columns.mapValues { Int($0.value) }
  }
  func activityColumns(_ count: Int) -> Set<Int> {
    var columns = Set<Int>()
    for session in activities.values {
      guard let left = window.index(session.start, columns: count) else { continue }
      let right = min(
        count,
        Int(
          ceil(
            session.end.timeIntervalSince(window.start) * Double(count)
              / window.end.timeIntervalSince(window.start))))
      if right > left { columns.formUnion(left..<right) }
    }
    return columns
  }
  func track(_ id: String) -> Track { tracks[id] ?? Track() }
  static func number(_ v: Double?, decimals: Int = 0, signed: Bool = false) -> String {
    guard let v, v.isFinite else { return "--" }
    return String(
      format: (signed ? "%+." : "%.") + String(decimals) + "f",
      locale: Locale(identifier: "en_US_POSIX"), v)
  }
  static func duration(_ minutes: Int) -> String {
    if minutes < 60 { return "\(minutes)分" }
    if minutes % 60 == 0 { return "\(minutes/60)时" }
    return "\(minutes/60)时\(minutes%60)分"
  }
  var activityText: String {
    guard let item = activities.values.max(by: { $0.start < $1.start }) else { return "无运动记录" }
    let leading = activities.count > 1 ? "\(activities.count)次 · 最近 " : ""
    var text = leading + window.display(item.start, format: "HH:mm") + "  " + item.name
    if let t = item.timerSeconds { text += String(format: "  %d:%02d", t / 60, t % 60) }
    if let m = item.metres, m > 0 { text += "  " + Self.number(m / 1000, decimals: 2) + " km" }
    return text
  }
}

/// CIRQA monitoring_info (FIT 103). A daily resting rate is metadata, never
/// a sample, and is applied only to an actual counter received from that band.
/// Keep the raw reading for inspection. No replacement calories are inferred.
struct BandCalorieAudit: Sendable {
  struct Reference: Sendable {
    let start:Date
    let midnight:Date
    let daily:Int
    let missingProfile:Bool

    init?(timestamp:Int, local:Int?, rate:Int?, types:[Int], distances:[Int]) {
      guard (0x10000000..<0xffffffff).contains(timestamp),
            let local,(0x10000000..<0xffffffff).contains(local),abs(local-timestamp)<=14*3600,
            let rate,(1...65534).contains(rate) else{return nil}
      start=Date(timeIntervalSince1970:Double(timestamp)+631065600)
      midnight=start.addingTimeInterval(-Double(local%86400))
      daily=rate
      // Observed CIRQA signature for the invalid uint8 height (0xff).
      // 103.1 identifies walk/run. 103.3 is in 1/5000 m per two steps.
      // Match both actual factors and the counter below. A large daily
      // total or a high resting rate alone never invalidates a workout.
      missingProfile = types.starts(with:[6,1]) && distances.starts(with:[11602,17403])
    }
    func matches(_ value:Double, at date:Date)->Bool {
      let elapsed=date.timeIntervalSince(midnight)
      guard missingProfile,date>=start,value>0,(0..<86400).contains(elapsed) else{return false}
      return value==Double(daily*Int(elapsed/60)/1440)
    }
  }
  private var records=[Reference]()
  mutating func include(_ batch:[Reference], through date:Date) {
    for item in batch where item.start<=date {
      if let last=records.last,last.start>=item.start {
        let index=upperBound(item.start)
        if index>0,records[index-1].start==item.start {records[index-1]=item}
        else {records.insert(item,at:index)}
      } else {records.append(item)}
    }
  }
  private func upperBound(_ date:Date)->Int {
    var i=0,j=records.count
    while i<j {
      let m=i+(j-i)/2
      if records[m].start<=date {i=m+1} else {j=m}
    }
    return i
  }
  func invalid(_ value:Double, at date:Date)->Bool {
    let i=upperBound(date)
    return i>0 && records[i-1].matches(value,at:date)
  }
}

/// One primary sleep file belongs to the local day of its stop event. Keep
/// the band's real intervals apart from legacy point-sampled sleep levels.
/// Level zero explicitly means unmeasurable and never contributes to sleep.
struct RecordedSleep: Sendable {
  struct Segment:Sendable {
    let start:Date
    let end:Date
    let level:Int
  }
  let start:Date
  let end:Date
  let revision:Date
  let segments:[Segment]
  let assessment:[String:Double]

  func level(at date:Date)->Int? {
    guard start<=date,date<end else{return nil}
    var lo=0,hi=segments.count
    while lo<hi {
      let k=(lo+hi)/2
      if segments[k].end<=date {lo=k+1} else {hi=k}
    }
    guard lo<segments.count,segments[lo].start<=date else{return nil}
    return segments[lo].level
  }
  var totals:(asleep:Int,awake:Int,deep:Int,rem:Int,unknown:Int)? {
    guard !segments.isEmpty else{return nil}
    var seconds=[TimeInterval](repeating:0,count:5)
    var edge=start
    for part in segments {
      guard part.start==edge,part.end>edge,(0...4).contains(part.level) else{return nil}
      seconds[part.level]+=part.end.timeIntervalSince(edge)
      edge=part.end
    }
    guard edge==end else{return nil}
    let total=seconds[2]+seconds[3]+seconds[4]
    guard total>=60 else{return nil}
    func mins(_ value:TimeInterval)->Int {Int((value/60).rounded())}
    return (mins(total),mins(seconds[1]),mins(seconds[3]),mins(seconds[4]),mins(seconds[0]))
  }
}
