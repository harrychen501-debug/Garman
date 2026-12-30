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
  var title:String {confirmed ? "睡眠记录":"可能在睡觉"}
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
    guard !today.hasSleep,today.last["sleepScore"]==nil else{return nil}
    let key=ProfileFacts.key(today.window.start,zone:zone)
    guard !dismissedSleep.contains(key) else{return nil}
    return SleepEvidence.find(today,previous:yesterday,manual:confirmedSleep[key],now:now)
  }
}


/// A single wake date, including the part before midnight. Use the band's
/// nightly summary when present. Otherwise count only actual coincident
/// sleep samples, never the unsampled minutes or a whole day's average.
struct SleepMeasures:Sendable {
  typealias Point=DayReview.Reading
  let start:Date?
  let end:Date?
  let asleep:Int?
  let partial:Bool
  let pulse:Double?
  let pressure:Double?
  let breathing:Double?
  let pressureHelp:String
  let points:[String:[Point]]
  let levels:(start:Double,end:Double)?
  init(current:DayReview,previous:DayReview,night:RecoveryContext.Night,fallback:SleepEvidence?) {
    let verified=night.recordedPeriod(in:current.window) != nil
    let first=verified ? night.bounds?.start:fallback?.interval.start
    let last=verified ? night.bounds?.end:fallback?.interval.end
    start=first;end=last
    levels=verified ? night.chargeEndpoints:fallback?.levels
    partial=fallback?.interval.partial==true || fallback?.confirmed==false
    let minutes=verified ? night.stageMinutes?.asleep:fallback.map{Int($0.interval.end.timeIntervalSince($0.interval.start)/60)}
    asleep=minutes
    var samples=[String:[Point]]()
    if let first,let last,first<last {
      for id in ["heartRate","stress","respiration","bodyBattery","spo2","hrvPoint","wristTemp","disruption"] {
        var rows=[Point]()
        for slice in [previous,current] {
          for (k,p) in slice.track(id).points where p.date>=first && p.date<=last {
            if verified {
              if let record=night.record {
                guard (record.level(at:p.date) ?? 0)>=2 else{continue}
              } else if (slice.sleep[k]?.value ?? 0)<2 {continue}
            }
            if slice.naps.contains(where:{$0.start<=p.date && ($0.end ?? .distantPast)>p.date}) {continue}
            rows.append(p)
          }
        }
        samples[id]=rows.sorted{$0.date<$1.date}
      }
    }
    points=samples
    func median(_ key:String)->Double? {
      guard let values=samples[key],values.count>=max(30,(minutes ?? night.staged)/2) else{return nil}
      return PersonalBaseline.quantile(values.map(\.value),0.5)
    }
    pulse=median("heartRate") ?? fallback?.pulse
    breathing=median("respiration") ?? fallback?.breathing
    if fallback==nil,let v=current.last["sleepStress"]?.value {
      pressure=v;pressureHelp="手环给出的睡眠期间平均压力。数值越低，身体越放松。"
    } else {
      pressure=median("stress") ?? fallback?.stress
      pressureHelp="这段睡眠中每分钟压力的中位数。数值越低，身体越放松。"
    }
  }
}


