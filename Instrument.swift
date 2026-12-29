import Foundation

enum LampFont {
  static let tables: [Int: [UInt16: [UInt8]]] = {
    var fonts = [Int: [UInt16: [UInt8]]]()
    for n in [8, 10, 12] {
      let url = (Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")).appendingPathComponent(
        "lamps\(n).bin")
      let path =
        FileManager.default.fileExists(atPath: url.path)
        ? url : URL(fileURLWithPath: "Resources/lamps\(n).bin")
      guard let bytes = try? Data(contentsOf: path) else { continue }
      var glyphs = [UInt16: [UInt8]]()
      for i in stride(from: 0, to: bytes.count - 34, by: 35) {
        glyphs[UInt16(bytes[i]) + UInt16(bytes[i + 1]) * 256] = Array(bytes[i + 2..<i + 35])
      }
      fonts[n] = glyphs
    }
    return fonts
  }()
  static func glyph(_ c: UInt16, _ size: Int) -> [UInt8] {
    tables[size]?[c] ?? tables[10]?[c] ?? tables[12]?[c] ?? tables[10]?[63] ?? [5]
  }
}
struct Instrument: Sendable {
  static let palette = [
    "050c0e", "173336", "15504f", "217973", "36aaa1", "57d4bf", "98ffe1", "5bf6d0", "ff6575",
    "e6fff5", "97bdbb", "ffc66b", "77404a", "765d35", "326563", "b5f8e8", "0f2b2a",
  ]
  static let ids = [
    "heartRate", "respiration", "hrv", "spo2", "bodyBattery", "stress", "steps", "calories",
    "daily.vigorousIntensityMinutes", "floors", "activeTime", "trainingReadiness",
  ]
  static let labels = [
    "心率", "呼吸频率", "心跳间隔", "血氧饱和度", "身体电量", "压力指数", "累计步数", "消耗热量", "高强度活动", "楼层", "活动时间",
    "训练准备度",
  ]
  static let units = [
    "bpm", "brpm", "ms", "%", "%", "%", "steps", "kcal", "min", "floors", "min",
    "%",
  ]
  // Slot 8 accepts only a dedicated vigorous counter, never the weighted
  // intensityMinutes service. Floors are collected for file
  // compatibility but not presented or included in an interpretation.
  static let metricIcons = [
      [198, 495, 511, 511, 254, 124, 56, 16], [16, 84, 214, 471, 471, 455, 455, 386],
      [0, 68, 68, 170, 273, 0, 511], [16, 56, 56, 124, 254, 254, 190, 124, 56],
      [12, 24, 48, 96, 254, 12, 24, 48, 96], [0, 56, 68, 130, 273, 273, 56, 0, 0],
    ]
  static let visible = Array(0...8)
  static let optionalMetrics = Array(10..<ids.count)
  static let totals = [2, 6, 7, 8]
  static let demo = InstrumentDemo.resting.values
  static let report = InstrumentDemo.resting.report
  static let width = 352
  var pixels: [UInt8]
  init(_ h: Int = 404) { pixels = Array(repeating: 0, count: 352 * h) }
  mutating func dot(_ x: Int, _ y: Int, _ ink: Int) {
    if x >= 0 && x < 352 && y >= 0 && y * 352 + x < pixels.count {
      pixels[y * 352 + x] = UInt8(ink)
    }
  }
  mutating func rule(_ y: Int) { for x in 14..<338 { dot(x, y, 1) } }
  static func width(_ text: String, _ size: Int = 10) -> Int {
    text.utf16.reduce(0) { $0 + Int(LampFont.glyph($1, size)[0]) }
  }
  @discardableResult mutating func label(
    _ text: String, _ x: Int, _ y: Int, _ ink: Int = 9, _ size: Int = 10, _ scale: Int = 1
  ) -> Int {
    var left = x
    for c in text.utf16 {
      let g = LampFont.glyph(c, size)
      for i in 1..<g.count where g[i] > 0 {
        for k in 0..<8 where g[i] & (128 >> k) != 0 {
          let a = left + (((i - 1) % 2) * 8 + k) * scale
          let b = y + ((i - 1) / 2) * scale
          for dy in 0..<scale { for dx in 0..<scale { dot(a + dx, b + dy, ink) } }
        }
      }
      left += Int(g[0]) * scale
    }
    return left
  }
  // Center the visible light cells. Font advances include side bearings,
  // so the bounding box of e.g. "1" can otherwise shift a whole pixel at 3x.
  static func inkBounds(_ text: String, _ size: Int) -> (low: Int, high: Int) {
    var origin = 0
    var low = Int.max
    var high = Int.min
    for c in text.utf16 {
      let g = LampFont.glyph(c, size)
      for j in 1..<g.count where g[j] != 0 {
        let x = origin + ((j - 1) % 2) * 8
        low = min(low, x + g[j].leadingZeroBitCount)
        high = max(high, x + 7 - g[j].trailingZeroBitCount)
      }
      origin += Int(g[0])
    }
    return low <= high ? (low, high) : (0, 0)
  }
  @discardableResult mutating func leading(
    _ text: String, _ x: Int, _ y: Int, _ ink: Int = 9, _ size: Int = 10, _ scale: Int = 1
  ) -> Int {
    // Optical left edge, even when the leading digit is "1" or a minus.
    let start = x - Self.inkBounds(text, size).low * scale
    return label(text, start, y, ink, size, scale)
  }
  // Unit x-height meets the numeral baseline. Descenders may occupy two
  // cells below it. Measure visible glyphs rather than pen advances so "1"
  // and a decimal point cannot alter the apparent gap.
  mutating func inlineReading(
    _ text: String, unit: String, left: Int, baseline: Int, color: Int,
    maxScale: Int, available: Int, gap: Int = 3
  ) {
    let missing = text == "--" || text.isEmpty
    let digits = missing ? "--" : text
    let number = Self.inkBounds(digits, 12)
    let suffix = Self.inkBounds(unit, 8)
    let cells = number.high - number.low + 1
    let reserve = missing ? 0 : gap + suffix.high - suffix.low + 1
    let scale = missing ? min(2, maxScale) : min(maxScale, max(1, (available - reserve) / cells))
    let y = baseline - 11 * scale + 1 - (missing && maxScale == 3 ? 6 : 0)
    leading(digits, left, y, missing ? 10 : color, 12, scale)
    if !missing { leading(unit, left + cells * scale + gap, baseline - 6, 10, 8) }
  }
  mutating func center(
    _ text: String, _ x: Int, _ y: Int, _ ink: Int = 9, _ size: Int = 10, _ scale: Int = 1
  ) {
    let range = Self.inkBounds(text, size)
    let start = x - ((range.low + range.high + 1) * scale - 1) / 2
    label(text, start, y, ink, size, scale)
  }
  mutating func icon(_ pattern: [Int], _ x: Int, _ y: Int, _ ink: Int) {
    for (j, row) in pattern.enumerated() {
      for i in 0..<9 where row & (256 >> i) != 0 { dot(x + i, y + j, ink) }
    }
  }
  // Display ranges only. Never clamp a stored measurement or the numeric readout.
  // The third plot is RMSSD, not the single RR interval used in the lower row.
  static let trendRanges: [ClosedRange<Int>] = [
    40...180, 4...32, 0...140, 86...100, 0...100, 0...100,
  ]
  mutating func plot(_ series: [Int: Double], _ x: Int, _ y: Int, _ ink: Int, metric: Int) {
    let range = Self.trendRanges[metric]
    let low = Double(range.lowerBound), high = Double(range.upperBound)
    let columns = 0..<TrendGrid.count
    guard let last = series.compactMap({ columns.contains($0.key) && $0.value.isFinite ? $0.key : nil }).max()
    else { return }
    for (k, v) in series where columns.contains(k) && v.isFinite {
      let position = (min(high, max(low, v)) - low) / (high - low)
      dot(x + k, y + 14 - Int((position * 14).rounded()), k == last && ink != 14 ? 9 : ink)
    }
  }
  mutating func panel(
    values: [String], plots: [[Int: Double]], connected: Bool, demo: Bool,
    tab: Int, variability: LiveHRV.Display, extra: [Int] = [], battery: Int? = nil,
    charging: Bool = false, batteryTime: String? = nil,
    date: ReviewWindow = DayReview.example.window, mode: String? = nil, update: Bool = false
  ) {
    header(connected: connected, demo: demo, battery: battery, charging: charging)
    dateRail(date, yesterday: false, mode: mode, update: update)
    let icons = Self.metricIcons
    for i in 0..<6 {
      let edge = i < 3 ? 14 : 256
      let y = 76 + (i % 3) * 78
      let ink = Self.metricInk[i]
      let title = i == 2 ? "HRV" : Self.labels[i]
      let mask = icons[i].reduce(0, |)
      let first = (0..<9).first { mask & (256 >> $0) != 0 } ?? 0
      icon(icons[i], edge - first, y + 1, ink)
      leading(title, edge + 14, y, 9)
      if i == 2 && connected && !demo && !variability.badge.isEmpty {
        leading(variability.badge, edge + 37, y + 2, 10, 8)
      }
      if i == 4,connected,let stamp=batteryTime,!values[i].isEmpty {
        leading(stamp,edge+59,y+2,10,8)
      }
      let value = i == 2 ? (connected ? variability.number : "--") : values[i]
      inlineReading(
        value, unit: Self.units[i], left: edge, baseline: y + 44, color: ink, maxScale: 3,
        available: i < 3 ? 85 : 82)
      plot(i == 2 ? variability.plot : plots[i], edge, y + 52, connected ? ink : 14, metric: i)
    }
    for i in 0..<120 {
      let a = Double(i) * Double.pi / 60
      let r = Double(i % 5 == 0 ? 4 : 1)
      for j in 0..<Int(r) {
        dot(
          176 + Int((66 - Double(j)) * cos(a)), Self.figureY + 108 + Int((66 - Double(j)) * sin(a)),
          i % 5 == 0 ? 14 : 1)
      }
    }
    for i in 0..<110 {
      let a = Double(i) * Double.pi / 55
      dot(176 + Int(40 * cos(a)), Self.figureY + 203 + Int(5 * sin(a)), 2)
    }
    rule(310)
    // The bottom strip spans the same 324 columns as the header and footer.
    for (r, group) in [Self.totals, extra].enumerated() where !group.isEmpty {
      let pitch = 324 / group.count
      let top = 310 + r * 57
      if r != 0 { rule(top) }
      for (col, i) in group.enumerated() {
        let x = 14 + pitch / 2 + col * pitch
        center(Self.labels[i], x, top + 6, 10)
        let value = values[i].isEmpty ? "--" : values[i]
        let scale = max(1, min(2, (pitch - 6) / max(1, Self.width(value, 12))))
        let baseline = top + 39
        center(value, x, baseline - 11 * scale + 1, i == 2 ? 15 : 9, 12, scale)
        center(Self.units[i], x, top + 43, 10, 8)
      }
    }
    actions(tab, extra.isEmpty ? 0 : 57)
  }
}
