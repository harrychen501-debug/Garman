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
                    LazyVStack(alignment:.leading,spacing:8) {
                        if entries.contains(where: { $0.night }) {
                            Text("夜间恢复 · 按手环记录日期").foregroundStyle(.mint)
                        }
                        ForEach(entries.sorted { $0.night && !$1.night }) { entry in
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
            }
        } else {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    if !inline {Text("CIRQA 本地记录").font(.title2.bold())}
                    Text("本机时区  ·  每份文件仅展示最新版本").foregroundStyle(.secondary)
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
            let read=Task.detached(priority:.userInitiated) {try? BandHistoryEntry.load(url)}
            let result=await withTaskCancellationHandler(operation:{await read.value},onCancel:{read.cancel()})
            guard !Task.isCancelled else { return }
            entries = result ?? []
            failed = result == nil
            loading = false
        }
    }
}

struct BandTimedSample: Sendable {
    let id: String
    let date: Date
    let value: Double
}

/// The extra byte on a CIRQA 5019 monitor record is not in the public profile.
/// Keep it separate from measurements until this band's live changes establish
/// both the meaning and the minute boundary on this civil day.
struct CIRQAEnergyMinutes: Sendable {
    private var bySecond = [Int: Int]()
    mutating func include(_ levels: [Int: Int]) {
        // Conflicting frames cannot supply a level or validate another frame.
        bySecond.merge(levels) { a,b in a == b ? a : -1 }
    }
    func verified(on days: [DayReview]) -> [BandTimedSample] {
        guard !bySecond.isEmpty else { return [] }
        var result = [BandTimedSample]()
        for day in days {
            let observations = day.track("bodyBattery").points
            let start = Int(day.window.start.timeIntervalSince1970)
            var anchors = 0, transitions = 0, distinct = Set<Int>()
            var mismatch = false
            for (minute, point) in observations where !point.recovered {
                let t = start + minute * 60
                // Only use the minute-boundary notification. Reconnect
                // snapshots, carried-forward values and cloud rows don't count.
                let offset = point.date.timeIntervalSince1970 - Double(t)
                guard (1...4).contains(offset), let value = bySecond[t], value >= 0 else { continue }
                guard Double(value) == point.value else { mismatch = true; break }
                anchors += 1
                distinct.insert(value)
                if let previous = bySecond[t-60], previous >= 0, previous != value { transitions += 1 }
            }
            guard !mismatch, anchors >= 8, distinct.count >= 4, transitions >= 4 else { continue }
            for minute in 0..<day.window.minutes where observations[minute] == nil {
                let t = start + minute * 60
                guard let value = bySecond[t], (0...100).contains(value) else { continue }
                result.append(BandTimedSample(id:"bodyBattery",date:Date(timeIntervalSince1970:Double(t)),value:Double(value)))
            }
        }
        return result
    }
}

enum BandBackfill {
    /// Read on a background task. Both endpoints are inclusive, and no sample
    /// inherits a file's creation, download or modification time.
    static func load(_ folder: URL, since: Date, through: Date) -> [BandTimedSample] {
        var audit=BandCalorieAudit()
        return load(folder,since:since,through:through,calories:&audit)
    }
    static func load(_ folder:URL,since:Date,through:Date,calories:inout BandCalorieAudit,
                     energyReference: (unit: UInt32, days: [DayReview])? = nil)->[BandTimedSample] {
        guard since <= through, let files = try? BandFITFile.latest(in: folder) else { return [] }
        var unique = [String: [Date: BandTimedSample]]()
        var energy = CIRQAEnergyMinutes()
        for file in files {
            if Task.isCancelled { return [] }
            // A device can also send a nonnumeric transport type, saved as 0.
            guard [0, 4, 15, 28, 32, 70].contains(file.type),
                  let data = try? Data(contentsOf: file.url, options: .mappedIfSafe) else { continue }
            var reader = BandFITSummary(type: file.type)
            reader.expectedMonitorUnit = energyReference?.unit
            guard reader.decode(Array(data), during: since...through), reader.type != 5 else { continue }
            energy.include(reader.minuteLevels)
            if reader.type==32 {calories.include(reader.calorieReferences,through:through)}
            // Later versions win if separate files overlap on a metric/second.
            for point in reader.timed {
                unique[point.id, default: [:]][point.date] = point
            }
        }
        if let reference = energyReference {
            let primary = Set((unique["bodyBattery"] ?? [:]).keys.map { Int($0.timeIntervalSince1970 / 60) })
            for point in energy.verified(on: reference.days)
            where since...through ~= point.date && !primary.contains(Int(point.date.timeIntervalSince1970 / 60)) {
                unique["bodyBattery",default:[:]][point.date] = point
            }
        }
        return unique.values.flatMap(\.values).sorted {
            $0.date == $1.date ? $0.id < $1.id : $0.date < $1.date
        }
    }
}

