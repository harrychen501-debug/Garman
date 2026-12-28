// MARK: - Sources/GarminBar/UI/SyncProgressView.swift

import SwiftUI

struct SyncProgressView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var observedBluetooth: WatchBluetooth
    @ObservedObject private var observedCloud: GarminChinaCloud
    @ObservedObject private var observedUploads: GarminUploadQueue
    init(model: AppModel, embedded: Bool = false) {
        self.model = model; observedBluetooth = model.bluetooth; observedCloud = model.cloud; observedUploads = model.uploads
        self.embedded = embedded
    }
    var embedded = false
    var body: some View {
        if embedded {
            pipeline
        } else {
            PulseCard { pipeline }
        }
    }
    private var pipeline: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text("数据流向")).font(PulseTheme.font(size: 13, weight: .semibold)).foregroundStyle(PulseTheme.secondary)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    watch
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(PulseTheme.secondary.opacity(0.7)).padding(.top, 3)
                    local
                    Image(systemName: "arrow.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(PulseTheme.secondary.opacity(0.7)).padding(.top, 3)
                    cloud
                }
                VStack(alignment: .leading, spacing: 12) { watch; local; cloud }
            }
        }
    }
    private var watch: some View { stage("手表", model.workflow.connectionTitle, date(model.lastReceivedAt), "applewatch", model.bluetooth.isConnected) }
    private var local: some View {
        let countSummary = L10n.format("{0} 份原始文件 · {1}", String(model.localDataSummary.fitFiles), model.localDataSummary.sizeText)
        let detail = model.localDataSummary.fitFiles > 0 ? countSummary : date(model.lastLocalSavedAt)
        return stage("本地", model.workflow.storageTitle, detail, "externaldrive", model.workflow.hasLocalData && !model.workflow.storageFailed)
    }
    private var cloud: some View {
        stage("云端", model.cloudSyncEnabled ? model.workflow.accountTitle : "未启用", model.cloudSyncEnabled ? model.workflow.transferTitle : "仅本地", "cloud", model.workflow.cloudActive)
    }
    private func date(_ value: Date?) -> String { value?.formatted(.dateTime.month().day().hour().minute().locale(L10n.locale)) ?? "—" }
    private func stage(_ title: String, _ status: String, _ detail: String, _ symbol: String, _ active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L10n.text(title), systemImage: symbol).font(PulseTheme.font(size: 13, weight: .semibold)).foregroundStyle(active ? PulseTheme.mint : PulseTheme.secondary)
            Text(L10n.text(status)).font(PulseTheme.font(size: 12))
            Text(L10n.text(detail)).font(PulseTheme.font(size: 11)).foregroundStyle(PulseTheme.secondary).monospacedDigit()
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

// MARK: - Sources/GarminBar/UI/SetupGuides.swift

import AppKit
import SwiftUI

struct BluetoothPermissionGuide: View {
    @ObservedObject var bluetooth: WatchBluetooth
    private var title: String {
        switch bluetooth.access {
        case .notDetermined: return "连接前，先允许蓝牙"
        case .allowed: return "蓝牙访问已允许"
        case .denied: return "蓝牙访问已关闭"
        case .restricted: return "蓝牙访问受到系统限制"
        }
    }
    private var detail: String {
        switch bluetooth.access {
        case .notDetermined: return "蓝牙用于查找你选择的手表、接收实时指标和原始文件。点击下方连接按钮后，macOS 才会请求权限；请选择“允许”。"
        case .allowed: return bluetooth.sessionActivated ? "已允许本机访问蓝牙。只连接你选择的手表；可随时断开或在系统设置中关闭访问。" : "系统权限已允许，但尚未开始扫描或连接。准备好后，再点击下方按钮。"
        case .denied: return "请打开“系统设置 → 隐私与安全性 → 蓝牙”，允许 Garmean 访问，再返回此页重试。你仍可登录设备账号查看云端记录。"
        case .restricted: return "此 Mac 的系统策略限制了蓝牙访问。请联系设备管理员；你仍可使用设备账号和原始 FIT 导入。"
        }
    }
    var body: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 12) {
                Label(L10n.text(title), systemImage: bluetooth.access == .allowed ? "checkmark.shield" : "lock.shield")
                    .font(PulseTheme.font(size: 17, weight: .semibold)).foregroundStyle(PulseTheme.mint)
                Text(L10n.text(detail)).font(PulseTheme.font(size: 13)).foregroundStyle(PulseTheme.secondary).lineSpacing(4)
                if bluetooth.access == .denied {
                    Button(L10n.text("打开蓝牙隐私设置")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")!)
                    }.buttonStyle(PulseButtonStyle())
                }
                if bluetooth.managerState == 4 {
                    Text(L10n.text("Mac 蓝牙当前关闭。请在系统蓝牙设置中开启，再返回此页连接。"))
                        .font(PulseTheme.font(size: 13)).foregroundStyle(.orange)
                    Button(L10n.text("打开系统蓝牙设置")) {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings")!)
                    }.buttonStyle(PulseButtonStyle())
                }
            }
        }
    }
}

