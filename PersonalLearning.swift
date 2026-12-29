import Foundation

/// A bounded, revocable view over the user's own conversation, never a
/// model-authored profile. Used only for the request which created it.
struct ConversationRecall: Sendable {
  var transcript = ""
  var events = [PersonalEvent]()
  var profile = [String]()
  // Infer presentation preferences only from comparable, explicitly rated
  // answers. No old health conclusion is carried forward as a profile.
  static func preferredStyle(_ votes:[(Int,String)]) -> String {
    let positive=votes.filter{$0.0>0}.map{$0.1}
    let negative=votes.filter{$0.0<0}.map{$0.1}
    guard positive.count>=3,negative.count>=3 else{return ""}
    func consistentlyLower(_ metric:(String)->Double,ratio:Double,margin:Double)->Bool {
      let good=positive.map(metric),bad=negative.map(metric)
      guard let a=PersonalBaseline.quantile(good,0.5),let b=PersonalBaseline.quantile(bad,0.5),
            b-a>=margin,a<=b*ratio else{return false}
      return good.filter{$0<b}.count*3>=good.count*2 && bad.filter{$0>a}.count*3>=bad.count*2
    }
    var hints=[String]()
    if consistentlyLower({Double($0.count)},ratio:0.66,margin:40) {hints.append("更简短")}
    if consistentlyLower({Double($0.filter(\.isNumber).count)/Double(max(1,$0.count))},ratio:0.65,margin:0.035) {
      hints.append("少列数字")
    }
    if hints.isEmpty {return ""}
    return #"{"同类回答的反馈偏好，仅供措辞参考":""# + hints.joined(separator:"、") + #"，本次的明确要求优先"}"#
  }
  static let topics = [
    ["睡眠","睡着","睡了","睡得","睡前","醒来","失眠","熬夜","午睡","小睡"],
    ["HRV","心跳间隔","变异"],["心率","心跳","静息","心慌"],["血氧","呼吸","海拔"],
    ["压力","工作","开会","焦虑","紧张"],["电量","精力","累","疲劳","恢复"],
    ["咖啡","浓茶","咖啡因","奶茶","拿铁"],["喝酒","啤酒","红酒","饮酒","酒精"],
    ["运动","健身","跑步","骑车","训练","散步","走路"],["吃饭","晚饭","晚餐","夜宵"],
    ["出差","旅行","飞机","时差"],["起床","早上","早晨"],["昨天","昨晚","前天"]
  ]
  static func terms(_ q:String) -> [String] {
    var terms = [String]()
    for g in topics where g.contains(where:{q.localizedCaseInsensitiveContains($0)}) {
      terms += g
    }
    let stop:Set<String> = ["今天","一个","最近","刚才","之前","时候","为什么","怎么样","现在","上次","我的","你说","什么","记得","那个","出来","还有","问题","情况","一样","这个","这些","变化","目前"]
    for part in q.split(whereSeparator:{!$0.isLetter && !$0.isNumber}) where part.count >= 2 {
      let word = String(part.prefix(36))
      if !stop.contains(word) { terms.append(word) }
      for i in word.indices.dropLast() where terms.count < 28 {
        let bigram=String(word[i...].prefix(2))
        if !stop.contains(bigram) { terms.append(bigram) }
      }
    }
    var seen = Set<String>()
    return Array(terms.filter{seen.insert($0).inserted}.prefix(24))
  }
}

struct PersonalEvent: Sendable {
  let day:Date
  let key:String
  let yes:Bool
  // Only an explicit "just now" has a usable time for a brief live change.
  var recentStatement:Date? = nil

