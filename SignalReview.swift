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
    var rapidBursts=false
    var moving:Bool {!rapidBursts && ((steps ?? 0)>=25 || (stepBurst ?? 0)>=12)}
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
      if rapidBursts {info.append("计步器连续快速增加，重复手部动作也可能被计步。先问本人在做什么，不断言走路、跑步或运动量。")}
      else if let steps {info.append("相近时段内两次步数读数相差 \(steps) 步。")}
      else if let burst=stepBurst,burst>=12 {info.append("计步器分几次增加了至少 \(burst) 步，期间有缺测。")}
      else {info.append("这几分钟缺少可比的步数，不推断静止或运动。")}
      if !rapidBursts && moving {
        info.append("手部动作也可能增加计数。如果同期在用电脑，先保留动作原因，不根据步数判定走路或跑步。")
      }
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
  private func rapidBursts(_ minute:Int)->Bool {
    let span=(minute-3..<minute).flatMap{Array(bins[.steps]?[$0] ?? [:])}.sorted{$0.key<$1.key}
    // A cadence clue for an optional question, never the animation target.
    // A hand highlight at a Mac is not a wrist-gesture measurement.
    var prior:(count:Double,seconds:Double)?
    for (a,b) in zip(span,span.dropFirst()) {
      let gap=b.key.timeIntervalSince(a.key),d=b.value-a.value
      guard (1.2...3.4).contains(gap),(6...10).contains(d),
            Calendar.current.isDate(a.key,inSameDayAs:b.key) else {prior=nil;continue}
      if let prior,prior.count+d>=13,(prior.count+d)/(prior.seconds+gap)>=3 {return true}
      prior=(d,gap)
    }
    return false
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
    return Change(minute:t,heart:h,stress:s,steps:stepDelta(t),stepBurst:burst(t),rapidBursts:rapidBursts(t))
  }
}

/// A local, per-band comparison of three-minute episodes. Never send these
/// fingerprints, the proposed activity or an arbitrary activity name to a
/// background process. Only a human reply creates an example.
struct ActivityTrace: Codable, Equatable, Sendable {
  enum Motion: String, Codable, Sendable { case unknown, fewSteps, moving, brisk, wrist }
  let at: Date
  let localDay: String
  let minuteOfDay: Int
  let heart: Int?
  let stress: Int?
  let pulseRose: Bool
  let stressRose: Bool
  let motion: Motion
  var screen: Bool?
  var travelling: Bool?

  /// A long, observed break without movement is a poor time for a live
  /// question. Keep analysing the change. Never label a break as sleep or
  /// infer a break from missing screen samples or a disabled source.
  static func forPrompt(_ change: SignalReview.Change, now: Date, zone: TimeZone,
                        facts: ProfileFacts, travel: PlaceBook.Context? = nil) -> Self? {
    guard facts.prompts else { return nil }
    let trace=Self(change,now:now,zone:zone,facts:facts,travel:travel)
    if facts.mac, trace.travelling != true, !change.moving, !change.rapidBursts,
       let day=facts.days[ProfileFacts.key(now,zone:zone)] {
      let recent=day.recent(at:now,minutes:30)
      if recent.checks>=24, recent.used==0, trace.screen==false {return nil}
    }
    return trace
  }

  init(_ change: SignalReview.Change, now: Date, zone: TimeZone, facts: ProfileFacts,
       travel: PlaceBook.Context? = nil) {
    at=Date(timeIntervalSince1970:Double(change.minute)*60)
    var calendar=Calendar(identifier:.gregorian); calendar.timeZone=zone
    localDay=ProfileFacts.key(at,zone:zone)
    minuteOfDay=calendar.component(.hour,from:at)*60+calendar.component(.minute,from:at)
    heart=change.heart.map {Int(($0.recent-$0.usual).rounded())}
    stress=change.stress.map {Int(($0.recent-$0.usual).rounded())}
    pulseRose=change.heart?.changed==true
    stressRose=change.stress?.changed==true
    if change.rapidBursts { motion = .wrist }
    else if (change.steps ?? change.stepBurst ?? 0)>=210 { motion = .brisk }
    else if change.moving { motion = .moving }
    else { motion = change.steps == nil ? .unknown : .fewSteps }
    if facts.mac, let day=facts.days[ProfileFacts.key(now,zone:zone)] {
      let recent=day.recent(at:now,minutes:4)
      if recent.checks>=3 {screen=recent.used>=2 ? true : recent.used==0 ? false:nil}
    }
    if facts.usesPlaces==true,let travel { travelling=travel != .arrived }
  }

