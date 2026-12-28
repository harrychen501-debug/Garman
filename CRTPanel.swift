import CoreText
import SwiftUI
import AppKit

private enum Phosphor {
    static let yellow = Color(red:0.92,green:1,blue:0.37)
    static let mint = Color(red:0.34,green:1,blue:0.77)
    static let orange = Color(red:1,green:0.66,blue:0.26)
    static let blue = Color(red:0.30,green:0.84,blue:1)
    static let lilac = Color(red:0.77,green:0.64,blue:1)
    static let pink = Color(red:1,green:0.39,blue:0.48)
    static let ice = Color(red:0.86,green:0.98,blue:0.96)
    static let dim = Color(red:0.53,green:0.69,blue:0.67)
    static let line = Color(red:0.16,green:0.32,blue:0.31)
    static let black = Color(red:0.012,green:0.023,blue:0.025)
    static let lime = Color(red:0.72,green:0.94,blue:0.35)
    static func font(_ size: CGFloat, _ w: Font.Weight = .semibold) -> Font { .system(size:size,weight:w,design:.monospaced) }
}
private typealias P = Phosphor

// Every lit lamp has a fixed address. Quantize the primitives before painting light.
private struct LightMap {
    let pitch:CGFloat
    let size:CGSize
    let cols:Int, rows:Int
    var cells:[Int:Color]=[:]
    init(_ s:CGSize,_ p:CGFloat, columns:Int?=nil, lines:Int?=nil) {
        size=s
        cols=columns ?? max(1,Int((s.width/p).rounded(.down)))
        rows=lines ?? max(1,Int((s.height/p).rounded(.down)))
        pitch=min(p,s.width/CGFloat(cols),s.height/CGFloat(rows))
    }
    mutating func set(_ x:Int,_ y:Int,_ color:Color) {
        if x>=0 && y>=0 && x<cols && y<rows { cells[y*cols+x]=color }
    }
    mutating func segment(_ x:Int,_ y:Int,_ xx:Int,_ yy:Int,_ color:Color) {
        var a=x,b=y
        let dx=abs(xx-x),dy = -abs(yy-y),sx=x<xx ? 1:-1,sy=y<yy ? 1:-1
        var err=dx+dy
        while true {
            set(a,b,color)
            if a==xx && b==yy { break }
            let e=err*2
            if e>=dy {err+=dy;a+=sx}
            if e<=dx {err+=dx;b+=sy}
        }
    }
    mutating func glyphs(_ text:String,_ x:Int,_ y:Int,_ color:Color) {
        for (pos,code) in text.uppercased().enumerated() {
            guard let glyph=DotText.glyphs[code] else {continue}
            for (row,bits) in glyph.enumerated() {
                for bit in 0..<5 where bits & (16 >> bit) != 0 { set(x+pos*6+bit,y+row,color) }
            }
        }
    }
    func paint(_ ctx:inout GraphicsContext, diameter:Double, glow:Double) {
        let x0=(size.width-CGFloat(cols)*pitch)/2
        let y0=(size.height-CGFloat(rows)*pitch)/2
        var layers=[Color:[Int]]()
        for (i,color) in cells { layers[color,default:[]].append(i) }
        for (color,indices) in layers {
            var core=Path(),rim=Path(),aura=Path()
            for idx in indices {
                let x=x0+CGFloat(idx%cols)*pitch, y=y0+CGFloat(idx/cols)*pitch
                let box=CGRect(x:x,y:y,width:pitch,height:pitch)
                let d=pitch*(1-diameter)*0.5
                core.addEllipse(in:box.insetBy(dx:d,dy:d))
                if glow>0 {
                    rim.addEllipse(in:box)
                    if pitch>=2.5 { aura.addEllipse(in:box.insetBy(dx:-pitch*0.24,dy:-pitch*0.24)) }
                }
            }
            if glow>0 {
                if pitch>=2.5 { ctx.fill(aura,with:.color(color.opacity(glow*0.20))) }
                ctx.fill(rim,with:.color(color.opacity(glow*0.42)))
            }
            ctx.fill(core,with:.color(color.opacity(0.80+0.20*glow)))
        }
    }
}

private struct Matrix: View {
    private let diameter=0.78
    private let glow=0.5
    let pitch:CGFloat
    let draw:(inout LightMap)->Void
    let columns:Int?, lines:Int?
    init(_ p:CGFloat=2, columns:Int?=nil, lines:Int?=nil, _ block:@escaping (inout LightMap)->Void) {
        pitch=p; self.columns=columns; self.lines=lines; draw=block
    }
    var body: some View {
        let d=diameter, g=glow
        Canvas { ctx,s in
            var pixels=LightMap(s,pitch,columns:columns,lines:lines)
            draw(&pixels)
            pixels.paint(&ctx,diameter:d,glow:g)
        }.transaction { $0.animation=nil }
    }
}


