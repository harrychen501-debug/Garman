import SwiftUI
import AppKit

@MainActor
struct CIRQAHistoryView: View {
    let deviceID: String
    var inline=false
    @Environment(\.dismiss) private var dismiss
    @State private var entries = [BandHistoryEntry]()
    @State private var loading = true
    @State private var failed = false
    @State private var revision = 0

    private var folder: URL? {
        guard !deviceID.isEmpty, !deviceID.contains("/"), deviceID != ".", deviceID != ".." else { return nil }
        return AppPaths.directory("CIRQA").appendingPathComponent(deviceID).appendingPathComponent("FIT")
    }

    var body: some View {
        Group {
        if inline {
            if loading { Text("正在读取本机记录…").foregroundStyle(.secondary) }
            else if entries.isEmpty { Text(failed ? "无法读取本地记录":"暂无本地记录").foregroundStyle(.secondary) }
            else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:8) {
                        ForEach(entries) { entry in
                            VStack(alignment:.leading,spacing:3) {
                                HStack {
                                    Text(entry.title).bold()
                                    Spacer()
                                    Text(entry.time).monospacedDigit().foregroundStyle(.secondary)
                                }
                                Text(entry.details).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            }
                        }
                    }.padding(.trailing,5)
                }.frame(height:103)
            }
        } else {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    if !inline {Text("CIRQA 本地记录").font(.title2.bold())}
                    Text("北京时间 UTC+8  ·  每份文件仅展示最新版本").foregroundStyle(.secondary)
                }
                Spacer()
                Button { revision += 1 } label: { Image(systemName: "arrow.clockwise") }
                    .help("重新读取本机文件").disabled(loading)
                Button("本地文件") {
                    if let folder { NSWorkspace.shared.open(folder) }
                }.disabled(entries.isEmpty)
            }
            Divider()
            if loading {
                ProgressView("正在读取本机记录…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: failed ? "exclamationmark.triangle" : "tray")
                        .font(.system(size: 32)).foregroundStyle(.secondary)
                    Text(failed ? "无法读取本地文件夹" : "暂无本地记录").font(.headline)
                    Text(failed ? "请检查文件夹权限后刷新。" : "连接 CIRQA 并下载 FIT 文件后，在这里查看记录。")
                        .foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 9) {
                        ForEach(entries) { entry in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: entry.icon).font(.title3).foregroundStyle(Color.accentColor)
                                    .frame(width: 28, height: 24)
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(entry.title).font(.headline)
                                        Spacer()
                                        Text(entry.time).monospacedDigit().foregroundStyle(.secondary)
                                    }
                                    Text(entry.details).fixedSize(horizontal: false, vertical: true)
                                        .foregroundStyle(.secondary).textSelection(.enabled)
                                }
                            }
                            .padding(13)
                            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10))
                            .help(entry.id)
                        }
                    }.padding(.trailing, 5)
                }
            }
            Divider()
            HStack {
                Text("\(entries.count) 份 FIT  ·  仅统计各文件中的记录，未合并为全天总量。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                if !inline {Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)}
            }
        }
        .padding(22).frame(width:610,height:510)
        }
        }
        .task(id: "\(deviceID)-\(revision)") {
            loading = true
            failed = false
            entries = []
            guard let url = folder else { loading = false; return }
            let result = await Task.detached(priority: .userInitiated) { try? BandHistoryEntry.load(url) }.value
            guard !Task.isCancelled else { return }
            entries = result ?? []
            failed = result == nil
            loading = false
        }
    }
}

private struct BandHistoryEntry: Identifiable, Sendable {
    var id: String
    var date: Date
    var isRecord: Bool
    var time: String
    var title: String
    var icon: String
    var details: String

