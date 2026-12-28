import Foundation

/// Observed data only. We do not attempt to estimate VO2 max, HR zones,
/// sleep duration, resting HR, or a proprietary recovery / strain score.
enum RecoveryContext {
  struct Night {
    var staged = 0
    var pulse = [Double]()
    var breathing = [Double]()
    var charges = [DayReview.Reading]()
    // Compare only samples coincident with sleep phases. The first and
    // last quarter-hour medians suppress single-sample edge artifacts.
    var chargeEndpoints: (start: Double, end: Double)? {
      guard charges.count >= 30, let begin = charges.map(\.date).min(),
        let end = charges.map(\.date).max(), end.timeIntervalSince(begin) >= 3600
      else { return nil }
      let first = charges.filter { $0.date.timeIntervalSince(begin) < 900 }
      let last = charges.filter { end.timeIntervalSince($0.date) < 900 }
      guard first.count >= 5, last.count >= 5,
        let base = PersonalBaseline.quantile(first.map(\.value), 0.5),
        let result = PersonalBaseline.quantile(last.map(\.value), 0.5)
      else { return nil }
      let sorted = charges.map(\.date).sorted()
      guard !zip(sorted, sorted.dropFirst()).contains(where: { $1.timeIntervalSince($0) > 1800 })
      else { return nil }
      return (base, result)
    }
    var charge: Double? { chargeEndpoints.map { $0.end - $0.start } }
  }
  static func night(endingOn day: DayReview, previous: DayReview) -> Night {
    var result = Night()
    // Measurements must coincide with a recorded sleep stage, not simply
    // occur at night. Limit the evaluation to the evening and next morning.
    for (period, evening) in [(previous, true), (day, false)] {
      let naps = period.naps
      let edge = period.window.end.addingTimeInterval(-6 * 3600)
      let noon = period.window.start.addingTimeInterval(12 * 3600)
      guard period.window.minutes == 1440 else { continue }
      for (minute, stage) in period.sleep where stage.value >= 2 && stage.value <= 4 {
        guard evening ? stage.date >= edge : stage.date < noon else { continue }
        guard
          !naps.contains(where: { $0.start <= stage.date && ($0.end ?? .distantPast) > stage.date })
        else { continue }
        result.staged += 1
        if let item = period.tracks["bodyBattery"]?.points[minute] { result.charges.append(item) }
        if let value = period.tracks["heartRate"]?.points[minute]?.value {
          result.pulse.append(value)
        }
        if let value = period.tracks["respiration"]?.points[minute]?.value {
          result.breathing.append(value)
        }
      }
    }
    return result
  }
  struct NapComparison {
    let at: Date
    let before: Double
    let after: Double
  }
  static func napComparisons(_ day: DayReview) -> [NapComparison] {
    let naps = day.naps
    guard !naps.isEmpty, let values = day.tracks["bodyBattery"]?.points.values else { return [] }
    return naps.suffix(4).compactMap { nap in
      guard let end = nap.end, end.timeIntervalSince(nap.start) >= 600 else { return nil }
      let start = nap.start.addingTimeInterval(-600)
      let finish = end.addingTimeInterval(600)
      guard day.window.contains(start), finish <= day.window.end,
        !naps.contains(where: {
          $0.start != nap.start && $0.start < finish && ($0.end ?? $0.start) > start
        }),
        !day.activities.values.contains(where: { $0.start < finish && $0.end > start })
      else { return nil }
      let a = values.filter { $0.date >= start && $0.date < nap.start }
      let b = values.filter { $0.date >= end && $0.date < finish }
      guard a.count >= 3, b.count >= 3,
        let before = PersonalBaseline.quantile(a.map(\.value), 0.5),
        let after = PersonalBaseline.quantile(b.map(\.value), 0.5)
      else { return nil }
      return NapComparison(at: nap.start, before: before, after: after)
    }
  }
  static func activityMinutes(_ day: DayReview, cutoff: Date) -> Int? {
    let records = day.activities.values.filter { $0.end <= cutoff }.sorted { $0.start < $1.start }
    guard !records.isEmpty,
      !zip(records, records.dropFirst()).contains(where: { $0.end > $1.start })
    else { return nil }
    let times = records.compactMap(\.timerSeconds)
    guard times.count == records.count else { return nil }
    return times.reduce(0, +) / 60
  }
  static func lines(_ book: ReviewArchive) -> [String] {
    let median = PersonalBaseline.quantile
    var output = [String]()
    let today = book.today
    let lastNight = night(endingOn: today, previous: book.yesterday)
    var pulse = PersonalBaseline()
    var breathing = PersonalBaseline()
    var charge = PersonalBaseline()
    for d in 1...28 {
      let night = night(endingOn: book.day(d), previous: book.day(d + 1))
      if let v = night.charge { charge.include(v, daysAgo: d) }
      if night.pulse.count >= 30, let v = median(night.pulse, 0.5) { pulse.include(v, daysAgo: d) }
      if night.breathing.count >= 30, let v = median(night.breathing, 0.5) {
        breathing.include(v, daysAgo: d)
      }
    }
    output.append("恢复背景  昨日18时至今日12时（截止快照），只取明确标记浅睡、深睡或快速眼动的同分钟样本。仅描述记录点，不推算实睡时长、睡眠效率或静息心率。")
    func summarize(_ name: String, _ values: [Double], _ baseline: PersonalBaseline) {
      guard values.count >= 30, let v = median(values, 0.5) else {
        output.append(name + "不足30个对应分钟，不做夜间比较。")
        return
      }
      let short = median(baseline.week, 0.5)
      let long = median(baseline.fourWeeks, 0.5)
      output.append(
        "\(name)本次中位数 \(PersonalAnalysis.n(v))（\(values.count) 个采样分钟），此前7夜 \(PersonalAnalysis.n(short))（\(baseline.week.count)夜），此前28夜 \(PersonalAnalysis.n(long))（\(baseline.fourWeeks.count)夜）。"
      )
    }
    if lastNight.staged > 0 {
      summarize("睡眠标记时心率(次/分)", lastNight.pulse, pulse)
      summarize("睡眠标记时呼吸(次/分)", lastNight.breathing, breathing)
    } else {
      output.append("未获得可用睡眠分期时间点。")
    }
    let yesterday = book.yesterday
    if let change = lastNight.charge {
      var detail =
        "睡眠分期内身体电量首尾15分钟中位数之差 " + DayReview.number(change, decimals: 1, signed: true) + "%。"
      if charge.fourWeeks.count >= 7, let typical = median(charge.fourWeeks, 0.5) {
        detail += "近28夜同口径中位数 " + DayReview.number(typical, decimals: 1, signed: true) + "%。"
      }
      output.append(detail + "不代表整晚完整充电量。")
    }
    for (name, day) in [("昨日", yesterday), ("今日", today)] {
      for pair in napComparisons(day) {
        let time = day.window.display(pair.at, format: "HH:mm")
        output.append(
          "\(name)\(time) 小睡前后各10分钟身体电量中位数 \(PersonalAnalysis.n(pair.before))% → \(PersonalAnalysis.n(pair.after))%。只说明时间顺序，不能确定原因。"
        )
      }
    }
    let elapsed = book.now.timeIntervalSince(today.window.start)
    if let minutes = activityMinutes(today, cutoff: book.now) {
      var prior = [Double]()
      for k in 1...28 {
        let day = book.day(k)
        if day.window.minutes == 1440, today.window.minutes == 1440,
          let t = activityMinutes(day, cutoff: day.window.start.addingTimeInterval(elapsed))
        {
          prior.append(Double(t))
        }
      }
      output.append(
        "截至快照，已上报的运动计时合计 \(minutes) 分钟。近28天同一时刻前有运动计时的 \(prior.count) 天，中位数 \(PersonalAnalysis.n(median(prior,0.5))) 分钟。无记录日排除，非全天总负荷。"
      )
    }
    if let minutes = activityMinutes(yesterday, cutoff: yesterday.window.end) {
      output.append("昨日已记录的运动计时 \(minutes) 分钟。")
    }
    // Compare nights following *documented* activity only. No log is
    // never taken to mean inactivity. Do not convert association to cause.
    var later = [Double]()
    var earlier = [Double]()
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = book.zone
    for age in 1...90 {
      let activity = book.day(age)
      guard let latest = activity.activities.values.map(\.end).max(),
        let hrv = book.day(age - 1).last["nightHRV"]?.value
      else { continue }
      if cal.component(.hour, from: latest) >= 19 || latest == activity.window.end {
        later.append(hrv)
      } else {
        earlier.append(hrv)
      }
    }
    if later.count >= 5, earlier.count >= 5 {
      output.append(
        "过去90天，最晚一条已记录运动在19时或以后结束，次日夜间HRV中位数 \(PersonalAnalysis.n(median(later,0.5))) ms（\(later.count)对）；更早结束 \(PersonalAnalysis.n(median(earlier,0.5))) ms（\(earlier.count)对）。只比较有运动和次日HRV记录的日期，未控制时长、强度与其他因素，仅相关。"
      )
    }
    return output
  }
}
