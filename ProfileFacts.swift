import Foundation

// Dates in a personal log are local civil dates, not inferred hours in UTC.
// Health history is strictly local. There is deliberately no blanket export
// from ProfileFacts to a prompt, notification, log or developer interface.
struct ProfileBasics: Codable, Sendable, Equatable {
  var age:Int?
  var height:Int?
  var weight:Double?
  var sex:String?
  var blood:String?
  var rh:String?
  static func decodeBand(_ row:[Int:Int])->Self {
    var value=Self()
    if let years=row[2],(1...120).contains(years){value.age=years}
    if let cm=row[3],(40...250).contains(cm){value.height=cm}
    if let tenth=row[4],(20...4500).contains(tenth){value.weight=Double(tenth)/10}
    if let id=row[1],(0...1).contains(id){value.sex=id==0 ? "女":"男"}
    return value
  }
  var empty:Bool {age==nil && height==nil && weight==nil && sex==nil && blood==nil && rh==nil}
}
struct DatedBasics:Sendable {
  let stamp:Date
  let value:ProfileBasics
}

struct MedicalHistory:Codable,Sendable,Equatable,Identifiable {
  var id=UUID()
  var category:String
  var name:String
  var year:Int?
  var who:String?
  var detail:String=""
  var hasValue:Bool {
    let value=name.trimmingCharacters(in:.whitespacesAndNewlines)
    let empty=["","无","没有","不清楚","不详","未知","未填","未填写","不记得","记不清","不确定","不适用","—","--","-"]
    guard !empty.contains(value) else{return false}
    return category != "家族病史" || who.map(Self.family.contains)==true
  }
  var label:String {
    [who,name,year.map{String($0)+" 年"},detail].compactMap{$0}.filter{!$0.isEmpty}.joined(separator:" · ")
  }
  static let categories:[(String,[String])]=[
    ("慢性病史",["糖尿病","高血压","血脂异常","冠心病","脑卒中","哮喘","慢阻肺","甲状腺疾病","肾病","肿瘤","痛风"]),
    ("传染病史",["病毒性肝炎","结核病","新冠","麻疹","流感","水痘"]),
    ("手术史",["阑尾切除","胆囊手术","骨科手术","眼科手术","扁桃体手术","剖宫产"]),
    ("过敏史",["青霉素","磺胺类","头孢类","食物","花粉","尘螨","乳胶"]),
    ("用药情况",["日常用药","临时用药","曾经用药","营养补充剂"]),
    ("家族病史",["糖尿病","高血压","心脏病","脑卒中","肿瘤","哮喘","肾病"]),
    ("遗传病史",["地中海贫血","血友病","蚕豆病","家族性高胆固醇血症"]),
    ("住院史",["内科住院","外科住院","产科住院","康复住院"]),
    ("外伤史",["骨折","烧伤","头部外伤","韧带损伤"]),
    ("输血史",["输血","血浆","红细胞","血小板"]),
    ("接种记录",["流感疫苗","乙肝疫苗","破伤风疫苗","新冠疫苗","HPV 疫苗","狂犬病疫苗"]),
    ("其他病史",["睡眠障碍","偏头痛","贫血","关节疾病","消化系统疾病","职业病"])
  ]
  static let family=["父亲","母亲","兄弟","姐妹","子女","祖父","祖母","外祖父","外祖母","其他亲属"]
  static func choices(_ key:String)->[String]{categories.first{$0.0==key}?.1 ?? []}
}
struct ProfilePlace:Codable,Sendable,Equatable,Identifiable {
  var name:String
  var latitude:Double
  var longitude:Double
  var id:String {"\(latitude),\(longitude)"}
  static func area(named name:String,latitude:Double,longitude:Double)->ProfilePlace? {
    guard latitude.isFinite,longitude.isFinite,(-90...90).contains(latitude),(-180...180).contains(longitude) else{return nil}
    let place=ProfilePlace(name:String(name.trimmingCharacters(in:.whitespacesAndNewlines).prefix(64)),
                           latitude:(latitude*10).rounded()/10,longitude:(longitude*10).rounded()/10)
    return place.valid ? place:nil
  }
  var valid:Bool {(-90...90).contains(latitude) && (-180...180).contains(longitude) && !name.isEmpty}
}
struct ProfileWeather:Codable,Sendable,Equatable {
  var stamp:Date
  var celsius:Double
  var humidity:Int
  var code:Int?
  var sky:String {
    switch code ?? -1 {
    case 0:return "晴"
    case 1,2:return "多云"
    case 3:return "阴"
    case 45,48:return "雾"
    case 51...57,61...67,80...82:return "雨"
    case 71...77,85,86:return "雪"
    case 95,96,99:return "雷雨"
    default:return ""
    }
  }
  var temperature:String {String(Int(celsius.rounded()))+"°C"}
  var compact:String {([sky,temperature,"湿度"+String(humidity)+"%"]).filter{!$0.isEmpty}.joined(separator:"  ")}
  var text:String {DayReview.number(celsius,decimals:1)+" °C  湿度 "+String(humidity)+"%"}
}
struct ProfileDay:Codable,Sendable,Equatable {
  static let idleLimit=5
  var active=0
  var late=0
  var last:Int?
  var sampled=0
  var slot:Int?
  var screenOn:Int?
  var recentUse:[Int]?
  var recentChecks:[Int]?
  // Optional for existing records. A brief pause is only credited when input resumes.
  var continuous:Int?
  var waitingMinutes:Int?
  var measuredAt:Date?
  mutating func endUse() {continuous=nil;waitingMinutes=nil}
  func currentUse(at now:Date)->Int {
    guard let measuredAt,(0...95).contains(now.timeIntervalSince(measuredAt)) else{return 0}
    return max(0,continuous ?? 0)
  }
  // The plot keeps local minutes for today and the trailing hour only.
  // Analysis sees only the totals in its own (at most 60 minute) window.
  func recent(at now:Date,minutes:Int)->(used:Int,checks:Int) {
    let end=Int(now.timeIntervalSince1970/60)
    let range=(end-min(60,max(1,minutes))+1)...end
    return ((recentUse ?? []).filter(range.contains).count,(recentChecks ?? []).filter(range.contains).count)
  }
  mutating func eraseMac() {
    active=0;late=0;last=nil;sampled=0;slot=nil;screenOn=nil;recentUse=nil;recentChecks=nil
    endUse();measuredAt=nil
  }
  var planned:Int?
  var weather:ProfileWeather?
  mutating func observe(at now:Date,zone:TimeZone,usingMac:Bool,unlocked:Bool=true,
                        previousDay:ProfileDay?=nil) {
    let key=Int(now.timeIntervalSince1970/60)
    if !unlocked {endUse()}
    guard key>(slot ?? Int.min) else{return}
    if slot==nil,let previousDay,previousDay.slot==key-1,unlocked {
      continuous=previousDay.currentUse(at:now)
      if (continuous ?? 0)>0 {waitingMinutes=previousDay.waitingMinutes}
    } else if slot != key-1 || currentUse(at:now)==0 {endUse()}
    slot=key;sampled+=1;measuredAt=now
    // On a new day keep the tail of the previous hour for the right-hand
    // strip. A skipped check stays unknown, even between two active samples.
    let midnight=Int(ReviewWindow(containing:now,timeZone:zone).start.timeIntervalSince1970/60)
    let first=min(midnight,key-59)
    recentChecks=(recentChecks ?? previousDay?.recentChecks ?? []).filter{$0>key-60 && $0<key}+[key]
    recentUse=(recentUse ?? previousDay?.recentUse ?? []).filter{$0>=first && $0<key}
    guard unlocked else{return}
    screenOn=(screenOn ?? 0)+1
    guard usingMac else{
      if (continuous ?? 0)>0 {
        waitingMinutes=(waitingMinutes ?? 0)+1
        if (waitingMinutes ?? 0)>=Self.idleLimit {endUse()}
      }
      return
    }
    let gap=min(Self.idleLimit-1,max(0,waitingMinutes ?? 0))
    let added=1+gap
    continuous=(continuous ?? 0)+added
    waitingMinutes=nil
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    for minute in (key-gap)...key {
      recentUse?.append(minute)
      let tick=Date(timeIntervalSince1970:Double(minute)*60)
      if minute>=midnight {
        active+=1
        if c.component(.hour,from:tick)>=22 {late+=1}
      }
    }
    last=c.component(.hour,from:now)*60+c.component(.minute,from:now)
  }
  static func duration(_ minutes:Int)->String {
    if minutes<60{return String(minutes)+" 分钟"}
    return String(minutes/60)+" 小时"+(minutes%60==0 ? "":" \(minutes%60) 分")
  }
  static func clock(_ minute:Int)->String{String(format:"%02d:%02d",minute/60,minute%60)}
  // Merge overlapping intervals. Future appointments cannot explain the past.
  static func plannedTime(_ intervals:[DateInterval],in window:ReviewWindow,until now:Date)->Int {
    var end=window.start,seconds:TimeInterval=0
    for event in intervals.sorted(by:{$0.start<$1.start}) {
      let a=max(end,event.start),b=min(now,window.end,event.end)
      if b>a {seconds+=b.timeIntervalSince(a);end=b}
    }
    return Int(seconds/60)
  }
}
/// Draw the observed sessions themselves on the same grid as the vitals.
/// Each lit column maps back to the original timestamps, not the chart scale.
struct ScreenTimeline:Sendable {
  struct Track:Sendable {
    let zone:TimeZone
    let through:Int
    let periods:[ClosedRange<Int>]
    let dots:[Int?]
    init(from start:Int,through:Int,day:ProfileDay,zone:TimeZone) {
      self.zone=zone;self.through=through
      var runs=[ClosedRange<Int>]()
      for k in day.recentUse ?? [] where k>=start && k<=through {
        if let last=runs.last {
          if k<=last.upperBound {continue}
          if k==last.upperBound+1 {
            runs[runs.count-1]=last.lowerBound...k
            continue
          }
        }
        runs.append(k...k)
      }
      periods=runs
      let width=TrendGrid.count
      var columns=[Int?](repeating:nil,count:width)
      if let a=runs.first?.lowerBound,let b=runs.last?.upperBound {
        func x(_ minute:Int)->Int {
          guard b>a else{return width-1}
          return ((minute-a)*(width-1)+(b-a)/2)/(b-a)
        }
        var previous = -1
        for (index,run) in runs.enumerated() {
          var lo=x(run.lowerBound),hi=x(run.upperBound)
          // Keep a break visible when a day has more minutes than dots.
          if runs.count*2-1<=width {
            let last=width-1-(runs.count-1-index)*2
            lo=min(last,max(lo,previous<0 ? 0:previous+2))
            hi=run.count==1 ? lo:min(last,max(lo,hi))
          }
          for n in lo...hi {columns[n]=index}
          previous=hi
        }
      }
      dots=columns
    }
    private func time(_ minute:Int)->String {
      let date=Date(timeIntervalSince1970:Double(minute)*60)
      var c=Calendar(identifier:.gregorian);c.timeZone=zone
      return ProfileDay.clock(c.component(.hour,from:date)*60+c.component(.minute,from:date))
    }
    func caption(_ column:Int)->String? {
      guard dots.indices.contains(column),let index=dots[column] else{return nil}
      let span=periods[index]
      let end=span.upperBound==through ? " 至今":"–"+time(span.upperBound+1)
      return time(span.lowerBound)+end+"  "+ProfileDay.duration(span.count)
    }
  }
  let total:Int,continuous:Int
  let day:Track,hour:Track
  init(_ data:ProfileDay,at now:Date,zone:TimeZone) {
    total=data.active;continuous=data.currentUse(at:now)
    let key=Int(now.timeIntervalSince1970/60)
    let period=ReviewWindow(containing:now,timeZone:zone)
    let start=Int(period.start.timeIntervalSince1970/60)
    day=Track(from:start,through:key,day:data,zone:zone)
    hour=Track(from:key-59,through:key,day:data,zone:zone)
  }
}

