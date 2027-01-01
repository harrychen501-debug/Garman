import AppKit
import Combine
import SwiftUI

extension Instrument {
  fileprivate static let rgb = palette.map { hex -> [UInt8] in
    let v = Int(hex, radix: 16)!
    return [UInt8(v >> 16), UInt8((v >> 8) & 255), UInt8(v & 255)]
  }
  // Three physical pixels per cell at 2x. Dim the four corners of each lamp.
  fileprivate static let stamps: [[UInt8]] = rgb.map { color in
    var data = [UInt8]()
    for i in 0..<9 {
      for k in 0..<3 {
        let v = Double(color[k])
        let bg = Double(rgb[0][k])
        data.append(UInt8([0, 2, 6, 8].contains(i) ? bg + (v - bg) * 0.54 : v))
      }
      data.append(255)
    }
    return data
  }
  static func bitmap(_ cells: [UInt8], width: Int, transparent: Bool = false) -> CGImage
  {
    let w = width * 3
    let h = cells.count / width * 3
    var data = Data(count: w * h * 4)
    data.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
      // Most cells on a page are unlit. Seed the opaque background once
      // and double the filled span instead of stamping each blank lamp.
      if !transparent,let base=dst.baseAddress,dst.count>=36 {
        stamps[0].withUnsafeBytes{blank in
          base.copyMemory(from:blank.baseAddress!,byteCount:36)
        }
        var filled=36
        while filled<dst.count {
          let count=min(filled,dst.count-filled)
          base.advanced(by:filled).copyMemory(from:base,byteCount:count)
          filled+=count
        }
      }
      for i in cells.indices {
        let v = Int(cells[i])
        if v == 0 { continue }
        let start = (i / width * w + i % width) * 12
        stamps[v].withUnsafeBytes { src in
          for row in 0..<3 {
            dst.baseAddress!.advanced(by: start + row * w * 4).copyMemory(
              from: src.baseAddress!.advanced(by: row * 12), byteCount: 12)
          }
        }
      }
    }
    return CGImage(
      width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
      provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false,
      intent: .defaultIntent)!
  }
  var image: Image {
    Image(decorative: Self.bitmap(pixels, width: columns), scale: 2).interpolation(.none)
  }
}

private struct Scanner: View {
  let large:Bool
  let active: Bool
  let heart: Double?
  let respiration: Double?
  let energy: Double?
  let stepped: Date?
  let handAt: Date?
  let snapshot: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var angle = 0.0
  @State private var last = Date()
  @State private var dragging: Double?
  var body: some View {
    Group {
      if snapshot {
        picture(Date(timeIntervalSinceReferenceDate:0.14),previewAngle:CommandLine.arguments.contains("--side-showcase") ? Double.pi*0.34:0)
      } else {
        animation
      }
    }
    .frame(width:CGFloat(ScanBody.width(large))*1.5,height:CGFloat(ScanBody.height(large))*1.5).contentShape(Rectangle())
    .gesture(
      DragGesture(minimumDistance: 0).onChanged { g in
        if dragging == nil { dragging = angle }
        angle = (dragging ?? angle) + Double(g.translation.width) * 0.016
      }.onEnded { _ in
        dragging = nil
      }
    )
    .help("拖动可旋转人体")
    .accessibilityLabel("三维人体")
  }
  private var animation:some View {
    TimelineView(.animation(minimumInterval: 0.085, paused: !active || reduceMotion)) { tick in
      picture(tick.date)
        .onChange(of: tick.date) { _, now in
          if !reduceMotion && dragging == nil {
            angle += min(0.15, max(0, now.timeIntervalSince(last))) * Double.pi / 18
          }
          last = now
        }
    }
  }
  private func picture(_ date: Date,previewAngle:Double?=nil) -> Image {
    let f = BodyFeedback(
      seconds: date.timeIntervalSinceReferenceDate, heart: heart, respiration: respiration,
      energy: energy, stepAge: stepped.map { date.timeIntervalSince($0) },
      reduceMotion: reduceMotion, handActivity:StepFeedback.intensity(at:date,last:handAt))
    let pixels = ScanBody.render(previewAngle ?? angle, expansion: f.expansion,large:large,
                                 sway:f.sway,lightHands:f.hands>0).map(f.ink)
    return Image(decorative: Instrument.bitmap(pixels, width: ScanBody.width(large), transparent: true), scale: 2)
      .interpolation(.none)
  }
}

// Pointer-only overlays use the panel's lamp font and never participate in layout.
private struct MetricHintBubble: View {
  let text: String
  let anchor: CGRect
  let viewport: CGFloat
  var canvas:CGFloat=528

  private struct Label: View, Equatable {
    let text: String
    let width: Int

    var body: some View {
      var strip = Instrument(22)
      for y in 0..<22 {
        for x in 0..<width {
          let edge = x == 0 || y == 0 || x == width - 1 || y == 21
          strip.dot(x, y, edge ? 4 : 16)
        }
      }
      strip.leading(text, 7, 6, 9)
      let cells = (0..<22).flatMap { row -> ArraySlice<UInt8> in
        let start = row * Instrument.width
        return strip.pixels[start..<(start + width)]
      }
      return Image(decorative: Instrument.bitmap(cells, width: width), scale: 2)
        .interpolation(.none).accessibilityLabel(text)
    }
  }

  var body: some View {
    let width = min(336, Instrument.width(text) + 15)
    let x = min(canvas - 12 - CGFloat(width) * 1.5, max(12, anchor.minX))
    let below = anchor.maxY + 3
    let y = below + 33 <= viewport ? below : max(0, anchor.minY - 36)
    return Label(text: text, width: width).equatable()
      .fixedSize().offset(x: x, y: y)
      .allowsHitTesting(false)
      .transaction { $0.animation = nil }
  }
}

private struct LiveMetricHints: View {
  let calorieHint:String?
  let screen:ScreenTimeline?
  @State private var inspection:(side:Int,column:Int)?
  let extra: [Int]
  let height: CGFloat
  let active: Bool
  @State private var selected: String?

  private struct Zone: Identifiable {
    let id: String
    let rect: CGRect
    let chart: CGFloat
    init(_ name: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, chart: Int = 0) {
      id = name
      rect = CGRect(x: CGFloat(x) * 1.5, y: CGFloat(y - Instrument.headerHeight) * 1.5,
                    width: CGFloat(w) * 1.5, height: CGFloat(h) * 1.5)
      self.chart = CGFloat(chart) * 1.5
    }
  }

  private var zones: [Zone] {
    var result = (0..<6).map { i in
      Zone(Instrument.liveLabel(i), i < 3 ? Instrument.homeLeft : Instrument.homeRight,
           76 + (i % 3) * 78, i < 3 ? 85 : 82, 50, chart: 20)
    }
    if screen != nil {
      result.append(Zone("屏幕使用",Instrument.homeLeft,Instrument.screenLabelY,92,46,chart:13))
      result.append(Zone("连续工作",Instrument.homeRight,Instrument.screenLabelY,92,46,chart:13))
    }
    for (r, group) in [Instrument.totals, extra].enumerated() where !group.isEmpty {
      let pitch = (Instrument.homeWidth-28) / group.count
      for (col, i) in group.enumerated() {
        result.append(Zone(Instrument.labels[i], 14 + col * pitch, Instrument.screenTop + (screen != nil ? Instrument.screenRows:0) + r * Instrument.homeRow, pitch, Instrument.homeRow))
      }
    }
    return result
  }

