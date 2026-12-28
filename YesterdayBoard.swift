import Foundation

/// All rows share the same two time axes. A daily value is never stretched
/// into 24 hours of invented observations. The view has no selectable charts.
struct YesterdayBoard: Sendable {
  static let baseHeight = 493
  static let footerHeight = 25
  static func height(extra: [Int]) -> Int { baseHeight + 20 * extra.count }
  static let liveStart = 83
  static let dayX = 126, dayWidth = 99, weekX = 241, weekWidth = 96
  static let compactStart = 331
  static let detailPitch = 22
  static let demo = YesterdayBoard(InstrumentDemo.resting.simulatedRecords(connected: true).0)
  struct Spot: Sendable, Codable {
    let x: Int, y: Int, w: Int, h: Int
    let texts: [String]
    func hit(_ a: Int, _ b: Int) -> String? {
      guard (x..<x + w).contains(a), (y..<y + h).contains(b) else { return nil }
      let i = Int((Double(a - x) * Double(texts.count - 1) / Double(w - 1)).rounded())
      return texts[i]
    }
  }
  let panel: Instrument
  let spots: [Spot]
  let words: [String]
  func hit(x: Int, y: Int) -> String? {
    for spot in spots { if let line = spot.hit(x, y) { return line } }
    return nil
  }
  static func readout(_ text: String) -> Instrument {
    var bar = Instrument(24)
    bar.label(text, 15, 6, 9, Instrument.width(text) > 270 ? 8 : 10)
    return bar
  }

