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
  fileprivate static func bitmap(_ cells: [UInt8], width: Int, transparent: Bool = false) -> CGImage
  {
    let w = width * 3
    let h = cells.count / width * 3
    var data = Data(count: w * h * 4)
    data.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) in
      for i in cells.indices {
        let v = Int(cells[i])
        if transparent && v == 0 { continue }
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
  fileprivate var image: Image {
    Image(decorative: Self.bitmap(pixels, width: 352), scale: 2).interpolation(.none)
  }
}

private struct ActionKey: ButtonStyle {
  var index: Int
  var hovering: Bool
  func makeBody(configuration: Configuration) -> some View {
    let state: Instrument.KeyState = configuration.isPressed ? .down : hovering ? .hover : .idle
    return Self.art[index][state]!.interpolation(.none).contentShape(Rectangle())
  }
  private static let art: [[Instrument.KeyState: Image]] = Instrument.actionColumns.indices.map { i in
    Dictionary(uniqueKeysWithValues: Instrument.KeyState.allCases.map { state in
      let strip = Instrument.actionPixels(i, state: state)
      let bitmap = Instrument.bitmap(strip, width: Instrument.actionColumns[i].count)
      return (state, Image(decorative: bitmap, scale: 2))
    })
  }
}

private struct LampReport: View, Equatable {
  let text: String
  var body: some View {
    let lines = PanelNotes.rows(text)
    return ScrollView {
      LazyVStack(spacing: 0) {
        ForEach(lines.indices, id: \.self) { i in
          PanelNotes.render([lines[i]]).image.accessibilityLabel(lines[i].text)
        }
      }.padding(.bottom, 9)
    }.id(text)
  }
}

private struct Scanner: View {
  let active: Bool
  let heart: Double?
  let respiration: Double?
  let energy: Double?
  let stepped: Date?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var angle = 0.0
  @State private var last = Date()
  @State private var dragging: Double?
  var body: some View {
    TimelineView(.animation(minimumInterval: 0.085, paused: !active || reduceMotion)) { tick in
      picture(tick.date)
        .onChange(of: tick.date) { _, now in
          if !reduceMotion && dragging == nil {
            angle += min(0.15, max(0, now.timeIntervalSince(last))) * Double.pi / 18
          }
          last = now
        }
    }
    .frame(width: 204, height: 312).contentShape(Rectangle())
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
  private func picture(_ date: Date) -> Image {
    let f = BodyFeedback(
      seconds: date.timeIntervalSinceReferenceDate, heart: heart, respiration: respiration,
      energy: energy, stepAge: stepped.map { date.timeIntervalSince($0) },
      reduceMotion: reduceMotion)
    let pixels = ScanBody.render(angle, expansion: f.expansion).map(f.ink)
    return Image(decorative: Instrument.bitmap(pixels, width: 136, transparent: true), scale: 2)
      .interpolation(.none)
  }
}

// Pointer-only overlays use the panel's lamp font and never participate in layout.
private struct MetricHintBubble: View {
  let text: String
  let anchor: CGRect
  let viewport: CGFloat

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
    let x = min(516 - CGFloat(width) * 1.5, max(12, anchor.minX))
    let below = anchor.maxY + 3
    let y = below + 33 <= viewport ? below : max(0, anchor.minY - 36)
    return Label(text: text, width: width).equatable()
      .fixedSize().offset(x: x, y: y)
      .allowsHitTesting(false)
      .transaction { $0.animation = nil }
  }
}

