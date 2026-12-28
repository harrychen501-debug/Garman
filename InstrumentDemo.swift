import Foundation

/// The demo switch is compiled into the preview only as a data source. In a
/// regular session the same UI consumes the watch model exclusively.
enum InstrumentDemo: Int, CaseIterable {
  case resting, moving, missing, change
  var label: String { ["静息", "活动", "缺测", "恢复波动"][rawValue] }
  var values: [String] {
    switch self {
    case .resting: return ["72", "15.2", "833", "98", "76", "28", "6842", "1430", "8", "8"]
    case .moving: return ["124", "24.0", "484", "97", "62", "", "6908", "1458", "9", "8"]
    case .change: return ["88", "17.1", "682", "97", "23", "54", "1164", "812", "0", "2"]
    case .missing: return ["", "", "", "", "", "", "", "", "", ""]
    }
  }
  var battery: Int? { [84, 15, nil, 100][rawValue] }
  func plot(_ i: Int) -> [Int: Double] {
    var points = [Int: Double]()
    for k in 0..<82 where !(31...41).contains(k) {
      if self == .missing && k > 55 { continue }
      if i == 2 && (42...57).contains(k) { continue }
      if self == .moving && i == 5 && k >= 54 { continue }
      let t = Double(k + i * 13)
      let a = sin(t / 7) + 0.52 * cos(t / 3.1) + 0.18 * sin(t * 2)
      let ramp = self == .moving ? max(0, min(1, (Double(k) - 54) / 16)) : 0
      var v = [
        72 + a * 3 + ramp * 52, 15 + cos(t / 9) + 0.22 * sin(t / 4) + ramp * 9,
        833 - a * 32 - ramp * 349,
        98 + round(a * 0.6) - ramp, 79 - floor(Double(k) / 21) - ramp * 14,
        28 + 4 * a + sin(t / 2) * 1.6 + ramp * 17,
      ][i]
      if self == .change {
        let weak: [Double] = [
          88 + a * 2.1, 17 + 0.2 * cos(t / 9), 682 - a * 18, 97 + round(a * 0.7),
          26 - floor(Double(k) / 21), 54 + 4 * a,
        ]
        v = weak[i]
      }
      points[k] = i == 1 ? (v * 10).rounded() / 10 : v.rounded()
    }
    if let last = Double(values[i]) { points[81] = last }
    return points
  }
  var report: String { answer(connected: true) }
}
