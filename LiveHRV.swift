import Foundation

/// Short-window RMSSD in milliseconds from verified adjacent pairs of
/// individual intervals. The legacy "hrv" service reports an interval, not a
/// variability statistic. This accumulator never receives minute buckets,
/// FIT history, pulse-derived intervals, or a nightly summary.
struct LiveHRV: Sendable {
  struct Reading: Sendable {
    let at: Date
    let value: Double
    var coverage: Double? = nil
    var pairs: Int? = nil
  }
  struct Display: Sendable {
    var value: Reading?
    var plot = [Int: Double]()
    // Rolling one-minute snapshots stay in the selected transport, never on disk.
    var recent = [Int: Reading]()
    var number: String { DayReview.number(value?.value) }
    var statusText = "等待手环发送逐搏间期。"
    var badge = ""
    var spoken: String {
      value == nil ? "HRV " + statusText : "HRV " + number + " 毫秒"
    }
  }
  private struct Interval: Sendable {
    let end: Date
    let ms: Double
  }
  private var samples = [Interval]()
  private var trace = [Int: Reading]()
  private var minuteReadings = [Int: Reading]()
  private var current: Reading?
  private var unit = ""
  private var link: Date?
  private var midnight: Date?
  private var zone: TimeZone?
  private var elapsed = 0.0
  private var squares = 0.0
  private var packets = 0
  private var supported = 0
  private var previousArrival: Date?
  private var gaps = ["under250ms": 0, "250to2500ms": 0, "over2500ms": 0]
  private var continuous = 0.0
  private var longestSeconds = 0
  private var resets = [String: Int]()
  private var lastReset = ""
  private var rejection = ""
  static let duration = 60_000.0
  private static let requiredCoverage = 0.80
  private static let requiredPairs = 30

  /// Service 12 on this CIRQA uses an RR in ms followed by a LE UInt32.
  /// Successive counter deltas agree with RR at 4096 ticks/s. This is an
  /// observed format, not a general rule for all Garmin devices. A counter
  /// decides which readings are adjacent, never the magnitude of their RR.
  static func counter(in data: Data) -> UInt32? {
    guard data.count == 6 else { return nil }
    return data.dropFirst(2).enumerated().reduce(0) {
      $0 | UInt32($1.element) << (8 * $1.offset)
    }
  }
  private struct Timed: Sendable {
    let at: Date
    let word: UInt32
    let ticks: Int64
    let rr: Double
    let validEdge: Bool
  }
  private var timed = [Timed]()
  private var usable = 0
  private var fraction = 0.0
  private var timedBreaks = 0
  private var waitingForClock = false
  private static let span: Int64 = 60 * 4096
  private mutating func observeTimed(_ rr: Double, _ word: UInt32, _ date: Date) {
    func first() -> Timed { Timed(at: date, word: word, ticks: 0, rr: rr, validEdge: false) }
    guard let last = timed.last else {
      timed = [first()]
      return
    }
    current = nil
    let delta = Int64(word &- last.word)
    let dt = Double(delta) / 4096
    let arrival = date.timeIntervalSince(last.at)
    guard delta > 0, delta <= Self.span, arrival >= 0, abs(dt - arrival) <= 2.5 else {
      invalidate("手环计时中断")
      timed = [first()]
      return
    }
    // A skipped beat consumes window time but never contributes a difference.
    let adjacent = abs(dt * 1000 - rr) <= 2 && abs(last.rr - rr) <= last.rr * 0.25
    let end = last.ticks + delta
    if adjacent {
      continuous += dt * 1000
      longestSeconds = max(longestSeconds, Int(continuous / 1000))
    } else {
      timedBreaks += 1
      continuous = 0
    }
    let point = Timed(at: date, word: word, ticks: end, rr: rr, validEdge: adjacent)
    timed.append(point)
    let cutoff = end - Self.span
    while timed.count > 2 && timed[1].ticks <= cutoff { timed.removeFirst() }
    // One delayed notification can be followed immediately by a batch.
    // Withhold its reading, keeping valid device time for the catch-up.
    let drift = date.timeIntervalSince(timed[0].at) - Double(end - timed[0].ticks) / 4096
    if drift > 1.25 && drift <= 2.5 && !waitingForClock && timed.count <= 240 {
      waitingForClock = true
      return
    }
    waitingForClock = false
    guard timed.count <= 240, let base = timed.first, abs(drift) <= 1.25 else {
      invalidate("设备计时与接收时长不一致")
      timed = [first()]
      return
    }
    elapsed = min(60_000, Double(end - base.ticks) / 4.096)
    guard base.ticks <= cutoff else { return }
    var covered: Int64 = 0
    var sum = 0.0
    usable = 0
    for (a, b) in zip(timed, timed.dropFirst()) where b.validEdge {
      covered += b.ticks - max(cutoff, a.ticks)
      usable += 1
      sum += (b.rr - a.rr) * (b.rr - a.rr)
    }
    fraction = Double(covered) / Double(Self.span)
    rejection = ""
    guard fraction >= Self.requiredCoverage, usable >= Self.requiredPairs, adjacent else { return }
    guard sum > 0 else {
      rejection = "间期读数始终相同，无法确认逐搏数据"
      return
    }
    let result = Reading(
      at: date, value: sqrt(sum / Double(usable)), coverage: fraction, pairs: usable)
    record(result)
  }

