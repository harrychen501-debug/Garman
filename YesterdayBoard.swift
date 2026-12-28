import Foundation

/// All rows share the same two time axes. A daily value is never stretched
/// into 24 hours of invented observations. The view has no selectable charts.
struct YesterdayBoard: Sendable {
  static let footerHeight = 25
  // The first screen gives sleep and charging priority. All plots are below
  // their own time scale, so the same row never has two different time axes.
  static let scoreStart = 126, liveStart = 219
  static let dayX = 138, dayWidth = 199
  static let detailPitch = 20, sectionHeight = 18
  static let activityStart = liveStart + 6 * detailPitch + sectionHeight
  static let workoutStart = activityStart + 3 * detailPitch
  static let detailPlot = 101, detailWidth = 56
  static let sections = [8, 9, 10, 10, 5]
  static let baseHeight = workoutStart + detailPitch + 4 + footerHeight +
    sections.reduce(0) { $0 + sectionHeight + (($1 + 1) / 2) * detailPitch } +
    sectionHeight + 2 * detailPitch
  static func height(extra: [Int]) -> Int {
    baseHeight + (extra.count + (extra.count + 1) / 2) * detailPitch
  }
  // Heights and possible viewport edges are expressed in unscaled lamp rows.
  let rowEdges: [Int]
  static func edges(extra: Int) -> [Int] {
    var edges = [150, 176, liveStart - sectionHeight]
    var y = liveStart
    for count in [6, 4 + extra] {
      for _ in 0..<count { y += detailPitch; edges.append(y) }
      y += sectionHeight
    }
    y += 2
    for (i, count) in sections.enumerated() {
      for _ in 0..<((count + (i == 3 ? extra : 0) + 1) / 2) {
        y += detailPitch
        edges.append(y)
      }
      y += sectionHeight
    }
    edges += [y + detailPitch, y + 2 * detailPitch + 2]
    return edges
  }
  struct Hint: Sendable, Codable {
    let x: Int, y: Int, w: Int, h: Int, name: String, text: String
  }
  let hints: [Hint]
  func hint(x: Int, y: Int) -> Hint? {
    hints.first { ( $0.x..<($0.x + $0.w) ).contains(x) && ( $0.y..<($0.y + $0.h) ).contains(y) }
  }
  static let demo = YesterdayBoard(InstrumentDemo.fullHistory())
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
    bar.label(text, 15, 6, 9, Instrument.width(text) > 260 ? 8 : 10)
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
    let recovery = days.map { $0.last["sleepRecovery"]?.value }
    let sleepLevels = days.enumerated().map { i, d in
      RecoveryContext.night(endingOn: d, previous: i == 0 ? archive.day(57) : days[i - 1]).chargeEndpoints
    }
    let charge = sleepLevels.map { $0.map { $0.end - $0.start } }
    let quality = days.map { $0.last["sleepQuality"]?.value }
    let enabled = Instrument.optionalMetrics.filter { i in
      extra.contains(i) || days.contains { $0.last[Instrument.ids[i]] != nil }
    }
    let height = Self.height(extra: enabled)
    rowEdges = Self.edges(extra: enabled.count)
    var regions = [Hint]()
    func help(_ name: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int) {
      regions.append(Hint(x: x, y: y, w: w, h: h, name: name, text: Instrument.metricExplanation(name)))
    }
    var grid = Instrument(height)
    var zones = [Spot]()
    var access = [String]()
    grid.dateRail(day.window, yesterday: true, mode: notice)
    let span = labels[0] + "–" + labels[55]
    let title = "昨日 " + labels[55] + "    " + span
    access.append(title)
    func right(_ s: String, _ edge: Int, _ y: Int, _ ink: Int, _ size: Int = 8) {
      grid.label(s, edge - Instrument.width(s, size), y, ink, size)
    }
    func formatted(_ name: String, _ value: Double?, _ digits: Int) -> String {
      guard let value else { return "--" }
      switch name {
      case "睡眠需求": return String(format: "%d:%02d", Int(value) / 60, Int(value) % 60)
      case "HRV 状态": return DayReview.hrvStatus(value) ?? "--"
      case "睡眠中断": return DayReview.disruption(value) ?? "--"
      case "电量消耗", "睡眠电量":
        // Daytime is stored as morning minus evening. Night is end minus start.
        let delta = name == "电量消耗" ? -value : value
        guard delta != 0 else { return "0" }
        let direction = delta > 0 ? "↑" : "↓"
        return direction + DayReview.number(abs(delta), decimals: delta.rounded() == delta ? 0 : 1)
      default: return DayReview.number(value, decimals: digits, signed: name == "皮温偏差" || name == "7日皮温")
      }
    }
    func withUnit(_ value: String, _ unit: String) -> String {
      guard value != "--", !unit.isEmpty else { return value }
      return value + (unit == "%" ? "" : " ") + unit
    }
    func batteryLevel(_ value: Double) -> String {
      DayReview.number(value, decimals: value.rounded() == value ? 0 : 1) + "%"
    }
    func spark(
      _ name: String, _ values: [Double?], unit: String, decimals: Int, color: Int, x: Int, y: Int,
      width: Int, height: Int = 19
    ) {
      let valid = values.compactMap { $0 }
      guard let lo = valid.min(), let hi = valid.max() else { return }
      let spread = max(hi - lo, decimals == 2 ? 0.2 : decimals == 1 ? 0.5 : 1)
      let mid = (lo + hi) / 2
      let last = values.lastIndex(where: { $0 != nil && (name != "高强度活动" || ($0 ?? 0) > 0) })
      let detail: String
      switch name {
      case "睡眠电量": detail = "睡眠电量变化"
      case "睡眠总分", "睡眠恢复", "睡眠质量": detail = name + "（占满分比例）"
      default: detail = name
      }
      var tooltip = [String]()
      for (i, p) in values.enumerated() {
        if let p {
          let col = x + Int((Double(i) * Double(width - 1) / 55).rounded())
          let row = y + height / 2 - Int(((p - mid) * Double(height - 7) / spread).rounded())
          if name != "高强度活动" || p > 0 { grid.dot(col, row, last == i ? 9 : color) }
          var reading = withUnit(formatted(name, p, decimals), unit)
          let levels: (start: Double, end: Double)?
          switch name {
          case "睡眠电量": levels = sleepLevels[i]
          case "电量消耗": levels = FitnessHistory.energyEndpoints(days[i])
          default: levels = nil
          }
          if let levels {
            reading = batteryLevel(levels.start) + " → " + batteryLevel(levels.end) + "  " + reading
          }
          tooltip.append(labels[i] + "   " + detail + "   " + reading)
        } else {
          tooltip.append(labels[i] + "   " + detail + "   缺测")
        }
      }
      zones.append(Spot(x: x, y: y, w: width, h: height, texts: tooltip))
    }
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
    func minutes(_ day: DayReview) -> Double? {
      RecoveryContext.activityMinutes(day, cutoff: day.window.end).map(Double.init)
    }
    let totals = days.map(minutes)
    let events = day.activities.values.sorted { $0.start < $1.start }
    let count = events.isEmpty ? "" : String(events.count) + "×"
    let elapsed = DayReview.number(totals.last!)
    let profile = FitnessHistory(archive)
    func source(_ kind: FitnessTrend.Kind) -> [Double?] {
      if kind == .age { return profile.age()?.values ?? Array(repeating: nil, count: 56) }
      return profile.rows.first(where: { $0.kind == kind })?.values
        ?? Array(repeating: nil, count: 56)
    }
    func field(_ key: String) -> [Double?] { days.map { $0.last[key]?.value } }
    typealias Detail = (String, String, Int, [Double?])

