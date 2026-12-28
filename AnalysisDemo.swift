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
  func reply(to question: String, connected: Bool) -> String {
    let topic = question.uppercased()
    if topic.contains("HRV") || topic.contains("变异") || topic.contains("间隔") {
      if topic.contains("间隔") {
        return "心跳间隔是刚才两次心跳隔了多久。HRV 看最近一分钟里，每次间隔跟上一次差多少。比如连续三个间隔是 950、980、950 毫秒，这个例子里的 HRV 就是 30 毫秒。每来一次心跳，计算用的这一分钟也会跟着往前移。"
      }
      if !["昨晚","昨天","夜间","睡眠","睡觉","一晚","夜里","7天","7 天","七天"].contains(where:topic.contains) {
        guard connected, let value = variability.value else { return "现在没有实时 HRV。" }
        let ms = DayReview.number(value.value) + " ms"
        if self == .moving { return "走动时心跳加快，间隔往往更整齐，HRV 暂时下降很常见。你现在是 " + ms + "，适合和上次走路时比。" }
        let context = self == .change ? "你今早走动很少，心跳却比平常快。昨晚睡得也比平时差，可能还没缓过来。" : "你这会儿走动很少，心率和呼吸都接近平常。"
        return context + "最近一分钟的 HRV 是 " + ms + "。同样安静时，HRV 在你平常范围里偏高，通常说明身体比较放松。"
      }
      return self == .change
        ? "你昨晚恢复得比平时差一些。夜间 HRV 从 48 ms 降到 35 ms，今天一早的静息心率也比平时高。"
        : "昨晚的 HRV 跟你平时差不多，和前一晚只差 1 ms，今早的静息心率也很接近平常。"
    }
    if topic.contains("睡") {
      return self == .change ? "昨晚睡得比平时差一些。除了睡眠总分下降，你睡着时的心跳也比平时快。" : "昨晚睡得跟平时差不多，睡眠总分 80%，夜间 HRV 也接近平常。"
    }
    if !connected { return "手环已断开，当前没有实时读数。" }
    if self == .missing { return "当前缺测，最近一组心率和呼吸记录在 09:40。" }
    if topic.contains("步") || topic.contains("活动") || topic.contains("运动") {
      return self == .moving ? "09:32 到 09:45，你多走了 698 步，心率和呼吸也在这段时间一起上升。" : "截至 09:45，你今天累计走了 \(values[6]) 步。"
    }
    if topic.contains("氧") { return "这会儿血氧跟你过去几周早上差不多，现在是 \(values[3])%。" }
    if topic.contains("呼吸") { return (self == .moving ? "刚才走动时，呼吸和心率一起加快。" : self == .change ? "这会儿走动很少，呼吸和心率却都比平常这个时间快。" : "呼吸和你平常早上差不多，现在是 15.2 brpm。") }
    if topic.contains("电量") {
      if topic.contains("算") { return "手环根据心跳间隔的变化、身体压力、睡眠和活动来估算还剩多少精力。走动多时通常会消耗，安静休息时也可能慢慢补回来。" }
      if self == .change { return "早上还没怎么走动，电量就只剩 23%，比你平常这个时间低得多。昨晚睡得也比平时差，今天可以把费力的事往后放。" }
      return self == .moving ? "刚才走动时，电量从 79% 降到 62%，大部分消耗集中在最后几分钟。" : "你早上走的路比平时多，电量还有 76%，跟平常这个时间差不多。"
    }
    if topic.contains("压力") {
      return values[5].isEmpty ? "当前没有压力读数。" : (self == .change ? "你走动很少，身体压力却比平常这个时间高，心跳也更快。" : "今天早上身体压力是 28%，和往常差不多。")
    }
    if topic.contains("心率") || topic.contains("心跳") {
      if topic.contains("静息") { return self == .change ? "今天的静息心率为 63 bpm。" : "今天的静息心率为 55 bpm。" }
      return (self == .moving ? "刚才走动时，心率升到 124 bpm，呼吸也加快了，最后五分钟最明显。" : self == .change ? "最近走动很少，心率却有 88 bpm，比平时快，今天的静息心率也偏高。" : "现在心率 72 bpm。最近走动很少，心率和呼吸都跟平常这个时间差不多。")
    }
    return "演示数据支持询问心率、睡眠、HRV、步数、压力、血氧、呼吸和身体电量。"
  }

  func answer(connected: Bool) -> String {
    // Each scene has a different morning but shares yesterday's two walks
    // and the same 56 complete days in simulatedRecords(connected:).
    let prefix = connected ? "" : "断开前的记录\\n\\n"
    switch self {
    case .resting:
      return prefix + "你早上走得比平时多，最近一刻钟却只增加了几十步。心率和呼吸都在你平时这个时间的范围。如果你刚走完一段路坐下来，身体已经慢下来了，按原计划安排上午就好。"
    case .moving:
      return prefix + "你这会儿很像在走路。十三分钟多了 698 步，心率和呼吸一起加快，变化主要集中在最后五分钟。\\n\\n如果你正赶路，快到目的地时放慢脚步，留几分钟缓和。"
    case .change:
      return prefix + "你这会儿走动很少，心率却高于平时。更值得留意的是，这个变化昨晚就有了线索。\\n\\n夜间 HRV 从 48 ms 降到 35 ms，今天的静息心率比过去四周的中位数高 9 bpm。两项变化加在一起，今天早晨的恢复表现比平时弱一些。\\n\\n如果你今天原本打算快走，开头几分钟先用能轻松说话的速度走。"
    case .missing:
      return prefix + "九点半前你已经走了不少路。随后有记录的九分钟里，平均心率约为 73 bpm，和你平常这个时间接近。"
    }
  }
}

