import Foundation
import Combine

/// Suggestions are local and stable while composing. Never use an old answer
/// as a reading or suggest an event that the user didn't record.
struct QuickQuestions {
  static let overview = "我现在怎么样？"
  static func make(hour:Int, topics:String, hasHRV:Bool, energy:Double?,
                   stress:Double?, movement:Bool, pulseShift:Bool, lowOxygen:Bool,
                   last:String, online:Bool) -> [String] {
    var proposals=[String]()
    if online {
      if lowOxygen {proposals.append("血氧为什么波动？")}
      if movement && pulseShift {proposals.append("走动对心率影响多大？")}
      if let energy,energy<35,let stress,stress<=25 {proposals.append("压力低，电量也低？")}
      else if let energy,energy<35 {proposals.append("电量花在哪了？")}
      if pulseShift && !movement {proposals.append("心率为什么变了？")}
      if let stress,stress>50 {proposals.append("压力和活动有关吗？")}
    }
    if topics.contains("咖啡") {proposals.append("咖啡影响睡眠吗？")}
    if topics.contains("运动") || topics.contains("跑步") {proposals.append("运动后恢复得怎样？")}
    if topics.contains("HRV") || topics.contains("间隔") {proposals.append("HRV 和心跳有啥关系？")}
    if topics.contains("睡") {proposals.append("睡醒后恢复得怎样？")}
    if (5...11).contains(hour) && !topics.contains("睡") {proposals.append("昨晚睡得好吗？")}
    if hasHRV && online {proposals.append("我的 HRV 怎么样？")}
    if energy != nil,online {proposals.append("电量和往常比呢？")}
    if hour>=17 {proposals.append("今天哪会儿压力高？")}
    proposals += ["今天跟昨天比呢？","昨晚睡得好吗？","这周恢复得怎样？"]
    var result=[overview], used:Set<String>=[overview,last]
    for text in proposals where result.count<3 && used.insert(text).inserted {result.append(text)}
    return result
  }
}

