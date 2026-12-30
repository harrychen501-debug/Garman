import Foundation

/// FIT 229 MaxMetData uses update_time (field 0), not a file time or a
/// receipt time. Different sports, instruments and calibration flags are not
/// interchangeable. Only locally attributed records reach this model.
struct FitnessSample: Sendable, Equatable {
  struct Source: Hashable, Sendable {
    let sport: Int?
    let subSport: Int?
    let category: Int?
    let calibrated: Int?
    let heart: Int?
    let speed: Int?
    init(
      sport: Int?, subSport: Int? = nil, category: Int? = nil, calibrated: Int? = nil,
      heart: Int? = nil, speed: Int? = nil
    ) {
      self.sport = sport
      self.subSport = subSport
      self.category = category
      self.calibrated = calibrated
      self.heart = heart
      self.speed = speed
    }
    var isWalking: Bool { sport == 11 && (category == nil || category == 0) }
    var name: String {
      if category == 1 || sport == 2 { return "骑行" }
      if sport == 11 { return "步行" }
      return "其他"
    }
    var label: String {
      var parts = [name]
      if let heart, let label = [0: "腕式心率", 1: "心率带"][heart] { parts.append(label) }
      if let speed, let label = [0: "内置 GPS", 1: "连接 GPS", 2: "步频"][speed] { parts.append(label) }
      if calibrated == 0 { parts.append("未校准") }
      return parts.joined(separator: " · ")
    }
    var stableKey: String {
      [sport, subSport, category, calibrated, heart, speed].map { String($0 ?? -1) }.joined(
        separator: "/")
    }
  }
  let date: Date
  let vo2: Double
  let source: Source

  init?(at date: Date, vo2: Double, source: Source) {
    guard vo2.isFinite, (1...120).contains(vo2) else { return nil }
    self.date = date
    self.vo2 = vo2
    self.source = source
  }
  init?(fields: [Int: Int], through cutoff: Int) {
    guard let stamp = fields[0], stamp >= 0x1000_0000, stamp <= cutoff, let v = fields[2] else {
      return nil
    }
    let source = Source(
      sport: fields[5], subSport: fields[6], category: fields[8],
      calibrated: fields[9], heart: fields[12], speed: fields[13])
    self.init(
      at: Date(timeIntervalSince1970: Double(stamp) + 631_065_600), vo2: Double(v) / 10,
      source: source)
  }
}

/// Reference equivalents only. Table 3, FRIEND treadmill CPX, 50th percentile.
/// Kaminsky et al., Mayo Clin Proc. 2015;90:1515-23, doi:10.1016/j.mayocp.2015.07.026.
enum FitnessReference {
  // Male treadmill medians. Fixed reference, never derive demographic fields.
  static let medians: [Double] = [48, 42.4, 37.8, 32.6, 28.2, 24.4]
  /// Midpoints of half-open decadal bins [20,30), …, [70,80).
  /// No extrapolation or arbitrary clamping at either end.
  static func age(for vo2: Double) -> Double? {
    let table = medians
    guard vo2.isFinite, vo2 <= table[0], vo2 >= table[5] else { return nil }
    for i in 0..<5 where vo2 >= table[i + 1] {
      return Double(25 + 10 * i) + 10 * (table[i] - vo2) / (table[i] - table[i + 1])
    }
    return nil
  }
}

