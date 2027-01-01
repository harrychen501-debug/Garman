import Foundation

/// The guide uses the dashboard's existing matrix, palette and depth-tested mesh.
enum BreathDial {
    static let height=340
    static let width=Instrument.homeWidth
    static let first=56, pitch=59
    static let buttons=292
    static let left=14,right=223,buttonWidth=199,buttonHeight=34
    static let rightEdge=width-14
    static let pickerCopy="选一项开始，练习前后各留30秒自然呼吸"
    static func label(_ trial:BreathTrial)->String {
        if trial.paused { return "已暂停" }
        switch trial.stage {
        case .prepare:return "准备"
        case .guide:return trial.cue?.phase.title ?? "呼吸"
        case .after:return "放松"
        case .summary:return trial.completed ? "练习完成":"提前结束"
        }
    }
    static func controls(_ trial:BreathTrial)->(String,String) {
        let toggle=trial.paused ? "继续":"暂停"
        switch trial.stage {
        case .prepare:return (trial.paused ? "继续":"返回选课","直接开始")
        case .guide:return (toggle,"结束练习")
        case .after:return (trial.paused ? "继续":"返回选课","查看结果")
        case .summary:return ("再练一次","回到主页")
        }
    }
    static func detail(_ trial:BreathTrial)->String {
        if trial.paused{return "准备好再继续"}
        switch trial.stage {
        case .prepare:return "先自然呼吸，记录练习前的状态"
        case .after:return "恢复自然呼吸，记录练习后的状态"
        case .guide:
            guard let cue=trial.cue else{return ""}
            return "第\(cue.cycle)/\(trial.plan.cycles)轮   "+cue.phase.hint+"   "+String(cue.seconds)+"秒"
        case .summary:return trial.outcome
        }
    }
    static func picker(hover:Int?=nil,connected:Bool=true)->Instrument {
        var p=Instrument(height,columns:width)
        p.breathBack("主页",hover == -1)
        p.center("呼吸训练",width/2,12,7,12)
        p.center(pickerCopy,width/2,33,10)
        p.rule(first)
        for (i,plan) in BreathPlan.allCases.enumerated() {
            let y=first+i*pitch,h=hover==i
            if h { for row in y+1..<y+pitch { for x in 14..<rightEdge {p.dot(x,row,16)} } }
            // A small pictogram of the first cycle of each breathing pattern.
            let b=plan.blocks[0]
            for j in 0...38 {
                let t=Double(j)/38.0*Double(b.cycle)
                let rise=plan.cue(t)?.expansion ?? 0
                let fixed=Int((rise*16).rounded())
                let x=24+j
                if j%3==0 {for k in 0...fixed {p.dot(x,y+37-k,2)}}
                p.dot(x,y+37-fixed,h ? 6:7)
                if j%10==0 {p.dot(x,y+42,14)}
            }
            p.leading(plan.name,80,y+12,h ? 7:9,12)
            p.leading(plan.explanation,80,y+34,10)
            p.center(BreathPlan.clock(plan.duration),359,y+22,7,12)
            p.breathChevron(404,y+24,forward:true,ink:h ? 6:5)
            p.rule(y+pitch)
        }
        p.center(connected ? "跟着人物呼吸，按自己的节奏随时暂停":"可以跟练，戴好并连接手环后可看前后变化",width/2,310,10)
        return p
    }
    static func draw(_ trial:BreathTrial, live:[BreathTrial.Metric:Double],reduce:Bool=false,
                     hover:Int?=nil,figure:Bool=true)->Instrument {
        var p=Instrument(height,columns:width)
        let mid=width/2,done=trial.stage == .summary
        let text=controls(trial),color=trial.paused ? 11:7
        if done {
            p.breathBack("选课",hover == -1)
        } else {
            let status:String
            switch trial.stage {
            case .prepare:status="练习前"
            case .guide:status="剩余 "+BreathPlan.clock(trial.remaining)
            case .after:status="练习后"
            case .summary:status=""
            }
            p.leading(status,16,14,10)
        }
        p.center(trial.plan.name,mid,13,7,12)
        let stamp=done ? BreathPlan.clock(Int(trial.practiced)) : (trial.stage == .guide ? "跟着人物呼吸":"自然呼吸")
        let x=rightEdge-Instrument.width(stamp)-1
        p.label(stamp,x,14,10)
        p.rule(36)
        if done {
            p.center(label(trial),mid,55,7,12,2)
            p.center("练习前",207,100,10)
            p.center("练习后",341,100,10)
            p.rule(118)
            for (i,m) in BreathTrial.Metric.allCases.enumerated() {
                let y=119+i*42
                let ink=[8,11,7][i]
                p.icon(Instrument.metricIcons[[0,5,1][i]],30,y+16,ink)
                p.leading(m.label,47,y+15,9)
                if !m.unit.isEmpty {p.leading(m.unit,95,y+17,10,8)}
                let a=trial.before.mean(m),b=trial.after.mean(m)
                p.center(m.text(a),207,y+11,a==nil ? 14:9,10,2)
                p.center(m.text(b),341,y+11,b==nil ? 14:7,10,2)
                if a != nil && b != nil {p.breathChevron(273,y+16,forward:true,ink:14)}
                p.rule(y+41)
            }
            p.center(trial.outcome,mid,262,9)
        } else {
            let cue=trial.cue
            let level=reduce ? 0:cue?.expansion ?? 0
            let r=86.0+level*16.0
            let cy=150
            for i in 0..<360 {
                let a=Double(i)*Double.pi/180
                let x=Double(mid),y=Double(cy)
                if i%3==0 {
                    let length=i%15==0 ? 4:1
                    for j in 0..<length {
                        p.dot(Int((x+(105.0-Double(j))*sin(a)).rounded()),Int((y-(105.0-Double(j))*cos(a)).rounded()),i%15==0 ? 14:2)
                    }
                }
                if i%2==0 {
                    p.dot(Int((x+r*sin(a)).rounded()),Int((y-r*cos(a)).rounded()),trial.paused ? 14:level>0.65 ? 5:3)
                }
            }
            if figure {
                let heartbeat=BodyFeedback(seconds:trial.elapsed,heart:live[.heartRate],respiration:nil,energy:nil,stepAge:nil,
                                          reduceMotion:reduce || trial.paused,handActivity:0)
                let pixels=ScanBody.render(0,expansion:level,guide:true)
                for (i,cell) in pixels.enumerated() where cell != 0 {
                    var ink=Int(heartbeat.ink(cell))
                    if cell>>3 == 1 && level>0 {ink=min(7,ink+Int((level*3).rounded()))}
                    p.dot(mid-68+i%136,cy-104+i/136,ink)
                }
            }
            p.center(label(trial),61,97,color,12,2)
            let seconds=cue?.left ?? trial.remaining
            p.center(String(seconds),61,139,9,12,4)
            p.center("秒",61,198,10)
            for (i,key) in [BreathTrial.Metric.heartRate,.stress].enumerated() {
                let y=91+i*71
                p.icon(Instrument.metricIcons[i==0 ? 0:5],356,y+1,i==0 ? 8:11)
                p.leading(key.label,371,y,10)
                p.center(key.text(live[key]),374,y+20,live[key] == nil ? 14:9,12,2)
                if i==0 { p.center("bpm",374,y+47,10,8) }
            }
            p.center(detail(trial),mid,264,trial.paused ? 11:9)
            for k in 0..<(width-28) { p.dot(14+k,282,Double(k)<trial.progress*Double(width-28) ? color:1) }
        }
        p.breathButton(text.0,left,lit:hover==0,primary:trial.stage == .guide)
        p.breathButton(text.1,right,lit:hover==1,primary:trial.stage != .guide)
        return p
    }
}

private extension Instrument {
    mutating func breathChevron(_ x:Int,_ y:Int,forward:Bool,ink:Int) {
        for k in 0...5 {
            dot(x+(forward ? k:-k),y+k,ink);dot(x+(forward ? k:-k),y+10-k,ink)
        }
    }
    mutating func breathBack(_ label:String,_ lit:Bool) {
        breathChevron(21,13,forward:false,ink:lit ? 9:7)
        leading(label,29,13,lit ? 9:7)
    }
    mutating func breathButton(_ title:String,_ x:Int,lit:Bool,primary:Bool) {
        let w=BreathDial.buttonWidth,h=BreathDial.buttonHeight,y=BreathDial.buttons
        let edge=lit ? 7:(primary ? 4:14)
        for row in 0..<h {
            for col in 0..<w {
                if row==0 || row==h-1 || col==0 || col==w-1 {dot(x+col,y+row,edge)}
                else if lit || primary {dot(x+col,y+row,lit ? 2:16)}
            }
        }
        center(title,x+w/2,y+11,lit || !primary ? 9:7,12)
    }
}