struct BackgroundConnectionGuide: View {
    @ObservedObject var bluetooth: WatchBluetooth
    var body: some View {
        VStack(spacing: 0) {
            PreferenceLine(title: "启动时连接已配对手表", note: "默认关闭。完成授权和首次配对后，可主动开启；以后启动只恢复已保存的手表，不会弹出首次授权。") {
                Toggle("", isOn: $bluetooth.connectsOnLaunch).labelsHidden()
                    .disabled(bluetooth.access != .allowed || !bluetooth.hasSavedWatch)
            }
            PreferenceLine(title: "连接后断线自动重连", note: "只恢复本次主动建立的连接。手动断开后停止重连；关闭主窗口仍在菜单栏运行，退出应用或 Mac 休眠会暂停同步。", showDivider: false) {
                Toggle("", isOn: $bluetooth.autoReconnect).labelsHidden()
            }
        }.toggleStyle(.switch)
    }
}

struct FirstConnectionGuide: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(PulseTheme.font(size: 18, weight: .semibold))
                        .foregroundStyle(PulseTheme.mint)
                        .frame(width: 36, height: 36)
                        .background(PulseTheme.mint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.text("从你想看的数据开始")).font(PulseTheme.font(size: 18, weight: .semibold))
                        Text(L10n.text("连接手表看实时读数，连接设备账号看历史记录。任选一种，也可以一起使用。"))
                            .font(PulseTheme.font(size: 13)).foregroundStyle(PulseTheme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 14) { watchPath; cloudPath }
                    VStack(alignment: .leading, spacing: 14) { watchPath; cloudPath }
                }
            }
        }
    }
    private var watchPath: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "applewatch")
                    .font(PulseTheme.font(size: 15, weight: .semibold))
                    .foregroundStyle(PulseTheme.mint)
                Text(L10n.text("实时读数")).font(PulseTheme.font(size: 14, weight: .semibold))
            }
            Text(L10n.text("通过蓝牙接收数据，无需云账号。"))
                .font(PulseTheme.font(size: 12)).foregroundStyle(PulseTheme.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(L10n.text("连接手表")) { model.openSettings(.watch) }
                .buttonStyle(PulseButtonStyle(prominent: true)).tint(PulseTheme.mint).foregroundStyle(PulseTheme.onAccent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(PulseTheme.mint.opacity(colorScheme == .dark ? 0.08 : 0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(PulseTheme.mint.opacity(0.28), lineWidth: 1).allowsHitTesting(false))
    }
    private var cloudPath: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "cloud")
                    .font(PulseTheme.font(size: 15, weight: .semibold))
                    .foregroundStyle(PulseTheme.secondary)
                Text(L10n.text("历史与运动")).font(PulseTheme.font(size: 14, weight: .semibold))
            }
            Text(L10n.text("读取云端健康和运动，下载后可离线查看。"))
                .font(PulseTheme.font(size: 12)).foregroundStyle(PulseTheme.secondary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(L10n.text("连接设备账号")) { model.openSettings(.account) }
                .buttonStyle(PulseButtonStyle())
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(PulseTheme.separator.opacity(0.75), lineWidth: 1).allowsHitTesting(false))
    }
}