private struct DotText: View {
    var text:String
    var pixel:CGFloat
    var tint:Color
    init(_ text:String, _ pixel: CGFloat, _ tint: Color) { self.text=text.replacingOccurrences(of:"—",with:"--").replacingOccurrences(of:",",with:"."); self.pixel=pixel; self.tint=tint }
    static let glyphs:[Character:[Int]] = [
        "D":[30,17,17,17,17,17,30],"H":[17,17,17,31,17,17,17],"B":[30,17,17,30,17,17,30],
        "K":[17,18,20,24,20,18,17],"V":[17,17,17,17,17,10,4],"I":[31,4,4,4,4,4,31],
        "%":[25,26,2,4,8,11,19],"Q":[14,17,17,17,21,18,13],"O":[14,17,17,17,17,17,14],
        "F":[31,16,16,30,16,16,16],"W":[17,17,17,21,21,21,10],"Y":[17,17,10,4,4,4,4],
        ":":[0,4,4,0,4,4,0],"/":[1,2,2,4,8,8,16],
        "G":[14,17,16,23,17,17,14],"A":[14,17,17,31,17,17,17],"M":[17,27,21,21,17,17,17],"N":[17,25,25,21,19,19,17],
        "P":[30,17,17,30,16,16,16],"U":[17,17,17,17,17,17,14],"L":[16,16,16,16,16,16,31],
        "S":[15,16,16,14,1,1,30],"E":[31,16,16,30,16,16,31],"C":[15,16,16,16,16,16,15],
        "R":[30,17,17,30,20,18,17],"T":[31,4,4,4,4,4,4],
        "0":[14,17,19,21,25,17,14],"1":[4,12,4,4,4,4,14],"2":[30,1,1,14,16,16,31],
        "3":[30,1,1,14,1,1,30],"4":[2,6,10,18,31,2,2],"5":[31,16,16,30,1,1,30],
        "6":[14,16,16,30,17,17,14],"7":[31,1,2,4,8,8,8],"8":[14,17,17,14,17,17,14],
        "9":[14,17,17,15,1,1,14],"-":[0,0,0,31,0,0,0],".":[0,0,0,0,0,0,4],
        "♥":[10,31,31,31,14,4,0]]
    var body: some View {
        let count=max(1,text.count*6-1)
        // Canvas sizes are rounded to backing pixels by SwiftUI. Reserve the
        // whole 5x7 cell grid, including breathing room for the edge glow.
        Matrix(pixel,columns:count,lines:7) { b in b.glyphs(text,0,0,tint) }
            .frame(width:ceil(CGFloat(count)*pixel)+2,height:ceil(7*pixel)+2)
            .fixedSize().accessibilityLabel(Text(text))
    }
}

// Small Chinese labels are sampled once onto a fixed grid. The resulting mask
// is independent of display scale and uses the same emitters as the numerals.
private struct MatrixLabel:View {
    let text:String
    let color:Color
    private static let masks=NSCache<NSString,NSData>()
    init(_ value:String,_ tint:Color) { text=value; color=tint }
    private static func mask(_ value:String)->[UInt8] {
        if let data=masks.object(forKey:value as NSString) { return [UInt8](data as Data) }
        let w=value.count*15, h=16
        guard let ctx=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue), let bytes=ctx.data else {return []}
        let font=CTFontCreateWithName("PingFangSC-Medium" as CFString,14,nil)
        ctx.setFillColor(gray:1,alpha:1)
        ctx.setShouldSmoothFonts(false)
        for (i,char) in value.enumerated() {
            let a=NSAttributedString(string:String(char),attributes:[NSAttributedString.Key(kCTFontAttributeName as String):font,NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):true])
            let line=CTLineCreateWithAttributedString(a)
            let rect=CTLineGetBoundsWithOptions(line,[.useGlyphPathBounds])
            ctx.textPosition=CGPoint(x:CGFloat(i*15)+7.5-rect.midX,y:8-rect.midY)
            CTLineDraw(line,ctx)
        }
        let data=Data(bytes:bytes,count:w*h)
        masks.setObject(data as NSData,forKey:value as NSString)
        return [UInt8](data)
    }
    var body:some View {
        let w=text.count*15
        let bytes=Self.mask(text)
        Matrix(1.125,columns:w,lines:16) { b in
            for (i,level) in bytes.enumerated() where level>75 {
                b.set(i%w,i/w,level>=120 ? color:color.opacity(0.82))
            }
        }.frame(width:ceil(CGFloat(w)*1.125),height:18).fixedSize().accessibilityLabel(Text(text))
    }
}

// Break only at valid text boundaries and rasterize each line on a common
// baseline. Keep the monitor in place even for a longer-than-requested reply.
private struct MatrixReport:View {
    let text:String
    private let columns=480
    private let pitch:CGFloat=1.125
    private static let cache:NSCache<NSString,NSData> = {
        let cache=NSCache<NSString,NSData>();cache.countLimit=3;return cache
    }()
    private func dots()->Data {
        if let data=Self.cache.object(forKey:text as NSString) {return data as Data}
        let font=CTFontCreateWithName("PingFangSC-Medium" as CFString,14,nil)
        let attrs:[NSAttributedString.Key:Any]=[.font:font,NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String):true]
        var lines=[CTLine]()
        for part in text.split(whereSeparator:\.isNewline) {
            let str=NSAttributedString(string:String(part),attributes:attrs)
            let setter=CTTypesetterCreateWithAttributedString(str)
            var offset=0
            while offset<str.length {
                let count=CTTypesetterSuggestLineBreak(setter,offset,Double(columns-4))
                guard count>0 else {break}
                lines.append(CTTypesetterCreateLine(setter,CFRange(location:offset,length:count)))
                offset+=count
            }
        }
        let height=max(1,lines.count)*20
        guard let ctx=CGContext(data:nil,width:columns,height:height,bitsPerComponent:8,bytesPerRow:columns,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue),let bytes=ctx.data else {return Data()}
        ctx.setFillColor(gray:1,alpha:1);ctx.setShouldSmoothFonts(false)
        for (i,line) in lines.enumerated() {
            ctx.textPosition=CGPoint(x:1,y:height-15-i*20)
            CTLineDraw(line,ctx)
        }
        let data=Data(bytes:bytes,count:height*columns)
        Self.cache.setObject(data as NSData,forKey:text as NSString)
        return data
    }
    var body:some View {
        let data=dots(), rows=max(1,data.count/columns)
        Matrix(pitch,columns:columns,lines:rows) { b in
            for (i,level) in data.enumerated() where level>72 {
                b.set(i%columns,i/columns,level>=130 ? P.ice:P.ice.opacity(0.76))
            }
        }.frame(width:CGFloat(columns)*pitch,height:ceil(CGFloat(rows)*pitch)).fixedSize()
         .accessibilityLabel(Text(text))
    }
}

