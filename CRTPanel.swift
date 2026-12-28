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

private struct AnalyzeKey: ButtonStyle {
  var hovering: Bool
  func makeBody(configuration: Configuration) -> some View {
    let state: Instrument.KeyState = configuration.isPressed ? .down : hovering ? .hover : .idle
    return Self.art[state]!.interpolation(.none)
      .contentShape(Rectangle())
  }
  private static let art: [Instrument.KeyState: Image] = Dictionary(
    uniqueKeysWithValues:
      Instrument.KeyState.allCases.map { state in
        let strip = Instrument.keyPixels(state)
        let bitmap = Instrument.bitmap(strip, width: Instrument.keyColumns.count)
        return (state, Image(decorative: bitmap, scale: 2))
      })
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

private struct BoardOverlay: View {
  let board: YesterdayBoard
  let height: CGFloat
  @State private var line: String?
  var body: some View {
    ZStack(alignment: .topLeading) {
      Color.clear.frame(width: 528, height: height).contentShape(Rectangle())
        .onContinuousHover { phase in
          switch phase {
          case .active(let p):
            let text = board.hit(x: Int(p.x / 1.5), y: Int(p.y / 1.5) + Instrument.headerHeight)
            if line != text { line = text }
          case .ended: line = nil
          }
        }
      if let line {
        let strip = YesterdayBoard.readout(line)
        strip.image
          .frame(width: 414, height: 36, alignment: .leading).clipped()
          .accessibilityLabel(line)
          .allowsHitTesting(false).offset(y: 1.5)
      }
    }
  }
}

private struct BoardFace: View, Equatable {
  let board: YesterdayBoard
  let revision: UUID
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.revision == rhs.revision }
  var body: some View {
    let a = Instrument.headerHeight * 352
    let b = board.panel.pixels.count - YesterdayBoard.footerHeight * 352
    let image = Instrument.bitmap(Array(board.panel.pixels[a..<b]), width: 352)
    let height = CGFloat((b - a) / 352) * 1.5
    return ZStack(alignment: .topLeading) {
      Image(decorative: image, scale: 2).interpolation(.none)
        .accessibilityLabel(board.words.joined(separator: "，"))
      BoardOverlay(board: board, height: height).id(revision)
    }
  }
}

private struct ReviewRequest: Equatable {
  let device: String?
  let window: ReviewWindow
  let generation: UUID
  let transferring: Bool
  let maintaining: Bool
  let extra: [Int]
}

@MainActor struct CRTPanel: View {
  @ObservedObject var model: AppModel
  @ObservedObject private var band: WatchBluetooth
  @ObservedObject private var updater: PulseUpdater
  @StateObject private var analysis = GarmeanAnalysis()
  let onDismiss: () -> Void
  let onSize: (CGSize) -> Void
  @State private var tab: Int
  @State private var hoveringKey = false
  @State private var disconnected = false
  @State private var mode = InstrumentDemo.resting
  @State private var step = StepFeedback()
  @State private var demoStep: Date?
  @State private var yesterday = false
  @State private var projection: YesterdayBoard?
  @State private var loaded: ReviewRequest?
  @State private var reviewRevision = UUID()
  @State private var message: String?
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
  private var historyKey: ReviewRequest {
    ReviewRequest(
      device: band.reviewArchiveID, window: date, generation: model.localHistoryGeneration,
      transferring: band.isTransferringFiles,
      maintaining: model.isClearingReadingHistory || model.isMaintainingLocalStorage, extra: extra)
  }
  private var request: ReviewRequest? {
    guard yesterday, model.menuPresented, !model.preview else { return nil }
    return historyKey
  }

