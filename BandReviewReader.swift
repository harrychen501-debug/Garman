import CoreFoundation
import Foundation

extension ReviewArchive {
  static func load(
    root: URL, device: String, now: Date, zone: TimeZone = .current, only: ReviewWindow? = nil,
    lookback: Int? = nil
  ) throws -> Self {
    guard let unit = UInt32(device), unit > 0, String(unit) == device else {
      throw CocoaError(.fileReadInvalidFileName)
    }
    let base = root.resolvingSymlinksInPath()
    let fit = base.appendingPathComponent("CIRQA").appendingPathComponent(device)
      .appendingPathComponent("FIT")
    let journals = base.appendingPathComponent("Telemetry")
    var result = Self(now: now, zone: zone, only: only)
    if let lookback, lookback > 0 { result.lowerBound = result.day(lookback).window.start }
    guard fit.standardizedFileURL.path == fit.resolvingSymlinksInPath().standardizedFileURL.path,
      journals.standardizedFileURL.path
        == journals.resolvingSymlinksInPath().standardizedFileURL.path
    else {
      throw CocoaError(.fileReadNoPermission)
    }
    var energy = CIRQAEnergyMinutes()
    if FileManager.default.fileExists(atPath: fit.path) {
      do { energy = try result.readFIT(fit, monitorUnit: unit) } catch is CancellationError { throw CancellationError() } catch
      { result.failedFiles += 1 }
    }
    if FileManager.default.fileExists(atPath: journals.path) {
      let files: [URL]
      do {
        files = try FileManager.default.contentsOfDirectory(
          at: journals, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
          options: .skipsHiddenFiles)
      } catch {
        result.failedFiles += 1
        return result
      }
      // The journal filename is the local date at write time. Include
      // adjacent dates so changing zones cannot shift a row into the wrong day.
      let accepted: Set<String>? = only.map { day in
        Set(
          (-2...2).map { n in
            day.display(day.start.addingTimeInterval(Double(n) * 86400), format: "yyyy-MM-dd")
              + ".jsonl"
          })
      }
      for url in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
      where url.pathExtension == "jsonl" {
        try Task.checkCancellation()
        guard accepted?.contains(url.lastPathComponent) != false else { continue }
        if let lower = result.lowerBound {
          let today = result.today.window
          let cut = today.display(lower.addingTimeInterval(-2 * 86400), format: "yyyy-MM-dd")
          let name = url.deletingPathExtension().lastPathComponent
          if name.count == 10 && name < cut { continue }
        }
        do { try result.readJournal(url, device: device) } catch is CancellationError {
          throw CancellationError()
        } catch { result.failedFiles += 1 }
      }
    }
    if result.failedFiles == 0, !result.invalidRows {
      for point in energy.verified(on: Array(result.days.values)) {
        result.add(point.id, at:point.date, value:point.value, recovered:true)
      }
    }
    return result
  }

  /// For the short live plot, read only tagged battery rows in the same
  /// journal days. This never writes to the journal or replaces the live tile.
  static func batteryReference(root:URL,device:String,since:Date,through end:Date,
                               zone:TimeZone = .current) -> (unit:UInt32,days:[DayReview])? {
    guard let unit=UInt32(device), unit>0, String(unit)==device, since<=end,
          end.timeIntervalSince(since)<=26*3600 else {return nil}
    let folder=root.resolvingSymlinksInPath().appendingPathComponent("Telemetry")
    guard folder.standardizedFileURL.path==folder.resolvingSymlinksInPath().standardizedFileURL.path else {return nil}
    var reference=Self(now:end,zone:zone)
    let names=Set([since,end].map {reference.today.window.display($0,format:"yyyy-MM-dd")+".jsonl"})
    for name in names {
      let file=folder.appendingPathComponent(name)
      guard FileManager.default.fileExists(atPath:file.path) else {continue}
      do {try reference.readJournal(file,device:device,batteryOnly:true)} catch {return nil}
    }
    guard !reference.invalidRows, !Task.isCancelled else {return nil}
    return (unit,Array(reference.days.values))
  }

