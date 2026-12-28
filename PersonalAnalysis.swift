import Foundation

/// Source-neutral description of the only fresh values eligible to be called
/// "now". The snapshot publisher filters on active device, origin and freshness.
struct LiveSnapshot: Sendable {
  var connected: Bool
  var variability: LiveHRV.Reading?
  var values = [String: DayReview.Reading]()
}

/// A frozen, human-readable request. The CLI accepts only this value, not a
/// database path, device ID, log lines, or an AppModel with unrelated state.
struct AnalysisPacket: Sendable {
  let at: Date
  let summary: String
  let instructions: String
  let hasEvidence: Bool
  var input: String {
    instructions.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n## 本次本机摘要\n" + summary
      + "\n"
  }
  var validUntil: Date { at.addingTimeInterval(5 * 60) }
  func valid(at now: Date, timeZone: TimeZone = .current) -> Bool {
    now >= at && now < validUntil && ReviewWindow(containing: at, timeZone: timeZone).contains(now)
  }
  static func validInstructions(_ text: String) -> Bool {
    let required = [
      "# Garmean 个人体征分析提示词", "第二人称", "## 如何判断变化", "## 可以提出猜测", "## 建议必须跟着证据走", "## 返回格式", "当前 HRV",
    ]
    return text.hasPrefix(required[0]) && required.allSatisfy(text.contains)
      && text.utf8.count <= 32_768
  }
  static func loadInstructions() throws -> String {
    guard let url = Bundle.main.url(forResource: "Analysis.zh-Hans", withExtension: "md") else {
      throw CocoaError(.fileNoSuchFile)
    }
    let text = try String(contentsOf: url, encoding: .utf8)
    guard validInstructions(text) else { throw CocoaError(.fileReadCorruptFile) }
    return text
  }
}

/// Per-day weighting prevents a high-frequency day dominating a baseline.
struct PersonalBaseline: Sendable {
  var all = [Double](), fourWeeks = [Double](), week = [Double]()
  var activityOverlap = 0
  var yesterday: Double?
  mutating func include(_ value: Double, daysAgo: Int, activity: Bool = false) {
    guard daysAgo > 0, value.isFinite else { return }
    all.append(value)
    if daysAgo <= 28 {
      fourWeeks.append(value)
      if activity { activityOverlap += 1 }
    }
    if daysAgo <= 7 { week.append(value) }
    if daysAgo == 1 { yesterday = value }
  }
  static func quantile(_ values: [Double], _ q: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let index = Double(sorted.count - 1) * min(1, max(0, q))
    let low = Int(index)
    let high = Int(ceil(index))
    return sorted[low] + (sorted[high] - sorted[low]) * (index - Double(low))
  }
  /// A descriptive measure of distance from the user's own median.
  /// NIST / Iglewicz-Hoaglin. No clinical thresholds, no fabricated
  /// denominator when the observations are identical or heavily rounded.
  func relativeDistance(_ value: Double) -> Double? {
    guard value.isFinite, fourWeeks.count >= 14, let center = Self.quantile(fourWeeks, 0.5),
      let mad = Self.quantile(fourWeeks.map { abs($0 - center) }, 0.5), mad > 0.000001
    else { return nil }
    let result = 0.6745 * (value - center) / mad
    return result.isFinite ? result : nil
  }
  func describe(precision: Int = 1, showActivity: Bool = false) -> String {
    func n(_ v: Double?) -> String { DayReview.number(v, decimals: precision) }
    func group(_ list: [Double]) -> String {
      list.isEmpty ? "缺测" : "\(n(Self.quantile(list,0.5)))(\(list.count)天)"
    }
    var result = "昨日 \(n(yesterday))，7日 \(group(week))，28日 \(group(fourWeeks))"
    if fourWeeks.count >= 3 {
      result += "，中间50% \(n(Self.quantile(fourWeeks,0.25)))–\(n(Self.quantile(fourWeeks,0.75)))"
    }
    if showActivity && !fourWeeks.isEmpty { result += "，其中有运动记录重叠 \(activityOverlap) 天" }
    result += "，全历史 \(group(all))"
    return result
  }
}