struct SyncSetupGuide: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var observedBluetooth: WatchBluetooth
    @ObservedObject private var observedCloud: GarminChinaCloud
    init(model: AppModel) {
        self.model = model; observedBluetooth = model.bluetooth; observedCloud = model.cloud
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text("接收手表数据不需要云账号。原始 FIT 和实时读数暂存在本机，云同步可在设备账号中开启。"))
                .font(PulseTheme.font(size: 13)).foregroundStyle(PulseTheme.secondary).lineSpacing(4)
            VStack(spacing: 0) {
                PreferenceLine(title: !model.cloudSyncEnabled ? "仅本地" : model.cloud.isAuthenticated ? "当前目标：\(model.cloud.region.title)" : "登录后可选择云端补传") {
                    Button(L10n.text("设备账号")) { model.openSettings(.account) }
                }
                PreferenceLine(title: "自动接收手表文件") { Toggle("", isOn: $model.autoSync).labelsHidden() }
                if model.cloudSyncEnabled {
                    PreferenceLine(title: "自动上传暂存文件") {
                        Toggle("", isOn: $model.autoUpload).labelsHidden().disabled(!model.cloud.isAuthenticated)
                    }
                }
                PreferenceLine(title: "检查新文件的间隔", showDivider: false) {
                    PulseMenuPicker("检查新文件的间隔", selection: $model.syncInterval,
                        choices: [.init(L10n.text("5 分钟"), 5), .init(L10n.text("15 分钟"), 15), .init(L10n.text("30 分钟"), 30)])
                        .disabled(!model.autoSync)
                }
            }
            Text(L10n.text("自动接收只负责下载到 Mac。云上传单独控制，也可以稍后手动上传暂存文件。"))
                .font(PulseTheme.font(size: 12)).foregroundStyle(PulseTheme.secondary).lineSpacing(4)
            if !model.bluetooth.canSyncFiles {
                Button(L10n.text("按引导连接手表")) { model.openSettings(.watch) }
            }
        }.font(PulseTheme.font(size: 13)).toggleStyle(.switch).buttonStyle(PulseButtonStyle())
    }
}

// MARK: - Sources/GarminBar/UI/PairingGuide.swift

import SwiftUI

