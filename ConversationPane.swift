import AppKit
import SwiftUI

private enum ChatInk {
  static let accent=Color(red:0.36,green:0.96,blue:0.82)
  static let paper=Color(red:0.87,green:0.96,blue:0.94)
  static let quiet=Color(red:0.57,green:0.71,blue:0.70)
  static let rule=Color(red:0.10,green:0.26,blue:0.26)
  static let fill=Color(red:0.035,green:0.11,blue:0.115)
  static let headline:Image = {
    let title="对话"
    let w=Instrument.width(title)+1
    var grid=Instrument(12)
    grid.label(title,0,1,7)
    let strip=(0..<12).flatMap{row in Array(grid.pixels[(row*352)..<(row*352+w)])}
    return Image(decorative:Instrument.bitmap(strip,width:w,transparent:true),scale:2).interpolation(.none)
  }()
}

private struct ChatTool: View {
  let symbol:String
  let title:String
  var selected=false
  var compact=false
  var action:()->Void
  @State private var hover=false
  var body:some View {
    Button(action:action) {
      Image(systemName:symbol)
        .font(.system(size:compact ? 11:13,weight:.medium))
        .foregroundStyle(selected || hover ? ChatInk.accent:ChatInk.quiet)
        .frame(width:compact ? 23:28,height:compact ? 21:27)
        .background(ChatInk.accent.opacity(hover ? 0.09:0),in:RoundedRectangle(cornerRadius:5))
        .contentShape(Rectangle())
    }.buttonStyle(.plain).onHover{hover=$0}.help(title).accessibilityLabel(title)
  }
}

private struct QuickButton:ButtonStyle {
  let primary:Bool
  @State private var hover=false
  func makeBody(configuration:Configuration)->some View {
    let active=configuration.isPressed || hover
    return configuration.label
      .font(.system(size:13,weight:primary ? .semibold:.medium))
      .lineLimit(1).minimumScaleFactor(0.85)
      .foregroundStyle(active || primary ? ChatInk.accent:ChatInk.paper)
      .frame(maxWidth:.infinity,minHeight:30,maxHeight:30)
      .background(ChatInk.accent.opacity(active ? 0.16:primary ? 0.09:0.03))
      .overlay(RoundedRectangle(cornerRadius:6).stroke(active || primary ? ChatInk.accent.opacity(0.55):ChatInk.rule))
      .clipShape(RoundedRectangle(cornerRadius:6)).contentShape(Rectangle())
      .onHover{hover=$0}
  }
}