private struct LampIcon:View {
    let pattern:[Int]
    let color:Color
    init(_ name:String,_ tint:Color) {
        color=tint
        switch name {
        case "heartRate": pattern=[0,54,127,127,62,28,8]
        case "bodyBattery": pattern=[4,12,24,62,12,8,16]
        case "stress": pattern=[0,8,42,42,107,42,8]
        case "spo2": pattern=[8,8,28,62,54,62,28]
        case "respiration": pattern=[8,8,42,107,119,119,99]
        case "steps": pattern=[48,54,118,54,2,36,4]
        case "hrv": pattern=[16,16,20,85,42,8,8]
        case "calories":pattern=[8,12,44,62,119,99,54]
        case "floors":pattern=[3,2,14,8,56,32,96]
        case "analysis":pattern=[8,9,28,62,28,72,8]
        case "target":pattern=[28,34,65,73,65,34,28]
        case "more":pattern=[0,0,0,73,0,0,0]
        case "update":pattern=[8,8,8,42,28,8,127]
        case "play":pattern=[32,48,56,60,56,48,32]
        default:pattern=[0,28,34,42,34,28,0]
        }
    }
    var body:some View {
        Matrix(2) { b in
            for (y,row) in pattern.enumerated() {
                for x in 0..<7 where row & (64>>x) != 0 {b.set(x,y,color)}
            }
        }.frame(width:14,height:14).accessibilityHidden(true)
    }
}

private struct LampUnit:View {
    let unit:String
    var body:some View {
        switch unit {
        case "次/分": DotText("/MIN",1.45,P.dim).accessibilityLabel("次每分")
        case "步": EmptyView()
        case "原值","次","分","层": MatrixLabel(unit,P.dim)
        default: DotText(unit,1.5,P.dim)
        }
    }
}


private struct CRTChannel: Identifiable {
    let kind: MetricKind
    let name:String, code:String, unit:String, symbol:String
    let color:Color
    var id:String { kind.rawValue }
    init(_ key:String,_ name:String,_ code:String,_ unit:String,_ symbol:String,_ color:Color) {
        self.kind=MetricKind(rawValue:key)!; self.name=name; self.code=code
        self.unit=unit; self.symbol=symbol; self.color=color
    }
    static let all:[CRTChannel] = [
        .init("heartRate","心率","HR","BPM","heart.fill",P.pink),
        .init("bodyBattery","身体电量","PWR","/100","bolt.fill",P.lime),
        .init("stress","压力","STR","/100","waveform.path",P.orange),
        .init("spo2","血氧","O₂","%","drop.fill",P.blue),
        .init("respiration","呼吸","RESP","次/分","lungs.fill",P.mint),
        .init("hrv","心搏间期","RR","ms","point.topleft.down.to.point.bottomright.curvepath",P.lilac),
        .init("steps","步数","STEP","步","shoeprints.fill",Color(red:1,green:0.84,blue:0.44)),
        .init("calories","热量","CAL","原值","flame.fill",P.orange),
        .init("intensityMinutes","强度分钟","INT","分","figure.run",P.mint),
        .init("pushes","推行次数","PUSH","次","figure.roll",P.lilac),
        .init("floors","楼层","FLR","层","stairs",P.yellow),
        .init("activeTime","活动时长","ACT","分","timer",P.blue),
        .init("trainingReadiness","训练准备度","RDY","/100","figure.strengthtraining.traditional",P.lime)
    ]
}
private extension CRTChannel {
    func top(_ v: Double?) -> Double {
        let base:Double
        switch kind.rawValue {
        case "heartRate": base=200
        case "steps": base=10000
        case "respiration": base=40
        case "hrv": base=1600
        default: base=100
        }
        return base * max(1,ceil((v ?? 0)/base))
    }
    func fraction(_ v:Double?) -> Double { min(1,max(0,(v ?? 0)/top(v))) }
}

private struct LevelBank: View {
    let fraction:Double
    let tint:Color
    var body: some View {
        Matrix(2) { b in
            let lit=Int((fraction*12).rounded(.up))
            for i in 0..<12 {
                let c=i<lit ? tint:tint.opacity(0.19)
                b.segment(i*2,1,i*2,5,c)
            }
        }.frame(width:48,height:14).accessibilityHidden(true)
    }
}


private struct PlotSample: Identifiable {
    let time: TimeInterval
    let value: Double
    var id: TimeInterval { time }
}

