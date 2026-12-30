import SwiftUI
import UniformTypeIdentifiers

enum ProfilePage:String,CaseIterable,Identifiable {
  case summary="健康档案", basics="基本资料", habits="生活习惯", health="健康史", sources="设置"
  var id:String {rawValue}
}

struct ProfileChoice:ButtonStyle {
  let selected:Bool
  @State private var hover=false
  func makeBody(configuration:Configuration)->some View {
    configuration.label.lineLimit(1).minimumScaleFactor(0.87)
      .foregroundStyle(selected ? ChatInk.accent:ChatInk.paper)
      .padding(.horizontal,7).frame(minHeight:30)
      .background(ChatInk.accent.opacity(configuration.isPressed ? 0.26:selected ? 0.13:hover ? 0.07:0.02))
      .overlay(RoundedRectangle(cornerRadius:3).stroke(selected ? ChatInk.accent:ChatInk.rule))
      .contentShape(Rectangle()).onHover{hover=$0}
  }
}

@MainActor struct ProfileControls:View {
  @ObservedObject var chat:ConversationModel
  @ObservedObject var band:WatchBluetooth
  @State private var pendingProfile:ProfileSettings?
  @State private var pendingLink:Date?
  @State private var profileMessage=""
  @ObservedObject var sources=ProfileSources.shared
  let scope:String
  let demo:Bool
  let fromBand:DatedBasics?
  @Binding var page:ProfilePage
  var pin:(Bool)->Void
  private var f:ProfileFacts {chat.facts}
  private var now:Date {demo ? InstrumentDemo.time:Date()}
  private var zone:TimeZone {demo ? InstrumentDemo.zone:.current}
  private var current:ProfileBasics {f.combined(fromBand?.value,asOf:now,zone:zone)}
  private var today:String {ProfileFacts.key(now,zone:zone)}
  @State private var day:Date?
  @State private var numeric=""
  @State private var editing=""
  @State private var medical:MedicalHistory?
  @State private var checked=Set<String>()
  @State private var removal:UUID?
  @State private var status=""
  @State private var cities=[ProfilePlace]()
  @State private var cityText=""
  @State private var pending=[String:Double]()
  @State private var working=false
  @State private var confirmScale=false
  @State private var confirmErase=false
  @State private var sleepStart:Date?
  @State private var sleepFinish:Date?
  @State private var showMass=false
  private var line:some View {Rectangle().fill(ChatInk.rule).frame(height:1)}
  private func hint(_ label:String)->some View {
    Text(label).font(PanelType.small).foregroundStyle(ChatInk.quiet)
      .lineSpacing(4).fixedSize(horizontal:false,vertical:true)
  }
  private func title(_ label:String)->some View {
    Text(label).foregroundStyle(ChatInk.accent).padding(.top,2)
  }
  private func choice(_ label:String,_ selected:Bool=false,_ onClick:@escaping ()->Void)->some View {
    Button(label,action:onClick).buttonStyle(ProfileChoice(selected:selected))
  }
  private func plain(_ label:String,_ onClick:@escaping ()->Void)->some View {
    Button(label,action:onClick).buttonStyle(.plain).foregroundStyle(ChatInk.accent)
      .frame(minHeight:29).contentShape(Rectangle())
  }
  @discardableResult private func edit(resetTopics:Bool=false,_ change:(inout ProfileFacts)->Void)->Bool {
    guard scope==chat.scope,!chat.busy else{status="手环已切换或正在回答，稍后再试。";return false}
    if chat.editFacts(scope,resetTopics:resetTopics,change) {status="";return true}
    status="没有保存，请重试。";return false
  }
  private func saveSource(_ change:(inout ProfileFacts)->Void) {
    guard edit(change) else{return}
    if !demo {sources.refresh(force:true);chat.reloadFacts()}
  }
  var body:some View {
    VStack(alignment:.leading,spacing:11) {
      HStack(spacing:6) {
        ForEach(ProfilePage.allCases.filter{$0 != .summary}) {item in
          Button {page=item;medical=nil;checked=[];status="";editing="";showMass=false;confirmErase=false;confirmScale=false;removal=nil;sleepStart=nil;sleepFinish=nil} label:{
            Text(item.rawValue).frame(maxWidth:.infinity)
          }.buttonStyle(ProfileChoice(selected:page==item))
        }
      }.disabled(working)
      if !status.isEmpty {Text(status).font(PanelType.small).foregroundStyle(Color.orange).fixedSize(horizontal:false,vertical:true)}
      line
      ScrollView(.vertical) {
        VStack(alignment:.leading,spacing:13) {
          switch page {
          case .basics: basics
          case .habits: habits
          case .health: health
          case .sources: inputs
          case .summary: EmptyView()
          }
          Color.clear.frame(height:8)
        }.frame(maxWidth:.infinity,alignment:.leading)
      }.id(medical?.id.uuidString ?? page.rawValue)
    }
    .font(PanelType.body).foregroundStyle(ChatInk.paper)
    .padding(.top,PanelSpace.group).padding(.horizontal,PanelSpace.edge).padding(.bottom,PanelSpace.edge)
    .onAppear {
      chat.reloadFacts()
      if demo,CommandLine.arguments.contains("--profile-sync-showcase"){pendingProfile=profileValues}
    }
    .onChange(of:page){_,_ in pendingProfile=nil;pendingLink=nil;profileMessage=""}
    .onChange(of:editing){_,_ in pendingProfile=nil;pendingLink=nil;profileMessage=""}
    .onChange(of:profileValues){_,_ in pendingProfile=nil;pendingLink=nil;profileMessage=""}
    .onChange(of:band.connectedSince){_,_ in pendingProfile=nil;pendingLink=nil;profileMessage=""}
  }

