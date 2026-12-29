import Foundation

/// All rows share the same two time axes. A daily value is never stretched
/// into 24 hours of invented observations. The view has no selectable charts.
struct YesterdayBoard: Sendable {
  static let footerHeight = 25
  // The first screen gives sleep and charging priority. All plots are below
  // their own time scale, so the same row never has two different time axes.
  static let scoreStart = 126, liveStart = 241
  static let dayX = 138, dayWidth = 199
  static let detailPitch = 20, sectionHeight = 18
  static let activityStart = liveStart + 6 * detailPitch + sectionHeight
  static let workoutStart = activityStart + 3 * detailPitch
  static let detailPlot = 101, detailWidth = 56
  static let sections = [9, 10, 10, 5]
  static let baseHeight = workoutStart + detailPitch + 4 + footerHeight +
    sections.reduce(0) { $0 + sectionHeight + (($1 + 1) / 2) * detailPitch } +
    sectionHeight + 2 * detailPitch
  static func height(extra: [Int]) -> Int {
    baseHeight + (extra.count + (extra.count + 1) / 2) * detailPitch
  }
  // Heights and possible viewport edges are expressed in unscaled lamp rows.
  let rowEdges: [Int]
  func visibleHeight(available:CGFloat)->CGFloat {
    let upper=available-6
    if let row=rowEdges.last(where:{CGFloat($0)*1.5<=upper}) {
      let edge=CGFloat(row)*1.5
      if available-edge<=36 {return edge}
    }
    return available-12
  }
  static func edges(extra: Int) -> [Int] {
    var edges = [114, 150, 176, liveStart - sectionHeight]
    var y = liveStart
    for count in [6, 4 + extra] {
      for _ in 0..<count { y += detailPitch; edges.append(y) }
      y += sectionHeight
    }
    y += 2
    for (i, count) in sections.enumerated() {
      for _ in 0..<((count + (i == 2 ? extra : 0) + 1) / 2) {
        y += detailPitch
        edges.append(y)
      }
      y += sectionHeight
    }
    edges += [y + detailPitch, y + 2 * detailPitch + 2]
    return edges
  }
  struct Hint: Sendable, Codable {
    let x: Int, y: Int, w: Int, h: Int, name: String, text: String
  }
  let hints: [Hint]
  func hint(x: Int, y: Int) -> Hint? {
    hints.first { ( $0.x..<($0.x + $0.w) ).contains(x) && ( $0.y..<($0.y + $0.h) ).contains(y) }
  }
  static let demo:YesterdayBoard = example(wide:false)
  static let desktop:YesterdayBoard = example(wide:true)
  private static func example(wide:Bool)->YesterdayBoard {
    guard CommandLine.arguments.contains("--rest-showcase") else{return YesterdayBoard(InstrumentDemo.fullHistory(),wide:wide)}
    var book=ReviewArchive(now:InstrumentDemo.time,zone:InstrumentDemo.zone)
    let start=book.today.window.start.addingTimeInterval(3*3600)
    for i in 0...360 {
      let stamp=start.addingTimeInterval(Double(i*60))
      book.add("heartRate",at:stamp,value:Double(56+i%6),recovered:false)
      book.add("stress",at:stamp,value:Double(8+i%7),recovered:false)
      book.add("respiration",at:stamp,value:Double(14+i%4),recovered:false)
      if i%6==0{book.add("bodyBattery",at:stamp,value:Double(21+i/6),recovered:false)}
    }
    let span=SleepWindow(start:start,end:start.addingTimeInterval(21600),partial:true)
    book.confirmedSleep[ProfileFacts.key(span.end,zone:book.zone)]=span
    return YesterdayBoard(book,wide:wide)
  }
  struct Spot: Sendable, Codable {
    let x: Int, y: Int, w: Int, h: Int
    let texts: [String]
    func hit(_ a: Int, _ b: Int) -> String? {
      guard (x..<x + w).contains(a), (y..<y + h).contains(b) else { return nil }
      let i = Int((Double(a - x) * Double(texts.count - 1) / Double(w - 1)).rounded())
      return texts[i]
    }
  }
  let panel: Instrument
  let spots: [Spot]
  let words: [String]
  func hit(x: Int, y: Int) -> String? {
    for spot in spots { if let line = spot.hit(x, y) { return line } }
    return nil
  }
  static func readout(_ text: String,columns:Int=352) -> Instrument {
    var bar = Instrument(24,columns:columns)
    let limit=columns-94
    if Instrument.width(text,TypeSize.text)<=limit {
      bar.label(text,15,6,9,TypeSize.text)
    } else {
      // Long descriptions can wrap in the existing rail without shrinking the text.
      let words=text.split(separator:" ").map(String.init)
      var lines=[String]()
      var line=""
      for word in words {
        let joined=line.isEmpty ? word:line+" "+word
        if !line.isEmpty && Instrument.width(joined,TypeSize.text)>limit {
          lines.append(line);line=word
        } else {line=joined}
      }
      lines.append(line)
      for (index,l) in lines.prefix(2).enumerated(){
        bar.label(l,15,lines.count==1 ? 6:index*11,9,TypeSize.text)
      }
    }
    return bar
  }

  private static func duration(_ minutes:Int)->String {
    String(format:"%d:%02d",minutes/60,minutes%60)
  }
  // Fusion's 10-dot Chinese and 12-dot figures both light nine rows.
  // Keep these fixed throughout the board; column widths absorb long labels.
  private enum TypeSize {
    static let text=10, number=12, unit=10
  }

