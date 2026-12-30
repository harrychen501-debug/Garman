import Foundation

/// Observed data only. We do not attempt to estimate VO2 max, HR zones,
/// sleep duration, resting HR, or a proprietary recovery / strain score.
enum RecoveryContext {
  struct Night {
    var staged = 0
    var stages = [DayReview.Reading]()
    var record:RecordedSleep?
    var bounds:(start:Date,end:Date)? {
      if let record {return (record.start,record.end)}
      let times=stages.filter{$0.value>=2}.map(\.date)
      guard let start=times.min(),let end=times.max(),start<end else{return nil}
      return (start,end)
    }
    // These are the boundaries of the recorded sleep stages. Never infer a
    // bedtime from a clock, heart rate, battery level or a previous score.
    func recordedPeriod(in window: ReviewWindow) -> String? {
      guard let (first,last)=bounds,first<last,window.contains(last) else{return nil}
      if record==nil {
        let ordered=stages.sorted{$0.date<$1.date}
        guard !zip(ordered,ordered.dropFirst()).contains(where:{
          $1.date > first && $0.date < last && $1.date.timeIntervalSince($0.date) > 1800
        }) else{return nil}
      }
      let start = window.display(first,format:"MM/dd HH:mm")
      let same = window.contains(first)
      let end = window.display(last,format:same ? "HH:mm":"MM/dd HH:mm")
      return start + "–" + end
    }
    // A minute with no stage is unknown. Do not count gaps as sleep.
    // Use elapsed intervals (not an inclusive sample count) to match the
    // endpoints shown in the header, including the night a clock changes.
    var stageMinutes:(asleep:Int,awake:Int,deep:Int,rem:Int,unknown:Int)? {
      if let record {return record.totals}
      let ordered=stages.sorted{$0.date<$1.date}
      guard let first=ordered.firstIndex(where:{$0.value>=2}),
            let last=ordered.lastIndex(where:{$0.value>=2}),first<last else{return nil}
      var sleep=0.0,awake=0.0,deep=0.0,rem=0.0
      for i in first..<last {
        let dt=ordered[i+1].date.timeIntervalSince(ordered[i].date)
        guard dt>0,dt<=90 else{return nil}
        switch ordered[i].value {
        case 1:awake+=dt
        case 2:sleep+=dt
        case 4:sleep+=dt;rem+=dt
        case 3:sleep+=dt;deep+=dt
        default:return nil
        }
      }
      let total=Int(((sleep+awake)/60).rounded()),asleep=Int((sleep/60).rounded())
      guard asleep>=30 else{return nil}
      return (asleep,total-asleep,Int((deep/60).rounded()),Int((rem/60).rounded()),0)
    }