struct PersonalAnalysis {
  typealias Point = DayReview.Reading
  static let vital: [(key: String, name: String, unit: String)] = [
    ("heartRate", "心率", "次/分"), ("respiration", "呼吸", "次/分"), ("spo2", "血氧", "%"),
    ("bodyBattery", "身体电量", "/100"), ("stress", "压力", "/100"), ("hrv", "RR 心搏间期", "毫秒"),
  ]
  static let nightly: [(key: String, name: String, unit: String)] = [
    ("nightHRV", "夜间 HRV", "毫秒"), ("sleepScore", "睡眠评分", "分"),
    ("skinDelta", "夜间皮温与基线之差", "°C"), ("sleepNeed", "睡眠需求", "分钟"),
    ("dayRestingHR", "手环当日静息心率", "次/分"),
  ]
  static let counters = [
    ("steps", "步数"), ("calories", "累计总消耗（千卡）"), ("intensityMinutes", "中高强度合计分钟"),
    ("daily.vigorousIntensityMinutes", "高强度活动分钟"),
    ("activeTime", "活动分钟"), ("pushes", "推行次数"), ("trainingReadiness", "训练准备度"),
  ]
  static func n(_ v: Double?, _ d: Int = 1) -> String {
    guard let v else { return "缺测" }
    return DayReview.number(v, decimals: v.rounded() == v ? 0 : d)
  }
  static func average(_ p: [Point]) -> Double? {
    guard !p.isEmpty else { return nil }
    return p.reduce(0.0) { $0 + $1.value } / Double(p.count)
  }
  static func meanWithCount(_ p: [Point]) -> String {
    guard let m = average(p) else { return "缺测" }
    return "\(n(m))〔\(p.count)分〕"
  }
  static func atExercise(_ point: DayReview.Reading, day: DayReview) -> Bool {
    day.activities.values.contains { $0.start <= point.date && point.date < $0.end }
  }
  static func matches(_ day: DayReview, _ key: String, lower: Int, upper: Int) -> [Point] {
    // With a clock change, a local minute may not exist or occur twice.
    // Omit such days from same-clock comparisons, never shift the window.
    guard day.window.minutes == 1440, lower < upper else { return [] }
    let track = day.track(key)
    let points = (lower..<upper).compactMap { track.points[$0] }
    return key == "stress" ? points.filter { !atExercise($0, day: day) } : points
  }
  static func baseline(_ archive: ReviewArchive) -> [String: PersonalBaseline] {
    var table = [String: PersonalBaseline]()
    let today = archive.today.window
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = archive.zone
    let upper =
      cal.component(.hour, from: archive.now) * 60 + cal.component(.minute, from: archive.now)
    let lower = max(0, upper - 15)
    for (start, day) in archive.days where start < today.start {
      guard let age = cal.dateComponents([.day], from: start, to: today.start).day, age > 0 else {
        continue
      }
      for field in nightly {
        if let value = day.last[field.key]?.value {
          table[field.key, default: PersonalBaseline()].include(value, daysAgo: age)
        }
      }
      guard upper >= 5, today.minutes == 1440, day.window.minutes == 1440 else { continue }
      let from = start.addingTimeInterval(Double(lower * 60))
      let until = start.addingTimeInterval(Double(upper * 60))
      let active = day.activities.values.contains { $0.start < until && $0.end > from }
      for field in vital {
        let points = matches(day, field.key, lower: lower, upper: upper)
        let minimum = ["spo2", "bodyBattery"].contains(field.key) ? 3 : (upper - lower + 1) / 2
        guard points.count >= minimum, let value = average(points) else { continue }
        table[field.key, default: PersonalBaseline()].include(value, daysAgo: age, activity: active)
      }
      for key in ["steps", "intensityMinutes", "daily.vigorousIntensityMinutes"] {
        if let value = matches(day, key, lower: lower, upper: upper).last?.value {
          table[key, default: PersonalBaseline()].include(value, daysAgo: age)
        }
      }
    }
    return table
  }