  private struct SleepHighlight {
    let name:String, icon:[Int], ink:Int, value:String, unit:String, caption:String, hint:String
    init(_ name:String,_ icon:[Int],_ ink:Int,_ value:String,_ unit:String,_ caption:String,_ help:String?=nil) {
      self.name=name;self.icon=icon;self.ink=ink;self.value=value;self.unit=unit
      self.caption=caption;self.hint=help ?? Instrument.metricExplanation(name)
    }
    func draw(on grid:inout Instrument,center x:Int) {
      let title=x-(13+Instrument.inkWidth(name,TypeSize.text))/2
      grid.icon(icon,title,75,ink)
      grid.leading(name,title+13,74,9,TypeSize.text)
      let up=value.hasPrefix("↑")
      let directed=up || value.hasPrefix("↓")
      let text=directed ? String(value.dropFirst()):value
      let number=Instrument.inkWidth(text,TypeSize.number)*2
      let suffix=unit.isEmpty ? 0:Instrument.inkWidth(unit,TypeSize.unit)+3
      let arrow=directed ? 13:0
      let left=x-(number+suffix+arrow)/2
      if directed {
        let shape=[16,56,124,254,511,16,16,16,16,16,16,16,16]
        grid.icon(up ? shape:Array(shape.reversed()),left,93,ink)
      }
      grid.leading(text,left+arrow,87,ink,TypeSize.number,2)
      if !unit.isEmpty {grid.leading(unit,left+arrow+number+3,100,10,TypeSize.unit)}
      grid.center(caption,x,116,value=="--" ? 10:15,TypeSize.text)
    }
  }