private struct SweepPlot: View {
    let points: [PlotSample]
    let tint: Color
    let now: TimeInterval
    let window: Double
    let large: Bool
    let isLive: Bool
    let gap: Double
    @State private var cursor: CGFloat? = nil
    private var low: Double { points.map(\.value).min() ?? 0 }
    private var high: Double { points.map(\.value).max() ?? 0 }
    private func selectedPoint(width:CGFloat) -> PlotSample? {
        guard let cursor, large else { return nil }
        let t = now-window+Double(cursor / max(1,width))*window
        return points.min { abs($0.time-t) < abs($1.time-t) }
    }
    var body: some View {
        GeometryReader { geo in
            let width=geo.size.width
            let selected=selectedPoint(width:width)
            ZStack {
                Matrix(2) { b in
                    let w=b.cols-1,h=b.rows-1
                    if large {
                        for i in 0...8 {b.segment(w*i/8,0,w*i/8,h,P.line.opacity(0.78))}
                        for i in 0...4 {b.segment(0,h*i/4,w,h*i/4,P.line.opacity(0.78))}
                    }
                    guard !points.isEmpty else {
                        for i in stride(from:0,through:w,by:4) { b.set(i,h/2,P.dim.opacity(0.6)) }
                        return
                    }
                    let mid=(low+high)*0.5,spread=max(4,high-low)
                    func cell(_ p:PlotSample) -> (Int,Int) {
                        let t=max(0,min(1,(p.time-now+window)/window))
                        let x=1+Int((t*Double(max(1,w-2))).rounded())
                        let y=Int((Double(h)*(0.5-0.82*(p.value-mid)/spread)).rounded())
                        return (x,y)
                    }
                    // Keep only the newest sample per horizontal address.
                    // Draw at most one lamp in each column. Never bridge a gap.
                    var columns=[PlotSample?](repeating:nil,count:w+1)
                    for sample in points {
                        let x=min(w,cell(sample).0)
                        if let existing=columns[x],existing.time>sample.time {continue}
                        columns[x]=sample
                    }
                    var prev:(x:Int,y:Int,time:Double)?
                    for (x,p) in columns.enumerated() {
                        guard let p else { continue }
                        let y=cell(p).1
                        if let prev,p.time-prev.time<=gap {
                            for k in (prev.x+1)..<x {
                                let ratio=Double(k-prev.x)/Double(x-prev.x)
                                let v=prev.y+Int((ratio*Double(y-prev.y)).rounded())
                                b.set(k,v,tint)
                            }
                        }
                        b.set(x,y,tint)
                        prev=(x,y,p.time)
                    }
                    if let highlight=selected ?? (isLive ? points.last:nil) {
                        if let last=prev,selected == nil { b.set(last.x,last.y,P.ice) }
                        else {let (x,y)=cell(highlight);b.set(x,y,P.ice)}
                    }
                }
                
                if let p=selected {
                    let label=Date(timeIntervalSince1970:p.time).formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute(.twoDigits).second(.twoDigits)) + "  " + String(format:"%g",p.value)
                    DotText(label,1.25,P.ice).padding(2).background(P.black)
                        .position(x:min(width-60,max(60,(p.time-now+window)/window*width)),y:p.value>(low+high)*0.5 ? geo.size.height-12:12)
                }
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            guard large else { return }
            switch phase {case .active(let location):cursor=location.x; case .ended:cursor=nil}
        }
        .accessibilityLabel(large ? "实际采样趋势":"趋势")
    }
}