  // Only convert clear, first-person statements to observations. Other text
  // remains searchable conversation context. Absence of a log is never "no".
  static func parse(_ raw:String,at:Date,entered:Date,explicit:Bool,zone:TimeZone) -> Self? {
    guard raw.count <= 110 else {return nil}
    var s=raw.trimmingCharacters(in:.whitespacesAndNewlines)
      .replacingOccurrences(of:" ",with:"").trimmingCharacters(in:CharacterSet(charactersIn:"。！!"))
    guard !s.isEmpty, !["?","？","吗","呢","可能","是不是","如果","会不会","假设","不确定","要不要","打算","想喝","计划","明天","别人","朋友","习惯","每天","平时","经常","总是","一般","上周","前几天","最近","从来","偶尔","没记","以为","不知道","不是","听说","，","。","、",",","；","但","不过","除了","还是","或者"].contains(where:s.contains) else {return nil}
    var cal=Calendar(identifier:.gregorian);cal.timeZone=zone
    var day=cal.startOfDay(for:at)
    if s.hasPrefix("我") {s.removeFirst()}
    var anchored=explicit,partial=false
    if let word=["昨天","昨晚","前天","前晚","今天","今晚","今早","刚刚","刚才","现在","刚"].first(where:s.hasPrefix) {
      if word.first=="昨" || word.first=="前" {
        guard cal.isDate(at,inSameDayAs:entered), let d=cal.date(byAdding:.day,value:word.first=="昨" ? -1:-2,to:day) else{return nil}
        day=d
      }
      partial=["昨晚","前晚","今晚","今早","刚刚","刚才","现在","刚"].contains(word)
      anchored=true
      s.removeFirst(word.count)
    }
    if s.hasPrefix("我") {s.removeFirst()}
    guard anchored else{return nil}
    let periods=["早上","上午","中午","下午","傍晚","晚上","夜里","睡前","早晨"]
    if periods.contains(where:s.hasPrefix) {partial=true}
    let range=NSRange(s.startIndex...,in:s)
    for (key,regex) in patterns {
      guard let match=regex.firstMatch(in:s,range:range) else {continue}
      let positive=match.range(at:1).location==NSNotFound
      // "I skipped it this morning" is not a whole-day control.
      guard positive || !partial else{return nil}
      return .init(day:day,key:key,yes:positive)
    }
    return nil
  }

  private static let patterns: [(String,NSRegularExpression)] = [
      ("喝咖啡","喝","(?:一杯|两杯|杯|一小杯|一大杯|[1-9][0-9]*杯)?(?:咖啡|美式|拿铁|浓缩咖啡)"),
      ("饮酒","喝","(?:一杯|两杯|一点|一瓶|两瓶|杯|[1-9][0-9]*杯)?(?:酒|啤酒|白酒|红酒|葡萄酒)"),
      ("吃夜宵","吃","(?:一顿|点)?(?:夜宵|宵夜)"),
      ("午睡","午睡","(?:[1-9][0-9]*分钟|半小时)?"),
      ("运动","运动","(?:[1-9][0-9]*分钟|半小时|一小时)?"),
      ("跑步","跑","(?:步|[1-9][0-9]*公里|[1-9][0-9]*分钟)"),
      ("加班","加班","(?:到[0-9]+点)?")
    ].map { (key,verb,object) in
      let pattern = "^(?:早上|上午|中午|下午|傍晚|晚上|夜里|睡前|早晨)?(?:我)?(没(?:有)?)?" + verb + "(?:过|了)?" + object + "$"
      return (key,try! NSRegularExpression(pattern:pattern))
    }

}

