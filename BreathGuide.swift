import Foundation

/// Segment lengths and counts from the four CIRQA workouts. A phase changes
/// only at a real time boundary, never after an arbitrary number of frames.
enum BreathPlan: String, Codable, CaseIterable, Sendable {
    case quick, windDown, even, focus
    struct Block: Sendable, Equatable {
        let inhale, full, exhale, empty, count: Int
        init(_ inhale:Int,_ full:Int,_ exhale:Int,_ empty:Int,_ count:Int) {
            self.inhale=inhale; self.full=full; self.exhale=exhale; self.empty=empty; self.count=count
        }
        var cycle: Int { inhale+full+exhale+empty }
        var seconds: Int { cycle*count }
    }
    var name:String {
        switch self {
        case .quick: return "快速放松"
        case .windDown: return "睡前放松"
        case .even: return "连贯呼吸"
        case .focus: return "放松专注"
        }
    }
    var explanation:String {
        switch self {
        case .quick: return "吸气、停、呼气、停，各4秒"
        case .windDown: return "慢慢延长呼气，最后吸4秒、停7秒、呼8秒"
        case .even: return "吸气和呼气一样长，从4秒慢慢放到6秒"
        case .focus: return "吸气、停、呼气、停，从每段3秒到4秒"
        }
    }
    var blocks:[Block] {
        switch self {
        case .quick: return [.init(4,4,4,4,19)]
        case .windDown: return [.init(3,6,6,0,4),.init(4,6,7,0,8),.init(4,7,8,0,23)]
        case .even: return [.init(4,0,4,0,23),.init(5,0,5,0,30),.init(6,0,6,0,35)]
        case .focus: return [.init(3,3,3,3,25),.init(4,4,4,4,38)]
        }
    }
    var duration:Int { blocks.reduce(0){$0+$1.seconds} }
    var cycles:Int { blocks.reduce(0){$0+$1.count} }
    static func clock(_ input:Int)->String {
        let seconds=max(0,input)
        return String(format:"%02d:%02d",seconds/60,seconds%60)
    }
    enum Phase: Int, Sendable {
        case inhale, full, exhale, empty
        var title:String {
            switch self {
            case .inhale:return "吸气"
            case .exhale:return "呼气"
            case .full,.empty:return "停留"
            }
        }
        var hint:String {
            switch self {
            case .inhale: return "慢慢吸气"
            case .full: return "吸气后停留"
            case .exhale: return "缓缓呼气"
            case .empty: return "呼气后停留"
            }
        }
    }
    struct Cue: Sendable {
        let phase:Phase, seconds:Int, left:Int, cycle:Int, expansion:Double
    }
    func cue(_ elapsed:TimeInterval)->Cue? {
        guard elapsed.isFinite,elapsed>=0,elapsed<Double(duration) else{return nil}
        var t=elapsed, prior=0
        for block in blocks {
            if t>=Double(block.seconds) {
                prior+=block.count;t-=Double(block.seconds);continue
            }
            let round=Int(t)/block.cycle
            t-=Double(round*block.cycle)
            for (phase,length) in [(Phase.inhale,block.inhale),(.full,block.full),(.exhale,block.exhale),(.empty,block.empty)] where length>0 {
                if t>=Double(length) {t-=Double(length);continue}
                let wave=0.5-0.5*cos(Double.pi*t/Double(length))
                let height:Double
                switch phase {
                case .inhale:height=wave
                case .full:height=1
                case .exhale:height=1-wave
                case .empty:height=0
                }
                return Cue(phase:phase,seconds:length,left:length-Int(t),cycle:prior+round+1,expansion:height)
            }
        }
        return nil
    }
    static func command(_ words:String)->BreathPlan? {
        var s=words.replacingOccurrences(of:" ",with:"")
        for prefix in ["带我做一次","带我做","我要做","来一次","开始","打开","做一次","来个","做"] where s.hasPrefix(prefix) {
            s=String(s.dropFirst(prefix.count));break
        }
        switch s {
        case "快速放松","快速放松训练","5分钟呼吸训练","5分钟的呼吸训练","五分钟呼吸训练","放松和专注（短）":return .quick
        case "睡前放松","睡前呼吸","平静呼吸","睡前呼吸训练","10分钟呼吸训练":return .windDown
        case "连贯呼吸","连贯呼吸训练","等长呼吸":return .even
        case "放松专注","放松和专注","放松与专注","箱式呼吸":return .focus
        default:return nil
        }
    }