  var body: some View {
    let regions = zones
    ZStack(alignment: .topLeading) {
      ForEach(regions) { item in
        Color.clear.frame(width: item.rect.width, height: item.rect.height)
          .contentShape(Rectangle())
          .onHover { inside in
            if inside && active { inspection=nil;selected = item.id }
            else if selected == item.id { selected = nil }
          }
          .accessibilityHidden(true)
          .offset(x: item.rect.minX, y: item.rect.minY)
      }
      if screen != nil {
        ForEach(0..<2,id: \.self) {side in
          let edge=side==0 ? Instrument.homeLeft:Instrument.homeRight
          Color.clear.frame(width:CGFloat(TrendGrid.count)*1.5,height:19.5)
            .contentShape(Rectangle())
            .onContinuousHover {phase in
              if case let .active(point)=phase, active {
                selected=nil
                let column=Int(point.x/1.5)
                if inspection?.side != side || inspection?.column != column {inspection=(side,column)}
              }else if inspection?.side==side {inspection=nil}
            }.accessibilityHidden(true)
            .offset(x:CGFloat(edge)*1.5,y:CGFloat(Instrument.screenLabelY+46-Instrument.headerHeight)*1.5)
        }
      }
    }
    .frame(width: CGFloat(Instrument.homeWidth)*1.5, height: height, alignment: .topLeading)
    .overlay(alignment: .topLeading) {
      if active,let cursor=inspection,let screen,
         let label=(cursor.side==0 ? screen.day:screen.hour).caption(cursor.column) {
        let x=cursor.side==0 ? Instrument.homeLeft:Instrument.homeRight
        let y=Instrument.screenLabelY+46-Instrument.headerHeight
        let rect=CGRect(x:CGFloat(x)*1.5,y:CGFloat(y)*1.5,width:123,height:19.5)
        MetricHintBubble(text:label,anchor:rect,viewport:height,canvas:CGFloat(Instrument.homeWidth)*1.5)
      } else if active, let item = regions.first(where: { $0.id == selected }) {
        let anchor = CGRect(x: item.rect.minX, y: item.rect.minY,
                            width: item.rect.width, height: item.rect.height + item.chart)
        let note=item.id=="消耗热量" ? calorieHint:nil
        MetricHintBubble(text: note ?? Instrument.metricExplanation(item.id), anchor: anchor, viewport: height,canvas:CGFloat(Instrument.homeWidth)*1.5)
      }
    }
    .onChange(of: active) { _, visible in if !visible { selected = nil;inspection=nil } }
    .onChange(of: extra) { _, _ in selected = nil }
  }
}

// Height is deliberately excluded from bitmap identity. Resizing a
// viewport, dragging the divider or updating hover feedback reuses the
// existing image as long as its actual cells and width are unchanged.
private struct PanelRaster:View,Equatable {
  let cells:ArraySlice<UInt8>
  let columns:Int
  var body:some View {
    Image(decorative:Instrument.bitmap(Array(cells),width:columns),scale:2)
      .interpolation(.none)
  }
}

private struct BoardScrollOrigin: PreferenceKey {
  static let defaultValue: CGFloat = 0
  static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

// Keep pointer tracking and scroll offsets below the rasterization boundary.
// The bitmap is rebuilt only when BoardFace receives a new board.
private struct BoardViewport: View {
  let board: YesterdayBoard
  let rail: EquatableView<PanelRaster>
  let chart: EquatableView<PanelRaster>
  let contentHeight: CGFloat
  let viewport: CGFloat
  let active: Bool
  let warning: String?
  @State private var pointer: CGPoint?
  @State private var origin: CGFloat = 0
  @Namespace private var scrollSpace

  private var cell: (x: Int, y: Int)? {
    guard active, let point = pointer, point.y >= 0, point.y < viewport else { return nil }
    let y = point.y - origin
    guard y >= 0, y < contentHeight else { return nil }
    return (Int(floor(point.x / 1.5)), Int(floor(y / 1.5)) + 64)
  }

  private var hit: String? { cell.flatMap { board.hit(x: $0.x, y: $0.y) } }

  @ViewBuilder private var content: some View {
    if contentHeight > viewport {
      ScrollView(.vertical, showsIndicators: false) {
        chart.background {
          GeometryReader { proxy in
            Color.clear.preference(
              key: BoardScrollOrigin.self, value: proxy.frame(in: .named(scrollSpace)).minY)
          }
        }
      }
      .coordinateSpace(name: scrollSpace)
      .onPreferenceChange(BoardScrollOrigin.self) { origin = $0 }
    } else {
      chart
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      rail.overlay(alignment: .topLeading) {
        let reading = hit
        if reading==nil,warning==nil,!board.sleepLines.isEmpty {
          ReadingStrip(lines:board.sleepLines,running:active,color:ChatInk.accent)
            .frame(width:CGFloat(board.panel.columns-28)*1.5,height:39)
            .offset(x:21)
        }
        if active, let line = reading.map({ warning == nil ? $0 : "旧记录 " + $0 }) ?? warning {
          YesterdayBoard.readout(line,columns:board.panel.columns).image
            .frame(width: reading == nil ? 180 : CGFloat(board.panel.columns-76)*1.5, height: 36, alignment: .leading).clipped()
            .accessibilityLabel(line)
            .allowsHitTesting(false).offset(y: 1.5)
        }
      }
      content.frame(width: CGFloat(board.panel.columns)*1.5, height: viewport, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
          if let cell, let hint = board.hint(x: cell.x, y: cell.y) {
            let anchor = CGRect(
              x: CGFloat(hint.x) * 1.5, y: CGFloat(hint.y - 64) * 1.5 + origin,
              width: CGFloat(hint.w) * 1.5, height: CGFloat(hint.h) * 1.5)
            MetricHintBubble(text: hint.text, anchor: anchor, viewport: viewport,canvas:CGFloat(board.panel.columns)*1.5)
          }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
          switch phase {
          case .active(let p): if active { pointer = p }
          case .ended: pointer = nil
          }
        }
    }
    .onChange(of: active) { _, visible in if !visible { pointer = nil } }
    .onChange(of: viewport) { _, height in if height >= contentHeight { origin = 0 } }
  }
}

private struct BoardFace: View, Equatable {
  let board: YesterdayBoard
  let revision: UUID
  let active: Bool
  let warning: String?
  let height: CGFloat
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.revision == rhs.revision && lhs.active == rhs.active && lhs.warning == rhs.warning
      && lhs.height == rhs.height
  }
  var body: some View {
    let rows = board.panel.pixels.count / board.panel.columns - YesterdayBoard.footerHeight
    func image(_ range: Range<Int>) -> EquatableView<PanelRaster> {
      let cells=board.panel.pixels[(range.lowerBound*board.panel.columns)..<(range.upperBound*board.panel.columns)]
      return PanelRaster(cells:cells,columns:board.panel.columns).equatable()
    }
    let railHeight = CGFloat(64 - Instrument.headerHeight) * 1.5
    return BoardViewport(
      board: board, rail: image(Instrument.headerHeight..<64), chart: image(64..<rows),
      contentHeight: CGFloat(rows - 64) * 1.5, viewport: max(1, height - railHeight),
      active: active, warning: warning)
      .accessibilityElement(children: .contain).accessibilityLabel(board.words.joined(separator: "，"))
  }
}

