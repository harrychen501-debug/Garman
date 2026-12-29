import Foundation

/// Animation phases are illustrative. They are not ECG, steps per minute, or an
/// estimate of blood pressure. Missing or stale inputs do not produce a rhythm.
struct BodyFeedback: Equatable, Sendable {
  let expansion: Double
  let beat: Int
  let lungs: Int
  let foot: Int
  let luminance: Int

  init(
    seconds: Double, heart: Double?, respiration: Double?, energy: Double?, stepAge: Double?,
    reduceMotion: Bool = false
  ) {
    func cycle(_ rate: Double) -> Double {
      let t = seconds * rate / 60
      return t - floor(t)
    }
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
    default: break
    }
    // A small change to surface illumination only, without a health score.
    if base == 4 || base == 5 { return UInt8(base + luminance) }
    return UInt8(base)
  }
}

/// Only an actual increase on the same recent live stream may flash the feet.
/// Reconnecting, changing bands, or crossing midnight starts a new baseline.
struct StepFeedback {
  private var previous: (value: Double, date: Date, device: String)?
  private(set) var flashedAt: Date?
  mutating func observe(
    _ value: Double?, date: Date, device: String, now: Date, calendar: Calendar = .current
  ) {
    guard let value, value.isFinite, value >= 0, !device.isEmpty,
      (0...3).contains(now.timeIntervalSince(date))
    else {
      previous = nil
      flashedAt = nil
      return
    }
    if let old = previous, old.device == device, old.date == date, old.value == value { return }
    if let old = previous, old.device == device, calendar.isDate(old.date, inSameDayAs: date),
      date > old.date, date.timeIntervalSince(old.date) <= 60, value > old.value
    {
      flashedAt = date
    } else {
      flashedAt = nil
    }
    previous = (value, date, device)
  }
}