  /// After a restart, only a recently measured battery reading from the
  /// confirmed band may be shown with its original time. Read bounded journal
  /// tails, off the main actor. Never restore a heart rate or an HRV this way.
  static func recentBattery(root:URL,device:String,now:Date,zone:TimeZone = .current) -> DayReview.Reading? {
    guard let unit=UInt32(device),unit>0,String(unit)==device else{return nil}
    let folder=root.resolvingSymlinksInPath().appendingPathComponent("Telemetry",isDirectory:true)
    guard folder.standardizedFileURL.path==folder.resolvingSymlinksInPath().standardizedFileURL.path else{return nil}
    let window=ReviewWindow(containing:now,timeZone:zone)
    let dates=[now,now.addingTimeInterval(-3600)].map{window.display($0,format:"yyyy-MM-dd")}
    let name=Data("bodyBattery".utf8)
    var result:DayReview.Reading?
    var clock=JournalClock()
    for date in Set(dates) {
      if Task.isCancelled {return nil}
      let url=folder.appendingPathComponent(date+".jsonl")
      guard let props=try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey]),
            props.isRegularFile==true,props.isSymbolicLink != true,
            let file=try? FileHandle(forReadingFrom:url) else {continue}
      defer {try? file.close()}
      guard let length=try? file.seekToEnd(),length>0 else{continue}
      let cap=UInt64(8*1024*1024)
      do {
        try file.seek(toOffset:length>cap ? length-cap:0)
        guard let bytes=try file.read(upToCount:Int(min(length,cap))) else {continue}
        var end=bytes.endIndex
        while end>bytes.startIndex {
          if Task.isCancelled {return nil}
          let separator=bytes[..<end].lastIndex(of:10)
          let start=separator.map{$0+1} ?? bytes.startIndex
          let line=bytes[start..<end]
          end=separator ?? bytes.startIndex
          if separator==nil && length>cap {break}
          guard !line.isEmpty,line.count<=32_768,line.range(of:name) != nil,
                let obj=(try? JSONSerialization.jsonObject(with:line)) as? [String:Any],
                obj["device"] as? String==device,obj["origin"] as? String=="watch",
                obj["kind"] as? String=="bodyBattery",obj["timestampIsMeasurement"] as? Bool != false,
                let value=obj["value"] as? NSNumber,CFGetTypeID(value) != CFBooleanGetTypeID(),
                (0...100).contains(value.doubleValue),
                let time=obj["timestamp"] as? String,let instant=clock.date(time),
                (0...3600).contains(now.timeIntervalSince(instant)),
                result==nil || result!.date<instant else{continue}
          result=DayReview.Reading(date:instant,value:value.doubleValue,recovered:false)
        }
      } catch {continue}
    }
    return result
  }

  /// Read once and bound lines. Untagged rows from old versions cannot be
  /// safely attributed to the paired device, even if a single band is nearby.
  private mutating func readJournal(_ url: URL, device: String, batteryOnly:Bool=false) throws {
    let attrs = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
    guard attrs.isRegularFile == true, attrs.isSymbolicLink != true else {
      throw CocoaError(.fileReadNoPermission)
    }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var clock = JournalClock()
    let batteryName=Data("bodyBattery".utf8)
    func consume(_ line: Data) {
      guard !line.isEmpty else { return }
      if batteryOnly, line.range(of:batteryName) == nil {return}
      guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
        invalidRows = true
        return
      }
      let derived=(obj["kind"] as? String == "rmssd60")
      guard obj["origin"] as? String == (derived ? "garman":"watch"), obj["timestampIsMeasurement"] as? Bool != false
      else { return }
      guard let owner = obj["device"] as? String else {
        excludedLegacy = true
        return
      }
      guard owner == device else { return }
      if batteryOnly, obj["kind"] as? String != "bodyBattery" {return}
      guard let id = obj["kind"] as? String, let token = obj["timestamp"] as? String,
        let v = obj["value"] as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID()
      else {
        invalidRows = true
        return
      }
      guard let date = clock.date(token) else {
        invalidRows = true
        return
      }
      add(id, at: date, value: v.doubleValue, recovered: false)
    }
    var pending = Data()
    while let chunk = try handle.read(upToCount: 65536), !chunk.isEmpty {
      try Task.checkCancellation()
      pending.append(chunk)
      var head = pending.startIndex
      for end in pending.indices where pending[end] == 10 {
        guard end - head < 1_000_000 else { throw CocoaError(.fileReadCorruptFile) }
        consume(pending[head..<end])
        head = end + 1
      }
      if head > pending.startIndex { pending.removeSubrange(pending.startIndex..<head) }
      guard pending.count < 1_000_000 else { throw CocoaError(.fileReadCorruptFile) }
    }
    if !pending.isEmpty { consume(pending) }
  }
}

/// The app's journal writes ISO-8601 UTC to the second. Parse this very
/// common shape with one calendar conversion per UTC day. The general ISO
/// parsers still handle older fractional and non-UTC records.
struct JournalClock {
  private let regular = ISO8601DateFormatter()
  private let fractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()
  private var lastDay = 0
  private var midnight = Date.distantPast
  mutating func date(_ token: String) -> Date? {
    if token.utf8.count == 20, token.utf8.last == 90 {
      let a = Array(token.utf8)
      guard a[4] == 45, a[7] == 45, a[10] == 84, a[13] == 58, a[16] == 58 else { return nil }
      func pair(_ offset: Int) -> Int {
        let high = Int(a[offset]) - 48
        let low = Int(a[offset + 1]) - 48
        return (0...9).contains(high) && (0...9).contains(low) ? high * 10 + low : -1
      }
      let y1 = pair(0)
      let y2 = pair(2)
      let mo = pair(5)
      let d = pair(8)
      let h = pair(11)
      let m = pair(14)
      let s = pair(17)
      guard y1 >= 0, y2 >= 0, (1...12).contains(mo), (1...31).contains(d),
        (0...23).contains(h), (0...59).contains(m), (0...59).contains(s)
      else { return nil }
      let key = y1 * 1_000_000 + y2 * 10000 + mo * 100 + d
      let seconds = Double(h * 3600 + m * 60 + s)
      if lastDay != key {
        guard let instant = regular.date(from: token), regular.string(from: instant) == token else {
          return nil
        }
        lastDay = key
        midnight = instant.addingTimeInterval(-seconds)
      }
      return midnight.addingTimeInterval(seconds)
    }
    guard token.utf8.count <= 64 else { return nil }
    return (token.contains(".") ? fractional : regular).date(from: token)
  }
}