// Standalone history showcase. Its synthetic observations never enter a real
// archive or the sparse example used to exercise gaps and unknown readings.
extension InstrumentDemo {
  static func fullHistory() -> ReviewArchive {
    var book = ReviewArchive(now: time, zone: zone)
    let sample = DayReview.example
    for (key, track) in sample.tracks {
      for item in track.points.values {
        book.add(key, at: item.date, value: item.value, recovered: item.recovered)
      }
    }
    for (key, r) in sample.last { book.add(key, at: r.date, value: r.value, recovered: r.recovered) }
    for r in sample.sleep.values { book.add("stage", at: r.date, value: r.value, recovered: true) }
    for activity in sample.activities.values { book.add(activity) }
    for nap in sample.naps { book.add(nap) }
    var recentHeart = [Double](), recentHRV = [Double](), recentTemp = [Double]()
    for age in (1...62).reversed() {
      let n = Double(56-age)
      let rest = 0.65 * sin(n*0.57) + 0.35 * cos(n*1.57)
      let load = 0.62 * cos(n*0.89) + 0.38 * sin(n*1.16)
      let heart = age == 1 ? 55.0 : (56 - 3*rest + load).rounded()
      let hrv = age == 1 ? 48.0 : 49 + 7*rest - 2*load
      let temp = age == 1 ? -0.35 : -0.08 + 0.28*load - 0.1*rest
      recentHeart.append(heart)
      recentHRV.append(hrv)
      recentTemp.append(temp)
      guard age <= 56 else { continue }
      func avg(_ history: [Double]) -> Double { history.suffix(7).reduce(0,+)/7 }
      let day = book.day(age).window.start
      func tick(_ m: Int) -> Date { day.addingTimeInterval(Double(m*60)) }
      func record(_ key: String, _ m: Int, _ value: Double, _ file: Bool = true) {
        book.add(key, at: tick(m), value: value, recovered: file)
      }
      let vo2 = age == 1 ? 40.4 : 39.1 + 0.026*n + 0.32*rest
      if let estimate = FitnessSample(at: tick(1070), vo2: (vo2*10).rounded()/10,
        source: .init(sport: 11, category: 0, calibrated: 1, heart: 0, speed: 1)) {
        book.add(estimate)
      }
      let active = age == 1 ? 97.0 : (85 + 28*load).rounded()
      let readiness = age == 1 ? 79.0 : (74 + 15*rest - 5*load).rounded()
      for m in stride(from: 0, through: 1430, by: age == 1 ? 10 : 65) {
        let progress = min(1, max(0, Double(m-390)/1010))
        let walk1 = min(1, max(0, Double(m-728)/19))
        let walk2 = min(1, max(0, Double(m-1032)/38))
        record("activeTime", m, (active*(0.46*progress+0.18*walk1+0.36*walk2)).rounded(), false)
        record("trainingReadiness", m, readiness+round(4*sin(Double(m)/250)), false)
      }
      record("restingHR", 530, avg(recentHeart).rounded())
      record("weeklyHRV", 530, avg(recentHRV))
      record("skinWeekDelta", 530, avg(recentTemp))
      if age == 1 {
        record("bodyBattery", 540, 80, false)
        record("bodyBattery", 1080, 68, false)
        continue
      }
      let awakenings = (2.5 - 2*rest + 0.5*load).rounded()
      let countRating = (93-5*awakenings).rounded()
      let timeRating = (87+7*rest-5*load).rounded()
      let nightData: [(String,Double)] = [
        ("sleepScore",round(82+9*rest)), ("sleepQuality",round(83+8*rest-3*load)),
        ("sleepRecovery",round(79+12*rest-3*load)), ("sleepNeed",round(478+19*load-9*rest)),
        ("nightHRV",hrv),("dayRestingHR",heart),("skinDelta",temp),
        ("highHRV",hrv+16+4*load),("balancedHRVLow",43+round(2*sin(n/7))),
        ("balancedHRVHigh",57+round(2*cos(n/8))),("hrvStatus",age%13==0 ? 3:4),
        ("disruptionSeverity",min(3,round(awakenings/2))),("awakenings",awakenings),
        ("sleepStress",18-7*rest+3*load),("sleepDurationScore",round(79+11*rest+2*load)),
        ("deepSleepScore",round(82+9*rest-6*load)),("lightSleepScore",round(81+8*load)),
        ("remSleepScore",round(83+5*rest+6*load)),("combinedAwakeScore",round((countRating+timeRating)/2)),
        ("awakeTimeScore",timeRating),("awakeningsCountScore",countRating),
        ("sleepRestlessnessScore",round(78+10*rest-4*load)),("interruptionsScore",round(80+10*rest))
      ]
      for (key,value) in nightData { record(key, 500, value) }
      let end = 423 + Int(rest*38)
      let low = 32-6*load
      let high = 82+9*rest
      for m in stride(from: 0, to: end, by: 3) {
        let cycle = m%92
        record("stage",m,cycle < 21 ? 3 : cycle > 70 ? 4 : 2)
        record("heartRate",m,heart+2+round(2*sin(Double(m)/11)))
        record("respiration",m,13.0-0.35*rest+0.25*cos(Double(m)/19))
        record("bodyBattery",m,round(low+(high-low)*Double(m)/Double(end)))
      }
      for m in stride(from: 480, through: 1420, by: 6) {
        let t = Double(m-480)/940
        let rate = (75+4*load+5*sin(18*t+n)).rounded()
        record("heartRate",m,rate,false)
        record("hrv",m,round(60000/rate),false)
        record("respiration",m,15.3+load+0.4*sin(17*t),false)
        record("spo2",m,round(97.6+rest+0.6*cos(15*t)),false)
        record("stress",m,round(30-8*rest+6*load+6*cos(13*t)),false)
        record("bodyBattery",m,round(high-4-t*(47+12*load)),false)
      }
      record("steps",1437,round(9700+2500*load+1100*rest),false)
      record("calories",1437,round(1950+260*load),false)
      record("vigorousMinutes",1410,round(15+8*load))
      let minutes=38+Int((6*load).rounded())
      let finish=1032+minutes
      book.add(.init(start:tick(1032),end:tick(finish),sport:11,timerSeconds:minutes*60,metres:Double(minutes)*72))
      for m in -5..<10 {
        let bpm = m < 0 ? 108+round(5*load) : 80-round(3*rest)+max(0,Double(5-m)*5)
        record("heartRate",finish+m,bpm,false)
      }
      book.add(BandNap(start:tick(793),end:tick(815+Int(8*load)),updated:tick(825),deleted:false,source:0))
    }
    return book
  }
}