struct DailyInquiry:Codable,Sendable,Equatable {
  struct Choice:Codable,Sendable,Equatable {
    let title:String
    let tag:String
    let yes:Bool
    init(_ title:String,_ tag:String,_ yes:Bool=true){self.title=title;self.tag=tag;self.yes=yes}
  }
  var id:String
  var date:String
  var text:String
  var choices:[Choice]
  var reason:String
}
struct ProfileFacts:Codable,Sendable,Equatable {
  var basics=ProfileBasics()
  var suppressBand=Set<String>()
  var habits=[String:String]()
  var history=[MedicalHistory]()
  // Only explicit responses. No missing row is ever treated as a negative answer.
  var responses=[String:String]()
  var diary=[String:[String:Bool]]()
  var sleep:[String:SleepWindow]?
  var dismissedSleep:Set<String>?
  var surveys=Set<String>()
  var manualMass=[String:Double]()
  var importedMass=[String:Double]()
  var allowScale=false
  var prompts=true
  var mac=false
  var macInChat:Bool?
  var autoResponses:Bool?
  var dailyReview:Bool?
  var usesPlaces:Bool?
  var places:PlaceBook?
  var automaticEnabled:Bool {autoResponses==true || dailyReview==true}
  func screenSummary(now:Date,zone:TimeZone)->String? {
    guard mac,let today=days[Self.key(now,zone:zone)],today.sampled>0 else{return nil}
    let recent=today.recent(at:now,minutes:15)
    var text="今天这台 Mac 估计用了 \(today.active) 分钟"
    let ongoing=today.currentUse(at:now)
    if ongoing>0 {text+="，这次连续约 \(ongoing) 分钟"}
    if recent.checks>=10 {text+="，刚才 15 分钟内有 \(recent.used) 分钟在用（检查了 \(recent.checks) 分钟）"}
    return text+"。按亮屏、解锁和操作间隔估算，不代表视线、坐姿、具体工作、情绪或睡眠。"
  }
  var calendar=false
  var city:ProfilePlace?
  var followWeather:Bool?
  var share=false
  var days=[String:ProfileDay]()
  static let topics=["喝咖啡","饮酒","吃夜宵","运动","午睡","加班","跑步","出差","晚睡","压力大","户外活动","睡醒有精神","长时间坐着","临时有事","放松娱乐"]
  static let frequencies:[(String,[String])]=[
    ("工作方式",["坐着多","经常走动","体力劳动","经常轮班","不固定"]),
    ("作息",["早睡早起","晚睡晚起","晚睡早起","轮班","不固定"]),
    ("运动",["几乎不","每周 1–2 次","每周 3–4 次","每周 5 次以上"]),
    ("咖啡",["不喝","偶尔喝","每天 1 杯","每天 2 杯以上"]),
    ("饮酒",["不喝","偶尔喝","每周几次","几乎每天"]),
    ("吸烟",["不吸","已戒","偶尔","每天"]),
    ("饮食",["规律","时间不定","常吃夜宵","经常外食","素食"]),
    ("午睡",["不睡","偶尔","经常","每天"]),
    ("睡眠感受",["通常睡得好","容易醒","入睡慢","醒来仍累","不固定"])
  ]
  static func key(_ day:Date,zone:TimeZone = .current)->String {
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    return String(format:"%04d-%02d-%02d",c.component(.year,from:day),c.component(.month,from:day),c.component(.day,from:day))
  }
  static func date(_ key:String,zone:TimeZone)->Date? {
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    let p=key.split(separator:"-").compactMap{Int($0)}
    guard p.count==3, (1900...2200).contains(p[0]),let time=c.date(from:DateComponents(year:p[0],month:p[1],day:p[2])),
          self.key(time,zone:zone)==key else{return nil}
    return time
  }
  static func label(_ key:String)->String { String(key.suffix(5)).replacingOccurrences(of:"-",with:"/") }
  static func kg(_ weight:Double)->String {DayReview.number(weight,decimals:1)+" kg"}
  var visibleHabits:[String] {
    Self.frequencies.compactMap{key,options in
      guard let item=habits[key],options.contains(item),!["不喝","不吸","不睡","几乎不"].contains(item) else{return nil}
      return key+" · "+item
    }
  }
  // Keep explicit negative answers for comparisons, without filling the
  // overview with absent activities. A tired morning is a reported feeling.
  func visibleDiary(_ key:String,following:Set<String>=[])->[String] {
    Self.summary((diary[key] ?? [:]).filter{$0.value || $0.key=="睡醒有精神"},following:following)
  }
  func visibleWeather(_ date:String,now:Date,zone:TimeZone)->ProfileWeather? {
    guard city != nil, let w=days[date]?.weather,
          Self.key(w.stamp,zone:zone)==date,w.stamp<=now,
          date<Self.key(now,zone:zone) || now.timeIntervalSince(w.stamp)<7200 else{return nil}
    return w
  }
  var visibleHistory:[(String,[MedicalHistory])] {
    MedicalHistory.categories.compactMap{cat,_ in
      let values=history.filter{$0.category==cat && $0.hasValue}
      return values.isEmpty ? nil:(cat,values)
    }
  }
  mutating func markNoHistory(_ categories:Set<String>) {
    for (key,_) in MedicalHistory.categories where categories.contains(key) &&
        !history.contains(where:{$0.category==key}) && responses[key]==nil {responses[key]="无"}
  }
  mutating func keep(_ entry:MedicalHistory) {
    guard entry.hasValue,
          MedicalHistory.categories.contains(where:{$0.0==entry.category}) else{return}
    history.removeAll{$0.id==entry.id}
    history.append(entry)
    responses[entry.category]=nil
  }
  func combined(_ band:ProfileBasics?,asOf now:Date,zone:TimeZone)->ProfileBasics {
    var v=basics
    if !suppressBand.contains("年龄"){v.age=v.age ?? band?.age}
    if !suppressBand.contains("身高"){v.height=v.height ?? band?.height}
    if !suppressBand.contains("性别"){v.sex=v.sex ?? band?.sex}
    let data=massSeries(asOf:now,zone:zone)
    if let key=data.keys.max() {v.weight=data[key]}
    else if !suppressBand.contains("体重"){v.weight=v.weight ?? band?.weight}
    return v
  }
  func massSeries(asOf now:Date,zone:TimeZone)->[String:Double] {
    let today=Self.key(now,zone:zone)
    let series=(allowScale ? importedMass:[:]).merging(manualMass){_,manual in manual}
    return series.filter{$0.key<=today && (2...450).contains($0.value)}
  }
  mutating func dismissSleep(_ date:String) {
    if dismissedSleep==nil {dismissedSleep=[]}
    dismissedSleep?.insert(date)
    sleep?[date]=nil
  }
  mutating func confirmSleep(_ value:SleepWindow?,on date:String,zone:TimeZone,now:Date) {
    if let value {
      guard value.valid,value.end<=now,date==Self.key(value.end,zone:zone) else{return}
      if sleep==nil {sleep=[:]}
      sleep?[date]=value;dismissedSleep?.remove(date)
    }else{sleep?[date]=nil}
    if sleep?.isEmpty==true {sleep=nil}
  }
  mutating func setMass(_ weight:Double?,at:Date,zone:TimeZone) {
    basics.weight=nil
    manualMass[Self.key(at,zone:zone)]=weight
    if weight==nil {suppressBand.insert("体重")} else {suppressBand.remove("体重")}
  }
  mutating func mark(_ topic:String,_ response:Bool?,on date:String,following:Set<String>=[]) {
    guard Self.topics.contains(topic) || following.contains(topic) || (response==nil && diary[date]?[topic] != nil) else{return}
    diary[date,default:[:]][topic]=response
    if diary[date]?.isEmpty==true {diary[date]=nil}
  }
  func observations(now:Date,zone:TimeZone,following:Set<String>=[])->[PersonalEvent] {
    var cal=Calendar(identifier:.gregorian);cal.timeZone=zone
    let lower=cal.date(byAdding:.day,value:-56,to:cal.startOfDay(for:now))!
    return diary.filter{$0.key>=Self.key(lower,zone:zone) && $0.key<=Self.key(now,zone:zone)}.flatMap { (key,values)->[PersonalEvent] in
      guard let d=Self.date(key,zone:zone),d>=lower,d<=now else{return []}
      return values.filter{Self.topics.contains($0.key) || following.contains($0.key)}.map{PersonalEvent(day:d,key:$0.key,yes:$0.value)}
    }
  }
  static func summary(_ values:[String:Bool],following:Set<String>=[])->[String] {
    (topics+following.sorted()).compactMap{tag in
      guard let yes=values[tag] else{return nil}
      let names=HealthProfile.labels(for:tag)
      return yes ? names.0:names.1
    }
  }
  func inquiry(at now:Date,zone:TimeZone,context:ProfileSignals,recorded:[PersonalEvent]=[],following:[String]=[])->DailyInquiry? {
    guard prompts else{return nil}
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    let hour=c.component(.hour,from:now)
    guard hour>=5 else{return nil}
    let prev=c.date(byAdding:.day,value:-1,to:now)!
    let today=Self.key(now,zone:zone),yesterday=Self.key(prev,zone:zone)
    let slot=today+(hour<16 ? "/am":"/pm")
    guard !surveys.contains(slot) else{return nil}
    func unknown(_ day:String,_ key:String)->Bool {
      diary[day]?[key]==nil && !recorded.contains{$0.key==key && Self.key($0.day,zone:zone)==day}
    }
    func yesNo(_ day:String,_ text:String,_ key:String,_ why:String,_ yes:String="有",_ no:String="没有")->DailyInquiry {
      .init(id:slot,date:day,text:text,choices:[.init(yes,key),.init(no,key,false)],reason:why)
    }
    if (5..<16).contains(hour) {
      if mac,let previous=days[yesterday],previous.late>=20,unknown(yesterday,"加班"),
         unknown(yesterday,"放松娱乐") && unknown(yesterday,"临时有事") {
        return .init(id:slot,date:yesterday,text:"昨晚 22 点后还在用 Mac，当时在忙什么？",
          choices:[.init("在加班","加班"),.init("放松娱乐","放松娱乐"),.init("临时有事","临时有事")],
          reason:"昨晚 22 点后有 \(previous.late) 分钟操作记录。只整理你回答的内容。")
      }
      if context.energyLow && unknown(today,"睡醒有精神") {
        return yesNo(today,"今天醒来时，你觉得有精神吗？","睡醒有精神","用你的感受核对手环记录的恢复情况。","有精神","还很累")
      }
      if unknown(yesterday,"晚睡") && (context.energyLow || c.component(.weekday,from:now)%2==0) {
        return yesNo(yesterday,"昨晚比你平时睡得晚吗？","晚睡","结合次日的体感和睡眠记录看作息。","比平时晚","和平时差不多")
      }
      if unknown(today,"睡醒有精神") && hour>=5 {
        return yesNo(today,"今天睡醒后感觉怎么样？","睡醒有精神","看手环的恢复数据和你的感觉是否一致。","有精神","还很累")
      }
    }
    if mac,(days[today]?.active ?? 0)>=120,unknown(today,"长时间坐着") {
      return yesNo(today,"用电脑的时候，有连续坐很久吗？","长时间坐着","电脑使用时间和坐着的时间分开记录。","有","经常起来")
    }
    if let weather=visibleWeather(today,now:now,zone:zone),
       weather.celsius>=30,unknown(today,"户外活动") {
      return .init(id:slot,date:today,text:"今天室外比较热，你在外面活动过吗？",
                   choices:[.init("有","户外活动"),.init("一直在室内","户外活动",false)],
                   reason:"室外天气只有在你实际外出时才有参考价值。")
    }
    if context.moved && unknown(today,"运动") && unknown(today,"户外活动") && unknown(today,"临时有事") {
      return .init(id:slot,date:today,text:"刚才活动量上来了，你在做什么？",
                   choices:[.init("在运动","运动"),.init("临时有事","临时有事"),.init("在户外","户外活动")],
                   reason:"步数和心率一起变化，先确认当时的情况。")
    }
    if context.stressUp && unknown(today,"压力大") && unknown(today,"放松娱乐") {
      return .init(id:slot,date:today,text:"这会儿你感觉忙或紧张吗？",
                   choices:[.init("有点紧张","压力大"),.init("在放松","放松娱乐")],
                   reason:"用你的感受核对手环压力读数。")
    }
    // Revisit a personal activity only if the day is genuinely unknown.
    // Rotate so it never becomes the same daily questionnaire.
    let serial=c.ordinality(of:.day,in:.era,for:now) ?? 0
    if !following.isEmpty && (hour>=16 || serial%2==0) {
      for n in following.indices {
        let key=following[(n+serial)%following.count]
        if unknown(yesterday,key) {
          return yesNo(yesterday,"昨天有没有「"+key+"」？",key,"你之前提过这件事，记录后可以对照今天的状态。")
        }
      }
    }
    let candidates=["喝咖啡","运动","午睡","加班","饮酒"]
    let offset=c.component(.day,from:now)%candidates.count
    for i in 0..<candidates.count {
      let key=candidates[(offset+i)%candidates.count]
      if unknown(yesterday,key) {
        let text=["喝咖啡":"昨天喝过咖啡吗？","运动":"昨天有运动吗？","午睡":"昨天睡过午觉吗？","加班":"昨天有加班吗？","饮酒":"昨天喝过酒吗？"]
        return yesNo(yesterday,text[key]!,key,"补上昨天的生活背景，用来对照今天的状态。")
      }
    }
    return nil
  }
  mutating func answer(_ q:DailyInquiry,choice:DailyInquiry.Choice?,following:Set<String>=[]) {
    surveys.insert(q.id)
    if let choice,q.choices.contains(choice),diary[q.date]?[choice.tag]==nil {mark(choice.tag,choice.yes,on:q.date,following:following)}
  }