  // Only explicitly saved local fields. Never push an inferred value, an
  // example profile or a field read from a different band.
  private var profileValues:ProfileSettings? {
    let saved=f.combined(nil,asOf:now,zone:zone)
    guard let age=saved.age,let cm=saved.height,let kg=saved.weight else{return nil}
    return ProfileSettings(years:age,cm:cm,kg:kg)
  }
  private func profileSummary(_ v: ProfileSettings)->String {
    let mass=DayReview.number(Double(v.deciKg)/10,decimals:v.deciKg%10==0 ? 0:1)
    return String(v.age)+"岁 · "+String(v.centimetres)+"cm · "+mass+"kg"
  }
  private func sendProfile(_ values: ProfileSettings) {
    defer {pendingProfile=nil;pendingLink=nil}
    guard !demo else{profileMessage="演示模式不会写入手环。";return}
    guard chat.scope==scope,chat.reloadFacts(),profileValues==values,
          let link=pendingLink,band.connectedSince==link else{
      profileMessage="资料或连接已变化，请重新确认。";return
    }
    let owner=scope
    band.syncProfile(values,device:scope,link:link) { result in
      if owner==chat.scope {profileMessage=result.message}
    }
  }

  // A value isn't written until the user presses Save. The menu is usable
  // entirely with the mouse, including 0.1 kg steps. No default measurements.
  @ViewBuilder private var basics:some View {
    HStack {
      title("身体资料")
      Spacer()
      if let values=profileValues,editing.isEmpty,(demo || band.supportsProfile) {
        if band.profileBusy {
          hint("正在同步")
        } else if pendingProfile==nil {
          choice("同步到手环",true) {
            guard demo || (scope==band.bandArchiveID && band.canInstallConnectIQ && band.connectedSince != nil)
              else {profileMessage=BandProfileResult.unavailable.message;return}
            pendingProfile=values;pendingLink=band.connectedSince;profileMessage=""
          }
        }
      }
    }
    if let values=pendingProfile,editing.isEmpty {
      HStack(spacing:10) {
        Text(profileSummary(values)).fixedSize(horizontal:false,vertical:true)
        Spacer()
        choice("取消"){pendingProfile=nil;pendingLink=nil}
        choice("确认同步",true){sendProfile(values)}
      }
    } else if !profileMessage.isEmpty {
      hint(profileMessage)
    }
    numberRow("年龄",current.age.map{String($0)},unit:"岁",range:1...120)
    numberRow("身高",current.height.map{String($0)},unit:"cm",range:40...250)
    numberRow("体重",current.weight.map{DayReview.number($0,decimals:1)},unit:"kg",range:2...450)
    if !f.massSeries(asOf:now,zone:zone).isEmpty {
      plain(showMass ? "返回身体资料":"体重记录 →"){showMass.toggle()}
      if showMass {masses}
    }
    line
    basicSelection("性别",["男","女"],current.sex) {v in
      _=edit{data in
        data.basics.sex=v
        if v==nil {data.suppressBand.insert("性别")}else{data.suppressBand.remove("性别")}
      }
    }
    basicSelection("血型",["A","B","AB","O"],current.blood){v in _=edit{$0.basics.blood=v}}
    basicSelection("Rh",["阳性","阴性"],current.rh){v in _=edit{$0.basics.rh=v}}
    if let b=fromBand,!b.value.empty {
      hint("手环资料来自 "+ProfileFacts.key(b.stamp,zone:zone)+" 的运动记录。自己填的优先。")
      if !f.suppressBand.isEmpty {plain("恢复显示手环资料"){_=edit{$0.suppressBand=[]}}}
    }
    line
    hint("所有项目都可以跳过。手填体重按日期保存。没填的项目不占位置。")
    plain("从文件导入体重 →"){page = .sources}
  }
  private func basicSelection(_ key:String,_ values:[String],_ value:String?,_ choose:@escaping(String?)->Void)->some View {
    HStack(spacing:8) {
      Text(key).frame(width:74,alignment:.leading)
      ForEach(values,id:\.self){c in
        choice(c,value==c){choose(value==c ? nil:c)}
      }
      Spacer()
      if value != nil {plain("清除"){choose(nil)}.accessibilityLabel("清除"+key)}
    }
  }
  @ViewBuilder private func numberRow(_ key:String,_ value:String?,unit:String,range:ClosedRange<Int>)->some View {
    VStack(alignment:.leading,spacing:7) {
      HStack(spacing:8) {
        Text(key).frame(width:74,alignment:.leading)
        if editing==key {
          TextField(unit,text:$numeric).textFieldStyle(.plain).font(PanelType.body)
            .frame(width:70,height:29).padding(.horizontal,6).overlay(Rectangle().stroke(ChatInk.accent))
            .accessibilityLabel(key+"数值")
          Text(unit).foregroundStyle(ChatInk.quiet)
          choice("−"){increment(key,-1,range)}.accessibilityLabel("减少"+key)
          choice("＋"){increment(key,1,range)}.accessibilityLabel("增加"+key)
          Spacer()
          plain("取消"){editing="";status=""}
          choice("保存",true){saveNumber(key,range)}
        } else {
          if let value {Text(value+" "+unit)}
          Spacer()
          if value != nil {plain("清除"){clearNumber(key)}.accessibilityLabel("清除"+key)}
          choice(value==nil ? "选择":"修改"){editing=key;numeric=value ?? "";status=""}.accessibilityLabel("选择"+key)
        }
      }
      if editing==key {
        HStack(spacing:12) {
          Menu("直接选数值") {
            ForEach(Array(stride(from:range.lowerBound/10*10,through:range.upperBound,by:10)),id:\.self) {start in
              let a=max(start,range.lowerBound)
              let b=min(start+9,range.upperBound)
              Menu(a==b ? "\(a)":"\(a)–\(b)") {
                ForEach(Array(a...b),id:\.self){v in Button(String(v)+" "+unit){numeric=String(v)}}
              }
            }
          }.menuStyle(.borderlessButton).fixedSize()
          if key=="体重" && !numeric.isEmpty {
            choice("− 1 kg"){increment(key,-10,range)}
            choice("＋ 1 kg"){increment(key,10,range)}
          }
          Spacer()
          hint(key=="体重" ? "每次 0.1 kg":"也可以直接输入")
        }
      }
    }
  }
  private func increment(_ key:String,_ direction:Int,_ range:ClosedRange<Int>) {
    guard let start=Double(numeric),start.isFinite else{status="先选一个数值。";return}
    let value=max(Double(range.lowerBound),min(Double(range.upperBound),start+Double(direction)/(key=="体重" ? 10:1)))
    numeric=DayReview.number(value,decimals:key=="体重" ? 1:0);status=""
  }
  private func saveNumber(_ key:String,_ range:ClosedRange<Int>) {
    guard let value=Double(numeric),value.isFinite,value>=Double(range.lowerBound),value<=Double(range.upperBound),
       key=="体重" || value.rounded()==value else {status="请选择 \(range.lowerBound)–\(range.upperBound) 之间的"+(key=="体重" ? "体重。":"整数。");return}
    if edit({v in
      v.suppressBand.remove(key)
      if key=="年龄"{v.basics.age=Int(value)}
      else if key=="身高"{v.basics.height=Int(value)}
      else{v.setMass((value*10).rounded()/10,at:now,zone:zone)}
    }) {editing=""}
  }
  private func clearNumber(_ key:String) {
    if key=="体重",!f.massSeries(asOf:now,zone:zone).isEmpty {showMass=true;status="在体重记录中选择要移除的日期。";return}
    _=edit{v in
      v.suppressBand.insert(key)
      if key=="年龄"{v.basics.age=nil}
      else if key=="身高"{v.basics.height=nil}
      else{v.basics.weight=nil}
    }
  }
  private var masses:some View {
    let series=f.massSeries(asOf:now,zone:zone)
    return LazyVStack(alignment:.leading,spacing:7) {
      ForEach(series.keys.sorted(by:>),id:\.self){key in
        HStack{
          Text(key)
          Spacer()
          Text(ProfileFacts.kg(series[key]!))
          hint(f.manualMass[key] != nil ? "手填":"文件")
          plain("移除"){
            _=edit{v in
              if v.manualMass[key] != nil {v.manualMass[key]=nil}
              else {v.importedMass[key]=nil}
            }
          }
        }
      }
    }
  }
  @ViewBuilder private var tracked:some View {
    if chat.memory && !chat.following.isEmpty {
      title("从对话中发现的习惯")
      ForEach(chat.following,id:\.self){name in
        HStack{
          Text(name)
          Spacer()
          plain("停止跟踪"){chat.stopFollowing(name)}.accessibilityLabel("停止跟踪"+name)
        }
      }
      hint("停止跟踪后保留原对话。")
      line
    }
  }
  private var habits:some View {
    VStack(alignment:.leading,spacing:11) {
      tracked
      title("平时的习惯")
      hint("选填，点已选的选项可以取消。当天做过的事会从对话里整理。")
      ForEach(ProfileFacts.frequencies.map{$0.0},id:\.self){key in
        let items=ProfileFacts.frequencies.first{$0.0==key}!.1
        VStack(alignment:.leading,spacing:6) {
          Text(key)
          LazyVGrid(columns:[GridItem(.adaptive(minimum:100),spacing:7)],alignment:.leading,spacing:6) {
            ForEach(items,id:\.self){item in
              Button {_=edit{$0.habits[key]=f.habits[key]==item ? nil:item}} label:{Text(item).frame(maxWidth:.infinity)}
                .buttonStyle(ProfileChoice(selected:f.habits[key]==item))
            }
          }
        }
      }
    }
  }