@MainActor final class ConversationModel: ObservableObject {
  @Published private(set) var scope:String?
  @Published private(set) var items:[ConversationTurn]=[]
  @Published private(set) var more=false
  @Published private(set) var memory=true
  @Published private(set) var pendingID:Int64?
  @Published private(set) var phase=""
  @Published private(set) var prompts=[QuickQuestions.overview,"昨晚睡得好吗？","今天跟昨天比呢？"]
  @Published var message=""
  @Published var draft=""
  @Published var note=false
  @Published var occurred=Date()
  @Published var editing:Int64?
  @Published var search=""
  @Published var searching=false
  @Published var memories=false
  @Published var position=UUID()
  private var savedDraft=""
  private var store:ConversationStore?
  private let engine=GarmeanAnalysis()
  private var preview=false
  private var previousDevice:String?
  private var count=40
  private var finished: (() ->Void)?
  var busy:Bool { pendingID != nil }
  var ready:Bool { store != nil && scope != nil }
  var canSend:Bool {
    ready && !busy && AnalysisPacket.cleanQuestion(draft) != nil && (!note || occurred<=Date())
  }
  var browsing:Bool { searching || memories }
  static func identity(_ model:AppModel)->String? {
    model.preview ? "demo" : model.bluetooth.reviewArchiveID
  }
  init() {
    engine.onResult={ [weak self] result,ok in self?.complete(result,ok:ok) }
    engine.onStage={ [weak self] stage in self?.phase=stage }
  }
  func activate(_ model:AppModel, mode:InstrumentDemo, online:Bool) {
    let key=Self.identity(model)
    if key != scope || store==nil {
      cancel()
      engine.reset()
      preview=model.preview
      store=nil;items=[];more=false;memory=true;message="";scope=nil
      guard let key else {return}
      if previousDevice != key {
        draft="";savedDraft="";note=false;editing=nil
        search="";searching=false;memories=false;count=40
        prompts=[QuickQuestions.overview,"昨晚睡得好吗？","今天跟昨天比呢？"]
      }
      previousDevice=key
      do {
        let db=try ConversationStore(root:preview ? nil:AppPaths.root,device:key)
        memory=try db.isRecallEnabled()
        if preview && ProcessInfo.processInfo.arguments.contains("--conversation-showcase") {
          let t=Date().addingTimeInterval(-60)
          let id=try db.append("我今天走得多，怎么没觉得累？",kind:.message,created:t)
          try db.finish(id,reply:"步数多，走起来未必费劲。你最近一刻钟只走了几十步，心跳和呼吸已接近平时安静时的水平，电量也没比往常低。如果之前走走停停，中间的休息就能让你缓过来。")
        }
        if preview && ProcessInfo.processInfo.arguments.contains("--report-showcase") {
          let id=try db.append(QuickQuestions.overview,kind:.report)
          try db.finish(id,reply:mode.answer(connected:online))
        }
        if preview && ProcessInfo.processInfo.arguments.contains("--long-showcase") {
          for i in 1...45 {
            let id=try db.append("第"+String(i)+"次对话。昨晚的睡眠怎么样？",kind:.message)
            try db.finish(id,reply:mode.reply(to:"睡眠",connected:true))
          }
          let id=try db.append(QuickQuestions.overview,kind:.report)
          try db.finish(id,reply:mode.answer(connected:online))
        }
        if preview && ProcessInfo.processInfo.arguments.contains("--verbose-showcase") {
          let q=String(repeating:"这是为了检验滚动定位的长问题。",count:42)
          let id=try db.append(q,kind:.message)
          let a="先看回答的开头。"+String(repeating:"这段模拟文字用于验证过长的回答可以从第一行开始阅读。",count:23)
          try db.finish(id,reply:a)
        }
        if preview && ProcessInfo.processInfo.arguments.contains("--note-showcase") {
          let id=try db.append("昨天没喝咖啡",kind:.note)
          try db.pin(id,true)
          note=true;draft="今早慢跑了半小时"
        }
        if preview && ProcessInfo.processInfo.arguments.contains("--retry-showcase") {
          try db.append("我走了几步？",kind:.message,created:Date().addingTimeInterval(-86400))
          message="上次中断了。"
        }
        if preview && ProcessInfo.processInfo.arguments.contains("--search-showcase") {
          try db.append("我昨天喝了咖啡",kind:.note,pinned:true)
          try db.append("今天去散步",kind:.note)
          searching=true;search="咖啡"
        }
        scope=key;store=db
        refresh()
      } catch { message="本机对话记录打不开，已暂停发送。" }
    }
    suggest(model,mode:mode,online:online)
  }
  func suggest(_ model:AppModel,mode:InstrumentDemo,online:Bool) {
    guard !busy,!note,!browsing,draft.isEmpty,scope==Self.identity(model) else {return}
    let t=Date(), since=model.bluetooth.connectedSince ?? t
    func samples(_ key:String)->[MetricSample] {
      guard !preview,online,let kind=MetricKind(rawValue:key) else {return []}
      var data=model.history[kind] ?? []
      if let current=model.metrics[kind] {data.append(current)}
      return data.filter{$0.origin == .watch && $0.timestampIsMeasurement != false && $0.timestamp>=since
        && (0...900).contains(t.timeIntervalSince($0.timestamp)) && $0.value.isFinite}
        .sorted{$0.timestamp<$1.timestamp}
    }
    func changed(_ series:[MetricSample],by limit:Double)->Bool {
      guard let first=series.first,let last=series.last,first.timestamp<last.timestamp else {return false}
      return last.value-first.value>=limit
    }
    let steps=samples("steps"),heart=samples("heartRate"),oxygen=samples("spo2")
    let value=model.liveVariability(at:t)
    let hrv=preview ? !mode.variability.number.contains("--"):value.value != nil || value.extended != nil
    let recent=memory ? items.filter{$0.canRecall && $0.kind != .report}.suffix(3).map(\.user).joined(separator:" ").uppercased() : ""
    let list=QuickQuestions.make(hour:preview ? 9:Calendar.current.component(.hour,from:t),
       topics:recent,hasHRV:hrv,energy:preview ? Double(mode.values[4]):samples("bodyBattery").last?.value,
       stress:preview ? Double(mode.values[5]):samples("stress").last?.value,
       movement:preview ? mode == .moving:changed(steps,by:20),
       pulseShift:preview ? mode == .moving:changed(heart,by:12),
       lowOxygen:oxygen.contains{$0.value>0 && $0.value<90},
       last:memory ? items.last(where:{$0.canRecall})?.user ?? "" : "",online:online)
    if list != prompts {prompts=list}
  }
  func refresh(older:Bool=false,reset:Bool=false) {
    guard let store else {return}
    if reset {count=40}
    do {
      if older {
        let rows=try store.page(limit:41,before:items.first?.id ?? .max,search:search,memories:memories)
        more=rows.count>40;items=Array(rows.suffix(40))+items;count=items.count
      } else {
        let rows=try store.page(limit:count+1,search:search,memories:memories)
        more=rows.count>count;items=Array(rows.suffix(count))
      }
    } catch {message="本机对话记录读取失败。"}
  }
  func browse(searching:Bool=false,memories:Bool=false) {
    self.searching=searching;self.memories=memories;search=""
    refresh(reset:true);position=UUID()
  }
  func beginNote(_ item:ConversationTurn?=nil) {
    guard !busy,!note else{return}
    // A local note never becomes an outgoing question on cancel or save.
    savedDraft=draft
    editing=item?.id
    draft=item?.user ?? ""
    note=true;occurred=item?.occurred ?? Date()
    message=""
  }
  func stopNote() {
    guard note else{return}
    draft=savedDraft;savedDraft=""
    editing=nil;note=false;message=""
  }
  func send(_ model:AppModel,mode:InstrumentDemo,online:Bool,shortcut:String?=nil,retry:ConversationTurn?=nil) {
    guard !busy,let store,let scope,scope==Self.identity(model),
          !note || (shortcut == nil && retry == nil) else{return}
    let raw=retry?.user ?? shortcut ?? draft
    guard let text=AnalysisPacket.cleanQuestion(raw) else {message="请写 1 到 1200 字。";return}
    message=""
    let kind:ConversationTurn.Kind=retry?.kind ?? (note && shortcut==nil ? .note : text==QuickQuestions.overview ? .report : .message)
    do {
      if kind == .note {
        guard occurred<=Date() else {message="请选择已经发生的时间。";return}
        if let editing {try store.revise(editing,text:text,at:occurred)}
        else {try store.append(text,kind:.note,occurred:occurred)}
        stopNote()
        browse()
        suggest(model,mode:mode,online:online)
        return
      }
      if !model.preview && (model.isClearingReadingHistory || model.isMaintainingLocalStorage) {
        message="手环记录整理中，请稍后发送。";return
      }
      let id:Int64
      if let retry {
        guard retry.reply==nil,retry.isQuestion,!retry.excluded else{return}
        id=try store.retry(retry)
      } else {
        let pinned=text.hasPrefix("记住") || text.hasPrefix("请记住") || text.hasPrefix("帮我记住")
        id=try store.append(text,kind:kind,pinned:pinned)
        if shortcut==nil {draft=""}
      }
      browse()
      pendingID=id;phase="正在整理手环记录…"
      finished={ [weak self,weak model] in
        guard let model else{return}
        self?.suggest(model,mode:mode,online:online)
      }
      engine.run(model,mode:mode,online:online,question:kind == .report ? nil:text,
                 review:true,conversational:true,memoryExcluding:memory ? id:nil)
    } catch {message="消息未能保存，未发送。"}
  }
  private func complete(_ result:String,ok:Bool) {
    guard let id=pendingID,let store else{return}
    if ok {
      do {try store.finish(id,reply:result)}
      catch {message="回答未能保存，问题仍在本机。"}
    } else {message=result}
    pendingID=nil;phase=""
    refresh()
    position=UUID()
    let done=finished;finished=nil;done?()
  }
  func cancel() {
    engine.cancel()
    pendingID=nil;finished=nil;phase=""
  }
  private func change(_ block:(ConversationStore)throws->Void) {
    guard let store else{return}
    if busy {cancel()}
    engine.reset()
    do {
      try block(store)
      memory=try store.isRecallEnabled()
      message=""
      refresh()
    } catch {message="本机记录未能更改。"}
  }
  func toggleMemory() { change {try $0.setRecall(!memory)} }
  func pin(_ row:ConversationTurn) { change {try $0.pin(row.id,!row.pinned)} }
  func exclude(_ row:ConversationTurn) { change {try $0.exclude(row.id,!row.excluded)} }
  func feedback(_ row:ConversationTurn,_ mark:Int) {change {try $0.feedback(row.id,row.feedback==mark ? 0:mark)}}
  func remove(_ row:ConversationTurn) {
    if editing==row.id {stopNote()}
    change {try $0.remove(row.id)}
  }
  func clear() {
    stopNote();change {try $0.clear()}
    browse()
  }
}