  init(_ archive: ReviewArchive, extra: [Int] = [], notice: String? = nil) {
    let day = archive.yesterday
    let days = (1...56).reversed().map { archive.day($0) }
    let dates = DateFormatter()
    dates.locale = Locale(identifier: "en_US_POSIX")
    dates.calendar = Calendar(identifier: .gregorian)
    dates.timeZone = day.window.zone
    dates.dateFormat = "MM/dd"
    let labels = days.map { dates.string(from: $0.window.start) }
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.calendar = Calendar(identifier: .gregorian)
    clock.timeZone = day.window.zone
    clock.dateFormat = day.window.minutes == 1440 ? "HH:mm" : "HH:mm Z"
    var grid = Instrument(Self.height(extra: extra))
    var zones = [Spot]()
    var access = [String]()
    grid.dateRail(day.window, yesterday: true, mode: notice)
    let span = labels[0] + "–" + labels[55]
    let title = "昨日 " + labels[55] + "    " + span
    access.append(title + "   全天与8 wk")
    func right(_ s: String, _ edge: Int, _ y: Int, _ ink: Int, _ size: Int = 8) {
      grid.label(s, edge - Instrument.width(s, size), y, ink, size)
    }
    func spark(
      _ name: String, _ values: [Double?], unit: String, decimals: Int, color: Int, x: Int, y: Int,
      width: Int, height: Int = 19
    ) {
      let valid = values.compactMap { $0 }
      guard let lo = valid.min(), let hi = valid.max() else { return }
      let spread = max(hi - lo, decimals == 2 ? 0.2 : decimals == 1 ? 0.5 : 1)
      let mid = (lo + hi) / 2
      let last = values.lastIndex(where: { $0 != nil })
      var tooltip = [String]()
      for (i, p) in values.enumerated() {
        if let p {
          let col = x + Int((Double(i) * Double(width - 1) / 55).rounded())
          let row = y + height / 2 - Int(((p - mid) * Double(height - 7) / spread).rounded())
          grid.dot(col, row, last == i ? 9 : color)
          let reading =
            name == "睡眠中断"
            ? (DayReview.disruption(p) ?? "--")
            : (name == "睡眠需求"
              ? String(format: "%d:%02d", Int(p) / 60, Int(p) % 60)
              : DayReview.number(p, decimals: decimals, signed: name == "皮温偏差") + " " + unit)
          tooltip.append(labels[i] + "   " + name + "   " + reading)
        } else {
          tooltip.append(labels[i] + "   " + name + "   缺测")
        }
      }
      zones.append(Spot(x: x, y: y, w: width, h: height, texts: tooltip))
    }
    let nameX = 14
    let numberX = 67
    grid.leading("体征", nameX, 69, 10, 8)
    grid.leading("昨日", numberX, 69, 9, 8)
    grid.label("00", Self.dayX, 69, 10, 8)
    grid.center("12", Self.dayX + Self.dayWidth / 2, 69, 10, 8)
    right("24", Self.dayX + Self.dayWidth, 69, 10)
    grid.label("8 wk", Self.weekX, 69, 7, 8)
    right(span, 337, 69, 10)
    grid.rule(80)
    let ids = Instrument.visible + extra
    for (j, i) in ids.enumerated() {
      // FIT 55.34 is separate from the weighted service-10 counter.
      // Its last observation is not a sum of the day's messages. Keep
      // one source across the entire chart, including days with gaps.
      let useMonitor =
        i == 8 && day.last[Instrument.ids[8]] == nil
        && (!day.track("vigorousMinutes").points.isEmpty
          || !days.contains { $0.last[Instrument.ids[8]] != nil })
      let id = useMonitor ? "vigorousMinutes" : Instrument.ids[i]
      let name = Instrument.labels[i]
      let unit = Instrument.units[i]
      let y = Self.liveStart + j * 20 + (j >= 6 ? 12 : 0)
      let ink = i < 6 ? Instrument.metricInk[i] : 9
      let precision = i == 1 ? 1 : 0
      let daily = day.track(id)
      let series = days.map { d -> Double? in
        if useMonitor { return d.track(id).points.values.max { $0.date < $1.date }?.value }
        return i < 6 ? d.track(id).mean : d.last[id]?.value
      }
      let value = DayReview.number(series[55], decimals: precision)
      if j == 6 {
        grid.rule(y - 14)
        grid.leading("活动", nameX, y - 10, 10, 8)
        grid.leading("昨日", numberX, y - 10, 9, 8)
        grid.center("全天", Self.dayX + Self.dayWidth / 2, y - 10, 10, 8)
        grid.leading("8 wk", Self.weekX, y - 10, 7, 8)
      }
      grid.leading(name, nameX, y + 4, i == 0 ? 8 : 10)
      grid.inlineReading(
        value, unit: unit, left: numberX, baseline: y + 12, color: ink, maxScale: 1, available: 57,
        gap: 3)
      access.append(name + " " + value + unit)
      let bins = daily.plot(window: day.window, columns: Self.dayWidth)
      if let bounds = daily.bounds {
        let mid = (bounds.low + bounds.high) / 2
        let spread = max(1, bounds.high - bounds.low)
        let latest = bins.keys.max()
        var titles = [String]()
        for i in 0..<Self.dayWidth {
          if let p = bins[i] {
            let h = Int(((p.value - mid) * 13 / spread).rounded())
            grid.dot(Self.dayX + i, y + 9 - h, latest == i ? 9 : p.recovered ? 11 : 7)
            let source = p.recovered ? "补录" : "直连"
            titles.append(
              clock.string(from: p.date) + "   " + name + "   "
                + DayReview.number(p.value, decimals: precision) + " " + unit + "   " + source)
          } else {
            let time = day.window.start.addingTimeInterval(
              (Double(i) + 0.5) * day.window.end.timeIntervalSince(day.window.start)
                / Double(Self.dayWidth))
            titles.append(clock.string(from: time) + "   " + name + "   缺测")
          }
        }
        zones.append(Spot(x: Self.dayX, y: y, w: Self.dayWidth, h: 20, texts: titles))
      }
      spark(
        name, series, unit: unit, decimals: precision, color: ink == 9 ? 15 : ink, x: Self.weekX,
        y: y, width: Self.weekWidth)
    }
    let dy = extra.count * 20 - 8
    grid.rule(284 + dy)
    let a = 289 + dy
    let lineX = Self.dayX
    let lineW = Self.dayWidth
    let phases = day.stageColumns(lineW)
    let spanSeconds = day.window.end.timeIntervalSince(day.window.start)
    func instant(_ column: Int) -> Date {
      day.window.start.addingTimeInterval((Double(column) + 0.5) * spanSeconds / Double(lineW))
    }
    func slots(_ start: Date, _ end: Date) -> Range<Int> {
      let left = day.window.index(start, columns: lineW) ?? 0
      let stop = Int(ceil(end.timeIntervalSince(day.window.start) * Double(lineW) / spanSeconds))
      return left..<min(lineW, max(left + 1, stop))
    }
    func napMinutes(_ day: DayReview) -> Double? {
      let naps = day.naps
      guard !naps.isEmpty,
        !zip(naps, naps.dropFirst()).contains(where: { ($0.end ?? $0.start) > $1.start })
      else { return nil }
      return Double(naps.compactMap(\.duration).reduce(0, +))
    }
    let scores = days.map { $0.last["sleepScore"]?.value }
    let score = DayReview.number(scores.last!)
    grid.leading("睡眠评分", nameX, a + 3, 10)
    grid.inlineReading(
      score, unit: "pts", left: numberX, baseline: a + 11, color: 9, maxScale: 1, available: 57)
    spark(
      "睡眠评分", scores, unit: "pts", decimals: 0, color: 7, x: Self.weekX, y: a - 1,
      width: Self.weekWidth)
    access.append("睡眠评分 " + score + " pts，睡眠分期")
    var stageText = (0..<lineW).map { clock.string(from: instant($0)) + "   无睡眠记录" }
    for (x, stage) in phases {
      grid.dot(lineX + x, a + 2 + [0, 0, 2, 3, 1][stage] * 3, [0, 11, 5, 4, 15][stage])
      stageText[x] = clock.string(from: instant(x)) + "   " + ["", "清醒", "浅睡", "深睡", "快速眼动"][stage]
    }
    for nap in day.naps {
      guard let end = nap.end else { continue }
      for x in slots(nap.start, end) {
        if phases[x] == nil { grid.dot(lineX + x, a + 12, 11) }
        stageText[x] =
          clock.string(from: nap.start) + "–" + clock.string(from: end) + "   小睡   "
          + nap.sourceLabel
      }
    }
    zones.append(Spot(x: lineX, y: a - 1, w: lineW, h: 19, texts: stageText))
    func minutes(_ day: DayReview) -> Double? {
      RecoveryContext.activityMinutes(day, cutoff: day.window.end).map(Double.init)
    }
    let totals = days.map(minutes)
    let events = day.activities.values.sorted { $0.start < $1.start }
    let count = events.isEmpty ? "" : String(events.count) + "×"
    let elapsed = DayReview.number(totals.last!)
    grid.leading(count.isEmpty ? "运动" : "运动 " + count, nameX, a + 22, 10)
    grid.inlineReading(
      elapsed, unit: "min", left: numberX, baseline: a + 30, color: 9, maxScale: 1, available: 57)
    access.append("运动 " + count + " " + elapsed + " min")
    spark(
      "运动", totals, unit: "min", decimals: 0, color: 11, x: Self.weekX, y: a + 18,
      width: Self.weekWidth)
    var timeTexts = (0..<lineW).map { clock.string(from: instant($0)) + "   无运动记录" }
    for event in events {
      let duration = event.timerSeconds.map { String($0 / 60) + " min" } ?? ""
      let title =
        clock.string(from: event.start) + "–" + clock.string(from: event.end) + "   " + event.name
        + "   " + duration
      access.append(title)
      for x in slots(event.start, event.end) {
        grid.dot(lineX + x, a + 26, 11)
        timeTexts[x] = title
      }
    }
    for i in 0...4 {
      let x = lineX + Int((Double(lineW - 1) * Double(i) / 4).rounded())
      grid.dot(x, a + 16, 14)
      grid.dot(x, a + 17, 14)
    }
    zones.append(Spot(x: lineX, y: a + 18, w: lineW, h: 18, texts: timeTexts))
    grid.rule(326 + dy)
    grid.leading("睡眠与体能", nameX, 329 + dy, 10, 8)
    for x in [0, 166] {
      grid.leading("昨日", numberX + x, 329 + dy, 9, 8)
      grid.leading("8 wk", 110 + x, 329 + dy, 7, 8)
    }
    let profile = FitnessHistory(archive)
    func source(_ kind: FitnessTrend.Kind) -> [Double?] {
      if kind == .age { return profile.age()?.values ?? Array(repeating: nil, count: 56) }
      return profile.rows.first(where: { $0.kind == kind })?.values
        ?? Array(repeating: nil, count: 56)
    }
    func field(_ key: String) -> [Double?] { days.map { $0.last[key]?.value } }
    let info: [(String, String, Int, [Double?])] = [
      ("小睡", "min", 0, days.map { napMinutes($0) }), ("睡眠需求", "", 0, field("sleepNeed")),
      ("夜间 HRV", "ms", 1, field("nightHRV")), ("皮温偏差", "°C", 2, field("skinDelta")),
      ("静息心率", "bpm", 0, field("dayRestingHR")), ("睡眠心率", "bpm", 0, source(.nightPulse)),
      ("睡眠呼吸", "brpm", 1, source(.breathing)), ("电量净降", "pts", 0, source(.energy)),
      ("VO₂max", "mL/kg/min", 1, source(.vo2)), ("体能年龄", "yr", 0, source(.age)),
      ("步行回落", "bpm", 1, source(.drop)),
      ("睡眠中断", "", 0, days.map { $0.last["disruptionSeverity"]?.value }),
    ]
    for (i, item) in info.enumerated() {
      let (name, unit, digits, series) = item
      let x = 14 + (i % 2) * 166
      let y = Self.compactStart + extra.count * 20 + (i / 2) * Self.detailPitch
      let reading = series[55]
      var value = DayReview.number(reading, decimals: digits, signed: i == 3)
      if i == 1, let reading {
        value = String(format: "%d:%02d", Int(reading) / 60, Int(reading) % 60)
      }
      if i == 11 { value = DayReview.disruption(reading) ?? "--" }
      let ink = reading == nil ? 14 : i == 9 ? 11 : 9
      grid.leading(name, x, y + 6, 10)
      let size = Instrument.width(value, 12) <= 34 ? 12 : 10
      grid.leading(value, x + 53, y + (unit.isEmpty ? 5 : 0) + (size == 12 ? 0 : 1), ink, size)
      if !unit.isEmpty { grid.leading(unit, x + 53, y + 12, 10, 8) }
      access.append(name + " " + value + " " + unit)
      spark(
        name, series, unit: unit, decimals: digits, color: i == 9 ? 11 : 5, x: x + 96, y: y,
        width: 61, height: Self.detailPitch)
    }
    if let notice { access.append(notice) }
    grid.boardKey(at: Self.height(extra: extra) - Self.footerHeight)
    self.panel = grid
    self.spots = zones
    self.words = access
  }
}