private struct VitalsScope: View {
    let t:Double
    let connected:Bool
    let bpm:Double?
    let breath:Double?
    let oxygen:Double?
    let focus:String
    let tint:Color
    let moving:Bool
    let hasReading:Bool
    let elapsed:Double
    @State private var yaw:Double=0
    @State private var autoStart=Date().timeIntervalSinceReferenceDate
    @AppStorage("GarmeanAutoRotate") private var spinning=true
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var anchor:Double?=nil
    private var rotation:Double { yaw + (spinning && !reduced ? max(0,elapsed-autoStart)*15:0) }
    private func position(_ value:Double, after:Double=3) {
        yaw=value.truncatingRemainder(dividingBy:360)
        autoStart=elapsed+after
    }
    @GestureState private var drag:CGFloat=0
    private var angle:Int { ((Int((((anchor ?? rotation)+Double(drag)*1.6)/2).rounded())*2)%360+360)%360 }
    private var radians:Double { Double(angle)*Double.pi/180 }
    private func point(_ x:Double,_ y:Double,_ z:Double) -> CGPoint {
        CGPoint(x:99+(x*cos(radians)+z*sin(radians))*247.5,y:136+(0.5-y)*247.5)
    }
    private var target:CGPoint {
        switch focus {
        case "stress": return point(0,0.936,0.03)
        case "spo2": return point(0.265,0.507,0.022)
        case "steps": return point(0.09,0.079,0.01)
        case "bodyBattery": return point(0,0.595,0)
        case "respiration": return point(-0.035,0.758,0.047)
        default: return point(0.023,0.765,0.052)
        }
    }
    private var grid: some View {
        Matrix(2) { board in
            let grid=P.yellow.opacity(0.40)
            for i in 0...14 { board.segment(7+6*i,2,7+6*i,133,grid) }
            for i in 0...21 {
                let y=2+6*i
                board.segment(i%2==0 ? 3:5,y,i%2==0 ? 95:93,y,grid)
            }
            board.segment(7,133,91,133,grid)
            for x in [7,91] {
                for y in [2,133] {
                    board.segment(x,y,x+(x==7 ? 6:-6),y,P.yellow)
                    board.segment(x,y,x,y+(y==2 ? 6:-6),P.yellow)
                }
            }
            for i in 0...159 {
                let a=Double(i)*Double.pi/80
                let x=49+Int((cos(a)*28).rounded()),y=128+Int((sin(a)*3).rounded())
                board.set(x,y,P.yellow.opacity(0.55))
            }
        }
    }
    private var signals: some View {
        Matrix(2) { b in
            func cell(_ p:CGPoint) -> (Int,Int) { (Int(p.x/2),Int(p.y/2)) }
            if connected && t>0 {
                let y=2+Int(t.truncatingRemainder(dividingBy:6)*22)
                for x in 7...91 where x<28 || x>70 {b.set(x,y,P.yellow.opacity(0.75))}
            }
            if let breath, breath>0 {
                let rows=2+Int((1+sin(t*Double.pi*breath/30))*2.4)
                for side in [-1.0,1.0] {
                    let (x,y)=cell(point(side*0.043,0.761,0.044))
                    for j in 0..<rows {
                        let w=j/3+1
                        b.segment(x-w,y+4-j*2,x+w,y+4-j*2,P.blue)
                    }
                }
            }
            if moving {
                for side in [-0.09,0.09] {
                    let (x,y)=cell(point(side,0.02,0.015))
                    b.segment(x-3,y,x+3,y,P.orange)
                }
            }
            if let bpm,bpm>0 {
                let (x,y)=cell(point(0.023,0.765,0.052))
                let beat=cos(t*Double.pi*bpm/30)>0.36
                let heart=beat ? [54,127,127,62,28,8]:[0,20,62,62,28,8]
                for j in 0..<heart.count { for i in 0..<7 where heart[j] & (1<<i) != 0 {
                    b.set(x+i-3,y+j-3,beat ? P.pink:Color.red)
                }}
                if beat { b.set(x-1,y-2,P.ice) }
            }
            if hasReading {
                let (x,y)=cell(target)
                for i in [-1,1] { for j in [-1,1] {
                    b.segment(x+4*i,y+6*j,x+7*i,y+6*j,tint)
                    b.segment(x+7*i,y+6*j,x+7*i,y+3*j,tint)
                }}
                let left=["heartRate","respiration","spo2","hrv"].contains(focus)
                let e=left ? 0:98
                b.set(e,y,P.ice)
            }
        }
    }


    @Environment(\.displayScale) private var displayScale
    var body: some View {
        VStack(spacing:0) {
            ZStack {
                grid
                if let image=BodyRaster.image(angle:angle,diameter:0.78,glow:0.5,backing:displayScale) {
                    Image(decorative:image,scale:1,orientation:.up).resizable().interpolation(.none)
                        .frame(width:180,height:252).opacity(connected ? 1:0.45)

                }
                signals
                if !spinning && !reduced {
                    LampIcon("play",P.yellow).padding(7).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomTrailing)
                }
            }.frame(width:198,height:272).contentShape(Rectangle())
             .gesture(DragGesture(minimumDistance:2).updating($drag) { v,state,_ in state=v.translation.width }
                .onChanged { _ in if anchor == nil { anchor=rotation } }
                .onEnded { v in position((anchor ?? rotation)+Double(v.translation.width)*1.6);anchor=nil })
             .onTapGesture(count:2) { position(0) }
             .onTapGesture { if !reduced {position(rotation,after:0);spinning.toggle()} }
             .help("点击暂停或继续 · 左右拖动旋转 · 双击回正")
             .accessibilityElement(children:.ignore).accessibilityLabel("旋转三维人体").accessibilityValue(spinning && !reduced ? "自动旋转":"静止")
             .accessibilityAdjustableAction { dir in position(rotation+(dir == .increment ? 15 : -15)) }
        }.frame(width:198,height:302)
    }
}