extension PersonalAnalysis {
  /// Check whether a difference survives comparing nearby dates. A sustained
  /// shift in routine can otherwise look like an effect of a single event.
  /// Each day is used at most once. Dynamic programming maximizes the number
  /// of pairs, then minimizes calendar distance without crossing date order.
  private static func closePairs(_ dates:[(Date,Bool,Double)], calendar:Calendar,
                                 direction:Double) -> Int? {
    let sorted=dates.sorted{$0.0<$1.0}
    let changes=zip(sorted,sorted.dropFirst()).filter{$0.1 != $1.1}.count
    guard changes>=2 else{return nil}
    let a=sorted.filter{$0.1},b=sorted.filter{!$0.1}
    struct Pairing {
      var count=0,days=0,consistent=0
      func better(_ p:Pairing)->Bool {
        if count != p.count {return count>p.count}
        if days != p.days {return days<p.days}
        // Equally close matches must also survive the more conservative tie.
        return consistent<p.consistent
      }
    }
    var row=Array(repeating:Pairing(),count:b.count+1)
    for x in a {
      var prior=row[0]
      for j in 1...b.count {
        let y=b[j-1]
        let before=row[j]
        var best=before.better(row[j-1]) ? before:row[j-1]
        let gap=abs(calendar.dateComponents([.day], from:x.0,to:y.0).day ?? 1000)
        if (1...7).contains(gap) {
          let matched=Pairing(count:prior.count+1,days:prior.days+gap,
            consistent:prior.consistent+((x.2-y.2)*direction>0 ? 1:0))
          if matched.better(best) {best=matched}
        }
        row[j]=best
        prior=before
      }
    }
    guard let n=row.last,n.count>=4,direction==0 || n.consistent*3>=n.count*2 else{return nil}
    return n.count
  }
  /// Compare independent, explicitly labelled dates to the following
  /// morning's results. Rebuild on every request, including all counterexamples.
  struct Comparison:Sendable,Equatable {
    let name:String,unit:String
    let withEvent:Double,without:Double
    let yesCount:Int,noCount:Int,pairs:Int
    let changed:Bool
  }
  struct Behavior:Sendable {
    let topic:String
    var sameMorning:Bool { topic=="睡醒有精神" }
    let counts:(yes:Int,no:Int)
    let results:[Comparison]
    let summary:String?
  }
  static func learned(_ events:[PersonalEvent],in book:ReviewArchive) -> [String] {
    Array(comparisons(events,in:book).compactMap(\.summary).prefix(4))
  }
  static func comparisons(_ events:[PersonalEvent],in book:ReviewArchive) -> [Behavior] {
    guard !events.isEmpty else {return []}
    var cal=Calendar(identifier:.gregorian);cal.timeZone=book.zone
    var days=[String:[Date:Set<Bool>]]()
    let first=book.day(56).window.start
    for e in events where e.day >= first && e.day < book.today.window.end {
      let same=e.key=="睡醒有精神"
      guard same ? e.day>first:e.day<book.today.window.start else {continue}
      days[e.key,default:[:]][e.day,default:[]].insert(e.yes)
    }
    var findings=[Behavior]()
    for topic in days.keys.sorted() {
      guard let group=days[topic] else {continue}
      let waking=topic=="睡醒有精神"
      let labels=group.values.filter{$0.count==1}
      guard !labels.isEmpty else {continue}
      var results=[Comparison](),companions=[(Comparison,Set<Date>)]()
      var summary:String?
      var differences=[String](),differenceDays=[Set<Date>]()
      var parallel=[(String,Set<Date>)]()
      for (key,name,unit) in [("sleepScore","睡眠总分","%"),("nightHRV","整晚 HRV"," ms"),("dayRestingHR","静息心率"," bpm")] {
        var yes=[Double](),no=[Double](),dated=[(Date,Bool,Double)]()
        for (day,labels) in group where labels.count==1 {
          guard let next=cal.date(byAdding:.day,value:waking ? 0:1,to:day),
                let obs=book.days[next]?.last[key],obs.date<=book.now else {continue}
          dated.append((day,labels.contains(true),obs.value))
          if labels.contains(true) {yes.append(obs.value)} else {no.append(obs.value)}
        }
        guard yes.count>=5,no.count>=5 else {continue}
        let q=PersonalBaseline.quantile
        guard let a=q(yes,0.5),let b=q(no,0.5),let upper=q(yes+no,0.75),let lower=q(yes+no,0.25)
              else {continue}
        // A stable companion measure limits what the changing score can
        // support. Do not turn a missing result into evidence of similarity.
        if abs(a-b)<1,let a1=q(yes,0.25),let a3=q(yes,0.75),
           let b1=q(no,0.25),let b3=q(no,0.75),max(a1,b1)<=min(a3,b3),
           let pairs=closePairs(dated,calendar:cal,direction:0) {
          companions.append((Comparison(name:name,unit:unit,withEvent:a,without:b,
                           yesCount:yes.count,noCount:no.count,pairs:pairs,changed:false),Set(dated.map{$0.0})))
          let comparable="\(name)中位数接近，有 \(n(a))\(unit)（\(yes.count)天），无 \(n(b))\(unit)（\(no.count)天）"
          parallel.append((comparable,Set(dated.map{$0.0})))
          continue
        }
        guard abs(a-b) >= max(1,(upper-lower)*0.5) else {continue}
        let dir:Double=a>b ? 1 : -1
        func stable(_ values:[Double],_ ref:Double,_ direction:Double) -> Bool {
          let consistent=values.filter{($0-ref)*direction>0}.count
          guard consistent*3 >= values.count*2 else{return false}
          return values.indices.allSatisfy { i in
            var copy=values;copy.remove(at:i)
            return ((q(copy,0.5) ?? ref)-ref)*direction>0
          }
        }
        guard stable(yes,b,dir),stable(no,a,-dir),
              let pairs=closePairs(dated,calendar:cal,direction:dir) else{continue}
        results.append(Comparison(name:name,unit:unit,withEvent:a,without:b,
                          yesCount:yes.count,noCount:no.count,pairs:pairs,changed:true))
        differenceDays.append(Set(dated.map{$0.0}))
        differences.append("\(name)中位数，有 \(n(a))\(unit)（\(yes.count)天），无 \(n(b))\(unit)（\(no.count)天）。另按相隔一周内匹配 \(pairs) 对日期，至少三分之二方向一致")
      }
      if !differences.isEmpty {
        let similar=parallel.filter {item in differenceDays.allSatisfy{$0==item.1}}.map{$0.0}
        let counter=similar.isEmpty ? "":"。同一组日期里，"+similar.joined(separator:"，")+"。不要把一项变化推广到整体"
        let timing=waking ? "与当天早上的记录对照，分成醒来有精神和醒来仍累两组。":"与次日的对照。"
        summary="本人明确记录「\(topic)」"+timing+differences.joined(separator:"，")+counter+"。同日矛盾和未提及的日子剔除。仅为个人关联，仍有其他因素共同变化。"
        results += companions.filter{item in differenceDays.allSatisfy{$0 == item.1}}.map{$0.0}
      }
      let yes = labels.filter{$0.contains(true)}.count
      findings.append(Behavior(topic:topic,counts:(yes,labels.count-yes),results:results,summary:summary))
    }
    return findings
  }
}