    static func load(_ folder: URL) throws -> [Self] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path) else { return [] }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var latest = [String: (url: URL, saved: Date, type: Int)]()
        for url in urls where url.pathExtension.lowercased() == "fit" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            guard parts.count == 4, let type = Int(parts[0]), parts[1].count == 32, parts[1].allSatisfy(\.isHexDigit),
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true, info.isSymbolicLink != true,
                  let bytes = info.fileSize, bytes > 0, bytes <= 8 * 1024 * 1024 else { continue }
            let key = parts[1].lowercased()
            let saved = info.contentModificationDate ?? .distantPast
            if let old = latest[key], old.saved >= saved { continue }
            latest[key] = (url, saved, type)
        }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "zh_CN")
        clock.timeZone = TimeZone(identifier: "Asia/Shanghai")
        clock.dateFormat = "yyyy-MM-dd  HH:mm"
        let now = Date()
        var entries = [Self]()
        for source in latest.values {
            var record = BandFITSummary(type: source.type)
            let data = try? Data(contentsOf: source.url, options: .mappedIfSafe)
            let ok = data.map { record.decode(Array($0)) } ?? false
            if !ok { record = BandFITSummary(type: source.type) }
            // Preloaded plans can carry arbitrary factory timestamps.
            if source.type == 5 { record.type = 5 }
            let timestamp = record.type == 5 ? nil : record.date
            let date = timestamp ?? (source.saved <= now ? source.saved : .distantPast)
            let prefix = timestamp == nil ? "本机保存于 " : ""
            let time = date == .distantPast ? "时间未知" : prefix + clock.string(from: date)
            let isRecord = [4, 9, 10, 14, 15, 20, 28, 32, 44, 49, 68, 70, 72, 73, 79].contains(record.type)
            entries.append(Self(id: source.url.lastPathComponent, date: date, isRecord: isRecord, time: time,
                                title: record.title, icon: record.icon,
                                details: ok ? record.summary : "文件无法完整解析"))
        }
        return entries.sorted {
            if $0.isRecord != $1.isRecord { return $0.isRecord }
            return $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date
        }
    }
}

