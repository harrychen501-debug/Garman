import Foundation

// Read-only FileAccess. Wire format based on BetterGarmin's public CIRQA
// interoperability observations and OpenGarmin's gdi_file_access schema.
// No archive, flag changes, device writes, software updates or cloud queue.
private typealias Wire = GFDICoreIdentity
private struct Fields {
    var ints = [Int: UInt64]()
    var strings = [Int: [Data]]()
    var fixed = [Int: Data]()
    init(_ input: Data) throws {
        var r = GFDIReader(input)
        func number() throws -> UInt64 {
            var n: UInt64 = 0
            for i in 0..<10 {
                let b = try r.u8()
                guard i < 9 || b <= 1 else { throw GFDIProtocolError.oversized }
                n |= UInt64(b & 127) << (i * 7)
                if b < 128 { return n }
            }
            throw GFDIProtocolError.invalidLength
        }
        while r.remaining > 0 {
            let tag = try number()
            guard tag >= 8, tag < 1 << 32 else { throw GFDIProtocolError.invalidLength }
            let k = Int(tag >> 3)
            switch tag & 7 {
            case 0: ints[k] = try number()
            case 1: fixed[k] = try r.data(8)
            case 2:
                let n = try number()
                guard n <= UInt64(r.remaining) else { throw GFDIProtocolError.truncated }
                strings[k, default: []].append(try r.data(Int(n)))
            case 5: _ = try r.data(4)
            default: throw GFDIProtocolError.invalidLength
            }
        }
    }
    func child(_ k: Int) throws -> Fields {
        guard let d = strings[k]?.first else { throw GFDIProtocolError.truncated }
        return try Fields(d)
    }
    func text(_ k: Int) -> String? { strings[k]?.first.flatMap { String(data: $0, encoding: .utf8) } }
}

struct CIRQAItem: Codable, Sendable {
    var uid: Data
    var type: String
    var size: Int
    var modified: UInt64?
    var format: UInt64?
    var typeKey: UInt64?
    var flags: UInt64?
    var key: String { uid.map { String(format: "%02x", $0) }.joined() }
    var fit: Int? {
        if type.hasPrefix("FIT_TYPE_") { return Int(type.dropFirst(9)) }
        return nil
    }
    var eligible: Bool {
        guard uid.count == 16, size > 0, size <= 8*1024*1024 else { return false }
        if let fit { return [1,4,5,9,10,15,20,28,32,33,34,35,38,41,44,49,52,57,58,61,66,68,70,71,72,73,74,77,79,82].contains(fit) }
        if type == "Unknown" || type == "GARMIN_DEVICE_XML" { return true }
        return ["ACTIVITY","SLEEP","MONITOR","SKIN_TEMP","HRV","WELLNESS","HEALTH_SNAPSHOT"].contains { type.uppercased().contains($0) }
    }
    var priority: Int { [49,68,32,73,79,4,44,70].firstIndex(of: fit ?? -1) ?? 10 }
    var label: String {
        [1:"设备信息",4:"运动",5:"训练计划",32:"全天监测",44:"健康指标",49:"睡眠",68:"夜间 HRV",70:"健康快照",73:"皮温",79:"睡眠中断"][fit ?? -1] ?? "记录"
    }
    var pull: Data {
        let uuid = Data([9]) + Data(uid.prefix(8)) + Data([17]) + Data(uid.suffix(8))
        let ref = Wire.bytesField(1, Wire.bytesField(1, uuid))
        let opts = Wire.integerField(2,30) + Wire.integerField(3,0) + Wire.integerField(4,0)
        return Wire.bytesField(43,Wire.bytesField(1,ref + opts))
    }
}