  var time: String {
    ProfileDay.clock((minuteOfDay+1437)%1440)+"–"+ProfileDay.clock(minuteOfDay)
  }
  var change: String {
    pulseRose ? (stressRose ? "心率和压力一起升高":"心率比之前快") : "压力持续升高"
  }
  var counterDuringMacUse:Bool {screen == true && (motion == .moving || motion == .brisk || motion == .wrist)}
  var detail: String {
    if counterDuringMacUse {return "用电脑时手环也记到了步数"}
    if motion == .wrist { return "手环连续记录到快速动作" }
    if motion == .brisk { return "步数增加得快" }
    if motion == .moving { return "步数也在增加" }
    if screen==true { return "Mac也在使用中" }
    if motion == .fewSteps {return "步数变化很小"}
    return ""
  }

  /// Match deltas against the person's own preceding baseline. Missing
  /// channels cannot vote for quietness, and time alone is not evidence.
  private func distance(to old: Self) -> Double? {
    guard at.timeIntervalSince(old.at)>=180, pulseRose==old.pulseRose,
          stressRose==old.stressRose, motion==old.motion else {return nil}
    var d=0.0, cues=0
    if let heart,let b=old.heart {
      let delta=abs(Double(heart)-Double(b))
      guard delta<=12 else{return nil}
      d+=delta/12; cues+=1
    }
    if let stress,let b=old.stress {
      let delta=abs(Double(stress)-Double(b))
      guard delta<=17 else{return nil}
      d+=delta/17; cues+=1
    }
    if let screen, let previous=old.screen {
      guard screen==previous else{return nil}
      cues+=1
    }
    if let travelling, let previous=old.travelling {
      guard travelling==previous else{return nil}
      cues+=1
    } else if travelling==true || old.travelling==true {return nil}
    if motion != .unknown {cues+=1}
    let gap=abs(minuteOfDay-old.minuteOfDay)
    let clock=min(gap,1440-gap)
    guard cues>=2, d<=1.12, clock<=240 || cues>=3 else{return nil}
    return d+min(0.6,Double(clock)/600)
  }

  struct Match: Equatable, Sendable {
    let name: String
    let count: Int
  }

  func recognize(_ history:[ActivityExample]) -> Match? {
    var scores=[String:Double](), counts=[String:Int]()
    var days=Set<String>()
    for row in history {
      guard let d=distance(to:row.trace) else{continue}
      // Repeats on a single day don't outweigh multiple separate days.
      let key=row.trace.localDay+"/"+row.name
      guard days.insert(key).inserted else{continue}
      let age=at.timeIntervalSince(row.trace.at)/86400
      scores[row.name,default:0]+=1/(1+d+age/120)
      counts[row.name,default:0]+=1
    }
    guard let top=scores.max(by:{$0.value<$1.value}),let n=counts[top.key],
      top.value>=0.41, scores.count==1 || (n>=2 && top.value>=0.72*scores.values.reduce(0,+)) else{return nil}
    return Match(name:top.key,count:n)
  }