  init(_ archive: ReviewArchive, extra: [Int] = [], notice: String? = nil,wide:Bool=false) {
    // Grow the time axes, not the glyphs. Each hit region uses exactly the
    // same coordinates as its label, trend, or minute sample.
    let columns=wide ? Instrument.homeWidth : Instrument.width
    let more=columns-Instrument.width
    let rightMetric=180+more/2
    let third=110+more/3
    let pairWidth=166+more/2
    let detailNumber=wide ? 62:53
    let detailPlot=wide ? 121:Self.detailPlot
    let detailWidth=pairWidth-9-detailPlot
    let day = archive.yesterday
    let days = (1...56).reversed().map { archive.day($0) }
    let dates = DateFormatter()
    dates.locale = Locale(identifier: "en_US_POSIX")
    dates.calendar = Calendar(identifier: .gregorian)
    dates.timeZone = day.window.zone
    dates.dateFormat = "MM/dd"
    let labels = days.map { dates.string(from: $0.window.start) }
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.calendar = Calendar(identifier: .gregorian)
    clock.timeZone = day.window.zone
    clock.dateFormat = day.window.minutes == 1440 ? "HH:mm" : "HH:mm Z"
    let recovery = days.map { $0.last["sleepRecovery"]?.value }
    // Match the overnight battery and REM readings by wake date. The
    // device's REM assessment has no role in estimating elapsed time.
    let nights=days.enumerated().map { i,d in
      let night=RecoveryContext.night(endingOn:d,previous:i==0 ? archive.day(57):days[i-1])
      return (levels:night.chargeEndpoints,rem:night.stageMinutes.map{Double($0.rem)})
    }
    let sleepLevels=nights.map{$0.levels}
    let charge = sleepLevels.map { $0.map { $0.end - $0.start } }
    let quality = days.map { $0.last["sleepQuality"]?.value }
    let enabled = Instrument.optionalMetrics.filter { i in
      extra.contains(i) || days.contains { $0.last[Instrument.ids[i]] != nil }
    }
    let added=wide ? 22:0
    let height = Self.height(extra: enabled)+added
    rowEdges = Self.edges(extra: enabled.count).map{$0+added}
    var regions = [Hint]()
    func help(_ name: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, note: String? = nil) {
      let explanation = name=="呼吸频率" ? "全天有记录的时间里，平均每分钟呼吸几次。" : Instrument.metricExplanation(name)
      regions.append(Hint(x: x, y: y, w: w, h: h, name: name, text: note ?? explanation))
    }
    var grid = Instrument(height,columns:columns)
    var zones = [Spot]()
    var access = [String]()
    let today = archive.today
    let night = RecoveryContext.night(endingOn:today,previous:day)
    let recorded = night.recordedPeriod(in:today.window)
    let date = dates.string(from:today.window.start)
    let fallback=recorded==nil ? archive.observedSleep:nil
    let observedTitle=fallback.map{$0.title+"  "+$0.interval.period(today.window.zone)}
    let sleepTitle = recorded.map { "睡眠记录  " + $0 } ?? observedTitle ?? ("睡眠  " + date + "  时段未收到")
    grid.dateRail(day.window,yesterday:true,mode:notice,centerTitle:sleepTitle)
    let span = labels[0] + "–" + labels[55]
    let title = "昨日 " + labels[55] + "    " + span
    access.append(title)
    access.append(sleepTitle)
    func right(_ s: String, _ edge: Int, _ y: Int, _ ink: Int, _ size: Int = TypeSize.text) {
      grid.label(s, edge - Instrument.width(s, size), y, ink, size)
    }
    func formatted(_ name: String, _ value: Double?, _ digits: Int) -> String {
      guard let value else { return "--" }
      switch name {
      case "睡眠需求", "快速眼动": return String(format: "%d:%02d", Int(value) / 60, Int(value) % 60)
      case "HRV状态": return DayReview.hrvStatus(value) ?? "--"
      case "睡眠中断": return DayReview.disruption(value) ?? "--"
      case "电量消耗", "睡眠电量":
        // Daytime is stored as morning minus evening. Night is end minus start.
        let delta = name == "电量消耗" ? -value : value
        guard delta != 0 else { return "0" }
        let direction = delta > 0 ? "↑" : "↓"
        return direction + DayReview.number(abs(delta), decimals: delta.rounded() == delta ? 0 : 1)
      default: return DayReview.number(value, decimals: digits, signed: name == "皮温偏差" || name == "7日皮温")
      }
    }
    func withUnit(_ value: String, _ unit: String) -> String {
      guard value != "--", !unit.isEmpty else { return value }
      return value + (["%","步","次"].contains(unit) ? "" : " ") + unit
    }
    func batteryLevel(_ value: Double) -> String {
      DayReview.number(value, decimals: value.rounded() == value ? 0 : 1) + "%"
    }
    func spark(
      _ name: String, _ values: [Double?], unit: String, decimals: Int, color: Int, x: Int, y: Int,
      width: Int, height: Int = 19
    ) {
      let valid = values.compactMap { $0 }
      guard let lo = valid.min(), let hi = valid.max() else { return }
      let spread = max(hi - lo, decimals == 2 ? 0.2 : decimals == 1 ? 0.5 : 1)
      let mid = (lo + hi) / 2
      let last = values.lastIndex(where: { $0 != nil && (name != "剧烈运动" || ($0 ?? 0) > 0) })
      let detail: String
      switch name {
      case "睡眠电量": detail = "睡眠电量变化"
      case "睡眠总分", "睡眠恢复", "睡眠质量": detail = name + "（占满分比例）"
      default: detail = name
      }
      var tooltip = [String]()
      for (i, p) in values.enumerated() {
        if let p {
          let col = x + Int((Double(i) * Double(width - 1) / 55).rounded())
          let row = y + height / 2 - Int(((p - mid) * Double(height - 7) / spread).rounded())
          if name != "剧烈运动" || p > 0 { grid.dot(col, row, last == i ? 9 : color) }
          var reading = withUnit(formatted(name, p, decimals), unit)
          let levels: (start: Double, end: Double)?
          switch name {
          case "睡眠电量": levels = sleepLevels[i]
          case "电量消耗": levels = FitnessHistory.energyEndpoints(days[i])
          default: levels = nil
          }
          if let levels {
            reading = batteryLevel(levels.start) + " → " + batteryLevel(levels.end) + "  " + reading
          }
          tooltip.append(labels[i] + "   " + detail + "   " + reading)
        } else {
          tooltip.append(labels[i] + "   " + detail + "   缺测")
        }
      }
      zones.append(Spot(x: x, y: y, w: width, h: height, texts: tooltip))
    }
    let lineX = Self.dayX+(wide ? 18:0)
    let lineW = columns-15-lineX
    let spanSeconds = day.window.end.timeIntervalSince(day.window.start)
    func instant(_ column: Int) -> Date {
      day.window.start.addingTimeInterval((Double(column) + 0.5) * spanSeconds / Double(lineW))
    }
    func slots(_ start: Date, _ end: Date) -> Range<Int> {
      let left = day.window.index(start, columns: lineW) ?? 0
      let stop = Int(ceil(end.timeIntervalSince(day.window.start) * Double(lineW) / spanSeconds))
      return left..<min(lineW, max(left + 1, stop))
    }
    func napMinutes(_ day: DayReview) -> Double? {
      let naps = day.naps
      guard !naps.isEmpty,
        !zip(naps, naps.dropFirst()).contains(where: { ($0.end ?? $0.start) > $1.start })
      else { return nil }
      return Double(naps.compactMap(\.duration).reduce(0, +))
    }
    func minutes(_ day: DayReview) -> Double? {
      RecoveryContext.activityMinutes(day, cutoff: day.window.end).map(Double.init)
    }
    let totals = days.map(minutes)
    let events = day.activities.values.sorted { $0.start < $1.start }
    let count = events.isEmpty ? "" : String(events.count) + "次"
    let elapsed = DayReview.number(totals.last!)
    let profile = FitnessHistory(archive)
    func source(_ kind: FitnessTrend.Kind) -> [Double?] {
      if kind == .age { return profile.age()?.values ?? Array(repeating: nil, count: 56) }
      return profile.rows.first(where: { $0.kind == kind })?.values
        ?? Array(repeating: nil, count: 56)
    }
    func field(_ key: String) -> [Double?] { days.map { $0.last[key]?.value } }
    typealias Detail = (String, String, Int, [Double?])

    func reading(_ value:String,_ unit:String,at x:Int,center y:Int,ink:Int) {
      let missing=value=="--"
      let text=value.utf16.contains{$0>=0x4E00 && $0<=0x9FFF}
      let size=text ? TypeSize.text:TypeSize.number
      grid.leading(value,x,y-(text ? 5:missing ? 7:6),missing ? 14:ink,size)
      guard !missing,!unit.isEmpty else{return}
      let edge=x+Instrument.inkWidth(value,size)
      // A Chinese unit fills nine rows. Latin units share the digit baseline.
      let chinese=unit=="步" || unit=="次"
      grid.leading(unit,edge+(chinese ? 1:2),y-(chinese ? 5:4),10,TypeSize.unit)
    }

    let icons = Instrument.metricIcons
    let moon = [28, 48, 96, 96, 98, 51, 31, 14]
    let star = [16, 16, 56, 511, 254, 124, 108, 198, 130]
    let steps = [96, 240, 240, 99, 15, 111, 102, 0, 6]
    let timer = [56, 16, 125, 130, 146, 154, 130, 124]
    let active = [56, 56, 16, 122, 148, 48, 72, 136, 264]
    let flame = [8, 24, 56, 114, 246, 238, 198, 108, 56]
    let dailyIcons = icons + [steps, flame, active, [], timer, star]
    let pace = Self.detailPitch
    let dy = enabled.count * pace
    let workout = Self.workoutStart + dy + added
    let scoreY = Self.scoreStart+added
    let nameX = 14, numberX = wide ? 90:82
    let scores = field("sleepScore")
    let sleepScore = today.last["sleepScore"]?.value
    let levels = recorded == nil ? fallback?.levels : night.chargeEndpoints
    let gain = formatted("睡眠电量",levels.map { $0.end - $0.start },1)
    func metricTitle(_ name: String, _ icon: [Int], _ x: Int, _ y: Int, _ ink: Int) {
      grid.icon(icon, x, y + 1, ink)
      grid.leading(name, x + 13, y, 9,TypeSize.text)
    }
    // One sleep period, one score, one energy change. The dated 56-day
    // comparison still uses completed days, without borrowing their values.
    let durationOnly=sleepScore==nil && fallback != nil
    let energyName=fallback?.confirmed==false ? "电量变化":"睡眠电量"
    let leftTitle=durationOnly ? (fallback?.interval.partial==true ? "记录时长":"睡眠时长"):"睡眠总分"
    if wide {
      var highlights=[SleepHighlight]()
      if let raw=sleepScore {
        let grade=raw>=90 ? "优秀":raw>=80 ? "良好":raw>=60 ? "一般":"较差"
        let value=DayReview.number(raw)
        highlights.append(SleepHighlight("睡眠总分",moon,7,value,"%",grade))
        access.append("睡眠总分 "+value+"%")
      } else if let piece=fallback {
        let value=Self.duration(Int(piece.interval.end.timeIntervalSince(piece.interval.start)/60))
        let help=piece.interval.partial ? "这段时间有记录，只涵盖一部分睡眠。":"按这段记录的起止时间计算，按小时和分钟显示。"
        highlights.append(SleepHighlight(leftTitle,moon,7,value,"",piece.confirmed ? "你确认的":"推测",help))
        access.append(leftTitle+" "+value)
      } else {
        let reason=archive.failedFiles>0 ? "记录未读全":"暂未收到"
        highlights.append(SleepHighlight("睡眠总分",moon,10,"--","",reason,"睡眠总分由手环提供，收到后自动显示。"))
        access.append("睡眠总分 "+reason)
      }
      if let levels {
        let ends=batteryLevel(levels.start)+" → "+batteryLevel(levels.end)
        let note=fallback==nil ? "这一觉身体电量的变化。下方是入睡和醒来时的电量。":"这里只算这段记录首尾两次电量的差值。"
        highlights.append(SleepHighlight(energyName,icons[4],11,gain,"%",ends,note))
        access.append(energyName+" "+withUnit(gain,"%")+"  "+ends)
      } else if fallback==nil {
        highlights.append(SleepHighlight(energyName,icons[4],10,"--","","暂未收到","有入睡和醒来时的电量记录后显示。"))
      }
      if recorded != nil,let stages=night.stageMinutes {
        let length=Self.duration(stages.asleep)
        let awake="清醒"+ProfileDay.duration(stages.awake).replacingOccurrences(of:" ",with:"")
        let deep=Self.duration(stages.deep)
        let percent=Int((Double(stages.deep)*100/Double(stages.asleep)).rounded())
        let portion="占睡眠"+String(percent)+"%"
        highlights.append(SleepHighlight("睡眠时长",timer,15,length,"",awake,"把浅睡、深睡和快速眼动睡眠相加，扣除中途清醒的时间。"))
        highlights.append(SleepHighlight("深睡时长",[15,48,64,135,136,136,70,48,15],7,deep,"",portion,"手环记录为深睡的时长。占比按深睡分钟数除以睡眠时长计算。"))
        access.append("睡眠时长 "+length+"  "+awake)
        access.append("深睡时长 "+deep+"  "+portion)
      }
      let span=(columns-28)/highlights.count
      for (index,item) in highlights.enumerated() {
        let x=14+span*index
        item.draw(on:&grid,center:x+span/2)
        regions.append(Hint(x:x,y:68,w:span,h:61,name:item.name,text:item.hint))
      }
    } else {
      metricTitle(leftTitle,moon,14,72,7)
      if fallback==nil || levels != nil {metricTitle(energyName,icons[4],rightMetric,72,11)}
      if let raw=sleepScore {
        let percent=DayReview.number(raw)
        grid.inlineReading(percent,unit:"%",left:14,baseline:108,color:7,maxScale:2,available:83)
        let grade = raw >= 90 ? "优秀" : raw >= 80 ? "良好" : raw >= 60 ? "一般" : "较差"
        grid.leading(grade,wide ? 84:74,99,6)
        access.append("睡眠总分 " + percent + "%")
      } else if let item=fallback {
        let minutes=Int(item.interval.end.timeIntervalSince(item.interval.start)/60)
        let length=String(format:"%d:%02d",minutes/60,minutes%60)
        grid.inlineReading(length,unit:"",left:14,baseline:108,color:7,maxScale:2,available:86)
        grid.leading(item.confirmed ? "你确认的":"推测",99,99,6,TypeSize.text)
        access.append(leftTitle+" "+length)
      } else {
        let reason = archive.failedFiles > 0 ? "记录未读全" : "暂未收到"
        grid.leading(reason,14,93,10,12)
        access.append("睡眠总分 " + reason)
      }
      if fallback==nil || levels != nil {grid.inlineReading(gain,unit:"%",left:rightMetric,baseline:108,color:11,maxScale:2,available:79)}
      if let levels {
        let ends = batteryLevel(levels.start) + " → " + batteryLevel(levels.end)
        right(ends,columns-16,99,10)
        access.append(energyName+" " + withUnit(gain,"%") + "  " + ends)
      }
      let leftHelp=durationOnly ? "这一段有记录的时间，按小时和分钟显示。":
        (sleepScore==nil ? "这次睡眠总分还没传到 Mac，收到后会自动显示。":Instrument.metricExplanation("睡眠总分"))
      regions.append(Hint(x:14,y:68,w:156+more/2,h:44,name:leftTitle,text:leftHelp))
      if fallback==nil || levels != nil {
        let memo=fallback==nil ? (levels==nil ? "需要这一觉开始和结束时的电量记录。":Instrument.metricExplanation("睡眠电量")):"只算这段时间首尾两次电量的差值。"
        regions.append(Hint(x:rightMetric,y:68,w:157+more/2,h:44,name:energyName,text:memo))
      }
    }
    let phaseName=fallback==nil ? "睡眠分期":"电量走势"
    grid.leading(phaseName,14,scoreY+4,10,TypeSize.text)
    if fallback==nil {help("睡眠分期",14,scoreY,lineX-18,19)}
    else {regions.append(Hint(x:14,y:scoreY,w:lineX-18,h:19,name:phaseName,text:"只画手环测到的电量。横轴从昨天中午到今天中午。"))}
    access.append(phaseName)
    // Local noon to local noon keeps the two sides of midnight together,
    // including on 23/25-hour days. Never draw a line through absent stages.
    var calendar = Calendar(identifier:.gregorian)
    calendar.timeZone = today.window.zone
    func noon(_ window: ReviewWindow) -> Date {
      calendar.date(bySettingHour:12,minute:0,second:0,of:window.start) ?? window.start
    }
    let left=noon(day.window), rightEdge=noon(today.window)
    let length=rightEdge.timeIntervalSince(left)
    func position(_ stamp: Date) -> Int {
      Int(floor(stamp.timeIntervalSince(left)*Double(lineW)/length))
    }
    let evening=calendar.date(bySettingHour:18,minute:0,second:0,of:day.window.start) ?? left
    let dawn=calendar.date(bySettingHour:6,minute:0,second:0,of:today.window.start) ?? rightEdge
    for (i,stamp) in [left,evening,today.window.start,dawn,rightEdge].enumerated() {
      let x=lineX+min(lineW-1,max(0,position(stamp)))
      grid.center(["12","18","00","06","12"][i],x+(i == 0 ? 5 : i == 4 ? -5 : 0),scoreY-11,10,TypeSize.text)
      grid.dot(x,scoreY+16,14)
      grid.dot(x,scoreY+17,14)
    }
    let moment=DateFormatter()
    moment.locale=Locale(identifier:"en_US_POSIX"); moment.calendar=calendar
    moment.timeZone=today.window.zone
    moment.dateFormat = day.window.minutes == 1440 && today.window.minutes == 1440 ? "MM/dd HH:mm" : "MM/dd HH:mm Z"
    var stageText=(0..<lineW).map {
      moment.string(from:left.addingTimeInterval((Double($0)+0.5)*length/Double(lineW))) + "   无睡眠记录"
    }
    if let item=fallback {
      let points=[day,today].flatMap{$0.track("bodyBattery").points.values}.filter{
        $0.date>=item.interval.start && $0.date<=item.interval.end
      }.sorted{$0.date<$1.date}
      stageText=stageText.map{$0.replacingOccurrences(of:"无睡眠记录",with:"")}
      for r in points {
        let x=position(r.date)
        if x>=0 && x<lineW {
          grid.dot(lineX+x,scoreY+14-min(12,max(0,Int((r.value*0.12).rounded()))),11)
          stageText[x]=moment.string(from:r.date)+"   身体电量 "+DayReview.number(r.value)+"%"
        }
      }
    }
    var stages=[Int:DayReview.Reading]()
    for r in night.stages {
      let x=position(r.date)
      guard (0..<lineW).contains(x), (stages[x]?.date ?? .distantPast) < r.date else { continue }
      stages[x]=r
    }
    for (x,r) in stages {
      let value=Int(r.value)
      grid.dot(lineX+x,scoreY+3+[0,0,2,3,1][value]*3,[0,11,5,4,15][value])
      stageText[x]=moment.string(from:r.date)+"   "+["","清醒","浅睡","深睡","快速眼动"][value]
    }
    for nap in day.naps + today.naps {
      guard let end=nap.end, end > left, nap.start < rightEdge else { continue }
      let first=max(0,position(nap.start))
      let stop=min(lineW,max(first+1,Int(ceil(end.timeIntervalSince(left)*Double(lineW)/length))))
      guard first < stop else { continue }
      for x in first..<stop where stages[x] == nil {
        grid.dot(lineX+x,scoreY+13,11)
        stageText[x]=moment.string(from:nap.start)+"–"+clock.string(from:end)+"   小睡   "+nap.sourceLabel
      }
    }
    zones.append(Spot(x:lineX,y:scoreY,w:lineW,h:19,texts:stageText))

    let ids = Instrument.visible + enabled
    func heading(_ name: String, _ row: Int) {
      let y = row - Self.sectionHeight
      grid.rule(y)
      grid.leading(name, nameX, y + 4, 7, TypeSize.text)
      grid.leading("昨日", numberX, y + 4, 10, TypeSize.text)
      for (i, tick) in ["00", "06", "12", "18", "24"].enumerated() {
        let x = lineX + Int((Double(lineW - 1) * Double(i) / 4).rounded())
        grid.center(tick, x + (i == 0 ? 5 : i == 4 ? -5 : 0), y + 4, 10, TypeSize.text)
      }
    }
    heading("全天变化", Self.liveStart+added)
    heading("活动", Self.activityStart+added)
    var dailyRows = [Detail]()
    for (j, i) in ids.enumerated() {
      // FIT 55.34 is separate from the weighted service-10 counter.
      // Its last observation is not a sum of the day's messages. Keep
      // one source across the entire chart, including days with gaps.
      let useMonitor =
        i == 8 && day.last[Instrument.ids[8]] == nil
        && (!day.track("vigorousMinutes").points.isEmpty
          || !days.contains { $0.last[Instrument.ids[8]] != nil })
      let id = useMonitor ? "vigorousMinutes" : Instrument.ids[i]
      let name = Instrument.labels[i]
      let unit = i == 6 ? "步" : Instrument.units[i]
      let y = Self.liveStart + added + j * Self.detailPitch + (j >= 6 ? Self.sectionHeight : 0)
      let ink = i < 6 ? Instrument.metricInk[i] : 9
      let precision = i == 1 ? 1 : 0
      let daily = day.track(id)
      let series = days.map { d -> Double? in
        if useMonitor { return d.track(id).points.values.max { $0.date < $1.date }?.value }
        return i < 6 ? d.track(id).mean : d.last[id]?.value
      }
      let value = DayReview.number(series[55], decimals: precision)
      dailyRows.append((name, unit, precision, series))
      metricTitle(name, dailyIcons[i], 14, y + 4, i < 6 ? ink : 7)
      help(name, 14, y, lineX - 18, pace)
      reading(value,unit,at:numberX,center:y+9,ink:ink)
      access.append(name + " " + value + unit)
      let bins = daily.plot(window: day.window, columns: lineW)
      if i == 8 {
        // A bar marks the report of an increase, never an inferred workout.
        let changes = Self.vigorousChanges(daily, window: day.window,columns:lineW)
        let peak = changes.values.map { $0.end.value - $0.start.value }.max() ?? 1
        var titles = [String]()
        for column in 0..<lineW {
          let key = "   " + name + "   "
          guard let p = bins[column] else {
            titles.append(clock.string(from: instant(column)) + key + "缺测")
            continue
          }
          let total = "累计" + DayReview.number(p.value) + "分钟"
          if let pair = changes[column] {
            let gain = pair.end.value - pair.start.value
            let height = 3 + Int((11 * gain / peak).rounded())
            for step in 0..<height {
              grid.dot(lineX + column, y + 16 - step, pair.end.recovered ? 11 : 7)
            }
            let span = clock.string(from: pair.start.date) + "–" + clock.string(from: pair.end.date)
            let extra = "+" + DayReview.number(gain) + "分钟"
            let line = span + key + extra + " " + total
            // Clock offsets can be needed twice on a daylight-saving transition.
            titles.append(Instrument.width(line) <= 255 ? line :
              clock.string(from: pair.end.date) + key + extra + " " + total)
          } else {
            titles.append(clock.string(from: p.date) + key + total)
          }
        }
        zones.append(Spot(x: lineX, y: y, w: lineW, h: Self.detailPitch, texts: titles))
      } else if let bounds = daily.bounds {
        // A marker is a single reading. The value column and multi-day
        // series, in contrast, use that day's mean.
        let pointName = id=="heartRate" ? "心率":name
        let mid = (bounds.low + bounds.high) / 2
        let spread = max(1, bounds.high - bounds.low)
        let latest = bins.keys.max()
        var titles = [String]()
        for i in 0..<lineW {
          if let p = bins[i] {
            let h = Int(((p.value - mid) * 13 / spread).rounded())
            grid.dot(lineX + i, y + 9 - h, latest == i ? 9 : p.recovered ? 11 : 7)
            let source = p.recovered ? "补录" : "直连"
            titles.append(
              clock.string(from: p.date) + "   " + pointName + "   "
                + withUnit(DayReview.number(p.value, decimals: precision),unit) + "   " + source)
          } else {
            let time = day.window.start.addingTimeInterval(
              (Double(i) + 0.5) * day.window.end.timeIntervalSince(day.window.start)
                / Double(lineW))
            titles.append(clock.string(from: time) + "   " + pointName + "   缺测")
          }
        }
        zones.append(Spot(x: lineX, y: y, w: lineW, h: Self.detailPitch, texts: titles))
      }

    }
    metricTitle("运动时长", timer, 14, workout + 4, 7)
    let countHelp=count.isEmpty ? nil:"当天记录了"+count+"运动，时长相加。少于半分钟的不计。"
    help("运动时长",14,workout,lineX-18,pace,note:countHelp)
    reading(elapsed,"min",at:numberX,center:workout+9,ink:9)
    if !count.isEmpty {
      let after=numberX+Instrument.inkWidth(elapsed,TypeSize.number)+Instrument.width("min",TypeSize.unit)+8
      if after+Instrument.width(count,TypeSize.text)<lineX-2 {
        grid.leading(count,after,workout+4,10,TypeSize.text)
      }
    }
    access.append("运动时长 " + elapsed + "min" + (count.isEmpty ? "":"  "+count))
    var timeTexts = (0..<lineW).map { clock.string(from: instant($0)) + "   无运动记录" }
    for event in events {
      let duration = event.timerSeconds.map { String($0 / 60) + " min" } ?? ""
      let title =
        clock.string(from: event.start) + "–" + clock.string(from: event.end) + "   " + event.name
        + "   " + duration
      access.append(title)
      for x in slots(event.start, event.end) {
        grid.dot(lineX + x, workout + 9, 11)
        timeTexts[x] = title
      }
    }
    zones.append(Spot(x: lineX, y: workout, w: lineW, h: 19, texts: timeTexts))


    func compact(_ name: String, _ icon: [Int], _ color: Int, _ x: Int, _ y: Int, _ value: String, _ unit: String) {
      let center=y+10
      grid.icon(icon,x,center-4,color)
      grid.leading(name,x+13,center-5,9,TypeSize.text)
      // The three value columns share one offset, regardless of label length.
      let numberOffset=wide ? 63:56
      reading(value,unit,at:x+numberOffset,center:center,ink:9)
      let note:[String:String]=[
        "睡眠心率":"上方睡眠时段内每分钟心率的中位数。",
        "睡眠呼吸":"上方睡眠时段内每分钟呼吸次数的中位数。",
        "睡眠压力":"上方睡眠时段内身体压力的中位数。"]
      help(name, x, y, third-6, 20, note:note[name])
    }
    grid.rule(149+added)
    if let piece=fallback,today.last["sleepQuality"]==nil,today.last["sleepRecovery"]==nil {
      let raw:[(String,[Int],Int,Double?,String)]=[
        ("睡眠心率",icons[0],8,piece.pulse,"bpm"),("睡眠压力",icons[5],11,piece.stress,"%"),
        today.last["nightHRV"] != nil ? ("夜间HRV",icons[2],15,today.last["nightHRV"]?.value,"ms"):
        ("睡眠呼吸",icons[1],7,piece.breathing,"brpm")]
      for (i,r) in raw.filter({$0.3 != nil}).enumerated() {
        let value=DayReview.number(r.3,decimals:["睡眠呼吸","夜间HRV"].contains(r.0) ? 1:0)
        compact(r.0,r.1,r.2,14+third*i,153+added,value,r.4)
        access.append(r.0+" "+value+" "+r.4)
      }
    } else {
      compact("睡眠质量", star, 7, 14, 153+added, DayReview.number(today.last["sleepQuality"]?.value), "%")
      compact("睡眠恢复", [120, 132, 258, 263, 0, 448, 129, 66, 60], 6, 14+third*1, 153+added, DayReview.number(today.last["sleepRecovery"]?.value), "%")
      compact("夜间HRV", icons[2], 15, 14+third*2, 153+added, DayReview.number(today.last["nightHRV"]?.value, decimals: 1), "ms")
    }
    grid.rule(176+added)
    grid.center("昨日   " + day.window.dateLabel(yesterday:true),columns/2,181+added,10)
    grid.rule(194+added)
    compact("静息心率", icons[0], 8, 14, 198+added, DayReview.number(field("dayRestingHR")[55]), "bpm")
    compact("累计步数", steps, 7, 14+third*1, 198+added, DayReview.number(dailyRows[6].3[55]), "步")
    compact("剧烈运动", active, 11, 14+third*2, 198+added, DayReview.number(dailyRows[8].3[55]), "min")
    let sleepRows: [Detail] = [
      ("睡眠总分", "%", 0, scores), ("睡眠电量", "%", 1, charge),
      ("睡眠质量", "%", 0, quality), ("睡眠恢复", "%", 0, recovery),
      ("睡眠需求", "", 0, field("sleepNeed")), ("小睡时间", "min", 0, days.map(napMinutes)),
      ("睡眠中断", "", 0, field("disruptionSeverity")), ("醒来次数", "次", 0, field("awakenings")),
      ("快速眼动", "", 0, nights.map{$0.rem}),
    ]
    let nightRows: [Detail] = [
      ("夜间HRV", "ms", 1, field("nightHRV")), ("静息心率", "bpm", 0, field("dayRestingHR")),
      ("睡眠心率", "bpm", 0, source(.nightPulse)), ("睡眠呼吸", "brpm", 1, source(.breathing)),
      ("睡眠压力", "%", 1, field("sleepStress")), ("皮温偏差", "°C", 2, field("skinDelta")),
      ("7日HRV", "ms", 1, field("weeklyHRV")), ("最高HRV", "ms", 1, field("highHRV")),
      ("HRV状态", "", 0, field("hrvStatus")), ("7天静息", "bpm", 0, field("restingHR")),
    ]
    let other: [Detail] = [
      ("电量消耗", "%", 0, source(.energy)), ("步行缓和", "bpm", 1, source(.drop)),
      ("HRV下限", "ms", 1, field("balancedHRVLow")), ("HRV上限", "ms", 1, field("balancedHRVHigh")),
      ("7日皮温", "°C", 2, field("skinWeekDelta")),
    ]
    dailyRows.append(("运动时长", "min", 0, totals))
    let fitness: [Detail] = [
      ("VO₂max", "mL/kg/min", 1, source(.vo2)), ("体能年龄", "yr", 0, source(.age)),
    ]
    func detail(_ item: Detail, x: Int, y: Int, plot: Int, width: Int) {
      let (name, unit, digits, series) = item
      let value=formatted(name,series[55],digits)
      grid.leading(name,x,y+4,10,TypeSize.text)
      help(name, x, y, plot - x - 1, pace)
      reading(value,unit,at:x+detailNumber,center:y+9,ink:name=="体能年龄" ? 11:9)
      access.append(name + " " + withUnit(value, unit))
      spark(name, series, unit: unit, decimals: digits, color: name == "体能年龄" ? 11 : 5,
            x: plot, y: y, width: width, height: Self.detailPitch)
    }

    var cursor = workout + pace + 2
    func block(_ title: String, _ list: [Detail], wide: Bool = false) {
      grid.rule(cursor)
      grid.leading(title, 14, cursor + 4, 7, TypeSize.text)
      grid.leading("昨日", 14+detailNumber, cursor + 4, 10, TypeSize.text)
      if !wide {
        right(span, 5+pairWidth, cursor + 4, 7)
        grid.leading("昨日", 14+pairWidth+detailNumber, cursor + 4, 10, TypeSize.text)
      }
      right(span, columns-15, cursor + 4, 7)
      cursor += Self.sectionHeight
      for (j, item) in list.enumerated() {
        let x = wide ? 14 : 14 + (j % 2) * pairWidth
        let y = cursor + (wide ? j : j / 2) * pace
        let plot=wide ? lineX+12:x+detailPlot
        let single=wide || (j==list.count-1 && j%2==0 && item.0=="快速眼动")
        detail(item,x:x,y:y,plot:plot,width:single ? columns-15-plot:detailWidth)
      }
      cursor += (wide ? list.count : (list.count + 1) / 2) * pace
    }
    block("睡眠趋势", sleepRows)
    block("夜间体征", nightRows)
    block("体征与活动", dailyRows)
    block("恢复与体能", other)
    block("体能", fitness, wide: true)
    assert(cursor + 2 == height - Self.footerHeight)
    self.hints = regions
    if let notice { access.append(notice) }
    self.panel = grid
    self.spots = zones
    self.words = access
  }
}