private struct BandFITFile {
    let url: URL
    let saved: Date
    let type: Int
    let modified: UInt64

    private var order: (UInt64, Date, String) { (modified, saved, url.lastPathComponent) }

    static func latest(in folder: URL) throws -> [Self] {
        let manager = FileManager.default
        guard manager.fileExists(atPath: folder.path) else { return [] }
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let urls = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var latest = [String: Self]()
        for url in urls where url.pathExtension.lowercased() == "fit" {
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-")
            guard parts.count == 4, let type = Int(parts[0]), parts[1].count == 32, parts[1].allSatisfy(\.isHexDigit),
                  let modified = UInt64(parts[3]),
                  let info = try? url.resourceValues(forKeys: keys), info.isRegularFile == true, info.isSymbolicLink != true,
                  let bytes = info.fileSize, bytes > 0, bytes <= 8 * 1024 * 1024 else { continue }
            let key = parts[1].lowercased()
            // CIRQAFileAccess uses type-UUID-size-deviceModified.fit. A copy
            // restored later can have a newer local mtime than the current file.
            let item = Self(url: url, saved: info.contentModificationDate ?? .distantPast, type: type, modified: modified)
            if let old = latest[key], old.order >= item.order { continue }
            latest[key] = item
        }
        return latest.values.sorted { $0.order < $1.order }
    }
}

private struct BandHistoryEntry: Identifiable, Sendable {
    var id: String
    var date: Date
    var night: Bool
    var isRecord: Bool
    var time: String
    var title: String
    var icon: String
    var details: String