    var pulse = [Double]()
    var breathing = [Double]()
    var charges = [DayReview.Reading]()
    // CIRQA can send battery changes only, not one sample each minute.
    // Retain the real reading times and never extrapolate across a missing edge.
    var measuredPower:(start:DayReview.Reading,end:DayReview.Reading)?
    // For older minute streams compare only coincident samples. The first and
    // last quarter-hour medians suppress single-sample edge artifacts.
    var chargeEndpoints: (start: Double, end: Double)? {
      if record != nil {return measuredPower.map{($0.start.value,$0.end.value)}}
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
    if let record=day.recordedSleep {
      result.record=record
      result.staged=record.totals?.asleep ?? 0
      var power=[DayReview.Reading]()
      for period in [previous,day] {
        let naps=period.naps
        func asleep(_ point:DayReview.Reading)->Bool {
          (record.level(at:point.date) ?? 0)>=2 &&
          !naps.contains(where:{$0.start<=point.date && ($0.end ?? .distantPast)>point.date})
        }
        for p in period.track("heartRate").points.values where asleep(p) {result.pulse.append(p.value)}
        for p in period.track("respiration").points.values where asleep(p) {result.breathing.append(p.value)}
        for p in period.track("bodyBattery").points.values where p.date<=record.end &&
            p.date.timeIntervalSince(record.start) >= -300 {
          power.append(p)
        }
      }
      let nearStart=power.filter{$0.date.timeIntervalSince(record.start)<=900}
      func distance(_ p:DayReview.Reading)->(TimeInterval,Date) {
        (abs(p.date.timeIntervalSince(record.start)),p.date)
      }
      if record.end.timeIntervalSince(record.start)>=3600,
         let start=nearStart.min(by:{distance($0)<distance($1)}),
         let end=power.max(by:{$0.date<$1.date}),record.end.timeIntervalSince(end.date)<=900,start.date<end.date {
        result.measuredPower=(start,end)
      }
      return result
    }
    // Measurements must coincide with a recorded sleep stage, not simply
    // occur at night. Limit the evaluation to the evening and next morning.
    for (period, evening) in [(previous, true), (day, false)] {
      let naps = period.naps
      var calendar = Calendar(identifier:.gregorian)
      calendar.timeZone = period.window.zone
      for (minute, stage) in period.sleep where (1...4).contains(stage.value) {
        let hour = calendar.component(.hour, from:stage.date)
        guard evening ? hour >= 18 : hour < 12 else { continue }
        guard
          !naps.contains(where: { $0.start <= stage.date && ($0.end ?? .distantPast) > stage.date })
        else { continue }
        result.stages.append(stage)
        guard stage.value >= 2 else { continue }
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
    // A late evening sample alone is not the next morning's sleep.
    guard result.stages.contains(where: { day.window.contains($0.date) && $0.value >= 2 })
    else { return Night() }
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
  /// A measured change in the morning is useful even when no staged sleep file
  /// has arrived. The window is civil midnight to noon, not an inferred bedtime.
  struct Morning {
    let score: Double?
    let span: (start: DayReview.Reading, end: DayReview.Reading)?
    let date: String
    let period: String
    let heartMinutes: Int
    let pulse: Double?
    var summary: String {
      var text = "今晨 " + date + " "
      if score == nil { text += "本机还没收到今天的睡眠总分。" }
      if let span {
        text += period + " 身体电量从 " + DayReview.number(span.start.value) + "% 到 " + DayReview.number(span.end.value) + "%。"
        if let pulse {
          text += "同一时段有 " + String(heartMinutes) + " 个心率采样分钟，中位数 " + DayReview.number(pulse) + " bpm。"
        }
        text += "这是有实测数据的早间时段，不当作入睡和起床时间，不用电量换算睡眠评分。"
      }
      return text
    }
  }
  static func morning(_ book: ReviewArchive) -> Morning {
    let today = book.today, window = today.window
    var calendar = Calendar(identifier:.gregorian)
    calendar.timeZone = window.zone
    let noon = calendar.date(bySettingHour:12, minute:0, second:0, of:window.start) ?? window.end
    let energy = today.track("bodyBattery").points.values
      .filter { $0.date < noon && $0.date <= book.now && (0...100).contains($0.value) }
      .sorted { $0.date < $1.date }
    var best: (start: DayReview.Reading, end: DayReview.Reading)?
    var period = "", count = 0
    var longest = 0.0
    var origin = 0
    for (i,value) in energy.enumerated() {
      if i > 0 && value.date.timeIntervalSince(energy[i-1].date) > 2700 {origin = i}
      let duration = value.date.timeIntervalSince(energy[origin].date)
      if duration >= 3600, i-origin >= 3, duration >= longest {
        best=(energy[origin],value);longest=duration
      }
    }
    var pulse: Double?
    if let best {
      let format = window.minutes == 1440 ? "HH:mm" : "HH:mm Z"
      period = window.display(best.start.date,format:format) + "–" + window.display(best.end.date,format:format)
      let samples = today.track("heartRate").points.values
        .filter { best.start.date <= $0.date && $0.date <= best.end.date }.map(\.value)
      count=samples.count
      if count >= 30 && Double(count)*60 >= 0.75*longest {pulse = PersonalBaseline.quantile(samples,0.5)}
    }
    return Morning(score:today.last["sleepScore"]?.value,span:best,
                   date:window.display(window.start,format:"MM/dd"),period:period,
                   heartMinutes:count,pulse:pulse)
  }

  static func lines(_ book: ReviewArchive) -> [String] {
    let median = PersonalBaseline.quantile
    var output = [String]()
    let today = book.today
    let lastNight = night(endingOn: today, previous: book.yesterday)
    let latest = morning(book)
    // A dated score already appears once in the daily sleep fields below.
    if let interval = lastNight.recordedPeriod(in:today.window) {
      output.append("同一觉的睡眠阶段记录时间 " + interval + "。只写记录时段，中间可能有清醒。")
      if let duration=lastNight.stageMinutes {
        let gap=duration.unknown>0 ? "，另有"+String(duration.unknown)+"分钟未测出睡眠阶段，未计入睡眠或清醒":""
        output.append("各阶段累计睡眠"+String(duration.asleep)+"分钟，深睡"+String(duration.deep)+"分钟，快速眼动"+String(duration.rem)+"分钟，中途清醒"+String(duration.awake)+"分钟"+gap+"。")
      }
    } else if let observed=book.observedSleep,observed.confirmed {
      output.append(observed.summary(book.zone))
    } else if latest.span != nil && lastNight.staged == 0 {
      output.append(latest.summary)
    }
    var pulse = PersonalBaseline()
    var breathing = PersonalBaseline()
    var charge = PersonalBaseline()
    for d in 1...28 {
      let night = night(endingOn: book.day(d), previous: book.day(d + 1))
      if (night.record == nil) == (lastNight.record == nil),let v = night.charge { charge.include(v, daysAgo: d) }
      if night.pulse.count >= 30, let v = median(night.pulse, 0.5) { pulse.include(v, daysAgo: d) }
      if night.breathing.count >= 30, let v = median(night.breathing, 0.5) {
        breathing.include(v, daysAgo: d)
      }
    }
    output.append("恢复背景  睡眠心率和呼吸只取手环标记浅睡、深睡或快速眼动时的样本。仅描述记录点，不推算实睡时长、睡眠效率或静息心率。")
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
      output.append("未获得可用睡眠阶段时间点。")
    }
    let yesterday = book.yesterday
    if let change = lastNight.charge {
      let kind=lastNight.measuredPower.map{ pair in
        "睡眠起止附近的身体电量变化（"+today.window.display(pair.start.date,format:"HH:mm")+"–"+today.window.display(pair.end.date,format:"HH:mm")+"）"
      } ?? "睡眠阶段内身体电量首尾15分钟中位数之差 "
      var detail=kind + DayReview.number(change, decimals: 1, signed: true) + "%。"
      if charge.fourWeeks.count >= 7, let typical = median(charge.fourWeeks, 0.5) {
        detail += "近28夜同口径中位数 " + DayReview.number(typical, decimals: 1, signed: true) + "%。"
      }
      output.append(detail)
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
