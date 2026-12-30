import Foundation

/// Strictly bounded background inputs. These values never contain coordinates,
/// a calendar entry, a note, health history, an identifier or a verbatim turn.
struct ReviewOpportunity:Sendable {
  typealias Travel=PlaceBook.Context
  let now:Date
  let zone:TimeZone
  let change:SignalReview.Change?
  let routine:String?
  var travel:Travel?
  var title:String {change?.rise ?? routine ?? "状态变化"}
  var tokens:[String] {
    [change?.token,routine.map{ProfileFacts.key(now,zone:zone)+"/"+$0}].compactMap{$0}
  }
  func allowed(_ f:ProfileFacts)->Bool {
    !tokens.isEmpty && (routine==nil || f.dailyReview==true)
      && (change==nil || f.autoResponses==true) && (travel==nil || f.usesPlaces==true)
  }
  func packet(archive:ReviewArchive,live:LiveSnapshot,instructions:String,facts:ProfileFacts,
              reports:[PersonalEvent]) ->AnalysisPacket? {
    guard allowed(facts),archive.now==now,archive.zone==zone else{return nil}
    let today=ProfileFacts.key(now,zone:zone)
    let allowed=Set(ProfileFacts.topics)
    let confirmed=reports+facts.observations(now:now,zone:zone)
    let marks=confirmed.filter{$0.day<=now && allowed.contains($0.key)}
    let grouped=Dictionary(grouping:marks,by:{ProfileFacts.key($0.day,zone:zone)+"/"+$0.key})
    let clear=grouped.values.compactMap{values -> PersonalEvent? in
      guard Set(values.map(\.yes)).count==1 else{return nil}
      return values.max{($0.recentStatement ?? .distantPast)<($1.recentStatement ?? .distantPast)}
    }.sorted { $0.day==$1.day ? $0.key<$1.key:$0.day<$1.day }
    let day=clear.filter{ProfileFacts.key($0.day,zone:zone)==today && $0.yes}
    let recent=day.filter{event in
      guard let at=event.recentStatement else{return false}
      return (0...3600).contains(now.timeIntervalSince(at))
    }.map(\.key)
    let untimed=day.map(\.key).filter{!recent.contains($0)}
    var lines=[String]()
    if !recent.isEmpty {lines.append("近一小时本人明确说刚做过的事："+recent.joined(separator:"、")+"。")}
    if !untimed.isEmpty {lines.append("今天本人提过的事（时间未确定）"+untimed.joined(separator:"、")+"。")}
    if let text=facts.screenSummary(now:now,zone:zone){lines.append(text)}
    if let travel {lines.append(travel.background)}
    let prompt=instructions.components(separatedBy:AnalysisPacket.reportHeader)[0]+"""

    ## 主动分析
    用户没有提问。你是安静的日常观察者。只给一条新的、有用的发现，最多三句，160 字以内。没有新发现、只有读数、原因与影响都缺依据时只返回 SKIP。
    先看当时的活动、前后的变化、平时同一时间的表现。有走动先看负荷与停下后的恢复，需要猜时用“如果”。只有本人提到过的行为才能作为具体解释的线索，时间不明不要建立先后关系。喝咖啡、开会、熬夜均不得凭心率或压力直接认定。只有近一小时本人明确说刚喝过咖啡，才考虑用“如果”解释当时变化。
    压力只反映身体的负荷，不能据此写成心情紧张。用电脑、位置变化只作背景，有助于解释这次变化才提。不同信号无法对上时省略猜测。早间优先说昨夜恢复对今天的影响，晚间优先说今天可能影响今晚的一件事。
    说清这次变化意味着什么。活动确认由本机根据本人记录单独提问，这里不要再提问。不要请求授权或新增任务。不要罗列数字、复述提示、套用固定模板或输出任何标题。
    """
    let merged=PersonalAnalysis.make(archive,live:live,instructions:prompt,
        recall:.init(events:clear,profile:lines))
    let trigger=[routine,change?.evidence].compactMap{$0}.joined(separator:"\n")
    guard merged.hasEvidence || change != nil else{return nil}
    return AnalysisPacket(at:now,summary:"这次要看的变化\n"+trigger+"\n"+merged.summary,
      instructions:prompt+"\n告诉本人这次变化更像什么以及为什么。每个读数后紧接它对当下状态或下一步选择的意义。有关联的读数可以一起解释。只有读数、增减和时长时输出 SKIP。",hasEvidence:true,measured:merged.measured)
  }
  func answer(_ raw:String,for packet:AnalysisPacket)->String? {
    guard !raw.uppercased().contains("SKIP"),let message=DailyObservations.filter(raw),
          (6...180).contains(message.count),packet.passesScreen(message),
          !["无法判断","不能说明","无法确认","我建议你测","及时就医","剩余电量为","主动分析","没有新发现","证据不足","建议咨询","腕上血氧","休息区","验证一下","后半段","前半段"].contains(where:message.contains),
          message.filter(\.isNumber).count<=10 else{return nil}
    if ["咖啡","咖啡因","美式","拿铁"].contains(where:message.contains) {
      guard change?.moving != true,packet.summary.components(separatedBy:"\n").contains(where:{
          $0.contains("近一小时本人明确说刚做过的事") && $0.contains("喝咖啡")
        }), message.contains("如果") else{return nil}
    }
    if message.contains("通勤") && (travel==nil || travel == .moving) {return nil}
    if ["在公司","到家","你在家","你刚刚到","你正在工作","你在加班","你刚喝","你正在喝"].contains(where:message.contains){return nil}
    if let change,change.moving && ["没有走","一直坐","没怎么动","没有活动","没在动","没有动"].contains(where:message.contains) {return nil}
    if !packet.summary.contains("这台 Mac") && ["电脑","屏幕","Mac"].contains(where:message.contains){return nil}
    return message
  }
}

