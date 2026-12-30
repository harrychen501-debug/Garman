import Foundation

/// Each block shares its own date axis. A daily value is never stretched
/// into 24 hours of invented observations. The view has no selectable charts.
struct YesterdayBoard: Sendable {
  static let footerHeight = 25
  // The first screen gives sleep and charging priority. All plots are below
  // their own time scale, so the same row never has two different time axes.
  static let scoreStart = 126, liveStart = 194
  static let dayX = 138, dayWidth = 199
  static let detailPitch = 20, sectionHeight = 18
  static let activityStart = liveStart + 6 * detailPitch + sectionHeight
  static let workoutStart = activityStart + detailPitch
  static let activityEnd = activityStart + 4 * detailPitch
  static let detailPlot = 101, detailWidth = 56
  static let sections = [10, 10, 10, 5]
  static let baseHeight = activityEnd + 4 + footerHeight +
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
    var edges = [114, 150, 173, liveStart - sectionHeight]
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
  let sleepLines:[String]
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

  /// Draw one sleep episode. The scale, hover regions and the duration card
  /// share the exact endpoints. Awake and unknown time stay on the clock.
  private static func sleepTimeline(_ night:RecoveryContext.Night, measures:SleepMeasures,
      zone:TimeZone, batteryOnly:Bool, grid:inout Instrument, x:Int, y:Int, width:Int) -> Spot? {
    guard let start=measures.start, let end=measures.end, end>start, width>1 else{return nil}
    let seconds=end.timeIntervalSince(start)
    var calendar=Calendar(identifier:.gregorian)
    calendar.timeZone=zone
    let clock=DateFormatter()
    clock.locale=Locale(identifier:"en_US_POSIX")
    clock.calendar=calendar
    clock.timeZone=zone
    clock.dateFormat="HH:mm"
    let changed=zone.secondsFromGMT(for:start) != zone.secondsFromGMT(for:end)
    let moment=DateFormatter()
    moment.locale=clock.locale
    moment.calendar=calendar
    moment.timeZone=zone
    moment.dateFormat=changed ? "MM/dd HH:mm Z":"MM/dd HH:mm"
    func position(_ date:Date)->Int {
      min(width-1,max(0,Int((date.timeIntervalSince(start)*Double(width-1)/seconds).rounded())))
    }
    // Labels start/end flush with the other plots. Interior marks land on
    // local wall-clock boundaries, but spacing always uses elapsed seconds.
    let left=clock.string(from:start),right=clock.string(from:end)
    let last=width-Instrument.inkWidth(right,TypeSize.text)
    var next=Instrument.inkWidth(left,TypeSize.text)+5
    func tick(_ title:String, at column:Int, label:Int) {
      grid.leading(title,x+label,y-11,10,TypeSize.text)
      grid.dot(x+column,y+16,14)
      grid.dot(x+column,y+17,14)
    }
    tick(left,at:0,label:0)
    tick(right,at:width-1,label:last)
    let step=[1,2,5,10,15,30,60,120,180,240,360,720].first{Double($0*60)*5>=seconds} ?? 1440
    let minute=calendar.dateInterval(of:.minute,for:start)?.start ?? start
    var used:Set<String>=[left,right]
    var t=minute.addingTimeInterval(60)
    while t<end {
      let parts=calendar.dateComponents([.hour,.minute],from:t)
      if ((parts.hour ?? 0)*60+(parts.minute ?? 0)) % step == 0 {
        let label=clock.string(from:t)
        let size=Instrument.inkWidth(label,TypeSize.text)
        let col=position(t),origin=col-size/2
        if origin>=next && origin+size+5<=last && used.insert(label).inserted {
          tick(label,at:col,label:origin)
          next=origin+size+5
        }
      }
      t=t.addingTimeInterval(60)
    }
    let missing=batteryOnly ? "无电量记录":"未测到睡眠阶段"
    var labels=(0..<width).map {
      moment.string(from:start.addingTimeInterval(Double($0)*seconds/Double(width-1)))+"   "+missing
    }
    if batteryOnly {
      for r in measures.points["bodyBattery"] ?? [] {
        let col=position(r.date)
        grid.dot(x+col,y+14-min(12,max(0,Int((r.value*0.12).rounded()))),11)
        labels[col]=moment.string(from:r.date)+"   身体电量 "+DayReview.number(r.value)+"%"
      }
    } else {
      // The band sends intervals in a sleep file, but older archives only
      // have minute samples. Join adjacent minutes only, never bridge a gap.
      var parts=[RecordedSleep.Segment]()
      if let record=night.record {
        parts=record.segments
      } else {
        let samples=night.stages.filter{$0.date>=start && $0.date<=end}.sorted{$0.date<$1.date}
        for (a,b) in zip(samples,samples.dropFirst()) {
          let level=Int(a.value)
          let until=b.date.timeIntervalSince(a.date)<=90 ? b.date : a.date
          if let last=parts.last,last.end==a.date,last.level==level {
            parts[parts.count-1] = .init(start:last.start,end:until,level:level)
          } else {
            parts.append(.init(start:a.date,end:until,level:level))
          }
        }
      }
      // Round shared boundaries once. Preserve short awakenings if there
      // are enough columns, without cumulatively shifting later boundaries.
      func edge(_ stamp:Date)->Int {
        Int((stamp.timeIntervalSince(start)*Double(width)/seconds).rounded())
      }
      var cursor=0
      for (i,part) in parts.enumerated() where (0...4).contains(part.level) {
        let a=max(start,part.start),b=min(end,part.end)
        guard a<=b,a<end else{continue}
        let remaining=parts.count-i
        let fits=parts.count<=width
        let reserve=fits ? remaining-1:0
        let first=max(cursor,fits ? min(width-reserve-1,edge(a)):edge(a))
        let limit=min(width-reserve,max(first+(fits ? 1:0),edge(b)))
        guard limit>first else{continue}
        let range=moment.string(from:a)+(b>a ? "–"+(changed ? moment:clock).string(from:b):"")
        let level=part.level
        let text=range+"   "+[missing,"清醒","浅睡","深睡","快速眼动"][level]
        for col in first..<limit {
          if level != 0 {
            grid.dot(x+col,y+3+[0,0,2,3,1][level]*3,[0,11,5,4,15][level])
          }
          labels[col]=text
        }
        cursor=limit
      }
    }
    return Spot(x:x,y:y,w:width,h:19,texts:labels)
  }

