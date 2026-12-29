import Foundation

/// A read-only projection of one band's durable records. No independent cache
/// of personal conclusions survives an edit, deletion or change of device.
struct HealthProfile: Sendable {
  struct Row: Sendable {
    let label: String, unit: String
    let recent: [Double], usual: [Double]
    let recentMedian: Double?, usualMedian: Double?
    let delta: Double?
    let consistentDays: Int
    let slots: [Double?]
    static func rounded(_ n: Double,_ unit:String) -> Double {
      let scale:Double=unit=="步" ? 1:10
      return (n*scale).rounded()/scale
    }
    static func value(_ raw: Double?, _ unit: String) -> String {
      guard let raw else {return "—"}
      let n=rounded(raw,unit)
      let precision = unit == "步" || n == n.rounded() ? 0 : 1
      return DayReview.number(n,decimals:precision) + unit
    }
    var now: String { Self.value(recentMedian, unit) }
    var history: String { Self.value(usualMedian, unit) }
    var difference: String {
      guard let delta else {return "—"}
      return (delta > 0 ? "↑" : delta < 0 ? "↓" : "") + Self.value(abs(delta),unit)
    }
    init(_ label:String, _ unit:String, _ values:[Double?]) {
      self.label=label;self.unit=unit
      let week=values.prefix(7).compactMap{$0}
      let prior=values.dropFirst(7).prefix(28).compactMap{$0}
      let q=PersonalBaseline.quantile
      let a=week.count>=4 ? q(week,0.5):nil
      let b=prior.count>=14 ? q(prior,0.5):nil
      recent=week;usual=prior;recentMedian=a;usualMedian=b
      slots=Array(values.prefix(35).reversed())
      if let a,let b {
        let d=Self.rounded(Self.rounded(a,unit)-Self.rounded(b,unit),unit)
        delta=d
        let boundary=q(prior,d>0 ? 0.75:0.25) ?? b
        consistentDays=week.filter {d>0 ? $0>boundary : d<0 && $0<boundary}.count
      } else {delta=nil;consistentDays=0}
    }
    var finding: String? {
      guard let delta, abs(delta) >= (unit=="步" ? 500 : 1),
            consistentDays >= 4,consistentDays*3>=recent.count*2 else {return nil}
      let direction=delta>0 ? "高":"低"
      let amount=Self.value(abs(delta),unit)
      let verb=unit=="步" ? (delta>0 ? "多":"少"):direction
      return "近 7 天里有 \(consistentDays) 天的\(label)比平时\(direction)，这周通常\(verb) \(amount)。"
    }
  }

  struct Month: Sendable {
    let label:String,days:Int
    let sleep:String,hrv:String,pulse:String
    let counts:[Int]
  }
  let count:Int
  let span:String
  let dates:String
  let timing:String?
  let recentFinding:String?
  let rows:[Row]
  let evidence:[PersonalAnalysis.Behavior]
  let months:[Month]
  let warning:Bool
  let loggedDays:Int
  let memory:Bool
  let currentSignals:[String]
  let band:DatedBasics?
  let sleep:SleepEvidence?
  let activity:String?
  struct Daily:Sendable {
    let date:String,minutes:Int,heart:String,stress:String,breaths:String
    init?(_ day:DayReview) {
      let tracks=["heartRate","stress","respiration"].map {day.track($0).points}
      let common=Set(tracks[0].keys).intersection(tracks[1].keys).intersection(tracks[2].keys)
      guard common.count>=30 else {return nil}
      let values=tracks.map { data in PersonalBaseline.quantile(common.compactMap{data[$0]?.value},0.5) }
      date=day.window.display(day.window.start,format:"MM/dd")
      minutes=common.count
      heart=Row.value(values[0]," bpm")
      stress=Row.value(values[1],"%")
      breaths=Row.value(values[2]," 次/分")
    }
  }
  let initialDays:[Daily]
  let reports:[String:[String:Bool]]
  // Rebuild from the current allowed conversation. A deletion or correction
  // removes its effect, and mutually inconsistent disclosures stay absent.
  static func dailyReports(_ records:[PersonalEvent],now:Date,zone:TimeZone)->[String:[String:Bool]] {
    let dated=Dictionary(grouping:records.filter{$0.day<=now},by:{ProfileFacts.key($0.day,zone:zone)})
    return dated.mapValues {day in
      let group=Dictionary(grouping:day,by:{$0.key})
      return group.compactMapValues{v in Set(v.map(\.yes)).count==1 ? v.first?.yes : nil}
    }
  }
  let earlyChange:String?
  // Only describe clocked observations, including when there is no sleep file.
  // A majority of the entire span must have a low reading, even if samples are sparse.
  static func observedChange(_ book:ReviewArchive)->String? {
    let m=RecoveryContext.morning(book)
    guard let span=m.span,span.end.value-span.start.value>=3 else {return nil}
    let day=book.today
    let duration=span.end.date.timeIntervalSince(span.start.date)
    let stress=day.track("stress").points.values.filter {
      $0.date>=span.start.date && $0.date<=span.end.date && $0.value<=25
    }
    let quiet=Double(stress.count)*60>=0.75*duration &&
      !day.activities.values.contains{$0.start<span.end.date && $0.end>span.start.date}
    let text=quiet ? "大部分时间身体压力很低，":""
    return m.date+" "+m.period+"，"+text+"身体电量从 "+Row.value(span.start.value,"%")+" 回升到 "+Row.value(span.end.value,"%")+"。"
  }