  @ViewBuilder private func sleepEditor(_ key:String,_ date:Date)->some View {
    let current=f.sleep?[key]
    let dismissed=f.dismissedSleep?.contains(key)==true
    if let start=sleepStart,let finish=sleepFinish {
      HStack {
        DatePicker("入睡",selection:Binding(get:{start},set:{sleepStart=$0}),in:...now,displayedComponents:[.date,.hourAndMinute])
          .environment(\.timeZone,zone)
        Spacer()
        plain("取消"){sleepStart=nil;sleepFinish=nil;status=""}
      }
      HStack {
        DatePicker("醒来",selection:Binding(get:{finish},set:{sleepFinish=$0}),in:...now,displayedComponents:[.date,.hourAndMinute])
          .environment(\.timeZone,zone)
        Spacer()
        choice("保存",true){
          let span=SleepWindow(start:start,end:finish,partial:false)
          guard span.valid,finish<=now,ProfileFacts.key(finish,zone:zone)==key else{
            status="请把醒来时间选在当天，入睡时间选在此前 24 小时内。";return
          }
          if edit({$0.confirmSleep(span,on:key,zone:zone,now:now)}){sleepStart=nil;sleepFinish=nil}
        }
      }
      hint("按醒来那天保存。收到手环的完整阶段后，优先显示手环记录。")
    } else {
      HStack(spacing:8) {
        if let current {
          Text("睡眠 "+current.period(zone))
            .font(PanelType.small)
        }
        Spacer()
        if current != nil || dismissed {
          plain(dismissed ? "恢复推测":"移除"){
            _=edit{v in
              v.confirmSleep(nil,on:key,zone:zone,now:now)
              if dismissed {v.dismissedSleep?.remove(key)}else{v.dismissSleep(key)}
            }
          }
        }
        choice(current==nil ? "补记睡眠":"修改时间"){
          let day=ReviewWindow(containing:date,timeZone:zone)
          let finish=min(now,day.start.addingTimeInterval(8*3600))
          sleepFinish=current?.end ?? finish
          sleepStart=current?.start ?? finish.addingTimeInterval(-8*3600)
        }
      }
    }
  }