  // A run of awake samples on the chart, a reported awakening (346/11)
  // and an overnight severity (471/0) are three independent observations.
  private static func interruptionHelp(_ night:RecoveryContext.Night, day:DayReview, metric:String)->String? {
    guard metric=="睡眠中断" || metric=="醒来次数" else{return nil}
    let severity=DayReview.disruption(day.last["disruptionSeverity"]?.value)
    let summary=severity.map{"手环给的中断程度为"+$0+"。"} ?? "手环没给中断等级。"
    guard let bounds=night.bounds,let totals=night.stageMinutes else {
      return metric=="睡眠中断" && severity==nil ? summary+"等级和醒来次数分别记录。":nil
    }
    let levels:[Int]
    if let record=night.record {
      levels=record.segments.map{$0.level}
    } else {
      levels=night.stages.filter{$0.date>=bounds.start && $0.date<bounds.end}
        .sorted{$0.date<$1.date}.map{Int($0.value)}
    }
    let runs=levels.indices.filter{levels[$0]==1 && ($0==0 || levels[$0-1] != 1)}.count
    guard runs>0 else{return metric=="睡眠中断" ? summary+"图上没有标出清醒时段。":nil}
    let segments=String(runs)+"段清醒"
    if metric=="醒来次数" {
      guard let v=day.last["awakenings"]?.value else{return "手环没给醒来次数。图上有"+segments+"。"}
      return "手环统计醒来"+DayReview.number(v)+"次，图上有"+segments+"。"
    }
    let duration=totals.awake>0 ? String(totals.awake)+"分钟":"不到1分钟"
    return summary+"图上有"+segments+"，共"+duration+"。"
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
    let enabled = Instrument.optionalMetrics.filter { i in
      extra.contains(i) || days.contains { $0.last[Instrument.ids[i]] != nil }
    }
    // Preserve the last sleep through midnight until a newer night
    // arrives. Its wake date is kept separate from yesterday's activity.
    var offset=0
    // A quiet stretch can also be awake time. Only a user-confirmed interval
    // may stand in for a missing sleep file, and never override the band.
    let observed=archive.observedSleep
    var fallback=observed.flatMap{$0.confirmed ? $0:nil}
    if !archive.today.hasSleep && archive.today.last["sleepScore"]==nil && observed==nil {
      for age in 1...7 {
        let candidate=archive.day(age),before=archive.day(age+1)
        let id=ProfileFacts.key(candidate.window.start,zone:archive.zone)
        let sleep=RecoveryContext.night(endingOn:candidate,previous:before)
        if sleep.recordedPeriod(in:candidate.window) != nil {
          offset=age;break
        }
        if !archive.dismissedSleep.contains(id),let manual=archive.confirmedSleep[id],
           let saved=SleepEvidence.find(candidate,previous:before,manual:manual,now:archive.now),saved.confirmed {
          offset=age;fallback=saved;break
        }
      }
    }
    let today=archive.day(offset)
    let eve=archive.day(offset+1)
    let hasQuality=["sleepQuality","sleepRecovery","nightHRV"].contains{today.last[$0] != nil}
    let extraNight=wide && hasQuality ? 24:0
    let added=(wide ? 22:0)+extraNight
    let height = Self.height(extra: enabled)+added
    rowEdges = (Self.edges(extra: enabled.count).map{$0+added-($0<=150 ? extraNight:0)} +
      (extraNight>0 ? [176+added-extraNight]:[])).sorted()
    var regions = [Hint]()
    func help(_ name: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, note: String? = nil) {
      let explanation = name=="呼吸频率" ? "全天有记录的时间里，平均每分钟呼吸几次。" : Instrument.metricExplanation(name)
      regions.append(Hint(x: x, y: y, w: w, h: h, name: name, text: note ?? explanation))
    }
    var grid = Instrument(height,columns:columns)
    var zones = [Spot]()
    var access = [String]()
    let night = RecoveryContext.night(endingOn:today,previous:eve)
    let recorded = night.recordedPeriod(in:today.window)
    let date = dates.string(from:today.window.start)
    let observedTitle=fallback.map{$0.title+"  "+$0.interval.period(today.window.zone)}
    let sleepTitle = recorded.map { "睡眠记录  " + $0 } ?? observedTitle ?? ("睡眠  " + date + "  时段未收到")
    let stats=SleepMeasures(current:today,previous:eve,night:night,fallback:fallback)
    // Activity ends yesterday. Both sleep blocks end on the wake date shown
    // above, even before we have a second night. Use one date axis for values,
    // column positions, labels and hovers. Do not move missing values forward.
    let hasNight=recorded != nil || fallback != nil ||
      ["sleepScore","sleepQuality","sleepRecovery","nightHRV","sleepStress","awakenings"].contains{today.last[$0] != nil}
    let wakeOffset=offset>0 || hasNight ? offset:1
    let sleepDays=(wakeOffset..<(wakeOffset+56)).reversed().map{archive.day($0)}
    let wakeLabels=sleepDays.map{dates.string(from:$0.window.start)}
    let nights=sleepDays.enumerated().map { i,d in
      let previous=i==0 ? archive.day(wakeOffset+56):sleepDays[i-1]
      let latest=d.window.start==today.window.start
      let item=latest ? night:RecoveryContext.night(endingOn:d,previous:previous)
      var manual:SleepEvidence?
      if !latest && !d.hasSleep && d.last["sleepScore"]==nil && !archive.confirmedSleep.isEmpty {
        let key=ProfileFacts.key(d.window.start,zone:archive.zone)
        if !archive.dismissedSleep.contains(key),let saved=archive.confirmedSleep[key],
           let check=SleepEvidence.find(d,previous:previous,manual:saved,now:archive.now),check.confirmed {
          manual=check
        }
      }
      let measurements=latest ? stats:SleepMeasures(current:d,previous:previous,night:item,fallback:manual)
      let stages=item.stageMinutes
      // A sparse archive can contain enough coincident samples for the trend
      // even when coverage is insufficient for a full-night analysis.
      let pulse=measurements.pulse ?? FitnessHistory.nightlyMedian(item.pulse)
      let breath=measurements.breathing ?? FitnessHistory.nightlyMedian(item.breathing)
      return (levels:measurements.levels,rem:stages.map{Double($0.rem)},deep:stages.map{Double($0.deep)},
              pulse:pulse,breathing:breath,pressure:measurements.pressure)
    }
    func sleepField(_ key:String)->[Double?] {sleepDays.map{$0.last[key]?.value}}
    let sleepLevels=nights.map{$0.levels}
    let charge=sleepLevels.map{$0.map{$0.end-$0.start}}
    let findings=stats.findings(day:today,previous:eve,night:night,history:Array(days.dropLast(offset)),confirmed:fallback?.confirmed != false)
    sleepLines=offset>0 ? findings.map{date+"  "+$0}:findings
    grid.dateRail(day.window,yesterday:true,mode:notice,centerTitle:sleepLines.isEmpty ? sleepTitle:"")
    let span = labels[0] + "–" + labels[55]
    let title = "昨日 " + labels[55] + "    " + span
    access.append(title)
    access.append(sleepTitle)
    func right(_ s: String, _ edge: Int, _ y: Int, _ ink: Int, _ size: Int = TypeSize.text) {
      grid.label(s, edge - Instrument.width(s, size), y, ink, size)
    }
    func formatted(_ name: String, _ value: Double?, _ digits: Int) -> String {
      guard let value else { return "--" }
      if (name == "运动时长" || name == "小睡时间") && value > 0 && value < 1 { return "<1" }
      switch name {
      case "睡眠需求", "快速眼动", "深睡时长": return String(format: "%d:%02d", Int(value) / 60, Int(value) % 60)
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
      width: Int, height: Int = 19, wake:Bool
    ) {
      let axis=wake ? wakeLabels:labels
      // Empty event totals have a readable value but no activity to plot.
      // Keep those days out of the scale and of the last-point highlight.
      let hideZero = ["小睡时间", "运动时长", "剧烈运动"].contains(name)
      let plotted = values.map { hideZero && $0 == 0 ? nil : $0 }
      let valid = plotted.compactMap { $0 }
      guard values.contains(where: { $0 != nil }) else { return }
      let lo = valid.min() ?? 0, hi = valid.max() ?? 0
      let spread = max(hi - lo, decimals == 2 ? 0.2 : decimals == 1 ? 0.5 : 1)
      let mid = (lo + hi) / 2
      let last = plotted.lastIndex(where: { $0 != nil })
      let detail: String
      switch name {
      case "睡眠电量": detail = "睡眠电量变化"
      case "睡眠总分", "睡眠恢复", "睡眠质量": detail = name + "（占满分比例）"
      default: detail = name
      }
      var tooltip = [String]()
      for (i, p) in values.enumerated() {
        if let p {
          if plotted[i] != nil {
            let col = x + Int((Double(i) * Double(width - 1) / 55).rounded())
            let row = y + height / 2 - Int(((p - mid) * Double(height - 7) / spread).rounded())
            grid.dot(col, row, last == i ? 9 : color)
          }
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
          if name=="小睡时间",let nap=sleepDays[i].naps.first,let end=nap.end {
            let stamp=sleepDays[i].window
            let more=sleepDays[i].naps.count>1 ? " 等"+String(sleepDays[i].naps.count)+"次":" "+nap.sourceLabel
            reading+="  "+stamp.display(nap.start,format:"HH:mm")+"–"+stamp.display(end,format:"HH:mm")+more
          }
          tooltip.append(axis[i] + "   " + detail + "   " + reading)
        } else {
          tooltip.append(axis[i] + "   " + detail + "   缺测")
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
    // The counts refer to events in the local record. Do not fill dates
    // before monitoring began, advice-only dates, or unreadable archives.
    func emptyEventMinutes(_ day: DayReview) -> Double? {
      guard archive.failedFiles == 0, !archive.invalidRows else { return nil }
      return day.hasEventCoverage ? 0 : nil
    }
    func napMinutes(_ day: DayReview) -> Double? {
      let naps = day.naps
      if naps.isEmpty { return emptyEventMinutes(day) }
      guard !zip(naps, naps.dropFirst()).contains(where: { ($0.end ?? $0.start) > $1.start })
      else { return nil }
      let seconds = naps.reduce(0.0) { $0 + ($1.end?.timeIntervalSince($1.start) ?? 0) }
      return seconds < 60 ? seconds / 60 : floor(seconds / 60)
    }
    func minutes(_ day: DayReview) -> Double? {
      if day.activities.isEmpty { return emptyEventMinutes(day) }
      guard let total = RecoveryContext.activityMinutes(day, cutoff: day.window.end) else { return nil }
      if total == 0 { return Double(day.activities.values.compactMap(\.timerSeconds).reduce(0,+)) / 60 }
      return Double(total)
    }
    let totals = days.map(minutes)
    let events = day.activities.values.sorted { $0.start < $1.start }
    let count = events.isEmpty ? "" : String(events.count) + "次"
    let elapsed = formatted("运动时长", totals[55], 0)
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
    let bed = [0,256,448,478,257,511,257,257,0]
    let active = [56, 56, 16, 122, 148, 48, 72, 136, 264]
    let flame = [8, 24, 56, 114, 246, 238, 198, 108, 56]
    let dailyIcons = icons + [steps, flame, active, [], timer, star]
    let pace = Self.detailPitch
    let dy = enabled.count * pace
    let workout = Self.workoutStart + added
    let scoreY = Self.scoreStart+added-extraNight
    let nameX = 14, numberX = wide ? 90:82
    let sleepScore = today.last["sleepScore"]?.value
    let levels = recorded == nil ? fallback?.levels : night.chargeEndpoints
    let gain = formatted("睡眠电量",levels.map { $0.end - $0.start },1)
    func metricTitle(_ name: String, _ icon: [Int], _ x: Int, _ y: Int, _ ink: Int) {
      grid.icon(icon, x, y + 1, ink)
      grid.leading(name, x + 13, y, 9,TypeSize.text)
    }
    // One sleep period, one score and one energy change share the same bounds.
    let timeRange:String = {
      if let span=fallback?.interval {
        return clock.string(from:span.start)+"–"+clock.string(from:span.end)
      }
      if recorded != nil,let (a,b)=night.bounds {
        return clock.string(from:a)+"–"+clock.string(from:b)
      }
      return ""
    }()
    let durationOnly=sleepScore==nil && fallback != nil
    let energyName="睡眠电量"
    let leftTitle=durationOnly ? "睡眠时长":"睡眠总分"
    if wide {
      var highlights=[SleepHighlight]()
      if let raw=sleepScore {
        let grade=raw>=90 ? "优秀":raw>=80 ? "良好":raw>=60 ? "一般":"较差"
        let value=DayReview.number(raw)
        highlights.append(SleepHighlight("睡眠总分",moon,7,value,"%",grade))
        access.append("睡眠总分 "+value+"%")
      }
      if let piece=fallback {
        let value=Self.duration(Int(piece.interval.end.timeIntervalSince(piece.interval.start)/60))
        let help = piece.interval.partial ? "只计算这段时间，整晚可能睡得更久。":"从入睡到醒来的时间。"
        highlights.append(SleepHighlight("睡眠时长",bed,15,value,"",timeRange,help))
        access.append("睡眠时长 "+value+" "+timeRange)
      }
      if let levels {
        let ends=batteryLevel(levels.start)+" → "+batteryLevel(levels.end)
        let note=night.measuredPower.map{pair in
          "手环在"+clock.string(from:pair.start.date)+"和"+clock.string(from:pair.end.date)+"测到的身体电量之差。"
        } ?? (fallback==nil ? "这一觉开始和结束时的身体电量变化。":"这里只算这段记录首尾两次电量的差值。")
        highlights.append(SleepHighlight(energyName,icons[4],11,gain,"%",ends,note))
        access.append(energyName+" "+withUnit(gain,"%")+"  "+ends)

      }
      if recorded != nil,let stages=night.stageMinutes {
        let length=Self.duration(stages.asleep)
        let awake="清醒"+String(stages.awake)+"分钟"
        let gap=stages.unknown>0 ? "，另有"+String(stages.unknown)+"分钟未测到睡眠阶段":""
        let elapsed=night.bounds.map{ProfileDay.duration(Int(($0.end.timeIntervalSince($0.start)/60).rounded())).replacingOccurrences(of:" ",with:"")} ?? ""
        let note="整段"+elapsed+"，其中"+awake+gap+"。只合计浅睡、深睡和快速眼动。"
        highlights.append(SleepHighlight("睡眠时长",bed,15,length,"",timeRange,note))
        access.append("睡眠时长 "+length+" "+timeRange+"  "+awake+gap)
      } else if night.record != nil {
        highlights.append(SleepHighlight("睡眠时长",bed,15,"--","",timeRange,"手环已给出起止时间，睡眠阶段还不完整。"))
        access.append("睡眠时长 -- "+timeRange)
      }
      if let stress=stats.pressure {
        let value=DayReview.number(stress)
        let caption=stress<26 ? "放松":stress<51 ? "较低":stress<76 ? "中等":"较高"
        highlights.append(SleepHighlight("睡眠压力",icons[5],11,value,"%",caption,stats.pressureHelp))
        access.append("睡眠压力 "+value+"%")
      }
      if highlights.isEmpty {
        let reason=archive.failedFiles>0 ? "记录未读全":observed != nil ? "等待手环":"暂未收到"
        highlights.append(SleepHighlight("睡眠时长",bed,10,"--","",reason,"收到睡眠起止时间后显示。"))
        access.append("睡眠时长 "+reason)
      }
      let span=(columns-28)/highlights.count
      for (index,item) in highlights.enumerated() {
        let x=14+span*index
        item.draw(on:&grid,center:x+span/2)
        regions.append(Hint(x:x,y:68,w:span,h:61,name:item.name,text:item.hint))
      }
    } else {
      metricTitle(leftTitle,durationOnly ? bed:moon,14,72,7)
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
        grid.leading(timeRange,95,99,6,TypeSize.text)
        access.append(leftTitle+" "+length+" "+timeRange)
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
    let phaseName=fallback==nil ? "睡眠阶段":"电量走势"
    metricTitle(phaseName,fallback==nil ? moon:icons[4],14,scoreY+4,fallback==nil ? 7:11)
    help(phaseName,14,scoreY,lineX-18,19,note:fallback==nil ? nil:"按这一觉的起止时间，只画手环实际测得的电量。")
    access.append(phaseName)
    if let timeline=Self.sleepTimeline(night,measures:stats,zone:today.window.zone,
          batteryOnly:fallback != nil,grid:&grid,x:lineX,y:scoreY,width:lineW) {
      zones.append(timeline)
    }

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
    // A lit column means this counter actually increased there. The
    // vertical position is the accumulated total, not the size of the jump.
    func rise(_ column:Int,_ y:Int,from:Double,to:Double,peak:Double,ink:Int) {
      guard to>from,peak>0 else{return}
      func level(_ v:Double)->Int {min(13,max(0,Int((13*v/peak).rounded())))}
      for step in level(from)...level(to) {grid.dot(lineX+column,y+16-step,ink)}
    }
    var dailyRows = [Detail]()
    for (j, i) in ids.enumerated() {
      // Select one dedicated source per day. Never add FIT and live counters.
      let useMonitor = i == 8 && day.last[Instrument.ids[8]] == nil
      let id = useMonitor ? "vigorousMinutes" : Instrument.ids[i]
      let name = Instrument.labels[i]
      let unit = i == 6 ? "步" : Instrument.units[i]
      // Vital signs in dashboard order. Below them: steps,
      // workout time, vigorous minutes, calories and optional metrics.
      let row = j<=6 ? j:j==7 ? 9:j==8 ? 8:j+1
      let y = Self.liveStart + added + row * pace + (j >= 6 ? Self.sectionHeight : 0)
      let ink = i < 6 ? Instrument.metricInk[i] : 9
      let precision = i == 1 ? 1 : 0
      let daily = day.track(id)
      let series = days.map { d -> Double? in
        if i == 8 {
          let dedicated = d.last[Instrument.ids[8]]?.value
            ?? d.track("vigorousMinutes").points.values.max { $0.date < $1.date }?.value
          let combined = d.track("intensityMinutes").bounds?.high
          return Instrument.vigorousMinutes(separate: dedicated, combined: combined)
        }
        return i < 6 ? d.track(id).mean : d.last[id]?.value
      }
      let value = DayReview.number(series[55], decimals: precision)
      dailyRows.append((name, unit, precision, series))
      metricTitle(name, dailyIcons[i], 14, y + 4, i < 6 ? ink : 7)
      let issue=i==7 && day.lastRejectedCalorie != nil
      help(name, 14, y, lineX - 18, pace, note:issue ? "手环的静息消耗曾有误。把鼠标移到空白时段，可以查看当时的原读数。":nil)
      reading(value,unit,at:numberX,center:y+9,ink:ink)
      access.append(name + " " + value + unit)
      let bins = daily.plot(window: day.window, columns: lineW)
      if [6,7,8,10].contains(i) {
        let rejected=issue ? day.rejectedCalories.plot(window:day.window,columns:lineW):[:]
        let changes = Self.counterRises(daily,window:day.window,columns:lineW)
        let peak = daily.bounds?.high ?? 0
        let suffix = unit=="min" ? "分钟":unit
        var titles = [String]()
        for column in 0..<lineW {
          let key = "   " + name + "   "
          guard let p = bins[column] else {
            if i == 8 && series[55] == 0 && daily.points.isEmpty {
              titles.append(clock.string(from: instant(column)) + key + "当天累计0分钟")
            } else if let raw=rejected[column] {
              titles.append(clock.string(from:raw.date)+"  原值"+DayReview.number(raw.value)+"kcal  静息消耗有误")
            } else {titles.append(clock.string(from: instant(column)) + key + "缺测")}
            continue
          }
          let total = "累计" + DayReview.number(p.value) + suffix
          if let pair = changes[column] {
            let gain = pair.end.value - pair.start.value
            rise(column,y,from:pair.start.value,to:pair.end.value,peak:peak,ink:i==8 ? 11:7)
            let span = clock.string(from: pair.start.date) + "–" + clock.string(from: pair.end.date)
            let extra = "+" + DayReview.number(gain) + suffix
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
    let emptyLabel = events.isEmpty && totals.last! == nil ? "缺测" : "无运动记录"
    var timeTexts = (0..<lineW).map { clock.string(from: instant($0)) + "   " + emptyLabel }
    let timed=events.compactMap(\.timerSeconds).reduce(0,+)
    var accumulated=0
    for event in events {
      let duration = event.timerSeconds.map { $0 < 60 ? String($0)+"秒" : String($0 / 60)+"min" } ?? ""
      let title = clock.string(from:event.start)+"–"+clock.string(from:event.end)+"   "+event.name+"   "+duration
      access.append(title)
      let columns=slots(event.start,event.end)
      for x in columns {timeTexts[x]=title}
      guard totals.last! != nil,let seconds=event.timerSeconds,seconds>0,timed>0,!columns.isEmpty else{continue}
      let start=Double(accumulated)
      accumulated+=seconds
      let span=event.end.timeIntervalSince(event.start)
      // For pauses longer than a column we cannot place the active
      // time, so show just the confirmed increase at the end. With a
      // sub-column pause, only draw bins guaranteed to contain motion.
      if abs(span-Double(seconds))>max(2,spanSeconds/Double(lineW)) {
        rise(columns.upperBound-1,workout,from:start,to:Double(accumulated),peak:Double(timed),ink:7)
      } else if span>0 {
        var before=start
        for x in columns {
          let edge=day.window.start.addingTimeInterval(Double(x+1)*spanSeconds/Double(lineW))
          let portion=max(0,min(1,edge.timeIntervalSince(event.start)/span))
          let after=start+Double(seconds)*portion
          let bucket=spanSeconds/Double(lineW)
          let overlap=min(edge,event.end).timeIntervalSince(max(event.start,edge.addingTimeInterval(-bucket)))
          if overlap>max(0,span-Double(seconds)) {
            rise(x,workout,from:before,to:after,peak:Double(timed),ink:7)
          }
          before=after
        }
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
        "睡眠压力":stats.pressureHelp]
      help(name, x, y, third-6, 20, note:note[name])
    }
    grid.rule(149+added-extraNight)
    if extraNight>0 {
      let row=153+added-extraNight
      compact("睡眠质量",star,7,14,row,DayReview.number(today.last["sleepQuality"]?.value),"%")
      compact("睡眠恢复",[120,132,258,263,0,448,129,66,60],6,14+third,row,DayReview.number(today.last["sleepRecovery"]?.value),"%")
      compact("夜间HRV",icons[2],15,14+third*2,row,DayReview.number(today.last["nightHRV"]?.value,decimals:1),"ms")
      grid.rule(149+added)
    }
    if wide || !hasQuality {
      let vitals:[(String,[Int],Int,Double?,String,Int)]=[
        ("静息心率",icons[0],8,today.last["dayRestingHR"]?.value,"bpm",0),
        ("睡眠心率",icons[0],8,stats.pulse ?? FitnessHistory.nightlyMedian(night.pulse),"bpm",0),
        ("睡眠呼吸",icons[1],7,stats.breathing ?? FitnessHistory.nightlyMedian(night.breathing),"brpm",1)]
      for (i,r) in vitals.enumerated() {
        let value=DayReview.number(r.3,decimals:r.5)
        compact(r.0,r.1,r.2,14+third*i,153+added,value,r.4)
        if r.3 != nil {access.append(r.0+" "+value+r.4)}
      }
    } else {
      compact("睡眠质量",star,7,14,153+added,DayReview.number(today.last["sleepQuality"]?.value),"%")
      compact("睡眠恢复",[120,132,258,263,0,448,129,66,60],6,14+third,153+added,DayReview.number(today.last["sleepRecovery"]?.value),"%")
      compact("夜间HRV",icons[2],15,14+third*2,153+added,DayReview.number(today.last["nightHRV"]?.value,decimals:1),"ms")
    }
    let sleepRows: [Detail] = [
      ("睡眠总分", "%", 0, sleepField("sleepScore")), ("睡眠电量", "%", 1, charge),
      ("睡眠质量", "%", 0, sleepField("sleepQuality")), ("睡眠恢复", "%", 0, sleepField("sleepRecovery")),
      ("睡眠需求", "", 0, sleepField("sleepNeed")), ("小睡时间", "min", 0, sleepDays.map(napMinutes)),
      ("睡眠中断", "", 0, sleepField("disruptionSeverity")), ("醒来次数", "次", 0, sleepField("awakenings")),
      ("深睡时长", "", 0, nights.map{$0.deep}), ("快速眼动", "", 0, nights.map{$0.rem}),
    ]
    let nightRows: [Detail] = [
      ("夜间HRV", "ms", 1, sleepField("nightHRV")), ("静息心率", "bpm", 0, sleepField("dayRestingHR")),
      ("睡眠心率", "bpm", 0, nights.map{$0.pulse}), ("睡眠呼吸", "brpm", 1, nights.map{$0.breathing}),
      ("睡眠压力", "%", 1, nights.map{$0.pressure}), ("皮温偏差", "°C", 2, sleepField("skinDelta")),
      ("7日HRV", "ms", 1, sleepField("weeklyHRV")), ("最高HRV", "ms", 1, sleepField("highHRV")),
      ("HRV状态", "", 0, sleepField("hrvStatus")), ("7天静息", "bpm", 0, sleepField("restingHR")),
    ]
    let other: [Detail] = [
      ("电量消耗", "%", 0, source(.energy)), ("步行缓和", "bpm", 1, source(.drop)),
      ("HRV下限", "ms", 1, field("balancedHRVLow")), ("HRV上限", "ms", 1, field("balancedHRVHigh")),
      ("7日皮温", "°C", 2, field("skinWeekDelta")),
    ]
    // Match the order of the activity section in the long-term grid.
    let caloric=dailyRows.remove(at:7)
    dailyRows.insert(("运动时长","min",0,totals),at:7)
    dailyRows.insert(caloric,at:9)
    let fitness: [Detail] = [
      ("VO₂max", "mL/kg/min", 1, source(.vo2)), ("体能年龄", "yr", 0, source(.age)),
    ]
    let lastSleepDay=sleepDays[55]
    let lastSleep=lastSleepDay.window.start==today.window.start ? night:
      RecoveryContext.night(endingOn:lastSleepDay,previous:sleepDays[54])
    func detail(_ item: Detail, x: Int, y: Int, plot: Int, width: Int, wake:Bool) {
      let (name, unit, digits, series) = item
      let value=formatted(name,series[55],digits)
      grid.leading(name,x,y+4,10,TypeSize.text)
      let note=Self.interruptionHelp(lastSleep,day:lastSleepDay,metric:name)
      help(name, x, y, plot - x - 1, pace, note:note)
      reading(value,unit,at:x+detailNumber,center:y+9,ink:name=="体能年龄" ? 11:9)
      access.append(name + " " + withUnit(value, unit))
      spark(name, series, unit: unit, decimals: digits, color: name == "体能年龄" ? 11 : 5,
            x: plot, y: y, width: width, height: Self.detailPitch, wake:wake)
    }

    var cursor = Self.activityEnd + added + dy + 2
    func block(_ title: String, _ list: [Detail], wide: Bool = false, wake:Bool=false) {
      let stamp=wake ? wakeLabels[55]:"昨日"
      let period=wake ? wakeLabels[0]+"–"+wakeLabels[55]:span
      grid.rule(cursor)
      grid.leading(title, 14, cursor + 4, 7, TypeSize.text)
      grid.leading(stamp, 14+detailNumber, cursor + 4, 10, TypeSize.text)
      if !wide {
        right(period, 5+pairWidth, cursor + 4, 7)
        grid.leading(stamp, 14+pairWidth+detailNumber, cursor + 4, 10, TypeSize.text)
      }
      right(period, columns-15, cursor + 4, 7)
      cursor += Self.sectionHeight
      for (j, item) in list.enumerated() {
        let x = wide ? 14 : 14 + (j % 2) * pairWidth
        let y = cursor + (wide ? j : j / 2) * pace
        let plot=wide ? lineX+12:x+detailPlot
        let single=wide
        detail(item,x:x,y:y,plot:plot,width:single ? columns-15-plot:detailWidth,wake:wake)
      }
      cursor += (wide ? list.count : (list.count + 1) / 2) * pace
    }
    block("睡眠趋势", sleepRows, wake:true)
    block("夜间体征", nightRows, wake:true)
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
    "连续工作":"下方看最近一小时。锁屏、熄屏或5分钟无操作就重计。",
    "睡眠总分": "看时长、深浅睡、快速眼动、身体压力和夜间醒来情况。",
    "睡眠质量": "睡得稳不稳，看睡眠阶段、心跳变化和夜里醒来情况。",
    "睡眠恢复": "睡着时身体有多放松，看夜里的压力和恢复。",
    "睡眠电量": "这一觉身体电量涨了多少。箭头表示升降。",
    "睡眠阶段": "从入睡画到醒来。线段越长，持续越久。空白处没测到。",
    "夜间HRV": "整晚心跳间隔的变化程度，单位是毫秒。",
    "实时心率": "手环最近一次测到的心率，每分钟心跳几次。",
    "平均心率": "每天有记录的每分钟心率取平均，包含活动和休息。",
    "静息心率": "手环记录的当天安静休息时的心率。",
    "7天静息": "最近七天的平均静息心率，包含当天。",
    "呼吸频率": "手环最新测得的每分钟呼吸次数。一吸一呼算一次。",
    "心跳间隔": "两次心跳之间隔了多少毫秒。",
    "心率变异": "HRV表示相邻两次心跳间隔变化的大小，单位是毫秒。",
    "血氧饱和": "血液里携带氧气的血红蛋白占比，单位是%。",
    "身体电量": "手环估算的精力水平，越高表示精力越充足。",
    "压力指数": "身体承受的压力，数值越高表示压力越大。",
    "累计步数": "从当天零点起，手环一共记了多少步。",
    "消耗热量": "全天消耗的热量，包括休息和活动，单位是千卡。",
    "剧烈运动": "手环自动记录。短柱只标出累计分钟数增加的时刻。",
    "活动时间": "手环累计的日常活动时长，走动也可能计入。",
    "训练准备度": "手环估算你为训练做好了多少准备。",
    "运动时长": "当天记录的运动一共持续了多久。少于半分钟的不计。",
    "睡眠需求": "手环在这一天建议当晚睡多久，按小时和分钟显示。",
    "小睡时间": "这一天几次小睡合计的分钟数。",
    "深睡时长": "这一觉处于深睡的总时长，按小时和分钟显示。",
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
  static func counterRises(_ track: DayReview.Track, window: ReviewWindow,columns:Int)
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
      } else if b.value > a.value,b.date.timeIntervalSince(a.date)<=600 {
        changes[column] = (changes[column]?.start ?? a, b)
      }
    }
    return changes
  }
}
