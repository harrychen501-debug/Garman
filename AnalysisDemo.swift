import Foundation

extension InstrumentDemo {
  static let time = ISO8601DateFormatter().date(from: "2026-12-28T09:45:18+08:00")!
  static let zone = TimeZone(secondsFromGMT: 28800)!
  // A reproducible local example with missed periods and a matched history.
  func simulatedRecords(connected: Bool) -> (ReviewArchive, LiveSnapshot) {
    let now = Self.time
    let start = DayReview.example.window.end
    var archive = ReviewArchive(now: now, zone: Self.zone)
    func tick(_ day: Int, _ minute: Int) -> Date {
      start.addingTimeInterval(Double(minute * 60 - day * 86400))
    }
    for age in 2...43 where age % 8 != 0 {
      let v = sin(Double(age) * 1.9)
      for m in 570..<585 {
        let t = Double(m) * 0.74
        let hr = (72 + v * 4 + 2 * cos(t)).rounded()
        for (id, val) in [
          ("heartRate", hr), ("respiration", 15 + v + 0.3 * cos(t)), ("hrv", round(60000 / hr)),
          ("spo2", 97 + v.rounded()), ("stress", 30 + round(7 * v)),
          ("bodyBattery", 78 + round(v * 8)),
        ] {
          archive.add(id, at: tick(age, m), value: val, recovered: age % 3 == 0 && id != "hrv")
        }
      }
      archive.add("steps", at: tick(age, 583), value: 5500 + round(v * 1700), recovered: false)
      let evening = age % 3 == 0
      let minute = evening ? 1160 : 940
      archive.add(
        .init(
          start: tick(age, minute), end: tick(age, minute + 25), sport: 11, timerSeconds: 1440,
          metres: 1690))
      for (id, val) in [
        ("dayRestingHR", 54 + round(v * 2)), ("nightHRV", 50 + v * 3 - (age % 3 == 2 ? 3 : 0)),
        ("skinDelta", v * 0.22), ("sleepScore", 82 + round(6 * v)), ("sleepNeed", 480.0),
      ] {
        archive.add(id, at: tick(age, 420), value: val, recovered: true)
      }
      if age <= 28 {
        for minute in 120..<200 {
          archive.add("stage", at: tick(age, minute), value: 2, recovered: true)
          archive.add("heartRate", at: tick(age, minute), value: 56 + round(2 * v), recovered: true)
          archive.add("respiration", at: tick(age, minute), value: 13 + v * 0.4, recovered: true)
        }
      }
    }
    // An independent 56-day synthetic fixture for paired comparisons.
    for age in 2...56 where age % 4 == 0 || age % 7 == 1 {
      let shift = sin(Double(age) * 0.85)
      let recent = age <= 28
      let t = tick(age, 1060)
      let vo2 = ((recent ? 40.4 : 39.3) + shift * 0.5)
      if let reading = FitnessSample(
        at: t, vo2: (vo2 * 10).rounded() / 10,
        source: .init(sport: 11, category: 0, calibrated: 1, heart: 0, speed: 1))
      {
        archive.add(reading)
      }
      archive.add("bodyBattery", at: tick(age, 540), value: round(80 + shift * 5), recovered: true)
      archive.add(
        "bodyBattery", at: tick(age, 1080), value: round((recent ? 42 : 38) + shift * 4),
        recovered: true)
      // Replace the sample day's existing activity with a recorded walk.
      let minute = age % 3 == 0 ? 1160 : 940
      var workout = BandWorkout()
      workout.averageHR = (recent ? 103.0 : 106.0) + round(shift * 3)
      archive.add(
        .init(
          start: tick(age, minute), end: tick(age, minute + 38), sport: 11, timerSeconds: 2240,
          metres: 2760, workout: workout))
      for k in 33..<48 {
        let bpm = k < 38 ? 111.0 : Double(recent ? 80 : 83) + max(0, Double(43 - k) * 5)
        archive.add(
          "heartRate", at: tick(age, minute + k), value: bpm + round(shift * 2), recovered: true)
      }
    }
    for age in 29...56 where age % 8 != 0 {
      for m in 120..<171 {
        let stamp = tick(age, m)
        archive.add("stage", at: stamp, value: 2, recovered: true)
        archive.add(
          "respiration", at: stamp, value: 13.2 + 0.35 * cos(Double(age)), recovered: true)
        archive.add(
          "heartRate", at: stamp, value: 58 + round(3 * sin(Double(age))), recovered: true)
      }
    }
    // Same archive for the static board and the summary. Infrequent
    // counters keep their last observation, never a sum.
    for age in 2...56 where age % 8 != 0 {
      let sway = sin(Double(age) * 0.72)
      for hour in 0..<24 where hour != 9 && hour != 18 && hour != 19 {
        let when = tick(age, hour * 60 + 21)
        let night = hour < 7
        let wave = sin(Double(hour + age) * 0.63)
        let heart = (night ? 56.0 : 73.0) + 3 * sway + wave * 4
        let samples: [(String, Double)] = [
          ("heartRate", heart.rounded()), ("hrv", round(60000 / heart)),
          ("respiration", (night ? 13.4 : 15.5) + sway * 0.35 + wave * 0.35),
          ("spo2", 97 + round(wave + sway * 0.55)),
          ("stress", round((night ? 15 : 37) + 6 * sway + wave * 3)),
          ("bodyBattery", round(80 - Double(hour) * 1.9 + 6 * sway)),
        ]
        for (key, value) in samples { archive.add(key, at: when, value: value, recovered: false) }
      }
      if age % 5 != 0 {
        archive.add(
          "vigorousMinutes", at: tick(age, 1400), value: round(13 + 6 * sway), recovered: true)
      }
      if age % 3 == 1 {
        let nap = 815 + Int(12 * sway)
        archive.add(
          BandNap(
            start: tick(age, 784), end: tick(age, nap), updated: tick(age, nap + 1), deleted: false,
            source: 0))
      }
      let period = Double(age)
      let counters: [(String, Double)] = [
        ("steps", 9200 + 1800 * sway + 1200 * cos(period * 0.12)), ("calories", 1910 + 140 * sway),
        ("intensityMinutes", 42 + 18 * sway + 5 * cos(period)),
        ("floors", 8 + 4 * cos(period * 1.2)),
      ]
      for (key, value) in counters {
        archive.add(key, at: tick(age, 1437), value: round(value), recovered: false)
      }
      if age > 43 {
        for (key, value) in [
          ("sleepScore", 84 + round(7 * sway)), ("sleepNeed", 484 + round(15 * sway)),
          ("skinDelta", sway * 0.23),
          ("dayRestingHR", 56 + round(2 * sway)), ("nightHRV", 47 + 4 * sway),
        ] {
          archive.add(key, at: tick(age, 423), value: value, recovered: true)
        }
      }
      archive.add(
        "disruptionSeverity", at: tick(age, 411),
        value: Double(age % 6 == 0 ? 2 : age % 3 == 0 ? 1 : 0), recovered: true)
    }
    if let oxygen = FitnessSample(
      at: tick(1, 1070), vo2: 40.4,
      source: .init(sport: 11, category: 0, calibrated: 1, heart: 0, speed: 1))
    {
      archive.add(oxygen)
    }
    let y = DayReview.example
    for (id, track) in y.tracks {
      for r in track.points.values {
        archive.add(id, at: r.date, value: r.value, recovered: r.recovered)
      }
    }
    for (id, r) in y.last { archive.add(id, at: r.date, value: r.value, recovered: r.recovered) }
    for r in y.sleep.values { archive.add("stage", at: r.date, value: r.value, recovered: true) }
    for s in y.activities.values { archive.add(s) }
    for nap in y.naps { archive.add(nap) }
    for minute in 0..<390 where !(178..<195).contains(minute) {
      let stamp = tick(0, minute)
      let shift = sin(Double(minute) / 18)
      let lessRested = self == .change
      archive.add("stage", at: stamp, value: minute % 90 < 30 ? 3 : 2, recovered: true)
      archive.add(
        "heartRate", at: stamp, value: round((lessRested ? 64 : 57) + shift * 3), recovered: true)
      archive.add(
        "respiration", at: stamp, value: (lessRested ? 15.1 : 13.2) + shift, recovered: true)
    }
    for (id, val) in [
      ("nightHRV", 47.0), ("sleepScore", 80.0), ("skinDelta", 0.08), ("sleepNeed", 486.0),
      ("dayRestingHR", 55.0),
      ("weeklyHRV", 48.2), ("highHRV", 61.0), ("balancedHRVLow", 44.0), ("balancedHRVHigh", 57.0),
      ("hrvStatus", 4.0), ("skinWeekDelta", -0.06), ("disruptionSeverity", 0.0),
    ] {
      archive.add(id, at: tick(0, 401), value: val, recovered: true)
    }
    if self == .change {
      let facts: [(String, Double)] = [
        ("nightHRV", 35), ("sleepScore", 61), ("dayRestingHR", 63),
        ("skinDelta", 0.48), ("weeklyHRV", 46.4), ("highHRV", 49), ("disruptionSeverity", 2),
      ]
      for (id, val) in facts { archive.add(id, at: tick(0, 402), value: val, recovered: true) }
    }
    for m in 550..<570 {
      let t = tick(0, m)
      archive.add(
        "heartRate", at: t, value: Double(m % 3 + (self == .change ? 86 : 71)), recovered: false)
      archive.add("respiration", at: t, value: self == .change ? 17.1 : 15, recovered: false)
    }
    for i in 0..<6 {
      for (col, value) in plot(i) {
        let stamp = now.addingTimeInterval(-900 + Double(col) * 900 / 81)
        let backfill = (42...57).contains(col)
        if backfill && i == 2 { continue }
        archive.add(Instrument.ids[i], at: stamp, value: value, recovered: backfill)
      }
    }
    archive.add(
      "steps", at: tick(0, 572), value: self == .moving ? 6210 : self == .change ? 1150 : 6790,
      recovered: false)
    var live = LiveSnapshot(connected: connected, variability: connected ? variability.value : nil)
    for (i, text) in values.enumerated() {
      guard let value = Double(text) else { continue }
      let id = Instrument.ids[i]
      archive.add(id, at: now, value: value, recovered: false)
      if connected {
        live.values[id] = DayReview.Reading(date: now, value: value, recovered: false)
      }
    }
    return (archive, live)
  }
  func evidence(connected: Bool, instructions: String) -> AnalysisPacket {
    let (archive, live) = simulatedRecords(connected: connected)
    return PersonalAnalysis.make(archive, live: live, instructions: instructions)
  }
  func answer(connected: Bool) -> String {
    if !connected { return "手环已断开。重新连接后，再看你当前的心率和呼吸。" }
    switch self {
    case .resting:
      return """
        你今早的心率和呼吸跟平时差不多。昨晚 HRV 略低，但这几晚没有持续下降。
        你可以照常安排。明早再看一次，如果 HRV 继续下降、醒来还觉得累，就把费力的事往后放。
        """
    case .moving:
      return """
        你的心率从 71 升到 110 bpm，呼吸也加快了。这段时间你步数增加了 698 steps，变化很可能和走动有关。
        停下后休息 5 min，看心率和呼吸是否一起回落。
        """
    case .change:
      return """
        你昨晚的 HRV 降到 35 ms，静息心率也比平时高了 9 bpm。两项一起变化，你可能还没休息好。
        你这周的 HRV 仍然平稳。今天把需要专注的事分段做，明早再看静息心率有没有回落。
        """
    case .missing:
      return """
        你最近一次心率记录在 09:40，之后缺测。检查手环是否贴合，等读数恢复后再看。
        """
    }
  }
}
