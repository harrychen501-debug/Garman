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
    let walking = amount > 0 ? 0 : stepAge.map { age in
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
    if !reduceMotion, amount == 0, let age = stepAge, (0..<0.85).contains(age) {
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

/// One visual cue per fresh counter increase. The target is chosen at receipt,
/// never at draw time. It cannot turn into an activity or alter the counter.
struct StepFeedback: Sendable {
  enum Target: Sendable { case hands, feet }
  private var previous: (value: Double, date: Date, device: String)?
  private var cue: (target: Target, date: Date)?
  private(set) var link: Date?
  var flashedAt: Date? { cue?.target == .feet ? cue?.date : nil }
  var handAt: Date? { cue?.target == .hands ? cue?.date : nil }

  func belongs(to device: String?, since: Date?) -> Bool {
    guard let device, let since else { return false }
    return previous?.device == device && link == since
  }

  // Only sample the Mac inputs when the owner enabled the source. A locked
  // or sleeping display immediately ends presence, even with recent input.
  static func target(enabled: Bool, awake: @autoclosure () -> Bool,
                     idle: @autoclosure () -> TimeInterval?, limit: TimeInterval) -> Target? {
    guard enabled, awake() else { return .feet }
    guard let seconds = idle(), seconds.isFinite, seconds >= 0 else { return nil }
    return seconds < limit ? .hands : .feet
  }

  mutating func clearCue() { cue = nil }

  mutating func observe(
    _ value: Double?, date: Date, device: String, now: Date,
    calendar: Calendar = .current, connectedSince: Date? = nil,
    target: @autoclosure () -> Target?
  ) {
    if link != connectedSince { self = Self(); link = connectedSince }
    guard let value, value.isFinite, (0...200_000).contains(value), value.rounded() == value,
          !device.isEmpty, connectedSince.map({date >= $0}) ?? true,
          (0...3).contains(now.timeIntervalSince(date)) else { return }
    if let old = previous, old.device == device, date <= old.date { return }
    defer { previous = (value, date, device) }
    guard let old = previous, old.device == device,
          calendar.isDate(old.date, inSameDayAs: date), value >= old.value else {
      clearCue()
      return
    }
    let delta = value - old.value
    guard delta > 0 else { return }
    // The device can stay silent while the counter is unchanged. Keep the
    // first fresh increment after a pause, never a historical bulk import.
    let gap = date.timeIntervalSince(old.date)
    guard delta <= max(12, 4 * min(60, gap)), let target = target() else {
      clearCue()
      return
    }
    cue = (target, date)
  }

  static func intensity(at now:Date, last:Date?) -> Double {
    guard let last else {return 0}
    let age=now.timeIntervalSince(last)
    guard age>=0 && age<4.3 else {return 0}
    let value=min(1,(4.3-age)/1.2)
    return value*value*(3-2*value)
  }
}