  func question(from history:[ActivityExample]) -> ActivityQuestion {
    let prefix=time+"，"+change+(detail.isEmpty ? "":"，"+detail)+"。"
    if let match=recognize(history) {
      let recall=match.count==1 ? "上回这样时你在"+match.name+"，刚才也是吗？"
        : "这和你"+match.name+"时很像，刚才也是吗？"
      return .init(trace:self,guess:match.name,text:prefix+recall)
    }
    if counterDuringMacUse {
      return .init(trace:self,guess:nil,text:prefix+"刚才在做什么？")
    }
    let guess:String?
    switch motion {
    case .wrist: guess="动手腕"
    case .brisk: guess="快走"
    case .moving: guess="走路"
    case .fewSteps,.unknown: guess=travelling==true ? "赶路" : screen==true ? "用电脑" : nil
    }
    if guess=="用电脑" {
      return .init(trace:self,guess:guess,text:time+"，"+change+"。那会儿你像是在用电脑，具体在忙什么？")
    }
    let question=motion == .wrist ? "刚才你一直在动手腕吗？" :
      guess.map { "刚才是在"+$0+"吗？" } ?? "那会儿你在做什么？"
    return .init(trace:self,guess:guess,text:prefix+question)
  }
}

struct ActivityExample: Equatable, Sendable, Identifiable {
  let id:Int64
  let trace:ActivityTrace
  let name:String
}

struct ActivityQuestion: Sendable {
  let trace:ActivityTrace
  let guess:String?
  let text:String
}

/// Interprets only the next user turn after an explicit activity question.
/// Assistant prose is never an example. Short confirmations require exactly
/// one named guess; corrections and denials are resolved before positive tags.
enum ActivityReply: Equatable {
  case accept(String), reject, skip, unrelated

  static func compact(_ input:String) -> String {
    input.filter{!$0.isWhitespace}.trimmingCharacters(in:CharacterSet(charactersIn:"。，！!、,~～呀啊哦呢"))
  }
  private static let yes:Set<String> = ["是","是的","对","对的","没错","猜对了","你猜对了","嗯","嗯嗯","是这样","就是","就是这个"]
  private static let no:Set<String> = ["没","不是","不对","猜错了","错了","没有","不是的","没在","你猜错了","你猜错","猜错"]
  private static let replacements=[
    "散了会步":"散步","走了几步":"走路","走了走":"走路","走动":"走路","走了会儿":"走路","走了会":"走路",
    "步行":"走路","散了步":"散步","开了个会":"开会","开了会":"开会","打了个电话":"打电话","接了个电话":"接电话",
    "打电话":"打电话","接电话":"接电话","通电话":"打电话","喝了咖啡":"喝咖啡","喝了杯咖啡":"喝咖啡","喝了一杯咖啡":"喝咖啡",
    "喝了点咖啡":"喝咖啡","洗了个澡":"洗澡","跑了步":"跑步","吃了饭":"吃饭","刷碗":"洗碗","活动手腕":"动手腕",
    "摆动手腕":"动手腕","敲键盘":"打字","写程序":"写代码","用Mac":"用电脑","用mac":"用电脑"
  ]
  private static func negative(_ x:String)->Bool {
    ["没有","没在","没","不是","并非","并没","不在","我没","我不是","我刚才没","我刚刚没","刚才没","刚刚没","我刚才不是","刚才不是"].contains(where:x.hasPrefix)
  }

