import Foundation

/// A partial FIT settings file. Only write measurements that the user
/// supplied. No device settings, identity fields in user_profile or defaults.
struct ProfileSettings: Equatable, Sendable {
    let age: UInt8
    let centimetres: UInt8
    let deciKg: UInt16
    init?(years: Int, cm: Int, kg: Double) {
        guard (1...120).contains(years), (40...250).contains(cm), (2...450).contains(kg),
              kg.isFinite, abs(kg*10 - (kg*10).rounded()) < 0.00001 else {return nil}
        age=UInt8(years); centimetres=UInt8(cm); deciKg=UInt16((kg*10).rounded())
    }

    // FIT File Types §4.1. A file created by a PC may use the target device's
    // product and serial. Use the identity from the verified connection only.
    func fit(unit: UInt32, product: UInt16, created: Date) -> Data? {
        let seconds=created.timeIntervalSince1970-631065600
        guard unit>0,unit<UInt32.max,product>0,product<UInt16.max,
              seconds.isFinite,seconds>=0x10000000,seconds<Double(UInt32.max) else{return nil}
        var payload=GFDIWriter()
        func define(_ local:UInt8, _ number:UInt16, _ fields:[(UInt8,UInt8,UInt8)]) {
            payload.u8(0x40|local);payload.u8(0);payload.u8(0);payload.u16(number)
            payload.u8(UInt8(fields.count))
            for (id,length,type) in fields {payload.u8(id);payload.u8(length);payload.u8(type)}
            payload.u8(local)
        }
        define(0,0,[(0,1,0),(1,2,0x84),(2,2,0x84),(3,4,0x8C),(4,4,0x86)])
        payload.u8(2);payload.u16(1);payload.u16(product);payload.u32(unit);payload.u32(UInt32(seconds))
        define(1,3,[(2,1,2),(3,1,2),(4,2,0x84)])
        payload.u8(age);payload.u8(centimetres);payload.u16(deciKg)
        var header=GFDIWriter()
        header.u8(14);header.u8(0x10);header.u16(21223);header.u32(UInt32(payload.bytes.count))
        header.data(Data(".FIT".utf8));header.u16(GFDICRC.calculate(header.bytes))
        header.data(Data(payload.bytes));header.u16(GFDICRC.calculate(header.bytes))
        return Data(header.bytes)
    }
}

enum BandProfileResult: Equatable {
    case received, unavailable, inActivity, rejected, unconfirmed
    var message: String {
        switch self {
        case .received: return "手环已收到年龄、身高和体重。"
        case .unavailable: return "请等这只手环连好并完成同步后再试。"
        case .inActivity: return "请在运动记录结束后再同步资料。"
        case .rejected: return "手环没有接收这次资料，Mac 上的记录已保留。"
        case .unconfirmed: return "已发送，未收到完整确认。没有重复发送。"
        }
    }
}

/// The CIRQA settings input accepts a FIT file consisting of file_id and
/// user_profile. One confirmed edit is a single frame on one connection.
/// There is no public arbitrary file sender, automatic write or retry.
@MainActor final class BandProfileTransfer {
    typealias Query = (Data, @escaping (Result<Data,Error>)->Void)->Void
    private typealias P = GFDIConnectIQ.Proto
    private enum Phase { case idle, checking, registering, requesting, configuring, sending, closing, ended }
    private var phase = Phase.idle
    private let client: UInt64
    private let send: (Data)->Void
    private let query: Query
    private let current: ()->Bool
    private let completion: (BandProfileResult)->Void
    private let limit: Int
    private var handle: UInt8 = 0
    private let service: UInt16 = 0x2018
    private var fit = Data()
    private var deadline = Date.distantFuture
    private let uid: Data
    private var token: UInt32?
    private var sent = false
    private var acknowledged = false
    private var accepted = false
    private var closed = false

    init(client: UInt64, limit: Int, current: @escaping ()->Bool, send: @escaping (Data)->Void,
         query: @escaping Query, completion: @escaping (BandProfileResult)->Void) {
        self.client=client; self.limit=limit; self.current=current
        self.send=send; self.query=query; self.completion=completion
        var id=UUID().uuid
        uid=withUnsafeBytes(of:&id) { Data($0) }
    }

    func start(_ value: ProfileSettings, unit: UInt32, product: UInt16, at now: Date) {
        guard phase == .idle else { return }
        guard current(), product == 5019, let bytes=value.fit(unit:unit,product:product,created:now),
              limit >= bytes.count+2, GFDICRC.calculate(bytes)==0 else { end(.unavailable); return }
        fit=bytes
        phase = .checking
        deadline=now.addingTimeInterval(12)
        // DeviceStatus.GetCurrentActivityStatus. A missing reply is not OFF.
        query(P.bytes(8,P.bytes(4,Data()))) { [weak self] in self?.activity($0) }
    }

    private func activity(_ result: Result<Data,Error>) {
        guard phase == .checking else { return }
        guard current() else { end(.unavailable); return }
        do {
            let answer=try P(result.get())
            guard let raw=try answer.blob(8),let data=try P(raw).blob(5) else { end(.unavailable); return }
            let state=try P(data).requiredUInt32(1)
            guard state==0 else { end(state<=3 ? .inActivity:.unavailable); return }
            phase = .registering
            deadline=Date().addingTimeInterval(12)
            control(0,2)
        } catch { end(.unavailable) }
    }