extension PersonalAnalysis {
  // Align pressure, movement and battery endpoints in real clock time. A
  // received value is not extended across a missing minute for this analysis.
  static func batteryContext(_ book: ReviewArchive) -> [String] {
    let end=Int(book.now.timeIntervalSince1970/60)
    let today=book.today, yesterday=book.yesterday
    func day(_ minute:Int) -> DayReview {
      Double(minute*60)<today.window.start.timeIntervalSince1970 ? yesterday : today
    }
    func point(_ key:String,_ minute:Int) -> Point? {
      let d=day(minute)
      let index=minute-Int(d.window.start.timeIntervalSince1970/60)
      return d.tracks[key]?.points[index]
    }
    func label(_ m:Int)->String {
      today.window.display(Date(timeIntervalSince1970:Double(m*60)),format:"MM-dd HH:mm")
    }
    var rows=[String](), battery=[(Int,Double)](), run=[(Int,Double)]()
    var first=0, streak=0
    func complete() {
      defer {run.removeAll(keepingCapacity:true);streak=0}
      guard streak>=15,run.count>=2,let a=run.first,let b=run.last,b.0-a.0>=10 else{return}
      let segment=label(first)+" 至 "+label(first+streak-1)+"各分钟身体压力都低。"
      var text=segment+"其中电量实际记录"+label(a.0)+" "+n(a.1)+"% 到 "+label(b.0)+" "+n(b.1)+"%，共 "+String(run.count)+" 笔。"
      if run.count>=3 && zip(run,run.dropFirst()).allSatisfy({$1.0-$0.0<=25 && $1.1 >= $0.1}) && b.1>a.1 {
        text+="所见电量逐步上升，两者有共同计算来源。"
      } else {text+="只比起止，不能推定中间变化。"}
      rows.append(text)
    }
    for m in end-480..<end {
      let p=point("bodyBattery",m)
      if let p {battery.append((m,p.value))}
      guard let pressure=point("stress",m),pressure.value<=25,!atExercise(pressure,day:day(m)) else {
        complete();continue
      }
      if streak==0 {first=m}
      streak+=1
      if let p {run.append((m,p.value))}
    }
    complete()
    rows=Array(rows.suffix(2))
    if let last=battery.last, let prior=battery.dropLast().last, last.0-prior.0>=10 {
      let times=label(prior.0)+" 和 "+label(last.0)
      if last.1==prior.1 { rows.append("最近两笔身体电量在 "+times+" 都为 "+n(last.1)+"%，只知道两个时刻相同。不要推断其间停滞或持续回升。") }
      if end-last.0>15 { rows.append("身体电量最新记录距今超过15分钟，用实际时间。") }
    }
    // A rising counter and a pulse change must actually overlap. Avoid FIT
    // segment counters, resets at midnight and the incomplete current minute.
    let times=(end-12..<end).filter{point("steps",$0)?.recovered==false}
    var intervals=[(Int,Int,Double)]()
    for (a,b) in zip(times,times.dropFirst()) where b-a<=2 && day(a).window.start==day(b).window.start {
      guard let pa=point("steps",a),let pb=point("steps",b),pb.value>=pa.value else{continue}
      if pb.value==pa.value {continue}
      if let prev=intervals.last,prev.1==a {
        intervals[intervals.count-1]=(prev.0,b,prev.2+pb.value-pa.value)
      } else {intervals.append((a,b,pb.value-pa.value))}
    }
    if let (a,b,delta)=intervals.last,delta>=10 {
      let before=(a-5..<a).compactMap{point("heartRate",$0)?.value}
      let during=(a...b).compactMap{point("heartRate",$0)?.value}
      if before.count>=3,during.count>=2,let x=PersonalBaseline.quantile(before,0.5),let y=PersonalBaseline.quantile(during,0.5) {
        rows.append(label(a)+" 至 "+label(b)+" 步数增加 "+n(delta)+"，心率从此前5分钟中位 "+n(x)+" 到这时中位 "+n(y)+" bpm。按计数出现时段判断走动，不能确定运动类型。")
        // Carry a direct timestamp check into the narrative. A walk
        // recorded later cannot be used to explain an earlier decline.
        let oxygen=(a...b).compactMap{point("spo2",$0)}.filter{!$0.recovered}
        if oxygen.count==b-a+1,let low=oxygen.map(\.value).min(),
           let high=oxygen.map(\.value).max(),low>=95,high-low<=2,
           let previous=(end-480..<a).last(where:{m in
             guard let p=point("spo2",m) else{return false}
             return !p.recovered && p.value>0 && p.value<90
           }),a-previous>=10 {
          rows.append("这段步数增加时，血氧逐分钟记录为 "+n(low)+"% 至 "+n(high)+"%。此前最后一次低于90%的直连记录早于这段走动 "+String(a-previous)+" 分钟。时间分开，先前的变化不能归因于刚才走动。")
        }
      }
    }
    return rows
  }
}

