import SwiftUI

/// An independent page. Rebuild on entry from local measurements and explicit
/// user statements. Opening the page never starts Codex or creates a log entry.
@MainActor struct HealthProfileView: View {
  @ObservedObject var model:AppModel
  @ObservedObject var chat:ConversationModel
  let device:String?
  let syncing:Bool
  let day:ReviewWindow
  var pin:(Bool)->Void
  var close:()->Void
  @State private var page:ProfilePage = .summary
  @ObservedObject private var sources=ProfileSources.shared
  private var facts:ProfileFacts {chat.facts}
  private var time:Date {model.preview ? InstrumentDemo.time:Date()}
  private var zone:TimeZone {model.preview ? InstrumentDemo.zone:day.zone}
  private var today:String {ProfileFacts.key(time,zone:zone)}

  private struct Request:Equatable {
    let key:String?
    let memory:Bool,active:Bool,blocked:Bool,syncing:Bool,ready:Bool
    let day:ReviewWindow
    let revision:UUID
    let pending:Int64?
    let factsRevision:UUID
    let showingSummary:Bool
    func matches(_ other:Request)->Bool {
      key==other.key && memory==other.memory && ready==other.ready && day==other.day &&
        active==other.active && blocked==other.blocked && pending==other.pending && revision==other.revision
    }
  }
  private struct Loaded {
    let request:Request
    let data:HealthProfile
    let activities:[ActivityGroup]
  }
  @State private var snapshot:Loaded?
  @State private var problem=false
  @State private var retry=UUID()
  private var request:Request {
    let key=model.preview ? "demo":device
    return Request(key:key,memory:chat.memory,active:model.preview || model.menuPresented,
        blocked:model.isClearingReadingHistory || model.isMaintainingLocalStorage,
        syncing:syncing,ready:chat.scope==key && chat.ready,day:day,revision:retry,pending:chat.pendingID,factsRevision:chat.profileRevision,showingSummary:page == .summary)
  }
  private var editable:Bool {request.ready && !chat.busy && !chat.note && !request.blocked}
  private func read(_ query:Request) async {
    guard query==request,!Task.isCancelled else {return}
    problem=false
    guard let key=query.key,!query.blocked,query.active else {snapshot=nil;return}
    let stamp=time,zone=self.zone,root=AppPaths.root
    if query.ready {chat.reloadFacts()}
    do {
      let inputs: (observations:[PersonalEvent],notes:[ConversationTurn])
      if query.ready && query.memory {inputs=try chat.personalRecords(scope:key,now:stamp,zone:zone)}
      else {inputs=([],[])}
      let savedSleep=facts.sleep ?? [:],rejected=facts.dismissedSleep ?? []
      let demo=model.preview
      let fresh=demo && CommandLine.arguments.contains("--fresh-showcase")
      let job=Task.detached(priority:.userInitiated) { () throws -> HealthProfile in
        if demo {
          if fresh {
            var one=ReviewArchive(now:InstrumentDemo.time,zone:InstrumentDemo.zone)
            for i in 0...149 {
              let at=one.today.window.start.addingTimeInterval(Double(i+225)*60)
              one.add("heartRate",at:at,value:Double(58+i%5),recovered:false)
              one.add("stress",at:at,value:Double(12+i%7),recovered:false)
              one.add("respiration",at:at,value:Double(14+i%3),recovered:false)
              if i%10==0 {one.add("bodyBattery",at:at,value:Double(38+i/5),recovered:false)}
            }
            one.confirmedSleep=savedSleep
            return HealthProfile(one,events:inputs.observations,memory:query.memory)
          }
          if query.memory {return HealthProfile.demonstration(extra:inputs.observations)}
          return HealthProfile(InstrumentDemo.fullHistory(),events:[],memory:false)
        }
        var book=try ReviewArchive.load(root:root,device:key,now:stamp,zone:zone)
        book.confirmedSleep=savedSleep;book.dismissedSleep=rejected
        try Task.checkCancellation()
        return HealthProfile(book,events:inputs.observations,memory:query.memory)
      }
      let result=try await withTaskCancellationHandler(operation:{try await job.value},onCancel:{job.cancel()})
      guard request==query,!Task.isCancelled else {return}
      let examples = query.ready && query.memory ? try chat.activities(scope:key,now:stamp):[]
      snapshot=Loaded(request:query,data:result,activities:ActivityGroup.group(examples))
    } catch {
      if request==query && !Task.isCancelled {snapshot=nil;problem=true}
    }
  }