    static func load(_ folder: URL) throws -> [Self] {
        let latest = try BandFITFile.latest(in: folder)
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "zh_CN")
        clock.timeZone = TimeZone.current
        clock.dateFormat = "yyyy-MM-dd  HH:mm"
        let now = Date()
        var entries = [Self]()
        for source in latest {
            try Task.checkCancellation()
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
            entries.append(Self(id: source.url.lastPathComponent, date: date, night: timestamp != nil && record.hasNight, isRecord: isRecord, time: time,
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
    private(set) var timed = [BandTimedSample]()
    var expectedMonitorUnit: UInt32?
    private(set) var minuteLevels = [Int:Int]()
    private(set) var calorieReferences=[BandCalorieAudit.Reference]()
    var collectReview = false
    private(set) var profile:ProfileBasics?
    private(set) var weights=[Date:Double]()
    private(set) var recordedSessions = [DayReview.Activity]()
    private(set) var fitnessSamples=[FitnessSample]()
    private(set) var recordedNaps = [BandNap]()
    private(set) var sleepRecords=[RecordedSleep]()
    private var fileNotes=[String]()
    // FIT 211.0 and 211.1 are independently optional. Track the newest
    // measurement of each field, including when the rows are out of order.
    private var restingRate=[Int:(stamp:Int, bpm:Int)]()
    private var wristRange=SampleRange()
    private var hrvRange=SampleRange()
    private var assessment=[Int:(stamp:Int, value:Double)]()
    private mutating func reviewFields(_ message:Int,_ row:[Int:Int],at t:Int,zones:[Double?]) {
        func valid(_ stamp:Int)->Bool {(0x10000000...cutoff).contains(stamp)}
        func date(_ stamp:Int)->Date {Date(timeIntervalSince1970:Double(stamp)+631065600)}
        if message==211 && !collectReview {
            guard valid(t) else {return}
            for id in [0,1] {
                guard let bpm=row[id], (1...254).contains(bpm), t >= (restingRate[id]?.stamp ?? 0) else {continue}
                restingRate[id]=(t,bpm)
            }
            return
        }
        if message==346 {
            // Per-row dates stand alone. A verified FIT 49 frame is resolved at EOF.
            guard valid(t) || (t==0 && !collectReview) else {return}
            for item in SleepAssessment.fields {
                guard let raw=row[item.number],let value=item.decoded(raw) else {continue}
                if collectReview {
                    timed.append(BandTimedSample(id:item.key,date:date(t),value:value))
                } else if t >= (assessment[item.number]?.stamp ?? 0) {
                    assessment[item.number]=(t,value)
                }
            }
            return
        }
        if message==229 {
            guard let sample=FitnessSample(fields:row,through:cutoff) else {return}
            if collectReview {fitnessSamples.append(sample)}
            else if fileNotes.count<12 {
                let date=ReviewWindow(containing:sample.date).display(sample.date,format:"yyyy-MM-dd HH:mm")
                fileNotes.append("VO₂ max "+DayReview.number(sample.vo2,decimals:1)+" mL/kg/min · "+sample.source.label+" · "+date)
            }
            return
        }
        // Nap events declare their own interval, independent of file creation or
        // the transport timestamp. A later explicit tombstone suppresses the nap.
        if message==412, let start=row[0],valid(start) {
            let modified=row[7] ?? row[253] ?? row[2] ?? t
            let end=row[2].flatMap{valid($0) && $0>start ? date($0):nil}
            let deleted=row[5]==1
            guard valid(modified),deleted || end != nil else {return}
            if collectReview {
                recordedNaps.append(.init(start:date(start),end:end,updated:date(modified),deleted:deleted,source:row[6]))
            } else if !deleted && fileNotes.count<12 {fileNotes.append("含小睡事件，按最新修订查看")}
            return
        }
        if !collectReview {
            guard fileNotes.count<12 else {return}
            func note(_ name:String,_ value:Double,_ suffix:String="") {
                fileNotes.append(name+" "+PersonalAnalysis.n(value)+suffix)
            }
            switch message {
            case 18:
                let facts=BandWorkout(row:row,zones:zones,elapsed:max(0,t-(row[2] ?? t))).facts
                if !facts.isEmpty {fileNotes.append(facts)}
            case 370:
                if let v=row[0],v>0 {note("7日 HRV 均值",Double(v)/128," ms")}
                if let v=row[2],v>0 {note("夜间 5 分钟 HRV 最高值",Double(v)/128," ms")}
                if let a=row[4],let b=row[5],a>0,b>=a {
                    fileNotes.append("HRV 平衡范围 "+PersonalAnalysis.n(Double(a)/128)+"–"+PersonalAnalysis.n(Double(b)/128)+" ms")
                }
                if let v=row[6],let label=DayReview.hrvStatus(Double(v)) {fileNotes.append("HRV 状态 "+label)}
            case 398:
                if let v=row[2] {let delta=Float(bitPattern:UInt32(v));if abs(delta)<20 {note("7日夜间平均皮温偏差",Double(delta)," °C")}}
            case 471:
                if let v=row[0],let label=DayReview.disruption(Double(v)) {fileNotes.append("整夜中断等级 "+label)}
            default: break
            }
            return
        }
        guard valid(t) else {return}
        func keep(_ key:String,_ value:Double) {
            guard value.isFinite else {return}
            timed.append(BandTimedSample(id:key,date:date(t),value:value))
        }
        func field(_ id:Int,_ key:String,_ factor:Double=1) {
            if let v=row[id]{keep(key,Double(v)/factor)}
        }
        switch message {
        case 18:
            guard let start=row[2],valid(start),t>=start else {return}
            let end:Date
            let seconds:Int?
            if t>start {
                end=date(t)
                seconds=row[8].flatMap {$0/1000<=t-start+1 ? $0/1000:nil}
            } else {
                // Some activity files stamp a completed session at its start.
                // Only total_elapsed_time includes pauses. Keep the fractional second.
                guard type==4,row[253]==start,let ms=row[7],(1..<0xffff_ffff).contains(ms) else {return}
                end=date(start).addingTimeInterval(Double(ms)/1000)
                guard end<=Date() else {return}
                seconds=row[8].flatMap {$0<=ms ? $0/1000:nil}
            }
            let details=BandWorkout(row:row,zones:zones,elapsed:Int(end.timeIntervalSince(date(start))))
            recordedSessions.append(.init(start:date(start),end:end,sport:row[5],timerSeconds:seconds,
                                          metres:row[9].map{Double($0)/100},workout:details))
        case 55:
            // 55.3 is a steps subfield only with a matching activity type.
            // Keep these counters separate from live cumulative daily totals.
            if let kind=row[5] ?? row[24].map({$0&31}),kind==1 || kind==6 {
                if let steps=row[3] ?? row[9] {keep(kind==1 ? "runSteps":"walkSteps",Double(steps))}
            }
            field(33,"moderateMinutes");field(34,"vigorousMinutes");field(41,"fitPushes")
        case 211:field(0,"restingHR");field(1,"dayRestingHR")
        case 275:field(0,"stage")
        case 304:field(1,"fitSteps")
        case 370:
            field(0,"weeklyHRV",128);field(1,"nightHRV",128);field(2,"highHRV",128)
            field(4,"balancedHRVLow",128);field(5,"balancedHRVHigh",128);field(6,"hrvStatus")
        case 371:field(0,"hrvPoint",128)
        case 398:
            if let bits=row[1] {keep("skinDelta",Double(Float(bitPattern:UInt32(bits))))}
            if let bits=row[2] {keep("skinWeekDelta",Double(Float(bitPattern:UInt32(bits))))}
        case 409:field(1,"wristTemp",1000)
        case 410:field(1,"sleepNeed")
        case 470:field(0,"disruption")
        case 471:field(0,"disruptionSeverity")
        default:break
        }
    }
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
    var sleepNeed: Int?
    var usualNeed: Int?
    var hrv: Int?
    var skinDelta: Float?
    var hasNight: Bool {
        sleepNeed != nil || hrv != nil || skinDelta != nil || assessment.values.contains { $0.stamp > 0 }
    }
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
        for item in SleepAssessment.fields {
            guard let reading=assessment[item.number] else {continue}
            let note=reading.stamp==0 ? "（无独立时间，仅在文件内展示）":""
            parts.append(item.name+" "+PersonalAnalysis.n(reading.value,2)+item.unit+note)
        }
        if let daily=restingRate[1] {parts.append("当日静息心率 \(daily.bpm) bpm")}
        if let weekly=restingRate[0] {parts.append("7 天静息 \(weekly.bpm) bpm")}
        if stages > 0 { parts.append("睡眠阶段记录 \(stages) 条") }
        if let delta=skinDelta { parts.append(String(format:"夜间皮温较基线 %+.2f °C",delta)) }
        if let hrv { parts.append("夜间 HRV \(String(format: "%.1f", Double(hrv) / 128)) ms") }
        parts+=fileNotes
        if let s=wristRange.label("手腕温度",unit:" °C",scale:1000){parts.append(s)}
        if let s=hrvRange.label("分时 HRV",unit:" ms",scale:128){parts.append(s)}
        if let stepPeak { parts.append("步数计数峰值 \(stepPeak)") }
        if type == 32 {
            let lines = [
                pulseRange.label("心率", unit: " bpm"),
                oxygenRange.label("血氧饱和", unit: "%"),
                breathRange.label("呼吸频率", unit: " brpm", scale: 100),
                stressRange.label("压力", unit: "%")
            ].compactMap { $0 }
            if !lines.isEmpty { parts.append(lines.joined(separator: "\n")) }
            if let heart { parts.append("末次心率 \(heart) bpm") }
            return parts.isEmpty ? "未发现有效的全天监测样本" : parts.joined(separator: "\n")
        }
        if let heart { parts.append("末次心率 \(heart) bpm（\(heartCount) 条）") }
        if let oxygen { parts.append("末次血氧 \(oxygen)%") }
        if let stress { parts.append("末次压力 \(stress)%") }
        return parts.isEmpty ? "已读取 \(messages) 条 FIT 消息，暂无可展示的指标" : parts.joined(separator: "  ·  ")
    }

    private mutating func accept(_ message: Int, _ row: [Int: Int], at t: Int) {
        messages += 1
        if message == 0 {
            type = row[0] ?? type
            if let t = row[4], t >= 0x10000000, t <= cutoff { created = t }
        }
        if t >= 0x10000000 && t <= cutoff { last = max(last ?? 0, t) }
        switch message {
        case 3:
            // A snapshot in a dated activity. Never retain identifiers or the
            // profile name. FIT invalid sentinels have already been removed.
            if collectReview {profile=ProfileBasics.decodeBand(row)}
        case 30:
            if collectReview,let stamp=row[253],stamp>=0x10000000,stamp<=cutoff,
               let raw=row[0],(200...45_000).contains(raw) {
                weights[Date(timeIntervalSince1970:Double(stamp)+631065600)]=Double(raw)/100
            }
        case 18: sessions += 1; sport = row[5]; elapsed = row[8]
        case 27: plans += 1
        case 55:
            let kind = row[5] ?? row[24].map { $0 & 31 }
            if (kind == 1 || kind == 6), let n = row[3] ?? row[9] { stepPeak = max(stepPeak ?? 0, n) }
        case 304: if let n = row[1] { stepPeak = max(stepPeak ?? 0, n) }
        case 275: stages += 1
        case 370: if let value = row[1] { hrv = value }
        case 398:
            if let bits=row[1] {
                let delta=Float(bitPattern:UInt32(bits))
                if delta.isFinite && abs(delta)<20 {skinDelta=delta}
            }
        case 410:
            if let n = row[1], (1...1440).contains(n) { sleepNeed = n }
            if let n = row[0], (1...1440).contains(n) { usualNeed = n }
        default: break
        }
    }

    // Array elements contribute to file summaries only. Without a per-element
    // timestamp they must never become points on a time series.
    private mutating func sample(_ message: Int, _ field: Int, _ v: Int, at t: Int,
                                 during window: ClosedRange<Date>? = nil) {
        let id: String
        let divisor: Double
        switch (message, field) {
        case (20,3), (55,27), (308,2):
            guard (1...254).contains(v) else { return }
            id = "heartRate"; divisor = 1
            pulseRange.add(v)
            heartCount += 1
            if t <= cutoff && (t >= heartTime || t == 0) { heart = v; heartTime = t }
        case (269,0), (305,1):
            guard (1...100).contains(v) else { return }
            id = "spo2"; divisor = 1
            oxygenRange.add(v)
            oxygen = v
        case (227,0), (306,1):
            guard (0...100).contains(v) else { return }
            id = "stress"; divisor = 1
            stressRange.add(v)
            stress = v
        case (297,0), (307,1), (20,108):
            guard (1...25500).contains(v) else { return }
            id = "respiration"; divisor = 100
            breathRange.add(v)
        case (371,0):
            if v>0 && v<65535 {hrvRange.add(v)}
            return
        case (409,1):
            if v>0 && v<65535 {wristRange.add(v)}
            return
        case (314,1):
            // FIT HsaBodyBatteryData.level. StressLevel field 3 is undocumented.
            guard (0...100).contains(v) else { return }
            id = "bodyBattery"; divisor = 1
        default: return
        }
        guard let window, t >= 0x10000000, t <= cutoff else { return }
        let date = Date(timeIntervalSince1970: Double(t) + 631065600)
        guard window.contains(date) else { return }
        timed.append(BandTimedSample(id: id, date: date, value: Double(v) / divisor))
    }

    private struct Definition {
        let message: Int
        let big: Bool
        var fields: [(id: Int, length: Int, base: Int)] = []
        var developer = 0
    }

    // A CIRQA FIT 49 frame stores the overnight start/stop separately
    // from its untimed assessment. Never carry those markers across frames,
    // or use a file creation, download or arbitrary preceding timestamp.
    private struct SleepFrame {
        var identified=false
        var hasFileID=false
        var sawBoundary=false
        var creation:Int?
        var start:Int?
        var stop:Int?
        var ambiguous=false
        var scores=[Int:Int]()
        var assessments=0
        var changes=[(Int,Int)]()
        var invalidChanges=false
        mutating func observe(_ message:Int,_ row:[Int:Int],time:Int,definition:Definition,compressed:Bool) {
            if message==0 {
                guard !hasFileID else{ambiguous=true;return}
                hasFileID=true
                identified=row[0]==49 && definition.fields.contains{$0.id==0 && $0.base==0 && $0.length==1}
                creation=row[4]
                return
            }
            guard identified else{return}
            switch message {
            case 21 where row[0]==74:
                sawBoundary=true
                let validFields=definition.fields.filter{($0.id==0 || $0.id==1) && $0.base==0 && $0.length==1}
                guard validFields.count==2,time>=0x10000000,
                      compressed || definition.fields.contains(where:{$0.id==253 && $0.base==6 && $0.length==4})
                else{ambiguous=true;return}
                if row[1]==0,start==nil,stop==nil {start=time}
                else if row[1]==1,stop==nil,start != nil {stop=time}
                else {ambiguous=true}
            case 346:
                assessments+=1
                // Explicit invalid/future stamps must not be repaired by association.
                if time==0,!compressed,!definition.fields.contains(where:{$0.id==253}) {
                    scores=row
                }
            case 275:
                guard !invalidChanges,changes.count<86400,time>=0x10000000,
                      let level=row[0],(0...4).contains(level),
                      definition.fields.contains(where:{$0.id==0 && $0.base==0 && $0.length==1}),
                      compressed || definition.fields.contains(where:{$0.id==253 && $0.base==6 && $0.length==4})
                else {invalidChanges=true;return}
                changes.append((time,level))
            default:break
            }
        }
        func resolve(cutoff:Int)->RecordedSleep? {
            guard identified,!ambiguous,let start,let stop,start<stop,stop<=cutoff,stop-start<=86400 else{return nil}
            func date(_ raw:Int)->Date {Date(timeIntervalSince1970:Double(raw)+631065600)}
            var assessment=[String:Double]()
            if assessments==1 {
                for field in SleepAssessment.fields {
                    if let raw=scores[field.number],let v=field.decoded(raw) {assessment[field.key]=v}
                }
            }
            var parts=[RecordedSleep.Segment]()
            // On the CIRQA the first level ends after START, and the final
            // one ends exactly at STOP. Reject ambiguous/incomplete level
            // streams independently of the session's own score and bounds.
            if !invalidChanges,changes.last?.0==stop {
                var edge=start
                for (time,level) in changes {
                    guard edge<time,time<=stop else{parts.removeAll();break}
                    parts.append(.init(start:date(edge),end:date(time),level:level))
                    edge=time
                }
            }
            let revision=creation.flatMap{(stop...cutoff).contains($0) ? $0:nil} ?? stop
            return .init(start:date(start),end:date(stop),revision:date(revision),segments:parts,assessment:assessment)
        }
    }

    // FIT compressed headers, monitoring short stamps and stress timestamps
    // use different clocks. Reset all anchors at each concatenated FIT header.
    private struct Clock {
        var headerTime: Int?
        var reference: Int?
        var monitoring: Int?

        mutating func resolve(_ message: Int, _ row: [Int: Int], compressed: Int?) -> Int {
            var t = row[253]
            if let offset = compressed {
                t = headerTime.map { $0 + ((offset - $0) & 31) }
            }
            if let t { headerTime = t }
            if message == 227 { t = row[1] }
            if message == 55, t == nil, let base = monitoring ?? reference {
                if let low = row[26], low < 0xffff {
                    t = base + ((low - base) & 0xffff)
                } else if let low = row[25], low < 0xff {
                    let minutes = base / 60
                    t = (minutes + ((low - minutes) & 0xff)) * 60
                }
            }
            guard let t, t >= 0x10000000, t < 0xffffffff else { return 0 }
            reference = t
            if message == 55 || message == 103 { monitoring = t }
            return t
        }
    }

    mutating func decode(_ b: [UInt8], during window: ClosedRange<Date>? = nil) -> Bool {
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
            // Same per-frame CRC as CIRQAFileAccess.valid, without requiring
            // its MainActor-isolated Bluetooth session on the reader thread.
            guard end+2 <= b.count, GFDICRC.calculate(b[pos..<(end+2)]) == 0 else { return false }
            if header == 14, number(pos+12, 2, false) != 0,
               GFDICRC.calculate(b[pos..<(pos+14)]) != 0 { return false }
            pos += header
            var defs = [Int:Definition]()
            var clock = Clock()
            var matchingMonitor = false
            var sleep=SleepFrame()
            let frameBegin=timed.count
            var row=[Int:Int]()
            var zones=[Double?]()
            while pos < end {
                if messages & 1023 == 0 && Task.isCancelled {return false}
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
                var activities=[Int](),distances=[Int]()
                row.removeAll(keepingCapacity:true)
                zones.removeAll(keepingCapacity:true)
                for f in def.fields {
                    guard pos + f.length <= end else { return false }
                    defer { pos += f.length }
                    let width: Int
                    if def.message==103 {
                        // Read only the two corresponding array slots. Never interpret
                        // a differently typed field as a daily metabolic rate.
                        switch f.id {
                        case 1 where f.base==0 && f.length>=2:
                            activities=[Int(b[pos]),Int(b[pos+1])]
                        case 3 where f.base==4 && f.length>=4 && f.length%2==0:
                            distances=[number(pos,2,def.big),number(pos+2,2,def.big)]
                        case 5 where f.base==4 && f.length==2:
                            row[5]=number(pos,2,def.big)
                        case 0,253:
                            if f.base==6 && f.length==4 {
                                let raw=number(pos,4,def.big)
                                if raw != 0xffffffff {row[f.id]=raw}
                            }
                        default:break
                        }
                        continue
                    }
                    // FIT 398.1 is float32; retain its bits, including negative offsets.
                    if def.message==398 && (f.id==1 || f.id==2) {
                        if f.base==8 && f.length==4 {row[f.id]=number(pos,4,def.big)}
                        continue
                    }
                    // FIT sleep_assessment values are scalar uint8 except
                    // average_stress_during_sleep, a uint16 scaled by 100.
                    if def.message==346 {
                        if f.id==15 {
                            guard f.base==4, f.length==2 else {continue}
                        } else if f.id==253 {
                            guard f.base==6, f.length==4 else {continue}
                        } else {
                            guard f.base==2, f.length==1 else {continue}
                        }
                    }
                    // Session elapsed time is a scalar FIT uint32 in milliseconds.
                    if def.message==18 && f.id==7 && (f.base != 6 || f.length != 4) {continue}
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
                        if def.message==18 && f.id==65 && f.base==6 {
                            zones.append(value<limit ? Double(value)/1000:nil)
                            continue
                        }
                        guard (10...12).contains(f.base) ? value > 0 : value < limit else { continue }
                        if f.length == width { row[f.id] = value }
                        else { sample(def.message, f.id, value, at: row[253] ?? 0) }
                    }
                }
                pos += def.developer
                guard pos <= end else { return false }
                let t = clock.resolve(def.message, row, compressed: compressed ? h & 31 : nil)
                if def.message == 0 {
                    matchingMonitor = expectedMonitorUnit.map {
                        $0 > 0 && row[0] == 32 && row[1] == 1 && row[2] == 5019 && row[3] == Int($0)
                    } ?? false
                }
                if matchingMonitor, def.message == 227, t > 0, t <= cutoff, t % 60 == 0,
                   row[4] == 1, let level = row[3], (0...100).contains(level),
                   def.developer == 0, def.fields.count == 5,
                   def.fields.map(\.id) == [1,0,2,3,4], def.fields.map(\.length) == [4,2,1,1,1],
                   def.fields.map(\.base) == [6,3,1,1,1], let window {
                    // The timestamp closes the preceding minute. Do not
                    // infer the value from stress or interpolate missing bytes.
                    let start = t + 631065600 - 60
                    if window.contains(Date(timeIntervalSince1970:Double(start))) {
                        if let old = minuteLevels[start], old != level { minuteLevels[start] = -1 }
                        else { minuteLevels[start] = level }
                    }
                }
                if def.message==0 || sleep.identified {
                    sleep.observe(def.message,row,time:t,definition:def,compressed:compressed)
                }
                if def.message==103,type==32,t<=cutoff,
                   let entry=BandCalorieAudit.Reference(timestamp:t,local:row[0],rate:row[5],types:activities,distances:distances) {
                    calorieReferences.append(entry)
                }
                // A Pulse Ox off-wrist status is not an oxygen observation.
                if def.message != 269 || row[2] != 0 {
                    for (field, value) in row { sample(def.message, field, value, at: t, during: window) }
                }
                if window==nil || collectReview {reviewFields(def.message,row,at:t,zones:zones)}
                accept(def.message, row, at: t)
            }
            if collectReview,sleep.sawBoundary {
                // Even a damaged event pair must not turn its endpoints into
                // legacy minute readings or leak a partial night across days.
                let other=timed[frameBegin...].filter{$0.id != "stage"}
                timed.replaceSubrange(frameBegin...,with:other)
            }
            if let record=sleep.resolve(cutoff:cutoff) {
                if collectReview {
                    sleepRecords.append(record)
                } else if sleep.assessments==1,let end=sleep.stop,!record.assessment.isEmpty {
                    reviewFields(346,sleep.scores,at:end,zones:[])
                }
            }
            pos = end + 2
        }
        return messages > 0
    }
}