/// One serial, ephemeral Codex call per distinct event. The app stays in the
/// menu bar. No notifications, focus changes, external timers or login prompts.
@MainActor final class BackgroundAnalysis {
  private var detector=SignalReview()
  private var queued:SignalReview.Change?
  private var device:String?
  private var generation:UUID?
  private var link:Date?
  private var timezone:TimeZone?
  private var job:Process?
  private var reader:Task<Void,Never>?
  private var timer:Task<Void,Never>?
  private var token=UUID()
  private var request:ReviewOpportunity?
  private var deadline=Date.distantPast
  var onState:((String,Bool)->Void)?
  private(set) var status=""
  var running:Bool {reader != nil || job != nil}
  private func state(_ text:String,changed:Bool=false) {
    if status != text || changed {status=text;onState?(text,changed)}
  }
  private func stopRun() {
    token=UUID();request=nil;reader?.cancel();reader=nil;timer?.cancel();timer=nil
    let old=job;job=nil
    if let old,old.isRunning {old.terminate()}
  }
  func reset() {
    stopRun();detector.clear();queued=nil;device=nil;generation=nil;link=nil;timezone=nil
    deadline = .distantPast;state("")
  }
  private func current(_ model:AppModel,_ key:String)->Bool {
    !model.preview && !model.isMaintainingLocalStorage && !model.isClearingReadingHistory &&
      model.bluetooth.reviewArchiveID==key && model.bluetooth.bandArchiveID==key &&
      model.bluetooth.isConnected && model.bluetooth.connectedSince==link &&
      model.localHistoryGeneration==generation && timezone==TimeZone.current
  }
  private static func inputs(_ model:AppModel,_ now:Date,_ since:Date)->[SignalReview.Reading] {
    var samples=[SignalReview.Reading]()
    for field in [SignalReview.Field.heartRate,.stress,.steps] {
      guard let kind=MetricKind(rawValue:field.rawValue) else{continue}
      var rows=model.history[kind] ?? []
      if let current=model.metrics[kind]{rows.append(current)}
      for p in rows where p.origin == .watch && p.timestampIsMeasurement != false &&
          p.timestamp>=since && p.timestamp<=now && now.timeIntervalSince(p.timestamp)<=1200 {
        samples.append(.init(field:field,at:p.timestamp,value:p.value))
      }
    }
    return samples
  }
  func evaluate(model:AppModel,device key:String,db:ConversationStore,facts f:ProfileFacts,now:Date,
                zone:TimeZone,travel:ReviewOpportunity.Travel?=nil) throws {
    guard f.automaticEnabled,!model.preview,try db.isRecallEnabled() else{reset();return}
    guard let since=model.bluetooth.connectedSince,since<=now,model.bluetooth.isConnected,
          model.bluetooth.bandArchiveID==key,model.bluetooth.reviewArchiveID==key,
          !model.isMaintainingLocalStorage,!model.isClearingReadingHistory else{reset();return}
    if device != key || link != since || generation != model.localHistoryGeneration || timezone != zone {
      reset();device=key;link=since;generation=model.localHistoryGeneration;timezone=zone
    }
    if let old=request,!old.allowed(f) {stopRun()}
    let measurements=Self.inputs(model,now,since)
    let event=detector.observe(measurements,now:now,connectedSince:since)
    if f.autoResponses != true { queued=nil }
    else if let event { queued=event }
    if let event=queued,SignalReview.minute(now)-event.minute>2 {queued=nil}
    guard !running,now>=deadline,detector.hasRecent(now) else{return}
    var scheduled=f.dailyReview==true && detector.enoughForRoutine(now) ? SignalReview.routine(now:now,zone:zone):nil
    if let period=scheduled,try db.checkedReview(ProfileFacts.key(now,zone:zone)+"/"+period){scheduled=nil}
    let change=queued
    guard change != nil || scheduled != nil else{return}
    if try db.pendingActivity(at:now) != nil {queued=nil;return}
    // Keep routine analysis separate from a just-detected activity.
    if change != nil { scheduled=nil }
    let next=ReviewOpportunity(now:now,zone:zone,change:change,routine:scheduled,travel:f.usesPlaces==true ? travel:nil)
    guard next.allowed(f) else{return}
    queued=nil
    let activity=change.flatMap{ActivityTrace.forPrompt($0,now:now,zone:zone,facts:f,travel:next.travel)}
    guard let cli=GarmeanAnalysis.automaticExecutable,let guide=try? AnalysisPacket.loadInstructions() else{
      if activity != nil,try db.reserveReview(next.tokens,at:now) {
        try finish(next,db:db,activity:activity,text:nil,received:false)
      } else {state("本机没有可用的 Codex。")}
      return
    }
    let root=AppPaths.root,id=UUID()
    token=id;request=next
    let hrv=model.liveVariability(at:now)
    var live=LiveSnapshot(connected:true,variability:hrv.value,extended:hrv.extended,recentHRV:hrv.recent)
    for name in Instrument.ids+["intensityMinutes"] {
      guard let kind=MetricKind(rawValue:name),let p=model.metrics[kind],p.origin == .watch,p.timestamp>=since,
            p.timestamp<=now,p.timestampIsMeasurement != false,p.value.isFinite,model.display(kind) != "—",
            now.timeIntervalSince(p.timestamp)<=kind.definition.freshness else{continue}
      live.values[name]=DayReview.Reading(date:p.timestamp,value:p.value,recovered:false)
    }
    state("正在检查"+next.title+"。")
    let builder=Task.detached(priority:.utility) { [live] ()throws->AnalysisPacket? in
      let local=try ConversationStore(root:root,device:key)
      guard try local.isRecallEnabled() else{return nil}
      let saved=try local.facts()
      guard next.allowed(saved) else{return nil}
      let reports=try local.personalRecords(now:now,zone:zone).observations
      var archive=try ReviewArchive.load(root:root,device:key,now:now,zone:zone)
      try Task.checkCancellation()
      for p in measurements {archive.add(p.field.rawValue,at:p.at,value:p.value,recovered:false)}
      for (key,p) in live.values {archive.add(key,at:p.date,value:p.value,recovered:false)}
      archive.confirmedSleep=saved.sleep ?? [:];archive.dismissedSleep=saved.dismissedSleep ?? []
      return next.packet(archive:archive,live:live,instructions:guide,facts:saved,reports:reports)
    }
    reader=Task { @MainActor [weak self,weak model] in
      let result=await withTaskCancellationHandler(operation:{await builder.result},onCancel:{builder.cancel()})
      guard let self,self.token==id,!Task.isCancelled else{return}
      self.reader=nil
      guard let model,self.current(model,key),next.now.addingTimeInterval(180)>Date() else{self.stopRun();return}
      do {
        guard try db.isRecallEnabled() else{self.stopRun();return}
        let latest=try db.facts()
        guard next.allowed(latest),latest.mac==f.mac,latest.usesPlaces==f.usesPlaces,
          try db.reserveReview(next.tokens,at:next.now) else{self.stopRun();return}
        do {
          guard let packet=try result.get() else {
            self.stopRun()
            try self.finish(next,db:db,activity:activity,text:nil,received:false)
            return
          }
          try self.send(packet,cli:cli,model:model,device:key,db:db,id:id,next:next,activity:activity)
        } catch {
          self.stopRun()
          try self.finish(next,db:db,activity:activity,text:nil,received:false)
        }
      } catch {self.stopRun();self.deadline=Date().addingTimeInterval(180);self.state("检查没有完成，请检查 Codex 登录和网络。")}
    }
  }
  // Personal activity labels stay out of the model request. Only here,
  // after a response or a local fallback, can the two results be combined.
  private func finish(_ next:ReviewOpportunity,db:ConversationStore,activity:ActivityTrace?,
                      text:String?,received:Bool)throws {
    let facts=try db.facts()
    guard try db.isRecallEnabled(),next.allowed(facts) else{state("");return}
    let message=text.flatMap { (!facts.prompts || next.change != nil) && ($0.contains("？") || $0.contains("?")) ? nil:$0 }
    let added=try db.concludeReview(next.tokens,at:next.now,title:next.title,answer:message,
                                    activity:activity,posted:Date())
    let stamp=next.now.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute(.twoDigits).locale(Locale(identifier:"en_GB")))
    state(stamp+(added ? " 已写进对话。":received ? " 已检查，没有需要补充的内容。":" 未收到回复，请检查 Codex 登录或网络。"),changed:added)
  }
  private func send(_ packet:AnalysisPacket,cli:URL,model:AppModel,device key:String,
                    db:ConversationStore,id:UUID,next:ReviewOpportunity,activity:ActivityTrace?)throws {
    let work=try CodexSummaryJob(executable:cli,packet:packet)
    let output=work.answer
    work.process.terminationHandler={ [weak self,weak model] finished in
      let raw=CodexSummaryJob.finish(output,success:finished.terminationStatus==0)
      Task { @MainActor [weak self] in
        guard let self,self.token==id,self.job===finished else{return}
        self.timer?.cancel();self.timer=nil;self.job=nil;self.request=nil
        guard let model,self.current(model,key),packet.valid(at:Date()) else {self.state("");return}
        do {
          guard try db.isRecallEnabled(),next.allowed(try db.facts()) else{self.state("");return}
          let text=raw.flatMap{next.answer($0,for:packet)}
          try self.finish(next,db:db,activity:activity,text:text,received:raw != nil)
        } catch {self.state("这次结果没有保存。")}
      }
    }
    try work.start();job=work.process
    timer=Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds:180_000_000_000)
      guard let self,!Task.isCancelled,self.token==id else{return}
      self.stopRun()
      guard self.current(model,key) else{return}
      do {try self.finish(next,db:db,activity:activity,text:nil,received:false)}
      catch {self.state("这次检查超时。")}
    }
  }
}