  static func fresh(_ point: Point?, for id: String, now: Date, window: ReviewWindow) -> Point? {
    let ages: [String: Double] = [
      "heartRate": 45, "respiration": 120, "spo2": 1800, "bodyBattery": 900, "stress": 60,
      "hrv": 120,
    ]
    guard let point, let age = ages[id], point.value.isFinite, !point.recovered,
      window.contains(point.date), (0...age).contains(now.timeIntervalSince(point.date))
    else { return nil }
    var checked = DayReview(window: window)
    checked.add(id, at: point.date, value: point.value, recovered: false)
    return checked.hasData ? point : nil
  }
  static func make(_ archive: ReviewArchive, live: LiveSnapshot, instructions: String)
    -> AnalysisPacket
  {
    let now = archive.now
    let today = archive.today
    let window = today.window
    let rounded = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 60) * 60)
    let recentStart = max(window.start, rounded.addingTimeInterval(-900))
    let previousStart = max(window.start, recentStart.addingTimeInterval(-900))
    let comparableStart = recentStart
    let table = baseline(archive)
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.calendar = Calendar(identifier: .gregorian)
    clock.timeZone = archive.zone
    clock.dateFormat = "HH:mm"
    func hm(_ d: Date) -> String { clock.string(from: d) }
    func ymd(_ d: Date) -> String { window.display(d, format: "yyyy-MM-dd") }
    let past = archive.days.filter { $0.key < window.start && $0.value.hasData }.keys.sorted()
    var lines = [
      "本地快照 \(ymd(now)) \(hm(now))，手环\(live.connected ? "已连接":"已断开")。近15分取 \(hm(recentStart)) 至 \(hm(rounded)) 前的完整分钟，午夜截断。",
      "同一手环本机数据。每分钟取末次直连样本，缺少直连才用带原时间的 FIT 补录。缺测不补零。〔分〕是采样分钟数，不保证连续。",
    ]
    if let first = past.first, let last = past.last {
      lines.append("可用既往记录 \(ymd(first)) 至 \(ymd(last))，共 \(past.count) 个有相关记录的不同日期。各指标可比天数另列。")
    } else {
      lines.append("没有可比的既往日期，不得声称知道你的平时水平。")
    }
    if archive.excludedLegacy { lines.append("有旧日志缺设备标识，已排除。") }
    if archive.failedFiles > 0 || archive.invalidRows { lines.append("存在未能完整读取的文件或记录，覆盖可能不足。") }
    lines.append("\n当前与变化  数值为每分钟代表值的均值，只有标为当前的才可当作现在。")
    var eligible = false
    if let point = live.variability, live.connected, window.contains(point.at),
      (0...2.5).contains(now.timeIntervalSince(point.at)), point.value.isFinite, point.value > 0
    {
      lines.append(
        "当前 HRV " + DayReview.number(point.value)
          + " ms，来自同一连接连续逐搏间期的短时 RMSSD，仅与同条件短时值比较。不要与整晚 HRV 或 7 日状态互相比高低。")
      eligible = true
    }
    for item in vital {
      let key = item.key
      let raw = today.track(key).points.values
      let sorted = raw.filter { key != "stress" || !atExercise($0, day: today) }.sorted {
        $0.date < $1.date
      }
      var current =
        live.connected ? fresh(live.values[key], for: key, now: now, window: window) : nil
      if key == "stress" && !today.activities.isEmpty {
        if let p = current, atExercise(p, day: today) { current = nil }
        lines.append("压力排除已记录运动期间的点。运动中可能暂停测量，不能将空档解释为放松。")
      }
      var words = ["\(item.name)（\(item.unit)）"]
      if let current {
        words.append("当前\(n(current.value)) 于\(hm(current.date))")
        eligible = true
      } else {
        words.append("当前缺测")
      }
      guard let first = sorted.first, let last = sorted.last else {
        lines.append(words.joined(separator: " "))
        continue
      }
      eligible = true
      let recent = sorted.filter { $0.date >= recentStart && $0.date < rounded }
      let prior = sorted.filter { $0.date >= previousStart && $0.date < recentStart }
      let vals = sorted.map(\.value)
      let recovered = sorted.filter(\.recovered).count
      if current == nil || !live.connected {
        words.append("上次采到 \(n(last.value)) 于\(hm(last.date))\(last.recovered ? " 补录":" 直连")")
      }
      words.append("前15分 \(meanWithCount(prior))，近15分 \(meanWithCount(recent))")
      let minutes = Int(rounded.timeIntervalSince(recentStart) / 60)
      if minutes > 0 {
        let recorded = Set(recent.map { Int($0.date.timeIntervalSince(recentStart) / 60) })
        let missing = (0..<minutes).filter { !recorded.contains($0) }
        var spans = [String]()
        var left: Int?
        for i in 0...minutes {
          if i < minutes && missing.contains(i) {
            if left == nil { left = i }
          } else if let start = left {
            spans.append(
              hm(recentStart.addingTimeInterval(Double(start * 60))) + "–"
                + hm(recentStart.addingTimeInterval(Double(i * 60))))
            left = nil
          }
        }
        let recovered = recent.filter(\.recovered).count
        if recovered > 0 { words.append("近段补录 " + String(recovered) + " 分钟") }
        if !spans.isEmpty { words.append("近段缺口（右端不含） " + spans.joined(separator: "、")) }
        let minimum = ["spo2", "bodyBattery"].contains(key) ? 3 : (minutes + 1) / 2
        if minutes < 5 || recent.count < minimum || window.minutes != 1440 {
          words.append("近段覆盖不足或时钟跳变，不与历史同段定量比较")
        }
      }
      let parts = (0..<3).map { j -> String in
        let a = rounded.addingTimeInterval(Double(j * 300 - 900))
        let b = a.addingTimeInterval(300)
        return meanWithCount(recent.filter { $0.date >= a && $0.date < b })
      }
      words.append("近15分每5分从早到晚 " + parts.joined(separator: " → "))
      words.append(
        "今日 \(hm(first.date))–\(hm(last.date))，均\(n(average(sorted)))，范围 \(n(vals.min()))–\(n(vals.max()))，\(sorted.count)个采样分钟（含补录\(recovered)分钟）"
      )
      let gaps = zip(sorted, sorted.dropFirst()).filter { $1.date.timeIntervalSince($0.date) > 120 }
      if let gap = gaps.max(by: {
        $0.1.date.timeIntervalSince($0.0.date) < $1.1.date.timeIntervalSince($1.0.date)
      }) {
        words.append("相邻样本间最长间隔 \(hm(gap.0.date))–\(hm(gap.1.date))")
      }
      lines.append(words.joined(separator: "；"))
    }
    lines.append(
      "\n个人对照  按本地 \(hm(comparableStart)) 至 \(hm(rounded)) 前的完整分钟，每日等权。7日、28日和全历史均为各日窗口均值的中位数，排除今天。中间50%取自28日。"
    )
    lines.append("历史一般指标要求窗口至少一半分钟有值，血氧与身体电量至少3分钟。时钟跳变日不比较。活动重叠仅指有已记录的运动，未记录不代表静止。")
    for item in vital {
      guard let b = table[item.key] else { continue }
      lines.append("\(item.name)（\(item.unit)）" + b.describe(showActivity: true))
    }
    lines.append("\n夜间与恢复  按记录日，比较各日末次有效结果。睡眠需求来自社区解释，非实睡时长。")
    for item in nightly {
      let v = today.last[item.key]
      let baseline = table[item.key] ?? PersonalBaseline()
      guard v != nil || !baseline.all.isEmpty else { continue }
      if v != nil { eligible = true }
      let d = item.key == "skinDelta" ? 2 : 1
      if let v, let distance = baseline.relativeDistance(v.value), abs(distance) >= 1 {
        let direction = distance > 0 ? "高于" : "低于"
        lines.append(item.name + direction + "个人中位数，稳健偏离幅度 " + n(abs(distance)) + "。仅作同指标比较。")
      }
      let history = (0..<4).reversed().map { n(archive.day($0).last[item.key]?.value, d) }.joined(
        separator: " / ")
      lines.append(
        "\(item.name)（\(item.unit)）最近四个自然日含今天，按日从早到晚 \(history)。" + baseline.describe(precision: d))
    }
    if nightly.allSatisfy({ today.last[$0.key] == nil }) { lines.append("今天没有能按时间归属的夜间结果。") }
    lines.append("\n活动背景  累计取末次，不加总。时段增量须有两个快照，不能由步数推断活动类型。")
    for note in today.bandFacts {
      lines.append("今日" + note)
      eligible = true
    }
    if let naps = archive.yesterday.napText { lines.append("昨日" + naps + "。") }
    for (key, label) in counters {
      guard let latest = today.last[key] else { continue }
      eligible = true
      var text = "\(label) \(n(latest.value)) 于\(hm(latest.date))"
      let data = today.track(key).points.values.sorted { $0.date < $1.date }
      let since = data.filter { $0.date >= recentStart }
      if let first = since.first, first.date < latest.date, latest.value >= first.value,
        key != "trainingReadiness",
        !zip(since, since.dropFirst()).contains(where: { $0.value > $1.value })
      {
        text += "，\(hm(first.date))–\(hm(latest.date)) 增加 \(n(latest.value-first.value))"
      }
      if let b = table[key],
        let same = data.last(where: { $0.date >= comparableStart && $0.date < rounded })
      {
        text += "，窗口末次 \(n(same.value))，历史同钟末次 " + b.describe(precision: 0)
      }
      lines.append(text)
    }
    let monitor = [
      ("walkSteps", "步行计数"), ("runSteps", "跑步计数"), ("fitSteps", "监测计数"),
      ("moderateMinutes", "中等强度分钟"), ("vigorousMinutes", "高强度分钟"), ("fitPushes", "推行计数"),
    ]
    let summaries = monitor.compactMap { id, name -> String? in
      guard let p = today.tracks[id]?.points.values.max(by: { $0.date < $1.date }) else {
        return nil
      }
      return name + " " + n(p.value) + " 于" + hm(p.date)
    }
    if !summaries.isEmpty {
      eligible = true
      lines.append("FIT 监测各字段末次原值，可能为分段计数，不作为日累计，不与直连相加。" + summaries.joined(separator: "，"))
    }
    if let battery = today.tracks["bodyBattery"],
      let first = battery.points.values.min(by: { $0.date < $1.date }),
      let last = battery.points.values.max(by: { $0.date < $1.date }), first.date < last.date
    {
      lines.append(
        "身体电量首末采样 \(hm(first.date)) \(n(first.value)) → \(hm(last.date)) \(n(last.value))，不代表中间单调变化。"
      )
    }
    if !today.activities.isEmpty { eligible = true }
    lines += WorkoutContext.lines(archive)
    lines.append("")
    lines += RecoveryContext.lines(archive)
    let trends = FitnessHistory(archive)
    if let stamp = trends.latest?.date, window.contains(stamp) { eligible = true }
    if !trends.analysis.isEmpty {
      lines.append("")
      lines += trends.analysis
    }
    return AnalysisPacket(
      at: now, summary: lines.joined(separator: "\n"), instructions: instructions,
      hasEvidence: eligible)
  }
}
