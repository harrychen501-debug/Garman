import Foundation

/// On a short wake, the band can send the current levels once before the
/// device identity response. Keep only the latest of each, in this link.
struct BandOpeningSamples {
  private var link: Date?
  private var expected: String?
  private var pending = [MetricKind: MetricSample]()

  mutating func hold(_ sample: MetricSample, since start: Date, paired: String) -> Bool {
    guard sample.origin == .watch, sample.timestampIsMeasurement != false,
          sample.timestamp >= start, sample.value.isFinite,
          sample.value.rounded() == sample.value else { return false }
    switch sample.kind.rawValue {
    case "bodyBattery": guard (0...100).contains(sample.value) else { return false }
    case "intensityMinutes": guard (0...32766).contains(sample.value) else { return false }
    default: return false
    }
    if link != start || expected != paired {
      pending.removeAll()
      link = start
      expected = paired
    }
    if let old = pending[sample.kind], old.timestamp > sample.timestamp { return true }
    pending[sample.kind] = sample
    return true
  }

  mutating func take(confirmed device: String, since start: Date) -> [MetricSample] {
    defer { self = Self() }
    guard expected == device, link == start else { return [] }
    return pending.values.sorted { $0.timestamp < $1.timestamp }
  }
}

/// Only live, attributed readings pass through this memory buffer. The
/// account-wide chart cache cannot identify the peripheral that sent a point.
struct PanelTrail {
  private(set) var owner = ""
  private var data = [String: [Int: DayReview.Reading]]()
  mutating func record(_ id: String, value: Double, at date: Date, device: String) {
    guard !device.isEmpty, value.isFinite, Self.keys.contains(id) else { return }
    if owner != device {
      data.removeAll()
      owner = device
    }
    let bucket = TrendGrid.slot(date)
    if let newer = data[id]?[bucket], newer.date > date { return }
    data[id, default: [:]][bucket] = DayReview.Reading(date: date, value: value, recovered: false)
    if (data[id]?.count ?? 0) > TrendGrid.count + 8 {
      let last = data[id]?.keys.max() ?? bucket
      data[id] = data[id]?.filter { $0.key >= last - TrendGrid.count - 2 }
    }
  }
  func points(_ id: String, device: String) -> [DayReview.Reading] {
    guard owner == device, let values = data[id] else { return [] }
    return Array(values.values)
  }
  struct Energy {
    let value:Double
    let stamp:Date
    let showTime:Bool
  }
  /// Prefer fresh measured data. A missing update can never replace an
  /// attributed sample with a blank, nor extend its timestamp.
  func energy(_ live:MetricSample?, device:String?, since:Date?, now:Date, unavailable:Bool)->Energy? {
    guard let device,!device.isEmpty,let since,since<=now else{return nil}
    let maxAge=MetricKind.bodyBattery.definition.freshness
    func valid(_ date:Date,_ value:Double)->Bool {
      (0...maxAge).contains(now.timeIntervalSince(date)) && (0...100).contains(value)
    }
    var candidate:Energy?
    if let p=live,p.kind == .bodyBattery,p.origin == .watch,p.timestampIsMeasurement != false,
       p.timestamp>=since,valid(p.timestamp,p.value) {
      candidate=Energy(value:p.value,stamp:p.timestamp,showTime:unavailable || now.timeIntervalSince(p.timestamp)>900)
    }
    if let saved=points("bodyBattery",device:device).filter({valid($0.date,$0.value)}).max(by:{$0.date<$1.date}),
       saved.date > (candidate?.stamp ?? .distantPast) {
      candidate=Energy(value:saved.value,stamp:saved.date,showTime:true)
    }
    return candidate
  }
  private static let keys = Set([
    "heartRate", "respiration", "hrv", "spo2", "bodyBattery", "stress",
  ])
}