    let icons = Instrument.metricIcons
    let moon = [28, 48, 96, 96, 98, 51, 31, 14]
    let star = [16, 16, 56, 511, 254, 124, 108, 198, 130]
    let steps = [96, 240, 240, 99, 15, 111, 102, 0, 6]
    let timer = [56, 16, 125, 130, 146, 154, 130, 124]
    let active = [56, 56, 16, 122, 148, 48, 72, 136, 264]
    let flame = [8, 24, 56, 114, 246, 238, 198, 108, 56]
    let dailyIcons = icons + [steps, flame, active, [], timer, star]
    let pace = Self.detailPitch
    let dy = enabled.count * pace
    let workout = Self.workoutStart + dy
    let scoreY = Self.scoreStart
    let nameX = 14, numberX = 82
    let scores = field("sleepScore")
    let score = DayReview.number(scores[55])
    let gain = formatted("睡眠电量", charge[55], 1)
    func metricTitle(_ name: String, _ icon: [Int], _ x: Int, _ y: Int, _ ink: Int) {
      grid.icon(icon, x, y + 1, ink)
      grid.leading(name, x + 13, y, 9)
    }
    // The top row has the same large digits and inline units as the live panel.
    metricTitle("睡眠总分", moon, 14, 72, 7)
    metricTitle("睡眠电量", icons[4], 180, 72, 11)
    grid.inlineReading(score, unit: "%", left: 14, baseline: 108, color: 7, maxScale: 2, available: 83)
    grid.inlineReading(gain, unit: "%", left: 180, baseline: 108, color: 11, maxScale: 2, available: 79)
    if let raw = scores[55] {
      let grade = raw >= 90 ? "优秀" : raw >= 80 ? "良好" : raw >= 60 ? "一般" : "较差"
      grid.leading(grade, 74, 99, 6)
    }
    if let levels = sleepLevels[55] {
      let endpoints = batteryLevel(levels.start) + " → " + batteryLevel(levels.end)
      right(endpoints, 336, 101, 10, 8)
    }
    help("睡眠总分", 14, 68, 156, 44)
    help("睡眠电量", 180, 68, 157, 44)
    access.append("睡眠总分 " + withUnit(score, "%") + "，睡眠分期")
    grid.leading("睡眠分期", 14, scoreY + 4, 10)
    help("睡眠分期", 14, scoreY, lineX - 18, 19)
    for (i, tick) in ["00", "06", "12", "18", "24"].enumerated() {
      let x = lineX + Int((Double(lineW - 1) * Double(i) / 4).rounded())
      grid.center(tick, x + (i == 0 ? 4 : i == 4 ? -4 : 0), scoreY - 10, 10, 8)
    }
    var stageText = (0..<lineW).map { clock.string(from: instant($0)) + "   无睡眠记录" }
    for (x, stage) in phases {
      grid.dot(lineX + x, scoreY + 3 + [0, 0, 2, 3, 1][stage] * 3, [0, 11, 5, 4, 15][stage])
      stageText[x] = clock.string(from: instant(x)) + "   " + ["", "清醒", "浅睡", "深睡", "快速眼动"][stage]
    }
    for nap in day.naps {
      guard let end = nap.end else { continue }
      for x in slots(nap.start, end) {
        if phases[x] == nil { grid.dot(lineX + x, scoreY + 13, 11) }
        stageText[x] =
          clock.string(from: nap.start) + "–" + clock.string(from: end) + "   小睡   "
          + nap.sourceLabel
      }
    }
    zones.append(Spot(x: lineX, y: scoreY, w: lineW, h: 19, texts: stageText))
    for i in 0...4 {
      let x = lineX + Int((Double(lineW - 1) * Double(i) / 4).rounded())
      grid.dot(x, scoreY + 16, 14)
      grid.dot(x, scoreY + 17, 14)
    }