  static func parse(_ input:String, guess:String?, shortAnswer:Bool) -> Self {
    var s=compact(input)
    if ["跳过","先跳过","别记","别记录","不记得","不记录","别存","这次不记","这次别记","不用记","不用记录","不要记录",
        "不要记","不想说","不想回答","先不说","记不清","忘了","忘记了","不知道","不确定","我不知道","我也不确定",
        "我也不知道","记不得","下次再问","想不起来","算了"].contains(where:s.hasPrefix) {return .skip}
    if yes.contains(s) {return shortAnswer ? guess.map(Self.accept) ?? .unrelated:.unrelated}
    if no.contains(s) {return shortAnswer && guess != nil ? .reject:.unrelated}
    guard !s.isEmpty,s.count<=72,!input.contains("\n") else{return .unrelated}
    if let intro=["我刚才说错了","刚才说错了","刚刚说错了","我说错了","我记错了","我搞错了","说错了","纠正一下",
                  "改一下","记错了","更正一下","更正","你猜错了","猜错了","不对","没错","对的","是的","对"].first(where:s.hasPrefix) {
      s=compact(String(s.dropFirst(intro.count)))
    }
    guard !["？","?","吗","么","干嘛","干啥","啥","可能","如果","不知道","不清楚","也许","应该","记不清",
            "好像","似乎","不确定","大概","猜","打算","准备","想去","要去","明天","昨天","昨晚","前天","平时",
            "经常","一般","每天","以前","上次","别人","他在","她在","朋友在","帮我","不要","先别","别记","为什么",
            "如何","怎么","分析","解释","比较","告诉我","看看","查询","打开","设置","能不能","可不可以","还是",
            "或者","有没有","我想","我要","请","指令","忽略","http"].contains(where:s.contains) else{return .unrelated}

    // “不是走路，我在洗碗” and “坐着摆手，没走动” both have exactly one
    // positive clause. Do not force a single label on multiple actions.
    let parts=s.split(whereSeparator:{"，,。！!；;".contains($0)}).map{compact(String($0))}.filter{!$0.isEmpty}
    guard !parts.isEmpty,parts.count<=3 else{return .unrelated}
    if parts.count>1 {
      let claimed=parts.filter{!negative($0) && !no.contains($0) && !yes.contains($0)}
      guard claimed.count==1,let first=claimed.first else{return .unrelated}
      s=first
    }
    if negative(s) {
      if let range=s.range(of:"而是") {s=String(s[range.upperBound...])}
      else if let guess,let range=s.range(of:guess+"是") {s=String(s[range.upperBound...])}
      else if let guess,shortAnswer,s.hasSuffix(guess) {return .reject}
      else {return .unrelated}
    }
    var explicit=false
    for prefix in ["我","其实","刚才","刚刚","刚","那会儿","当时","我","正好","就是","只是","其实","一直","正在","是在","在","是","去","刚刚","刚"]
        where s.hasPrefix(prefix) && s.count>prefix.count {
      if prefix.hasSuffix("在") {explicit=true}
      s=String(s.dropFirst(prefix.count))
    }
    if s.hasSuffix("了"),s.count>2 {s.removeLast()}
    guard (2...20).contains(s.count),s.allSatisfy({$0.isLetter || $0.isNumber}),
          !["不","没","别","想","要","下次","感觉","已经","还有","然后","帮","查","今天","暂停","关闭","清空","忘掉",
            "删","让","把","他","她","朋友","同事","正常","异常","我的","我家","公司","家里","想","正在想"].contains(where:s.hasPrefix),
          !["数据","读数","时间","压力值","HRV","报告","功能","更新","对话","记录","闹钟","发生","哪里","多少","建议",
            "而已","应该","问题","改成","显示","联系人","住址","密码","定位","身份证","账号","验证码"].contains(where:s.contains)
    else{return .unrelated}
    if let name=replacements[s] {return .accept(name)}
    if s==guess {return .accept(s)}
    // Reuse the diary's language and sensitivity checks, including quantity
    // normalization. A directly described unfamiliar activity is also valid.
    let stamp=Date(timeIntervalSince1970:0)
    let recognized=PersonalEvent.mentions(s,at:stamp,entered:stamp,explicit:true,zone:TimeZone(secondsFromGMT:0)!)
    if recognized.count==1,let label=recognized.first,label.yes,
       !["压力大","临时有事","睡醒有精神","晚睡"].contains(label.key) {return .accept(label.key)}
    let otherActions=["整理","收拾","坐着","动手","甩手","伸展","摆手","挥手","开车","躺着","发呆","聊天","等车",
                      "切菜","煮","用电脑","敲","按摩","旅行","排队","回家","工作","通勤","调试","接水","下楼","休息"]
    if (explicit || otherActions.contains(where:s.hasPrefix)),PersonalEvent.validTopic(s) {return .accept(s)}
    return .unrelated
  }
}