  init(_ book:ReviewArchive, events:[PersonalEvent], memory:Bool) {
    self.memory=memory
    reports=memory ? Self.dailyReports(events,now:book.now,zone:book.zone):[:]
    sleep=book.observedSleep
    band=book.profileFromBand.flatMap{snapshot in
      guard snapshot.stamp<=book.now,book.now.timeIntervalSince(snapshot.stamp)<90*86400 else{return nil}
      return snapshot
    }
    let workouts=(1...28).map{book.day($0)}.flatMap{$0.activities.values}
    if !workouts.isEmpty {
      let names:[(String,Int)]=Dictionary(grouping:workouts,by:\.name).map{($0.key,$0.value.count)}
      let sorted=names.sorted{$0.1==$1.1 ? $0.0<$1.0:$0.1>$1.1}
      activity="过去 28 天记录了"+sorted.prefix(3).map{$0.0+" "+String($0.1)+" 次"}.joined(separator:"、")+"。"
    }else{activity=nil}
    warning=book.failedFiles>0 || book.invalidRows
    var cal=Calendar(identifier:.gregorian)
    cal.timeZone=book.zone
    let current=book.today.window
    let days=book.days.values.filter{$0.hasData && $0.window.start<=current.start}.sorted{$0.window.start<$1.window.start}
    count=days.count
    func date(_ day:DayReview,_ fmt:String="MM/dd")->String {
      day.window.display(day.window.start,format:fmt)
    }
    if let first=days.first,let last=days.last {
      span=count==1 ? date(first,"yyyy/MM/dd") : date(first,"yyyy/MM/dd")+" – "+date(last,"yyyy/MM/dd")
    } else {span=""}
    dates=date(book.day(7))+"–"+date(book.day(1))+"  和  "+date(book.day(35))+"–"+date(book.day(8))+"  比"
    let list=(1...35).map{book.day($0)}
    var sleepStarts=[Double](),sleepEnds=[Double]()
    var energy=[Double?]()
    var steps=[Double?]()
    for (i,day) in list.enumerated() {
      let night=RecoveryContext.night(endingOn:day,previous:book.day(i+2))
      let valid=night.recordedPeriod(in:day.window) != nil
      energy.append(valid ? night.charge:nil)
      if i<28, valid {
        let sleep=night.stages.filter{$0.value>=2}.map(\.date)
        if let start=sleep.min(),let end=sleep.max(), end.timeIntervalSince(start)>=3600 {
          func localMinute(_ stamp:Date)->Double {
            Double(cal.component(.hour,from:stamp)*60+cal.component(.minute,from:stamp))
          }
          sleepStarts.append(localMinute(start)-(day.window.contains(start) ? 0:1440))
          sleepEnds.append(localMinute(end))
        }
      }
      // Do not compare a morning's cumulative steps with a whole day.
      if let step=day.last["steps"],cal.component(.hour,from:step.date)>=21 {steps.append(step.value)}
      else {steps.append(nil)}
    }
    if sleepStarts.count>=7,let start=PersonalBaseline.quantile(sleepStarts,0.5),
       let end=PersonalBaseline.quantile(sleepEnds,0.5) {
      func time(_ m:Double)->String {
        let minutes=(Int(m.rounded())+1440)%1440
        return String(format:"%02d:%02d",minutes/60,minutes%60)
      }
      timing="通常 \(time(start)) 左右睡，\(time(end)) 左右醒。"
    } else {timing=nil}
    func track(_ key:String)->[Double?] {list.map{$0.last[key]?.value}}
    let metrics=[
      Row("睡眠总分","%",track("sleepScore")),Row("睡眠电量","%",energy),
      Row("夜间 HRV"," ms",track("nightHRV")),Row("静息心率"," bpm",track("dayRestingHR")),
      Row("每天步数","步",steps)]
    rows=metrics.filter{!$0.recent.isEmpty || !$0.usual.isEmpty}
    recentFinding=metrics.compactMap(\.finding).first
    let weekStart=book.day(6).window.start
    let active=days.filter{$0.window.start>=weekStart}
    if metrics.contains(where:{$0.recentMedian != nil || $0.usualMedian != nil}) {
      initialDays=[];earlyChange=nil
    } else {
      initialDays=active.reversed().compactMap{Daily($0)}
      earlyChange=sleep==nil ? Self.observedChange(book):nil
    }
    currentSignals=[("heartRate","心率"),("stress","压力"),("bodyBattery","身体电量"),
                    ("respiration","呼吸"),("spo2","血氧"),("steps","步数")].compactMap {key,name in
      active.contains{($0.tracks[key]?.size ?? 0)>0 || $0.last[key] != nil} ? name : nil
    }
    let oldest=book.day(56).window.start
    let records=memory ? events.filter{$0.day>=oldest && $0.day<=current.start}:[]
    loggedDays=Set(records.map(\.day)).count
    evidence=PersonalAnalysis.comparisons(records,in:book).filter{$0.sameMorning ? !$0.results.isEmpty:$0.counts.yes>0}.sorted{
      if $0.results.isEmpty != $1.results.isEmpty {return !$0.results.isEmpty}
      return $0.topic<$1.topic
    }
    let byMonth=Dictionary(grouping:days) {d in
      cal.date(from:cal.dateComponents([.year,.month],from:d.window.start))!
    }
    months=byMonth.keys.sorted(by:>).compactMap{key in
      guard let period=byMonth[key],let first=period.first else {return nil}
      let samples=["sleepScore","nightHRV","dayRestingHR"].map{key in period.compactMap{$0.last[key]?.value}}
      let values=zip(samples,["%"," ms"," bpm"]).map{seq,unit in
        Row.value(seq.count>=4 ? PersonalBaseline.quantile(seq,0.5):nil,unit)
      }
      return Month(label:date(first,"yyyy/MM"),days:period.count,sleep:values[0],hrv:values[1],pulse:values[2],counts:samples.map(\.count))
    }
  }

