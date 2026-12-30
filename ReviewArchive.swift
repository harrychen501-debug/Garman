import CoreFoundation
import Foundation

/// An ephemeral, band-scoped projection, rebuilt on explicit requests only.
/// No chart aggregates from a cloud account are mixed into the personal baseline.
struct ReviewArchive: Sendable {
  let now: Date
  let zone: TimeZone
  let only: ReviewWindow?
  private let calendar: Calendar
  private let fitnessBoundary: Date
  private let currentMinute: Int
  private var cachedWindow: ReviewWindow
  private(set) var days = [Date: DayReview]()
  private(set) var fitness = [FitnessSample.Source: [Date: FitnessSample]]()
  var lowerBound: Date?
  var excludedLegacy = false
  var failedFiles = 0
  var invalidRows = false
  var profileFromBand:DatedBasics?
  var calorieAudit=BandCalorieAudit()
  var confirmedSleep=[String:SleepWindow]()
  var dismissedSleep=Set<String>()
  var today: DayReview { day(0) }
  var yesterday: DayReview { day(1) }

  init(now: Date, zone: TimeZone = .current, only: ReviewWindow? = nil) {
    self.now = now
    self.zone = zone
    self.only = only
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = zone
    calendar = cal
    cachedWindow = ReviewWindow(containing: now, timeZone: zone)
    fitnessBoundary = cal.date(byAdding: .day, value: -57, to: cal.startOfDay(for: now))!
    currentMinute = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
  }

  func day(_ daysAgo: Int) -> DayReview {
    let ref = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
    return days[calendar.startOfDay(for: ref)]
      ?? DayReview(window: ReviewWindow(containing: ref, timeZone: zone))
  }
  private mutating func window(_ date: Date) -> ReviewWindow {
    if !cachedWindow.contains(date) {
      cachedWindow = ReviewWindow(containing: date, timeZone: zone)
    }
    return cachedWindow
  }
  mutating func add(_ key: String, at stamp: Date, value: Double, recovered: Bool) {
    guard stamp <= now, stamp >= (lowerBound ?? .distantPast), only?.contains(stamp) != false,
      value.isFinite
    else { return }
    let period = window(stamp)
    // Long-term comparison only needs the matching local quarter-hour and
    // overnight summaries. Avoid retaining years of second-resolution data.
    if only == nil && lowerBound == nil && stamp < fitnessBoundary
      && SleepAssessment.byKey[key] == nil
      && !["nightHRV", "skinDelta", "sleepNeed", "dayRestingHR"].contains(key)
    {
      if key == "stage" { return }
      let minute: Int
      if period.minutes == 1440 {
        minute = Int(stamp.timeIntervalSince(period.start) / 60)
      } else {
        minute =
          calendar.component(.hour, from: stamp) * 60 + calendar.component(.minute, from: stamp)
      }
      guard minute >= max(0, currentMinute - 15), minute <= currentMinute else { return }
    }
    if key=="calories",!recovered,calorieAudit.invalid(value,at:stamp) {
      days[period.start, default:DayReview(window:period)].rejectCalories(at:stamp,value:value)
      return
    }
    days[period.start, default: DayReview(window: period)].add(
      key, at: stamp, value: value, recovered: recovered)
  }
  mutating func add(_ value: FitnessSample) {
    guard value.date <= now, value.date >= (lowerBound ?? .distantPast),
      only?.contains(value.date) != false
    else { return }
    let day = window(value.date).start
    if let old = fitness[value.source]?[day], old.date > value.date { return }
    fitness[value.source, default: [:]][day] = value
  }
  mutating func add(_ nap: BandNap) {
    guard nap.start <= now, nap.start >= (lowerBound ?? .distantPast), nap.updated <= now,
      only?.contains(nap.start) != false,
      nap.deleted || ((nap.end ?? .distantFuture) <= now)
    else { return }
    let period = window(nap.start)
    days[period.start, default: DayReview(window: period)].add(nap)
  }
  mutating func add(_ sleep:RecordedSleep) {
    guard sleep.end<=now,sleep.end >= (lowerBound ?? .distantPast),
          only?.contains(sleep.end) != false else{return}
    let day=window(sleep.end)
    days[day.start,default:DayReview(window:day)].add(sleep)
  }
  mutating func add(_ session: DayReview.Activity) {
    guard session.end <= now, session.start >= (lowerBound ?? .distantPast),
      only?.contains(session.start) != false
    else { return }
    let period = window(session.start)
    days[period.start, default: DayReview(window: period)].add(session)
  }

}