    let ids = Instrument.visible + enabled
    func heading(_ name: String, _ row: Int) {
      let y = row - Self.sectionHeight
      grid.rule(y)
      grid.leading(name, nameX, y + 5, 7, 8)
      grid.leading("昨日", numberX, y + 5, 10, 8)
      for (i, tick) in ["00", "06", "12", "18", "24"].enumerated() {
        let x = lineX + Int((Double(lineW - 1) * Double(i) / 4).rounded())
        grid.center(tick, x + (i == 0 ? 4 : i == 4 ? -4 : 0), y + 5, 10, 8)
      }
    }
    heading("全天变化", Self.liveStart)
    heading("活动", Self.activityStart)
    var dailyRows = [Detail]()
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
      let unit = i == 6 ? "步" : Instrument.units[i]
      let y = Self.liveStart + j * Self.detailPitch + (j >= 6 ? Self.sectionHeight : 0)
      let ink = i < 6 ? Instrument.metricInk[i] : 9
      let precision = i == 1 ? 1 : 0
      let daily = day.track(id)
      let series = days.map { d -> Double? in
        if useMonitor { return d.track(id).points.values.max { $0.date < $1.date }?.value }
        return i < 6 ? d.track(id).mean : d.last[id]?.value
      }
      let value = DayReview.number(series[55], decimals: precision)
      dailyRows.append((name, unit, precision, series))
      metricTitle(name, dailyIcons[i], 14, y + 4, i < 6 ? ink : 7)
      help(name, 14, y, lineX - 18, pace)
      grid.inlineReading(
        value, unit: unit, left: numberX, baseline: y + 12, color: ink, maxScale: 1, available: 57,
        gap: 3)
      access.append(name + " " + value + unit)
      let bins = daily.plot(window: day.window, columns: Self.dayWidth)
      if i == 8 {
        // A bar marks the report of an increase, never an inferred workout.
        let changes = Self.vigorousChanges(daily, window: day.window)
        let peak = changes.values.map { $0.end.value - $0.start.value }.max() ?? 1
        var titles = [String]()
        for column in 0..<lineW {
          let key = "   " + name + "   "
          guard let p = bins[column] else {
            titles.append(clock.string(from: instant(column)) + key + "缺测")
            continue
          }
          let total = "累计" + DayReview.number(p.value) + "分钟"
          if let pair = changes[column] {
            let gain = pair.end.value - pair.start.value
            let height = 3 + Int((11 * gain / peak).rounded())
            for step in 0..<height {
              grid.dot(lineX + column, y + 16 - step, pair.end.recovered ? 11 : 7)
            }
            let span = clock.string(from: pair.start.date) + "–" + clock.string(from: pair.end.date)
            let extra = "+" + DayReview.number(gain) + "分钟"
            let line = span + key + extra + " " + total
            // Clock offsets can be needed twice on a daylight-saving transition.
            titles.append(Instrument.width(line) <= 255 ? line :
              clock.string(from: pair.end.date) + key + extra + " " + total)
          } else {
            titles.append(clock.string(from: p.date) + key + total)
          }
        }
        zones.append(Spot(x: lineX, y: y, w: lineW, h: Self.detailPitch, texts: titles))
      } else if let bounds = daily.bounds {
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
        zones.append(Spot(x: Self.dayX, y: y, w: Self.dayWidth, h: Self.detailPitch, texts: titles))
      }

    }
    metricTitle(count.isEmpty ? "运动" : "运动 " + count, timer, 14, workout + 4, 7)
    help("运动", 14, workout, lineX - 18, pace)
    grid.inlineReading(
      elapsed, unit: "min", left: numberX, baseline: workout + 12, color: 9, maxScale: 1, available: 57)
    access.append("运动 " + count + " " + elapsed + " min")
    var timeTexts = (0..<lineW).map { clock.string(from: instant($0)) + "   无运动记录" }
    for event in events {
      let duration = event.timerSeconds.map { String($0 / 60) + " min" } ?? ""
      let title =
        clock.string(from: event.start) + "–" + clock.string(from: event.end) + "   " + event.name
        + "   " + duration
      access.append(title)
      for x in slots(event.start, event.end) {
        grid.dot(lineX + x, workout + 9, 11)
        timeTexts[x] = title
      }
    }
    zones.append(Spot(x: lineX, y: workout, w: lineW, h: 19, texts: timeTexts))


    func compact(_ name: String, _ icon: [Int], _ color: Int, _ x: Int, _ y: Int, _ value: String, _ unit: String) {
      grid.icon(icon, x, y + 4, color)
      grid.leading(name, x + 12, y + 4, 10, 8)
      let suffix = value == "--" ? "" : unit
      let start = x + 55
      let gap = suffix.isEmpty ? 0 : 2
      let room = 104 - 55 - Instrument.inkWidth(suffix, 8) - gap
      let size = [12, 10, 8].first { Instrument.inkWidth(value, $0) <= room } ?? 8
      grid.leading(value, start, y + 14 - size, value == "--" ? 14 : 9, size)
      if !suffix.isEmpty { grid.leading(suffix, start + Instrument.inkWidth(value, size) + gap, y + 6, 10, 8) }
      help(name, x, y, 104, 20)
    }
    grid.rule(149)
    compact("睡眠质量", star, 7, 14, 153, DayReview.number(quality[55]), "%")
    compact("睡眠恢复", [120, 132, 258, 263, 0, 448, 129, 66, 60], 6, 124, 153, DayReview.number(recovery[55]), "%")
    compact("夜间 HRV", icons[2], 15, 234, 153, DayReview.number(field("nightHRV")[55], decimals: 1), "ms")
    compact("静息心率", icons[0], 8, 14, 176, DayReview.number(field("dayRestingHR")[55]), "bpm")
    compact("累计步数", steps, 7, 124, 176, DayReview.number(dailyRows[6].3[55]), "步")
    compact("高强度活动", active, 11, 234, 176, DayReview.number(dailyRows[8].3[55]), "min")
    let sleepRows: [Detail] = [
      ("睡眠总分", "%", 0, scores), ("睡眠电量", "%", 1, charge),
      ("睡眠质量", "%", 0, quality), ("睡眠恢复", "%", 0, recovery),
      ("睡眠需求", "", 0, field("sleepNeed")), ("小睡", "min", 0, days.map(napMinutes)),
      ("睡眠中断", "", 0, field("disruptionSeverity")), ("醒来次数", "次", 0, field("awakenings")),
    ]
    let nightRows: [Detail] = [
      ("夜间 HRV", "ms", 1, field("nightHRV")), ("静息心率", "bpm", 0, field("dayRestingHR")),
      ("睡眠心率", "bpm", 0, source(.nightPulse)), ("睡眠呼吸", "brpm", 1, source(.breathing)),
      ("睡眠压力", "%", 1, field("sleepStress")), ("皮温偏差", "°C", 2, field("skinDelta")),
      ("7日 HRV", "ms", 1, field("weeklyHRV")), ("最高 HRV", "ms", 1, field("highHRV")),
      ("HRV 状态", "", 0, field("hrvStatus")), ("7 天静息", "bpm", 0, field("restingHR")),
    ]
    let scoresByPart: [Detail] = SleepAssessment.fields
      .filter { [0, 1, 2, 3, 4, 5, 9, 10, 14].contains($0.number) }
      .map { ($0.name, $0.unit, 0, field($0.key)) }
    let other: [Detail] = [
      ("电量消耗", "%", 0, source(.energy)), ("步行缓和", "bpm", 1, source(.drop)),
      ("HRV 下限", "ms", 1, field("balancedHRVLow")), ("HRV 上限", "ms", 1, field("balancedHRVHigh")),
      ("7日皮温", "°C", 2, field("skinWeekDelta")),
    ]
    dailyRows.append(("运动", "min", 0, totals))
    let fitness: [Detail] = [
      ("VO₂max", "mL/kg/min", 1, source(.vo2)), ("体能年龄", "yr", 0, source(.age)),
    ]
    func detail(_ item: Detail, x: Int, y: Int, plot: Int, width: Int) {
      let (name, unit, digits, series) = item
      let reading = series[55]
      let value = formatted(name, reading, digits)
      let ink = reading == nil ? 14 : name == "体能年龄" ? 11 : 9
      let titleSize = Instrument.inkWidth(name, 10) <= 48 ? 10 : 8
      grid.leading(name, x, y + (titleSize == 10 ? 4 : 5), 10, titleSize)
      help(name, x, y, plot - x - 1, pace)
      let suffix = reading == nil ? "" : unit
      let gap = suffix.isEmpty ? 0 : 2
      let left = x + 53
      let available = plot - 3 - Instrument.inkWidth(suffix, 8) - gap - left
      let size = [12, 10, 8].first { Instrument.inkWidth(value, $0) <= available } ?? 8
      let baseline = y + 12
      grid.leading(value, left, baseline - size + 2, ink, size)
      if !suffix.isEmpty {
        grid.leading(suffix, left + Instrument.inkWidth(value, size) + gap, baseline - 6, 10, 8)
      }
      access.append(name + " " + withUnit(value, unit))
      spark(name, series, unit: unit, decimals: digits, color: name == "体能年龄" ? 11 : 5,
            x: plot, y: y, width: width, height: Self.detailPitch)
    }

    var cursor = workout + pace + 2
    func block(_ title: String, _ list: [Detail], wide: Bool = false) {
      grid.rule(cursor)
      grid.leading(title, 14, cursor + 5, 7, 8)
      grid.leading("昨日", 67, cursor + 5, 10, 8)
      if !wide {
        right(span, 171, cursor + 5, 7)
        grid.leading("昨日", 233, cursor + 5, 10, 8)
      }
      right(span, 337, cursor + 5, 7)
      cursor += Self.sectionHeight
      for (j, item) in list.enumerated() {
        let x = wide ? 14 : 14 + (j % 2) * 166
        let y = cursor + (wide ? j : j / 2) * pace
        detail(item, x: x, y: y, plot: wide ? 150 : x + Self.detailPlot, width: wide ? 187 : Self.detailWidth)
      }
      cursor += (wide ? list.count : (list.count + 1) / 2) * pace
    }
    block("睡眠趋势", sleepRows)
    block("睡眠分项", scoresByPart)
    block("夜间体征", nightRows)
    block("体征与活动", dailyRows)
    block("恢复与体能", other)
    block("体能", fitness, wide: true)
    assert(cursor + 2 == height - Self.footerHeight)
    self.hints = regions
    if let notice { access.append(notice) }
    grid.boardKey(at: height - Self.footerHeight)
    self.panel = grid
    self.spots = zones
    self.words = access
  }
}