  static func labels(for topic:String) -> (String,String) {
    switch topic {
    case "喝咖啡":return ("喝咖啡","没喝咖啡")
    case "饮酒":return ("喝酒","没喝酒")
    case "午睡":return ("午睡","没午睡")
    case "跑步":return ("跑步","没跑步")
    case "压力大":return ("压力大","压力不大")
    case "睡醒有精神":return ("醒来有精神","醒来还累")
    case "晚睡":return ("比平时晚睡","没比平时晚")
    case "长时间坐着":return ("久坐","没久坐")
    case "户外活动":return ("外出活动","没外出活动")
    default:return (topic,"没"+topic)
    }
  }
  static func demonstration(extra:[PersonalEvent]=[]) -> HealthProfile {
    let archive=InstrumentDemo.fullHistory()
    // Demonstration data only. Reuse the same nights as the history board.
    var events=[PersonalEvent]()
    for age in 1...54 {
      let day=archive.day(age).window.start
      let phase=Double(57-age)*0.57
      events.append(PersonalEvent(day:day,key:"加班",yes:sin(phase)<0))
      if age<=5 {events.append(PersonalEvent(day:day,key:"跑步",yes:age%2==1))}
    }
    return HealthProfile(archive,events:events+extra,memory:true)
  }
  static let example=demonstration()
  static func observation(_ result:PersonalAnalysis.Comparison)->String {
    let label=result.name=="整晚 HRV" ? "夜间 HRV" : result.name
    if !result.changed {return label+"差不多。"}
    let delta=Row.rounded(result.withEvent,result.unit)-Row.rounded(result.without,result.unit)
    return label+"通常"+(delta>0 ? "高 ":"低 ")+Row.value(abs(delta),result.unit)+"。"
  }
}