  mutating func invalidate(_ reason: String = "逐搏数据中断") {
    samples.removeAll(keepingCapacity: true)
    timed.removeAll(keepingCapacity: true)
    usable = 0
    fraction = 0
    waitingForClock = false
    current = nil
    elapsed = 0
    squares = 0
    continuous = 0
    resets[reason, default: 0] += 1
    lastReset = reason
    rejection = ""
  }

  /// Timestamps are arrival times, used only to *reject* sparse, duplicated
  /// or delayed snapshots. Never derive an interval from notification timing.
  mutating func observe(
    _ ms: Double?, at date: Date, device: String, since: Date, calendar: Calendar = .current,
    bytes: Int = 2, counter: UInt32? = nil
  ) {
    guard !device.isEmpty, date >= since else {
      self = LiveHRV()
      return
    }
    let start = calendar.startOfDay(for: date)
    if unit != device || link != since || start != midnight || calendar.timeZone != zone {
      self = LiveHRV()
      unit = device
      link = since
      midnight = start
      zone = calendar.timeZone
    }
    packets += 1
    if let previous = previousArrival {
      let gap = date.timeIntervalSince(previous)
      let bucket = gap < 0.25 ? "under250ms" : gap <= 2.5 ? "250to2500ms" : "over2500ms"
      gaps[bucket, default: 0] += 1
    }
    let isTimed = bytes == 6 && counter != nil
    if isTimed, let last = timed.last, last.word == counter, last.rr == ms { return }
    previousArrival = date
    guard bytes == 2 || isTimed else {
      invalidate("数据包格式不符合单个心跳间隔的要求")
      return
    }
    guard let ms, ms.isFinite, (300...2000).contains(ms) else {
      invalidate("心跳间隔无效或超出计算范围")
      return
    }
    supported += 1
    if isTimed, let counter {
      if !samples.isEmpty { invalidate("切换到手环计时") }
      observeTimed(ms, counter, date)
      return
    }
    if !timed.isEmpty { invalidate("切换到接收计时") }
    let incoming = Interval(end: date, ms: ms)
    if let last = samples.last {
      let delta = date.timeIntervalSince(last.end) * 1000
      // Do not bridge an artifact or a missed beat. Require consistency
      // both for this interval and over the entire live window.
      if delta <= 0 || abs(delta - ms) > min(240, ms * 0.35) {
        invalidate("接收频率与心跳间隔不符")
      } else if abs(ms - last.ms) > last.ms * 0.25 {
        invalidate("相邻间期变化超过 25%")
      }
    }
    if let last = samples.last {
      elapsed += ms
      continuous += ms
      squares += (ms - last.ms) * (ms - last.ms)
    }
    samples.append(incoming)
    if let first = samples.first, abs(date.timeIntervalSince(first.end) * 1000 - elapsed) > 350 {
      invalidate("接收时长与间期总和偏差过大")
      samples.append(incoming)
      return
    }
    longestSeconds = max(longestSeconds, Int(continuous / 1000))
    while samples.count > 2, elapsed - samples[1].ms >= Self.duration {
      let difference = samples[1].ms - samples[0].ms
      elapsed -= samples[1].ms
      squares -= difference * difference
      samples.removeFirst()
    }
    guard elapsed >= Self.duration, samples.count >= 31 else { return }
    // An unchanging cached scalar alone is not evidence of beat coverage.
    guard squares > 0 else {
      current = nil
      rejection = "间期读数始终相同，无法确认逐搏数据"
      return
    }
    // A timer polling a changing scalar at perfectly regular intervals is
    // still not a beat stream. This is a reject-only timing check.
    var low = Double.infinity
    var high = 0.0
    var smallest = Double.infinity
    var largest = 0.0
    for (a, b) in zip(samples, samples.dropFirst()) {
      let dt = b.end.timeIntervalSince(a.end) * 1000
      low = min(low, dt)
      high = max(high, dt)
      smallest = min(smallest, b.ms)
      largest = max(largest, b.ms)
    }
    if largest - smallest >= 8 && high - low < min(4, (largest - smallest) / 10) {
      current = nil
      rejection = "接收间隔几乎固定，无法确认逐搏数据"
      return
    }
    let point = Reading(at: date, value: sqrt(squares / Double(samples.count - 1)))
    record(point)
  }