    private func control(_ command: UInt8, _ argument: UInt8) {
        var w=GFDIWriter()
        w.u8(0);w.u8(command);w.u64(client);w.u16(service);w.u8(argument)
        send(Data(w.bytes))
    }

    private func end(_ result: BandProfileResult, close: Bool=true) {
        guard phase != .ended else { return }
        let previous=phase
        phase = .ended
        fit.removeAll()
        if close, handle>0, previous != .closing, current() { control(2,handle) }
        completion(result)
    }
    func cancel() { end(sent ? .unconfirmed:.unavailable, close:false) }
    func tick(_ now: Date) {
        guard phase != .ended else { return }
        if !current() { cancel() }
        else if now>=deadline { end(sent ? .unconfirmed:.unavailable) }
    }

    func management(_ command: UInt8, _ channel: UInt16, _ input: GFDIReader) -> Bool {
        guard channel==service, phase != .ended else { return false }
        guard current() else { cancel(); return true }
        var r=input
        if command==1, phase == .registering {
            guard (try? r.u8())==0,let h=try? r.u8(),(0x80...0x87).contains(h) else {
                end(.unavailable);return true
            }
            handle=h
            let b=P.bytes, n=P.integer
            let id=Data([9])+Data(uid.prefix(8))+Data([17])+Data(uid.suffix(8))
            let type=n(1,0)+b(2,Data("FIT_TYPE_2".utf8))
            let item=b(1,id)+b(2,type)+n(3,UInt64(fit.count))
            // FileAccess.PushItemDataRequest, user initiated, uncompressed.
            let data=b(43,b(3,b(1,item)+n(2,30)+n(3,0)))
            phase = .requesting
            deadline=Date().addingTimeInterval(20)
            query(data) { [weak self] in self?.accept($0) }
        } else if command==3 || command==4 {
            guard handle>0, (try? r.u8())==handle else { return true }
            handle=0;closed=true
            if !acknowledged { end(sent ? .unconfirmed:.rejected) }
            else if accepted { end(.received) }
        }
        return true
    }

    private func accept(_ result: Result<Data,Error>) {
        guard phase == .requesting else { return }
        guard current() else { cancel(); return }
        do {
            let packet=try P(result.get())
            guard let raw=try packet.blob(43),let data=try P(raw).blob(4) else { end(.rejected);return }
            let answer=try P(data)
            guard try answer.requiredUInt32(1)==0,try (answer.number(2) ?? 0)==0,
                  try answer.number(3)==0,try (answer.number(8) ?? 0)==0 else { end(.rejected);return }
            let transfer=try answer.requiredUInt32(4)
            if let path=try answer.text(5),!path.isEmpty {
                let name=path.lowercased().replacingOccurrences(of:"\\",with:"/")
                let parts=name.split(separator:"/")
                guard !parts.contains(".."),!name.contains("\0"),
                      name.hasSuffix(".fit") || name.hasSuffix(".tmp"),
                      (parts.dropLast().last=="newfiles" || parts.dropLast().last=="settings" ||
                       name=="settings.fit") else { end(.rejected);return }
            }
            token=transfer
            var w=GFDIWriter()
            w.u8(0);w.u8(1);w.u32(transfer)
            phase = .configuring
            deadline=Date().addingTimeInterval(10)
            send(frame(0,0)+Data(w.bytes))
        } catch { end(.rejected) }
    }

    private func frame(_ seq: UInt8, _ ack: UInt8) -> Data {
        Data([0x80|((handle & 7)<<4)|(ack>>2), ((ack & 3)<<6)|seq])
    }
    func receive(_ data: Data) {
        guard current(),handle>0,data.count>=2,phase != .ended else { return }
        let v=[UInt8](data)
        guard v[0]&0x80 != 0,((v[0]>>4)&7)==(handle&7) else { return }
        let ack=((v[0]&15)<<2)|(v[1]>>6),seq=v[1]&63
        if phase == .configuring && v.count>2 {
            guard ack==1,seq==0,v.count==5,Array(v[2...])==[0,0,0],!sent,
                  fit.count+2<=limit,current() else { end(.rejected);return }
            phase = .sending
            deadline=Date().addingTimeInterval(10)
            sent=true
            send(frame(1,1)+fit)
        } else if phase == .sending && ack==2 {
            guard v.count==2 else { end(.unconfirmed);return }
            acknowledged=true
            phase = .closing
            deadline=Date().addingTimeInterval(7)
            control(2,handle)
        }
    }
    /// A transport ACK alone is not evidence that the file was accepted.
    func notice(_ data: Data) -> Bool {
        guard sent, phase != .ended, current(), let token,
              let ok=CIRQAFileAccess.transferResult(data,uid:uid,token:token) else { return false }
        if !ok { end(.rejected);return true }
        accepted=true
        if closed && acknowledged { end(.received) }
        return true
    }
}
