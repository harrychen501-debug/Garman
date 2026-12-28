import Foundation

/// Short-window RMSSD in milliseconds from one uninterrupted stream of
/// individual intervals. The legacy "hrv" service reports an interval, not a
/// variability statistic. This accumulator never receives minute buckets,
/// FIT history, pulse-derived intervals, or a nightly summary.
struct LiveHRV: Sendable {
  struct Reading: Sendable {
    let at: Date
    let value: Double
  }
  struct Display: Sendable {
    var value: Reading?
    var plot = [Int: Double]()
    var number: String { DayReview.number(value?.value) }
  }
  private struct Interval: Sendable {
    let end: Date
    let ms: Double
  }
  private var samples = [Interval]()
  private var trace = [Int: Reading]()
  private var current: Reading?
  private var unit = ""
  private var link: Date?
  private var midnight: Date?
  private var zone: TimeZone?
  private var elapsed = 0.0
  private var squares = 0.0
  static let duration = 60_000.0

  mutating func invalidate() {
    samples.removeAll(keepingCapacity: true)
    current = nil
    elapsed = 0
    squares = 0
  }

  /// Timestamps are arrival times, used only to *reject* sparse, duplicated
  /// or delayed snapshots. Never derive an interval from notification timing.
  mutating func observe(
    _ ms: Double?, at date: Date, device: String, since: Date, calendar: Calendar = .current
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
    guard let ms, ms.isFinite, (300...2000).contains(ms) else {
      invalidate()
      return
    }
    let incoming = Interval(end: date, ms: ms)
    if let last = samples.last {
      let delta = date.timeIntervalSince(last.end) * 1000
      // Do not bridge an artifact or a missed beat. Require consistency
      // both for this interval and over the entire live window.
      if delta <= 0 || abs(delta - ms) > min(240, ms * 0.35) || abs(ms - last.ms) > last.ms * 0.25 {
        invalidate()
      }
    }
    if let last = samples.last {
      elapsed += ms
      squares += (ms - last.ms) * (ms - last.ms)
    }
    samples.append(incoming)
    if let first = samples.first, abs(date.timeIntervalSince(first.end) * 1000 - elapsed) > 350 {
      invalidate()
      samples.append(incoming)
      return
    }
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
      return
    }
    let point = Reading(at: date, value: sqrt(squares / Double(samples.count - 1)))
    current = point
    let key = Int(date.timeIntervalSince1970) / 5
    trace[key] = point
    if trace.count > 192 { trace = trace.filter { $0.key >= key - 185 } }
  }
  func display(at now: Date, device: String, since: Date, calendar: Calendar = .current) -> Display
  {
    guard device == unit, link == since, calendar.timeZone == zone,
      calendar.startOfDay(for: now) == midnight
    else { return Display() }
    var answer = Display()
    if let current, (0...2.5).contains(now.timeIntervalSince(current.at)) { answer.value = current }
    let start = now.addingTimeInterval(-900)
    var latest = [Int: Reading]()
    for p in trace.values where p.at >= start && p.at <= now {
      let c = min(81, Int(p.at.timeIntervalSince(start) * 82 / 900))
      if let prior = latest[c], prior.at >= p.at { continue }
      latest[c] = p
    }
    answer.plot = latest.mapValues(\.value)
    return answer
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