@MainActor
final class CIRQAFileAccess {
    enum Phase: String { case caps, sync, flush, settling, list, checking, registering, pull, receiving, closing, done }
    private var phase: Phase = .caps
    let sendFrame: (GFDIMessage) -> Void
    let write: (Data) -> Void
    let allocate: () -> UInt16
    let report: (String) -> Void
    let finish: (Bool) -> Void
    let client: UInt64
    let root: URL
    private var expiry = Date()
    private var items = [CIRQAItem]()
    private var queue = [CIRQAItem]()
    private var positions = [Data:Int]()
    private var cacheCheck: Task<Void,Never>?
    private var pages = 0, pass = 0
    private var typeMap = [UInt64:String]()
    private var prepared = false, notices = 0, nonFIT = 0
    private var reportLines = [String]()
    private var requestCurrent: Bool
    private var saved = 0, skipped = 0, failures = 0, retries = 0
    private var query: GFDIBatteryTransfer?
    private var lastQuery: GFDIBatteryTransfer?
    private var service: UInt16 = 0
    private var handle: UInt8 = 0
    private var expected: UInt8 = 0
    private var config = Data(), bytes = Data()
    private var unacked = 0, attempts = 0
    private var delayed: Task<Void,Never>?
    private var configured = false
    private var acknowledged = false
    private var lastFailure = ""
    var queryID: UInt16? { query?.requestID }
    var lastID: UInt16? { lastQuery?.requestID }