private extension Instrument {
  static func inkWidth(_ text: String, _ size: Int) -> Int {
    guard !text.isEmpty else { return 0 }
    let bounds = inkBounds(text, size)
    return bounds.high - bounds.low + 1
  }
}

extension Instrument {
  static let shortNotes: [String: String] = [
    "睡眠总分": "这一觉整体睡得好不好，睡了多久也算。",
    "睡眠质量": "睡得稳不稳，看睡眠阶段、心跳变化和夜里醒来情况。",
    "睡眠恢复": "睡着时身体有多放松，看夜里的压力和恢复。",
    "睡眠电量": "这一觉身体电量涨了多少。箭头表示升降。",
    "睡眠分期": "一天中的清醒、浅睡、深睡、快速眼动和小睡时段。",
    "夜间 HRV": "整晚心跳间隔的变化程度，单位是毫秒。",
    "心率": "心脏每分钟跳几次。昨日显示有记录时的平均值。",
    "静息心率": "手环记录的当天安静休息时的心率。",
    "7 天静息": "最近七天的平均静息心率，包含当天。",
    "呼吸频率": "每分钟呼吸几次，一吸一呼算一次。",
    "心跳间隔": "两次心跳之间隔了多少毫秒。",
    "HRV": "最近一分钟，每次心跳的间隔变化有多大。",
    "血氧饱和度": "血液里携带氧气的血红蛋白占比。",
    "身体电量": "手环估算的精力水平，越高表示精力越充足。",
    "压力指数": "身体承受的压力，数值越高表示压力越大。",
    "累计步数": "从当天零点起，手环一共记了多少步。",
    "消耗热量": "全天消耗的热量，包括休息和活动，单位是千卡。",
    "高强度活动": "手环自动记录。短柱只标出累计分钟数增加的时刻。",
    "活动时间": "手环累计的日常活动时长，走动也可能计入。",
    "训练准备度": "手环估算你为训练做好了多少准备。",
    "运动": "单独记录的运动次数和时长。少于半分钟的不计。",
    "睡眠需求": "建议睡多久，按小时和分钟显示。",
    "小睡": "这一天几次小睡加起来有多少分钟。",
    "睡眠心率": "睡着时的典型心率，每分钟心跳次数的中位数。",
    "睡眠呼吸": "睡着时每分钟呼吸次数的中位数。",
    "睡眠中断": "整晚睡眠受干扰的程度，分为无、低、中、高。",
    "醒来次数": "手环记录到这一觉中途醒了几次。",
    "睡眠压力": "睡着期间身体的平均压力水平。",
    "皮温偏差": "夜间手腕皮肤温度比自己平时高或低多少。",
    "7日皮温": "手环记录的七天平均皮温偏差。",
    "7日 HRV": "手环给出的近七天夜间 HRV 平均值。",
    "最高 HRV": "睡眠中各个五分钟时段的 HRV 最高值。",
    "HRV 状态": "近期心跳间隔的变化与自己平时相比如何。",
    "HRV 下限": "手环根据个人历史给出的 HRV 平衡范围下限。",
    "HRV 上限": "手环根据个人历史给出的 HRV 平衡范围上限。",
    "电量消耗": "对比9点与18点的身体电量。↓表示消耗，↑表示回升。",
    "步行缓和": "走路结束五到十分钟后，心率降了多少。",
    "VO₂max": "最大摄氧量，每公斤体重每分钟最多能利用多少氧气。",
    "体能年龄": "按男性参考表，把步行估算的心肺体能换算成年龄。",
    "睡眠时长分": "手环给这次睡眠时长打的分。",
    "深睡评分": "手环给深睡时间打的分。",
    "浅睡评分": "手环给浅睡时间打的分。",
    "快速眼动分": "手环给快速眼动睡眠时长打的分。",
    "清醒综合分": "综合夜里醒了几次、总共清醒了多久。",
    "清醒时长分": "手环根据夜里醒着的总时长给出的分数。",
    "醒来次数分": "手环对夜里醒来次数的评价，分越高越好。",
    "睡眠中断分": "手环根据睡眠被打断的情况给出的分数。",
    "睡眠躁动分": "手环根据睡着时翻动不安的程度给出的分数。",
  ]
  static func metricExplanation(_ name: String) -> String { shortNotes[name] ?? name }
}

private extension YesterdayBoard {
  /// Compare raw readings before reducing them to time columns. A missing
  /// interval stays empty even if the next counter reports a large increase.
  static func vigorousChanges(_ track: DayReview.Track, window: ReviewWindow)
    -> [Int: (start: DayReview.Reading, end: DayReview.Reading)]
  {
    var changes = [Int: (start: DayReview.Reading, end: DayReview.Reading)]()
    let points = track.points.values.sorted { $0.date < $1.date }
    for (a, b) in zip(points, points.dropFirst()) {
      guard window.contains(a.date), a.date < b.date,
        let column = window.index(b.date, columns: dayWidth) else { continue }
      if b.value < a.value {
        // Never join two counter epochs, even within the same display column.
        changes[column] = nil
      } else if b.value > a.value {
        changes[column] = (changes[column]?.start ?? a, b)
      }
    }
    return changes
  }
}
