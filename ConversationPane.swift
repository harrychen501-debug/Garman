import AppKit
import SwiftUI

/// Same glyphs, advances and 1.5 pt dot pitch as Instrument.label. Use a real
/// font here so Chinese input, selection, wrapping, search and copying stay native.
enum PanelSpace {
  static let edge:CGFloat=21
  static let group:CGFloat=15
  static let row:CGFloat=9
  static let gap:CGFloat=6
}

enum PanelType {
  static let body = Font.custom("GarmanMatrix10-Regular", fixedSize: 15)
  static let small = Font.custom("GarmanMatrix8-Regular", fixedSize: 12)
}

enum ChatInk {
  static let accent=Color(red:0.36,green:0.96,blue:0.82)
  static let paper=Color(red:0.87,green:0.96,blue:0.94)
  static let quiet=Color(red:0.57,green:0.71,blue:0.70)
  static let rule=Color(red:0.10,green:0.26,blue:0.26)
  static let fill=Color(red:0.035,green:0.11,blue:0.115)
}

// Leave time to read a full sentence before moving to the next. Each
// strip has its own clock and never invalidates the dashboard or the chart.
struct ReadingStrip:View {
  let lines:[String]
  let running:Bool
  var color:Color=ChatInk.paper
  @State private var index=0
  @State private var paused=false
  @Environment(\.accessibilityReduceMotion) private var reduce
  private var current:String {lines.isEmpty ? "":lines[index%lines.count]}
  var body:some View {
    ZStack {
      Text(verbatim:current).font(PanelType.body).foregroundStyle(color)
        .lineLimit(1).fixedSize(horizontal:true,vertical:false)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .transition(.asymmetric(insertion:.move(edge:.trailing),removal:.move(edge:.leading)))
        .id(current)
    }
    .clipped().contentShape(Rectangle())
    .onHover{paused=$0}
    .accessibilityElement(children:.ignore).accessibilityLabel(lines.joined(separator:"。"))
    .task(id:running && !paused && lines.count>1 ? lines:[]) {
      guard running,!paused,lines.count>1 else{return}
      index=index%lines.count
      while !Task.isCancelled {
        do {try await Task.sleep(nanoseconds:5_800_000_000)} catch {return}
        guard !Task.isCancelled else{return}
        withAnimation(reduce ? nil:.easeInOut(duration:0.68)) {index=(index+1)%lines.count}
      }
    }
  }
}