  // A bounded, allowlisted summary for explicit, memory-enabled chat requests.
  // No clinical history, dates of birth, free text, place names or event details.
  func analysisContext(at now:Date,zone:TimeZone,following:Set<String>=[])->[String] {
    var text=[String]()
    if macInChat==true,let screen=screenSummary(now:now,zone:zone) {text.append(screen)}
    guard share else{return text}
    let v=combined(nil,asOf:now,zone:zone)
    var items=[String]()
    if let years=v.age {items.append("年龄 \(years) 岁")}
    if let h=v.height {items.append("身高 \(h) cm")}
    if let w=v.weight {items.append("体重 "+Self.kg(w))}
    for (key,choices) in Self.frequencies {
      if let value=habits[key],choices.contains(value) {items.append(key+" "+value)}
    }
    if !items.isEmpty {text.append("用户自己填写的平时情况，不能代替当天记录。"+items.joined(separator:"，"))}
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    for i in 0..<7 {
      let date=Self.key(c.date(byAdding:.day,value:-i,to:now)!,zone:zone)
      var row=Self.summary(diary[date] ?? [:],following:following)
      if let current=days[date] {
        if mac,current.active>0,(i != 0 || macInChat != true) {
          row.append("Mac 有操作约 \(current.active) 分钟"+(current.late>=5 ? "，其中 22 时后约 \(current.late) 分钟":""))
        }
        if calendar,let minutes=current.planned, minutes>0 {row.append("日历安排 \(minutes) 分钟，未确认出席")}
        if let w=visibleWeather(date,now:now,zone:zone) {
          let t=ReviewWindow(containing:w.stamp,timeZone:zone).display(w.stamp,format:"HH:mm")
          row.append(t+" 室外 "+w.text+"，仅代表该时刻的室外环境")
        }
      }
      if !row.isEmpty{text.append(date+" "+row.joined(separator:"，"))}
    }
    return text
  }
}
struct ProfileSignals:Sendable {
  var energyLow=false
  var moved=false
  var stressUp=false
}