  private mutating func record(_ point: Reading) {
    rejection = ""
    current = point
    let key = TrendGrid.slot(point.at)
    trace[key] = point
    let minute = Int(point.at.timeIntervalSince1970 / 60)
    minuteReadings[minute] = point
    if minuteReadings.count > 32 {
      minuteReadings = minuteReadings.filter { $0.key >= minute - 30 && $0.key <= minute }
    }
    if trace.count > TrendGrid.count + 8 {
      trace = trace.filter { $0.key >= key - TrendGrid.count }
    }
  }

  private func status(at now: Date) -> String {
    guard let previousArrival else { return Display().statusText }
    let fresh = (0...2.5).contains(now.timeIntervalSince(previousArrival))
    let seconds = fresh ? min(60, Int(elapsed / 1000)) : 0
    let progress = "已累计 \(seconds)/60 秒。"
    if !fresh {
      if !timed.isEmpty { return "暂时没有新间期，等待手环继续发送。" }
      let detail = samples.isEmpty && !lastReset.isEmpty ? lastReset + "。" : ""
      return detail + "逐搏数据已中断。" + progress
    }
    if !timed.isEmpty {
      if waitingForClock { return "正在核对延迟到达的间期。" }
      if elapsed < 60_000 { return "正在收集最近 60 秒的心跳间隔。" + progress }
      let ratio = String(Int(fraction * 100)) + "%"
      let basis = "近 60 秒有 " + String(usable) + " 对相邻心跳间隔，覆盖 " + ratio + "。"
      if current != nil { return basis + "仅使用确认相邻的读数计算 RMSSD。" }
      if fraction < Self.requiredCoverage || usable < Self.requiredPairs {
        return basis + "需要覆盖至少 80% 且不少于 30 对。"
      }
      if !rejection.isEmpty { return basis + rejection + "。" }
      return basis + "等待新的有效相邻读数。"
    }
    if !rejection.isEmpty { return rejection + "。已检查 60 秒数据。" }
    if current != nil { return "已连续收到 60 秒有效逐搏间期。" }
    return (lastReset.isEmpty ? "" : lastReset + "。") + progress
  }

  fileprivate func diagnostics(valid: Bool) -> [String: Any] {
    [
      "packets": packets, "supportedPackets": supported, "arrivalGaps": gaps,
      "longestSeconds": longestSeconds, "timedGaps": timedBreaks, "pairs": usable,
      "coverage": fraction, "lastResetReason": lastReset, "resetCounts": resets, "valid": valid,
    ]
  }

  fileprivate func progress(at now: Date) -> Double {
    guard let previousArrival else { return -2 }
    return (0...2.5).contains(now.timeIntervalSince(previousArrival)) ? elapsed : -1
  }

  fileprivate func matches(_ device: String, _ since: Date, _ now: Date, _ calendar: Calendar)
    -> Bool
  {
    device == unit && link == since && calendar.timeZone == zone
      && calendar.startOfDay(for: now) == midnight
  }