// A compact, read-only reader for the device's validated FIT archive.
// The sleep-need interpretation of message 410 follows community documentation.
private struct BandFITSummary {
    private struct SampleRange {
        var low = Int.max
        var high = Int.min
        var count = 0
        mutating func add(_ value: Int) {
            low = min(value, low)
            high = max(value, high)
            count += 1
        }
        func label(_ title: String, unit: String, scale: Int = 1) -> String? {
            guard count > 0 else { return nil }
            func display(_ v: Int) -> String {
                scale == 1 ? String(v) : String(format: "%.2f", Double(v)/Double(scale))
            }
            let value = low == high ? display(low) : display(low) + "–" + display(high)
            return "\(title) \(value)\(unit)（\(count) 条）"
        }
    }
    private let cutoff = Int(Date().timeIntervalSince1970) - 631065600
    private var pulseRange = SampleRange()
    private var oxygenRange = SampleRange()
    private var stressRange = SampleRange()
    private var breathRange = SampleRange()
    var type: Int
    init(type: Int) { self.type = type }
    var created: Int?
    var last: Int?
    var messages = 0
    var sessions = 0
    var plans = 0
    var stages = 0
    var heartCount = 0
    var heart: Int?
    var heartTime = 0
    var stepPeak: Int?
    var sleepScore: Int?
    var sleepNeed: Int?
    var usualNeed: Int?
    var hrv: Int?
    var oxygen: Int?
    var stress: Int?
    var sport: Int?
    var elapsed: Int?
    var date: Date? { (last ?? created).map { Date(timeIntervalSince1970: Double($0) + 631065600) } }
    var title: String {
        let names = [1:"设备信息", 2:"设备设置", 3:"运动配置", 4:"运动记录", 5:"训练计划", 6:"路线", 7:"日程",
                     10:"累计统计", 11:"目标", 15:"监测记录", 20:"活动汇总", 28:"日常监测", 32:"全天监测",
                     41:"设备变更日志", 44:"健康指标", 49:"睡眠", 68:"夜间 HRV", 70:"健康快照", 72:"Firstbeat 备份",
                     73:"皮温", 79:"睡眠中断"]
        return names[type] ?? "FIT 类型 \(type)"
    }
    var icon: String {
        switch type {
        case 4: return "figure.run"
        case 5: return "list.bullet.clipboard"
        case 41: return "doc.text"
        case 49, 79: return "moon.stars"
        case 68: return "heart.text.square"
        case 73: return "thermometer.medium"
        default: return "waveform.path.ecg"
        }
    }
    var summary: String {
        func duration(_ m: Int) -> String { m < 60 ? "\(m) 分钟" : "\(m / 60) 小时 \(m % 60) 分" }
        if type == 5 { return plans > 0 ? "计划包含 \(plans) 个训练步骤，未计入运动记录" : "预设训练内容，未计入运动记录" }
        if type == 41 { return "日志包含 \(messages) 条 FIT 消息" }
        var parts = [String]()
        if sessions > 0 {
            let sports = [1:"跑步", 2:"骑行", 5:"游泳", 10:"训练", 11:"步行", 17:"徒步", 21:"电助力骑行"]
            parts.append(sessions == 1 ? (sports[sport ?? -1] ?? "运动 1 场") : "运动 \(sessions) 场")
            if sessions == 1, let ms = elapsed { parts.append("计时 \(ms / 60000) 分 \(ms / 1000 % 60) 秒") }
        }
        if let minutes = sleepNeed ?? usualNeed {
            let name = sleepNeed == nil ? "通常睡眠需求" : "建议睡眠"
            parts.append("\(name) \(duration(minutes))（社区解析，非实睡时长）")
        }
        if let sleepScore { parts.append("睡眠评分 \(sleepScore)") }
        if stages > 0 { parts.append("睡眠阶段记录 \(stages) 条") }
        if let hrv { parts.append("夜间平均 HRV \(String(format: "%.1f", Double(hrv) / 128)) ms") }
        if let stepPeak { parts.append("步数计数峰值 \(stepPeak)") }
        if type == 32 {
            let lines = [
                pulseRange.label("心率", unit: " bpm"),
                oxygenRange.label("血氧", unit: "%"),
                breathRange.label("呼吸频率", unit: " 次/分", scale: 100),
                stressRange.label("压力", unit: " 分")
            ].compactMap { $0 }
            if !lines.isEmpty { parts.append(lines.joined(separator: "\n")) }
            if let heart { parts.append("末次心率 \(heart) bpm") }
            return parts.isEmpty ? "未发现有效的全天监测样本" : parts.joined(separator: "\n")
        }
        if let heart { parts.append("末次心率 \(heart) bpm（\(heartCount) 条）") }
        if let oxygen { parts.append("末次血氧 \(oxygen)%") }
        if let stress { parts.append("末次压力 \(stress)") }
        return parts.isEmpty ? "已读取 \(messages) 条 FIT 消息，暂无可展示的指标" : parts.joined(separator: "  ·  ")
    }

    private mutating func accept(_ message: Int, _ row: [Int: Int]) {
        messages += 1
        if message == 0 {
            type = row[0] ?? type
            if let t = row[4], t >= 0x10000000, t <= cutoff { created = t }
        }
        let t = (message == 227 ? row[1] : nil) ?? row[253] ?? 0
        if t >= 0x10000000 && t <= cutoff { last = max(last ?? 0, t) }
        switch message {
        case 18: sessions += 1; sport = row[5]; elapsed = row[8]
        case 27: plans += 1
        case 55:
            let kind = row[5] ?? row[24].map { $0 & 31 }
            if (kind == 1 || kind == 6), let n = row[3] ?? row[9] { stepPeak = max(stepPeak ?? 0, n) }
        case 304: if let n = row[1] { stepPeak = max(stepPeak ?? 0, n) }
        case 275: stages += 1
        case 346: if let score = row[6], score <= 100 { sleepScore = score }
        case 370: if let value = row[1] { hrv = value }
        case 410:
            if let n = row[1], (1...1440).contains(n) { sleepNeed = n }
            if let n = row[0], (1...1440).contains(n) { usualNeed = n }
        default: break
        }
    }