  @ViewBuilder private var sleepCorrection:some View {
    let date=day ?? now
    let key=ProfileFacts.key(date,zone:zone)
    HStack {
      title("校正睡眠")
      Spacer()
      plain("昨天"){day=Calendar.current.date(byAdding:.day,value:-1,to:now)}
      plain("今天"){day=nil}
      DatePicker("",selection:Binding(get:{day ?? now},set:{day=$0}),in:...now,displayedComponents:.date)
        .labelsHidden().environment(\.timeZone,zone).accessibilityLabel("醒来日期").fixedSize()
    }
    Group { sleepEditor(key,date) }
      .onChange(of:key){_,_ in sleepStart=nil;sleepFinish=nil;status=""}
  }

  private func medicalBinding(_ key:WritableKeyPath<MedicalHistory,String>,_ limit:Int)->Binding<String> {
    Binding(get:{medical?[keyPath:key] ?? ""},set:{medical?[keyPath:key]=String($0.prefix(limit))})
  }
  @ViewBuilder private var health:some View {
    if let entry=medical {
      editRecord(entry)
    } else {
      HStack {
        title("健康史")
        Spacer()
        if !checked.isEmpty {
          plain("取消"){checked=[]}
          choice("所选 \(checked.count) 项均无",true) {
            if edit({$0.markNoHistory(checked)}){checked=[]}
          }
        }
      }
      hint("只有添加过的内容才显示在档案里。选「无」或「记不清」的项目只在编辑时可见。")
      ForEach(MedicalHistory.categories.map{$0.0},id:\.self){key in medicalRow(key)}
      line
      hint("你决定记录哪些。这里的健康史保留在这台 Mac 上，不会自动加入对话。")
    }
  }
  private func medicalRow(_ key:String)->some View {
    let existing=f.history.filter{$0.category==key && $0.hasValue}
    let answer=f.responses[key]
    return VStack(alignment:.leading,spacing:3) {
      HStack(spacing:7) {
        if existing.isEmpty && answer==nil {
          Button {if checked.contains(key){checked.remove(key)}else{checked.insert(key)}} label:{
            Text(checked.contains(key) ? "✓":" ").frame(width:17,height:17)
              .overlay(Rectangle().stroke(checked.contains(key) ? ChatInk.accent:ChatInk.quiet))
          }.buttonStyle(.plain).accessibilityLabel("勾选"+key).accessibilityValue(checked.contains(key) ? "已选":"未选")
        }else {Color.clear.frame(width:17,height:17)}
        Text(key)
        Spacer()
        if existing.isEmpty {
          ForEach(["无","记不清"],id:\.self) {option in
            choice(option,answer==option){
              if edit({$0.responses[key]=answer==option ? nil:option}) {checked.remove(key)}
            }.accessibilityLabel(key+option)
          }
        }
        choice("＋ 添加"){medical=MedicalHistory(category:key,name:"");removal=nil;status=""}
          .accessibilityLabel("添加"+key)
      }
      ForEach(existing){item in
        HStack {
          Text(item.label).lineSpacing(4).fixedSize(horizontal:false,vertical:true)
          Spacer(minLength:5)
          if removal==item.id {
            plain("取消"){removal=nil}
            plain("确认移除"){_=edit{$0.history.removeAll{$0.id==item.id}};removal=nil}
          }else{
            plain("修改"){medical=item;status=""}
            plain("移除"){removal=item.id}
          }
        }.padding(.leading,24)
      }
    }
  }
  private func yearSelector(_ entry:MedicalHistory)->some View {
    let year=Calendar(identifier:.gregorian).component(.year,from:now)
    let years=Array(stride(from:year/10*10,through:max(1900,year-120)/10*10,by:-10))
    let value=entry.year.map{String($0)+" 年"} ?? "可不填"
    return HStack {
      Text("年份")
      Spacer()
      Menu(value){
        Button("不填"){medical?.year=nil}
        ForEach(years,id:\.self){start in
          yearGroup(start,min(start+9,year))
        }
      }.menuStyle(.borderlessButton).fixedSize()
    }
  }
  private func yearGroup(_ first:Int,_ last:Int)->some View {
    let names=Array((first...last).reversed())
    return Menu(String(first)+"–"+String(last)){
      ForEach(names,id:\.self){number in
        Button(String(number)){medical?.year=number}
      }
    }
  }
  private func editRecord(_ entry:MedicalHistory)->some View {
    let key=entry.category
    return VStack(alignment:.leading,spacing:14) {
      HStack {
        title(key)
        Spacer()
        plain("取消"){medical=nil;status=""}
        choice("保存",true){
          var data=entry
          data.name=data.name.trimmingCharacters(in:.whitespacesAndNewlines)
          data.detail=data.detail.trimmingCharacters(in:.whitespacesAndNewlines)
          guard key != "家族病史" || data.who != nil else{status="请选择是哪位家人。";return}
          guard data.hasValue else {status="选择或填写具体名称。没有这一项可以点取消。";return}
          if edit({$0.keep(data)}){checked.remove(key);medical=nil}
        }
      }
      if key=="家族病史" {
        Text("家庭成员")
        LazyVGrid(columns:[GridItem(.adaptive(minimum:94),spacing:7)],spacing:8) {
          ForEach(MedicalHistory.family,id:\.self){person in
            Button{medical?.who=person}label:{Text(person).frame(maxWidth:.infinity)}
              .buttonStyle(ProfileChoice(selected:entry.who==person))
          }
        }
      }
      Text("名称")
      LazyVGrid(columns:[GridItem(.adaptive(minimum:110),spacing:7)],spacing:8) {
        ForEach(MedicalHistory.choices(key),id:\.self){name in
          Button{medical?.name=name}label:{Text(name).frame(maxWidth:.infinity)}
            .buttonStyle(ProfileChoice(selected:entry.name==name))
        }
      }
      TextField("也可以填其他名称",text:medicalBinding(\.name,52)).textFieldStyle(.plain)
        .padding(9).overlay(Rectangle().stroke(ChatInk.rule)).accessibilityLabel("项目名称")
      yearSelector(entry)
      let placeholder:String=key=="过敏史" ? "反应，可不填":key=="用药情况" ? "药名、用量和频率，可不填":"备注，可不填"
      TextField(placeholder,
                text:medicalBinding(\.detail,120)).textFieldStyle(.plain).padding(9)
        .overlay(Rectangle().stroke(ChatInk.rule)).accessibilityLabel("健康史备注")
      hint("只记你明确知道的内容，不从日常读数推测病史。")
    }
  }