/// Nightly comparisons stay local. Every sentence has its own evidence
/// requirements. A missing measurement removes that comparison only.
extension SleepMeasures {
  private func pace(_ window:ReviewWindow)->String? {
    guard let start,let end,end.timeIntervalSince(start)>=10800,
          let power=points["bodyBattery"],power.count>=10 else{return nil}
    // Compare complete non-overlapping hours. No long interpolation across
    // gaps and no claim that an observed increase happened while disconnected.
    var gains=[(Date,Double)]()
    var a=start
    while a.addingTimeInterval(3600)<=end {
      let b=a.addingTimeInterval(3600)
      let samples=power.filter{$0.date>=a && $0.date<=b}
      if let first=samples.first,let last=samples.last,samples.count>=4,
         first.date.timeIntervalSince(a)<=600,b.timeIntervalSince(last.date)<=600,
         !zip(samples,samples.dropFirst()).contains(where:{$1.date.timeIntervalSince($0.date)>1200}) {
        gains.append((a,last.value-first.value))
      }
      a=b
    }
    guard gains.count>=3,let best=gains.max(by:{$0.1<$1.1}),best.1>=5,
      let second=gains.map({$0.1}).sorted(by:>).dropFirst().first,best.1-second>=2 else{return nil}
    let label=window.display(best.0,format:"HH:mm")+"–"+window.display(best.0.addingTimeInterval(3600),format:"HH:mm")
    if let levels,levels.end>levels.start {
      let share=best.1/(levels.end-levels.start)
      if (0.22...0.28).contains(share) {
        return label+"恢复最快，这一小时占总恢复量的四分之一左右"
      }
      if (0.30...0.36).contains(share) {
        return label+"恢复最快，这一小时占总恢复量的三分之一左右"
      }
    }
    return label+"这一小时恢复最快，身体电量涨了"+DayReview.number(best.1)+"%"
  }
  // Compare two fully covered hours by their medians. Never mistake a
  // lone high/low sample for a trend, or compare mismatched time windows.
  private func bookends(_ window:ReviewWindow)->String? {
    guard let start,let end,end.timeIntervalSince(start)>=10800 else{return nil}
    let tail=end.addingTimeInterval(-3600)
    func change(_ id:String)->Double? {
      let samples=points[id] ?? []
      func median(_ t:Date)->Double? {
        let hour=samples.filter{(0..<3600).contains($0.date.timeIntervalSince(t))}
        guard hour.count>=30,let first=hour.first,let last=hour.last,
              last.date.timeIntervalSince(first.date)>=2700 else{return nil}
        return PersonalBaseline.quantile(hour.map(\.value),0.5)
      }
      guard let a=median(start),let b=median(tail) else{return nil}
      return b-a
    }
    func time(_ date:Date)->String {window.display(date,format:"HH:mm")}
    let relative=time(tail)+"–"+time(end)+"比"+time(start)+"–"+time(start.addingTimeInterval(3600))
    if let resp=change("respiration"),let oxygen=change("spo2"),abs(resp)>=1.5,abs(oxygen)>=1.5 {
      return relative+"呼吸"+(resp<0 ? "慢":"快")+"，血氧"+(oxygen<0 ? "低":"高")+"了约"+DayReview.number(abs(oxygen))+"%"
    }
    if let pulse=change("heartRate"),let stress=change("stress"),abs(pulse)>=4,abs(stress)>=5,pulse*stress>0 {
      return relative+(pulse>0 ? "心率快，压力也更高":"心率慢，压力也更低")
    }
    return nil
  }
  private var sustainedRelaxation:Bool {
    guard let minutes=asleep,minutes>=60,let samples=points["stress"],samples.count*4>=minutes*3 else{return false}
    return samples.filter{$0.value<=25}.count*10>=9*samples.count
  }
  func findings(day:DayReview,previous:DayReview,night:RecoveryContext.Night,
                history:[DayReview],confirmed:Bool)->[String] {
    let window=day.window
    var messages=[String]()
    func add(_ sentence:String) {
      if !sentence.isEmpty && !messages.contains(sentence) {messages.append(sentence)}
    }
    func typical(_ values:[Double])->Double? {
      guard values.count>=5 else{return nil}
      return PersonalBaseline.quantile(values,0.5)
    }
    func usual(_ key:String)->Double? {typical(history.suffix(28).compactMap{$0.last[key]?.value})}
    func summary(_ key:String)->Double? {day.last[key]?.value}
    let staged=night.stageMinutes
    let recent=history.suffix(29)
    let nights=zip(recent,recent.dropFirst()).map{RecoveryContext.night(endingOn:$1,previous:$0)}
    let prior=nights.compactMap{$0.stageMinutes}.filter{$0.unknown==0}
    let minutes=asleep.map(Double.init)
    let powerGain=levels.map{$0.end-$0.start}
    let reference=typical(nights.filter{($0.record==nil)==(night.record==nil)}.compactMap{$0.charge})
    let durationDelta=minutes.flatMap{m in typical(prior.map{Double($0.asleep)}).map{m-$0}}
    let response=powerGain.flatMap{value in reference.map{value-$0}}
    let pressureChange=summary("sleepStress").flatMap{v in usual("sleepStress").map{v-$0}}
    let hrvChange=summary("nightHRV").flatMap{v in usual("nightHRV").map{v-$0}}
    let pulseChange=pulse.flatMap{p in typical(nights.compactMap{$0.pulse.count>=30 ? PersonalBaseline.quantile($0.pulse,0.5):nil}).map{p-$0}}
    func diff(_ value:Double)->String {DayReview.number(abs(value))}
    let segment=partial ? "这段时间":"这一觉"
    let stagesOK = staged?.unknown==0 && !partial
    if !confirmed && partial {
      if let levels,levels.end>levels.start {
        add("这段时间动得少，身体电量在恢复，可能睡着了")
      }
      return messages
    }
    if stagesOK,let delta=durationDelta,let charge=response,abs(delta)>=25,abs(charge)>=6 {
      add("比平时"+(delta>0 ? "多睡":"少睡")+diff(delta)+"分钟，身体电量"+(delta*charge<0 ? "反而":"")+(charge>0 ? "多":"少")+"恢复了"+diff(charge)+"%")
    } else if let powerGain,powerGain>=5,let pressure,pressure<=25 {
      let percent=diff(powerGain)+"%"
      if sustainedRelaxation,let samples=points["bodyBattery"],samples.count>=10,
         zip(samples,samples.dropFirst()).allSatisfy({$0.value<=$1.value && $1.date.timeIntervalSince($0.date)<=1200}) {
        add(segment+"大部分时候都很放松，身体电量持续回升")
      } else if let levels,levels.end>=80 {
        add(segment+"压力较低，"+(partial ? "电量回到了":"醒来时电量已回到")+DayReview.number(levels.end)+"%")
      } else {
        add(segment+"身体压力较低，电量回升了"+percent)
      }
    } else if let delta=response,!partial,abs(delta)>=6 {
      add("和自己的平时相比，这一觉身体电量"+(delta>0 ? "多":"少")+"恢复了"+diff(delta)+"%")
    } else if let levels,levels.end>levels.start {
      add(segment+"补回了"+diff(levels.end-levels.start)+"%的身体电量")
    }
    if let staged,staged.unknown>0 {
      let awake=staged.awake>0 ? "中途清醒了"+String(staged.awake)+"分钟，另有":"有"
      add(awake+String(staged.unknown)+"分钟手环没分辨出睡眠状态")
    }
    if let line=pace(window) {add(line)}
    if let line=bookends(window) {add(line)}
    if stagesOK,let m=minutes,let need=previous.last["sleepNeed"],(360...600).contains(need.value) {
      let gap=need.value-m
      if gap>=25 {add("比昨晚建议的睡眠时长少了"+diff(gap)+"分钟")}
      else if let staged,staged.awake<=15 {
        if gap<=0,staged.awake>0 {add("睡够了昨晚建议的时长，中途清醒了"+String(staged.awake)+"分钟")}
      }
    }
    if stagesOK,let recorded=staged {
      let deep=typical(prior.map{Double($0.deep)})
      let rem=typical(prior.map{Double($0.rem)})
      let awake=typical(prior.map{Double($0.awake)})
      let interruptions=summary("awakenings")
      if let awake,Double(recorded.awake)-awake>=15 {
        let wake=interruptions.map{"夜里醒了"+DayReview.number($0)+"次，"} ?? ""
        add(wake+"中途清醒的时间比平时多了"+diff(Double(recorded.awake)-awake)+"分钟")
      } else if let deep,let rem {
        let a=Double(recorded.deep)-deep,b=Double(recorded.rem)-rem
        if max(abs(a),abs(b))>=15 {
          let key=abs(a)>=abs(b) ? "深睡":"快速眼动睡眠"
          let n=abs(a)>=abs(b) ? a:b
          add(key+"比平时"+(n>0 ? "多":"少")+"了"+diff(n)+"分钟")
        }
      }
    }
    if let rest=summary("dayRestingHR"),let base=typical(history.suffix(7).compactMap{$0.last["dayRestingHR"]?.value}),
       abs(rest-base)>=3,let p=pulse,let basePulse=typical(nights.suffix(7).compactMap{$0.pulse.count>=30 ? PersonalBaseline.quantile($0.pulse,0.5):nil}),abs(p-basePulse)>=3,(rest-base)*(p-basePulse)>0 {
      add(rest>base ? "睡眠心率和静息心率都比过去一周高":"睡眠心率和静息心率都比过去一周低")
    }
    if let a=hrvChange,let b=pulseChange,abs(a)>=4,abs(b)>=3,a*b<0 {
      add(a>0 ? "睡着后心率比平时慢，心率变异更高，身体更放松":"睡着后心率比平时快，心率变异偏低，身体没平时放松")
    } else if let d=pressureChange,abs(d)>=5,let r=response,r*d<0,!partial {
      add(d>0 ? "睡着后压力比平时高，身体电量也恢复得少":"睡着后压力比平时低，身体电量也恢复得多")
    } else if let a=hrvChange,abs(a)>=5 {
      add("这次睡眠中的心率变异比平时"+(a>0 ? "高":"低")+diff(a)+"毫秒")
    }
    // Check oxygen and breathing only when they repeatedly coincide.
    // A low or isolated sample never becomes a diagnosis or a cause.
    let oxygen=points["spo2"] ?? [],breaths=points["respiration"] ?? []
    if oxygen.count>=12,let center=PersonalBaseline.quantile(oxygen.map(\.value),0.5),let breathing {
      let lower=oxygen.filter{$0.value<=center-4}
      let aligned=lower.compactMap{p in breaths.min{abs($0.date.timeIntervalSince(p.date))<abs($1.date.timeIntervalSince(p.date))}.flatMap{abs($0.date.timeIntervalSince(p.date))<=60 ? $0.value:nil}}
      if aligned.count>=3,let rate=PersonalBaseline.quantile(aligned,0.5),abs(rate-breathing)>=2 {
        add("血氧偏低的几次，呼吸也比这次睡眠的其他时候"+(rate>breathing ? "快":"慢"))
      }
    }
    if let breathing,let typicalRate=typical(nights.compactMap{$0.breathing.count>=30 ? PersonalBaseline.quantile($0.breathing,0.5):nil}),
       abs(breathing-typicalRate)>=1.5 {
      let delta=breathing-typicalRate
      add("睡着后每分钟比平时"+(delta>0 ? "多":"少")+"呼吸"+DayReview.number(abs(delta),decimals:1)+"次")
    }
    if let delta=summary("skinDelta"),abs(delta)>=0.5,let pulseChange,pulseChange*delta>0,abs(pulseChange)>=3 {
      add(delta>0 ? "睡着时皮温和心率都比平时高":"睡着时皮温和心率都比平时低")
    }
    // Use score components only as comparisons. Do not expose hidden
    // grades, invent a weight, or derive a missing score from them.
    if !partial,let score=summary("sleepScore"),let base=usual("sleepScore"),abs(score-base)>=5 {
      let labels=["sleepDurationScore":"睡眠时长","combinedAwakeScore":"睡眠连续性","sleepRestlessnessScore":"翻身和躁动情况","deepSleepScore":"深睡","remSleepScore":"快速眼动睡眠","lightSleepScore":"浅睡","interruptionsScore":"睡眠连续性","awakeTimeScore":"中途清醒时间","awakeningsCountScore":"夜间醒来次数","sleepQuality":"睡眠质量","sleepRecovery":"睡眠恢复"]
      var changes=[(String,Double)]()
      for id in labels.keys.sorted() {
        guard let value=summary(id),let ref=usual(id),(score-base)*(value-ref)>0,abs(value-ref)>=8 else{continue}
        changes.append((labels[id]!,value-ref))
      }
      if let main=changes.max(by:{abs($0.1)<abs($1.1)}) {
        add("睡眠总分比平时"+(score>base ? "高":"低")+"，其中变化最明显的是"+main.0)
      }
    }
    if messages.isEmpty,let b=pressure,b<=25,let samples=points["heartRate"],samples.count>=30,
       let high=PersonalBaseline.quantile(samples.map(\.value),0.9),let low=PersonalBaseline.quantile(samples.map(\.value),0.1),high-low<=8 {
      add("睡着后心率比较平稳，身体压力也较低")
    }
    return messages
  }
}

enum DailyGuidance {
  static func tonight(_ book:ReviewArchive)->Int? {
    let day=book.today
    guard let need=day.last["sleepNeed"],day.window.contains(need.date),need.date<=book.now,
          (360...600).contains(need.value),need.value.rounded()==need.value else{return nil}
    var calendar=Calendar(identifier:.gregorian);calendar.timeZone=book.zone
    guard calendar.component(.hour,from:need.date)>=4 else{return nil}
    return Int(need.value)
  }
  static func lines(target:Int?,screen:ScreenTimeline?,energy:Double?)->[String] {
    var result=[String]()
    if let minutes=target,(360...600).contains(minutes) {
      result.append("今晚建议睡"+ProfileDay.duration(minutes).replacingOccurrences(of:" ",with:""))
    }
    if let screen,screen.continuous>=30 {
      let span=ProfileDay.duration(screen.continuous).replacingOccurrences(of:" ",with:"")
      result.append("已连续工作"+span+"，可以起来走走")
    } else if let screen,screen.total>=240 {
      result.append("今天屏幕用得久，休息时可以看看远处")
    }
    if let energy,energy>0,energy<=25 {
      result.append("身体电量剩得不多，接下来可以安排些轻松的事")
    }
    return result
  }
}