struct CRTPanel: View {
    @ObservedObject var model:AppModel
    @ObservedObject private var band:WatchBluetooth
    @ObservedObject private var updater:PulseUpdater
    var onDismiss:()->Void
    let onSize:(CGSize)->Void
    private enum Detail:Equatable { case devices, records, insight, update }
    @State private var detail:Detail?
    @StateObject private var analysis = GarmeanAnalysis()
    @State private var selected=0
    @State private var duration=900
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(model:AppModel,onDismiss:@escaping ()->Void,onSize:@escaping (CGSize)->Void={_ in}) {
        self.onSize=onSize
        self.model=model;band=model.bluetooth;updater=model.updater;self.onDismiss=onDismiss
        _detail = State(initialValue: !model.preview && !model.bluetooth.hasSavedWatch ? .devices:nil)
    }
    private var linked:Bool { band.isConnected || model.preview }
    private func live(_ kind: MetricKind) -> Double? {
        guard linked,let r=model.metrics[kind],(r.origin == .watch || model.preview),model.display(kind) != "—",r.value.isFinite else { return nil }
        return r.value
    }
    private func points(_ kind:MetricKind,_ now:Double,_ window:Double) -> [PlotSample] {
        if model.preview, let value=live(kind) {
            // Demo-only fixtures never enter the metrics, archive or the live view.
            let strideTime=window/120
            return (0...120).map { k in
                let t=Double(k-120)
                var v=value
                switch kind.rawValue {
                case "heartRate": v += (sin(t*0.21)*4+cos(t*0.81)*1.5+sin(t*2.7)+sin(t*0.09)*4).rounded()-2
                case "spo2": v += (sin(t*0.21)+sin(t*0.11)).rounded()
                case "steps": v += (t/8).rounded()*26
                case "respiration": v += ((sin(t*0.4)+sin(t*0.13))*10).rounded()/10
                case "hrv": v += (sin(t*0.25)*40+sin(t*1.7)*25+sin(t*2.6)*32).rounded()
                case "stress": v += (sin(t*0.15)*10+sin(t*0.4)*4+sin(t*0.79)*2).rounded()
                default: v -= (t/28).rounded()
                }
                return PlotSample(time:now+t*strideTime,value:k==120 ? value:v)
            }
        }
        var result=[PlotSample]()
        let recent=(model.history[kind] ?? []).filter { ($0.origin == .watch || model.preview) && $0.timestamp.timeIntervalSince1970 >= now-window }
        let first=recent.first?.timestamp.timeIntervalSince1970 ?? now+1
        for p in model.series(for:kind)?.points ?? [] where kind != .steps || p.end == nil {
            let time=p.timestamp.timeIntervalSince1970
            if time >= now-window, time < first, time <= now, let v=p.value, v.isFinite, p.origin == .watch || model.preview {
                result.append(.init(time:time,value:v))
            }
        }
        for r in recent where r.value.isFinite && r.timestamp.timeIntervalSince1970<=now {
            result.append(.init(time:r.timestamp.timeIntervalSince1970,value:r.value))
        }
        return result
    }
    private var readingCount:Int { CRTChannel.all.filter { live($0.kind) != nil }.count }
    private var status: String {
        if !linked { return detail == .devices ? "" : "等待蓝牙连接" }
        if band.isTransferringFiles { return "SYNC  /  正在接收记录" }
        if readingCount==0 { return "LINK  /  等待手环读数" }
        if model.preview { return "生命体征   /   演示数据" }
        return ""
    }
    private var channel: CRTChannel { CRTChannel.all[selected] }
    private func reading(_ kind: MetricKind) -> String {
        guard let v=live(kind) else { return "—" }
        return v.formatted(.number.grouping(.never).precision(.fractionLength(kind.definition.decimals)))
    }