@MainActor struct ConversationPane:View {
  @ObservedObject var chat:ConversationModel
  let model:AppModel
  let mode:InstrumentDemo
  let online:Bool
  @Binding var expanded:Bool
  @Binding var pinned:Bool
  var onPin:(Bool)->Void
  @FocusState private var typing:Bool
  @FocusState private var finding:Bool
  @State private var deleting:ConversationTurn?
  @State private var clearing=false
  @State private var copied:Int64?
  private var correctScope:Bool {chat.scope==ConversationModel.identity(model) && chat.ready}
  private func send(_ text:String?=nil,retry:ConversationTurn?=nil) {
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
      if correctScope {
        tools
        if clearing || deleting != nil {
          confirmation
        } else {
          if chat.searching {searchField}
          if chat.items.isEmpty {empty}
          else {timeline}
        }
        if !chat.message.isEmpty {warning(chat.message)}
        if !clearing && deleting==nil {
          if !chat.browsing || chat.note {composer}
          else {Button("回到对话"){chat.browse()}.buttonStyle(.plain).foregroundStyle(ChatInk.accent).frame(maxWidth:.infinity,minHeight:32)}
        }
      } else {
        HStack {
          ChatInk.headline.accessibilityLabel("对话")
          Spacer()
          if expanded { ChatTool(symbol:"arrow.down.right.and.arrow.up.left",title:"返回主页"){expanded=false} }
        }.frame(height:36)
        Text(chat.message.isEmpty ? "识别手环后，就能打开对应的对话记录。":chat.message)
          .font(.system(size:14)).foregroundStyle(ChatInk.quiet).frame(maxWidth:.infinity,maxHeight:.infinity)
      }
    }
    .onChange(of:chat.scope){_,_ in clearing=false;deleting=nil;copied=nil}
    .onChange(of:chat.note){_,on in if !on {typing=false}}
    .padding(.horizontal,22.5).padding(.bottom,9)
    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
    .foregroundStyle(ChatInk.paper).tint(ChatInk.accent).preferredColorScheme(.dark)
    .task(id:copied) {
      guard copied != nil else{return}
      try? await Task.sleep(nanoseconds:1_250_000_000)
      if !Task.isCancelled {copied=nil}
    }
  }
  private var tools:some View {
    HStack(spacing:3) {
      ChatInk.headline.accessibilityLabel("对话")
      Button {
        chat.toggleMemory();refresh()
      } label:{
        HStack(spacing:5) {
          Circle().fill(chat.memory ? ChatInk.accent:ChatInk.quiet).frame(width:5,height:5)
          Text(chat.memory ? "记忆已开":"记忆已关").font(.system(size:11))
            .foregroundStyle(ChatInk.quiet)
        }.padding(.horizontal,7).frame(height:25).contentShape(Rectangle())
      }.buttonStyle(.plain).disabled(chat.busy)
        .help(chat.memory ? "点击暂停参考以前的对话。记录仍保留在本机。":"点击恢复参考相关对话与记录")
      Spacer(minLength:2)
      ChatTool(symbol:"magnifyingglass",title:"搜索对话",selected:chat.searching){
        chat.browse(searching:!chat.searching,memories:chat.memories)
        finding=chat.searching
      }
      ChatTool(symbol:chat.memories ? "bookmark.fill":"bookmark",title:"查看笔记和标记",selected:chat.memories) {
        chat.browse(memories:!chat.memories)
      }
      ChatTool(symbol:pinned ? "pin.fill":"pin",title:pinned ? "取消固定面板":"固定面板",selected:pinned) {
        pinned.toggle();onPin(pinned)
      }
      ChatTool(symbol:expanded ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right",
               title:expanded ? "返回主页":"放大对话",selected:expanded) {expanded.toggle()}
      Menu {
        Button("记一笔"){begin()}.disabled(chat.busy || chat.note)
        Button(chat.memory ? "暂停使用记忆":"使用相关记忆"){chat.toggleMemory();refresh()}.disabled(chat.busy)
        Divider()
        Button("清空本机对话…",role:.destructive) {clearing=true;deleting=nil}.disabled(chat.busy || chat.items.isEmpty)
      } label: {
        Image(systemName:"ellipsis").frame(width:22,height:25).contentShape(Rectangle())
      }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .help("对话选项").accessibilityLabel("对话选项")
    }.frame(height:34)
     .overlay(alignment:.top) {Rectangle().fill(ChatInk.rule.opacity(0.6)).frame(height:1)}
  }
  private var confirmation:some View {
    HStack(spacing:12) {
      Text(clearing ? "清空这只手环的全部对话和笔记？":"删除这条对话和相关记忆？")
        .font(.system(size:13)).fixedSize(horizontal:false,vertical:true)
      Spacer()
      Button("取消") {clearing=false;deleting=nil}
      Button(clearing ? "确认清空":"确认删除",role:.destructive) {
        if clearing {chat.clear()} else if let deleting {chat.remove(deleting)}
        deleting=nil;clearing=false;refresh()
      }
    }.frame(maxWidth:.infinity,maxHeight:.infinity)
  }
  private var searchField:some View {
    HStack(spacing:6) {
      TextField("查找以前说过的话",text:$chat.search).textFieldStyle(.plain).focused($finding)
        .task(id:chat.search) {
          if !chat.search.isEmpty {try? await Task.sleep(nanoseconds:150_000_000)}
          guard !Task.isCancelled,chat.searching else{return}
          chat.refresh(reset:true);chat.position=UUID()
        }
      ChatTool(symbol:"xmark",title:"退出搜索",compact:true){chat.browse(memories:chat.memories)}
    }.padding(.horizontal,8).frame(height:29)
      .background(ChatInk.fill,in:RoundedRectangle(cornerRadius:5)).padding(.bottom,5)
  }
  private var empty:some View {
    VStack(alignment:.leading,spacing:4) {
      if chat.browsing {
        Text(chat.search.isEmpty && chat.memories ? "还没有笔记或标记的对话。":"没有找到相关对话。")
      } else {
        Text("想了解身体的哪一点？").foregroundStyle(ChatInk.paper).font(.system(size:15,weight:.medium))
        Text("可以直接问我，也可以用 ＋ 记下刚才在做什么。").font(.system(size:13))
      }
    }.foregroundStyle(ChatInk.quiet).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
  }
  private func warning(_ text:String)->some View {
    HStack {
      Text(text).font(.system(size:12)).foregroundStyle(Color.orange).lineLimit(2).help(text)
      Spacer()
      ChatTool(symbol:"xmark",title:"关闭提示",compact:true){chat.message=""}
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
              .font(.system(size:12)).frame(maxWidth:.infinity)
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
    let taking=item.kind == .note
    return VStack(alignment:.leading,spacing:5) {
      HStack(alignment:.top,spacing:6) {
        if !taking {Spacer(minLength:28)}
        if taking { Image(systemName:"square.and.pencil").foregroundStyle(ChatInk.accent).padding(.top,5) }
        Text(item.user)
          .font(.system(size:14,weight:.medium))
          .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
          .padding(.vertical,5).padding(.horizontal,9)
          .background(taking ? ChatInk.fill:ChatInk.accent.opacity(0.14),in:RoundedRectangle(cornerRadius:7))
        if taking {Spacer(minLength:3)}
        rowMenu(item)
      }
      if let answer=item.reply {
        Text(verbatim:answer.replacingOccurrences(of:"\n\n",with:"\n"))
          .font(.system(size:14)).foregroundStyle(ChatInk.paper)
          .lineSpacing(4).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
          .frame(maxWidth:.infinity,alignment:.leading).id("answer-\(item.id)")
      }
      HStack(spacing:4) {
        Text(previewStamp(item) ?? stamp(item.occurred)).monospacedDigit()
        if item.revised { Text("已更正") }
        if item.excluded { Text("不用于记忆") }
        else if item.pinned {Image(systemName:"bookmark.fill").foregroundStyle(ChatInk.accent)}
        if item.id == chat.pendingID {
          Text(chat.phase).foregroundStyle(ChatInk.accent)
          Spacer()
        } else if item.reply != nil {
          if item.feedback<0 {Text(chat.memory ? "下次换个角度":"反馈已保存")}
          Spacer()
          ChatTool(symbol:item.feedback>0 ? "hand.thumbsup.fill":"hand.thumbsup",title:"有帮助",selected:item.feedback>0,compact:true) {
            chat.feedback(item,1)
          }.disabled(chat.busy)
          ChatTool(symbol:item.feedback<0 ? "hand.thumbsdown.fill":"hand.thumbsdown",title:"没帮助",selected:item.feedback<0,compact:true) {
            chat.feedback(item,-1)
          }.disabled(chat.busy)
          ChatTool(symbol:copied==item.id ? "checkmark":"doc.on.doc",title:"复制回答",selected:copied==item.id,compact:true){copy(item)}
        } else if item.isQuestion && !item.excluded {
          Text("没有收到回答")
          Button(Calendar.current.isDateInToday(item.created) ? "重试":"用今天的数据重问") {
            send(retry:item)
          }.foregroundStyle(ChatInk.accent).buttonStyle(.plain).disabled(chat.busy || chat.note)
        } else if taking {
          Text("已记在本机")
        }
      }.font(.system(size:11)).foregroundStyle(ChatInk.quiet)
    }.padding(.top,2)
  }
  private func rowMenu(_ item:ConversationTurn)->some View {
    Menu {
      Button("复制"){copy(item)}
      Divider()
      Button(item.pinned ? "取消标记":"标记为重要"){chat.pin(item);refresh()}
      Button(item.excluded ? "恢复用于记忆":"不再用于记忆"){chat.exclude(item);refresh()}
      if item.kind != .report {
        Button(item.kind == .note ? "编辑笔记":"更正为笔记…"){begin(item)}.disabled(chat.note)
      }
      Divider()
      Button("删除…",role:.destructive){deleting=item;clearing=false}
    } label:{
      Image(systemName:"ellipsis.circle").frame(width:19,height:24)
    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().disabled(chat.busy)
      .accessibilityLabel("这条记录的选项").help("标记、更正或删除")
  }
  private var quick:some View {
    HStack(spacing:7) {
      ForEach(chat.prompts,id:\.self) { question in
        Button {send(question)} label:{
          HStack(spacing:4) {
            if question == QuickQuestions.overview {Image(systemName:"waveform.path.ecg").font(.system(size:13))}
            Text(question)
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
    }.font(.system(size:13)).frame(height:30)
  }
  private var composer:some View {
    VStack(alignment:.leading,spacing:7) {
      if chat.note {dateRow} else {quick}
      HStack(spacing:4) {
        if !chat.note {
          ChatTool(symbol:"plus.circle",title:"记一笔，不发送") {begin()}.disabled(chat.busy)
        }
        TextField("",text:$chat.draft,prompt:Text(chat.note ? "记下这件事…" : "问我，或告诉我刚才在做什么…").foregroundColor(ChatInk.paper))
          .textFieldStyle(.plain).foregroundStyle(ChatInk.paper).font(.system(size:14))
          .focused($typing).onSubmit {if chat.canSend {send()}}
          .accessibilityLabel(chat.note ? "笔记内容":"输入消息")
        if chat.draft.count>1100 {
          Text("\(chat.draft.count)/1200").font(.system(size:10))
            .foregroundStyle(chat.draft.count>1200 ? Color.orange:ChatInk.quiet)
        }
        if chat.busy {
          Button {chat.cancel()} label: {
            Image(systemName:"stop.fill").frame(width:31,height:27)
          }.buttonStyle(.plain).help("停止回答").accessibilityLabel("停止回答")
        } else {
          Button {send()} label: {
            Image(systemName:chat.note ? "checkmark":"arrow.up")
              .font(.system(size:15,weight:.bold))
              .foregroundStyle(chat.canSend ? ChatInk.fill:ChatInk.quiet)
              .frame(width:32,height:27)
              .background(chat.canSend ? ChatInk.accent:ChatInk.rule,in:RoundedRectangle(cornerRadius:5))
          }.buttonStyle(.plain).disabled(!chat.canSend)
            .accessibilityLabel(chat.note ? "保存笔记":"发送").help(chat.note ? "只保存在本机":"发送")
        }
      }.padding(.horizontal,6).frame(height:38)
        .background(ChatInk.fill,in:RoundedRectangle(cornerRadius:7))
        .overlay(RoundedRectangle(cornerRadius:7).stroke(typing ? ChatInk.accent:ChatInk.rule))
      Text(privacy)
        .font(.system(size:11)).foregroundStyle(ChatInk.quiet)
        .lineLimit(1).minimumScaleFactor(0.88).frame(height:14)
    }.padding(.top,5)
  }
  private var privacy:String {
    if model.preview {return "演示模式 · 模拟数据，对话只保留到退出，不会发送。"}
    if chat.note {
      if chat.editing != nil {return "保存后替换原消息和回答，后续按更正内容分析。"}
      return chat.memory ? "只记在本机。以后发消息时，相关记录可用于分析。":"只记在本机。记忆已暂停。"
    }
    return chat.memory ? "对话存本机 · 发送时由 Codex 云端处理问题、手环摘要和相关记忆" :
       "对话存本机 · 发送时只把问题和手环摘要交给 Codex 云端"
  }
}