    // Each FIT field can contain a scalar or a packed array of samples.
    private mutating func sample(_ message: Int, _ field: Int, _ v: Int, at t: Int) {
        switch (message, field) {
        case (20,3), (55,27), (308,2):
            guard (1...254).contains(v) else { return }
            pulseRange.add(v)
            heartCount += 1
            if t <= cutoff && (t >= heartTime || t == 0) { heart = v; heartTime = t }
        case (269,0), (305,1):
            guard (1...100).contains(v) else { return }
            oxygenRange.add(v)
            oxygen = v
        case (227,0), (306,1):
            guard (0...100).contains(v) else { return }
            stressRange.add(v)
            stress = v
        case (297,0), (307,1):
            if (1...25500).contains(v) { breathRange.add(v) }
        default: break
        }
    }

    private struct Definition {
        let message: Int
        let big: Bool
        var fields: [(id: Int, length: Int, base: Int)] = []
        var developer = 0
    }

    mutating func decode(_ b: [UInt8]) -> Bool {
        var pos = 0
        func number(_ start: Int, _ length: Int, _ big: Bool) -> Int {
            var n = 0
            for j in 0..<length { n |= Int(b[start+j]) << (8 * (big ? length-1-j : j)) }
            return n
        }
        while pos < b.count {
            let header = Int(b[pos])
            guard (12...64).contains(header), pos+header+2 <= b.count,
                  b[(pos+8)..<(pos+12)].elementsEqual(".FIT".utf8) else { return false }
            let end = pos + header + number(pos+4, 4, false)
            guard end+2 <= b.count else { return false }
            pos += header
            var defs = [Int:Definition]()
            var timestamp: Int?
            while pos < end {
                let h = Int(b[pos]); pos += 1
                let compressed = h & 128 != 0
                let local = compressed ? (h >> 5) & 3 : h & 15
                if !compressed && h & 64 != 0 {
                    guard pos+5 <= end, b[pos+1] <= 1 else { return false }
                    let big = b[pos+1] == 1
                    var def = Definition(message: number(pos+2, 2, big), big: big)
                    let count = Int(b[pos+4]); pos += 5
                    guard pos + count*3 <= end else { return false }
                    for _ in 0..<count {
                        def.fields.append((Int(b[pos]), Int(b[pos+1]), Int(b[pos+2] & 31)))
                        pos += 3
                    }
                    if h & 32 != 0 {
                        guard pos < end else { return false }
                        let n = Int(b[pos]); pos += 1
                        guard pos+n*3 <= end else { return false }
                        for _ in 0..<n { def.developer += Int(b[pos+1]); pos += 3 }
                    }
                    defs[local] = def
                    continue
                }
                guard let def = defs[local] else { return false }
                var row = [Int:Int]()
                for f in def.fields {
                    guard pos + f.length <= end else { return false }
                    defer { pos += f.length }
                    let width: Int
                    switch f.base {
                    case 0,1,2,10,13: width = 1
                    case 3,4,11: width = 2
                    case 5,6,12: width = 4
                    default: continue
                    }
                    guard f.length > 0, f.length % width == 0 else { continue }
                    let signed = f.base == 1 || f.base == 3 || f.base == 5
                    let limit = (1 << (8 * width - (signed ? 1 : 0))) - 1
                    for offset in stride(from: 0, to: f.length, by: width) {
                        let value = number(pos + offset, width, def.big)
                        guard (10...12).contains(f.base) ? value > 0 : value < limit else { continue }
                        if f.length == width { row[f.id] = value }
                        else { sample(def.message, f.id, value, at: row[253] ?? 0) }
                    }
                }
                pos += def.developer
                guard pos <= end else { return false }
                if compressed, let t = timestamp { row[253] = t + (((h & 31) - t) & 31) }
                if let t = row[253] { timestamp = t }
                for (field, value) in row { sample(def.message, field, value, at: row[253] ?? 0) }
                accept(def.message, row)
            }
            pos = end + 2
        }
        return messages > 0
    }
}