    private func top(_ date:Date) -> some View {
        HStack(spacing:8) {
            HStack(spacing:3) {
                ForEach([P.pink,P.orange,P.mint].indices,id:\.self) { idx in
                    Rectangle().fill([P.pink,P.orange,P.mint][idx]).frame(width:5,height:18)
                }
            }.rotationEffect(.degrees(13)).padding(.trailing,3)
            DotText("GARMEAN",3,P.yellow)

            if !status.isEmpty && !model.preview { Text(status).font(P.font(11)).foregroundStyle(P.yellow).lineLimit(1) }
            Spacer(minLength:1)
            HStack(spacing:6) {
                Circle().fill(linked ? P.mint:P.orange).frame(width:6,height:6).shadow(color:P.mint,radius:3)
                DotText(model.preview ? "DEMO" : linked ? "CIRQA" : "BLE",1.7,linked ? P.mint:P.orange)
            }
            Rectangle().fill(P.line).frame(width:1,height:13).padding(.horizontal,3)
            Image(systemName:"battery.\(Int(((live(.watchBattery) ?? 0)/25).rounded()) * 25)percent").font(.system(size:15))
            DotText(live(.watchBattery) == nil ? "—" : reading(.watchBattery)+"%",1.8,P.ice)
            DotText(date.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute(.twoDigits).second(.twoDigits).locale(Locale(identifier:"en_GB"))),1.8,P.ice).padding(.leading,4)
        }.font(P.font(12,.bold)).frame(height:31)
    }
    private func scope(_ time:Double) -> some View {
        let previous = model.history[.steps]?.first { Date().timeIntervalSince($0.timestamp) < 90 && $0.origin == .watch }
        let moving = (live(.steps) ?? 0) > (previous?.value ?? .infinity)
        return VitalsScope(t:time,connected:linked,bpm:live(.heartRate),
            breath:live(MetricKind(rawValue:"respiration")!),oxygen:live(MetricKind(rawValue:"spo2")!),
            focus:channel.kind.rawValue,tint:channel.color,moving:moving,hasReading:live(channel.kind) != nil,elapsed:Date().timeIntervalSinceReferenceDate)
    }
    private func graph(_ ch:CRTChannel, _ now:Double,_ big:Bool,_ values:[PlotSample]) -> some View {
        SweepPlot(points:values, tint:ch.color,now:now,window:Double(duration),large:big,
                  isLive:live(ch.kind) != nil,gap:duration == 60 ? 12 : max(95,min(300,ch.kind.definition.freshness)))
    }
    private func row(_ index:Int, _ now:Double) -> some View {
        let ch=CRTChannel.all[index], hot=selected==index
        let label=reading(ch.kind)
        return VStack(alignment:.leading,spacing:2) {
                HStack(spacing:5) {
                    LampIcon(ch.kind.rawValue,ch.color).frame(width:16)
                    MatrixLabel(ch.name,P.ice)
                    Spacer()
                    if hot {LampIcon("target",ch.color)}
                }.foregroundStyle(ch.color).frame(height:18)
                HStack(alignment:.center,spacing:3) {
                    DotText(label,min(3.5,CGFloat(ch.kind.rawValue=="respiration" ? 61:68)/CGFloat(max(1,label.count*6-1))),ch.color)
                    LampUnit(unit:ch.unit)
                    Spacer(minLength:2)
                    LevelBank(fraction:ch.fraction(live(ch.kind)),tint:ch.color).padding(.trailing,1)
                }.frame(height:29)
                graph(ch,now,true,points(ch.kind,now,Double(duration))).frame(height:32)
            }.padding(.horizontal,10).frame(width:184,height:96)
              .background(hot ? ch.color.opacity(0.095):P.line.opacity(0.07))
              .overlay(alignment:.top) {Rectangle().fill(hot ? ch.color:P.line).frame(height:hot ? 1.6:0.7)}
              .overlay(alignment:.leading) {Rectangle().fill(hot ? ch.color:Color.clear).frame(width:2.5)}
              .contentShape(Rectangle())
            .onTapGesture {selected=index}
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(ch.name+" "+label+" "+ch.unit)
    }
    private func middle(_ now:Double, _ t:Double) -> some View {
        HStack(spacing:12) {
            VStack(spacing:7) { row(0,now);row(4,now);row(3,now) }
            scope(t)
            VStack(spacing:7) { row(1,now);row(2,now);row(6,now) }
        }.frame(width:590,height:302)
    }
    private var summaryStrip:some View {
        let extras=Array(CRTChannel.all.dropFirst(7)).filter {
            model.metrics[$0.kind]?.origin == .watch || band.availableMetrics.contains($0.kind) || (model.preview && model.metrics[$0.kind] != nil)
        }
        return VStack(spacing:3) {
            if !extras.isEmpty {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:min(3,extras.count)),spacing:4) {
                    ForEach(extras) { ch in
                        HStack(spacing:6) {
                            MatrixLabel(ch.name,P.ice)
                            Spacer(minLength:1)
                            DotText(reading(ch.kind),min(1.85,CGFloat(59)/CGFloat(max(1,reading(ch.kind).count*6-1))),ch.color)
                            if !["intensityMinutes","trainingReadiness"].contains(ch.kind.rawValue) { LampUnit(unit:ch.unit) }
                        }.font(.system(size:11,weight:.medium)).padding(.horizontal,7).frame(height:27)
                         .background(ch.color.opacity(0.055))
                         .help(ch.kind.rawValue=="calories" ? "手环返回的热量数值，CIRQA 单位尚未核实" : model.detail(ch.kind))
                    }
                }
            }
        }
    }
    private func rhythm(_ now:Double) -> some View {
        let ch=CRTChannel.all[5]
        return HStack(spacing:10) {
            LampIcon("hrv",ch.color)
            MatrixLabel("心搏间期",ch.color)
            graph(ch,now,true,points(ch.kind,now,Double(duration))).frame(height:24)
            DotText(reading(ch.kind),2.2,ch.color)
            DotText("MS",1.55,ch.color)
        }.foregroundStyle(ch.color).padding(.horizontal,10).frame(height:34)
         .background(ch.color.opacity(0.07))
    }
    private var controls:some View {
        HStack(spacing:5) {
            ForEach([60,900,3600],id:\.self) { sec in
                Button { duration=sec } label: {
                    DotText(sec==60 ? "1M":sec==900 ? "15M":"1H",1.8,duration==sec ? P.yellow:P.dim)
                        .frame(width:56,height:26)
                        .background(duration==sec ? P.yellow.opacity(0.13):P.line.opacity(0.09))
                        .overlay(alignment:.bottom) {
                            if duration==sec {Matrix(2) { b in b.segment(0,0,b.cols-1,0,P.yellow) }.frame(height:2)}
                        }
                        .accessibilityLabel(sec==60 ? "1 分钟":sec==900 ? "15 分钟":"1 小时")
                }
            }
            Spacer()
            if !linked {
                if band.isConnecting {
                    MatrixLabel("连接中",P.orange)
                } else {
                    Button { detail = detail == .devices ? nil:.devices
                        if detail == .devices && !band.isScanning {
                            if band.hasSavedWatch {band.reconnectSaved()} else {band.beginPairing()}
                        }
                    } label: { MatrixLabel("连接手环",P.orange) }
                }
            }
            if !analysis.text.isEmpty && detail != .insight && !analysis.busy {
                Button { detail = .insight } label: { MatrixLabel("上次分析",P.dim) }.padding(.trailing,6)
            }
            Button {
                detail = .insight
                if !analysis.busy { analysis.run(model) }
            } label: {
                HStack(spacing:7) {
                    LampIcon("analysis",P.mint)
                    MatrixLabel(analysis.busy ? "分析中":"一键分析",P.mint)
                }.padding(.horizontal,12).frame(height:28).background(P.mint.opacity(0.13))
            }.help("用本机 Codex 分析当前和今天的体征摘要，模型可能在云端处理。")
            Menu {
                if linked && !model.preview {
                    Button("断开手环") {band.disconnect()}.disabled(band.isTransferringFiles)
                } else if !model.preview {
                    Button("搜索附近手环") { detail = .devices;band.beginPairing() }.disabled(band.isConnecting)
                }
                Button(detail == .records ? "收起记录":"本地记录") { detail = detail == .records ? nil:.records }
                Button(updater.available ? "有新版本":"检查更新") {
                    detail = .update
                    if !updater.available && !updater.isChecking && !model.preview {Task {await updater.check()}}
                }
                Divider()
                Button("退出 Garmean") { onDismiss();model.onQuit?() }
            } label: {
                LampIcon(updater.available ? "update":"more",updater.available ? P.orange:P.ice)
                    .frame(width:26,height:26).contentShape(Rectangle())
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:31).accessibilityLabel("更多")
        }.buttonStyle(.plain).font(.system(size:12,weight:.medium)).frame(height:32)
    }
    private var pairing:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(band.status).lineLimit(1).truncationMode(.tail)
                Spacer()
                if band.isScanning || band.isConnecting {ProgressView().controlSize(.small)}
                Button("搜索") {band.beginPairing()}.disabled(band.isScanning || band.isConnecting)
            }
            let devices=band.nearby.filter(\.offersGarmin)
            if devices.isEmpty {
                Text(band.bluetoothStatus).foregroundStyle(P.dim).lineLimit(1)
                Text("找不到手环时，请先断开手机与手环的连接。").foregroundStyle(P.dim)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:6) {
                        ForEach(devices) { item in
                            Button(item.name+"  ·  连接") {band.connect(item.id)}.disabled(band.isConnecting)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.frame(height:min(72,CGFloat(devices.count)*26))
            }
        }.tint(P.mint)
    }
    private var update:some View {
        HStack(spacing:12) {
            DotText(updater.displayVersion,1.6,P.yellow)
            Text(updater.status).lineLimit(3).help(updater.status)
            Spacer(minLength:0)
            if updater.isChecking {ProgressView().controlSize(.small)}
            else if let progress=updater.downloadProgress {
                ProgressView(value:progress).frame(width:90)
                Button("取消") {updater.cancelDownload()}
            } else if updater.available && updater.installable {
                Button("下载并重启更新") { Task {await updater.installConfirmed()} }
                    .disabled(updater.isInstalling || model.hasActiveFileOperations || model.preview)
            } else {
                Button("重新检查") {Task {await updater.check()}}.disabled(model.preview || updater.isInstalling)
            }
        }.tint(P.mint)
    }
    @ViewBuilder private var insight:some View {
        if analysis.busy {
            HStack {
                ProgressView().controlSize(.small)
                MatrixLabel("体征摘要可能由云端模型处理",P.dim)
                Spacer()
                Button("取消") {analysis.cancel();detail=nil}
            }
        } else if !analysis.error.isEmpty {
            MatrixReport(text:analysis.error)
        } else {
            ViewThatFits(in:.vertical) {
                answer.fixedSize(horizontal:false,vertical:true)
                ScrollView { answer }
            }.frame(maxHeight:134,alignment:.topLeading)
        }
    }
    private var answer:some View {
        MatrixReport(text:analysis.text).frame(maxWidth:.infinity,alignment:.leading)
    }
    private var records:some View {
        VStack(spacing:5) {
            HStack {
                Text(band.transferStatus).lineLimit(1).foregroundStyle(P.dim)
                Spacer()
                Button(band.isTransferringFiles ? "读取中":"读取历史") {model.syncNow()}
                    .disabled(!band.canSyncFiles || band.isTransferringFiles || model.preview)
            }
            CIRQAHistoryView(deviceID:model.watchUnitID,inline:true).id(band.isTransferringFiles)
        }
    }
    // Only the extra lines below the controls can expand. The live monitor
    // stays mounted, preserving time range, rotation, and the active signal.
    @ViewBuilder private var inlineDetail:some View {
        if let detail {
            HStack(alignment:.top,spacing:8) {
                Group {
                    switch detail {
                    case .devices: pairing
                    case .insight: insight
                    case .records: records
                    case .update: update
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
                Button { self.detail=nil } label: {
                    Matrix(2) { b in b.segment(2,2,8,8,P.dim);b.segment(2,8,8,2,P.dim) }.frame(width:22,height:22)
                }.buttonStyle(.plain).accessibilityLabel("收起").help("收起")
            }.padding(9).font(.system(size:12)).background(P.line.opacity(0.13)).padding(.top,6)
        }
    }
    var body: some View {
        VStack(spacing:0) {
            TimelineView(.animation(minimumInterval:reduceMotion ? 1:0.08,paused:!model.menuPresented)) { frame in
                let now=frame.date.timeIntervalSince1970
                let t=reduceMotion ? 0:now.truncatingRemainder(dividingBy:3600)
                VStack(spacing:0) {
                    top(frame.date).padding(.bottom,6)
                    Rectangle().fill(P.line).frame(height:1)
                    middle(now,t).padding(.vertical,8)
                    rhythm(now)
                }
            }
            summaryStrip.padding(.top,4)
            controls.padding(.top,8)
            inlineDetail
        }
        .frame(width:590).padding(.horizontal,16).padding(.top,10).padding(.bottom,10)
        .foregroundStyle(P.ice).background(P.black)
        .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(P.line,lineWidth:1))
        .clipShape(RoundedRectangle(cornerRadius:11))
        .environment(\.colorScheme,.dark)
        .fixedSize()
        .background(GeometryReader { proxy in
            Color.clear.onChange(of:proxy.size,initial:true) { _,size in onSize(size) }
        })
        .onChange(of:band.isConnected) { _,connected in if connected && detail == .devices {detail=nil} }
    }
}
