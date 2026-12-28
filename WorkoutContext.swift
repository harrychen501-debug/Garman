import Foundation

/// Non-diagnostic day context. All of the following depend on an explicit,
/// timestamped session. Absence of a session never implies resting.
enum WorkoutContext {
  typealias Event = DayReview.Activity
  typealias Point = DayReview.Reading

  private static func windows(_ event: Event) -> [(Date, Date)] {
    [
      (event.start.addingTimeInterval(-300), event.start), (event.start, event.end),
      (event.end, event.end.addingTimeInterval(300)),
      (event.end.addingTimeInterval(300), event.end.addingTimeInterval(600)),
    ]
  }
  static func drop(_ event: Event, in day: DayReview, now: Date) -> Double? {
    let last = event.end.addingTimeInterval(600)
    guard event.end.timeIntervalSince(event.start) >= 300, last <= now, last <= day.window.end,
      !day.activities.values.contains(where: {
        $0.start != event.start && $0.start < last && $0.end > event.end
      })
    else { return nil }
    let samples = day.track("heartRate").points.values
    let pre = samples.filter {
      $0.date >= event.end.addingTimeInterval(-300) && $0.date < event.end
    }
    let post = samples.filter { $0.date >= event.end.addingTimeInterval(300) && $0.date < last }
    guard pre.count >= 3, post.count >= 3,
      let a = PersonalAnalysis.average(pre), let b = PersonalAnalysis.average(post)
    else { return nil }
    return a - b
  }
  static func lines(_ book: ReviewArchive) -> [String] {
    var out = [String]()
    let today = book.today
    if today.activities.isEmpty { out.append("今天截至快照没有已完成的运动记录。") }
    for age in 0...1 {
      let day = book.day(age)
      let prefix = age == 0 ? "今日" : "昨日"
      let events = day.activities.values.sorted { $0.start < $1.start }
      if events.count > 3 { out.append(prefix + "共 \(events.count) 次，下列为最后3次。") }
      for event in events.suffix(3) {
        func hm(_ d: Date) -> String { day.window.display(d, format: "HH:mm") }
        var info = prefix + "已记录\(event.name) \(hm(event.start))–\(hm(event.end))"
        if let timer = event.timerSeconds { info += "，计时 \(timer/60) 分 \(timer%60) 秒" }
        if let metres = event.metres { info += "，\(PersonalAnalysis.n(metres/1000,2)) km" }
        out.append(info + "。")
        if !event.workout.facts.isEmpty { out.append(event.workout.facts + "。") }
        let bins = windows(event)
        for key in ["heartRate", "respiration"] {
          let data = day.track(key).points.values
          var covered = false
          let samples = bins.map { a, b -> String in
            let values = data.filter { $0.date >= a && $0.date < b }
            if !values.isEmpty { covered = true }
            let note = b > book.now || b > day.window.end || a < day.window.start ? "（时段不完整）" : ""
            return PersonalAnalysis.meanWithCount(values) + note
          }
          if covered {
            let metric = key == "heartRate" ? "心率" : "呼吸"
            out.append(
              metric + "均值（次/分，活动前5分、活动中、结束后0–5分、5–10分）" + samples.joined(separator: " → "))
          }
        }
        guard let sport = event.sport, sport != 0, let diff = drop(event, in: day, now: book.now)
        else { continue }
        var history = [Double]()
        let duration = event.end.timeIntervalSince(event.start)
        for back in (age + 1)...28 {
          let past = book.day(back)
          let same = past.activities.values.filter {
            $0.sport == sport
              && (0.75...1.25).contains($0.end.timeIntervalSince($0.start) / duration)
          }.sorted { $0.start < $1.start }
          let drops = same.compactMap { drop($0, in: past, now: book.now) }
          if let typical = PersonalBaseline.quantile(drops, 0.5) { history.append(typical) }
        }
        var text = "运动末5分钟均心率减去结束后第5–10分钟均心率 \(PersonalAnalysis.n(diff)) 次/分（正为下降，非标准心率恢复值）。"
        if history.count >= 3 {
          let med = PersonalBaseline.quantile(history, 0.5)
          text +=
            "近28天此前同类、时长相差不超过25%的 \(history.count) 个可比日期，中位数 \(PersonalAnalysis.n(med)) 次/分。强度和环境可能不同。"
        }
        out.append(text)
      }
    }
    return out
  }
}