  private func load(_ key: ReviewRequest?) async {
    projection = nil
    loaded = nil
    message = nil
    guard let key else { return }
    guard let device = key.device, !key.maintaining else {
      message = key.maintaining ? "本机记录整理中" : "请先连接手环"
      loaded = key
      return
    }
    let root = AppPaths.root
    let stamp = Date()
    let work = Task.detached(priority: .userInitiated) {
      let archive = try ReviewArchive.load(
        root: root, device: device, now: stamp, zone: key.window.zone, lookback: 57)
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
    case .success(let board): projection = board
    case .failure: message = "无法打开本机历史"
    }
    loaded = key
    reviewRevision = UUID()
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
  private func buckets(_ i: Int, _ end: Date, _ count: Int = 82) -> [Int: DayReview.Reading] {
    let id = Instrument.ids[i]
    guard let kind = MetricKind(rawValue: id), let device = band.reviewArchiveID else { return [:] }
    let start = end.addingTimeInterval(-900)
    var bins = [Int: DayReview.Reading]()
    func add(_ item: DayReview.Reading) {
      guard item.date >= start, item.date <= end, item.value.isFinite else { return }
      let col = min(count - 1, Int(item.date.timeIntervalSince(start) * Double(count) / 900))
      if let old = bins[col], !item.supersedes(old) { return }
      bins[col] = item
    }
    if model.watchUnitID == device {
      for p in model.recoveredSamples(for: kind, from: start, through: end) {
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
    CGFloat(
      yesterday ? YesterdayBoard.height(extra: extra) : Instrument.height + (extra.isEmpty ? 0 : 57)
    ) * 1.5
  }
  private var pageHeight: CGFloat { screenHeight - (yesterday ? 91.5 : 109.5) }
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
      (linked ? "HRV " + variability.number + " ms，" : "手环已断开，") + spoken.joined(separator: "，")
    return section(grid).accessibilityLabel(details)
  }
  @ViewBuilder
  private func reviewFace() -> some View {
    if model.preview {
      BoardFace(board: YesterdayBoard.demo, revision: reviewRevision).equatable()
    } else if loaded == request, let projection {
      BoardFace(board: projection, revision: reviewRevision).equatable()
    } else {
      let info = loaded == request ? message : "读取中…"
      let note = info ?? "读取中…"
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
    if tab == 0 { analysis.run(model, mode: next, online: linked) }
  }
  private var todayPane: some View {
    ZStack(alignment: .topLeading) {
      todayFace()
      Scanner(
        active: model.menuPresented && !yesterday, heart: live(0), respiration: live(1),
        energy: live(4), stepped: model.preview ? demoStep : step.flashedAt
      )
      .offset(x: 162, y: CGFloat(Instrument.figureY - Instrument.headerHeight) * 1.5)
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
    Button("一键分析") { choose(0) }
      .buttonStyle(AnalyzeKey(hovering: hoveringKey))
      .onHover { hoveringKey = $0 }
      .help(model.preview ? "一键分析 · 演示" : "一键分析 · 发送本机统计摘要，可能由云端模型处理")
      .accessibilityLabel("一键分析")
      .padding(.top, CGFloat(Instrument.keyRows.lowerBound) * 1.5)
      .frame(width: 528, height: 55.5, alignment: .top)
  }
  private var bar: some View {
    var grid = Instrument(25)
    grid.drawerBar(tab, demo: model.preview)
    return ZStack(alignment: .topLeading) {
      grid.image.accessibilityLabel(Instrument.headings[tab])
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
            Text(analysis.preparing ? "正在整理本机记录…" : "Codex 正在分析这份摘要…")
            Button("取消") {
              analysis.cancel()
              tab = -1
            }
          }.padding(.horizontal, 22)
        } else {
          LampReport(text: reportText).equatable()
        }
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
          Button("断开") { band.disconnect() }
        } else {
          if band.hasSavedWatch { Button("重连") { band.reconnectSaved() } }
          Button("搜索") { band.beginPairing() }.disabled(band.isScanning || band.isConnecting)
        }
      }
      if linked {
        if let power = band.batteryEstimatedHoursRemaining, battery != nil, power > 0, power < 65535
        {
          Text("剩余续航 " + String(power) + " h").foregroundStyle(.secondary)
        }
        if band.batteryCharging == true { Text("手环正在充电").foregroundStyle(.mint) }
        if band.isTransferringFiles {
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
    let available = max(460, (NSScreen.main?.visibleFrame.height ?? 850) - 36)
    let base = screenHeight
    let space = tab < 0 ? CGFloat(0) : min(180, max(116, available - base))
    let natural = CGSize(width: 528, height: base + space)
    let scale = min(1, available / natural.height)
    let size = CGSize(
      width: (natural.width * scale).rounded(.up), height: (natural.height * scale).rounded(.up))
    let pending = request
    VStack(spacing: 0) {
      layout
      if tab >= 0 { drawer.frame(width: 528, height: space, alignment: .topLeading) }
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
    .onChange(of: size) { _, s in onSize(s) }
    .onChange(of: hasUpdate) { _, available in
      if !available && tab == 3 && !updater.isInstalling { tab = -1 }
    }
    .onChange(of: model.menuPresented) { _, shown in
      now = Date()
      if !shown { step = StepFeedback() } else { observeSteps() }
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
