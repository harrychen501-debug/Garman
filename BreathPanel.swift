import AppKit
import Combine
import SwiftUI

/// A page inside the existing popover. Closing or sleeping pauses the
/// guide; it never holds the Mac awake and never sends requests to the band.
@MainActor struct BreathPanel:View {
    @ObservedObject var model:AppModel
    @ObservedObject var band:WatchBluetooth
    let online:Bool
    let initial:BreathPlan?
    let close:()->Void
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var trial:BreathTrial?
    @State private var hover:Int?
    @State private var started=false
    private var uptime:Double {ProcessInfo.processInfo.systemUptime}
    private var demo:Bool {model.preview}
    private var snapshot:Bool {
        demo && PulseRuntime.isDevelopmentBuild && CommandLine.arguments.contains("--render-preview")
    }
    private var unit:String? {
        if demo {return online ? "preview":nil}
        guard band.isConnected,let id=band.bandArchiveID,band.pairedBandID==id else{return nil}
        return id
    }
    private var canRead:Bool {
        unit != nil && (demo || (band.batteryCharging != true && !model.isMaintainingLocalStorage && !model.isClearingReadingHistory))
    }
    private func samples(_ run:BreathTrial,_ now:Date)->[BreathTrial.Metric:(Date,Double)] {
        guard canRead,unit==run.device else{return [:]}
        if demo {
            let late=run.stage == .after || run.stage == .summary
            return [.heartRate:(now,late ? 68:71),.stress:(now,late ? 42:56),.respiration:(now,late ? 12.6:15.6)]
        }
        var values=[BreathTrial.Metric:(Date,Double)]()
        guard let since=band.connectedSince else{return [:]}
        for m in BreathTrial.Metric.allCases {
            guard let key=MetricKind(rawValue:m.rawValue),let point=model.metrics[key],
                  point.origin == .watch,point.timestampIsMeasurement != false,
                  point.timestamp>=since,(0...key.definition.freshness).contains(now.timeIntervalSince(point.timestamp)),
                  m.valid(point.value) else{continue}
            values[m]=(point.timestamp,point.value)
        }
        return values
    }
    private func observe(_ run:inout BreathTrial,_ now:Date) {
        guard run.stage == .prepare || run.stage == .after else{return}
        for (m,(stamp,value)) in samples(run,now) {
            run.record(m,value:value,stamp:stamp,now:now,device:unit)
        }
    }
    private func start(_ plan:BreathPlan) {
        hover=nil
        let now=Date()
        var run=BreathTrial(plan,device:unit,time:uptime,wall:now)
        observe(&run,now)
        trial=run
    }
    private func cancel() {trial=nil;hover=nil}
    private func tick() {
        guard var run=trial,model.menuPresented,!run.paused,run.stage != .summary else{return}
        let now=Date()
        run.tick(uptime,wall:now)
        observe(&run,now)
        trial=run
    }
    private func pause() {
        guard var run=trial,run.stage != .summary,!run.paused else{return}
        run.pause(uptime,wall:Date());trial=run
    }
    private func toggle() {
        guard var run=trial else{return}
        if run.paused {run.resume(uptime,wall:Date());trial=run}
        else {pause()}
    }
    private func advance() {
        guard var run=trial else{return}
        let now=Date()
        observe(&run,now)
        if run.stage == .prepare && !run.paused {
            for (key,(stamp,value)) in samples(run,now) {
                run.recentBefore(key,value:value,stamp:stamp,now:now,device:unit)
            }
        }
        run.advance(uptime,wall:now)
        hover=nil;trial=run
    }
    private func firstAction() {
        guard let run=trial else{return}
        if run.paused {toggle();return}
        switch run.stage {
        case .prepare,.after:cancel()
        case .guide:toggle()
        case .summary:start(run.plan)
        }
    }
    private func secondAction() {
        guard let run=trial else{return}
        if run.stage == .summary {close()} else {advance()}
    }
    private func target(_ id:Int,_ text:String,x:Int,y:Int,w:Int,h:Int,_ action:@escaping ()->Void)->some View {
        Button(action:action) {
            Color.clear.frame(width:CGFloat(w)*1.5,height:CGFloat(h)*1.5).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(text)
         .onHover {inside in if inside {hover=id} else if hover==id {hover=nil}}
         .offset(x:CGFloat(x)*1.5,y:CGFloat(y)*1.5)
    }
    @ViewBuilder private var content:some View {
        if let run=trial {
            let live=samples(run,Date()).mapValues{$0.1}
            let controls=BreathDial.controls(run)
            let title=BreathDial.label(run)+"，"+BreathDial.detail(run)
            BreathDial.draw(run,live:live,reduce:reduce,hover:hover).image
                .accessibilityLabel(run.plan.name+"，"+title)
                .accessibilityValue(run.stage == .summary ? BreathPlan.clock(Int(run.practiced)):BreathPlan.clock(run.remaining))
            if run.stage == .summary {
                target(-1,"返回选课",x:8,y:0,w:65,h:35,cancel)
            }
            target(0,controls.0,x:BreathDial.left,y:BreathDial.buttons,w:BreathDial.buttonWidth,h:BreathDial.buttonHeight,firstAction)
            target(1,controls.1,x:BreathDial.right,y:BreathDial.buttons,w:BreathDial.buttonWidth,h:BreathDial.buttonHeight,secondAction)
            if !snapshot && model.menuPresented && !run.paused && run.stage != .summary {
                Color.clear.frame(width:1,height:1).allowsHitTesting(false).accessibilityHidden(true)
                    .task(id:reduce) {
                        while !Task.isCancelled {
                            do {try await Task.sleep(nanoseconds:reduce ? 250_000_000:100_000_000)}catch{return}
                            guard !Task.isCancelled else{return}
                            tick()
                        }
                    }
            }
        } else {
            BreathDial.picker(hover:hover,connected:canRead).image
                .accessibilityLabel("呼吸训练。"+BreathDial.pickerCopy)
            target(-1,"返回主页",x:8,y:0,w:65,h:35,close)
            ForEach(BreathPlan.allCases.indices,id:\.self){i in
                let plan=BreathPlan.allCases[i]
                target(i,plan.name+"，"+BreathPlan.clock(plan.duration)+"，"+plan.explanation,
                       x:14,y:BreathDial.first+i*BreathDial.pitch,w:BreathDial.width-28,h:BreathDial.pitch) {start(plan)}
            }
        }
    }
    var body:some View {
        ZStack(alignment:.topLeading) {content}
          .frame(width:CGFloat(BreathDial.width)*1.5,height:CGFloat(BreathDial.height)*1.5,alignment:.topLeading)
          .onAppear {
              guard !started else{return}
              started=true
              if let initial {start(initial)}
              if snapshot {showcase()}
          }
          .onReceive(model.$menuPresented.removeDuplicates()){ on in if !on {pause()} }
          .onChange(of:band.pairedBandID){_,_ in if !demo {cancel()}}
          .onChange(of:unit) {_,id in
              if !demo,let id,let owner=trial?.device,id != owner {cancel()}
          }
          .onChange(of:model.localHistoryGeneration){_,_ in cancel()}
          .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)){_ in pause()}
          .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.screensDidSleepNotification)){_ in pause()}
          .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.sessionDidResignActiveNotification)){_ in pause()}
          .onExitCommand {
              if let run=trial,run.stage == .guide && !run.paused {pause()}
              else if trial != nil {cancel()} else {close()}
          }
    }

    private func showcase() {
        let args=CommandLine.arguments
        let summary=args.contains("--breath-result-showcase")
        guard summary || args.contains("--breath-run-showcase") || args.contains("--breath-pause-showcase") else{return}
        let t=Date()
        var r=BreathTrial(.quick,device:unit,time:0,wall:t)
        observe(&r,t)
        r.advance(0,wall:t)
        let n=summary ? r.plan.duration:2
        for i in 1...n {r.tick(Double(i),wall:t.addingTimeInterval(Double(i)))}
        if summary {
            observe(&r,t.addingTimeInterval(Double(n)))
            r.advance(Double(n),wall:t.addingTimeInterval(Double(n)))
        } else if args.contains("--breath-pause-showcase") {r.pause(2,wall:t)}
        trial=r
    }
}