extension ReviewArchive {
    // The original FIT decoder also validates all frames and header CRCs.
    // Consume a file only after the entire file was accepted.
    @discardableResult
    mutating func readFIT(_ directory:URL, monitorUnit:UInt32? = nil) throws -> CIRQAEnergyMinutes {
        var energy = CIRQAEnergyMinutes()
        let omitted:[ActivityOmissions.Key]
        do {omitted = try ActivityOmissions.read(in:directory)}
        catch {invalidRows=true;omitted=[]}
        let start=only?.start ?? lowerBound ?? .distantPast, end=only?.end ?? now
        for file in try BandFITFile.latest(in:directory) {
            try Task.checkCancellation()
            guard [0,4,15,20,28,32,44,49,68,70,72,73,79,82].contains(file.type) else {continue}
            var reader=BandFITSummary(type:file.type)
            reader.collectReview=true
            reader.expectedMonitorUnit = monitorUnit
            guard let data=try? Data(contentsOf:file.url,options:.mappedIfSafe),
                  reader.decode(Array(data),during:start...end) else {failedFiles+=1;continue}
            guard reader.type != 5 else {continue}
            energy.include(reader.minuteLevels)
            if reader.type==32 {calorieAudit.include(reader.calorieReferences,through:now)}
            if reader.type==4,let stamp=reader.created,let value=reader.profile {
                let at=Date(timeIntervalSince1970:Double(stamp)+631065600)
                if at<=now && at>=start && at<=end && at>(profileFromBand?.stamp ?? .distantPast) {
                    profileFromBand=DatedBasics(stamp:at,value:value)
                }
            }
            if file.type==72 || reader.type==72 {
                for sample in reader.fitnessSamples {add(sample)}
                continue
            }
            for item in reader.timed {
                add(item.id,at:item.date,value:item.value,recovered:true)
            }
            for sleep in reader.sleepRecords {add(sleep)}
            for sample in reader.fitnessSamples {add(sample)}
            for session in reader.recordedSessions where !omitted.contains(.init(session)) {add(session)}
            for nap in reader.recordedNaps {add(nap)}
        }
        return energy
    }
}

