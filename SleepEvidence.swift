import Foundation

/// User-supplied sleep window. The limits can describe only a part of a night.
/// A correction never fabricates the band's score, HRV, stages or sleep need.
struct SleepWindow:Codable,Sendable,Equatable {
  let start:Date
  let end:Date
  var partial:Bool
  var valid:Bool {end>start && end.timeIntervalSince(start)<=86400}
  func period(_ zone:TimeZone)->String {
    let endDay=ReviewWindow(containing:end,timeZone:zone)
    return endDay.display(start,format:"MM/dd HH:mm")+"–"+endDay.display(end,format:endDay.contains(start) ? "HH:mm":"MM/dd HH:mm")
  }
}

struct SleepEvidence:Sendable {
  let interval:SleepWindow
  let confirmed:Bool
  let first:Double?
  let last:Double?
  let pulse:Double?
  let stress:Double?
  let breathing:Double?
  var levels:(start:Double,end:Double)? {
    guard let a=first,let b=last else{return nil}
    return (a,b)
  }
  var title:String {confirmed ? (interval.partial ? "睡眠片段":"睡眠记录"):"可能在睡觉"}
  func summary(_ zone:TimeZone)->String {
    var text=title+"  "+interval.period(zone)
    text += confirmed ? (interval.partial ? "，本人确认这段时间在睡，起止仅限有记录的部分。":"，时间由本人填写。"):"，从长时间少动、低压力和电量回升推测，需本人确认。"
    if let levels {
      text+="这段时间身体电量从 "+DayReview.number(levels.start)+"% 到 "+DayReview.number(levels.end)+"%。"
    }
    return text
  }

  static func find(_ day:DayReview,previous:DayReview,manual:SleepWindow?,now:Date)->Self? {
    let window=day.window
    var calendar=Calendar(identifier:.gregorian)
    calendar.timeZone=window.zone
    let lo=calendar.date(bySettingHour:18,minute:0,second:0,of:previous.window.start) ?? previous.window.start
    let hi=min(now,calendar.date(bySettingHour:12,minute:0,second:0,of:window.start) ?? window.end)
    typealias Point=DayReview.Reading
    func values(_ key:String,from:Date,to:Date)->[Point] {
      [previous,day].flatMap{$0.track(key).points.values}.filter{
        $0.date>=from && $0.date<=to && $0.date<=now
      }.sorted{$0.date<$1.date}
    }
    func sample(_ interval:SleepWindow,confirmed:Bool)->Self? {
      guard interval.valid,window.contains(interval.end),interval.end<=now else{return nil}
      let a=interval.start,b=interval.end
      let minutes=b.timeIntervalSince(a)/60
      func median(_ key:String)->Double? {
        let records=values(key,from:a,to:b)
        guard records.count>=15, Double(records.count)>=0.5*minutes else{return nil}
        return PersonalBaseline.quantile(records.map(\.value),0.5)
      }
      let power=values("bodyBattery",from:a,to:b)
      var from:Double?,to:Double?
      if let first=power.first, let last=power.last, first.date<last.date,
         first.date.timeIntervalSince(a)<900,b.timeIntervalSince(last.date)<900 {
        from=first.value;to=last.value
      }
      return .init(interval:interval,confirmed:confirmed,first:from,last:to,pulse:median("heartRate"),
                   stress:median("stress"),breathing:median("respiration"))
    }
    if let manual,let item=sample(manual,confirmed:true) {return item}
    guard hi.timeIntervalSince(lo)>=90*60 else{return nil}
    // Classify only a sufficiently long, observed portion. A stationary
    // period or a battery upswing alone is insufficient.
    let pulse=values("heartRate",from:lo,to:hi),stress=values("stress",from:lo,to:hi)
    let power=values("bodyBattery",from:lo,to:hi)
    guard pulse.count>=72,stress.count>=60,power.count>=6 else{return nil}
    let steps=values("steps",from:lo,to:hi)
    let activities=[previous,day].flatMap{$0.activities.values}
    let naps=Array(previous.naps)+Array(day.naps)
    let bucket=600
    func index(_ t:Date)->Int {Int(t.timeIntervalSince(lo))/bucket}
    let heartBuckets=Dictionary(grouping:pulse,by:{index($0.date)})
    let stressBuckets=Dictionary(grouping:stress,by:{index($0.date)})
    let middle=PersonalBaseline.quantile(pulse.map(\.value),0.5) ?? 0
    var first:Int?,best:Self?
    func finish(_ end:Int) {
      guard let start=first,end-start>=9 else{return}
      let p=power.filter{(start..<end).contains(index($0.date))}
      guard p.count>=6,let a=p.first,let b=p.last,window.contains(b.date),
            b.date.timeIntervalSince(a.date)>=90*60,b.value-a.value>=10,
            !zip(p,p.dropFirst()).contains(where:{$1.date.timeIntervalSince($0.date)>1800}),
            !zip(p,p.dropFirst()).contains(where:{$0.value-$1.value>5}) else{return}
      let interval=SleepWindow(start:a.date,end:b.date,partial:true)
      let before=pulse.filter{$0.date<a.date && a.date.timeIntervalSince($0.date)<3600}
      let after=pulse.filter{$0.date>b.date && $0.date.timeIntervalSince(b.date)<3600}
      guard let item=sample(interval,confirmed:false),let center=item.pulse,let body=item.stress,body<=22 else{return}
      // Require a visible transition in pulse around the measured period.
      let edge=[before,after].contains{group in
        group.count>=10 && (PersonalBaseline.quantile(group.map(\.value),0.5) ?? 0)>=center+5
      }
      guard edge else{return}
      if best==nil || b.date.timeIntervalSince(a.date)>best!.interval.end.timeIntervalSince(best!.interval.start) {
        best=item
      }
    }
    for n in 0..<index(hi) {
      let a=lo.addingTimeInterval(Double(n*bucket)),b=a.addingTimeInterval(Double(bucket))
      let h=heartBuckets[n] ?? [],s=stressBuckets[n] ?? []
      let movement=zip(steps,steps.dropFirst()).contains{x,y in
        y.date>=a && y.date<b && y.date.timeIntervalSince(x.date)<=600 && y.value-x.value>=30
      }
      let quiet=h.count>=8 && s.count>=6 && s.filter{$0.value<=25}.count*4>=s.count*3 &&
        (PersonalBaseline.quantile(h.map(\.value),0.5) ?? .infinity)<=middle+5 && !movement &&
        !activities.contains{$0.start<b && $0.end>a} && !naps.contains{$0.start<b && ($0.end ?? hi)>a}
      if quiet {
        if first==nil {first=n}
      } else {finish(n);first=nil}
    }
    finish(index(hi))
    return best
  }
}

extension ReviewArchive {
  var observedSleep:SleepEvidence? {
    guard today.sleep.isEmpty else{return nil}
    let key=ProfileFacts.key(today.window.start,zone:zone)
    guard !dismissedSleep.contains(key) else{return nil}
    return SleepEvidence.find(today,previous:yesterday,manual:confirmedSleep[key],now:now)
  }
}