/// A single civil-day time axis, oldest first. No interpolation or zero filling.
/// Trend estimation is for the analysis context only, not an extra dashboard
/// reading. Use a robust pairwise median slope and actual day differences.
struct FitnessTrend: Sendable {
  enum Kind: Sendable {
    case vo2, age, nightHRV, resting, nightPulse, breathing, temperature, energy, drop
  }
  let kind: Kind
  let title: String
  let unit: String
  let note: String
  let values: [Double?]
  let minimum: Int
  var digits: Int {
    kind == .temperature ? 2 : kind == .age || kind == .resting || kind == .energy ? 0 : 1
  }
  var last: Int { values.lastIndex(where: { $0 != nil })! }
  init?(
    _ kind: Kind, _ title: String, _ unit: String, _ note: String, _ values: [Double?], minimum: Int
  ) {
    let valid = values.compactMap { $0 }
    guard values.count == 56, !valid.isEmpty, valid.allSatisfy(\.isFinite) else { return nil }
    self.kind = kind
    self.title = title
    self.unit = unit
    self.note = note
    self.values = values
    self.minimum = max(5, minimum)
  }
  func equivalent() -> Self? {
    guard kind == .vo2, let latest = values[last], FitnessReference.age(for: latest) != nil else {
      return nil
    }
    return Self(
      .age, "体能年龄估算", "岁", "FRIEND 男性心肺体能参照",
      values.map { $0.flatMap(FitnessReference.age) }, minimum: minimum)
  }
  /// Theil–Sen with a seven-day minimum pair separation. There must be a
  /// recent point and at least three weeks between first and last dates.
  var changePer28Days: Double? {
    let indices = values.indices.filter { values[$0] != nil }
    guard indices.count >= minimum, last >= 48, last - indices[0] >= 21 else { return nil }
    var slopes = [Double]()
    for i in indices {
      for j in indices where j >= i + 7 {
        slopes.append((values[j]! - values[i]!) * 28 / Double(j - i))
      }
    }
    return PersonalBaseline.quantile(slopes, 0.5)
  }
  var summary: String? {
    guard let delta = changePer28Days else { return nil }
    let precision = kind == .temperature ? 2 : 1
    let value =
      abs(delta) < (precision == 2 ? 0.005 : 0.05)
      ? "0" : DayReview.number(delta, decimals: precision, signed: true)
    return title + "  每28天约 " + value + " " + unit + "。" + note
  }
}

struct FitnessHistory: Sendable {
  static func nightlyMedian(_ points: [Double]) -> Double? {
    points.count >= 30 ? PersonalBaseline.quantile(points, 0.5) : nil
  }

  let zone: TimeZone
  let start: Date
  let end: Date
  let rows: [FitnessTrend]
  let latest: FitnessSample?
  let comparisonSource: FitnessSample.Source?

