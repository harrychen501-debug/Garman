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

    @Published private(set) var packet:AnalysisPacket?
    @Published private(set) var preparing=false
    private var reader:Task<Void,Never>?
    private var request=UUID()
    private var preparedFor:String?
    private var preparedOnline=false
    private var preparedHistory:UUID?
    private var preparedLink:Date?
    private var preparedZone:TimeZone?

    /// Only a button action can enter here. The review button never starts Codex.
    func run(_ model:AppModel,inspectOnly:Bool=false,mode:InstrumentDemo = .resting,online:Bool=true,question raw:String?=nil) {
        guard !busy else {return}
        error="";text="";packet=nil
        let question=raw.flatMap(AnalysisPacket.cleanQuestion)
        guard raw == nil || question != nil else {
            error="请输入 1 到 200 字的问题。";return
        }
        let instructions:String
        do { instructions=try AnalysisPacket.loadInstructions() }
        catch {self.error="无法读取随应用打包的分析提示词。";return}
        if model.preview {
            packet=mode.evidence(connected:online,instructions:instructions)
            packet?.question=question
            if !inspectOnly {sendPrepared(model,mode:mode,online:online)}
            return
        }
        guard !model.isClearingReadingHistory,!model.isMaintainingLocalStorage,
              let device=model.bluetooth.reviewArchiveID else {
            error="请先连接并识别你的手环。未向 Codex 发送数据。";return
        }
        let now=Date(),root=AppPaths.root,zone=TimeZone.current
        let generation=model.localHistoryGeneration,link=model.bluetooth.connectedSince
        let token=UUID()
        request=token
        let hrv=model.liveVariability(at:now)
        var live=LiveSnapshot(connected:model.bluetooth.isConnected,variability:hrv.value,recentHRV:hrv.recent)
        var recent=[(String,Date,Double)]()
        if let since=model.bluetooth.connectedSince,live.connected,model.bluetooth.bandArchiveID==device {
            for key in Instrument.ids + ["intensityMinutes"] {
                guard let kind=MetricKind(rawValue:key) else {continue}
                for p in model.history[kind] ?? [] where p.origin == .watch && p.timestamp>=since && p.timestamp<=now && p.timestampIsMeasurement != false {
                    recent.append((key,p.timestamp,p.value))
                }
                guard let p=model.metrics[kind],p.origin == .watch,p.timestamp>=since,p.timestamp<=now,
                      p.timestampIsMeasurement != false,p.value.isFinite,model.display(kind) != "—",
                      now.timeIntervalSince(p.timestamp)<=kind.definition.freshness else {continue}
                live.values[key]=DayReview.Reading(date:p.timestamp,value:p.value,recovered:false)
            }
        }
        busy=true;preparing=true
        let work=Task.detached(priority:.userInitiated) { [live,recent] in
            var archive=try ReviewArchive.load(root:root,device:device,now:now,zone:zone)
            for (key,date,value) in recent {archive.add(key,at:date,value:value,recovered:false)}
            for (key,item) in live.values {archive.add(key,at:item.date,value:item.value,recovered:false)}
            try Task.checkCancellation()
            return PersonalAnalysis.make(archive,live:live,instructions:instructions,question:question)
        }
        reader=Task { @MainActor [weak self,weak model] in
            let result=await withTaskCancellationHandler(operation:{await work.result},onCancel:{work.cancel()})
            guard let self,let model,self.request==token,!Task.isCancelled else {return}
            self.reader=nil;self.busy=false;self.preparing=false
            guard model.localHistoryGeneration==generation,model.bluetooth.reviewArchiveID==device,
                  link==model.bluetooth.connectedSince,model.bluetooth.isConnected==live.connected,
                  !model.isMaintainingLocalStorage,!model.isClearingReadingHistory,TimeZone.current==zone else {
                self.error="手环、时区或本机记录已更改，请重新分析。";return
            }
            switch result {
            case .success(let packet):
                self.packet=packet;self.preparedFor=device;self.preparedOnline=live.connected
                self.preparedHistory=generation;self.preparedLink=link;self.preparedZone=zone
                if !inspectOnly { self.sendPrepared(model) }
            case .failure: self.error="无法读取本机记录，未向 Codex 发送数据。"
            }
        }
    }

    func sendPrepared(_ model:AppModel,mode:InstrumentDemo = .resting,online:Bool=true) {
        guard !busy,let packet else {return}
        error=""
        if model.preview {
            text=packet.question.map {mode.reply(to:$0,connected:online)} ?? mode.answer(connected:online)
            return
        }
        guard packet.hasEvidence else {
            error=packet.question == nil ? "今天尚无有效样本。历史不能代替当前读数，未发送摘要。" : "没有可用的手环记录，未发送问题。"
            return
        }
        guard packet.valid(at:Date()),preparedFor==model.bluetooth.reviewArchiveID,
              preparedHistory==model.localHistoryGeneration,preparedZone==TimeZone.current,
              preparedLink==model.bluetooth.connectedSince,
              preparedOnline==model.bluetooth.isConnected,!model.isMaintainingLocalStorage,!model.isClearingReadingHistory else {
            error="快照已过期或连接状态改变，请重新生成摘要。";return
        }
        start(packet,model:model)
    }

    private func start(_ packet: AnalysisPacket, model: AppModel) {
        guard let cli=Self.executable else {error="未找到 Codex CLI，请安装并登录后重试。";return}
        do {
            let job=try CodexSummaryJob(executable:cli,packet:packet)
            let output=job.answer
            job.process.terminationHandler={ [weak self, weak model] finished in
                let result=CodexSummaryJob.finish(output,success:finished.terminationStatus==0)
                Task { @MainActor [weak self] in
                    guard let self,self.process === finished else {return}
                    self.timeout?.cancel();self.timeout=nil;self.process=nil;self.busy=false
                    guard let result else {
                        self.error="分析未完成，请检查网络、Codex CLI 版本和登录状态。";return
                    }
                    guard let model, self.preparedFor==model.bluetooth.reviewArchiveID,
                          self.preparedHistory==model.localHistoryGeneration,
                          self.preparedZone==TimeZone.current,
                          !model.isMaintainingLocalStorage,!model.isClearingReadingHistory else {
                        self.error="手环或本机记录已更改，请重新分析。";return
                    }
                    if let reading=DailyObservations.filter(result) {
                        self.text=reading
                    } else {
                        self.error="这段时间没有新的发现。"
                    }
                }
            }
            try job.start()
            process=job.process;busy=true
            timeout=Task { @MainActor [weak self,weak child=job.process] in
                try? await Task.sleep(nanoseconds:packet.question == nil ? 300_000_000_000 : 180_000_000_000)
                guard !Task.isCancelled,let self,let child,self.process === child else {return}
                self.cancel();self.error="分析超时，请稍后再试。"
            }
        } catch {self.error="无法启动本机 Codex，或输入超出安全长度。"}
    }
    func cancel() {
        request=UUID()
        reader?.cancel();reader=nil
        timeout?.cancel();timeout=nil
        let job=process
        process=nil;busy=false;preparing=false
        guard let job,job.isRunning else {return}
        job.terminate()
        DispatchQueue.global().asyncAfter(deadline:.now()+2) {if job.isRunning {kill(job.processIdentifier,SIGKILL)}}
    }
    func reset() {
        cancel();packet=nil;text="";error="";preparedFor=nil
        preparedHistory=nil;preparedLink=nil;preparedZone=nil
    }
}
