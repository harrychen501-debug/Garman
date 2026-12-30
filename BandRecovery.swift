import Foundation

/// A device-local view of verified FIT points. The archive remains the source
/// of truth. Rebuilding the index never appends old points to the live journal.
struct BandRecoveryIndex: Sendable {
    let device: String
    private let buckets: [String:[BandTimedSample]]
    private var audit=BandCalorieAudit()
    func invalidCalorie(_ value:Double, at stamp:Date, for owner:String)->Bool {
        !owner.isEmpty && owner==device && audit.invalid(value,at:stamp)
    }
    init(device: String, samples: [BandTimedSample], audit: BandCalorieAudit = BandCalorieAudit()) {
        self.audit=audit
        self.device=device
        buckets=Dictionary(grouping:samples,by:\.id).mapValues { $0.sorted { $0.date < $1.date } }
    }
    var counts: [String:Int] { buckets.mapValues(\.count) }
    func query(_ id:String, device:String, from start:Date, through end:Date) -> [BandTimedSample] {
        guard !device.isEmpty, self.device == device, start<=end, let values=buckets[id] else { return [] }
        var i=0, j=values.count
        while i<j {
            let m=i+(j-i)/2
            if values[m].date<start { i=m+1 } else { j=m }
        }
        let first=i
        while i<values.count && values[i].date<=end { i+=1 }
        return Array(values[first..<i])
    }
}

/// A ready notification may precede identity, or the same channel may be
/// announced multiple times during one handshake. Key the pull to the local
/// connection epoch, not a stale ID saved in preferences.
struct BandReadGate {
    private var claimed:(String,Date)?
    mutating func take(device:String?,confirmed:String,link:Date?,ready:Bool,blocked:Bool)->Bool {
        guard ready,!blocked,let link,let device,device==confirmed,
              let unit=UInt32(device),unit>0 else {return false}
        if let previous=claimed,previous.0==device,previous.1==link {return false}
        claimed=(device,link)
        return true
    }
}

/// A newly connected band may not have finished processing the night yet.
/// Scope retries to the identified, visible board. Remember manual reads too.
struct SleepReadGate {
    private var last:(device:String,link:Date,stamp:Date)?
    mutating func didRead(device:String,link:Date,at date:Date) {
        last=(device,link,date)
    }
    mutating func take(device:String?,confirmed:String,link:Date?,at now:Date,
                       waiting:Bool,ready:Bool,blocked:Bool)->Bool {
        guard waiting,ready,!blocked,let link,let device,device==confirmed,
              let unit=UInt32(device),unit>0 else{return false}
        if let last,last.device==device,last.link==link,
           (0..<300).contains(now.timeIntervalSince(last.stamp)) {return false}
        didRead(device:device,link:link,at:now)
        return true
    }
}

@MainActor extension AppModel {
    func reloadBandArchive() {
        guard !preview, !isMaintainingLocalStorage, !isClearingReadingHistory,
              let device=bluetooth.bandArchiveID, device==watchUnitID else {return}
        let folder=AppPaths.directory("CIRQA").appendingPathComponent(device).appendingPathComponent("FIT")
        let root=folder.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let end=Date()
        // Cover the full analysis day and the last hour even after midnight.
        let start=min(Calendar.current.startOfDay(for:end),end.addingTimeInterval(-3600))
        let revision=UUID()
        bandReadRevision=revision
        bandReadTask?.cancel()
        let read=Task.detached(priority:.utility) {
            var audit=BandCalorieAudit()
            let reference=ReviewArchive.batteryReference(root:root,device:device,since:start,through:end)
            let samples=BandBackfill.load(folder,since:start,through:end,calories:&audit,energyReference:reference)
            return BandRecoveryIndex(device:device,samples:samples,audit:audit)
        }
        bandReadTask=read
        Task { @MainActor [weak self] in
            let index=await read.value
            guard let self,!read.isCancelled,self.bandReadRevision==revision,self.watchUnitID==device,
                  !self.isMaintainingLocalStorage,!self.isClearingReadingHistory else {return}
            self.bandReadTask=nil
            self.bandHistory=index
            self.writeRuntimeState()
        }
    }
    func recoveredSamples(for kind:MetricKind, from start:Date, through end:Date)->[BandTimedSample] {
        guard !preview, !isClearingReadingHistory, !isMaintainingLocalStorage,
              !bluetooth.isConnected || bluetooth.bandArchiveID==watchUnitID else {return []}
        return bandHistory.query(kind.rawValue,device:watchUnitID,from:start,through:end)
    }
}