  var dateSpan: String {
    let clock = ReviewWindow(containing: start, timeZone: zone)
    return clock.display(start, format: "MM/dd") + "–"
      + clock.display(end.addingTimeInterval(-1), format: "MM/dd")
  }
  func age() -> FitnessTrend? {
    guard comparisonSource?.isWalking == true, comparisonSource?.calibrated != 0 else { return nil }
    return rows.first(where: { $0.kind == .vo2 })?.equivalent()
  }
  static func energyEndpoints(_ day: DayReview) -> (start: Double, end: Double)? {
    guard day.window.minutes == 1440 else { return nil }
    let battery = day.track("bodyBattery").points
    func edge(_ minute: Int) -> Double? {
      let mid = day.window.start.addingTimeInterval(Double(minute * 60))
      let samples = (minute - 10...minute + 10).compactMap { battery[$0] }
      return samples.min { a, b in
        let da = abs(a.date.timeIntervalSince(mid))
        let db = abs(b.date.timeIntervalSince(mid))
        return da == db ? a.date < b.date : da < db
      }.flatMap { abs($0.date.timeIntervalSince(mid)) <= 600 ? $0.value : nil }
    }
    guard let morning = edge(540), let evening = edge(1080) else { return nil }
    return (morning, evening)
  }
  var analysis: [String] {
    var lines = [String]()
    if let observation = latest {
      let when = ReviewWindow(containing: observation.date, timeZone: zone).display(
        observation.date, format: "yyyy-MM-dd HH:mm")
      lines.append(
        "最近一次手环 VO₂max 估算 " + DayReview.number(observation.vo2, decimals: 1) + " mL/kg/min，更新于 "
          + when + "，" + observation.source.label + "，不是实验室实测。")
    }
    let trends = rows.compactMap(\.summary)
    if !trends.isEmpty {
      lines.append("体能与恢复趋势  " + dateSpan + "，每日等权。取间隔至少7天的成对斜率中位数，换算为每28天的变化，排除今天。")
      lines += trends
    }
    return lines
  }
  init(_ book: ReviewArchive) {
    zone = book.zone
    end = book.today.window.start
    let days = (1...56).reversed().map { book.day($0) }
    start = days[0].window.start
    var result = [FitnessTrend]()
    func add(
      _ kind: FitnessTrend.Kind, _ name: String, _ unit: String, _ note: String,
      _ values: [Double?], minimum: Int = 7
    ) {
      if let row = FitnessTrend(kind, name, unit, note, values, minimum: minimum) {
        result.append(row)
      }
    }
    var ordered: [FitnessSample] = []
    for records in book.fitness.values {
      ordered.append(contentsOf: records.values)
    }
    ordered.sort { a, b in
      if a.date != b.date { return a.date > b.date }
      return a.source.stableKey < b.source.stableKey
    }
    let cut = days[0].window.start
    let stop = book.today.window.start
    latest = ordered.first
    let eligible = ordered.filter { $0.date >= cut && $0.date < stop }
    let byType = Dictionary(grouping: eligible, by: \.source)
    var picked: FitnessSample.Source?
    let priorities = byType.keys.sorted { a, b in
      if a.isWalking != b.isWalking { return a.isWalking }
      let x = byType[a]!.first!.date
      let y = byType[b]!.first!.date
      return x == y ? a.stableKey < b.stableKey : x > y
    }
    for source in priorities {
      let points = byType[source]!
      let values = days.map { day in points.first(where: { day.window.contains($0.date) })?.vo2 }
      if let item = FitnessTrend(
        .vo2, "VO₂max", "mL/kg/min", source.label + "，同来源设备估算，取每日末次。", values, minimum: 3)
      {
        result.append(item)
        picked = source
        break
      }
    }
    comparisonSource = picked
    add(.nightHRV, "夜间 HRV", "ms", "同一手环，每晚使用最后一次有效结果。", days.map { $0.last["nightHRV"]?.value })
    add(.resting, "静息心率", "次/分", "手环当日静息心率，未使用最低心率。", days.map { $0.last["dayRestingHR"]?.value })
    let nights = days.enumerated().map { i, day in
      RecoveryContext.night(endingOn: day, previous: i == 0 ? book.day(57) : days[i - 1])
    }
    add(.nightPulse, "睡眠心率", "次/分", "按明确睡眠标记的同分钟心率取中位数。", nights.map { Self.nightlyMedian($0.pulse) })
    add(.breathing, "睡眠呼吸", "次/分", "按明确睡眠标记的同分钟呼吸取中位数。", nights.map { Self.nightlyMedian($0.breathing) })
    add(.temperature, "夜间皮温偏差", "°C", "相对于手环基线。", days.map { $0.last["skinDelta"]?.value })
    let energy = days.map { day in Self.energyEndpoints(day).map { $0.start - $0.end } }
    add(.energy, "电量消耗", "点", "09时减18时，端点容差10分钟，负数为净增加。", energy)
    let events = days.map { $0.activities.values.sorted { $0.start > $1.start } }
    let comparable = events.suffix(28).reversed().flatMap { $0 }.first {
      $0.sport == 11 && $0.end.timeIntervalSince($0.start) >= 300
    }
    if let anchor = comparable {
      let span = anchor.end.timeIntervalSince(anchor.start)
      let drops = zip(days, events).map { day, group -> Double? in
        let valid = group.filter {
          $0.sport == anchor.sport && abs($0.end.timeIntervalSince($0.start) - span) <= span * 0.25
        }.compactMap { WorkoutContext.drop($0, in: day, now: book.now) }
        return PersonalBaseline.quantile(valid, 0.5)
      }
      add(
        .drop, "步行缓和", "次/分", anchor.name + "时长上下25%，末5分均心率减结束后5–10分均值，非标准恢复值。", drops, minimum: 3)
    }
    rows = result
  }
}