    /// Three recent, consecutive minute buckets. Sparse data, movement and
    /// a single spike must not turn the breathing shortcut into a suggestion.
    static func offer(stress:[(Date,Double)],steps:[(Date,Double)],at now:Date)->Bool {
        let current=Int(floor(now.timeIntervalSince1970/60))
        var minutes=[Int:(Date,Double)]()
        for (date,value) in stress where (0...100).contains(value) && (0...240).contains(now.timeIntervalSince(date)) {
            let k=Int(floor(date.timeIntervalSince1970/60))
            if minutes[k].map({$0.0>=date}) != true {minutes[k]=(date,value)}
        }
        guard let end=minutes.keys.max(),end>=current-1,
              (end-2...end).allSatisfy({(minutes[$0]?.1 ?? -1)>=51}),
              let last=minutes[end],let first=minutes[end-2],
              now.timeIntervalSince(last.0)<=90,last.0.timeIntervalSince(first.0)>=100 else{return false}
        let recent=steps.filter{(0...180).contains(now.timeIntervalSince($0.0)) && (0...200000).contains($0.1)}
            .sorted{$0.0<$1.0}
        if let a=recent.first,let b=recent.last,b.1<a.1 || b.1-a.1>=12 {return false}
        if zip(recent,recent.dropFirst()).contains(where:{$0.1>$1.1}) {return false}
        return true
    }
}

