import Foundation

/// Runs on live measurements only. Re-reading the rolling buffer cannot add
/// evidence or turn a BLE warm-up or a cache replay into an episode.
struct SignalReview:Sendable {
  enum Field:String,Sendable {case heartRate,stress,steps}
  struct Reading:Sendable {
    let field:Field
    let at:Date
    let value:Double
  }
  struct Contrast:Sendable {
    let usual:Double
    let recent:Double
    let threshold:Double
    let changed:Bool
  }
  struct Change:Sendable {
    let minute:Int
    let heart:Contrast?
    let stress:Contrast?
    let steps:Int?
    let stepBurst:Int?
    var moving:Bool {(steps ?? 0)>=25 || (stepBurst ?? 0)>=12}
    var rise:String {
      if heart?.changed==true {return stress?.changed==true ? "心率和压力一起升高":"心率升高"}
      return "压力升高"
    }
    var token:String {"change/\(minute)"}
    var evidence:String {
      var info=["触发变化为"+rise+"，最近三个完整分钟每分钟都升高。"]
      for (key,metric) in [("心率（次/分）",heart),("佳明压力指数",stress)] {
        if let m=metric {
          info.append(key+"，之前十二分钟内有效分钟的中位数 \(Int(m.usual.rounded()))，最近三分钟的中位数 \(Int(m.recent.rounded()))。")
        }
      }
      if let steps {info.append("相近时段内两次步数读数相差 \(steps) 步。")}
      else if let burst=stepBurst,burst>=12 {info.append("这段时间有一小段走动，至少增加了 \(burst) 步。没有连续步数。")}
      else {info.append("这几分钟缺少可比的步数，不推断静止或运动。")}
      return info.joined(separator:"\n")
    }
  }
  private struct Hold:Sendable {
    var heart:Double?
    var stress:Double?
    var last:Int
    var calm=0
  }
  private var hold:Hold?
  private var connection:Date?
  private var previous:Int?
  private var bins=[Field:[Int:[Date:Double]]]()
  private var finished=[Field:[Int:Double]]()
  mutating func clear() {self=Self()}
  static func median(_ values:[Double])->Double {
    guard !values.isEmpty else{return 0}
    let a=values.sorted()
    return (a[a.count/2]+a[(a.count-1)/2])/2
  }
  static func minute(_ t:Date)->Int {Int(floor(t.timeIntervalSince1970/60))}
  static func routine(now:Date,zone:TimeZone)->String? {
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    switch c.component(.hour,from:now) {
    case 9...11:return "早间分析"
    case 21...23:return "晚间分析"
    default:return nil
    }
  }
  private mutating func ingest(_ points:[Reading],now:Date,since:Date,minute:Int) {
    // Frozen once complete. A late replay cannot change previously scored minutes.
    for r in points where r.value.isFinite && r.at>=since && r.at<=now {
      let t=Self.minute(r.at)
      guard (minute-19...minute).contains(t),t >= (previous ?? minute-19) else{continue}
      switch r.field {
      case .heartRate:guard (30...225).contains(r.value) else{continue}
      case .stress:guard (1...100).contains(r.value) else{continue}
      case .steps:guard (0...200_000).contains(r.value) else{continue}
      }
      bins[r.field,default:[:]][t,default:[:]][r.at]=r.value
    }
    for key in [Field.heartRate,.stress,.steps] {
      bins[key]=bins[key]?.filter{$0.key>=minute-19}
      if key == .steps {continue}
      finished[key]=finished[key]?.filter{$0.key>=minute-19}
      for (t,values) in bins[key] ?? [:] where t<minute && t >= (previous ?? minute-19) {
        guard values.count>=3,let a=values.keys.min(),let b=values.keys.max(),
              b.timeIntervalSince(a)>=20 else{continue}
        finished[key,default:[:]][t]=Self.median(Array(values.values))
      }
    }
  }
  func hasRecent(_ now:Date)->Bool {
    let m=Self.minute(now)
    return [Field.heartRate,.stress].contains {key in
      (m-2...m).contains {t in
        bins[key]?[t]?.keys.contains(where:{(0...90).contains(now.timeIntervalSince($0))})==true
      }
    }
  }
  private func contrast(_ key:Field,at m:Int)->Contrast? {
    guard let series=finished[key] else{return nil}
    let earlier=(m-15..<m-3).compactMap{series[$0]}
    let later=(m-3..<m).compactMap{series[$0]}
    guard earlier.count>=8,later.count==3,series[m-4] != nil || series[m-5] != nil else{return nil}
    let centre=Self.median(earlier)
    let mad=Self.median(earlier.map{abs($0-centre)})
    // Tunable sensitivity rules for personal monitoring, not clinical cutoffs.
    let limit=key == .heartRate ? max(15,centre*0.18,3*mad) : max(20,3*mad)
    let sustained=later.allSatisfy{$0-centre>=limit}
    return Contrast(usual:centre,recent:Self.median(later),threshold:limit,changed:sustained)
  }
  private func burst(_ minute:Int)->Int? {
    // Some bands publish a cumulative counter only while walking. A short
    // run of increases is positive evidence even if the whole interval is missing.
    let span=(minute-3..<minute).flatMap{Array(bins[.steps]?[$0] ?? [:])}.sorted{$0.key<$1.key}
    var increase=0.0,pairs=0
    for (a,b) in zip(span,span.dropFirst()) {
      let gap=b.key.timeIntervalSince(a.key),d=b.value-a.value
      guard d>=0 else{return nil}
      if gap<=45,d>0,d<=max(12,gap*4) {pairs+=1;increase+=d}
    }
    return pairs>=2 ? Int(increase):nil
  }
  func enoughForRoutine(_ now:Date)->Bool {
    let m=Self.minute(now)
    return hasRecent(now) && [Field.heartRate,.stress].contains {key in
      (m-10..<m).filter{finished[key]?[$0] != nil}.count>=5
    }
  }
  private func stepDelta(_ minute:Int)->Int? {
    let end=Date(timeIntervalSince1970:Double(minute)*60)
    let start=end.addingTimeInterval(-180)
    let samples=(bins[.steps] ?? [:]).values.flatMap{$0}.filter{
      (-75...60).contains($0.key.timeIntervalSince(start)) || (-75...0).contains($0.key.timeIntervalSince(end)) ||
        (start...end).contains($0.key)
    }.sorted{$0.key<$1.key}
    guard let a=samples.min(by:{abs($0.key.timeIntervalSince(start))<abs($1.key.timeIntervalSince(start))}),
          let b=samples.last,abs(a.key.timeIntervalSince(start))<=75,
          (0...75).contains(end.timeIntervalSince(b.key)),b.key.timeIntervalSince(a.key)>=110,
          b.value>=a.value,b.value-a.value<=1150 else{return nil}
    let span=samples.filter{$0.key>=a.key}
    guard zip(span,span.dropFirst()).allSatisfy({$0.value<=$1.value}) else{return nil}
    return Int(b.value-a.value)
  }
  mutating func observe(_ points:[Reading],now:Date,connectedSince since:Date?)->Change? {
    guard let since,since<=now else{clear();return nil}
    let t=Self.minute(now)
    if connection != since || previous.map({$0>t || $0+2<t})==true {
      clear();connection=since
    }
    ingest(points,now:now,since:since,minute:t)
    guard previous != t else{return nil}
    defer{previous=t}
    if var episode=hold {
      if t != episode.last+1 {episode.calm=0}
      let hr=finished[.heartRate]?[t-1]
      let st=finished[.stress]?[t-1]
      let pulseCalm=episode.heart.map {target in hr.map{$0<=target+6} ?? false} ?? true
      let stressCalm=episode.stress.map {target in st.map{$0<=target+9} ?? false} ?? true
      episode.calm=pulseCalm && stressCalm ? episode.calm+1:0
      episode.last=t
      hold=episode.calm>=4 ? nil:episode
      return nil
    }
    let h=contrast(.heartRate,at:t),s=contrast(.stress,at:t)
    guard h?.changed==true || s?.changed==true else{return nil}
    hold=Hold(heart:h?.changed==true ? h?.usual:nil,stress:s?.changed==true ? s?.usual:nil,last:t)
    return Change(minute:t,heart:h,stress:s,steps:stepDelta(t),stepBurst:burst(t))
  }
}