    init(client: UInt64, root: URL, requestCurrent: Bool = false, send: @escaping (GFDIMessage)->Void, write: @escaping (Data)->Void,
         allocate: @escaping ()->UInt16, report: @escaping (String)->Void, finish: @escaping (Bool)->Void) {
        self.requestCurrent = requestCurrent; self.client = client; self.root = root; self.sendFrame = send
        self.write = write; self.allocate = allocate; self.report = report; self.finish = finish
    }
    func start() {
        report("CIRQA · 正在协商本地文件读取")
        ask(Wire.bytesField(13,Wire.bytesField(8,Wire.bytesField(16, Data()))), .caps)
    }
    private func ask(_ body: Data, _ state: Phase) {
        phase = state
        let id = allocate()
        query = GFDIBatteryTransfer(requestID: id)
        var w = GFDIWriter()
        w.u16(id); w.u32(0); w.u32(UInt32(body.count)); w.u32(UInt32(body.count)); w.data(body)
        expiry = Date().addingTimeInterval(18)
        sendFrame(GFDIMessage(number: 5043, payload: Data(w.bytes)))
    }
    func ack(_ status: UInt8, _ payload: Data) -> Bool {
        guard let query else { return false }
        var r = GFDIReader(payload)
        guard (try? r.u16()) == query.requestID else { return false }
        let off = try? r.u32(), ok = try? r.u8(), detail = try? r.u8()
        if status != 0 || off != 0 || ok != 0 || (detail != 0 && detail != 101) {
            fail("请求被拒绝 \(status)/\(ok ?? 255)/\(detail ?? 255)")
        }
        return true
    }
    func response(_ message: GFDIMessage, id: UInt16) {
        do {
            if var old = lastQuery, id == old.requestID {
                let fragment = try old.accept(message.payload)
                sendFrame(message.response(payload: fragment.ack))
                return
            }
            guard var q = query, q.requestID == id else { return }
            let part = try q.accept(message.payload)
            sendFrame(message.response(payload: part.ack))
            query = q
            expiry = Date().addingTimeInterval(18)
            guard q.complete, !part.duplicate else { return }
            lastQuery = q; query = nil
            let packet = try Fields(q.data)
            switch phase {
            case .caps:
                guard packet.strings[13] != nil else { fail("能力响应不完整"); return }
                if requestCurrent {
                    report("CIRQA · 请求手环同步监测记录")
                    ask(Wire.bytesField(13, Wire.bytesField(1,Data())), .sync)
                } else { list(nil) }
            case .sync:
                let response = try packet.child(13).child(2)
                reportLines.append("sync response " + String(describing: response.ints[1]))
                // One normal snapshot of buffered monitoring data. Never mark records as synced.
                report("CIRQA · 请求整理本次监测数据")
                ask(Wire.bytesField(47, Wire.bytesField(3, Wire.integerField(1,0))), .flush)
            case .flush:
                let answer = try packet.child(47).child(4)
                reportLines.append("monitor response " + String(describing: answer.ints[1]))
                phase = .settling
                expiry = Date().addingTimeInterval(2)
            case .list: try page(packet.child(43).child(10))
            case .pull:
                let answer = try packet.child(43).child(2)
                guard answer.ints[1] == 0, answer.ints[2] == 0, (answer.ints[7] ?? 0) == 0,
                      let token = answer.ints[3].flatMap(UInt32.init(exactly:)) else {
                    fail("手环未提供原始文件 \(answer.ints[1] ?? 255)/\(answer.ints[2] ?? 255)/\(answer.ints[7] ?? 0)"); return
                }
                phase = .receiving
                var w = GFDIWriter(); w.u16(0); w.u32(token)
                config = Data(w.bytes); expected = 0; unacked = 0
                configured = false; acknowledged = false; attempts = 0; bytes = Data()
                sendConfig()
            default: break
            }
        } catch {
            if query != nil { sendFrame(message.response(status: 5)) }
            fail("响应异常，\(error.localizedDescription)")
        }
    }
    private func list(_ cursor: UInt64?) {
        var body = Data()
        if let cursor { body = Wire.integerField(1,cursor) }
        else if pass > 0 {
            var flag = GFDIWriter()
            flag.u8(9); flag.u64(42405); flag.u8(17); flag.u64(42405)
            body = Wire.integerField(3,10) + Wire.bytesField(5,Data(flag.bytes))
            if pass == 1 {
                for type in [49,68,32,73,79,4,44,70,72] {
                    let dataType = Wire.integerField(1,0) + Wire.bytesField(2, Data("FIT_TYPE_\(type)".utf8))
                    body += Wire.bytesField(6, dataType)
                }
            }
            if pass > 0 { body += Wire.integerField(7,0) }
        }
        report("CIRQA · 正在读取\(pass == 1 ? "健康" : "文件")目录，已列出 \(items.count) 项")
        ask(Wire.bytesField(43,Wire.bytesField(9,body)), .list)
    }
    private func page(_ p: Fields) throws {
        reportLines.append("list pass \(pass) status \(p.ints[1] ?? 255) count \(p.strings[4]?.count ?? 0)")
        guard p.ints[1] == 0 else {
            if pass == 1, p.ints[1] == 6 { pass = 2; pages = 0; list(nil); return }
            if pass > 0 { prepare(); return }
            fail("目录请求返回状态 \(p.ints[1] ?? 255)"); return
        }
        guard p.ints[2] != nil || p.ints[3] != nil else { fail("缺少目录页标记"); return }
        let entries = try (p.strings[4] ?? []).map { try Fields($0) }
        ingest(entries)
        pages += 1
        if let cursor = p.ints[2] {
            guard pages < 150, !entries.isEmpty else { fail("目录未能完整返回"); return }
            list(cursor); return
        }
        if pass == 0 {
            pass = 1; pages = 0; list(nil); return
        }
        if pass == 1 {
            pass = 2; pages = 0; list(nil); return
        }
        prepare()
    }
    // Smart 43.12 notifications may arrive ahead of the directory or during a pull.
    func notice(_ bytes: Data, duplicate: Bool) -> Bool {
        guard phase != .done, let refs = try? Fields(bytes).child(43).child(12),
              let raw = refs.strings[1], !raw.isEmpty, let entries = try? raw.map({try Fields($0)}) else { return false }
        if !duplicate {
            notices += entries.count
            ingest(entries)
            reportLines.append("file notices \(entries.count)")
        }
        return true
    }
    private func ingest(_ entries:[Fields]) {
        var types = typeMap
        for entry in entries {
            if let dt = try? entry.child(2), let k = dt.ints[3], let name = dt.text(2) { types[k] = name }
        }
        typeMap = types
        for e in entries {
            guard let id = try? e.child(1), let a = id.fixed[1], let b = id.fixed[2] else { continue }
            let uid = a + b
            let dt = try? e.child(2)
            let name = dt?.text(2) ?? dt?.ints[3].flatMap { types[$0] } ?? "Unknown"
            let item = CIRQAItem(uid: uid,type: name,size: Int(clamping: e.ints[3] ?? 0),modified: e.ints[7], format: dt?.ints[1], typeKey: dt?.ints[3], flags: e.ints[4])
            if let i=positions[uid] {
                let current=items[i]
                // Three overlapping directory passes and unsolicited notices may
                // arrive out of order. Keep the greatest device revision. Enrich
                // an otherwise identical entry if its type was initially unknown.
                let newer=(item.modified ?? 0) > (current.modified ?? 0)
                let same=(item.modified ?? 0)==(current.modified ?? 0)
                let enriched=same && ((current.type=="Unknown" && name != "Unknown") ||
                                      (!current.eligible && item.eligible && current.size==0))
                guard (newer || enriched),item.size>0 else {continue}
                var replacement=item
                if replacement.type=="Unknown" {replacement.type=current.type}
                items[i]=replacement
                guard prepared,phase != .checking else {continue}
                // The first entry may already be negotiated. Never relabel a
                // partially received file with the next revision's metadata.
                let active=(phase == .registering || phase == .pull || phase == .receiving) ? 1:0
                if let slot=queue.indices.first(where:{$0>=active && queue[$0].uid==uid}) {
                    if replacement.eligible {queue[slot]=replacement}
                    else {queue.remove(at:slot)}
                } else if replacement.eligible {queue.append(replacement)}
            } else {
                positions[uid]=items.count
                items.append(item)
                if prepared,phase != .checking,item.eligible {queue.append(item)}
            }
        }
    }