  private func switchRow(_ label:String,_ on:Bool,_ explanation:String,change:@escaping ()->Void)->some View {
    VStack(alignment:.leading,spacing:4) {
      HStack {
        Text(label)
        Spacer()
        choice(on ? "已开":"开启",on,change).accessibilityLabel(label+(on ? "，已开启":"，未开启"))
      }
      hint(explanation)
    }
  }
  @ViewBuilder private var inputs:some View {
    if demo {hint("演示数据只保留到退出。不会读取 Mac、日历、位置或文件。")}
    else if !sources.notice.isEmpty {hint(sources.notice)}
    switchRow("持续变化时分析",f.autoResponses==true,"心率或压力连续升高约 3 分钟才分析。回落一段时间后再升高才算下一次，每天不限次数。"){
      saveSource{$0.autoResponses = !($0.autoResponses==true)}
    }
    switchRow("早晚分析",f.dailyReview==true,"每天 9 点、21 点各检查一次。手环晚连上时，在当次 3 小时内补查。只把有用的发现写进对话。"){
      saveSource{$0.dailyReview = !($0.dailyReview==true)}
    }
    hint("开启后，本机 Codex 会使用你的额度，将手环摘要、已确认的行为标签和已开启的屏幕使用时长、移动状态交给 OpenAI 处理。原始聊天、健康史、日历和坐标不自动发送。暂停记忆会同时暂停主动分析。")
    if f.automaticEnabled && !demo {
      if !chat.memory {hint("记忆已暂停，主动分析也已暂停。")}
      else if !sources.automaticStatus.isEmpty {hint(sources.automaticStatus)}
    }
    line
    switchRow("对话记忆",chat.memory,"开启后从你明确说过的事整理习惯。关闭会同时暂停主动分析，原对话仍保留。"){
      if !chat.busy {chat.toggleMemory()}
    }
    switchRow("主动问我",f.prompts,"心率或压力持续升高时，在对话里问你刚才在做什么。只记你确认的活动，以后遇到相似变化会参考。可以说「跳过」。"){
      _=edit{$0.prompts.toggle()}
    }
    line
    switchRow("屏幕使用时间",f.mac,"估算这台 Mac 的使用时间。锁屏、熄屏或连续 5 分钟没有操作就断开。对话和主动分析可参考时长。只统计时间，不用摄像头，不读取输入内容。"){
      saveSource{v in
        v.mac.toggle();v.macInChat=v.mac
        if !v.mac {for k in Array(v.days.keys){v.days[k]?.eraseMac()}}
      }
    }
    switchRow("位置变化",f.usesPlaces==true,"手环连接时识别移动。可在家和公司各标一次。分析时只发移动状态，两个大致地点和往返时间仅存本机，关闭后删除。"){
      let enabled=f.usesPlaces != true
      saveSource{$0.usesPlaces=enabled;if !enabled {$0.places=nil}}
      if !demo && enabled {sources.allowPlaces(for:scope)}
    }
    if f.usesPlaces==true && !demo {
      HStack(spacing:12) {
        if f.places?.home != nil {
          plain("移除家"){saveSource{_=$0.places?.label(.home,at:nil)}}
        } else {
          plain("这里是家"){sources.markPlace(.home,for:scope);chat.reloadFacts()}.disabled(!sources.canMark)
        }
        if f.places?.work != nil {
          plain("移除公司"){saveSource{_=$0.places?.label(.work,at:nil)}}
        } else {
          plain("这里是公司"){sources.markPlace(.work,for:scope);chat.reloadFacts()}.disabled(!sources.canMark)
        }
        Spacer()
        plain(sources.placeNotice.contains("允许定位") ? "允许定位":"重新定位"){sources.allowPlaces(for:scope)}
      }
      if !sources.placeNotice.isEmpty {hint(sources.placeNotice)}
    }
    switchRow("日历安排",f.calendar,"只统计已过去的非全天忙碌时段，重叠只算一次。系统会询问访问权限。日历没有安排时不作推断。"){
      if f.calendar {saveSource{v in v.calendar=false;for k in Array(v.days.keys){v.days[k]?.planned=nil}}}
      else if demo {_=edit{$0.calendar=true}}
      else {askCalendar()}
    }
    hint("关闭 Mac、日历或天气时，会一并移除该来源在档案里的自动记录。")
    line
    HStack {
      title("室外天气")
      Spacer()
      if f.city != nil || f.followWeather==true {plain("关闭天气"){changeCity(nil)}}
    }
    switchRow("跟随位置",f.followWeather==true,"用Mac定位识别城市。天气服务只收到大致位置，和出行记录分开设置。"){
      if f.followWeather==true {changeCity(nil)}
      else {
        saveSource{v in
          v.followWeather=true
          if !demo {v.city=nil;v.days[today]?.weather=nil}
        }
        if !demo {sources.requestWeatherLocation(for:scope,interactive:true)}
      }
    }
    if let place=f.city {Text(place.name).font(PanelType.body)}
    if f.followWeather==true && !demo {
      if !sources.weatherLocationNotice.isEmpty {hint(sources.weatherLocationNotice)}
      plain("重新定位城市"){sources.requestWeatherLocation(for:scope,interactive:true)}
    }
    hint("手动选城市会关闭跟随位置。Open-Meteo只接收搜索词或城市的大致坐标。")
    HStack {
      TextField("输入城市名",text:$cityText).textFieldStyle(.plain).padding(8).overlay(Rectangle().stroke(ChatInk.rule))
        .onSubmit{searchCity()}.accessibilityLabel("城市名")
      choice("找城市"){searchCity()}.disabled(working || cityText.isEmpty)
      if !demo {Link("Open-Meteo",destination:URL(string:"https://open-meteo.com/")!).foregroundStyle(ChatInk.quiet)}
    }
    ForEach(cities){city in plain(city.name){changeCity(city)}}
    line
    scaleInput
    line
    sleepCorrection
    line
    switchRow("用于对话分析",f.share,"只在你发送问题或点分析且记忆开启时，将年龄、身高、体重、生活习惯和近期生活摘要随问题发给 Codex 云端。健康史、城市名和日历详情始终排除。"){
      _=edit{$0.share.toggle()}
    }
    if working {hint("正在处理…")}
    line
    if confirmErase {
      hint("这会清除所填资料、健康史、生活记录、导入数据和档案来源设置。原始手环数据与对话保留。")
      HStack {
        plain("取消"){confirmErase=false}
        plain("确认清除所填档案"){
          if edit(resetTopics:true,{$0=ProfileFacts()}) {
            confirmErase=false;pending=[:];cities=[];checked=[];medical=nil;cityText=""
            if !demo{sources.refresh(force:true)}
          }
        }
      }
    } else {plain("清除所填档案"){confirmErase=true}}
  }
  private func askCalendar(){
    guard !working else{return}
    working=true
    pin(true)
    Task {@MainActor in
      defer{pin(false);working=false}
      let ok=await sources.requestCalendar()
      guard scope==chat.scope else{return}
      if ok {saveSource{$0.calendar=true}}else{status="未获得日历读取权限，日历已关闭。"}
    }
  }
  private func searchCity(){
    let text=cityText.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !text.isEmpty,!working else{return}
    if demo {cities=[ProfilePlace(name:text,latitude:0,longitude:0)];return}
    cities=[];working=true
    Task{@MainActor in
      defer{working=false}
      do {
        let found=try await ProfileWeatherService.search(text)
        guard scope==chat.scope,text==cityText.trimmingCharacters(in:.whitespacesAndNewlines) else{return}
        cities=found;status=found.isEmpty ? "没找到这个城市。":""
      }catch{status="城市搜索失败，请稍后再试。"}
    }
  }
  private func changeCity(_ city:ProfilePlace?) {
    saveSource{v in
      v.city=city;v.followWeather=false
      for k in Array(v.days.keys){v.days[k]?.weather=nil}
      if demo,city != nil {v.days[today,default:ProfileDay()].weather=ProfileWeather(stamp:now,celsius:23,humidity:62)}
    }
    cityText="";cities=[]
  }
  @ViewBuilder private var scaleInput:some View {
    HStack {
      title("体重记录")
      Spacer()
      choice("导入体重文件"){pickFile()}.disabled(working)
    }
    hint("支持体重秤导出的 CSV 和 FIT 体重文件。CSV 需要日期和带单位的体重列，支持 kg、斤和 lb。只在本机读取。")
    if let newest=pending.keys.max(),let value=pending[newest] {
      Text("读到 \(pending.count) 天。最新 "+newest+"  "+ProfileFacts.kg(value))
      hint("同日取较晚的一条。新导入的记录替换原文件同日值，手填记录优先。")
      HStack {
        plain("取消导入"){pending=[:]}
        choice("确认导入",true){
          if edit({v in v.importedMass.merge(pending){_,new in new};v.allowScale=true}) {pending=[:]}
        }
      }
    }
    if !f.importedMass.isEmpty {
      HStack {
        Text("已导入 \(f.importedMass.count) 天")
        Spacer()
        plain(f.allowScale ? "暂停使用":"恢复使用"){_=edit{$0.allowScale.toggle()}}
        if confirmScale {
          plain("取消"){confirmScale=false}
          plain("确认清除"){_=edit{$0.importedMass=[:];$0.allowScale=false};confirmScale=false}
        }else {plain("清除导入"){confirmScale=true}}
      }
    }
  }
  private func pickFile() {
    guard !working else{return}
    status="";pending=[:]
    if demo {pending=[today:68.2];return}
    let picker=NSOpenPanel()
    picker.title="选择体重秤记录"
    picker.allowedContentTypes=[.commaSeparatedText,.tabSeparatedText,UTType(filenameExtension:"fit") ?? .data]
    picker.allowsMultipleSelection=false
    picker.canChooseDirectories=false
    pin(true)
    defer{pin(false)}
    guard picker.runModal() == .OK, let file=picker.url,chat.scope==scope else{return}
    let time=now,timeZone=zone
    working=true
    Task{@MainActor in
      defer{working=false}
      let values=await Task.detached(priority:.userInitiated){()->[String:Double] in
        guard let meta=try? file.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey]),
              meta.isRegularFile==true,meta.isSymbolicLink != true,(meta.fileSize ?? Int.max)<=16_777_216,
              let data=try? Data(contentsOf:file),data.count<=16_777_216 else{return [:]}
        if file.pathExtension.lowercased()=="fit" {
          var rows=[String:Double]()
          for (stamp,weight) in ProfileScaleFIT.decode(data,now:time).sorted(by:{$0.key<$1.key}){
            rows[ProfileFacts.key(stamp,zone:timeZone)]=(weight*10).rounded()/10
          }
          return rows
        }
        return ProfileScaleCSV.decode(data,now:time,zone:timeZone)
      }.value
      guard scope==chat.scope else{return}
      pending=values
      if values.isEmpty {status="没有读到有效体重。检查日期和单位，文件需在 16 MB 以内。"}
    }
  }
}
