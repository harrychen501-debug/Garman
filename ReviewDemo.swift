import Foundation

/// Fixed example date and generated samples. No storage, Bluetooth or network access.
extension DayReview {
  static let example: DayReview = {
    let window = ReviewWindow(
      yesterdayOf: ISO8601DateFormatter().date(from: "2026-12-28T09:45:18+08:00")!,
      timeZone: TimeZone(secondsFromGMT: 28800)!)
    var report = DayReview(window: window)
    func stamp(_ minute: Int) -> Date { window.start.addingTimeInterval(Double(minute) * 60) }
    for k in 0..<1440 {
      let t = Double(k)
      let night = k < 401 || k > 1386
      let brisk = (1032..<1070).contains(k)
      let active = (728..<747).contains(k)
      let gap = (528..<594).contains(k) || (835..<883).contains(k) || k >= 1415
      let fit = k < 392 || (775...996).contains(k)
      let wave = sin(t / 25) + 0.52 * cos(t / 9) + 0.38 * sin(t * 0.9)
      let rising = brisk ? min(1, (t - 1031) / 9) * (36 + 6 * sin((t - 1032) / 14)) : 0
      let cooldown = k >= 1070 && k < 1095 ? 34 * exp(-(t - 1070) / 6) : 0
      let effort = rising + cooldown + (active ? 20 : 0)
      let rate = (night ? 56.0 : 73.0) + wave * 3.3 + effort
      let power = night && k < 401 ? 38 + t * 0.13 : 90 - (t - 401) * 0.057
      if !gap && !fit && k % 3 == 0 {
        let progress = min(1, max(0, (t - 400) / 1014))
        let walk = 0.17 * min(1, max(0, (t - 728) / 19))
        let run = 0.36 * min(1, max(0, (t - 1032) / 38))
        let change = 0.47 * progress + walk + run
        report.add("steps", at: stamp(k), value: floor(11524 * change), recovered: false)
        report.add(
          "calories", at: stamp(k), value: floor(1600 * t / 1414 + 534 * change), recovered: false)
        report.add(
          "intensityMinutes", at: stamp(k), value: floor(62 * (walk + run) / 0.53), recovered: false
        )
        report.add("floors", at: stamp(k), value: floor(14 * progress), recovered: false)
      }
      if !gap {
        if k % 10 == 0 {
          report.add(
            "vigorousMinutes", at: stamp(k), value: min(12, max(0, t - 1050)), recovered: true)
        }
        let vitals: [(String, Double)] = [
          ("heartRate", rate.rounded()), ("hrv", (60000 / rate + wave * 8).rounded()),
          ("respiration", (night ? 13.0 : 15.4) + wave * 0.7 + effort * 0.19),
          ("spo2", (97.5 + wave * 0.96).rounded()), ("bodyBattery", power.rounded()),
          ("stress", ((night ? 12.0 : 33.0) + 8 * wave + effort * 0.64).rounded()),
        ]
        for (id, v) in vitals {
          if id == "stress" && (active || brisk) { continue }
          if id == "spo2" && k % 9 != 0 { continue }
          if id == "hrv" && (fit || brisk) { continue }
          report.add(id, at: stamp(k), value: v, recovered: fit)
        }
      }
      if night && !(218..<234).contains(k) {
        let phase = k % 91
        let stage = (k == 64 || (202...211).contains(k)) ? 1 : phase < 25 ? 3 : phase > 67 ? 4 : 2
        report.add("stage", at: stamp(k), value: Double(stage), recovered: true)
        if k % 5 == 0 {
          report.add(
            "hrvPoint", at: stamp(k), value: 48 + 6 * wave + (stage == 3 ? 5 : 0), recovered: true)
        }
        if k % 2 == 0 {
          report.add(
            "wristTemp", at: stamp(k), value: 33.3 + 0.2 * wave - 0.55 * cos(t / 90),
            recovered: true)
        }
        if k % 10 == 0 {
          let disturbance = (200...215).contains(k) ? 2 : (317...355).contains(k) ? 1 : 0
          report.add("disruption", at: stamp(k), value: Double(disturbance), recovered: true)
        }
      }
    }
    for (key, v) in [
      "sleepScore": 82.0, "nightHRV": 48.0, "skinDelta": -0.35, "sleepNeed": 480.0,
      "weeklyHRV": 49.1, "highHRV": 63.0, "balancedHRVLow": 44.0, "balancedHRVHigh": 57.0,
      "hrvStatus": 4.0, "dayRestingHR": 55.0, "skinWeekDelta": -0.12, "disruptionSeverity": 1.0,
      "sleepDurationScore": 79.0, "deepSleepScore": 84.0, "lightSleepScore": 80.0,
      "remSleepScore": 82.0, "combinedAwakeScore": 85.0, "awakeTimeScore": 88.0,
      "awakeningsCountScore": 82.0, "sleepRestlessnessScore": 76.0, "interruptionsScore": 87.0,
      "sleepQuality": 81.0, "sleepRecovery": 78.0, "awakenings": 2.0, "sleepStress": 17.3,
    ] {
      report.add(key, at: stamp(402), value: v, recovered: true)
    }
    for (key, v) in [
      "steps": 11524.0, "calories": 2134.0, "intensityMinutes": 62.0, "floors": 14.0,
    ] {
      report.add(key, at: stamp(1414), value: v, recovered: false)
    }
    report.add(
      BandNap(start: stamp(793), end: stamp(815), updated: stamp(816), deleted: false, source: 0))
    let brisk = BandWorkout(
      row: [16: 107, 17: 121, 169: 2150, 24: 16, 137: 0, 22: 18, 11: 182],
      zones: [12, 182, 900, 888, 258, 0], elapsed: 2280)
    report.add(
      Activity(start: stamp(728), end: stamp(747), sport: 11, timerSeconds: 1100, metres: 1520))
    report.add(
      Activity(
        start: stamp(1032), end: stamp(1070), sport: 11, timerSeconds: 2240, metres: 2810,
        workout: brisk))
    return report
  }()
}