    private nonisolated static func localURL(_ item: CIRQAItem,root:URL) -> URL {
        root.appendingPathComponent("FIT").appendingPathComponent("\(item.fit ?? 0)-\(item.key)-\(item.size)-\(item.modified ?? 0).fit")
    }
    private nonisolated static func auxiliary(_ item: CIRQAItem,root:URL) -> URL {
        root.appendingPathComponent("Other").appendingPathComponent(localURL(item,root:root).deletingPathExtension().lastPathComponent+".bin")
    }
    private nonisolated static func regularFile(_ path:URL,expected:Int)->Bool {
        guard let info=try? path.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]) else {return false}
        return info.isRegularFile==true && info.isSymbolicLink != true && info.fileSize==expected
    }
    private func prepare() {
        guard !prepared else { return }
        prepared=true
        phase = .checking
        expiry=Date().addingTimeInterval(120)
        report("CIRQA · 正在校验本机已有文件")
        let candidates=items,folder=root
        // Avoid synchronous I/O and CRC scans on the main (Bluetooth/UI)
        // actor. Only the actor chooses which files will be requested.
        cacheCheck=Task { @MainActor [weak self] in
            let work=Task.detached(priority:.utility) {
                var fit=Set<String>(),aux=Set<String>()
                for item in candidates where item.eligible {
                    if Task.isCancelled {break}
                    let url=Self.localURL(item,root:folder)
                    if Self.regularFile(url,expected:item.size),
                       let data=try? Data(contentsOf:url,options:.mappedIfSafe),
                       data.count==item.size,Self.valid(data) {
                        fit.insert(url.lastPathComponent)
                    } else if item.fit==nil,Self.regularFile(Self.auxiliary(item,root:folder),expected:item.size) {
                        aux.insert(url.lastPathComponent)
                    }
                }
                return (fit,aux)
            }
            let cached=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
            guard let self,!Task.isCancelled,self.phase == .checking else {return}
            self.cacheCheck=nil
            do {try GarminPrivateFile.write(JSONEncoder().encode(self.items),to:folder.appendingPathComponent("index.json"))}
            catch {self.stop("本机文件目录保存失败",false);return}
            // Notices received during the scan are included, and cannot match
            // an older cached revision with a different size or revision.
            let pending=self.items.filter(\.eligible).sorted{a,b in
                a.priority==b.priority ? (a.modified ?? 0)>(b.modified ?? 0):a.priority<b.priority
            }
            for item in pending {
                let name=Self.localURL(item,root:folder).lastPathComponent
                if cached.0.contains(name) {self.skipped+=1}
                else if cached.1.contains(name) {self.nonFIT+=1}
                else {self.queue.append(item)}
            }
            self.next()
        }
    }
    private func next() {
        guard let item = queue.first else {
            let info = (nonFIT > 0 ? "，附加 \(nonFIT) 份" : "") + (failures > 0 ? "，失败 \(failures) 份" : "")
            stop("目录 \(items.count) 项，新增 \(saved) 份 FIT，已有 \(skipped) 份\(info)", failures == 0)
            return
        }
        report("CIRQA · 正在读取\(item.label)  \(saved + failures + 1) / \(saved + failures + queue.count)")
        register(0x2018)
    }
    private func management(_ cmd: UInt8, _ arg: UInt8) {
        var w = GFDIWriter()
        w.u8(0); w.u8(cmd); w.u64(client); w.u16(service); w.u8(arg)
        write(Data(w.bytes))
    }
    private func register(_ svc: UInt16) {
        phase = .registering; service = svc; handle = 0
        expiry = Date().addingTimeInterval(12)
        management(0,2)
    }
    func control(_ command: UInt8, _ svc: UInt16, _ input: GFDIReader) -> Bool {
        guard svc == service, svc != 0 else { return false }
        var r = input
        if command == 1, phase == .registering {
            guard let code = try? r.u8() else { fail("没有注册状态"); return true }
            if code != 0 {
                if code == 2 || code == 4 { stop("文件通道暂时不可用，状态 \(code)", false) }
                else if service < 0xe018 { register(service + 0x2000) }
                else { fail("文件通道注册失败 \(code)") }
                return true
            }
            guard let h = try? r.u8(), (0x80...0x87).contains(h), let item = queue.first else {
                fail("未分配可靠通道"); return true
            }
            handle = h
            ask(item.pull,.pull)
        } else if command == 3 || command == 4 {
            guard (try? r.u8()) == handle else { return true }
            if phase == .closing { closed() }
            else if phase == .receiving || phase == .pull { handle = 0; fail("手环提前结束传输") }
        }
        return true
    }
    private func header() -> Data {
        Data([0x80 | ((handle & 7) << 4) | (expected >> 2), (expected & 3) << 6])
    }
    private func sendConfig() {
        expiry = Date().addingTimeInterval(Double(1 << attempts))
        attempts += 1; write(header() + config)
    }
    private func acknowledge() {
        delayed?.cancel(); delayed = nil; unacked = 0
        if handle != 0 { write(header()) }
    }
    func receive(_ data: Data) {
        guard data.count >= 2, let b = data.first, 0x80 | ((b >> 4) & 7) == handle,
              phase == .receiving || phase == .closing else { return }
        let second = data[data.startIndex+1]
        let ack = ((b & 15) << 2) | (second >> 6)
        if !acknowledged, ack == 1 { acknowledged = true; expiry = Date().addingTimeInterval(20) }
        guard data.count > 2 else { return }
        guard phase == .receiving, (second & 63) == expected, let item = queue.first else { acknowledge(); return }
        expected = (expected + 1) & 63; unacked += 1
        expiry = Date().addingTimeInterval(20)
        var payload = data.dropFirst(2)
        if !configured {
            guard payload.starts(with: [0,0,0]) else { acknowledge(); fail("通道协商失败"); return }
            configured = true; payload = payload.dropFirst(3)
        }
        guard bytes.count + payload.count <= item.size else { acknowledge(); fail("文件长度超出目录值"); return }
        bytes.append(contentsOf: payload)
        if bytes.count == item.size {
            acknowledge()
            if bytes.count >= 12 && !bytes[8..<12].elementsEqual(".FIT".utf8) && item.fit == nil {
                do { try GarminPrivateFile.write(bytes, to: Self.auxiliary(item,root:root)) }
                catch { fail("无法保存附加数据"); return }
                nonFIT += 1; retries = 0; queue.removeFirst()
                close(); return
            }
            guard Self.valid(bytes) else { fail("FIT 长度或 CRC 校验失败"); return }
            do { try GarminPrivateFile.write(bytes, to: Self.localURL(item,root:root)) }
            catch { fail("本机写入失败"); return }
            saved += 1; retries = 0; queue.removeFirst()
            close()
        } else if unacked >= 5 { acknowledge() }
        else if delayed == nil {
            delayed = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: 10_000_000) } catch { return }
                guard let self, !Task.isCancelled, self.phase == .receiving else { return }
                self.acknowledge()
            }
        }
    }
    nonisolated static func valid(_ d: Data) -> Bool {
        var start = d.startIndex
        guard !d.isEmpty else { return false }
        while start < d.endIndex {
            guard d.endIndex - start >= 14 else { return false }
            let h = Int(d[start])
            guard h >= 12, h <= 64, d[(start+8)..<(start+12)].elementsEqual(".FIT".utf8) else { return false }
            var count = 0
            for i in 0..<4 { count += Int(d[start+4+i]) << (8*i) }
            let end = start+h+count+2
            guard end <= d.endIndex, GFDICRC.calculate(d[start..<end]) == 0 else { return false }
            if h==14, d[start+12] != 0 || d[start+13] != 0 {
                guard GFDICRC.calculate(d[start..<(start+14)])==0 else {return false}
            }
            start = end
        }
        return true
    }
    private func close() {
        delayed?.cancel(); delayed = nil; query = nil
        phase = .closing; expiry = Date().addingTimeInterval(3)
        if handle != 0 { management(2,handle) } else { closed() }
    }
    private func closed() {
        handle = 0; service = 0; bytes = Data()
        guard phase == .closing else { return }
        phase = .closing; expiry = Date().addingTimeInterval(5)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, self.phase == .closing, self.service == 0 else { return }
            self.next()
        }
    }
    func fail(_ msg: String) {
        guard phase != .done else { return }
        let detail = "\(phase.rawValue) · \(msg)"
        reportLines.append(detail)
        if phase == .sync || phase == .flush { query = nil; list(nil); return }
        if phase == .list && pass > 0 && !items.isEmpty { query = nil; prepare(); return }
        if phase == .pull || phase == .receiving {
            report("CIRQA · \(detail)")
            if retries == 0 { retries = 1 }
            else {
                failures += 1; retries = 0; lastFailure = detail
                if !queue.isEmpty { queue.removeFirst() }
            }
            if failures < 3 { close(); return }
        }
        stop("\(detail)，已保存 \(saved) 份", false)
    }
    func cancel() {
        cacheCheck?.cancel();cacheCheck=nil
        delayed?.cancel(); delayed = nil; query = nil
        if handle != 0, phase != .closing { management(2,handle) }
        phase = .done; handle = 0
    }
    private func stop(_ msg: String, _ ok: Bool) {
        cancel()
        reportLines.append("saved \(saved), cached \(skipped), auxiliary \(nonFIT), failed \(failures), notified \(notices)")
        try? GarminPrivateFile.write(Data(reportLines.joined(separator:"\n").utf8), to: root.appendingPathComponent("sync-status.txt"))
        if prepared { try? GarminPrivateFile.write(JSONEncoder().encode(items), to: root.appendingPathComponent("index.json")) }
        report("CIRQA · \(msg)" + (lastFailure.isEmpty ? "" : " · \(lastFailure)"))
        finish(ok)
    }
    func tick(_ now: Date) {
        guard phase != .done, now > expiry else { return }
        if phase == .settling { list(nil) }
        else if phase == .closing { closed() }
        else if phase == .receiving, !acknowledged, !configured, attempts < 4 { sendConfig() }
        else { fail("超时，已收 \(bytes.count) 字节") }
    }
}

extension CIRQAFileAccess {
    /// Restrict transfer notifications to the item we just negotiated. Both
    /// identifiers, when present, must match. A failure field of zero is still
    /// a failure (TRANSPORT_FAILED), not a successful transfer.
    static func transferResult(_ data:Data, uid:Data, token:UInt32)->Bool? {
        guard let status=try? Fields(data).child(43).child(5) else{return nil}
        let number=status.ints[2]
        if let number,number != UInt64(token) {return nil}
        if status.strings[1] != nil {
            guard let uuid=try? status.child(1),let first=uuid.fixed[1],let last=uuid.fixed[2],
                  first+last == uid else{return nil}
        } else if number==nil {return nil}
        return status.ints[3]==nil && (status.ints[4] ?? 0)==0 && (status.ints[6] ?? 0)==0
    }
}
