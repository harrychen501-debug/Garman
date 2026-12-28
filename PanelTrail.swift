import Foundation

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
  private static let keys = Set([
    "heartRate", "respiration", "hrv", "spo2", "bodyBattery", "stress",
  ])
}