struct PairingGuide: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var observedCloud: GarminChinaCloud
    @ObservedObject private var bluetooth: WatchBluetooth
    @State private var showHelp = false
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(model: AppModel) {
        observedCloud = model.cloud
        self.model = model; bluetooth = model.bluetooth }
    private var stage: WatchSetupStep {
        WatchSetupStep.resolve(scanning: bluetooth.isScanning, discovered: !bluetooth.nearby.isEmpty,
                               connecting: bluetooth.isConnecting, connected: bluetooth.isConnected, filesReady: bluetooth.canSyncFiles)
    }
    var body: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 18) {
                Text(L10n.text("一步步连接手表")).font(PulseTheme.font(size: 17, weight: .semibold))
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(WatchSetupStep.allCases.enumerated()), id: \.element.rawValue) { index, step in
                        let completed = step.rawValue < stage.rawValue
                        let current = step == stage
                        VStack(spacing: 8) {
                            ZStack {
                                Circle()
                                    .fill(completed ? PulseTheme.mint : current ? PulseTheme.mint.opacity(0.14) : Color.primary.opacity(0.05))
                                    .frame(width: 32, height: 32)
                                if current {
                                    Circle().strokeBorder(PulseTheme.mint, lineWidth: 1.75).frame(width: 32, height: 32)
                                }
                                if completed {
                                    Image(systemName: "checkmark")
                                        .font(PulseTheme.font(size: 13, weight: .bold))
                                        .foregroundStyle(PulseTheme.onAccent)
                                } else {
                                    Text("\(step.rawValue + 1)")
                                        .font(PulseTheme.font(size: 13, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(current ? PulseTheme.mint : PulseTheme.secondary)
                                }
                            }
                            Text(L10n.text(step.title))
                                .font(PulseTheme.font(size: 12, weight: current ? .semibold : .regular))
                                .foregroundStyle(current || completed ? Color.primary : PulseTheme.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(current ? L10n.text("当前步骤") : "")
                        if index + 1 < WatchSetupStep.allCases.count {
                            Rectangle()
                                .fill(step.rawValue < stage.rawValue ? PulseTheme.mint : PulseTheme.separator.opacity(0.65))
                                .frame(height: 1.5)
                                .frame(minWidth: 16, maxWidth: .infinity)
                                .padding(.horizontal, 4)
                                .padding(.top, 15)
                        }
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: stage)
                if stage == .prepare || stage == .choose {
                    Text(L10n.text("把 CIRQA 放在 Mac 附近。首次连接时长按手环按键，紫灯闪烁后松开，在下方选择 CIRQA Smart Band。")).font(PulseTheme.font(size: 13)).lineSpacing(4)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { scanButton; scanSecondaryActions }
                        VStack(alignment: .leading, spacing: 10) { scanButton; scanSecondaryActions }
                    }.disabled(model.preview || bluetooth.access == .denied || bluetooth.access == .restricted)
                    if bluetooth.isScanning { ProgressView(L10n.text("在下方选择出现的 Garmin 手表…")).controlSize(.small) }
                } else if stage == .confirm {
                    ProgressView(L10n.text("正在准备数据通道"))
                    Text(L10n.text("如 Mac 或手表出现配对码，请核对并确认，然后等待连接完成。")).font(PulseTheme.font(size: 13)).lineSpacing(4)
                }
                if stage == .sync {
                    Text(L10n.text("手表已就绪。可直接接收数据，也可按需连接云账号。"))
                        .font(PulseTheme.font(size: 13)).foregroundStyle(PulseTheme.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack { syncButton; accountButton }
                        VStack(alignment: .leading, spacing: 10) { syncButton; accountButton }
                    }
                }
                PulseDisclosure(L10n.text("连接详情"), isExpanded: $showDetails, embedded: true) {
                    VStack(alignment: .leading, spacing: 12) {
                        check("蓝牙连接", done: bluetooth.isConnected, detail: bluetooth.status)
                        check("佳明协议协商", done: bluetooth.protocolReady, detail: bluetooth.transferStatus)
                        check("实时指标", done: bluetooth.liveSampleCount > 0, detail: bluetooth.lastLiveSampleAt.map { "已收到 \(bluetooth.liveSampleCount) 条读数 · 最近 \($0.formatted(Date.FormatStyle(date: .omitted, time: .standard).locale(L10n.locale)))" } ?? "等待佳明服务通知")
                        check("原始文件通道", done: bluetooth.canSyncFiles, detail: bluetooth.canSyncFiles ? "就绪，可检查运动与全天健康文件" : "尚未就绪，配对完成并不代表文件通道可用")
                    }
                    if bluetooth.isConnected {
                        Button(L10n.text("重新建立协议通道")) { bluetooth.retryProtocol() }
                            .buttonStyle(PulseButtonStyle()).disabled(model.preview)
                    }
                }.font(PulseTheme.font(size: 12))
                PulseDisclosure(L10n.text("连接不上 / 没有数据"), isExpanded: $showHelp, embedded: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(L10n.text("1. 搜不到：确认 Mac 蓝牙权限已允许；手表停留在手机配对界面，再点“重新扫描”。"))
                        Text(L10n.text("2. 搜到但连不上：暂时关闭手机蓝牙。重配对后，手表的蓝牙标识可能改变，请选择新扫描到的手表。"))
                        Text(L10n.text("3. 已连上但没有读数：核对系统与手表的确认提示；查看上方协议状态，再点“重新建立协议通道”。"))
                        Text(L10n.text("4. 在健康看板点“读取历史”。手环只会返回当前可读取的记录，之前同步到手机的文件可能已不在目录中。"))
                    }.font(PulseTheme.font(size: 12)).foregroundStyle(PulseTheme.secondary).lineSpacing(4)
                }
            }
        }
    }
    private var scanButton: some View {
        Button { bluetooth.beginPairing() } label: {
            Label(L10n.text(bluetooth.access == .notDetermined ? "允许蓝牙并查找手表" : bluetooth.isScanning ? "重新扫描" : "手表已准备，查找设备"), systemImage: "antenna.radiowaves.left.and.right")
        }.buttonStyle(PulseButtonStyle(prominent: true)).tint(PulseTheme.mint).foregroundStyle(PulseTheme.onAccent)
    }
    @ViewBuilder private var scanSecondaryActions: some View {
        if bluetooth.hasSavedWatch && !bluetooth.isScanning && !bluetooth.isConnecting {
            Button(L10n.text("连接已配对手表")) { bluetooth.reconnectSaved() }.buttonStyle(PulseButtonStyle())
        }
        if bluetooth.isScanning { Button(L10n.text("停止扫描")) { bluetooth.stopScan() }.buttonStyle(PulseButtonStyle()) }
    }
    private var syncButton: some View {
        Button(L10n.text("接收手表数据")) { model.syncNow() }
            .buttonStyle(PulseButtonStyle(prominent: true)).tint(PulseTheme.mint).foregroundStyle(PulseTheme.onAccent)
            .disabled(model.preview || !bluetooth.canSyncFiles)
    }
    private var accountButton: some View {
        Button(L10n.text(model.cloud.isAuthenticated ? "设置同步方式" : "连接设备账号")) {
            model.openSettings(model.cloud.isAuthenticated ? .sync : .account)
        }.buttonStyle(PulseButtonStyle())
    }
    private func check(_ title: String, done: Bool, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(done ? PulseTheme.mint : PulseTheme.secondary).font(PulseTheme.font(size: 18))
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(title)).font(PulseTheme.font(size: 13, weight: .semibold))
                Text(L10n.text(detail)).font(PulseTheme.font(size: 12)).foregroundStyle(PulseTheme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
    }
}
