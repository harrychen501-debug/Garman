import Foundation

/// Each wrapped row uses the actual advances of the same bitmap font as the face.
struct PanelNotes {
  struct Row {
    let text: String
    let color: Int
    let height: Int
    let heading: Bool
  }
  static func rows(_ text: String) -> [Row] {
    let headings: Set<String> = [
      "你现在", "你最近的记录", "哪里变了", "和平时相比", "可能的原因", "你可以怎么做", "记录范围",
      "今天的状态", "昨晚到今天", "活动后的变化", "这些变化意味着什么", "放到更长时间看", "还有哪些线索", "现在的状态",
    ]
    var output = [Row]()
    for paragraph in text.components(separatedBy: "\n") {
      let title = paragraph.trimmingCharacters(in: .whitespacesAndNewlines)
      if title.isEmpty {
        output.append(Row(text: "", color: 10, height: 5, heading: false))
        continue
      }
      let plainTitle = title.trimmingCharacters(in: CharacterSet(charactersIn: "#* ：:"))
      let heading = headings.contains(plainTitle)
      let isKey = ["当前与变化  ", "个人对照  ", "夜间与恢复  ", "活动背景  ", "恢复背景  "].contains {
        title.hasPrefix($0)
      }
      let ink = heading ? (plainTitle == "你可以怎么做" ? 11 : 7) : isKey ? 7 : 9
      let wrapped = wrap(heading ? plainTitle : title)
      for (index, line) in wrapped.enumerated() {
        let last = index == wrapped.count - 1
        output.append(
          Row(text: line, color: ink, height: heading ? 19 : (last ? 17 : 15), heading: heading))
      }
    }
    return output
  }
  /// Chinese line breaking at character boundaries with non-starters,
  /// western words, units and clock ranges kept together when possible.
  static func wrap(_ text: String, limit: Int = 315) -> [String] {
    let chars = Array(text)
    let widths = chars.map { Instrument.width(String($0)) }
    let cannotStart = Set("。，、：；！？)]）］』」’”》〕】…％%°")
    let cannotEnd = Set("([（［「『‘“《〔【")
    let glue = Set("_.:+–-/~％%°")
    func word(_ c: Character) -> Bool {
      c.isASCII && (c.isLetter || c.isNumber) || glue.contains(c)
    }
    var lines = [String]()
    var start = 0
    while start < chars.count {
      while start < chars.count && chars[start].isWhitespace { start += 1 }
      guard start < chars.count else { break }
      var end = start
      var width = 0
      while end < chars.count, width + widths[end] <= limit {
        width += widths[end]
        end += 1
      }
      let hard = max(end, start + 1)
      if end < chars.count {
        while end > start
          && (cannotStart.contains(chars[end]) || cannotEnd.contains(chars[end - 1])
            || (word(chars[end]) && word(chars[end - 1])))
        { end -= 1 }
        if end == start { end = hard }
      }
      let line = String(chars[start..<end]).trimmingCharacters(in: .whitespaces)
      if !line.isEmpty { lines.append(line) }
      start = end
    }
    return lines
  }

  static func render(_ lines: [Row]) -> Instrument {
    let height = lines.reduce(0) { $0 + $1.height }
    var image = Instrument(max(1, height))
    var y = 0
    for line in lines {
      if line.heading {
        for j in 0...8 { image.dot(15, y + 6 + j, line.color) }
        image.label(line.text, 21, y + 5, line.color)
      } else {
        image.label(line.text, 15, y + 1, line.color)
      }
      y += line.height
    }
    return image
  }
}

extension Instrument {
  static let headings = ["体征分析", "询问", "手环连接", "客户端更新", "退出程序"]
  mutating func drawerBar(_ tab: Int, demo: Bool) {
    rule(0)
    let note = (tab == 0 || tab == 1) ? (demo ? "模拟解读" : "Codex") : ""
    label(Self.headings[tab], 15, 8, 7)
    label(note, 64, 9, 10, 8)
    label("收起", 316, 8, 10)
  }
}