// Parse explicitly labelled exports locally. Ignore every column except date,
// mass and units. Never infer a unit from the magnitude of the measurement.
enum ProfileScaleCSV {
  static func decode(_ data:Data,now:Date,zone:TimeZone)->[String:Double] {
    guard data.count<=16_777_216,let csv=String(data:data,encoding:.utf8) else{return [:]}
    let rows=csv.split(whereSeparator:\.isNewline)
    guard let first=rows.first else{return [:]}
    let delimiter:Character=first.contains("\t") ? "\t":first.contains(";") ? ";":","
    func columns(_ s:Substring)->[String] {
      var fields=[String](),next="",quote=false
      for c in s {
        if c=="\"" {quote.toggle();continue}
        if c==delimiter && !quote {fields.append(next);next=""} else {next.append(c)}
      }
      if quote{return []}
      fields.append(next)
      return fields.map{$0.trimmingCharacters(in:.whitespacesAndNewlines).replacingOccurrences(of:"\u{feff}",with:"")}
    }
    func normalize(_ text:String)->String {
      text.lowercased().filter{!" _-()[]（）".contains($0)}
    }
    let header=columns(first).map(normalize)
    guard let date=header.firstIndex(where:{["date","time","datetime","timestamp","日期","时间","测量日期","测量时间","记录时间"].contains($0)}),
      let mass=header.firstIndex(where:{["weight","体重","kg","体重kg","体重公斤","体重千克","weightkg","体重斤","weightlb","weightlbs","体重lb","lb","lbs"].contains($0)}) else{return [:]}
    let unit=header.firstIndex(where:{["unit","单位","体重单位","weightunit"].contains($0)})
    let implied=header[mass].replacingOccurrences(of:"weight",with:"").replacingOccurrences(of:"体重",with:"")
    let today=ProfileFacts.key(now,zone:zone)
    var latest=[String:(String,Double)]()
    for row in rows.dropFirst() where row.count<4096 {
      let fields=columns(row)
      guard fields.count==header.count,let v=Double(fields[mass]),v.isFinite else{continue}
      let u=normalize(unit.map{fields[$0]} ?? implied)
      let kg:Double
      switch u {
      case "kg","千克","公斤":kg=v
      case "斤":kg=v/2
      case "lb","lbs","磅":kg=v*0.45359237
      default:continue
      }
      let stamp=fields[date].replacingOccurrences(of:"/",with:"-")
      let day=String(stamp.prefix(10))
      guard (2...450).contains(kg),day<=today,ProfileFacts.date(day,zone:zone) != nil else{continue}
      let time=String(stamp.dropFirst(10).prefix(9))
      if !time.isEmpty {
        let parts=time.dropFirst().split(separator:":")
        guard time.hasPrefix("T") || time.hasPrefix(" "),parts.count>=2,let hour=Int(parts[0]),
              (0...23).contains(hour),let minute=Int(parts[1]),(0...59).contains(minute) else{continue}
        if day==today {
          var c=Calendar(identifier:.gregorian);c.timeZone=zone
          if hour*60+minute>c.component(.hour,from:now)*60+c.component(.minute,from:now){continue}
        }
      }
      if (latest[day]?.0 ?? "") <= time {latest[day]=(time,(kg*10).rounded()/10)}
    }
    return latest.mapValues{$0.1}
  }
}