private extension Instrument {
  static func inkWidth(_ text: String, _ size: Int) -> Int {
    guard !text.isEmpty else { return 0 }
    let bounds = inkBounds(text, size)
    return bounds.high - bounds.low + 1
  }
}

extension Instrument {
  static let shortNotes: [String: String] = [
    "屏幕使用":"今天用这台Mac的总时长。悬停亮点可看每段时间。",
    "连续工作":"下方看最近一小时。锁屏、熄屏或3分钟无操作就重计。",
    "睡眠总分": "看时长、深浅睡、快速眼动、身体压力和夜间醒来情况。",
    "睡眠质量": "睡得稳不稳，看睡眠阶段、心跳变化和夜里醒来情况。",
    "睡眠恢复": "睡着时身体有多放松，看夜里的压力和恢复。",
    "睡眠电量": "这一觉身体电量涨了多少。箭头表示升降。",
    "睡眠分期": "从昨天中午到今天中午，按时间看夜间睡眠和小睡。",
    "夜间HRV": "整晚心跳间隔的变化程度，单位是毫秒。",
    "实时心率": "手环最近一次测到的心率，每分钟心跳几次。",
    "平均心率": "每天有记录的每分钟心率取平均，包含活动和休息。",
    "静息心率": "手环记录的当天安静休息时的心率。",
    "7天静息": "最近七天的平均静息心率，包含当天。",
    "呼吸频率": "手环最新测得的每分钟呼吸次数。一吸一呼算一次。",
    "心跳间隔": "两次心跳之间隔了多少毫秒。",
    "HRV": "最近一分钟，每次心跳的间隔变化有多大。",
    "SpO₂": "血氧饱和度，血液里携带氧气的血红蛋白占比。",
    "身体电量": "手环估算的精力水平，越高表示精力越充足。",
    "压力指数": "身体承受的压力，数值越高表示压力越大。",
    "累计步数": "从当天零点起，手环一共记了多少步。",
    "消耗热量": "全天消耗的热量，包括休息和活动，单位是千卡。",
    "剧烈运动": "手环自动记录。短柱只标出累计分钟数增加的时刻。",
    "活动时间": "手环累计的日常活动时长，走动也可能计入。",
    "训练准备度": "手环估算你为训练做好了多少准备。",
    "运动时长": "当天记录的运动一共持续了多久。少于半分钟的不计。",
    "睡眠需求": "建议睡多久，按小时和分钟显示。",
    "小睡时间": "这一天几次小睡合计的分钟数。",
    "快速眼动": "这一觉处于快速眼动睡眠的总时长，按小时和分钟显示。",
    "睡眠心率": "睡着时的典型心率，每分钟心跳次数的中位数。",
    "睡眠呼吸": "睡着时每分钟呼吸次数的中位数。",
    "睡眠中断": "整晚睡眠受干扰的程度，分为无、低、中、高。",
    "醒来次数": "手环记录到这一觉中途醒了几次。",
    "睡眠压力": "睡着期间身体的平均压力水平。",
    "皮温偏差": "夜间手腕皮肤温度比自己平时高或低多少。",
    "7日皮温": "手环记录的七天平均皮温偏差。",
    "7日HRV": "手环给出的近七天夜间HRV平均值。",
    "最高HRV": "睡眠中各个五分钟时段的HRV最高值。",
    "HRV状态": "近期心跳间隔的变化与自己平时相比如何。",
    "HRV下限": "手环根据个人历史给出的HRV平衡范围下限。",
    "HRV上限": "手环根据个人历史给出的HRV平衡范围上限。",
    "电量消耗": "对比9点与18点的身体电量。↓表示消耗，↑表示回升。",
    "步行缓和": "走路结束五到十分钟后，心率降了多少。",
    "VO₂max": "最大摄氧量，每公斤体重每分钟最多能利用多少氧气。",
    "体能年龄": "按男性参考表，把步行估算的心肺体能换算成年龄。",
  ]
  static func metricExplanation(_ name: String) -> String { shortNotes[name] ?? name }
}

private extension YesterdayBoard {
  /// Compare raw readings before reducing them to time columns. A missing
  /// interval stays empty even if the next counter reports a large increase.
  static func vigorousChanges(_ track: DayReview.Track, window: ReviewWindow,columns:Int)
    -> [Int: (start: DayReview.Reading, end: DayReview.Reading)]
  {
    var changes = [Int: (start: DayReview.Reading, end: DayReview.Reading)]()
    let points = track.points.values.sorted { $0.date < $1.date }
    for (a, b) in zip(points, points.dropFirst()) {
      guard window.contains(a.date), a.date < b.date,
        let column = window.index(b.date, columns: columns) else { continue }
      if b.value < a.value {
        // Never join two counter epochs, even within the same display column.
        changes[column] = nil
      } else if b.value > a.value {
        changes[column] = (changes[column]?.start ?? a, b)
      }
    }
    return changes
  }
}