  private let amber=Color(red:1,green:0.76,blue:0.34)
  private var rule:some View {Rectangle().fill(ChatInk.rule).frame(height:1)}
  private func action(_ text:String,enabled:Bool=true,_ tap:@escaping ()->Void)->some View {
    Button(action:tap) {
      Text(text).font(PanelType.body).foregroundStyle(enabled ? ChatInk.accent:ChatInk.quiet)
        .frame(minHeight:32).contentShape(Rectangle())
    }.buttonStyle(.plain).disabled(!enabled)
  }
  private func subtle(_ text:String)->some View {
    Text(text).font(PanelType.small).foregroundStyle(ChatInk.quiet)
      .lineSpacing(4).fixedSize(horizontal:false,vertical:true)
  }
  private func heading(_ title:String,_ hint:String)->some View {
    HStack(spacing:8) {
      Text(title).foregroundStyle(ChatInk.accent)
      Spacer(minLength:2)
      subtle(hint)
    }.padding(.top,2)
  }
  @ViewBuilder private func readings(_ h:HealthProfile)->some View {
    VStack(alignment:.leading,spacing:9) {
      let rows=h.rows.filter{$0.delta != nil}
      let partial=h.rows.filter{$0.delta==nil && ($0.recentMedian != nil || $0.usualMedian != nil)}
      if rows.isEmpty {
        heading("最近的记录",h.initialDays.isEmpty ? "":"近 7 天，含今天")
        if !partial.isEmpty {shortRows(partial)}
        if let change=h.earlyChange {Text(change).lineSpacing(5).fixedSize(horizontal:false,vertical:true)}
        if !h.initialDays.isEmpty {
          HStack(spacing:0) {
            subtle("日期").frame(width:71,alignment:.leading)
            subtle("睡眠时长").frame(width:90,alignment:.leading)
            ForEach(["心率","压力","呼吸频率"],id:\.self) {name in
              subtle(name).frame(maxWidth:.infinity,alignment:.trailing)
            }
          }
          ForEach(h.initialDays,id:\.date) {r in
            HStack(spacing:0) {
              Text(r.date).frame(width:71,alignment:.leading)
              Text("\(r.minutes) 分钟").foregroundStyle(ChatInk.quiet).frame(width:90,alignment:.leading)
              Text(r.heart).frame(maxWidth:.infinity,alignment:.trailing)
              Text(r.stress).frame(maxWidth:.infinity,alignment:.trailing)
              Text(r.breaths).frame(maxWidth:.infinity,alignment:.trailing)
            }.lineLimit(1).help("三项同时有记录的时间合计至少 30 分钟才列出。不同日期的记录时段可能不同。")
          }
          subtle("只统计三项都有记录的分钟。每项取中位数。")
        } else if !h.currentSignals.isEmpty && h.earlyChange==nil && partial.isEmpty {
          Text("已记录"+h.currentSignals.joined(separator:"、")+"。").lineSpacing(5)
        } else if h.count==0 {
          subtle("手环传来数据后，档案会自动积累。")
        }
        subtle("同一项在近 7 天有 4 天记录、此前 28 天有 14 天记录后，就能看出跟平时差多少。")
      } else {
        heading("最近的变化",h.dates)
        if let finding=h.recentFinding {Text(finding).lineSpacing(5).fixedSize(horizontal:false,vertical:true)}
        HStack(spacing:0) {
          subtle("指标").frame(width:98,alignment:.leading)
          subtle("35 天走势").frame(width:88,alignment:.leading)
          subtle("平时").frame(maxWidth:.infinity,alignment:.trailing)
          subtle("近 7 天").frame(maxWidth:.infinity,alignment:.trailing)
          subtle("变化").frame(maxWidth:.infinity,alignment:.trailing)
        }
        ForEach(rows,id:\.label) {item in
          HStack(spacing:0) {
            Text(item.label).frame(width:98,alignment:.leading)
            ProfileTrace(values:item.slots).frame(width:82,height:19).padding(.trailing,6)
            Text(item.history).foregroundStyle(ChatInk.quiet).frame(maxWidth:.infinity,alignment:.trailing)
            Text(item.now).frame(maxWidth:.infinity,alignment:.trailing)
            Text(item.difference).foregroundStyle(item.delta == nil ? ChatInk.quiet:ChatInk.accent)
              .frame(maxWidth:.infinity,alignment:.trailing)
          }.lineLimit(1).frame(height:23).help("近 7 天有 \(item.recent.count) 天记录，之前 28 天有 \(item.usual.count) 天。")
        }
        if !partial.isEmpty {shortRows(partial)}
        subtle("平时取之前 28 天的中位数。图中每点一天，空白表示缺记录。")
      }
    }
  }
  private func shortRows(_ rows:[HealthProfile.Row])->some View {
    ForEach(rows,id:\.label){r in
      HStack {
        Text(r.label)
        Spacer()
        subtle(r.recentMedian != nil ? "近 7 天":"此前 28 天")
        Text(r.recentMedian != nil ? r.now:r.history)
      }
    }
  }
  private func behavior(_ item:PersonalAnalysis.Behavior)->some View {
    let names=HealthProfile.labels(for:item.topic)
    let sameDays=item.results.allSatisfy{$0.yesCount==item.results.first?.yesCount && $0.noCount==item.results.first?.noCount}
    return VStack(alignment:.leading,spacing:8) {
      if let first=item.results.first {
        HStack(spacing:4) {
          Text(item.sameMorning ? "醒来时的感觉":names.0+"后的第二天").foregroundStyle(ChatInk.paper)
          Spacer(minLength:1)
          subtle((ProfileFacts.topics.contains(item.topic) ? names.0:"有")+(sameDays ? " \(first.yesCount) 天":"")).frame(width:106,alignment:.trailing)
          subtle((ProfileFacts.topics.contains(item.topic) ? names.1:"没有")+(sameDays ? " \(first.noCount) 天":"")).frame(width:106,alignment:.trailing)
        }
        ForEach(item.results,id:\.name) {v in
          HStack(spacing:4) {
            Text(HealthProfile.observation(v)).foregroundStyle(v.changed ? ChatInk.accent:ChatInk.quiet)
            Spacer(minLength:1)
            Text(HealthProfile.Row.value(v.withEvent,v.unit)+(sameDays ? "":" · \(v.yesCount)天"))
              .font(sameDays ? PanelType.body:PanelType.small).frame(width:106,alignment:.trailing)
            Text(HealthProfile.Row.value(v.without,v.unit)+(sameDays ? "":" · \(v.noCount)天"))
              .font(sameDays ? PanelType.body:PanelType.small).frame(width:106,alignment:.trailing)
          }.help("在日期相隔一周内的 \(v.pairs) 对记录中复查。两组数值均取中位数。")
        }
      }
    }.padding(.vertical,5)
  }
  @ViewBuilder private func habits(_ h:HealthProfile)->some View {
    let compared=h.evidence.filter{!$0.results.isEmpty}
    let comparedKeys=Set(compared.map(\.topic))
    let mentions=Set(h.reports.values.flatMap{$0.keys}).subtracting(comparedKeys)
    let topics=mentions.compactMap { topic -> (String,[String])? in
      let dates=h.reports.keys.filter { date in
        h.reports[date]?[topic]==true || (topic=="睡醒有精神" && h.reports[date]?[topic]==false)
      }.sorted(by:>)
      return dates.isEmpty ? nil:(topic,dates)
    }.sorted {a,b in a.1[0]==b.1[0] ? a.0<b.0:a.1[0]>b.1[0]}
    if !compared.isEmpty || !topics.isEmpty {
      rule
      VStack(alignment:.leading,spacing:10) {
        heading("从对话中整理","近 56 天")
        ForEach(compared,id:\.topic) {item in behavior(item)}
        ForEach(topics.indices,id:\.self) {i in
          let entry=topics[i]
          let recent=entry.1[0]
          let names=HealthProfile.labels(for:entry.0)
          let word=h.reports[recent]?[entry.0]==true ? names.0:names.1
          HStack {
            Text(word)
            Spacer()
            if entry.1.count>1 && entry.0 != "睡醒有精神" {subtle("有 "+String(entry.1.count)+" 天提到过")}
            subtle((entry.1.count==1 ? "":"最近一次  ")+ProfileFacts.label(recent))
          }
        }
      }
    }
  }
  private func months(_ h:HealthProfile)->some View {
    VStack(alignment:.leading,spacing:10) {
      heading("每月记录","每项至少 4 天，取中位数")
      ForEach(h.months.filter{$0.counts.contains(where:{$0>=4})},id:\.label) {m in
        let info=zip(["睡眠总分","夜间HRV","静息心率"],[m.sleep,m.hrv,m.pulse]).compactMap{label,value in
          value=="—" ? nil:label+" "+value
        }
        HStack(alignment:.firstTextBaseline) {
          Text(m.label)
          Spacer()
          subtle(info.joined(separator:"   "))
        }.help("有记录的日期共 \(m.days) 天。")
      }
    }
  }
  private func personalRows(_ h:HealthProfile)->[(String,String)] {
    let v=facts.combined(h.band?.value,asOf:time,zone:zone)
    var items=[(String,String)]()
    if let age=v.age {items.append(("年龄","\(age) 岁"))}
    if let n=v.height {items.append(("身高","\(n) cm"))}
    if let w=v.weight {items.append(("体重",ProfileFacts.kg(w)))}
    if let sex=v.sex {items.append(("性别",sex))}
    let blood=[v.blood,v.rh.map{"Rh "+$0}].compactMap{$0}.joined(separator:" ")
    if !blood.isEmpty {items.append(("血型",blood))}
    return items
  }
  @ViewBuilder private func personal(_ h:HealthProfile)->some View {
    let items=personalRows(h)
    if !items.isEmpty {
      HStack(spacing:7) {
        ForEach(items.indices,id:\.self) {i in
          VStack(alignment:.leading,spacing:6) {
            subtle(items[i].0)
            Text(items[i].1).fixedSize(horizontal:true,vertical:false)
          }.frame(maxWidth:.infinity,alignment:.leading)
        }
      }
      let series=facts.massSeries(asOf:time,zone:zone)
      if let last=series.keys.max(),let b=series[last] {
        let first=series.keys.min()!
        let delta=b-(series[first] ?? b)
        let tail=first==last ? "":("，比 "+ProfileFacts.label(first)+(delta==0 ? " 没有变化":(delta>0 ? " 增加 ":" 减少 ")+ProfileFacts.kg(abs(delta))))
        subtle("体重记录于 "+last+tail)
      }
      if let band=h.band, !band.value.empty {
        let displayed=facts.combined(band.value,asOf:time,zone:zone)
        if displayed != facts.combined(nil,asOf:time,zone:zone) {
          subtle("手环资料来自 "+ProfileFacts.key(band.stamp,zone:zone)+" 的运动记录。")
        }
      }
    }
  }
  private struct ActivityGroup:Identifiable {
    let label:String
    let count:Int
    let last:ActivityTrace
    var id:String {label}
    static func group(_ events:[ActivityExample])->[Self] {
      Dictionary(grouping:events,by:{$0.name}).compactMap{label,items -> Self? in
        guard let last=items.first?.trace else{return nil}
        return Self(label:label,count:items.count,last:last)
      }.sorted{$0.last.at==$1.last.at ? $0.label<$1.label:$0.last.at>$1.last.at}
    }
  }
  @ViewBuilder private func confirmed(_ groups:[ActivityGroup])->some View {
    if !groups.isEmpty {
      rule
      LazyVStack(alignment:.leading,spacing:12) {
        heading("日常活动","你在对话中确认过的")
        ForEach(groups) { entry in
          let event=entry.last
          let date=event.localDay
          let day=date==today ? "今天":(date.prefix(4)==today.prefix(4) ? ProfileFacts.label(date):date)
          VStack(alignment:.leading,spacing:4) {
            HStack(alignment:.firstTextBaseline,spacing:8) {
              Text(verbatim:entry.label).fixedSize(horizontal:false,vertical:true)
              if entry.count>1 {subtle(String(entry.count)+"次")}
              Spacer(minLength:0)
              subtle((entry.count>1 ? "最近  ":"")+day+"  "+event.time)
            }
            let detail=event.detail
            subtle(event.change+(detail.isEmpty ? "":"，"+detail))
          }.accessibilityElement(children:.combine)
        }
      }
    }
  }
  @ViewBuilder private var usual:some View {
    let lines=facts.visibleHabits
    if !lines.isEmpty {
      rule
      VStack(alignment:.leading,spacing:9) {
        heading("生活习惯","平时")
        LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],alignment:.leading,spacing:7) {
          ForEach(lines,id:\.self){t in Text(t).frame(maxWidth:.infinity,alignment:.leading)}
        }
      }
    }
  }
  @ViewBuilder private var knownHistory:some View {
    let rows=facts.visibleHistory
    if !rows.isEmpty {
      rule
      VStack(alignment:.leading,spacing:10) {
        heading("健康史","只存本机")
        ForEach(rows.indices,id:\.self){idx in
          let key=rows[idx].0
          HStack(alignment:.top,spacing:7) {
            subtle(key).frame(width:78,alignment:.leading)
            Text(rows[idx].1.map(\.label).joined(separator:"、")).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
          }
        }
      }
    }
  }
  @ViewBuilder private var computerUse:some View {
    let dates=Array(facts.days.keys.filter{$0<=today && (facts.days[$0]?.active ?? 0)>0}.sorted(by:>).prefix(7))
    if facts.mac && !dates.isEmpty {
      rule
      VStack(alignment:.leading,spacing:9) {
        heading("屏幕使用","这台 Mac · 估算")
        HStack {
          subtle("日期").frame(width:64,alignment:.leading)
          Spacer()
          subtle("累计时长").frame(width:118,alignment:.trailing)
          subtle("最后操作").frame(width:92,alignment:.trailing)
        }
        ForEach(dates,id:\.self) {date in
          if let d=facts.days[date] {
            HStack {
              Text(date==today ? "今天":ProfileFacts.label(date)).frame(width:64,alignment:.leading)
              Spacer()
              Text(ProfileDay.duration(d.active)).frame(width:118,alignment:.trailing)
              Text(d.last.map(ProfileDay.clock) ?? "—").frame(width:92,alignment:.trailing)
            }
          }
        }
      }
    }
  }
  private func dayDetails(_ key:String)->[String] {
    var info=[String]()
    if let day=facts.days[key] {
      if facts.calendar,let n=day.planned,n>0 {info.append("日历安排 "+ProfileDay.duration(n))}
      if let city=facts.city,let w=facts.visibleWeather(key,now:time,zone:zone) {
        let stamp=ReviewWindow(containing:w.stamp,timeZone:zone).display(w.stamp,format:"HH:mm")
        info.append(stamp+" "+String(city.name.split(separator:"·").first ?? "")+"室外 "+w.text)
      }
    }
    return info
  }
  @ViewBuilder private var recentContext:some View {
    let dates=Array(facts.days.keys.sorted(by:>).lazy.filter{$0<=today && !dayDetails($0).isEmpty}.prefix(3))
    if !dates.isEmpty {
      rule
      VStack(alignment:.leading,spacing:10) {
        heading("最近的情况","按日期")
        ForEach(dates,id:\.self){date in
          HStack(alignment:.top,spacing:10) {
            subtle(ProfileFacts.label(date)).frame(width:55,alignment:.leading)
            Text(dayDetails(date).joined(separator:"\n")).lineSpacing(5).fixedSize(horizontal:false,vertical:true)
          }
        }
      }
    }
  }
  private func contents(_ content:Loaded)->some View {
    let h=content.data
    return ScrollView(.vertical) {
      VStack(alignment:.leading,spacing:PanelSpace.group) {
        if h.count>0 {
          HStack {
            Text("已记录").foregroundStyle(ChatInk.quiet)
            Text("\(h.count)").font(.custom("GarmanMatrix10-Regular",fixedSize:30)).foregroundStyle(ChatInk.accent)
            Text("天").foregroundStyle(ChatInk.quiet)
            Spacer(minLength:4)
            subtle(h.span)
          }
        }
        if let sleep=h.sleep,content.request.factsRevision==request.factsRevision {
            VStack(alignment:.leading,spacing:7){
              heading(sleep.title,sleep.interval.period(zone))
              if let values=sleep.levels {
                let gain=values.end-values.start
                let change=(gain>0 ? "增加 ":gain<0 ? "减少 ":"没有变化")
                let amount=gain==0 ? "":DayReview.number(abs(gain))+"%"
                Text("这段时间，身体电量"+change+amount+"。")
              }
              if !sleep.confirmed {
                HStack {
                  Text("这段时间你在睡觉吗？")
                  Spacer()
                  action("在睡觉",enabled:editable) {
                    guard let scope=chat.scope else{return}
                    _=chat.editFacts(scope){$0.confirmSleep(sleep.interval,on:today,zone:zone,now:time)}
                  }
                  action("醒着",enabled:editable) {
                    guard let scope=chat.scope else{return}
                    _=chat.editFacts(scope){$0.dismissSleep(today)}
                  }
                }
              }
            }
        }
        personal(h)
        if request.memory && request.factsRevision==content.request.factsRevision {
          confirmed(content.activities)
        }
        usual
        if let timing=h.timing {Text(timing).help("近 28 天至少 7 晚有连续睡眠阶段，分别取首末记录时间的中位数。")}
        if let movement=h.activity {Text(movement).lineSpacing(4).fixedSize(horizontal:false,vertical:true)}
        if h.warning {subtle("有部分本机记录未能读到。")}
        if h.memory && content.request.factsRevision==request.factsRevision {habits(h)}
        if !h.rows.isEmpty || !h.initialDays.isEmpty || h.earlyChange != nil || !h.currentSignals.isEmpty {rule;readings(h)}
        computerUse
        recentContext
        knownHistory
        if h.months.contains(where:{$0.counts.contains(where:{$0>=4})}) {rule;months(h)}
        rule
        subtle(facts.share && chat.memory ? "发送问题时会附带你选用的生活背景。健康史只存本机。":"档案保存在本机，打开这里不会发送健康信息。")
      }.padding(.top,PanelSpace.group).padding(.horizontal,PanelSpace.edge)
        .frame(maxWidth:.infinity,alignment:.leading)
    }.padding(.bottom,PanelSpace.edge)
  }
  var body:some View {
    let key=request
    return VStack(spacing:0) {
      ZStack {
        HStack {
          if page == .summary {action("← 主页",close)} else {action("← 健康档案"){page = .summary}}
          Spacer()
          if page == .summary {action("编辑档案",enabled:request.ready && !chat.busy && !request.blocked){page = .basics}}
          else {action("完成"){page = .summary}}
        }
        Text(page == .summary ? "健康档案":"编辑档案").foregroundStyle(amber)
      }.frame(height:42).padding(.horizontal,PanelSpace.edge)
      rule.padding(.horizontal,PanelSpace.edge)
      if key.key == nil || key.blocked {
        subtle(key.blocked ? "本机记录正在更新。" : "连接手环后，这里会显示你的健康档案。")
          .frame(maxWidth:.infinity,maxHeight:.infinity)
      } else if page != .summary,let scope=key.key,key.ready {
        ProfileControls(chat:chat,band:model.bluetooth,scope:scope,demo:model.preview,fromBand:snapshot?.data.band,page:$page,
                        pin:pin)
      } else if let snapshot, snapshot.request.matches(key) {
        contents(snapshot).onAppear {
          if model.preview {model.previewProfileRendered=true}
        }
      } else if problem {
        VStack {Text("暂时没有读到本机记录。");action("重试"){retry=UUID()}}
          .frame(maxWidth:.infinity,maxHeight:.infinity)
      } else {
        subtle("正在整理本机记录…").frame(maxWidth:.infinity,maxHeight:.infinity)
      }
    }.font(PanelType.body).foregroundStyle(ChatInk.paper)
      .background(Color(red:5/255,green:12/255,blue:14/255))
      .onAppear{
        if model.preview {
          let args=CommandLine.arguments
          if args.contains("--basics-showcase"){page = .basics}
          if args.contains("--habits-showcase"){page = .habits}
          if args.contains("--health-showcase"){page = .health}
          if args.contains("--sources-showcase"){page = .sources}
        }
      }
      .onChange(of:sources.revision){_,_ in if key.ready && key.active && !model.preview {chat.reloadFacts()}}
      .task(id:key){
        if snapshot?.request==key {return}
        if key.showingSummary || snapshot==nil || snapshot?.request.matches(key) != true {await read(key)}
      }
  }
}

private struct ProfileTrace: View {
  let values:[Double?]
  var body:some View {
    Canvas {context,size in
      let data=values.compactMap{$0}
      guard let minimum=data.min(),let maximum=data.max() else {return}
      for (i,value) in values.enumerated() {
        guard let value else {continue}
        let fraction=minimum==maximum ? 0.5:(value-minimum)/(maximum-minimum)
        let x=CGFloat(i)*((size.width-2)/CGFloat(max(1,values.count-1)))
        let y=(size.height-2)*CGFloat(1-fraction)
        context.fill(Path(ellipseIn:CGRect(x:x,y:y,width:2,height:2)),with:.color(i>=28 ? ChatInk.accent:ChatInk.quiet))
      }
    }.accessibilityHidden(true)
  }
}