/// Explicit corrections belong to the local recording, never to a model number,
/// a sport, the current day, or every watch owned by the same person.
enum ActivityOmissions {
    struct Key: Codable, Hashable, Sendable {
        let start: Int64
        let timer: Int?
        let sport: Int?
        init(_ session: DayReview.Activity) {
            start=Int64(session.start.timeIntervalSince1970.rounded())
            timer=session.timerSeconds
            sport=session.sport
        }
        var date:Date { Date(timeIntervalSince1970:Double(start)) }
    }
    static func location(_ directory:URL) throws -> URL {
        let folder=directory.deletingLastPathComponent()
        guard directory.lastPathComponent=="FIT",let unit=UInt32(folder.lastPathComponent),
              unit>0,String(unit)==folder.lastPathComponent,
              folder.deletingLastPathComponent().lastPathComponent=="CIRQA",
              directory.standardizedFileURL.path==directory.resolvingSymlinksInPath().standardizedFileURL.path
        else{throw CocoaError(.fileReadInvalidFileName)}
        let url=folder.appendingPathComponent("IgnoredActivities.json")
        guard url.resolvingSymlinksInPath().standardizedFileURL.path==url.standardizedFileURL.path
        else{throw CocoaError(.fileReadNoPermission)}
        return url
    }
    static func read(in directory:URL) throws -> [Key] {
        guard directory.lastPathComponent=="FIT",
              directory.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent=="CIRQA"
        else{return []}
        let url=try location(directory)
        guard FileManager.default.fileExists(atPath:url.path) else{return []}
        let attributes=try url.resourceValues(forKeys:[.isSymbolicLinkKey,.isRegularFileKey,.fileSizeKey])
        guard attributes.isSymbolicLink != true, attributes.isRegularFile==true,
              (attributes.fileSize ?? Int.max)<1_048_576 else{throw CocoaError(.fileReadCorruptFile)}
        let keys=try JSONDecoder().decode([Key].self,from:Data(contentsOf:url))
        guard keys.count<=10000,Set(keys).count==keys.count,
              keys.allSatisfy({(631065600...4926032894).contains($0.start)}) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return keys
    }
    struct Request:Sendable {
        let restore:Bool
        let start:Date?
        init?(_ words:String,now:Date=Date(),zone:TimeZone = .current) {
            let phrase=words.replacingOccurrences(of:" ",with:"").replacingOccurrences(of:"：",with:":")
            if ["恢复上次忽略的运动","恢复上次忽略的活动"].contains(phrase) {
                restore=true;start=nil;return
            }
            guard let re=try? NSRegularExpression(pattern:#"^(忽略|恢复)(今天|昨天|[0-9]{4}-[0-9]{2}-[0-9]{2})([0-9]{1,2}):([0-9]{2})(?:的|那次|的那次)?(?:运动|活动)$"#),
                  let match=re.firstMatch(in:phrase,range:NSRange(phrase.startIndex...,in:phrase)) else{return nil}
            func part(_ n:Int)->String {(phrase as NSString).substring(with:match.range(at:n))}
            var calendar=Calendar(identifier:.gregorian);calendar.timeZone=zone
            let day=part(2)
            let fmt=DateFormatter();fmt.locale=Locale(identifier:"en_US_POSIX")
            fmt.calendar=calendar;fmt.timeZone=zone;fmt.dateFormat="yyyy-MM-dd";fmt.isLenient=false
            guard let date=(day=="今天" || day=="昨天") ? calendar.date(byAdding:.day,value:day=="今天" ? 0:-1,to:now) : fmt.date(from:day),
                  let hour=Int(part(3)),hour<24,let minute=Int(part(4)),minute<60,
                  let stamp=calendar.date(bySettingHour:hour,minute:minute,second:0,of:date,matchingPolicy:.strict),
                  calendar.isDate(date,inSameDayAs:stamp),stamp<=now else{return nil}
            restore=part(1)=="恢复";start=stamp
        }
    }
    struct Edit:Sendable {
        let original:[Key],next:[Key],message:String
        func commit(in directory:URL) throws {
            guard next != original else{return}
            guard try ActivityOmissions.read(in:directory)==original else{throw CocoaError(.fileWriteUnknown)}
            let data=try JSONEncoder().encode(next)
            guard next.count<=10000,data.count<1_048_576 else{throw CocoaError(.fileWriteOutOfSpace)}
            try GarminPrivateFile.write(data,to:ActivityOmissions.location(directory))
        }
    }
    static func prepare(_ request:Request,in directory:URL,now:Date=Date(),zone:TimeZone = .current) throws -> Edit {
        let old=try read(in:directory)
        func unchanged(_ message:String)->Edit {Edit(original:old,next:old,message:message)}
        func matches(_ key:Key)->Bool {
            guard let start=request.start else{return old.last==key}
            return (0..<60).contains(key.date.timeIntervalSince(start))
        }
        var candidates=Set<Key>()
        if request.restore { candidates=Set(old.filter(matches)) }
        else if let start=request.start {
            for file in try BandFITFile.latest(in:directory) where file.type==4 {
                try Task.checkCancellation()
                var reader=BandFITSummary(type:4);reader.collectReview=true
                guard let data=try? Data(contentsOf:file.url,options:.mappedIfSafe),
                      reader.decode(Array(data),during:start...now) else{continue}
                for session in reader.recordedSessions where session.end<=now && matches(Key(session)) {
                    candidates.insert(Key(session))
                }
            }
        }
        guard candidates.count==1,let key=candidates.first else{
            return unchanged(candidates.isEmpty ? (request.restore ? "没找到要恢复的运动。":"没找到这个时间开始的运动。"):"这一分钟有多条记录，先保留原样。")
        }
        guard request.restore || !old.contains(key) else{return unchanged("这次运动已从统计中排除。")}
        let fmt=DateFormatter();fmt.locale=Locale(identifier:"en_US_POSIX");fmt.timeZone=zone;fmt.dateFormat="M月d日HH:mm"
        let detail=fmt.string(from:key.date)+"开始的运动"
        return Edit(original:old,next:request.restore ? old.filter{$0 != key}:old+[key],
                    message:request.restore ? "已恢复"+detail+"。":"已从统计中排除"+detail+"。原文件已保留，说“恢复上次忽略的运动”可撤销。")
    }
}

enum ProfileScaleFIT {
    static func decode(_ data:Data,now:Date)->[Date:Double] {
        guard !data.isEmpty,data.count<=16*1024*1024 else{return [:]}
        var summary=BandFITSummary(type:0)
        summary.collectReview=true
        guard summary.decode(Array(data)),summary.type==9 else{return [:]}
        return summary.weights.filter{$0.key<=now}
    }
}
