import Foundation

/// Session aggregates stay attached to that session. None of these are live
/// readings. The watch's elapsed time, moving timer and HR-zone array are
/// distinct, and percentages cannot be reconstructed without zone definitions.
struct BandWorkout: Sendable {
  var averageHR: Double?
  var maxHR: Double?
  var breaths: Double?
  var aerobic: Double?
  var anaerobic: Double?
  var ascent: Double?
  var watts: Double?
  var speed: Double?
  var energy: Double?
  var secondsInZones: [Double?] = []

  init() {}
  init(row: [Int: Int], zones: [Double?], elapsed: Int) {
    func read(_ field: Int, _ range: ClosedRange<Double>, _ scale: Double = 1) -> Double? {
      guard let n = row[field] else { return nil }
      let v = Double(n) / scale
      return range.contains(v) ? v : nil
    }
    averageHR = read(16, 1...254)
    maxHR = read(17, 1...254)
    if let mean = averageHR, let top = maxHR, mean > top {
      averageHR = nil
      maxHR = nil
    }
    breaths = read(169, 0.01...126, 100) ?? read(147, 1...126)
    aerobic = read(24, 0...5, 10)
    anaerobic = read(137, 0...5, 10)
    ascent = read(22, 0...65534)
    watts = read(20, 1...65534)
    speed = read(124, 0...150, 1000) ?? read(14, 0...150, 1000)
    energy = read(11, 0...65534)
    let valid = zones.compactMap { $0 }
    // No rounding invalid slots to zero, no order changes or implicit HR
    // thresholds. Inconsistent zone durations stay out of analysis.
    if !valid.isEmpty, valid.allSatisfy({ $0 >= 0 && $0.isFinite }),
      valid.reduce(0, +) <= Double(elapsed) + 1
    {
      secondsInZones = zones
    }
  }
  var facts: String {
    func n(_ v: Double) -> String { PersonalAnalysis.n(v) }
    var a = [String]()
    if let averageHR { a.append("平均心率 \(n(averageHR)) 次/分") }
    if let maxHR { a.append("最高心率 \(n(maxHR)) 次/分") }
    if let breaths { a.append("平均呼吸 \(n(breaths)) 次/分") }
    if let aerobic { a.append("有氧训练效果 \(n(aerobic))") }
    if let anaerobic { a.append("无氧训练效果 \(n(anaerobic))") }
    if let ascent { a.append("爬升 \(n(ascent)) m") }
    if let speed { a.append("均速 \(n(speed*3.6)) km/h") }
    if let watts { a.append("平均功率 \(n(watts)) W") }
    if let energy { a.append("本次运动热量 \(n(energy)) kcal") }
    if !secondsInZones.isEmpty {
      let values = secondsInZones.map { $0.map { n($0) } ?? "缺测" }.joined(separator: " / ")
      a.append("心率分区秒数（按文件顺序，不推断分区阈值） \(values)")
    }
    return a.joined(separator: "，")
  }
}

/// A nap can be corrected or removed by a more recent file from the device.
/// Keep the deletion marker so an older duplicate cannot revive the entry.
struct BandNap: Sendable {
  let start: Date
  let end: Date?
  let updated: Date
  let deleted: Bool
  let source: Int?
  var duration: Int? {
    guard !deleted, let end, end > start else { return nil }
    return Int(end.timeIntervalSince(start) / 60)
  }
  var sourceLabel: String {
    switch source {
    case 0: return "自动识别"
    case 1: return "设备手记"
    case 2: return "应用手记"
    default: return "来源未标注"
    }
  }
}

extension DayReview {
  static func hrvStatus(_ input: Double?) -> String? {
    guard let input else { return nil }
    return [1.0: "较差", 2.0: "偏低", 3.0: "不平衡", 4.0: "平衡"][input]
  }
  static func disruption(_ input: Double?) -> String? {
    guard let input else { return nil }
    return [0.0: "无", 1.0: "低", 2.0: "中", 3.0: "高"][input]
  }
  var napText: String? {
    guard !naps.isEmpty else { return nil }
    let items = naps.suffix(4).compactMap { nap -> String? in
      guard let end = nap.end, let minutes = nap.duration else { return nil }
      let span =
        window.display(nap.start, format: "HH:mm") + "–" + window.display(end, format: "HH:mm")
      return "\(span)（\(minutes)分钟，\(nap.sourceLabel)）"
    }
    return "小睡记录 \(naps.count) 次，" + items.joined(separator: "、")
  }
  var bandFacts: [String] {
    var output = [String]()
    func v(_ id: String) -> Double? { last[id]?.value }
    func n(_ value: Double) -> String { PersonalAnalysis.n(value) }
    var hrv = [String]()
    if let value = v("weeklyHRV") { hrv.append("夜间 RMSSD 的7日均值 \(n(value)) ms") }
    if let low = v("balancedHRVLow"), let high = v("balancedHRVHigh"), low <= high,
      last["balancedHRVLow"]?.date == last["balancedHRVHigh"]?.date
    {
      hrv.append("个人三周基线的平衡范围 \(n(low))–\(n(high)) ms")
    }
    if let status = Self.hrvStatus(v("hrvStatus")) { hrv.append("设备状态「\(status)」") }
    if let high = v("highHRV") { hrv.append("夜间 5 分钟 RMSSD 最高值 \(n(high)) ms") }
    if !hrv.isEmpty {
      output.append("手环 HRV  " + hrv.joined(separator: "，") + "。状态由手环提供，反映近期变化。")
    }
    if let r = v("dayRestingHR") {
      output.append("手环给出的当日静息心率 \(n(r)) 次/分。")
    }
    if let r = v("restingHR") {
      output.append("手环给出的 7 天静息 \(n(r)) 次/分，为最近七天的滚动平均值。")
    }
    if let d = v("disruptionSeverity"), let severity = Self.disruption(d) {
      output.append("手环整夜睡眠中断等级「\(severity)」。不能据此推断病因。")
    }
    if let s = v("skinWeekDelta") { output.append("手环给出的7日夜间平均皮温偏差 \(PersonalAnalysis.n(s,2)) °C。") }
    if let text = napText { output.append(text + "。") }
    return output
  }
}