private struct LiveMetricHints: View {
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
      Zone(i == 2 ? "HRV" : Instrument.labels[i], i < 3 ? 14 : 256,
           76 + (i % 3) * 78, i < 3 ? 85 : 82, 50, chart: 20)
    }
    for (r, group) in [Instrument.totals, extra].enumerated() where !group.isEmpty {
      let pitch = 324 / group.count
      for (col, i) in group.enumerated() {
        result.append(Zone(Instrument.labels[i], 14 + col * pitch, 310 + r * 57, pitch, 57))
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
            if inside && active { selected = item.id }
            else if selected == item.id { selected = nil }
          }
          .accessibilityHidden(true)
          .offset(x: item.rect.minX, y: item.rect.minY)
      }
    }
    .frame(width: 528, height: height, alignment: .topLeading)
    .overlay(alignment: .topLeading) {
      if active, let item = regions.first(where: { $0.id == selected }) {
        let anchor = CGRect(x: item.rect.minX, y: item.rect.minY,
                            width: item.rect.width, height: item.rect.height + item.chart)
        MetricHintBubble(text: Instrument.metricExplanation(item.id), anchor: anchor, viewport: height)
      }
    }
    .onChange(of: active) { _, visible in if !visible { selected = nil } }
    .onChange(of: extra) { _, _ in selected = nil }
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
  let rail: Image
  let chart: Image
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
        if active, let line = reading.map({ warning == nil ? $0 : "旧记录 " + $0 }) ?? warning {
          YesterdayBoard.readout(line).image
            .frame(width: reading == nil ? 180 : 414, height: 36, alignment: .leading).clipped()
            .accessibilityLabel(line)
            .allowsHitTesting(false).offset(y: 1.5)
        }
      }
      content.frame(width: 528, height: viewport, alignment: .topLeading)
        .overlay(alignment: .topLeading) {
          if let cell, let hint = board.hint(x: cell.x, y: cell.y) {
            let anchor = CGRect(
              x: CGFloat(hint.x) * 1.5, y: CGFloat(hint.y - 64) * 1.5 + origin,
              width: CGFloat(hint.w) * 1.5, height: CGFloat(hint.h) * 1.5)
            MetricHintBubble(text: hint.text, anchor: anchor, viewport: viewport)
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
    let rows = board.panel.pixels.count / Instrument.width - YesterdayBoard.footerHeight
    func image(_ range: Range<Int>) -> Image {
      let cells = board.panel.pixels[(range.lowerBound * Instrument.width)..<(range.upperBound * Instrument.width)]
      return Image(decorative: Instrument.bitmap(Array(cells), width: Instrument.width), scale: 2)
        .interpolation(.none)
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
  let device: String?
  let connected: Bool
  let link: Date?
  let window: ReviewWindow
  let generation: UUID
  let maintaining: Bool
}

private struct ReviewRequest: Equatable {
  let scope: ReviewScope
  let active: Bool
  let transferring: Bool
  let extra: [Int]
}

private struct ReviewSnapshot {
  let scope: ReviewScope
  let board: YesterdayBoard?
  let warning: String?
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

  private var minutes: Int { hour * 60 + minute }
  private var busy: Bool { band.alarmBusy || band.isTransferringFiles || !band.isConnected }
  private func canChange(_ alarm: BandAlarm) -> Bool {
    !busy && band.alarmsLoaded && alarm.editable && band.bandAlarms.contains(alarm)
  }
  private var canSave: Bool {
    guard !busy, band.alarmsLoaded else { return false }
    guard let original else { return true }
    return canChange(original) && (minutes != original.minutes || smart != original.smart)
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
      Text(alarm.repeatLabel).lineLimit(1).help(alarm.repeatLabel)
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
        Text(original.map { "修改 " + clock($0.minutes) + " 闹钟" } ?? "单次闹钟 · " + clock(minutes))
          .foregroundStyle(.mint)
        Spacer()
        Text(original == nil ? "点「保存」创建闹钟，手环立即生效" : "保存后立即在手环上生效")
          .font(.system(size: 12)).foregroundStyle(.secondary)
      }
      HStack(spacing: 6) {
        timePicker("小时", $hour, count: 24)
        Text(":")
        timePicker("分钟", $minute, count: 60)
        Toggle("智能唤醒", isOn: $smart).toggleStyle(.checkbox).padding(.leading, 8)
          .help("手环可在预定时间前 30 分钟内根据睡眠状态提前唤醒你")
        Spacer(minLength: 0)
        Button("取消") { editing = false }
        Button("保存") {
          guard editing, canSave else { return }
          editing = false
          band.saveBandAlarm(original, minutes: minutes, smart: smart)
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
            Button("添加单次闹钟") { edit(nil) }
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
  @StateObject private var analysis = GarmeanAnalysis()
  @State private var copiedReport = false
  let onDismiss: () -> Void
  let onSize: (CGSize) -> Void
  @State private var tab: Int
  @State private var hoveringKey: Int?
  @StateObject private var inquiry = GarmeanAnalysis()
  @State private var draft = ""
  @State private var sentQuestion = ""
  @FocusState private var writingQuestion: Bool
  @State private var disconnected = false
  @State private var mode = InstrumentDemo.resting
  @State private var step = StepFeedback()
  @State private var demoStep: Date?
  @State private var yesterday = false
  @State private var snapshot: ReviewSnapshot?
  @State private var demoRevision = UUID()
  @State private var now = Date()
  @GestureState private var sliding: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  init(
    model: AppModel, onDismiss: @escaping () -> Void, onSize: @escaping (CGSize) -> Void = { _ in }
  ) {
    self.model = model
    band = model.bluetooth
    updater = model.updater
    self.onDismiss = onDismiss
    self.onSize = onSize
    _tab = State(initialValue: !model.preview && !model.bluetooth.hasSavedWatch ? 2 : -1)
  }

  private var linked: Bool { model.preview ? !disconnected : band.isConnected }
  private var date: ReviewWindow {
    model.preview ? DayReview.example.window : ReviewWindow(yesterdayOf: now)
  }
  private var reviewScope: ReviewScope {
    ReviewScope(
      device: model.preview ? nil : band.reviewArchiveID,
      connected: band.isConnected, link: band.connectedSince,
      window: ReviewWindow(yesterdayOf: Date()), generation: model.localHistoryGeneration,
      maintaining: model.isClearingReadingHistory || model.isMaintainingLocalStorage)
  }
  private var request: ReviewRequest {
    ReviewRequest(
      scope: reviewScope, active: yesterday && model.menuPresented && !model.preview,
      transferring: band.isTransferringFiles, extra: extra)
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
      let archive = try ReviewArchive.load(
        root: root, device: device, now: stamp, zone: scope.window.zone, lookback: 57)
      try Task.checkCancellation()
      var warning: String?
      if archive.failedFiles > 0 || archive.invalidRows {
        warning = "部分文件未读入"
      } else if archive.days.isEmpty && archive.fitness.isEmpty {
        warning = "暂无本机记录"
      } else if !archive.yesterday.hasData {
        warning = "昨日缺测"
      }
      return YesterdayBoard(archive, extra: key.extra, notice: warning)
    }
    let result = await withTaskCancellationHandler(
      operation: { await work.result }, onCancel: { work.cancel() })
    guard !Task.isCancelled, request == key else { return }
    switch result {
    case .success(let board):
      snapshot = ReviewSnapshot(scope: scope, board: board, warning: nil)
    case .failure:
      let old = projection
      snapshot = ReviewSnapshot(
        scope: scope, board: old, warning: old == nil ? "无法打开本机历史" : "刷新失败，显示旧记录")
    }
  }

  private func reading(_ k: MetricKind) -> MetricSample? {
    let t = Date()
    guard linked, let start = band.connectedSince, let p = model.metrics[k],
      p.origin == .watch, p.timestampIsMeasurement != false, p.value.isFinite,
      p.timestamp >= start, p.timestamp <= t,
      t.timeIntervalSince(p.timestamp) <= k.definition.freshness,
      model.display(k) != "—"
    else { return nil }
    if let i = Instrument.ids.firstIndex(of: k.rawValue), i >= 6,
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
    guard let value = reading(k)?.value else { return nil }
    if i == 8 && (!(0...1440).contains(value) || value.rounded() != value) { return nil }
    return value
  }
  private func observeSteps() {
    guard !model.preview, let sample = reading(.steps), let device = band.bandArchiveID else {
      step = StepFeedback()
      return
    }
    step.observe(sample.value, date: sample.timestamp, device: device, now: Date())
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
  private var screenHeight: CGFloat {
    if yesterday {
      let board = model.preview ? YesterdayBoard.demo : projection
      let rows = board.map { $0.panel.pixels.count / Instrument.width }
      return CGFloat(rows ?? YesterdayBoard.height(extra: extra)) * 1.5
    }
    return CGFloat(Instrument.height + (extra.isEmpty ? 0 : 57)) * 1.5
  }
  private var availableHeight: CGFloat { max(460, (NSScreen.main?.visibleFrame.height ?? 850) - 36) }
  private var drawerHeight: CGFloat {
    guard tab >= 0 else { return 0 }
    let extraRoom = availableHeight - screenHeight
    let expanded = tab == 1 || (tab == 2 && linked && !model.preview)
    return expanded ? min(236, max(182, extraRoom)) : min(180, max(116, extraRoom))
  }
  private var panelHeight: CGFloat {
    guard yesterday else { return screenHeight }
    let limit = min(screenHeight, availableHeight - drawerHeight)
    // End the first screen on a whole row, keeping the next group title with its data.
    let footer = YesterdayBoard.footerHeight
    let edge = Int(limit / 1.5) - footer
    let board = model.preview ? YesterdayBoard.demo : projection
    let breaks = board?.rowEdges ?? YesterdayBoard.edges(extra: extra.count)
    guard let stop = breaks.last(where: { $0 <= edge }), edge - stop < 40 else { return limit }
    return CGFloat(stop + footer) * 1.5
  }
  private var pageHeight: CGFloat { panelHeight - (yesterday ? 91.5 : 109.5) }
  private func header() -> some View {
    var grid = Instrument(36)
    grid.header(
      connected: linked, demo: model.preview, battery: battery,
      charging: !model.preview && band.batteryCharging == true)
    let power = (linked ? battery : nil).map { "，电量 \($0)%" } ?? ""
    return ZStack(alignment: .topLeading) {
      grid.image.accessibilityLabel((linked ? "CIRQA 已连接" : "CIRQA 已断开") + power)
      hit("手环连接", 273, 0, 37, 35) { choose(2) }
      hit("退出程序", 311, 0, 39, 35) { choose(4) }
    }.frame(width: 528, height: 54)
  }
  private func section(_ grid: Instrument) -> Image {
    let a = Instrument.headerHeight * 352
    let b = grid.pixels.count - 37 * 352
    return Image(decorative: Instrument.bitmap(Array(grid.pixels[a..<b]), width: 352), scale: 2)
      .interpolation(.none)
  }
  private func todayFace() -> some View {
    let t = Date()
    var grid = Instrument(Instrument.height + (extra.isEmpty ? 0 : 57))
    let values = Instrument.ids.indices.map { i -> String in
      guard let v = live(i) else { return "" }
      return String(format: i == 1 ? "%.1f" : "%.0f", locale: Locale(identifier: "en_US_POSIX"), v)
    }
    let variability = model.preview ? mode.variability : model.liveVariability(at: t)
    grid.panel(
      values: values, plots: (0..<6).map { $0 == 2 ? [:] : samples($0, t) }, connected: linked,
      demo: model.preview,
      tab: tab, variability: variability, extra: extra, battery: battery, date: date,
      mode: model.preview ? mode.label : nil, update: hasUpdate)
    let spoken = (Instrument.visible + extra).filter { !values[$0].isEmpty }.map {
      Instrument.labels[$0] + values[$0] + Instrument.units[$0]
    }
    let details =
      (linked ? variability.spoken + "，" : "手环已断开，") + spoken.joined(separator: "，")
    return section(grid).accessibilityLabel(details)
  }
  @ViewBuilder
  private func reviewFace() -> some View {
    let active = yesterday && model.menuPresented
    if model.preview {
      BoardFace(board: YesterdayBoard.demo, revision: demoRevision, active: active, warning: nil, height: pageHeight)
        .equatable()
    } else if let snapshot, let projection {
      BoardFace(board: projection, revision: snapshot.revision, active: active, warning: snapshot.warning, height: pageHeight)
        .equatable()
    } else {
      let scope = reviewScope
      let info = snapshot?.scope == scope ? snapshot?.warning : nil
      let note = scope.maintaining ? "本机记录整理中" :
        scope.device == nil ? "请先连接手环" : info ?? "读取中…"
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
  private func canSlide(_ value: DragGesture.Value) -> Bool {
    if !yesterday
      && CGRect(
        x: 162, y: CGFloat(Instrument.figureY - Instrument.headerHeight) * 1.5, width: 204,
        height: 312
      ).contains(value.startLocation)
    {
      return false
    }
    return abs(value.translation.width) > abs(value.translation.height) * 1.4
  }
  private var swipe: some Gesture {
    DragGesture(minimumDistance: 10)
      .updating($sliding) { value, shift, _ in
        if canSlide(value) {
          let dx = value.translation.width
          shift = min(528, max(-528, dx * (yesterday == (dx < 0) ? 1 : 0.09)))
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
    resetInquiry()
    if tab == 0 { analysis.run(model, mode: next, online: linked) }
  }
  private func explanation(_ i: Int) -> String {
    let units = ["次/分", "次/分", "毫秒", "%", "%", "%"]
    let bounds = Instrument.trendRanges[i]
    let trend = "最近 15 分钟，每约 11 秒落一个点。图上固定范围 \(bounds.lowerBound)–\(bounds.upperBound)\(units[i])，超出时贴边显示。"
    guard linked else { return "手环已断开。"+trend }
    if i == 2 {
      let detail = model.preview ? "演示数据。" : model.liveVariability(at: Date()).statusText
      return detail + "\n" + trend
    }
    if live(i) == nil, let kind = MetricKind(rawValue: Instrument.ids[i]) {
      if let reason = model.metricNotes[kind] { return reason + "。"+trend }
      if let p = model.metrics[kind], p.origin == .watch, let since = band.connectedSince,
        p.timestamp >= since, now.timeIntervalSince(p.timestamp) > kind.definition.freshness {
        return "读数已超过 " + String(Int(kind.definition.freshness)) + " 秒，等待新数据。"+trend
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
          .offset(x: i < 3 ? 21 : 384, y: CGFloat(126 - Instrument.headerHeight + (i % 3) * 78) * 1.5)
      }
      LiveMetricHints(extra: extra, height: pageHeight, active: model.menuPresented && !yesterday)
    }.frame(width: 528, height: pageHeight, alignment: .topLeading)
  }

  private var todayPane: some View {
    ZStack(alignment: .topLeading) {
      todayFace()
      Scanner(
        active: model.menuPresented && !yesterday, heart: live(0), respiration: live(1),
        energy: live(4), stepped: model.preview ? demoStep : step.flashedAt
      )
      .offset(x: 162, y: CGFloat(Instrument.figureY - Instrument.headerHeight) * 1.5)
      metricHelp
      if hasUpdate { hit("可用更新", 264, 0, 88, 28) { choose(3) } }
      hit("昨日", 0, 0, 76, 28) { changeDay(true) }
      if model.preview { hit("切换静息、活动、缺测和恢复波动", 238, 0, 114, 28) { changeDemo() } }
    }.frame(width: 528, height: pageHeight, alignment: .topLeading)
  }
  private var reviewPane: some View {
    ZStack(alignment: .topLeading) {
      reviewFace()
      hit("实时", 276, 0, 76, 28) { changeDay(false) }
    }.frame(width: 528, height: pageHeight, alignment: .topLeading)
  }
  private var pages: some View {
    ZStack(alignment: .topLeading) {
      reviewPane.offset(x: (yesterday ? 0 : -528) + sliding)
        .allowsHitTesting(yesterday).accessibilityHidden(!yesterday)
      todayPane.offset(x: (yesterday ? 528 : 0) + sliding)
        .allowsHitTesting(!yesterday).accessibilityHidden(yesterday)
    }.frame(width: 528, height: pageHeight).contentShape(Rectangle()).clipped()
      .simultaneousGesture(swipe)
      .background(PanelSwipe(move: changeDay))
  }

  private func choose(_ i: Int) {
    if i == 4 {
      analysis.cancel()
      onDismiss()
      model.onQuit?()
      return
    }
    if yesterday && i != 2 { return }
    if i == 0 && inquiry.busy { tab = 1; return }
    if i == 1 && analysis.busy { tab = 0; return }
    if tab == i {
      tab = -1
      return
    }
    tab = i
    if i == 0 && !analysis.busy {
      analysis.run(model, mode: mode, online: linked)
    }
  }
  @ViewBuilder private var footer: some View {
    if yesterday {
      boardLegend().frame(width: 528, height: 37.5)
    } else {
      todayFooter
    }
  }
  private func boardLegend() -> some View {
    var grid = Instrument(YesterdayBoard.footerHeight)
    grid.boardKey(at: 0)
    return grid.image.accessibilityLabel("日内青色为直连，黄色为补录，白色为最后一笔")
  }
  private var todayFooter: some View {
    HStack(spacing: 9) {
      ForEach(0..<2, id: \.self) { index in
        let name = Instrument.actionTitles[index]
        Button(name) { choose(index) }
          .buttonStyle(ActionKey(index: index, hovering: hoveringKey == index))
          .onHover { hovering in
            if hovering { hoveringKey = index } else if hoveringKey == index { hoveringKey = nil }
          }
          .help(model.preview ? name + " · 演示" : index == 0
            ? "一键分析 · 发送本机统计摘要，可能由云端模型处理" : "输入问题，发送时附上本机手环摘要")
          .accessibilityLabel(name)
      }
    }
    .padding(.top, CGFloat(Instrument.keyRows.lowerBound) * 1.5)
    .frame(width: 528, height: 55.5, alignment: .top)
  }
  private func resetInquiry() {
    inquiry.reset()
    draft = ""
    sentQuestion = ""
  }
  private func ask() {
    guard tab == 1, !inquiry.busy, !analysis.busy,
      let question = AnalysisPacket.cleanQuestion(draft) else { return }
    sentQuestion = question
    writingQuestion = false
    inquiry.run(model, mode: mode, online: linked, question: question)
  }
  private var inquiryPanel: some View {
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 9) {
        TextField("例如，昨晚的 HRV 和平时比怎么样？", text: $draft)
          .font(.system(size: 14)).textFieldStyle(.plain)
          .padding(.horizontal, 10).frame(height: 36)
          .background(Color.mint.opacity(0.07))
          .overlay(Rectangle().stroke(Color.mint.opacity(writingQuestion ? 0.85 : 0.4)))
          .focused($writingQuestion).disabled(inquiry.busy)
          .accessibilityLabel("询问手环数据")
          .onSubmit { ask() }
        if inquiry.busy {
          Button("取消") { inquiry.cancel(); sentQuestion = ""; writingQuestion = true }
            .frame(width: 68)
        } else {
          Button("发送") { ask() }
            .buttonStyle(.borderedProminent).controlSize(.large)
            .disabled(AnalysisPacket.cleanQuestion(draft) == nil || analysis.busy)
        }
      }.padding(.horizontal, 22)
      HStack(spacing: 6) {
        Text(model.preview ? "模拟问答 · 不联网" : "仅发送本次问题和手环摘要给 Codex，可能由云端处理")
        Spacer()
        Text("\(draft.count)/200").monospacedDigit()
          .foregroundStyle(draft.count > 200 ? Color.orange : Color.secondary)
      }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 22)
      if inquiry.busy {
        Text(inquiry.preparing ? "正在整理本机记录…" : "正在根据手环记录回答…")
          .padding(.horizontal, 22)
      } else if !inquiry.error.isEmpty {
        LampReport(text: inquiry.error).equatable()
      } else if !inquiry.text.isEmpty {
        LampReport(text: "你问　" + sentQuestion + "\n" + inquiry.text).equatable()
      } else {
        Text("可以问心率变化、睡眠或这周的活动。每次提问独立回答。")
          .font(.system(size: 14)).foregroundStyle(.mint).padding(.horizontal, 22)
      }
      Spacer(minLength: 0)
    }
    .onAppear { if !inquiry.busy { writingQuestion = true } }
  }
  private var readingReport: Bool {
    tab == 0 && !analysis.busy && analysis.error.isEmpty && analysis.text.count > 180
  }
  private var bar: some View {
    var grid = Instrument(25)
    grid.drawerBar(tab, demo: model.preview)
    if readingReport {
      grid.label(copiedReport ? "已复制" : "复制全文", 247, 8, 7)
    }
    return ZStack(alignment: .topLeading) {
      grid.image.accessibilityLabel(Instrument.headings[tab])
      if readingReport {
        hit(copiedReport ? "已复制" : "复制全文", 237, 0, 58, 25) {
          let pasteboard = NSPasteboard.general
          pasteboard.clearContents()
          copiedReport = pasteboard.setString(analysis.text, forType: .string)
        }
        .task(id: copiedReport) {
          guard copiedReport else { return }
          try? await Task.sleep(nanoseconds: 1_500_000_000)
          if !Task.isCancelled { copiedReport = false }
        }
        .onDisappear { copiedReport = false }
      }
      hit("收起", 295, 0, 57, 25) { tab = -1 }
    }.frame(width: 528, height: 37.5)
  }
  private var reportText: String {
    if !analysis.error.isEmpty { return analysis.error }
    return analysis.text
  }
  private var previewControls: some View {
    let text = tab == 2 ? (linked ? "CIRQA 已连接" : "CIRQA 已断开") : "DEMO · 更新已停用"
    return ScrollView {
      VStack(spacing: 0) {
        if !text.isEmpty { PanelNotes.render(PanelNotes.rows(text)).image.accessibilityLabel(text) }
        if tab == 2 {
          let label = linked ? "断开手环" : "重新连接"
          Button {
            disconnected.toggle()
            demoStep = nil
            resetInquiry()
            analysis.reset()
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
      if tab == 0 {
        if analysis.busy {
          HStack {
            Text(analysis.preparing ? "正在整理本机记录…" : "正在对照你的活动与恢复记录…")
            Button("取消") {
              analysis.cancel()
              tab = -1
            }
          }.padding(.horizontal, 22)
        } else {
          LampReport(text: reportText).equatable()
        }
      } else if tab == 1 {
        inquiryPanel
      } else if model.preview {
        previewControls
      } else {
        ScrollView {
          VStack(alignment: .leading, spacing: 6) { controls }
            .padding(.horizontal, 22).frame(maxWidth: .infinity, alignment: .leading)
        }
      }
    }.font(.custom("Fusion-Pixel-10px-Prop-zh-Hans-Regular", size: 15)).tint(.mint)
  }
  @ViewBuilder private var controls: some View {
    if tab == 2 {
      HStack {
        Text(band.status)
        Spacer()
        if linked {
          Button(band.isTransferringFiles ? "同步中…" : "同步记录") { model.syncRecentActivity() }
            .disabled(band.alarmBusy || !band.canSyncFiles || model.hasActiveFileOperations || model.isMaintainingLocalStorage || model.isClearingReadingHistory)
            .help("通过蓝牙读取手环已保存的运动和监测文件")
          Button("断开") { band.disconnect() }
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
          Text(band.transferStatus).foregroundStyle(.mint).lineLimit(2)
        }
      } else {
        Text(band.bluetoothStatus)
        ForEach(band.nearby.filter(\.offersGarmin)) { item in
          Button(item.name + " · 连接") { band.connect(item.id) }.disabled(band.isConnecting)
        }
      }
    } else if tab == 3 {
      Text(updater.displayVersion + "  " + updater.status)
      if let progress = updater.downloadProgress {
        ProgressView(value: progress)
        Button("取消") { updater.cancelDownload() }
      } else if updater.available && updater.installable {
        Button("确认下载并重启更新") { Task { await updater.installConfirmed() } }
          .disabled(updater.isInstalling || model.hasActiveFileOperations)
      } else {
        Button("重新检查") { Task { await updater.check() } }.disabled(
          updater.isChecking || updater.isInstalling)
      }
    }
  }
  private func resetScope() {
    resetInquiry()
    analysis.reset()
    step = StepFeedback()
    if tab == 0 { tab = -1 }
  }
  private var layout: some View {
    VStack(spacing: 0) {
      header()
      pages
      footer
    }
  }
  var body: some View {
    let available = availableHeight
    let base = panelHeight
    let space = drawerHeight
    let natural = CGSize(width: 528, height: base + space)
    let scale = min(1, available / natural.height)
    let size = CGSize(
      width: (natural.width * scale).rounded(.up), height: (natural.height * scale).rounded(.up))
    let pending = request
    VStack(spacing: 0) {
      // Reuse the waiting panel's height so the popover stays anchored when the report arrives.
      if readingReport {
        header()
        drawer.frame(width: 528, height: natural.height - 54, alignment: .topLeading)
      } else {
        layout
        if tab >= 0 { drawer.frame(width: 528, height: space, alignment: .topLeading) }
      }
    }
    .frame(width: natural.width, height: natural.height)
    .background(Color(red: 5 / 255, green: 12 / 255, blue: 14 / 255))
    .scaleEffect(scale, anchor: .topLeading).frame(
      width: size.width, height: size.height, alignment: .topLeading
    )
    .onAppear {
      now = Date()
      onSize(size)
      observeSteps()
    }
    .onChange(of: tab) { _, selected in if selected != 1 { writingQuestion = false } }
    .onChange(of: size) { _, s in onSize(s) }
    .onChange(of: hasUpdate) { _, available in
      if !available && tab == 3 && !updater.isInstalling { tab = -1 }
    }
    .onChange(of: model.menuPresented) { _, shown in
      now = Date()
      if !shown { step = StepFeedback(); writingQuestion = false } else {
        observeSteps()
        if tab == 1 && !inquiry.busy { writingQuestion = true }
      }
    }
    .onChange(of: model.metrics[.steps]?.timestamp) { _, _ in observeSteps() }
    .onChange(of: band.reviewArchiveID) { _, _ in resetScope() }
    .onChange(of: band.connectedSince) { _, _ in resetScope() }
    .onChange(of: model.localHistoryGeneration) { _, _ in resetScope() }
    .onChange(of: date) { _, _ in resetScope() }
    .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { t in
      if model.menuPresented && !model.preview { now = t }
    }
    .task(id: pending) { await load(pending) }
  }
}