/// Observation windows contain real watch timestamps only. No coach pace
/// is ever inserted in a sensor history. Each timestamp contributes once.
struct BreathTrial: Sendable {
    enum Stage:Equatable,Sendable {case prepare,guide,after,summary}
    enum Metric:String,CaseIterable,Codable,Sendable {
        case heartRate,stress,respiration
        var label:String {
            switch self {case .heartRate:return "心率";case .stress:return "压力";case .respiration:return "呼吸频率"}
        }
        var unit:String {
            switch self {case .heartRate:return "次/分";case .stress:return "";case .respiration:return "次/分"}
        }
        func valid(_ x:Double)->Bool {
            guard x.isFinite else{return false}
            switch self {
            case .heartRate:return (1...254).contains(x)
            case .stress:return (0...100).contains(x)
            case .respiration:return (1...126).contains(x)
            }
        }
        func text(_ x:Double?)->String {
            guard let x,x.isFinite else{return "--"}
            return String(format:self == .respiration ? "%.1f":"%.0f",locale:Locale(identifier:"en_US_POSIX"),x)
        }
    }
    struct Window:Sendable {
        private var readings=[Metric:[Date:Double]]()
        mutating func receive(_ key:Metric,_ value:Double,_ date:Date) {
            guard key.valid(value),readings[key]?.count ?? 0 < 240 else{return}
            readings[key,default:[:]][date]=value
        }
        func mean(_ key:Metric)->Double? {
            guard let points=readings[key]?.values,!points.isEmpty else{return nil}
            return points.reduce(0,+)/Double(points.count)
        }
        var hasData:Bool { !readings.isEmpty }
    }
    let plan:BreathPlan
    let device:String?
    private(set) var stage=Stage.prepare
    private(set) var paused=false
    private(set) var elapsed:TimeInterval=0
    private(set) var practiced:TimeInterval=0
    private(set) var before=Window()
    private(set) var after=Window()
    private var interrupted=false
    private(set) var last:TimeInterval
    private(set) var since:Date
    static let observation=30
    init(_ plan:BreathPlan,device:String?,time:TimeInterval,wall:Date) {
        self.plan=plan;self.device=device;last=time;since=wall
    }
    var duration:Int { stage == .guide ? plan.duration:Self.observation }
    var remaining:Int { stage == .summary ? 0:max(0,duration-Int(elapsed)) }
    var completed:Bool {practiced >= Double(plan.duration)}
    var cue:BreathPlan.Cue? {stage == .guide ? plan.cue(elapsed):nil}
    var progress:Double {stage == .summary ? 1:min(1,elapsed/Double(duration))}
    // When the user skips preparation, a recent, measured sample can fill
    // an otherwise empty column. Never borrow data from a previous link.
    mutating func recentBefore(_ key:Metric,value:Double,stamp:Date,now:Date,device other:String?) {
        guard stage == .prepare,!paused,!interrupted,let device,device==other,before.mean(key)==nil,
              stamp<since,(0...Double(Self.observation)).contains(now.timeIntervalSince(stamp)) else{return}
        before.receive(key,value,stamp)
    }
    mutating func record(_ key:Metric,value:Double,stamp:Date,now:Date,device other:String?) {
        guard !paused,let device,device==other,stage == .prepare || stage == .after,
              stamp>=since,stamp<=now,now.timeIntervalSince(stamp)<=Double(Self.observation)
        else{return}
        if stage == .prepare {before.receive(key,value,stamp)}
        else {after.receive(key,value,stamp)}
    }
    mutating func tick(_ time:TimeInterval,wall:Date) {
        guard !paused,stage != .summary,time.isFinite,time>=last else{return}
        let delta=time-last;last=time
        // A sleeping or blocked Mac must not silently "complete" a course.
        guard delta<4 else{paused=true;interrupted=true;return}
        elapsed+=delta
        if stage == .guide {practiced=min(elapsed,Double(plan.duration))}
        if elapsed>=Double(duration) {
            let extra=elapsed-Double(duration)
            advance(time,wall:wall.addingTimeInterval(-extra))
            if stage != .summary {elapsed=extra;if stage == .guide {practiced=extra}}
        }
    }
    mutating func pause(_ time:TimeInterval,wall:Date) {
        guard !paused,stage != .summary else{return}
        tick(time,wall:wall);paused=stage != .summary
    }
    mutating func resume(_ time:TimeInterval,wall:Date) {
        guard paused,stage != .summary else{return}
        guard time.isFinite,time>=last else{return}
        interrupted=true
        if stage == .prepare || stage == .after {
            if stage == .prepare {before=Window()} else {after=Window()}
            elapsed=0
        }
        paused=false;last=time;since=wall
    }
    mutating func advance(_ time:TimeInterval,wall:Date) {
        switch stage {
        case .prepare:stage = .guide
        case .guide:stage = .after
        case .after:stage = .summary
        case .summary:return
        }
        elapsed=0;paused=false;last=time;since=wall
    }
    var outcome:String {
        guard practiced>=Double(plan.blocks[0].cycle) else{return "这次还没练完第一轮"}
        func trend(_ m:Metric)->Int? {
            guard let x=before.mean(m),let y=after.mean(m),
                  let a=Double(m.text(x)),let b=Double(m.text(y)) else{return nil}
            return a==b ? 0:(a<b ? 1:-1)
        }
        let heart=trend(.heartRate),breath=trend(.respiration),stress=trend(.stress)
        if heart == -1 && breath == -1 {
            if stress == -1 {return "练完后，心跳和呼吸都慢了，压力也降了"}
            if stress == 1 {return "心跳和呼吸慢了，压力却比练习前高"}
            return "练完后，心跳和呼吸都比开始前慢"
        }
        if heart == -1 && stress == -1 {return "练完后，心跳慢了，压力也降了"}
        if breath == -1 && stress == -1 {return "练完后，呼吸放慢，压力也降了"}
        if heart == 1 && stress == 1 {return "练完后，心跳更快，压力也比开始前高"}
        if heart == 1 && breath == 1 {return "练完后，心跳和呼吸都比开始前快"}
        var phrases=[String]()
        if let breath,breath != 0 {phrases.append(breath<0 ? "呼吸慢了":"呼吸快了")}
        if let heart,heart != 0 {phrases.append(heart<0 ? "心跳慢了":"心跳快了")}
        if let stress,stress != 0 {phrases.append(stress<0 ? "压力降低了":"压力升高了")}
        if !phrases.isEmpty {return "练完后，"+phrases.joined(separator:"，")}
        if heart==nil && breath==nil && stress==nil {return "这次手环没有记录到可对比的读数"}
        return "能对比的读数和开始前一样"
    }
}