struct ConversationDivider:View {
  let open:Bool
  let unread:Bool
  let suggestions:[String]
  let active:Bool
  let toggle:()->Void
  let resize:(CGFloat,Bool)->Void
  @State private var hover=false
  private static func arrow(_ lit:Bool,_ open:Bool,_ unread:Bool)->Image {
    let strip=Instrument.chatHandle(lit,open:open,unread:unread)
    return Image(decorative:Instrument.bitmap(strip.pixels,width:strip.columns,transparent:true),scale:2)
      .interpolation(.none)
  }
  private static let icons=(0..<8).map{arrow($0&1 != 0,$0&2 != 0,$0&4 != 0)}
  private var textWidth:CGFloat {
    guard !open,!suggestions.isEmpty else{return 0}
    return CGFloat(suggestions.map{Instrument.width($0)}.max() ?? 0)*1.5+12
  }
  private func side(_ leading:Bool)->some View {
    Rectangle().fill(hover && open ? ChatInk.quiet:ChatInk.rule).frame(height:1)
      .frame(maxWidth:.infinity,maxHeight:.infinity)
      .overlay(alignment:leading ? .trailing:.leading) {
        if open {
          HStack(spacing:3) {
            ForEach(0..<5,id:\.self){_ in
              VStack(spacing:3) {
                ForEach(0..<2,id:\.self){_ in Rectangle().fill(hover ? ChatInk.paper:ChatInk.accent).frame(width:1.5,height:1.5)}
              }
            }
          }.padding(.horizontal,6).background(Color(red:5/255,green:12/255,blue:14/255))
        }
      }
  }
  var body:some View {
    HStack(spacing:0) {
      side(true)
      Button(action:toggle) {
        HStack(spacing:0) {
          if textWidth>0 {
            ReadingStrip(lines:suggestions,running:active && !hover,color:hover ? ChatInk.paper:ChatInk.accent)
              .frame(width:textWidth,height:28).padding(.leading,14)
          }
          Self.icons[(hover ? 1:0)+(open ? 2:0)+(unread ? 4:0)]
            .frame(width:textWidth>0 ? 39:54,height:ConversationLayout.divider)
        }.contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityLabel(open ? "收起对话":unread ? "展开对话，有新消息":"展开对话")
        .accessibilityHint(open ? "上下拖动可调整对话高度":suggestions.joined(separator:"。"))
      side(false)
    }.frame(height:ConversationLayout.divider).padding(.horizontal,PanelSpace.edge)
      .overlay {
        if open {ConversationResizeBar(resize:resize,toggle:toggle).accessibilityHidden(true)}
      }
      .contentShape(Rectangle()).onHover{hover=$0}
      .help(open ? "按住往上拖，拉长对话。点箭头收起。":"点建议或箭头展开对话")
      .accessibilityElement(children:.contain)
      .accessibilityAdjustableAction { direction in
        guard open else{return}
        resize(direction == .increment ? -36:36,true)
      }
  }
}

// One continuous hit area includes both grips and the arrow. Window
// coordinates stay stable while the split moves underneath the cursor.
private struct ConversationResizeBar:NSViewRepresentable {
  let resize:(CGFloat,Bool)->Void
  let toggle:()->Void
  func makeNSView(context:Context)->Grip {Grip(frame:.zero)}
  func updateNSView(_ view:Grip,context:Context) {view.resize=resize;view.toggle=toggle}
  final class Grip:NSView {
    var resize:((CGFloat,Bool)->Void)?
    var toggle:(()->Void)?
    private var start:NSPoint?
    private var moved=false
    override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
    override func resetCursorRects() {addCursorRect(bounds,cursor:.resizeUpDown)}
    override func mouseDown(with event:NSEvent) {start=event.locationInWindow;moved=false}
    override func mouseDragged(with event:NSEvent) {
      guard let start else{return}
      let delta=start.y-event.locationInWindow.y
      guard moved || abs(delta)>=3 else{return}
      moved=true
      resize?(delta,false)
    }
    override func mouseUp(with event:NSEvent) {
      guard let start else{return}
      self.start=nil
      let delta=start.y-event.locationInWindow.y
      if moved || abs(delta)>=3 {resize?(delta,true)}
      else if abs(convert(start,from:nil).x-bounds.midX)<=27 && abs(event.locationInWindow.x-start.x)<5 {toggle?()}
      moved=false
    }
  }
}

private struct ChatGlyph: View {
  let name: String
  let ink: Int
  init(_ name:String, _ ink:Int=7) { self.name=name; self.ink=ink }
  private static let patterns: [String:[Int]] = {
    return [
      "checkmark":[0,0,1,2,4,520,272,160,64,0,0],
      "arrow.up":[32,112,168,292,546,32,32,32,32,32,32],
      "stop.fill":[0,0,508,508,508,508,508,508,508,0,0],
      "waveform.path.ecg":[0,128,128,320,324,1879,80,32,32,0,0],
    ]
  }()
  private static let cache: [String:[Int:Image]] = patterns.mapValues { rows in
    var result = [Int:Image]()
    for i in [1,7,10] {
      let cells:[UInt8] = rows.flatMap{ row in (0..<11).map{ (row & (1 << (10 - $0))) == 0 ? UInt8(0):UInt8(i) } }
      result[i]=Image(decorative:Instrument.bitmap(cells,width:11,transparent:true),scale:2).interpolation(.none)
    }
    return result
  }
  var body: some View {
    if let glyph = Self.cache[name]?[ink] { glyph.frame(width:16.5,height:16.5).accessibilityHidden(true) }
  }
}

private struct QuickButton:ButtonStyle {
  let primary:Bool
  @State private var hover=false
  func makeBody(configuration:Configuration)->some View {
    let active=configuration.isPressed || hover
    return configuration.label
      .lineLimit(1)
      .padding(.horizontal,6)
      .foregroundStyle(active || primary ? ChatInk.accent:ChatInk.paper)
      .frame(maxWidth:.infinity,minHeight:30,maxHeight:30)
      .background(ChatInk.accent.opacity(active ? 0.16:primary ? 0.09:0.03))
      .overlay(RoundedRectangle(cornerRadius:3).stroke(active || primary ? ChatInk.accent.opacity(0.55):ChatInk.rule))
      .clipShape(RoundedRectangle(cornerRadius:3)).contentShape(Rectangle())
      .onHover{hover=$0}
  }
}

@MainActor struct ConversationPane:View {
  @ObservedObject var chat:ConversationModel
  let model:AppModel
  let mode:InstrumentDemo
  let online:Bool
  var short:Bool=false
  @Binding var expanded:Bool
  @Binding var pinned:Bool
  var onPin:(Bool)->Void
  var openBreath:(BreathPlan?)->Void
  @State private var adjustingActivity=false
  @FocusState private var typing:Bool
  @State private var deleting:ConversationTurn?
  @State private var clearing=false
  @State private var copied:Int64?
  private var correctScope:Bool {chat.scope==ConversationModel.identity(model) && chat.ready}
  private func correctActivity(_ request:ActivityOmissions.Request) {
    guard !adjustingActivity,!model.preview,correctScope,let key=chat.scope,
          key==model.bluetooth.reviewArchiveID,let number=UInt32(key),String(number)==key,
          !model.isMaintainingLocalStorage,!model.isClearingReadingHistory else {
      chat.message="请在手环记录就绪后再试。";return
    }
    adjustingActivity=true
    let directory=AppPaths.root.resolvingSymlinksInPath().appendingPathComponent("CIRQA")
      .appendingPathComponent(key).appendingPathComponent("FIT")
    let revision=model.localHistoryGeneration
    let input=chat.draft
    Task { @MainActor in
      defer {adjustingActivity=false}
      do {
        let edit=try await Task.detached(priority:.userInitiated) {
          try ActivityOmissions.prepare(request,in:directory)
        }.value
        guard correctScope,chat.scope==key,model.bluetooth.reviewArchiveID==key,
              !model.isMaintainingLocalStorage,!model.isClearingReadingHistory,
              model.localHistoryGeneration==revision else{return}
        try edit.commit(in:directory)
        if edit.original != edit.next {model.activityOmissionsChanged()}
        if chat.draft==input {chat.draft=""}
        chat.message="";chat.localReply=edit.message
      } catch {if chat.scope==key {chat.message="修改没保存，请稍后再试。"}}
    }
  }
  private func send(_ text:String?=nil,retry:ConversationTurn?=nil) {
    guard !adjustingActivity else{return}
    if text==nil,retry==nil,!chat.note,!chat.busy {
      let words=ChatLanguage.command(chat.draft)
      if let request=ActivityOmissions.Request(words) {correctActivity(request);return}
      if let plan=BreathPlan.command(words) {chat.draft="";chat.localReply="";openBreath(plan);return}
      switch words {
      case "呼吸训练","打开呼吸训练","开始呼吸训练","带我做呼吸训练","呼吸练习","做呼吸训练","带我做一次呼吸训练":
        openBreath(nil)
      case "放大对话","展开对话","打开大窗口","放大聊天","全屏对话":
        expanded=true
      case "回到对话","退出搜索":
        chat.browse()
      case "返回","返回主页","回到主页","退出放大","缩小对话","收起对话","关闭对话":
        if words=="返回" && chat.browsing {chat.browse()} else {expanded=false;chat.browse()}
      case "固定面板","面板置顶":
        pinned=true;onPin(true)
      case "取消固定","取消固定面板","取消置顶","不要置顶":
        pinned=false;onPin(false)
      case "复制上条回答","复制上一个回答","复制回答","复制上一条":
        if let t=chat.items.last(where:{$0.reply != nil}) {copy(t)}
        else {chat.message="还没有可复制的回答。"}
      default:
        chat.send(model,mode:mode,online:online);return
      }
      chat.draft="";chat.localReply=""
      return
    }
    chat.send(model,mode:mode,online:online,shortcut:text,retry:retry)
  }
  private func begin(_ turn:ConversationTurn?=nil) {
    chat.beginNote(turn)
    typing=true
  }
  private func refresh() {chat.suggest(model,mode:mode,online:online)}
  private func copy(_ t:ConversationTurn) {
    let board=NSPasteboard.general
    board.clearContents()
    if board.setString(t.reply ?? t.user,forType:.string) {copied=t.id}
  }
  var body:some View {
    VStack(alignment:.leading,spacing:0) {
      if chat.browsing || pinned || !chat.memory {
        HStack(spacing:8) {
          if chat.browsing {
            Text(chat.searching ? "查找 · "+chat.search:(chat.notesOnly==true ? "本机笔记":"已标记的记录"))
              .foregroundStyle(ChatInk.accent).lineLimit(1)
          }
          Spacer(minLength:4)
          if pinned {Text("已固定")}
          if !chat.memory {Text("记忆已暂停")}
          if chat.browsing {Text("说「返回」回到对话").lineLimit(1)}
        }.font(PanelType.small).foregroundStyle(ChatInk.quiet).frame(height:24)
      }
      if correctScope {
        if clearing || deleting != nil {
          confirmation
        } else {
          if chat.items.isEmpty {empty} else {timeline}
        }
        if !chat.message.isEmpty {warning(chat.message)}
        if !clearing && deleting==nil {
          if !chat.localReply.isEmpty {
            Text(chat.localReply).font(PanelType.body).foregroundStyle(ChatInk.accent).lineSpacing(4)
              .fixedSize(horizontal:false,vertical:true).padding(.vertical,5)
          }
          composer
        }
      } else {
        Text(chat.message.isEmpty ? "识别手环后，就能打开对应的对话记录。":chat.message)
          .font(PanelType.body).foregroundStyle(ChatInk.quiet).frame(maxWidth:.infinity,maxHeight:.infinity)
      }
    }
    .onChange(of:chat.scope){_,scope in
      clearing=false;deleting=nil;copied=nil
      if scope==nil && pinned {pinned=false;onPin(false)}
    }
    .onChange(of:chat.note){_,on in if !on {typing=false}}
    .padding(.horizontal,PanelSpace.edge).padding(.bottom,short ? PanelSpace.row:PanelSpace.edge)
    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    .font(PanelType.body).foregroundStyle(ChatInk.paper).tint(ChatInk.accent).preferredColorScheme(.dark)
    .task(id:copied) {
      guard copied != nil else{return}
      try? await Task.sleep(nanoseconds:1_250_000_000)
      if !Task.isCancelled {copied=nil}
    }
  }
  private var confirmation:some View {
    HStack(spacing:12) {
      Text(clearing ? "清空这只手环的全部对话和笔记？":"删除这条对话和相关记忆？")
        .font(PanelType.body).fixedSize(horizontal:false,vertical:true)
      Spacer()
      Button("取消") {clearing=false;deleting=nil}
      Button(clearing ? "确认清空":"确认删除",role:.destructive) {
        if clearing {chat.clear()} else if let deleting {chat.remove(deleting)}
        deleting=nil;clearing=false;refresh()
      }
    }.frame(maxWidth:.infinity,maxHeight:.infinity)
  }
  private var empty:some View {
    VStack(alignment:.leading,spacing:4) {
      if chat.browsing {
        Text(chat.search.isEmpty && chat.memories ? "还没有笔记或标记的对话。":"没有找到相关对话。")
      } else {
        Text("想了解身体的哪一点？").foregroundStyle(ChatInk.paper).font(PanelType.body)
        Text("直接问我，也可以说说刚才做了什么。").font(PanelType.body)
      }
    }.foregroundStyle(ChatInk.quiet).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
  }
  private func warning(_ text:String)->some View {
    HStack {
      Text(text).font(PanelType.small).foregroundStyle(Color.orange).lineLimit(2).help(text)
      Spacer()
    }.padding(.bottom,3)
  }
  private var timeline:some View {
    ScrollViewReader { reader in
      ScrollView {
        LazyVStack(alignment:.leading,spacing:9) {
          if chat.more {
            Button("更早的对话") {
              let top=chat.items.first?.id
              chat.refresh(older:true)
              if let top {DispatchQueue.main.async {reader.scrollTo(top,anchor:.top)}}
            }.buttonStyle(.plain).foregroundStyle(ChatInk.accent)
              .font(PanelType.small).frame(maxWidth:.infinity)
          }
          ForEach(chat.items) { item in
            row(item).id(item.id)
          }
          Color.clear.frame(height:1).id("latest")
        }.padding(.trailing,5)
      }
      .defaultScrollAnchor(.top)
      .onAppear {
        guard let last=chat.items.last else{return}
        DispatchQueue.main.async {
          reader.scrollTo(last.id,anchor:.top)
          if last.reply != nil,last.user.count>55,!chat.browsing {
            DispatchQueue.main.async {reader.scrollTo("answer-\(last.id)",anchor:.top)}
          }
        }
      }
      .onChange(of:chat.position) { _,_ in
        let last=chat.items.last
        DispatchQueue.main.async {
          if let last,last.reply != nil && !chat.browsing && !chat.busy {
            reader.scrollTo(last.id,anchor:.top)
            if last.user.count>55 {
              DispatchQueue.main.async {
                guard chat.items.last?.id==last.id,!chat.browsing,!chat.busy else{return}
                reader.scrollTo("answer-\(last.id)",anchor:.top)
              }
            }
          } else {reader.scrollTo("latest",anchor:.bottom)}
        }
      }
    }.frame(maxWidth:.infinity,maxHeight:.infinity)
  }
  private func previewStamp(_ item:ConversationTurn)->String? {
    guard model.preview else{return nil}
    let flags=ProcessInfo.processInfo.arguments
    if flags.contains("--conversation-showcase") && item.id==1 {return "09:44"}
    if flags.contains("--report-showcase") && item.id==1 {return "09:45"}
    return nil
  }
  private func stamp(_ t:Date)->String {
    let d=DateFormatter()
    d.locale=Locale(identifier:"zh_CN")
    d.dateFormat=Calendar.current.isDateInToday(t) ? "HH:mm":Calendar.current.isDate(t,equalTo:Date(),toGranularity:.year) ? "M/d HH:mm":"yyyy/M/d HH:mm"
    return d.string(from:t)
  }
  private func row(_ item:ConversationTurn)->some View {
    let automatic=item.kind == .observation
    let taking=item.kind == .note || automatic
    return VStack(alignment:.leading,spacing:5) {
      if item.isInquiry {
        Text(verbatim:item.user).font(PanelType.body).foregroundStyle(ChatInk.paper)
          .lineSpacing(5).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
          .frame(maxWidth:.infinity,alignment:.leading)
      } else { HStack(alignment:.top,spacing:6) {
        if !taking {Spacer(minLength:28)}
        Text(automatic ? "主动分析 · "+item.user:item.user)
          .font(PanelType.body)
          .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
          .padding(.vertical,5).padding(.horizontal,9)
          .background(taking ? ChatInk.fill:ChatInk.accent.opacity(0.14),in:RoundedRectangle(cornerRadius:3))
        if taking {Spacer(minLength:3)}
      }}
      if let answer=item.reply {
        Text(verbatim:answer.replacingOccurrences(of:"\n\n",with:"\n"))
          .font(PanelType.body).foregroundStyle(ChatInk.paper)
          .lineSpacing(5).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
          .frame(maxWidth:.infinity,alignment:.leading).id("answer-\(item.id)")
      }
      HStack(spacing:4) {
        Text(previewStamp(item) ?? stamp(item.occurred))
        if item.revised { Text("已更正") }
        if item.excluded { Text("不用于记忆") }
        else if item.pinned {Text("已标记")}
        if item.id == chat.pendingID {
          Text(chat.phase).foregroundStyle(ChatInk.accent)
          Spacer()
        } else if item.reply != nil {
          if item.feedback<0 {Text(chat.memory ? "下次换个角度":"反馈已保存")}
          Spacer()
          if copied==item.id {Text("已复制")}
        } else if item.isQuestion && !item.excluded {
          Text("没有收到回答")
          Button(Calendar.current.isDateInToday(item.created) ? "重试":"用今天的数据重问") {
            send(retry:item)
          }.foregroundStyle(ChatInk.accent).buttonStyle(.plain).disabled(chat.busy || chat.note)
        } else if taking && !item.isInquiry {
          Text("已记在本机")
        }
      }.font(PanelType.small).foregroundStyle(ChatInk.quiet)
    }.padding(.top,2).contentShape(Rectangle())
      .contextMenu {
        Button(item.reply == nil ? "复制内容":"复制回答"){copy(item)}
        if let _=item.reply {
          Button("有帮助"){chat.feedback(item,1)}.disabled(chat.busy)
          Button("没帮助"){chat.feedback(item,-1)}.disabled(chat.busy)
        }
        Divider()
        if !item.isInquiry {
        Button(item.pinned ? "取消标记":"标记为重要"){chat.pin(item);refresh()}.disabled(chat.busy)
        Button(item.excluded ? "恢复用于记忆":"不再用于记忆"){chat.exclude(item);refresh()}.disabled(chat.busy)
        if item.kind != .report && item.kind != .observation {
          Button("更正内容…"){begin(item)}.disabled(chat.note || chat.busy)
        }
        }
        Button("删除…",role:.destructive){deleting=item;clearing=false}.disabled(chat.busy)
      }
  }
  private var quick:some View {
    HStack(spacing:PanelSpace.gap) {
      ForEach(chat.prompts,id:\.self) { question in
        Button {send(question)} label:{
          HStack(spacing:4) {
            if question == QuickQuestions.overview {ChatGlyph("waveform.path.ecg")}
            Text(question).font(PanelType.body).lineLimit(1).fixedSize(horizontal:true,vertical:false)
          }
        }.buttonStyle(QuickButton(primary:question==QuickQuestions.overview))
          .help(question==QuickQuestions.overview ? "一键分析当前状态":question)
      }
    }.disabled(chat.busy).frame(height:30)
  }
  private var dateRow:some View {
    HStack(spacing:7) {
      Text(chat.editing==nil ? "记一笔":"更正").foregroundStyle(ChatInk.accent)
      DatePicker("发生时间",selection:$chat.occurred,in:...Date(),displayedComponents:[.date,.hourAndMinute])
        .datePickerStyle(.field).labelsHidden().environment(\.locale,Locale(identifier:"zh_CN"))
        .accessibilityLabel("发生时间")
      Spacer()
      Button("取消"){chat.stopNote()}.buttonStyle(.plain)
    }.font(PanelType.body).frame(height:30)
  }
  private var composer:some View {
    VStack(alignment:.leading,spacing:short ? PanelSpace.gap:PanelSpace.row) {
      if chat.note {dateRow} else if !chat.browsing {quick}
      HStack(spacing:4) {
        TextField("",text:$chat.draft,prompt:Text(chat.note ? "记下这件事…" : "问我，或告诉我刚才在做什么…").font(PanelType.body).foregroundColor(ChatInk.paper))
          .textFieldStyle(.plain).foregroundStyle(ChatInk.paper).font(PanelType.body)
          .focused($typing).onSubmit {if chat.canSend {send()}}
          .accessibilityLabel(chat.note ? "笔记内容":"输入消息")
        if chat.draft.count>1100 {
          Text("\(chat.draft.count)/1200").font(PanelType.small)
            .foregroundStyle(chat.draft.count>1200 ? Color.orange:ChatInk.quiet)
        }
        if chat.busy {
          Button {chat.cancel()} label: {
            ChatGlyph("stop.fill").frame(width:31,height:27)
          }.buttonStyle(.plain).help("停止回答").accessibilityLabel("停止回答")
        } else {
          Button {send()} label: {
            ChatGlyph(chat.note ? "checkmark":"arrow.up",chat.canSend ? 1:10)
              .foregroundStyle(chat.canSend ? ChatInk.fill:ChatInk.quiet)
              .frame(width:32,height:27)
              .background(chat.canSend ? ChatInk.accent:ChatInk.rule,in:RoundedRectangle(cornerRadius:2))
          }.buttonStyle(.plain).disabled(!chat.canSend)
            .accessibilityLabel(chat.note ? "保存笔记":"发送").help(chat.note ? "只保存在本机":"发送")
        }
      }.padding(.horizontal,6).frame(height:38)
        .background(ChatInk.fill,in:RoundedRectangle(cornerRadius:3))
        .overlay(RoundedRectangle(cornerRadius:3).stroke(typing ? ChatInk.accent:ChatInk.rule))
    }.padding(.top,5)
  }
}