  func display(at now: Date, device: String, since: Date, calendar: Calendar = .current) -> Display
  {
    guard matches(device, since, now, calendar) else { return Display() }
    var answer = Display(statusText: status(at: now))
    if let current, (0...2.5).contains(now.timeIntervalSince(current.at)) { answer.value = current }
    let grid = TrendGrid(now)
    answer.recent = minuteReadings
    for p in trace.values where p.at <= now {
      if let c = grid.column(p.at) { answer.plot[c] = p.value }
    }
    if answer.value == nil {
      if progress(at: now) < 0 || waitingForClock {
        answer.badge = "等待"
      } else if elapsed < Self.duration {
        answer.badge = String(Int(elapsed / 1000)) + "/60s"
      } else if !timed.isEmpty && fraction < Self.requiredCoverage {
        answer.badge = "覆盖 " + String(Int(fraction * 100)) + "%"
      } else {
        answer.badge = "等待"
      }
    }
    return answer
  }
}

/// A band can expose both transports. Never mix intervals across channels or
/// let an invalid packet on one channel reset a healthy stream on the other.
struct LiveHRVStreams: Sendable {
  enum Source: String, CaseIterable, Sendable { case multiLink, gatt }
  private var meters = [Source: LiveHRV]()

  mutating func observe(
    _ ms: Double?, bytes: Int, source: Source, at date: Date, device: String, since: Date,
    calendar: Calendar = .current, counter: UInt32? = nil
  ) {
    meters[source, default: LiveHRV()].observe(
      ms, at: date, device: device, since: since, calendar: calendar, bytes: bytes,
      counter: source == .multiLink ? counter : nil)
  }

  func display(at now: Date, device: String, since: Date, calendar: Calendar = .current)
    -> LiveHRV.Display
  {
    var chosen = LiveHRV.Display()
    var progress = -Double.infinity
    for source in Source.allCases {
      guard let meter = meters[source], meter.matches(device, since, now, calendar) else {
        continue
      }
      let candidate = meter.display(at: now, device: device, since: since, calendar: calendar)
      // Keep the value, tooltip and every dot on the same transport.
      let score = candidate.value == nil ? meter.progress(at: now) : Double.infinity
      if score > progress {
        chosen = candidate
        progress = score
      }
    }
    return chosen
  }

  func diagnostics(at now: Date, device: String, since: Date, calendar: Calendar = .current)
    -> [String: Any]
  {
    var result = [String: Any]()
    for source in Source.allCases {
      guard let meter = meters[source], meter.matches(device, since, now, calendar) else {
        result[source.rawValue] = LiveHRV().diagnostics(valid: false)
        continue
      }
      let valid =
        meter.display(at: now, device: device, since: since, calendar: calendar).value != nil
      result[source.rawValue] = meter.diagnostics(valid: valid)
    }
    return result
  }
}

extension InstrumentDemo {
  /// Generate high-resolution synthetic intervals first, then use the same
  /// accumulator as the Mac. Gaps are intentional and reset the window.
  private static let variabilityExamples: [LiveHRV.Display] = allCases.map { mode in
    var meter = LiveHRV()
    let end = Self.time
    let start = end.addingTimeInterval(-1000)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = Self.zone
    var beats = [(Date, Double)]()
    var t = end
    while t > start {
      let ago = end.timeIntervalSince(t)
      let rate = mode == .moving ? max(0, min(1, (275 - ago) / 170)) : 0
      let ms = mode == .change ? 682.0 : 833.0 - 349 * rate
      let variation = (mode == .change ? 18.0 : 40 - 29 * rate) + 3 * cos(ago / 28)
      let value = round(ms + variation * (sin(ago * 1.9) + 0.29 * cos(ago * 4.3)))
      beats.append((t, value))
      t = t.addingTimeInterval(-value / 1000)
    }
    for (date, ms) in beats.reversed() {
      let ago = end.timeIntervalSince(date)
      if (360...536).contains(ago) || (mode == .missing && ago < 240) { continue }
      meter.observe(ms, at: date, device: "DEMO", since: start, calendar: calendar)
    }
    return meter.display(at: end, device: "DEMO", since: start, calendar: calendar)
  }
  var variability: LiveHRV.Display { Self.variabilityExamples[rawValue] }
}
