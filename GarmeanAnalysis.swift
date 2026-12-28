import Foundation
import Combine
import Darwin

/// No background analysis. Only a user action can launch the CLI.
@MainActor final class GarmeanAnalysis: ObservableObject {
    @Published private(set) var busy = false
    @Published private(set) var text = ""
    @Published private(set) var error = ""

    private var process: Process?
    private var timeout: Task<Void, Never>?
    var available: Bool { Self.executable != nil }

    private static var executable: URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let paths = ["\(home)/.local/bin/codex", "\(home)/.codex/packages/standalone/current/bin/codex",
                     "/Applications/Codex.app/Contents/Resources/codex",
                     "\(home)/Applications/Codex.app/Contents/Resources/codex",
                     "/opt/homebrew/bin/codex", "/usr/local/bin/codex"]
        return paths.first(where: { fm.isExecutableFile(atPath: $0) }).map { URL(fileURLWithPath: $0) }
    }

    private static let instructions = """
    你是 Garmean 的体征数据解读助手。仅使用下方本地手环摘要，不运行任何工具、命令，不读取文件，不查询外部资料。用简体中文纯文本分「现在」「今天」「建议」三段，共 160 字以内。先概括当前读数，对照最近 15 分钟和今日已有记录，指出最有意义的变化并给出数字或时段。注明缺测和覆盖不足，只代表采样时段，不把单次值当趋势。RR 是心搏间期，不是 HRV，步数为累计值。给一个具体、低风险的观察或复测建议。不猜运动、睡眠或病因，不诊断、不开药、不编综合评分。
    """

    func run(_ model: AppModel) {
        guard !busy else { return }
        error = ""
        text = ""
        if model.preview {
            text = "现在（模拟）\n心率 72 次/分，接近最近 15 分钟均值 74。\n\n今天\n仅 09:10 至 09:45 有记录，心率 66 至 82 次/分，血氧缺测。\n\n建议\n安静坐 5 分钟后复测一次。"
            return
        }
        guard let summary = Self.summary(model, now: Date()) else {
            error = "今天尚无有效的本地手环记录，请连接手环后重试。"
            return
        }
        guard let cli = Self.executable else {
            error = "未找到 Codex CLI，请安装并登录后重试。"
            return
        }
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent("Garmean-\(UUID().uuidString)", isDirectory: true)
        let answer = directory.appendingPathComponent("answer.txt")
        let job = Process()
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            job.executableURL = cli
            job.currentDirectoryURL = directory
            job.environment = ["HOME": fm.homeDirectoryForCurrentUser.path, "USER": NSUserName(),
                               "TMPDIR": fm.temporaryDirectory.path, "LANG": "en_US.UTF-8",
                               "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin"]
            let disabled = ["apps", "plugins", "remote_plugin", "hooks", "memories", "shell_tool",
                            "shell_snapshot", "unified_exec", "multi_agent", "multi_agent_v2",
                            "image_generation", "view_image", "sleep_tool"]
            job.arguments = ["--no-daemon", "-a", "never", "exec", "--ephemeral", "--skip-git-repo-check",
                             "--ignore-user-config", "--sandbox", "read-only", "--color", "never",
                             "-c", "web_search=\"disabled\"", "-c", "mcp_servers={}", "-c", "project_doc_max_bytes=0"]
                + disabled.flatMap { ["-c", "features.\($0)=false"] }
                + ["--output-last-message", answer.path, "-"]
            let input = Pipe()
            job.standardInput = input
            job.standardOutput = FileHandle.nullDevice
            job.standardError = FileHandle.nullDevice
            // Fixed-size, seven-line summary fits in the pipe even before the child starts.
            let data = Data((Self.instructions + "\n" + summary + "\n").utf8)
            guard data.count < 8192 else { throw CocoaError(.fileWriteUnknown) }
            try input.fileHandleForWriting.write(contentsOf: data)
            try input.fileHandleForWriting.close()
            job.terminationHandler = { [weak self] finished in
                let result = finished.terminationStatus == 0
                    ? (try? String(contentsOf: answer, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
                    : nil
                try? FileManager.default.removeItem(at: directory)
                Task { @MainActor [weak self] in
                    guard let self, self.process === finished else { return }
                    self.timeout?.cancel()
                    self.timeout = nil
                    self.process = nil
                    self.busy = false
                    if let result, !result.isEmpty {
                        self.text = result
                    } else {
                        self.error = "分析未完成，请检查网络、Codex CLI 版本和登录状态后重试。"
                    }
                }
            }
            try job.run()
            process = job
            busy = true
            timeout = Task { @MainActor [weak self, weak job] in
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                guard !Task.isCancelled, let self, let job, self.process === job else { return }
                self.cancel()
                self.error = "分析超时，请稍后重试。"
            }
        } catch {
            try? fm.removeItem(at: directory)
            self.error = "无法启动 Codex，请检查本机 Codex CLI 是否可用。"
        }
    }

    func cancel() {
        timeout?.cancel()
        timeout = nil
        let job = process
        process = nil
        busy = false
        guard let job, job.isRunning else { return }
        job.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if job.isRunning { kill(job.processIdentifier, SIGKILL) }
        }
    }

    private static func summary(_ model: AppModel, now: Date) -> String? {
        let start = Calendar.current.startOfDay(for: now)
        let recentStart = max(start, now.addingTimeInterval(-900))
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = .current
        clock.dateFormat = "HH:mm"
        func time(_ date: Date) -> String { clock.string(from: date) }
        func number(_ value: Double) -> String {
            String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), value)
                .replacingOccurrences(of: ".0", with: "")
        }
        let fields: [(String, String, ClosedRange<Double>)] = [
            ("heartRate", "心率(次/分)", 1...254), ("stress", "压力(/100)", 0...100),
            ("bodyBattery", "身体电量(/100)", 0...100), ("respiration", "呼吸(次/分)", 1...126),
            ("spo2", "血氧(%)", 1...100), ("hrv", "RR(毫秒)", 1...32766),
            ("steps", "今日累计步数", 0...999999)
        ]
        typealias Reading = (date: Date, value: Double)
        func stats(_ samples: [Reading]) -> String {
            guard let first = samples.first, let last = samples.last else { return "缺测" }
            let values = samples.map(\.value)
            let mean = values.reduce(0, +) / Double(values.count)
            return "\(time(first.date))–\(time(last.date)) 共\(samples.count)个采样分钟，均\(number(mean))，范围\(number(values.min()!))–\(number(values.max()!))"
        }
        var lines = ["本地时间 00:00–\(time(now))，近15分从\(time(recentStart))起。每分钟保留最后一次，首末间可能有断档。"]
        var hasData = false
        for (id, title, valid) in fields {
            guard let kind = MetricKind(rawValue: id) else { continue }
            var minutes: [Int: Reading] = [:]
            func add(_ date: Date, _ value: Double) {
                guard date >= start, date <= now, value.isFinite, valid.contains(value) else { return }
                let minute = Int(date.timeIntervalSince(start) / 60)
                if let previous = minutes[minute], previous.date > date { return }
                minutes[minute] = (date, value)
            }
            // Step chart bars can be interval deltas. Only direct watch samples are cumulative.
            if kind != .steps, let series = model.series(for: kind, day: now), series.kind == kind {
                for point in series.points where point.origin == .watch && point.unavailable == nil {
                    if let value = point.value { add(point.timestamp, value) }
                }
            }
            var live = model.history[kind] ?? []
            if let current = model.metrics[kind] { live.append(current) }
            for sample in live where sample.kind == kind && sample.origin == .watch && sample.timestampIsMeasurement != false {
                add(sample.timestamp, sample.value)
            }
            let samples = minutes.values.sorted { $0.date < $1.date }
            guard let last = samples.last else { lines.append("\(title) 缺测"); continue }
            hasData = true
            let fresh = model.bluetooth.isConnected && now.timeIntervalSince(last.date) <= kind.definition.freshness
            let latest = "\(fresh ? "当前" : "当前缺测，上次")\(number(last.value))于\(time(last.date))"
            if kind == .steps {
                lines.append("\(title) \(latest)，不可累加或视作区间增量。")
            } else {
                let recent = samples.filter { $0.date >= recentStart }
                lines.append("\(title) \(latest)；近15分 \(stats(recent))；今日 \(stats(samples))")
            }
        }
        return hasData ? lines.joined(separator: "\n") : nil
    }
}
