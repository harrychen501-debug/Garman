import Foundation

extension Instrument {
  static let headerHeight = 36
  static let pageTop = 64
  static let footerY = 367
  static let height = 404
  static let figureX = 108
  static let figureY = 83
  static let metricInk = [8, 7, 15, 7, 11, 11]

  // A single, empty-cell moat around the fill remains visible even at 100%.
  mutating func batteryGlyph(_ percent: Int?, _ x: Int, _ y: Int, charging: Bool = false) {
    let outline = percent == nil ? 14 : 10
    for k in 1...14 {
      dot(x + k, y, outline)
      dot(x + k, y + 8, outline)
    }
    for row in 1...7 {
      dot(x, y + row, outline)
      dot(x + 15, y + row, outline)
    }
    for row in 3...5 { dot(x + 17, y + row, outline) }
    guard let n = percent else { return }
    let count = n == 0 ? 0 : max(1, Int((Double(n) * 12 / 100).rounded()))
    let ink = charging ? 7 : n <= 15 ? 11 : 15
    for col in 0..<count { for row in 2...6 { dot(x + 2 + col, y + row, ink) } }
  }
  mutating func header(connected: Bool, demo: Bool, battery: Int?, charging: Bool = false, pending: String? = nil, showChatEntry:Bool = false) {
    let dx=max(0,columns-Self.width-(showChatEntry ? 72:0))
    let mark = [0, 3, 6, 10, 14, 8, 4, 7, 11, 6, 3]
    for (i, h) in mark.enumerated() { for j in 0...h { dot(14 + i * 2, 17 - h / 2 + j, 7) } }
    label("Garman", 41, 7, 9, 10, 2)
    if demo { label("DEMO", 120, 13, 11, 8) }
    let percent = connected ? battery.flatMap { (0...100).contains($0) ? $0 : nil } : nil
    let amount = percent.map { "\($0)%" } ?? "--"
    label(pending ?? "CIRQA", dx+179, 12, pending == nil ? 10 : 11)
    label(
      amount, dx+243 - Self.width(amount), 12,
      percent == nil ? 14 : (percent! <= 15 && !charging ? 11 : 10))
    batteryGlyph(percent, dx+249, 13, charging: charging)
    // The same two targets are available on both dashboards.
    let bt = connected && pending == nil ? 7 : 11
    icon([16, 24, 20, 146, 84, 56, 16, 56, 84, 146, 20, 24, 16], dx+287, 11, bt)
    if !connected && pending == nil {
      for i in 0...4 {
        dot(dx+299 + i, 15 + i, 11)
        dot(dx+303 - i, 15 + i, 11)
      }
    }
    for y in 11...23 { dot(dx+310, y, 1) }
    powerGlyph(dx+329,18)
    rule(35)
  }
  // Mirror one octant about both axes. Sides and base have the same
  // curvature, with a centred opening around the one-cell stem.
  mutating func powerGlyph(_ cx:Int,_ cy:Int) {
    for (a,b) in [(0,7),(1,7),(2,7),(3,6),(4,6),(5,5)] {
      for (x,y) in [(a,b),(b,a)] {
        for sign in [-1,1] {
          dot(cx+sign*x,cy+y,10)
          if x>=3 {dot(cx+sign*x,cy-y,10)}
        }
      }
    }
    for y in -8...0 {dot(cx,cy+y,10)}
  }
  mutating func conversationEntry(unread:Bool=false) {
    let x=columns-44
    for y in 11...23 {dot(x-28,y,1)}
    if unread {
      for y in 16...18 { for i in -1...1 { dot(x-20+i,y,11) } }
    }
    center("对话",x,12,7)
    for i in 0...4 {
      dot(x+19+i,13+i,7)
      dot(x+19+i,21-i,7)
    }
  }
  mutating func dateRail(
    _ day: ReviewWindow, yesterday: Bool, mode: String? = nil, update: Bool = false, centerTitle: String? = nil
  ) {
    let y = 44
    if yesterday {
      label(mode ?? "历史看板", 15, y, mode == nil ? 10 : 11, mode == nil ? 10 : 8)
      label("实时", columns-48, y, 7)
      for i in 0...4 {
        dot(columns-21 + i, y + 1 + i, 7)
        dot(columns-21 + i, y + 9 - i, 7)
      }
    } else {
      for i in 0...4 {
        dot(20 - i, y + 1 + i, 7)
        dot(20 - i, y + 9 - i, 7)
      }
      label("昨日", 28, y, 7)
      let width = update ? Self.width("可用更新") : mode.map{Self.width($0)} ?? 0
      if update {
        label("可用更新", columns-15-width, y, 11)
      } else if let mode {
        label(mode, columns-15-width, y, 10)
      }
    }
    let date = (yesterday ? "昨日   " : "") + day.dateLabel(yesterday: yesterday)
    center(centerTitle ?? date, columns/2, y, yesterday ? 11 : 9)
    rule(63)
  }
  enum KeyState: String, CaseIterable { case idle, hover, down }
  // The frame follows the same inset as the readouts. Only the ink changes
  // on hover or press, so the caption stays on the instrument grid.
  static let keyColumns = 14..<338
  static let keyRows = 3..<30
  static let actionColumns = [14..<173, 179..<338]
  static let actionTitles = ["一键分析", "询问"]
  static func actionPixels(_ index: Int, state: KeyState) -> [UInt8] {
    let strip = keyPixels(state)
    let x = actionColumns[index].lowerBound - keyColumns.lowerBound
    return (0..<keyRows.count).flatMap { y -> ArraySlice<UInt8> in
      let a = y * keyColumns.count + x
      return strip[a..<(a + actionColumns[index].count)]
    }
  }
  static func keyPixels(_ state: KeyState) -> [UInt8] {
    var grid = Instrument()
    grid.actions(-1, state: state)
    return keyRows.flatMap { y -> ArraySlice<UInt8> in
      let offset = (footerY + y) * width
      return grid.pixels[(offset + keyColumns.lowerBound)..<(offset + keyColumns.upperBound)]
    }
  }
  mutating func actions(_ tab: Int, _ extra: Int = 0, state: KeyState = .idle) {
    let line = Self.footerY + extra
    let (face, edge, text): (Int, Int, Int)
    switch state {
    case .idle: (face, edge, text) = (16, 4, 6)
    case .hover: (face, edge, text) = (2, 7, 9)
    case .down: (face, edge, text) = (5, 5, 0)
    }
    for (title, columns) in zip(Self.actionTitles, Self.actionColumns) {
      for y in Self.keyRows {
        let horizontal = y == Self.keyRows.lowerBound || y + 1 == Self.keyRows.upperBound
        for x in columns {
          let border = horizontal || x == columns.lowerBound || x + 1 == columns.upperBound
          dot(x, line + y, border ? edge : face)
        }
      }
      let tracking = 2
      let width = Self.width(title, 12) + tracking * (title.count - 1)
      var x = columns.lowerBound + (columns.count - width + 1) / 2
      for glyph in title {
        x = label(String(glyph), x, line + 10, text, 12) + tracking
      }
    }
  }
}