private struct ReviewScope: Equatable {
  let rejected:Set<String>
  let sleep:[String:SleepWindow]
  let device: String?
  let connected: Bool
  let link: Date?
  let window: ReviewWindow
  let generation: UUID
  let maintaining: Bool
}

private struct NeedRequest:Equatable {
  let device:String?
  let window:ReviewWindow
  let revision:UUID
  let active:Bool
  let transferring:Bool
  let slot:Int
}

private struct ReviewRequest: Equatable {
  let scope: ReviewScope
  let active: Bool
  let transferring: Bool
  let morningMinute: Int?
  let fileRevision:Int
  let extra: [Int]
}

private struct ReviewSnapshot {
  let scope: ReviewScope
  let board: YesterdayBoard?
  let warning: String?
  let waitingForSleep:Bool
  let revision = UUID()
}

@MainActor private struct BandAlarmControls: View {
  @ObservedObject var band: WatchBluetooth
  @State private var editing = false
  @State private var original: BandAlarm?
  @State private var deleting: BandAlarm?
  @State private var hour = 7
  @State private var minute = 0
  @State private var smart = false
  @State private var schedule: BandAlarmRepeat = .once

  private var minutes: Int { hour * 60 + minute }
  private var busy: Bool { band.alarmBusy || band.isTransferringFiles || !band.isConnected }
  private func canChange(_ alarm: BandAlarm) -> Bool {
    !busy && band.alarmsLoaded && alarm.editable && band.bandAlarms.contains(alarm)
  }
  private var canSave: Bool {
    guard !busy, band.alarmsLoaded else { return false }
    guard let original else { return true }
    return canChange(original) && (minutes != original.minutes || smart != original.smart || schedule != original.schedule)
  }

  private func clock(_ value: Int) -> String {
    String(format: "%02d:%02d", value / 60, value % 60)
  }

  private func edit(_ alarm: BandAlarm?) {
    original = alarm
    let value = alarm?.minutes ?? 7 * 60
    hour = value / 60
    minute = value % 60
    smart = alarm?.smart ?? false
    schedule = alarm?.schedule ?? .once
    editing = true
  }

  private func row(_ alarm: BandAlarm) -> some View {
    HStack(spacing: 8) {
      Text(clock(alarm.minutes)).font(.system(size: 16, weight: .semibold, design: .monospaced))
      Toggle(alarm.enabled ? "已启用" : "已关闭", isOn: Binding(
        get: { alarm.enabled },
        set: { enabled in
          guard canChange(alarm), enabled != alarm.enabled else { return }
          band.setAlarmEnabled(alarm, enabled: enabled)
        }))
        .toggleStyle(.switch).fixedSize().disabled(!canChange(alarm))
        .foregroundStyle(alarm.enabled ? Color.mint : Color.secondary)
        .accessibilityLabel(clock(alarm.minutes) + " 闹钟")
        .help("切换后立即在手环上生效")
      Text(alarm.repeatLabel).lineLimit(1).help(alarm.schedule == .weekday ? "周一至周五" : alarm.repeatLabel)
      Spacer(minLength: 0)
      Text(alarm.smart ? "智能唤醒开" : "智能唤醒关")
        .foregroundStyle(alarm.smart ? Color.mint : Color.secondary).fixedSize()
      if alarm.editable {
        Button("修改") { edit(alarm) }
          .accessibilityLabel("修改 " + clock(alarm.minutes) + " 的闹钟")
        Button("删除") { deleting = alarm }
          .accessibilityLabel("删除 " + clock(alarm.minutes) + " 的闹钟")
      } else {
        Text("只读").foregroundStyle(.secondary).frame(width: 46)
      }
    }
    .font(.system(size: 13))
  }

  private func timePicker(_ label: String, _ value: Binding<Int>, count: Int) -> some View {
    Picker(label, selection: value) {
      ForEach(0..<count, id: \.self) { i in
        Text(String(format: "%02d", i)).tag(i)
      }
    }.labelsHidden().pickerStyle(.menu).frame(width: 58).accessibilityLabel(label)
  }

