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
    if hasHRV && online {proposals.append("我的HRV怎么样？")}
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
  @Published private(set) var facts=ProfileFacts()
  @Published private(set) var inquiry:DailyInquiry?
  @Published private(set) var profileRevision=UUID()
  @Published private(set) var following=[String]()
  private var lastPromptCheck=Date.distantPast
  private func updateFollowing() {
    guard let store,memory else{following=[];return}
    do {
      let names=try store.following(now:profileNow,zone:profileZone)
      if names != following {following=names}
    }catch{following=[]}
  }
  @discardableResult func follow(_ input:String)->Bool {
    guard memory,!busy,let store else{return false}
    do {
      try store.follow(input.trimmingCharacters(in:.whitespacesAndNewlines))
      updateFollowing();profileRevision=UUID();inquiry=nil;lastPromptCheck = .distantPast
      return true
    }catch{return false}
  }
  func stopFollowing(_ name:String) {
    guard let store,memory,!busy else{return}
    do {
      try store.stopFollowing(name)
      updateFollowing();profileRevision=UUID();inquiry=nil;lastPromptCheck = .distantPast
    }catch{message="未能保存选择。"}
  }
  private var profileNow:Date {preview ? InstrumentDemo.time:Date()}
  private var profileZone:TimeZone {preview ? InstrumentDemo.zone:.current}
  @discardableResult func reloadFacts() -> Bool {
    guard let store else{return false}
    do {
      let saved=try store.facts()
      if facts != saved {facts=saved}
      return true
    }catch {message="档案没有读完整，请重新打开面板。";return false}
  }
  @discardableResult func editFacts(_ key:String,resetTopics:Bool=false,_ block:(inout ProfileFacts)throws->Void)->Bool {
    guard key==scope, let store,!busy else{return false}
    do {
      let updated=try store.updateFacts(resetTopics:resetTopics,block)
      let changed=updated.prompts != facts.prompts || resetTopics
      facts=updated;inquiry=nil;lastPromptCheck = .distantPast
      if changed {updateFollowing()}
      profileRevision=UUID()
      return true
    }catch {message="更改未保存，请重试。";return false}
  }
  private func askIfNeeded(_ signals:ProfileSignals) {
    guard memory,!busy,!note,!browsing,draft.isEmpty,localReply.isEmpty,
          message.isEmpty,let store,!preview || items.isEmpty else{return}
    let stamp=profileNow,zone=profileZone
    guard !(0..<600).contains(stamp.timeIntervalSince(lastPromptCheck)) else{return}
    lastPromptCheck=stamp
    reloadFacts()
    guard facts.prompts else{inquiry=nil;return}
    do {
      inquiry=try store.pendingInquiry(at:stamp,zone:zone)
      guard inquiry==nil,try store.pendingActivity(at:stamp)==nil,try store.lastFollowUp(at:stamp,zone:zone)==nil else{return}
      let matches=try store.personalRecords(now:stamp,zone:zone).observations
      guard let next=facts.inquiry(at:stamp,zone:zone,context:signals,recorded:matches,following:following),
            try store.presentInquiry(next,at:stamp,after:items.last?.id) else{return}
      inquiry=next
      reloadFacts();refresh();position=UUID()
    } catch {lastPromptCheck = .distantPast}
  }
  @Published private(set) var items:[ConversationTurn]=[]
  @Published private(set) var more=false
  @Published private(set) var memory=true
  @Published private(set) var pendingID:Int64?
  @Published private(set) var phase=""
  @Published private(set) var prompts=[QuickQuestions.overview,"昨晚睡得好吗？","今天跟昨天比呢？"]
  @Published var message=""
  @Published var localReply=""
  @Published var draft="" {
    didSet { if !draft.isEmpty && clearRequest==nil && !localReply.isEmpty {localReply=""} }
  }
  private var clearRequest:(key:String,id:Int64,count:Int,at:Date)?
  @Published var note=false
  @Published var occurred=Date()
  @Published var editing:Int64?
  @Published var search=""
  @Published var searching=false
  @Published var memories=false
  @Published private(set) var notesOnly:Bool?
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
  var waitingForActivity:Bool {
    guard memory,!browsing,let store,let last=items.last,last.isInquiry else{return false}
    return (try? store.pendingActivity(at:profileNow))?.id==last.id
  }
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
      store=nil;items=[];more=false;memory=true;message="";localReply="";clearRequest=nil;scope=nil
      facts=ProfileFacts();following=[];inquiry=nil;lastPromptCheck = .distantPast;profileRevision=UUID()
      guard let key else {return}
      if previousDevice != key {
        draft="";savedDraft="";note=false;editing=nil
        search="";searching=false;memories=false;notesOnly=nil;count=40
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
        if preview {
          try db.updateFacts{facts in
            if !CommandLine.arguments.contains("--fresh-showcase") {
              facts=ProfileFacts.illustrative(at:InstrumentDemo.time,zone:InstrumentDemo.zone)
            } else {
              facts.markNoHistory(["慢性病史","手术史","传染病史"])
              facts.responses["接种记录"]="记不清"
              facts.habits=["饮酒":"不喝","吸烟":"不吸"]
            }
            if CommandLine.arguments.contains("--medical-showcase") {
              facts.markNoHistory(["慢性病史","传染病史","过敏史"])
              if !CommandLine.arguments.contains("--fresh-showcase") {
                facts.keep(MedicalHistory(category:"手术史",name:"骨科手术",year:2019))
              }
              facts.keep(MedicalHistory(category:"家族病史",name:"糖尿病",who:"外祖母"))
            }
          }
        }
        if preview && CommandLine.arguments.contains("--habit-showcase") {
          try db.append("我昨天打了半小时壁球",kind:.note,created:InstrumentDemo.time)
        }
        scope=key;store=db;reloadFacts()
        refresh()
      } catch { message="本机对话记录打不开，已暂停发送。" }
    }
    reloadFacts()
    refreshObservations()
    suggest(model,mode:mode,online:online)
  }
  func suggest(_ model:AppModel,mode:InstrumentDemo,online:Bool,ask:Bool=false) {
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
    let recent=memory ? items.filter{$0.canRecall && $0.kind != .report && $0.kind != .observation}.suffix(3).map(\.user).joined(separator:" ").uppercased() : ""
    let list=QuickQuestions.make(hour:preview ? 9:Calendar.current.component(.hour,from:t),
       topics:recent,hasHRV:hrv,energy:preview ? Double(mode.values[4]):samples("bodyBattery").last?.value,
       stress:preview ? Double(mode.values[5]):samples("stress").last?.value,
       movement:preview ? mode == .moving:changed(steps,by:20),
       pulseShift:preview ? mode == .moving:changed(heart,by:12),
       lowOxygen:oxygen.contains{$0.value>0 && $0.value<90},
       last:memory ? items.last(where:{$0.canRecall})?.user ?? "" : "",online:online)
    if list != prompts {prompts=list}
    let signals=ProfileSignals(energyLow:(samples("bodyBattery").last?.value ?? 100)<35,
        moved:changed(steps,by:20) && changed(heart,by:12),stressUp:changed(samples("stress"),by:15))
    if ask {askIfNeeded(signals)}
  }
  func refreshObservations() {
    guard let store,!preview,!busy,!note,!browsing,draft.isEmpty,
          let latest=try? store.page(limit:1).last,latest.kind == .observation,
          latest.id != items.last?.id else{return}
    refresh()
  }
  func refresh(older:Bool=false,reset:Bool=false) {
    guard let store else {return}
    if !older {updateFollowing()}
    if reset {count=40}
    do {
      if older {
        let rows=try store.page(limit:41,before:items.first?.id ?? .max,search:search,memories:memories,notesOnly:notesOnly)
        more=rows.count>40;items=Array(rows.suffix(40))+items;count=items.count
      } else {
        let rows=try store.page(limit:count+1,search:search,memories:memories,notesOnly:notesOnly)
        more=rows.count>count;items=Array(rows.suffix(count))
      }
    } catch {message="本机对话记录读取失败。"}
  }
  func activities(scope key:String,now:Date) throws->[ActivityExample] {
    guard key==scope,let store else{throw ConversationStore.Failure.invalidDevice}
    return memory ? try store.activities(at:now):[]
  }
  func personalRecords(scope key:String,now:Date,zone:TimeZone) throws -> (observations:[PersonalEvent],notes:[ConversationTurn]) {
    guard key==scope, let store else {throw ConversationStore.Failure.invalidDevice}
    var items=try store.personalRecords(now:now,zone:zone)
    if memory {items.observations+=facts.observations(now:now,zone:zone,following:Set(following))}
    return items
  }
  func browse(searching:Bool=false,memories:Bool=false,notesOnly:Bool?=nil) {
    self.searching=searching;self.memories=memories;self.notesOnly=notesOnly;search=""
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
        inquiry=nil;lastPromptCheck = .distantPast
        guard occurred<=Date() else {message="请选择已经发生的时间。";return}
        if let editing {try store.revise(editing,text:text,at:occurred)}
        else {try store.append(text,kind:.note,occurred:occurred)}
        stopNote()
        profileRevision=UUID()
        browse()
        suggest(model,mode:mode,online:online)
        return
      }
      if !model.preview && (model.isClearingReadingHistory || model.isMaintainingLocalStorage) {
        message="手环记录整理中，请稍后发送。";return
      }
      localReply=""
      if retry==nil && shortcut==nil {
        if try local(text,store:store,key:scope) {return}
      } else {clearRequest=nil}
      let id:Int64
      if let retry {
        guard retry.reply==nil,retry.isQuestion,!retry.excluded else{return}
        id=try store.retry(retry)
      } else {
        let pinned=text.hasPrefix("记住") || text.hasPrefix("请记住") || text.hasPrefix("帮我记住")
        id=try store.append(text,kind:kind,pinned:pinned)
        if shortcut==nil {draft=""}
      }
      inquiry=nil;lastPromptCheck=profileNow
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
  // A local instruction is consumed before preparing a Codex request. Replies
  // and history are never fed into this command path.
  private func local(_ text:String,store:ConversationStore,key:String) throws -> Bool {
    let s=ChatLanguage.command(text)
    let stamp=profileNow,zone=profileZone
    let pending=clearRequest
    clearRequest=nil
    func done(_ value:String) {
      draft="";localReply=value;inquiry=nil;lastPromptCheck=stamp
      position=UUID()
    }
    if ["确认清空对话","确认清空所有对话","确认清空"].contains(s) {
      guard let pending,pending.key==key,(0...90).contains(Date().timeIntervalSince(pending.at)),
            try store.page(limit:1).last?.id==pending.id,try store.count()==pending.count else {
        done("当前没有待确认的清空操作。");return true
      }
      try store.clear(through:pending.id,count:pending.count)
      engine.reset();profileRevision=UUID();browse()
      done("已清空这只手环的对话和笔记。");return true
    }
    if pending != nil && ["取消","算了","不要清空","先不清空"].contains(s) {
      done("已取消，原记录保留。");return true
    }
    if ["清空对话","清空所有对话","清空聊天记录","删除所有对话","清空本机对话","清空全部对话"].contains(s) {
      guard let row=try store.page(limit:1).last else {done("本机没有对话。");return true}
      clearRequest=(key,row.id,try store.count(),Date())
      done("要删除这只手环的全部对话和笔记，请在 90 秒内回复「确认清空对话」。");return true
    }
    if ["暂停记忆","关闭记忆","暂停对话记忆","关闭对话记忆","先别记了","不要再记了",
        "恢复记忆","开启记忆","打开记忆","恢复对话记忆","打开对话记忆","开启对话记忆"].contains(s) {
      let enabled=["恢复","开启","打开"].contains(where:s.hasPrefix)
      if enabled != memory {toggleMemory()}
      done(memory ? "记忆已开启。":"已暂停记忆和主动分析，以前的记录还在本机。")
      return true
    }
    if let term=ChatLanguage.searchTerm(text) {
      if term.isEmpty {done("想查哪件事？可以说「找一下上次聊咖啡的记录」。");return true}
      searching=true;memories=false;notesOnly=nil;search=term;refresh(reset:true)
      done("");return true
    }
    if ["看看标记","查看标记","查看收藏","我的笔记","查看笔记","看看笔记","查看重要记录","看看重要记录"].contains(s) {
      browse(memories:true,notesOnly:s.contains("笔记"));done("");return true
    }
    if ["返回","回到对话","退出搜索","退出查找","返回对话","返回主页"].contains(s) {
      browse();done("");return true
    }
    if ["标记上一条","把上一条标为重要","标记为重要","收藏上一条","收藏上条","记住上一条","取消标记",
        "忽略上一条","忘掉上一条","忘记上一条","刚才那句别记","别记刚才那句","不要记刚才那句","上条别记","忘掉刚才那句","恢复上一条",
        "刚才的回答有帮助","这个回答有用","这个回答没用","上条回答没帮助","刚才的回答没用"].contains(s) {
      guard let t=items.last else {done("当前没有可以操作的对话。");return true}
      if s.contains("回答") {
        guard t.reply != nil else {done("上一条没有回答。");return true}
        let mark=s.contains("没") ? -1:1
        try store.feedback(t.id,mark)
        done(mark>0 ? "下次会参考这种写法。":"下次会换个角度。")
      } else if s.contains("标") || s.hasPrefix("收藏") || s=="记住上一条" {
        try store.pin(t.id,s != "取消标记")
        done(s=="取消标记" ? "已取消标记。":"已把这条标成重要。")
      } else {
        try store.exclude(t.id,s != "恢复上一条")
        done(s=="恢复上一条" ? "已恢复这条记忆。":"这条会留在对话里，以后不再用来分析。")
      }
      profileRevision=UUID();refresh();return true
    }
    if ["今天看屏幕多久了","我连续看了多久屏幕","今天用了多久电脑","屏幕时间","今天屏幕时间","我今天看了多久屏幕","我今天用了多久电脑","屏幕使用","连续工作","我连续工作多久了","我连续工作了多久","今天屏幕使用多久"].contains(s.trimmingCharacters(in:CharacterSet(charactersIn:"?？"))) {
      reloadFacts()
      guard facts.mac,let d=facts.days[ProfileFacts.key(stamp,zone:zone)],d.sampled>0 else {
        done(facts.mac ? "今天还没收到使用记录。":"还没开启这台 Mac 的屏幕时间。");return true
      }
      done("今天屏幕使用约 "+ProfileDay.duration(d.active)+"，连续工作 "+ProfileDay.duration(d.currentUse(at:stamp))+"。")
      return true
    }
    if memory,!browsing,let response=try store.answerActivity(text,after:items.last?.id,at:stamp) {
      profileRevision=UUID();browse();done(response);return true
    }
    inquiry=memory && !browsing ? try store.pendingInquiry(at:stamp,zone:zone):nil
    if memory,!browsing,inquiry==nil,s.count<=10,
       let question=try store.lastFollowUp(at:stamp,zone:zone),
       let statement=ChatLanguage.confirmed(s,after:question) {
      try store.append(statement,kind:.note,created:stamp)
      profileRevision=UUID();browse();done("");return true
    }
    if let q=inquiry, memory,q.id.hasPrefix(ProfileFacts.key(stamp,zone:zone)+"/") {
      if ["跳过","先跳过","下次再问","这次不记","先不说"].contains(s) {
        try store.dismissInquiry();done("");return true
      }
      if let choice=ChatLanguage.inquiry(s,for:q) {
        let names=HealthProfile.labels(for:choice.tag)
        let token=choice.yes ? names.0:names.1
        let day=q.date==ProfileFacts.key(stamp,zone:zone) ? "今天":"昨天"
        let words=day+token
        if let mark=PersonalEvent.mentions(words,at:stamp,entered:stamp,explicit:true,zone:zone).first,
           mark.key==choice.tag,mark.yes==choice.yes,ProfileFacts.key(mark.day,zone:zone)==q.date {
          try store.append(words,kind:.note,created:stamp);profileRevision=UUID();browse()
        } else {
          facts=try store.updateFacts { value in
            value.answer(q,choice:choice,following:Set(following))
            try store.dismissInquiry()
          }
          profileRevision=UUID()
        }
        done("已记下"+day+"的情况。");return true
      }
    }
    if ["说错了","记错了","更正","不是今天","不是昨天","不是昨晚"].contains(where:s.contains),
       !s.contains("？"),!s.contains("?"),!s.contains("如果") {
      if let prior=items.last,prior.id == (try store.page(limit:1).last?.id),
         let replacement=ChatLanguage.correction(s,previous:prior,at:stamp,zone:zone) {
        try store.correct(prior,to:replacement,at:stamp)
        profileRevision=UUID();browse()
        done("改好了，按「"+replacement+"」整理。");return true
      }
      if ["刚才说错了","我说错了","说错了","更正","我记错了","记错了","不是今天","不是昨天"].contains(where:s.hasPrefix) {
        done("把要改的事和日期一起告诉我，我再更正。");return true
      }
    }
    let prefixes=["只在本机记下","只在本地记录","只记在本机","记一笔","记一下","记录一下","记下","记住"]
    let prefix=prefixes.first(where:s.hasPrefix)
    let sentence=String(s.dropFirst(prefix?.count ?? 0)).trimmingCharacters(in:CharacterSet(charactersIn:" ，：:,"))
    let simple=memory && !browsing && !s.contains(where:{"，。！？!?,;；、\n".contains($0)}) &&
        PersonalEvent.mentions(s,at:stamp,entered:stamp,explicit:false,zone:zone).count==1
    if (prefix != nil && !s.contains("？") && !s.contains("?")) || simple {
      guard !sentence.isEmpty else {done("直接说想记下的内容就行。");return true}
      try store.append(sentence,kind:.note,created:stamp,pinned:prefix=="记住")
      profileRevision=UUID();browse()
      done(memory ? "":"已存在本机。记忆目前暂停。");return true
    }
    return false
  }

  private func complete(_ result:String,ok:Bool) {
    guard let id=pendingID,let store else{return}
    if ok {
      do {try store.finish(id,reply:result)}
      catch {message="回答未能保存，问题仍在本机。"}
    } else {message=result}
    pendingID=nil;phase="";profileRevision=UUID()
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
      inquiry=nil;lastPromptCheck = .distantPast;profileRevision=UUID()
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

// Parse only direct requests. Quoted phrases, predictions and questions must
// never change storage. The model and its replies cannot invoke these actions.
enum ChatLanguage {
  static func command(_ value:String)->String {
    var s=value.trimmingCharacters(in:.whitespacesAndNewlines)
      .trimmingCharacters(in:CharacterSet(charactersIn:"。！!，,"))
    for lead in ["麻烦你帮我","请你帮我","请帮我","麻烦帮我","帮我","请你","请","麻烦你"] where s.hasPrefix(lead) {
      s=String(s.dropFirst(lead.count));break
    }
    return s.trimmingCharacters(in:.whitespaces)
  }

  static func searchTerm(_ raw:String)->String? {
    var s=command(raw)
    let verbs=["查找聊天记录","搜索聊天记录","搜索对话","查找对话","翻一下","翻翻","找一下","找找","查找","搜索","搜一下","搜搜","搜","找"]
    guard let verb=verbs.first(where:s.hasPrefix) else{return nil}
    s=String(s.dropFirst(verb.count)).trimmingCharacters(in:.whitespaces)
    if verb=="找" && !["上次","我说","以前","之前"].contains(where:s.hasPrefix){return nil}
    for words in [["我上次","上次","以前","之前"],["我说过的","我提到的","我说","我提到","聊过的","聊","关于"]] {
      if let token=words.first(where:s.hasPrefix){s.removeFirst(token.count)}
    }
    for tail in ["的那段对话","的那段话","的那段","的对话","的记录","的聊天","那一段","那段","的事"] where s.hasSuffix(tail) {
      s.removeLast(tail.count);break
    }
    return String(s.trimmingCharacters(in:CharacterSet(charactersIn:" ，,：:「」“”\"")).prefix(96))
  }

  static func inquiry(_ text:String,for q:DailyInquiry)->DailyInquiry.Choice? {
    var s=command(text).filter{!$0.isWhitespace}
    for lead in ["昨天晚上","昨天","昨晚","今天","今早","刚才","刚刚","我","是在"] where s.hasPrefix(lead) {
      if lead.hasPrefix("昨") != q.text.contains("昨") && ["昨","今","刚"].contains(String(lead.prefix(1))){return nil}
      if lead=="是在" {s.removeFirst()} else{s.removeFirst(lead.count)}
    }
    if let exact=q.choices.first(where:{$0.title==s || ($0.tag==s && $0.yes)}) {return exact}
    let aliases=["加班":["在加班","加班了","工作","忙工作","忙着工作","在赶工","还在工作"],
      "临时有事":["临时有点事","临时有事情"],"放松娱乐":["刷视频","在看视频","在追剧","玩游戏","看电影","在玩游戏","看视频"],
      "睡醒有精神":["挺有精神","精神很好","很有精神","状态不错","精神不错"],
      "晚睡":["比平时晚","睡晚了","晚睡了","睡得晚"],"喝咖啡":["喝了杯咖啡","喝了咖啡"],
      "饮酒":["喝了酒"],"运动":["运动了"],"午睡":["睡了午觉","午睡了"]]
    if let yes=q.choices.first(where:{$0.yes && aliases[$0.tag]?.contains(s)==true}){return yes}
    guard Set(q.choices.map(\.tag)).count==1,let tag=q.choices.first?.tag else{return nil}
    if tag=="睡醒有精神",["没精神","很累","有点累","还是累","醒来还累"].contains(s) {return q.choices.first{!$0.yes}}
    if tag=="晚睡",["和平时一样","没晚睡","没有晚睡"].contains(s) {return q.choices.first{!$0.yes}}
    if q.text.hasSuffix("吗？") {
      if ["有","有的","是的","有过"].contains(s){return q.choices.first{$0.yes}}
      if ["没有","没有过","没","没有啊"].contains(s){return q.choices.first{!$0.yes}}
      if tag=="喝咖啡" || tag=="饮酒" {
        if ["喝了","喝过","喝过了"].contains(s){return q.choices.first{$0.yes}}
        if ["没喝","没有喝","没喝过"].contains(s){return q.choices.first{!$0.yes}}
      }
    }
    return nil
  }

  // Resolve a short answer only against a single, dated question. A reply
  // by itself can never create a fact. A partial-day "no" is not a daily no.
  static func confirmed(_ words:String,after answer:String)->String? {
    let text=answer.trimmingCharacters(in:.whitespacesAndNewlines)
    guard text.hasSuffix("？") || text.hasSuffix("?"),text.filter({"？?".contains($0)}).count==1,
          var s=text.dropLast().split(whereSeparator:{"。！!\n".contains($0)}).last.map(String.init)
    else{return nil}
    s=s.filter{!$0.isWhitespace}
    if s.first=="你" {s.removeFirst()}
    guard let when=["刚刚","刚才","今天","昨天","昨晚"].first(where:s.hasPrefix) else{return nil}
    s.removeFirst(when.count)
    if s.first=="你" {s.removeFirst()}
    if s.hasPrefix("有") {s.removeFirst()}
    let terms:[String:(String,[String],[String])]=[
      "喝咖啡了吗":("喝咖啡",["喝了","喝过","喝了一杯","刚喝了","刚喝了一杯"],["没喝","没喝过"]),
      "喝过咖啡吗":("喝咖啡",["喝了","喝过","喝了一杯","刚喝了","刚喝了一杯"],["没喝","没喝过"]),
      "喝咖啡吗":("喝咖啡",["喝了","喝过","刚喝了"],["没喝","没喝过"]),
      "在加班吗":("加班",["在加班","加班了","我在加班"],["没加班"]),
      "加班了吗":("加班",["加班了","我加班了"],["没加班"]),
      "跑步了吗":("跑步",["跑了","刚跑了","跑了步"],["没跑","没跑步"]),
      "运动了吗":("运动",["运动了","刚运动完"],["没运动"]),
      "午睡了吗":("午睡",["睡了","睡了会儿"],["没睡","没午睡"])
    ]
    guard let entry=terms[s] else{return nil}
    if entry.1.contains(words) {
      if words.hasPrefix("刚") && when.hasPrefix("昨") {return nil}
      return (words.hasPrefix("刚") ? "刚才":when)+entry.0
    }
    if when=="昨天" && entry.2.contains(words) {return when+HealthProfile.labels(for:entry.0).1}
    return nil
  }

  static func correction(_ raw:String,previous:ConversationTurn,at now:Date,zone:TimeZone)->String? {
    let old=PersonalEvent.mentions(previous.user,at:previous.occurred,entered:previous.created,explicit:previous.kind == .note,zone:zone)
    guard old.count==1,let item=old.first,previous.kind == .note || previous.kind == .message,
          !previous.excluded,(0...1800).contains(now.timeIntervalSince(previous.created)) else{return nil}
    var s=command(raw).filter{!$0.isWhitespace && !"，,。".contains($0)}
    guard let lead=["我刚才说错了","刚才说错了","说错了","我记错了","记错了","我说错了","更正一下","更正","不是今天","不是昨天","不是昨晚"].first(where:s.hasPrefix) else{return nil}
    s.removeFirst(lead.count)
    if s.first=="是" {s.removeFirst()}
    if s.first=="我" {s.removeFirst()}
    let terms=PersonalEvent.mentions(s,at:now,entered:now,explicit:false,zone:zone)
    if terms.count==1,terms[0].key==item.key {return s}
    guard let date=["今天","昨天","昨晚","前天","前晚"].first(where:s.hasPrefix) else{return nil}
    let tail=String(s.dropFirst(date.count))
    let verbs=["跑步":["跑的","才跑的","跑步的"],"喝咖啡":["喝的","才喝的","喝咖啡的"],
               "饮酒":["喝的","喝酒的"],"加班":["加班的"],"运动":["运动的"],"午睡":["睡的"]]
    guard tail.isEmpty || (verbs[item.key]?.contains(tail)==true && item.yes) else{return nil}
    let label=HealthProfile.labels(for:item.key)
    let fixed=date+(item.yes ? label.0:label.1)
    guard let checked=PersonalEvent.mentions(fixed,at:now,entered:now,explicit:false,zone:zone).first,
          checked.key==item.key,checked.yes==item.yes else{return nil}
    return fixed
  }
}

