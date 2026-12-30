import Foundation

/// Animation phases are illustrative. They are not ECG, steps per minute, or an
/// estimate of blood pressure. Missing or stale inputs do not produce a rhythm.
struct BodyFeedback: Equatable, Sendable {
  let expansion: Double
  let beat: Int
  let lungs: Int
  let foot: Int
  let hands: Int
  let sway: Double
  let luminance: Int

  init(
    seconds: Double, heart: Double?, respiration: Double?, energy: Double?, stepAge: Double?,
    reduceMotion: Bool = false, handActivity: Double = 0
  ) {
    func cycle(_ rate: Double) -> Double {
      let t = seconds * rate / 60
      return t - floor(t)
    }
    let amount = reduceMotion || !handActivity.isFinite ? 0 : max(0,min(1,handActivity))
    hands = Int((amount*4).rounded())
    let walking = stepAge.map { age in
      age >= 0 && age < 1.6 ? sin(.pi * age / 1.6) : 0
    } ?? 0
    sway = reduceMotion ? 0 : 0.8 * max(walking,amount) * sin(seconds*2.55)
    if let bpm = heart, (1...254).contains(bpm) {
      let phase = cycle(bpm)
      beat = reduceMotion ? 1 : phase < 0.13 ? 3 : phase < 0.32 ? 2 : 1
    } else {
      beat = 0
    }
    if let rate = respiration, (1...126).contains(rate) {
      let breath = cycle(rate)
      // A smooth shorter inhalation and a longer exhalation.
      let t = breath < 0.42 ? breath / 0.42 : (1 - breath) / 0.58
      let volume = reduceMotion ? 0.5 : 0.5 - 0.5 * cos(t * Double.pi)
      expansion = volume
      lungs = 3 + Int((3 * volume).rounded())
    } else {
      expansion = 0
      lungs = 0
    }
    if !reduceMotion, let age = stepAge, (0..<0.85).contains(age) {
      foot = age < 0.32 ? 11 : age < 0.57 ? 6 : 4
    } else {
      foot = 0
    }
    if let level = energy, (0...100).contains(level) {
      luminance = level < 25 ? -1 : level >= 75 ? 1 : 0
    } else {
      luminance = 0
    }
  }
  /// Low three bits are the unlit anatomical surface. Region tags in the
  /// upper bits survive projection, while occluded vertices cannot light up.
  func ink(_ cell: UInt8) -> UInt8 {
    guard cell != 0 else { return 0 }
    let base = Int(cell & 7)
    switch cell >> 3 {
    case 1 where lungs >= 5 && base == 3: return 4
    case 2 where beat > 0: return beat == 3 ? 9 : 8
    case 3 where beat > 0: return beat >= 2 ? 8 : 12
    case 4 where beat >= 2: return beat == 3 ? 8 : 12
    case 5 where foot > 0: return UInt8(foot)
    case 6 where hands > 0:
      if hands == 4 && base >= 4 { return 11 }
      return UInt8(min(6,base+hands))
    default: break
    }
    // A small change to surface illumination only, without a health score.
    if base == 4 || base == 5 { return UInt8(base + luminance) }
    return UInt8(base)
  }
}

/// Visual feedback only. A wrist-worn counter can increase during repeated
/// hand movements. It is not a raw accelerometer or a gesture identifier.
/// Keep the device's totals intact, even when the animation is ambiguous.
struct StepFeedback: Sendable {
  private var previous: (value: Double, date: Date, device: String)?
  private var fastPair: (delta: Double, gap: Double)?
  private(set) var flashedAt: Date?
  private(set) var handAt: Date?
  private(set) var link: Date?

  func belongs(to device: String?, since: Date?) -> Bool {
    guard let device, let since else { return false }
    return previous?.device == device && link == since
  }

  mutating func observe(
    _ value: Double?, date: Date, device: String, now: Date,
    calendar: Calendar = .current, connectedSince: Date? = nil
  ) {
    if link != connectedSince { self = Self(); link = connectedSince }
    guard let value, value.isFinite, (0...200_000).contains(value), value.rounded() == value,
          !device.isEmpty, connectedSince.map({date >= $0}) ?? true,
          (0...3).contains(now.timeIntervalSince(date)) else { self = Self(); return }
    if let old = previous, old.device == device, old.date == date, old.value == value { return }
    defer { previous = (value, date, device) }
    flashedAt = nil
    guard let old=previous, old.device==device,
          calendar.isDate(old.date,inSameDayAs:date), date>old.date, value>=old.value else {
      fastPair=nil; handAt=nil; return
    }
    let gap=date.timeIntervalSince(old.date), delta=value-old.value
    guard delta>0 else { fastPair=nil; return }
    // On CIRQA, short rapid oscillations can arrive as repeated bursts of
    // 7–8 increments roughly two seconds apart. Ignore a lone batched jump.
    if (1.2...3.4).contains(gap), (6...10).contains(delta) {
      if let pair=fastPair, pair.delta+delta >= 13, (pair.delta+delta)/(pair.gap+gap) >= 3.0 {
        handAt=date
      }
      fastPair=(delta,gap)
      return
    }
    fastPair=nil
    // One small delayed fragment sometimes follows a wrist burst. Consume
    // that tail once without flashing a foot. A walking pace takes effect
    // immediately and subsequent increments always get their own decision.
    let delayedTail=handAt.map { date.timeIntervalSince($0)<=8 && delta<=3 && gap>=4 } ?? false
    handAt=nil
    if !delayedTail, gap<=60, delta<=max(12,4*gap) { flashedAt=date }
  }

  static func intensity(at now:Date, last:Date?) -> Double {
    guard let last else {return 0}
    let age=now.timeIntervalSince(last)
    guard age>=0 && age<4.3 else {return 0}
    let value=min(1,(4.3-age)/1.2)
    return value*value*(3-2*value)
  }
}
