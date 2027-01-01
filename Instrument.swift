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
      // The typeface's stock vertical arrows extend beyond its numerals.
      // Use short matching lamps in detail rows and the hover readout.
      let shaft:[UInt8]=n==12 ? [32,112,248,32,32,32,32]:n==10 ? [32,112,248,32,32]:[64,224,64,64]
      for arrow:UInt16 in [0x2191,0x2193] {
        var shape=[UInt8](repeating:0,count:33)
        shape[0]=n==8 ? 5:7
        for (j,bits) in (arrow==0x2191 ? shaft:Array(shaft.reversed())).enumerated() {
          shape[1+2*((n==8 ? 2:3)+j)]=bits
        }
        glyphs[arrow]=shape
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
    "平均心率", "呼吸频率", "心跳间隔", "血氧饱和", "身体电量", "压力指数", "累计步数", "消耗热量", "剧烈运动", "楼层", "活动时间",
    "训练准备度",
  ]
  static func liveLabel(_ i:Int)->String {
    if i==0 {return "实时心率"}
    if i==2 {return "心率变异"}
    return labels[i]
  }
  static func hrvBadge(_ text:String)->String {text.replacingOccurrences(of:"覆盖 ",with:"")}
  static let units = [
    "bpm", "brpm", "ms", "%", "%", "%", "steps", "kcal", "min", "floors", "min",
    "%",
  ]
  // A positive combined intensity total can't be split into moderate and
  // vigorous minutes. Only zero determines both components unambiguously.
  static func vigorousMinutes(separate: Double?, combined: Double?) -> Double? {
    if let separate {
      return (0...1440).contains(separate) && separate.rounded() == separate ? separate : nil
    }
    return combined == 0 ? 0 : nil
  }

  // Floors are collected for file compatibility only.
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
  // The Mac timers share the side columns with live readings. The scan,
  // foot ring, profile text and their interactive regions move as one.
  static let homeWidth=436
  static let homeShift=(homeWidth-width)/2
  static let homePitch=(homeWidth-28)/4
  static let homeLeft=14+(homePitch-85)/2
  static let homeRight=14+3*homePitch+(homePitch-82)/2
  static let screenTop=312
  static let screenLabelY=310
  static let homeRow=59
  static let homeFooterY=screenTop+homeRow+6
  static let totalsTop=310
  static let screenRows=homeWidth-homeFooterY
  static let homeFigureY=pageTop+11
  static func profileY(_ tall:Bool)->Int {screenTop+(tall ? screenRows:0)-24}
  let columns:Int
  var pixels: [UInt8]
  init(_ h: Int = 404,columns:Int=352) {
    self.columns=columns
    pixels = Array(repeating: 0, count: columns * h)
  }
  mutating func dot(_ x: Int, _ y: Int, _ ink: Int) {
    if x >= 0 && x < columns && y >= 0 && y * columns + x < pixels.count {
      pixels[y * columns + x] = UInt8(ink)
    }
  }
  mutating func rule(_ y: Int) { for x in 14..<(columns-14) { dot(x, y, 1) } }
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
    date: ReviewWindow = DayReview.example.window, mode: String? = nil, update: Bool = false,
    screen:ScreenTimeline?=nil,compactBody:Bool=false,weather:ProfileWeather?=nil
  ) {
    header(connected: connected, demo: demo, battery: battery, charging: charging)
    dateRail(date, yesterday: false, mode: mode, update: update,weather:weather)
    let icons = Self.metricIcons
    let margin = (columns-Self.width)/2
    let wide=columns==Self.homeWidth
    for i in 0..<6 {
      let edge = wide ? (i<3 ? Self.homeLeft:Self.homeRight) : (i<3 ? 14:256)
      let y = 76 + (i % 3) * 78
      let ink = Self.metricInk[i]
      let title = Self.liveLabel(i)
      let mask = icons[i].reduce(0, |)
      let first = (0..<9).first { mask & (256 >> $0) != 0 } ?? 0
      icon(icons[i], edge - first, y + 1, ink)
      leading(title, edge + 14, y, 9)
      if i == 2 && connected && !demo && !variability.badge.isEmpty {
        leading(Self.hrvBadge(variability.badge), edge + 58, y + 2, 10, 8)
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
    let large=wide && screen != nil && !compactBody
    let originY=wide ? Self.homeFigureY:Self.figureY
    let radius=large ? 85.0:66.0
    for i in 0..<120 {
      let a = Double(i) * Double.pi / 60
      let r = Double(i % 5 == 0 ? 4 : 1)
      for j in 0..<Int(r) {
        dot(
          176 + margin + Int((radius - Double(j)) * cos(a)), originY + (large ? 138:108) + Int((radius - Double(j)) * sin(a)),
          i % 5 == 0 ? 14 : 1)
      }
    }
    for i in 0..<110 {
      let a = Double(i) * Double.pi / 55
      dot(176 + margin + Int((large ? 51.0:40.0) * cos(a)), originY + (large ? 260:203) + Int((large ? 6.0:5.0) * sin(a)), 2)
    }
    let foot=wide ? Self.profileY(screen != nil):295
    for (title,anchor) in (wide ? [("呼吸训练",columns/2-39),("健康档案",columns/2+39)]:[("健康档案",columns/2)]) {
      center(title,anchor-4,foot,7)
      for i in 0...4 {
        dot(anchor+23+i,foot+1+i,7)
        dot(anchor+23+i,foot+9-i,7)
      }
    }
    if wide {for row in 0...10 {dot(columns/2,foot+row,14)}}
    if wide,let screen {
      screenUse(screen,top:Self.screenLabelY)
    }
    let start=wide ? Self.screenTop+(screen==nil ? 0:Self.screenRows) : Self.totalsTop
    rule(start)
    // Keep all totals evenly spaced, independent of the live chart width.
    for (r, group) in [Self.totals, extra].enumerated() where !group.isEmpty {
      let pitch = (columns-28) / group.count
      let top = start + r * (wide ? Self.homeRow:57)
      if r != 0 { rule(top) }
      for (col, i) in group.enumerated() {
        let x = 14 + pitch / 2 + col * pitch
        center(Self.labels[i], x, top + (wide ? 7:6), 10)
        let value = values[i].isEmpty ? "--" : values[i]
        let scale = max(1, min(2, (pitch - 6) / max(1, Self.width(value, 12))))
        let baseline = top + (wide ? 40:39)
        center(value, x, baseline - 11 * scale + 1, i == 2 ? 15 : 9, 12, scale)
        center(Self.units[i], x, top + (wide ? 44:43), 10, 8)
      }
    }
    if columns==Self.width { actions(tab, extra.isEmpty ? 0 : 57) }
  }

  // Two peer readings share the left and right columns with the sensor
  // values. The middle remains free for the larger rotating scan and its link.
  mutating func screenUse(_ screen:ScreenTimeline,top:Int=0) {
    let monitor=[511,257,257,257,257,257,511,16,124]
    let timer=[124,16,124,146,273,281,257,130,124]
    for k in 0..<2 {
      let edge=k==0 ? Self.homeLeft:Self.homeRight
      let value=max(0,k==0 ? screen.total:screen.continuous)
      let text=String(format:"%d:%02d",value/60,value%60)
      let ink=k==0 ? 7:15
      icon(k==0 ? monitor:timer,edge,top+1,ink)
      leading(k==0 ? "屏幕使用":"连续工作",edge+14,top,9)
      let range=Self.inkBounds(text,12)
      let scale=min(3,92/max(1,range.high-range.low+1))
      leading(text,edge,top+45-11*scale,ink,12,scale)
      let track=k==0 ? screen.day:screen.hour
      for x in track.dots.indices where track.dots[x] != nil {
        dot(edge+x,top+52,ink)
      }
    }
  }

  // The same button faces the direction of the action. No text in the divider.
  static func chatHandle(_ hover:Bool,open:Bool,unread:Bool=false)->Instrument {
    var button=Instrument(12,columns:24)
    let ink=hover ? 9:7
    for dx in -5...5 {button.dot(12+dx,open ? 3+abs(dx):8-abs(dx),ink)}
    if unread && !open {
      for y in 2...4 {for x in 21...23 {button.dot(x,y,11)}}
    }
    return button
  }
}

// Keep the arrow and composer on screen while either page scrolls separately.
// The popover is anchored at the top. Moving the separator up grows the chat by
// the same distance without moving that anchor or scaling either font.
struct ConversationLayout:Equatable {
  static let divider:CGFloat = 36
  static let initial:CGFloat = 0
  static let minimum:CGFloat = 204
  let height:CGFloat
  let top:CGFloat
  let chat:CGFloat
  let range:ClosedRange<CGFloat>
  init(board:CGFloat,drawer:CGFloat,available:CGFloat,open:Bool,preferred:CGFloat) {
    let limit=max(460,available.rounded(.down))
    height=min(limit,board+drawer+Self.divider+(open ? 300:0))
    let shared=height-Self.divider-drawer
    let minChat=max(Self.minimum,(shared-board).rounded(.up))
    let maxChat=max(minChat,(shared-166).rounded(.down))
    range=minChat...maxChat
    // With no saved size, end at a row boundary. The screen-use strip
    // and the totals stay intact on common laptop display sizes.
    let breaks:[CGFloat]=[board,653,555,451,336,220]
    let edge=breaks.first{$0<=board && $0<=shared-minChat} ?? 166
    let proposed=preferred.isFinite && preferred>0 ? preferred:shared-edge
    chat=open ? min(maxChat,max(minChat,proposed.rounded())):0
    top=shared-chat
  }
  func dragging(from start:CGFloat,translation:CGFloat)->CGFloat {
    min(range.upperBound,max(range.lowerBound,(start-translation).rounded()))
  }
}