extension ProfileFacts {
  // Only used by the isolated preview app.
  static func illustrative(at date:Date,zone:TimeZone)->Self {
    var p=ProfileFacts()
    p.basics=ProfileBasics(age:32,height:175,weight:68.4,sex:"男",blood:"A",rh:nil)
    p.habits=["工作方式":"坐着多","运动":"每周 3–4 次","咖啡":"每天 1 杯","作息":"晚睡晚起"]
    p.mac=true;p.prompts=true
    var c=Calendar(identifier:.gregorian);c.timeZone=zone
    let yesterday=Self.key(c.date(byAdding:.day,value:-1,to:date)!,zone:zone)
    // Four sessions totalling 124 minutes, including 32 minutes in progress.
    let key=Int(date.timeIntervalSince1970/60)
    let checks=Array((key-191)...key)
    let used=checks.filter { minute in
      let age=key-minute
      return age<32 || (43...52).contains(age) || (68...110).contains(age) || (139...177).contains(age)
    }
    p.days[Self.key(date,zone:zone)]=ProfileDay(active:used.count,last:c.component(.hour,from:date)*60+c.component(.minute,from:date),sampled:checks.count,slot:key,screenOn:139,recentUse:used,recentChecks:checks,continuous:32,measuredAt:date)
    p.city=ProfilePlace(name:"演示城市",latitude:0,longitude:0)
    p.days[Self.key(date,zone:zone)]?.weather=ProfileWeather(stamp:date,celsius:23,humidity:62,code:2)
    p.days[yesterday]=ProfileDay(active:251,late:54,last:1398,sampled:620)
    return p
  }
}