extension PersonalAnalysis {
  /// Compare the same 60 s statistic, weighting each eligible date once.
  /// Conditioning on pulse and clock reduces two confounders but does not
  /// identify posture, sleep or exertion. Do not present this as Garmin Status.
  static func personalVariability(_ book:ReviewArchive,live:LiveSnapshot)->[String] {
    let today=book.today
    guard live.connected,let now=live.variability,now.coverage != nil,now.pairs != nil,
          now.value>0,now.value.isFinite,today.window.minutes==1440,
          today.window.contains(now.at),(0...2.5).contains(book.now.timeIntervalSince(now.at)),
          let hr=fresh(live.values["heartRate"],for:"heartRate",now:book.now,window:today.window),
          !today.activities.values.contains(where:{$0.start<=now.at && $0.end>now.at.addingTimeInterval(-60)}) else{return []}
    let minute=Int(now.at.timeIntervalSince(today.window.start)/60)
    let left=max(0,minute-30),right=min(1440,minute+31)
    let quantile=PersonalBaseline.quantile
    var days=[Double]()
    for age in 1...28 {
      let day=book.day(age)
      guard day.window.minutes==1440,let points=day.tracks["rmssd60"]?.points,
            let pulses=day.tracks["heartRate"]?.points else {continue}
      var values=[Double]()
      for m in left..<right {
        guard let reading=points[m],!reading.recovered,
              let pulse=pulses[m],!pulse.recovered,abs(pulse.value-hr.value)<=5,
              abs(pulse.date.timeIntervalSince(reading.date))<=45,
              !day.activities.values.contains(where:{$0.start<=reading.date && $0.end>reading.date.addingTimeInterval(-60)})
        else {continue}
        values.append(reading.value)
      }
      if values.count>=3,let mid=quantile(values,0.5) {days.append(mid)}
    }
    guard days.count>=7,let a=quantile(days,0.25),let b=quantile(days,0.75),
          let mid=quantile(days,0.5) else {return []}
    let direction=now.value<a ? "低于" : now.value>b ? "高于" : "在"
    return ["个人一分钟 HRV 对照。过去28天同一时段前后30分钟、心率相差不超过每分钟5次，剔除已记录运动。"+String(days.count)+"天各有至少3笔，每天只取一个中位数。各日中位数的中间一半为 "+n(a)+"–"+n(b)+" ms，整体中位 "+n(mid)+" ms。现在这笔"+direction+"这个范围。单次与各日中位数对比只描述相对位置，活动和呼吸可能不同。不要把它当作佳明平衡范围。"]
  }
}