  private var editor: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text(original.map { "修改 " + clock($0.minutes) + " 闹钟" } ?? "添加闹钟")
          .foregroundStyle(.mint)
        Spacer()
        Text(original == nil ? "点「保存」创建闹钟，手环立即生效" : "保存后立即在手环上生效")
          .font(.system(size: 12)).foregroundStyle(.secondary)
      }
      HStack(spacing: 6) {
        timePicker("小时", $hour, count: 24)
        Text(":")
        timePicker("分钟", $minute, count: 60)
        Picker("重复", selection: $schedule) {
          ForEach(BandAlarmRepeat.allCases) { setting in
            Text(setting.label).tag(setting)
          }
        }.labelsHidden().pickerStyle(.menu).frame(width:90)
          .accessibilityLabel("重复").help("工作日为周一至周五")
        Toggle("智能唤醒", isOn: $smart).toggleStyle(.checkbox).padding(.leading, 8)
          .help("手环可在预定时间前 30 分钟内根据睡眠状态提前唤醒你")
        Spacer(minLength: 0)
        Button("取消") { editing = false }
        Button("保存") {
          guard editing, canSave else { return }
          editing = false
          band.saveBandAlarm(original, minutes: minutes, smart: smart, schedule: schedule)
        }.buttonStyle(.borderedProminent).disabled(!canSave)
      }.font(.system(size: 13))
      if smart {
        Text("智能唤醒时段 " + clock((minutes + 1440 - 30) % 1440) + " 至 " + clock(minutes))
          .font(.system(size: 12)).monospacedDigit().foregroundStyle(.mint)
      }
    }
  }

  private func confirmDeletion(_ alarm: BandAlarm) -> some View {
    VStack(alignment: .leading, spacing: 7) {
      Text("从手环删除 " + clock(alarm.minutes) + " 的闹钟？删除后无法撤销。")
        .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
      HStack {
        Button("确认删除", role: .destructive) {
          guard deleting == alarm, canChange(alarm) else { return }
          deleting = nil
          band.deleteBandAlarm(alarm)
        }.disabled(!canChange(alarm))
        Button("取消") { deleting = nil }
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if let deleting, band.alarmsLoaded {
        confirmDeletion(deleting)
      } else if editing && band.alarmsLoaded {
        editor
      } else {
        HStack(spacing: 9) {
          Text("手环闹钟").foregroundStyle(.mint)
          Button("读取") { band.readBandAlarms() }
          if band.alarmsLoaded {
            Button("添加闹钟") { edit(nil) }
          }
          Spacer(minLength: 0)
          if band.alarmBusy { ProgressView().controlSize(.small) }
        }
        .disabled(busy)
        if !band.alarmMessage.isEmpty {
          Text(band.alarmMessage).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        if band.alarmsLoaded {
          ForEach(band.bandAlarms) { alarm in row(alarm).disabled(busy) }
        }
      }
    }
    .controlSize(.small)
    .padding(.vertical, 7).padding(.horizontal, 10)
    .background(Color.mint.opacity(0.055))
    .overlay(Rectangle().stroke(Color.mint.opacity(0.23)))
    .onChange(of: band.alarmsLoaded) { _, loaded in
      if !loaded { original = nil; deleting = nil; editing = false }
    }
  }
}

@MainActor struct CRTPanel: View {
  @ObservedObject var model: AppModel
  @ObservedObject private var band: WatchBluetooth
  @ObservedObject private var updater: PulseUpdater
  @StateObject private var chat = ConversationModel()
  @ObservedObject private var profileSources=ProfileSources.shared
  @State private var chatOpen = false
  @State private var target:(NeedRequest,Int?)?
  @State private var needRefresh=false
  @State private var preferredChatHeight:CGFloat
  @State private var dragOrigin:CGFloat?
  private static let heightKey="conversationHeight"
  @State private var unseen = false
  private let dashboardWidth=CGFloat(Instrument.homeWidth)*1.5
  @State private var pinned = false
  let onPin:(Bool)->Void
  let onDismiss: () -> Void
  let onSize: (CGSize) -> Void
  @State private var tab: Int
  @State private var disconnected = false
  @State private var mode = InstrumentDemo.resting

  @State private var demoStep: Date?
  @State private var yesterday = false
  @State private var healthOpen = false
  @State private var breathOpen = false
  @State private var breathStart:BreathPlan?
  @State private var snapshot: ReviewSnapshot?
  @State private var demoRevision = UUID()
  @State private var now = Date()
  @GestureState private var sliding: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  init(
    model: AppModel, onDismiss: @escaping () -> Void, onSize: @escaping (CGSize) -> Void = { _ in }, onPin:@escaping (Bool)->Void = {_ in}
  ) {
    self.model = model
    band = model.bluetooth
    updater = model.updater
    self.onDismiss = onDismiss
    self.onSize = onSize
    self.onPin = onPin
    let stored=(AppPreferences.shared.object(forKey:Self.heightKey) as? NSNumber)?.doubleValue
    let height=model.preview ? ConversationLayout.initial:CGFloat(stored ?? Double(ConversationLayout.initial))
    _preferredChatHeight=State(initialValue:height)
    _tab = State(initialValue: !model.preview && !model.bluetooth.hasSavedWatch ? 2 : -1)
    if model.preview && PulseRuntime.isDevelopmentBuild {
      let args=CommandLine.arguments
      let conversations=["conversation","report","expanded","long","verbose","note","retry","search","habit"]
      _chatOpen=State(initialValue:conversations.contains{args.contains("--"+$0+"-showcase")})
      if args.contains("--expanded-showcase") {_preferredChatHeight=State(initialValue:510)}
      if args.contains("--small-chat-showcase") {_preferredChatHeight=State(initialValue:216)}
      _yesterday=State(initialValue:args.contains("--history-showcase"))
      _healthOpen=State(initialValue:args.contains("--profile-showcase"))
      _breathOpen=State(initialValue:["breath","breath-run","breath-pause","breath-result"].contains{args.contains("--"+$0+"-showcase")})
      _disconnected=State(initialValue:args.contains("--offline-showcase"))
      _mode=State(initialValue:args.contains("--active-showcase") ? .moving : args.contains("--missing-showcase") ? .missing : args.contains("--change-showcase") ? .change : .resting)
      if args.contains("--link-showcase") {_tab=State(initialValue:2)}
    }
  }

  private var linked: Bool { model.preview ? !disconnected : band.isConnected }
  private var date: ReviewWindow {
    model.preview ? DayReview.example.window : ReviewWindow(yesterdayOf: now)
  }
  private var reviewScope: ReviewScope {
    ReviewScope(
      rejected: chat.scope==band.reviewArchiveID ? chat.facts.dismissedSleep ?? []:[],
      sleep: chat.scope==band.reviewArchiveID ? chat.facts.sleep ?? [:]:[:],
      device: model.preview ? nil : band.reviewArchiveID,
      connected: band.isConnected, link: band.connectedSince,
      window: ReviewWindow(yesterdayOf: Date()), generation: model.localHistoryGeneration,
      maintaining: model.isClearingReadingHistory || model.isMaintainingLocalStorage)
  }
  private var request: ReviewRequest {
    let active = yesterday && !breathOpen && model.menuPresented && !model.preview
    // While the board stays open, refresh only when an actual new minute of
    // morning energy arrives. A redraw or a keep-alive must not read 57 days.
    var minute: Int?
    if active, let at = model.energyReading(at:Date())?.stamp,
       Calendar.current.isDateInToday(at), Calendar.current.component(.hour,from:at) < 12 {
      minute = Int(at.timeIntervalSince1970 / 60)
    }
    return ReviewRequest(
      scope: reviewScope, active: active,
      transferring: band.isTransferringFiles, morningMinute: minute, fileRevision:model.bandFileRevision, extra: extra)
  }
  private var needRequest:NeedRequest {
    let use=reviewScope
    return NeedRequest(device:use.device,window:use.window,revision:use.generation,
                       active:model.menuPresented && !model.preview && !use.maintaining,
                       transferring:band.isTransferringFiles,slot:Int(now.timeIntervalSince1970/900))
  }
  private func refreshTarget(_ key:NeedRequest) async {
    guard key.active,!key.transferring,let device=key.device,needRefresh || target?.0 != key else{return}
    let root=AppPaths.root,stamp=Date(),zone=key.window.zone
    let worker=Task.detached(priority:.utility) { () -> Int? in
      // Only today's local FIT data. No journal scan, connection, phone
      // sync or inference request is needed to open the suggestion strip.
      guard let id=UInt32(device),id>0,String(id)==device else{return nil}
      let base=root.resolvingSymlinksInPath()
      let path=base.appendingPathComponent("CIRQA").appendingPathComponent(device).appendingPathComponent("FIT")
      guard path.standardizedFileURL.path==path.resolvingSymlinksInPath().standardizedFileURL.path else{return nil}
      var book=ReviewArchive(now:stamp,zone:zone,only:ReviewWindow(containing:stamp,timeZone:zone))
      do {try book.readFIT(path)} catch {return nil}
      return DailyGuidance.tonight(book)
    }
    let result=await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
    if !Task.isCancelled,key==needRequest {target=(key,result);needRefresh=false}
  }
  private var suggestions:[String] {
    guard !chatOpen else{return []}
    let key=needRequest
    var minutes:Int?
    if model.preview {minutes=480}
    else if let (prior,value)=target,prior.device==key.device,prior.window==key.window,
            prior.revision==key.revision,key.active {minutes=value}
    let lines=DailyGuidance.lines(target:minutes,screen:screenUse,energy:live(4))
    guard linked,!yesterday,!healthOpen,!breathOpen,!model.preview,band.batteryCharging != true,
          let since=band.connectedSince,let owner=band.bandArchiveID,owner==band.pairedBandID else{return lines}
    func series(_ kind:MetricKind)->[(Date,Double)] {
      var source=model.history[kind] ?? []
      if let current=model.metrics[kind] {source.append(current)}
      let cached=model.panelTrail.points(kind.rawValue,device:owner)
        .filter{$0.date>=since && now.timeIntervalSince($0.date)<=240}
        .map{($0.date,$0.value)}
      return cached+source.suffix(300).compactMap{ pt in
        guard pt.origin == .watch,pt.timestampIsMeasurement != false,pt.timestamp>=since else{return nil}
        return (pt.timestamp,pt.value)
      }
    }
    if BreathPlan.offer(stress:series(.stress),steps:series(.steps),at:now) {
      return ["压力这几分钟偏高，可以试试呼吸训练里的快速放松"]+lines
    }
    return lines
  }
  private var projection: YesterdayBoard? {
    // Gate rendering synchronously, even before the replacement task has started.
    guard let snapshot, snapshot.scope == reviewScope else { return nil }
    return snapshot.board
  }

  private func load(_ key: ReviewRequest) async {
    guard !Task.isCancelled, key == request else { return }
    let scope = key.scope
    if let snapshot, snapshot.scope != scope { self.snapshot = nil }
    guard key.active, let device = scope.device, !scope.maintaining else { return }
    // Keep the completed view while files are still arriving. Re-read at completion.
    if key.transferring && snapshot?.board != nil { return }
    let root = AppPaths.root
    let stamp = Date()
    let work = Task.detached(priority: .userInitiated) {
      var archive = try ReviewArchive.load(
        root: root, device: device, now: stamp, zone: scope.window.zone, lookback: 57)
      archive.confirmedSleep=scope.sleep
      archive.dismissedSleep=scope.rejected
      try Task.checkCancellation()
      var warning: String?
      if archive.failedFiles > 0 || archive.invalidRows {
        warning = "部分文件未读入"
      } else if archive.days.isEmpty && archive.fitness.isEmpty {
        warning = "暂无本机记录"
      } else if !archive.yesterday.hasData {
        warning = "昨日缺测"
      }
      return (YesterdayBoard(archive, extra: key.extra, notice: warning,wide:true),archive.today.needsSleepFile)
    }
    let result = await withTaskCancellationHandler(
      operation: { await work.result }, onCancel: { work.cancel() })
    guard !Task.isCancelled, request == key else { return }
    switch result {
    case .success(let (board,waiting)):
      snapshot = ReviewSnapshot(scope: scope, board: board, warning: nil,waitingForSleep:waiting)
    case .failure:
      let old = projection
      snapshot = ReviewSnapshot(
        scope: scope, board: old, warning: old == nil ? "无法打开本机历史" : "刷新失败，显示旧记录",waitingForSleep:false)
    }
  }

  private func reading(_ k: MetricKind) -> MetricSample? {
    let t = Date()
    guard linked, let start = band.connectedSince, let p = model.metrics[k],
      p.origin == .watch, p.timestampIsMeasurement != false, p.value.isFinite,
      p.timestamp >= start, p.timestamp <= t,
      (k.rawValue == "intensityMinutes" || t.timeIntervalSince(p.timestamp) <= k.definition.freshness),
      model.display(k) != "—"
    else { return nil }
    if (k.rawValue == "intensityMinutes" || (Instrument.ids.firstIndex(of: k.rawValue) ?? -1) >= 6),
      !Calendar.current.isDate(p.timestamp, inSameDayAs: t)
    {
      return nil
    }
    return p
  }
  private func live(_ i: Int) -> Double? {
    guard linked else { return nil }
    if model.preview { return i < mode.values.count ? Double(mode.values[i]) : nil }
    guard let k = MetricKind(rawValue: Instrument.ids[i]) else { return nil }
    if k == .bodyBattery {return model.energyReading(at:Date())?.value}
    if i == 8 {
      let total = MetricKind(rawValue: "intensityMinutes").flatMap { reading($0)?.value }
      return Instrument.vigorousMinutes(separate: reading(k)?.value, combined: total)
    }
    return reading(k)?.value
  }
  private var step:StepFeedback {
    guard !model.preview, band.isConnected, !model.isClearingReadingHistory,
          model.bandMotion.belongs(to:band.bandArchiveID,since:band.connectedSince)
    else {return StepFeedback()}
    return model.bandMotion
  }
  private var battery: Int? {
    if model.preview { return mode.battery }
    guard let v = reading(.watchBattery)?.value, (0...100).contains(v) else { return nil }
    return Int(v)
  }
  private var extra: [Int] {
    if model.preview { return [] }
    return Instrument.optionalMetrics.filter { i in
      guard let k = MetricKind(rawValue: Instrument.ids[i]) else { return false }
      return band.availableMetrics.contains(k) || reading(k) != nil
    }
  }
  private func buckets(_ i: Int, _ end: Date) -> [Int: DayReview.Reading] {
    let id = Instrument.ids[i]
    guard let kind = MetricKind(rawValue: id), let device = band.reviewArchiveID else { return [:] }
    let grid = TrendGrid(end)
    var bins = [Int: DayReview.Reading]()
    func add(_ item: DayReview.Reading) {
      guard item.value.isFinite, let col = grid.column(item.date) else { return }
      if let old = bins[col], !item.supersedes(old) { return }
      bins[col] = item
    }
    if model.watchUnitID == device {
      for p in model.recoveredSamples(for: kind, from: grid.start, through: end) {
        add(.init(date: p.date, value: p.value, recovered: true))
      }
    }
    for p in model.panelTrail.points(id, device: device) { add(p) }
    if let since = band.connectedSince, band.bandArchiveID == device {
      for p in model.history[kind] ?? []
      where p.origin == .watch && p.timestamp >= since && p.timestampIsMeasurement != false {
        add(.init(date: p.timestamp, value: p.value, recovered: false))
      }
    }
    return bins
  }
  private func samples(_ i: Int, _ t: Date) -> [Int: Double] {
    model.preview ? mode.plot(i) : buckets(i, t).mapValues(\.value)
  }
  private var hasUpdate: Bool { !model.preview && updater.installable }
  private var showScreen:Bool {
    model.preview || (chat.scope != nil && chat.scope==ConversationModel.identity(model) && chat.facts.mac)
  }
  private var dashboardHeight:CGFloat {
    CGFloat(Instrument.homeFooterY+(extra.isEmpty ? 0:Instrument.homeRow)+(showScreen ? Instrument.screenRows:0))*1.5
  }
  private var availableWidth:CGFloat {
    if model.preview && PulseRuntime.isDevelopmentBuild && CommandLine.arguments.contains("--render-preview") {
      return CommandLine.arguments.contains("--compact-showcase") ? 1000:1400
    }
    return max(480,(NSScreen.main?.visibleFrame.width ?? 1280)-32)
  }
  private var availableHeight: CGFloat {
    if model.preview && PulseRuntime.isDevelopmentBuild && CommandLine.arguments.contains("--render-preview") {
      return CommandLine.arguments.contains("--compact-showcase") ? 692 : 860
    }
    return max(460, (NSScreen.main?.visibleFrame.height ?? 850) - 36)
  }
  private var drawerHeight:CGFloat {
    guard tab>=0 && !healthOpen else{return 0}
    let expanded=tab==2 && linked && !model.preview
    let requested:CGFloat = expanded ? 210:144
    return min(requested,max(116,availableHeight-ConversationLayout.divider-166-(chatOpen ? ConversationLayout.minimum:0)))
  }
  private var layout:ConversationLayout {
    ConversationLayout(board:dashboardHeight,drawer:drawerHeight,
      available:drawerHeight>0 ? max(534,availableHeight):availableHeight,open:chatOpen,preferred:preferredChatHeight)
  }
  private var pageHeight:CGFloat {
    let top=layout.top
    guard yesterday else{return top-54}
    // Keep the last visible metric whole without moving the chat rail.
    let board=model.preview ? YesterdayBoard.desktop:projection
    return (board?.visibleHeight(available:top) ?? (top-PanelSpace.edge))-54
  }
  private var homeContentHeight:CGFloat {dashboardHeight-54}
  private var streamLabel: String? {
    guard !model.preview else { return nil }
    switch band.dataState {
    case .waiting: return "等数据"
    case .opening: return "连接中"
    case .quiet: return "已暂停"
    case .retrying: return "重连中"
    case .receiving, .offline: return nil
    }
  }
  private func header() -> some View {
    var grid = Instrument(36,columns:Instrument.homeWidth)
    grid.header(
      connected: linked, demo: model.preview, battery: battery,
      charging: !model.preview && band.batteryCharging == true, pending: streamLabel)
    let dx=Instrument.homeWidth-Instrument.width
    let power = (linked ? battery : nil).map { "，电量 \($0)%" } ?? ""
    return ZStack(alignment: .topLeading) {
      grid.image.accessibilityLabel((model.preview ? (linked ? "CIRQA 已连接" : "CIRQA 已断开") : band.dataStatus) + power)
      if !breathOpen {hit("手环连接", 273+dx, 0, 37, 35) { choose(2) }}
      hit("收回菜单栏",311+dx,0,39,35) {onDismiss()}
    }.frame(width: dashboardWidth, height: 54)
  }
  private func section(_ grid: Instrument) -> some View {
    let a = Instrument.headerHeight * grid.columns
    let b = grid.pixels.count - 37 * grid.columns
    return PanelRaster(cells:grid.pixels[a..<b],columns:grid.columns).equatable()
  }
  private func bodyBatteryTime(_ now:Date) -> String? {
    guard let sample=model.energyReading(at:now),sample.showTime else{return nil}
    return sample.stamp.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute(.twoDigits).locale(Locale(identifier:"en_GB")))
  }
  private var currentWeather:ProfileWeather? {
    guard model.preview || (chat.scope != nil && chat.scope==band.reviewArchiveID) else{return nil}
    let t=model.preview ? InstrumentDemo.time:now
    let zone=model.preview ? InstrumentDemo.zone:.current
    return chat.facts.visibleWeather(ProfileFacts.key(t,zone:zone),now:t,zone:zone)
  }
  private func todayFace() -> some View {
    let t = Date()
    var grid = Instrument(Int(dashboardHeight/1.5)+37,columns:Instrument.homeWidth)
    let values = Instrument.ids.indices.map { i -> String in
      guard let v = live(i) else { return "" }
      return String(format: i == 1 ? "%.1f" : "%.0f", locale: Locale(identifier: "en_US_POSIX"), v)
    }
    let variability = model.preview ? mode.variability : model.liveVariability(at: t)
    grid.panel(
      values: values, plots: (0..<6).map { $0 == 2 ? [:] : samples($0, t) }, connected: linked,
      demo: model.preview,
      tab: tab, variability: variability, extra: extra, battery: battery, batteryTime: bodyBatteryTime(t), date: date,
      mode: model.preview ? mode.label : nil, update: hasUpdate,screen:screenUse,compactBody:compactBody,weather:currentWeather)
    let spoken = (Instrument.visible + extra).filter { !values[$0].isEmpty }.map {
      ($0==0 ? Instrument.liveLabel($0):Instrument.labels[$0]) + values[$0] + Instrument.units[$0]
    }
    let details =
      (linked ? variability.spoken + "，" : "手环已断开，") + spoken.joined(separator: "，")
    let mac=screenUse.map{"，今天屏幕使用约 "+ProfileDay.duration($0.total)+"，连续工作 "+ProfileDay.duration($0.continuous)} ?? ""
    return section(grid).accessibilityLabel(details+mac+(currentWeather.map{"，"+$0.compact} ?? ""))
  }
  @ViewBuilder
  private func reviewFace() -> some View {
    let active = yesterday && model.menuPresented
    if model.preview {
      BoardFace(board: YesterdayBoard.desktop, revision: demoRevision, active: active, warning: nil, height: pageHeight)
        .equatable()
    } else if let snapshot, let projection {
      BoardFace(board: projection, revision: snapshot.revision, active: active, warning: snapshot.warning, height: pageHeight)
        .equatable()
    } else {
      let scope = reviewScope
      let info = snapshot?.scope == scope ? snapshot?.warning : nil
      let note = scope.maintaining ? "本机记录整理中" :
        scope.device == nil ? (band.isConnected ? "等待手环回应" : "请先连接手环") : info ?? "读取中…"
      PanelNotes.render(PanelNotes.rows(note)).image.accessibilityLabel(note).offset(y: 60)
    }
  }
  private func hit(
    _ title: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int, _ action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      Color.clear.frame(width: CGFloat(w) * 1.5, height: CGFloat(h) * 1.5).contentShape(Rectangle())
    }
    .buttonStyle(.plain).accessibilityLabel(title).help(title)
    .offset(x: CGFloat(x) * 1.5, y: CGFloat(y) * 1.5)
  }
  private func changeDay(_ back: Bool) {
    guard back != yesterday else { return }
    tab = -1
    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) { yesterday = back }
  }
  // Use the existing small scan on a short monitor, based on the screen
  // rather than the mouse position so the body never jumps during a drag.
  private var compactBody:Bool {showScreen && chatOpen && availableHeight<795}
  private var largeBody:Bool {showScreen && !compactBody}
  private var figureBox:CGRect {
    let w=CGFloat(ScanBody.width(largeBody))*1.5
    return CGRect(x:(dashboardWidth-w)/2,y:CGFloat(Instrument.homeFigureY-Instrument.headerHeight)*1.5,
                  width:w,height:CGFloat(ScanBody.height(largeBody))*1.5)
  }
  private func canSlide(_ value: DragGesture.Value) -> Bool {
    if !yesterday && figureBox.contains(value.startLocation) {return false}
    return abs(value.translation.width) > abs(value.translation.height) * 1.4
  }
  private var swipe: some Gesture {
    DragGesture(minimumDistance: 10)
      .updating($sliding) { value, shift, _ in
        if canSlide(value) {
          let dx = value.translation.width
          shift = min(dashboardWidth, max(-dashboardWidth, dx * (yesterday == (dx < 0) ? 1 : 0.09)))
        }
      }.onEnded { value in
        if canSlide(value) && abs(value.translation.width) > 48 {
          changeDay(value.translation.width > 0)
        }
      }
  }

  private func changeDemo() {
    guard model.preview else { return }
    let next =
      InstrumentDemo(rawValue: (mode.rawValue + 1) % InstrumentDemo.allCases.count) ?? .resting
    demoStep = linked && mode == .resting && next == .moving ? Date() : nil
    mode = next
    chat.activate(model,mode:next,online:linked)
  }
  private func explanation(_ i: Int) -> String {
    let units = ["次/分", "次/分", "毫秒", "%", "%", "%"]
    let bounds = Instrument.trendRanges[i]
    let trend = "最近15分钟，每约11秒落一个点。图上固定范围 \(bounds.lowerBound)–\(bounds.upperBound)\(units[i])，超出时贴边显示。"
    guard linked else { return "手环已断开。"+trend }
    if i == 4, let time=bodyBatteryTime(Date()) {
      return "手环在 " + time + " 发来这个电量。两次更新有时会隔半小时以上。"+trend
    }
    if i == 2 {
      let detail = model.preview ? "演示数据。" : model.liveVariability(at: Date()).statusText
      return detail + "\n" + trend
    }
    if live(i) == nil, let kind = MetricKind(rawValue: Instrument.ids[i]) {
      if let reason = model.metricNotes[kind] { return reason + "。"+trend }
      if let p = model.metrics[kind], p.origin == .watch, let since = band.connectedSince,
        p.timestamp >= since, now.timeIntervalSince(p.timestamp) > kind.definition.freshness {
        return "读数已超过" + String(Int(kind.definition.freshness)) + "秒，等待新数据。"+trend
      }
      return "本次连接暂未收到有效读数。"+trend
    }
    return trend
  }
  private var metricHelp: some View {
    ZStack(alignment: .topLeading) {
      ForEach(0..<6, id: \.self) { i in
        Color.clear.frame(width: 123, height: 30).contentShape(Rectangle())
          .help(explanation(i)).accessibilityHidden(true)
          .offset(x: CGFloat(i < 3 ? Instrument.homeLeft : Instrument.homeRight)*1.5, y: CGFloat(126 - Instrument.headerHeight + (i % 3) * 78) * 1.5)
      }
      LiveMetricHints(calorieHint:model.invalidCalorieHint, screen:screenUse,extra: extra, height: homeContentHeight, active: model.menuPresented && !yesterday)
    }.frame(width: dashboardWidth, height: homeContentHeight, alignment: .topLeading)
  }

  private var todayPane: some View {
    ZStack(alignment: .topLeading) {
      todayFace()
      Scanner(
        large:largeBody,active: model.menuPresented && !yesterday, heart: live(0), respiration: live(1),
        energy: live(4), stepped: step.flashedAt, handAt:model.preview ? demoStep : step.handAt,
        snapshot:model.preview && PulseRuntime.isDevelopmentBuild && CommandLine.arguments.contains("--render-preview")
      )
      .offset(x:figureBox.minX,y:figureBox.minY)
      metricHelp
      if hasUpdate { hit("可用更新", Instrument.homeWidth-58, 0, 58, 28) { choose(3) } }
      hit("呼吸训练",Instrument.homeWidth/2-76,Instrument.profileY(showScreen)-5-Instrument.headerHeight,74,21) {openBreath(nil)}
      hit("健康档案", Instrument.homeWidth/2+2,Instrument.profileY(showScreen)-5-Instrument.headerHeight,74,21) { tab = -1; healthOpen = true }
      if model.preview { hit("切换静息、活动、缺测和恢复波动", Instrument.homeWidth-114, 0, 114, 28) { changeDemo() } }
    }.frame(width: dashboardWidth, height: homeContentHeight, alignment: .topLeading)
  }
  private var reviewPane: some View {
    ZStack(alignment: .topLeading) {
      reviewFace()
    }.frame(width: dashboardWidth, height: pageHeight, alignment: .topLeading)
  }
  private var pages: some View {
    ZStack(alignment: .topLeading) {
      reviewPane.frame(width:dashboardWidth).offset(x: (yesterday ? 0 : -dashboardWidth) + sliding)
        .allowsHitTesting(yesterday).accessibilityHidden(!yesterday)
      ScrollView(.vertical) {
        todayPane
      }.frame(width:dashboardWidth,height:pageHeight)
        .scrollDisabled(pageHeight>=homeContentHeight)
        .offset(x: (yesterday ? dashboardWidth : 0) + sliding)
        .allowsHitTesting(!yesterday).accessibilityHidden(yesterday)
    }.frame(width: dashboardWidth, height: pageHeight).contentShape(Rectangle()).clipped()
      .simultaneousGesture(swipe)
      .background(PanelSwipe(move: changeDay))
  }

  private func choose(_ i: Int) {
    guard i==2 || (i==3 && !yesterday) else {return}
    healthOpen=false
    tab=tab==i ? -1:i
  }
  private var bar: some View {
    var grid = Instrument(25)
    grid.drawerBar(tab, demo:model.preview)
    return ZStack(alignment:.topLeading) {
      grid.image.accessibilityLabel(Instrument.headings[tab])
      hit("收起",295,0,57,25) {tab = -1}
    }.frame(width:528,height:37.5)
  }
  private var previewControls: some View {
    let text = tab == 2 ? (linked ? "CIRQA 已连接" : "CIRQA 已断开") : "Garman " + updater.displayVersion + " · 演示模式已停用更新"
    return ScrollView {
      VStack(spacing: 0) {
        if !text.isEmpty { PanelNotes.render(PanelNotes.rows(text)).image.accessibilityLabel(text) }
        if tab == 2 {
          let label = linked ? "断开手环" : "重新连接"
          Button {
            disconnected.toggle()
            demoStep = nil
            chat.activate(model,mode:mode,online:linked)
          } label: {
            PanelNotes.render(PanelNotes.rows(label)).image.contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityLabel(label)
        }
      }
    }
  }
  private var drawer: some View {
    VStack(alignment: .leading, spacing: 0) {
      bar
      if model.preview {
        previewControls
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) { controls }
            .padding(.horizontal, 22).frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.font(PanelType.body).tint(.mint)
  }
  @ViewBuilder private var controls: some View {
    if tab == 2 {
      HStack {
        Text(band.dataStatus).lineLimit(1)
        Spacer()
        if linked {
          if band.mayRetryLink(at:now) {
            Button("重试") { band.maintainLink(at: Date(), manual:true) }
          } else {
          Button(band.isTransferringFiles ? "同步中…" : "同步记录") { model.syncRecentActivity() }
            .disabled(band.alarmBusy || !band.canSyncFiles || model.hasActiveFileOperations || model.isMaintainingLocalStorage || model.isClearingReadingHistory)
            .help("通过蓝牙读取手环已保存的运动和监测文件")
          }
          Button("断开") { band.disconnect() }
        } else if band.dataState == .retrying {
          Button("取消重连") { band.disconnect() }
        } else {
          if band.hasSavedWatch { Button("重连") { band.reconnectSaved() } }
          Button("搜索") { band.beginPairing() }.disabled(band.isScanning || band.isConnecting)
        }
      }
      if linked {
        BandAlarmControls(band: band).id(band.connectedSince)
        if let power = band.batteryEstimatedHoursRemaining, battery != nil, power > 0, power < 65535
        {
          Text("剩余续航 " + String(power) + " h").foregroundStyle(.secondary)
        }
        if band.batteryCharging == true { Text("手环正在充电").foregroundStyle(.mint) }
        if !band.transferStatus.isEmpty {
          Text(band.mayRetryLink(at:now) ? "还没收到手环的数据，可点重试。" : band.transferStatus).foregroundStyle(.mint).lineLimit(2)
        }
      } else {
        Text(band.bluetoothStatus)
        ForEach(band.nearby.filter(\.offersGarmin)) { item in
          Button(item.name + " · 连接") { band.connect(item.id) }.disabled(band.isConnecting)
        }
      }
    } else if tab == 3 {
      Text("Garman " + updater.displayVersion + "  ·  " + updater.status)
      if let progress = updater.downloadProgress {
        ProgressView(value: progress)
        Button("取消") { updater.cancelDownload() }
      } else if updater.available && updater.installable {
        if model.hasActiveFileOperations {Text("正在处理手环记录，完成后即可更新。").foregroundStyle(.mint)}
        if chat.busy {Text("回答完成后即可更新。").foregroundStyle(.mint)}
        Button("确认下载并重启更新") { Task { await updater.installConfirmed() } }
          .disabled(updater.isInstalling || updater.isChecking || model.hasActiveFileOperations || chat.busy)
      } else {
        Button("重新检查") { Task { await updater.check() } }.disabled(
          updater.isChecking || updater.isInstalling)
      }
    }
  }
  private func resetScope() {
    chat.activate(model,mode:mode,online:linked)
  }
  private var screenUse:ScreenTimeline? {
    guard showScreen else{return nil}
    let stamp=model.preview ? InstrumentDemo.time:now
    let day=ProfileFacts.key(stamp,zone:model.preview ? InstrumentDemo.zone:.current)
    let sample=chat.facts.days[day] ?? ProfileDay()
    return ScreenTimeline(sample,at:stamp,zone:model.preview ? InstrumentDemo.zone:.current)
  }
  private var dashboard:some View {
    VStack(spacing:0) {
      header()
      if healthOpen {
        HealthProfileView(model:model,chat:chat,device:band.reviewArchiveID,
          syncing:band.isTransferringFiles,day:date,pin:{sticky in onPin(sticky || pinned)},
          close:{healthOpen=false})
          .id(model.localHistoryGeneration).id(band.reviewArchiveID)
          .frame(width:dashboardWidth,height:layout.top-54)
      } else {
        pages
        if yesterday {Color.clear.frame(height:max(0,layout.top-54-pageHeight)).accessibilityHidden(true)}
        if tab>=0 {drawer.frame(width:528,height:drawerHeight,alignment:.topLeading)}
      }
    }.frame(width:dashboardWidth,height:layout.top+drawerHeight,alignment:.top).clipped()
  }
  private var canvasSize:CGSize {
    CGSize(width:dashboardWidth,height:breathOpen ? 54+CGFloat(BreathDial.height)*1.5:layout.height)
  }
  private func openBreath(_ plan:BreathPlan?) {
    dragOrigin=nil;tab = -1;healthOpen=false;yesterday=false
    breathStart=plan;breathOpen=true
  }
  private func closeBreath() {
    breathOpen=false;breathStart=nil
  }
  private func resizeChat(_ translation:CGFloat,_ ended:Bool) {
    guard chatOpen else{return}
    let split=layout
    let initial=dragOrigin ?? split.chat
    if !ended && dragOrigin==nil {dragOrigin=initial}
    let scale=min(1,min(availableWidth/dashboardWidth,availableHeight/split.height))
    let height=split.dragging(from:initial,translation:translation/scale)
    if height != split.chat {preferredChatHeight=height}
    if ended {
      dragOrigin=nil
      if !model.preview,height != initial {
        AppPreferences.shared.set(Double(height),forKey:Self.heightKey)
      }
    }
  }
  private func panes(_ natural:CGSize)->some View {
    VStack(spacing:0) {
      if breathOpen {
        header()
        BreathPanel(model:model,band:band,online:linked,initial:breathStart,close:closeBreath)
      } else {
        dashboard
        ConversationDivider(open:chatOpen,unread:unseen,suggestions:suggestions,active:model.menuPresented,toggle:{chatOpen.toggle()},resize:resizeChat)
        if chatOpen {
          ConversationPane(chat:chat,model:model,mode:mode,online:linked,
              short:layout.chat<246,expanded:$chatOpen,pinned:$pinned,onPin:onPin,openBreath:openBreath)
            .frame(width:dashboardWidth,height:layout.chat).clipped()
        }
      }
    }
    .onChange(of:chatOpen) {_,visible in
      dragOrigin=nil
      if visible {unseen=false;chat.suggest(model,mode:mode,online:linked,ask:true)}
    }
    .onChange(of:chat.items.last?.id) {old,new in
      if !chatOpen,new != nil,chat.items.last?.kind == .observation,old != nil || chat.waitingForActivity {unseen=true}
    }
    .onChange(of:chat.scope){_,_ in unseen = !chatOpen && chat.waitingForActivity}
    .frame(width: natural.width, height: natural.height)
    .background(Color(red: 5 / 255, green: 12 / 255, blue: 14 / 255))
  }
  private func menu(_ natural:CGSize,scale:CGFloat,size:CGSize)->some View {
    panes(natural).scaleEffect(scale,anchor:.topLeading)
      .frame(width:size.width,height:size.height,alignment:.topLeading)
    .onAppear {
      now = Date()
      onSize(size)
      chat.activate(model,mode:mode,online:linked)
    }
    .onChange(of: model.preview) { _, _ in resetScope() }
    .onChange(of: size) { _, s in onSize(s) }
    .onChange(of: model.requestedUpdatePane,initial:true) { _, requested in
      guard requested else{return}
      yesterday=false;healthOpen=false;closeBreath()
      tab=3
      model.requestedUpdatePane=false
    }
    .onChange(of: model.menuPresented) { _, shown in
      now = Date()
      if !shown { dragOrigin=nil } else {
        chat.activate(model,mode:mode,online:linked)
        if chatOpen {chat.suggest(model,mode:mode,online:linked,ask:true)}
      }
    }
  }
  var body:some View {
    let natural=canvasSize
    let scale:CGFloat=min(1,min(availableHeight/natural.height,availableWidth/natural.width))
    let size=CGSize(width:ceil(natural.width*scale),height:ceil(natural.height*scale))
    let pending=request
    menu(natural,scale:scale,size:size)
    .onChange(of:profileSources.conversationRevision){_,_ in if model.menuPresented && !model.preview {chat.refreshObservations()}}
    .onChange(of:chat.memory){_,_ in if !model.preview {profileSources.refresh(force:true)}}
    .onChange(of:profileSources.revision){_,_ in if model.menuPresented && !model.preview {chat.reloadFacts()}}
    .onChange(of: band.reviewArchiveID) { _, _ in resetScope() }
    .onChange(of: band.connectedSince) { _, _ in resetScope() }
    .onChange(of: model.localHistoryGeneration) { _, _ in chat.cancel();resetScope() }
    .onChange(of: date) { _, _ in resetScope() }
    .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { t in
      if model.menuPresented && !model.preview {
        now = t
        if yesterday,let snapshot,snapshot.waitingForSleep,snapshot.scope==reviewScope,
           let device=snapshot.scope.device {
          model.refreshPendingSleep(device:device,link:snapshot.scope.link,waiting:snapshot.waitingForSleep,at:t)
        }
      }
    }
    .onReceive(Timer.publish(every: 90, on: .main, in: .common).autoconnect()) { _ in
      if model.menuPresented && chatOpen {chat.suggest(model,mode:mode,online:linked,ask:true)}
    }
    .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in chat.cancel() }
    .task(id: pending) { await load(pending) }
    .task(id:needRequest) {
      let key=needRequest
      if key.transferring {needRefresh=true}
      else {await refreshTarget(key)}
    }
  }
}
