import Foundation

enum BandAlarmRepeat: String, CaseIterable, Identifiable, Sendable {
  case once = "Once", daily = "Daily", weekday = "Weekday"
  var id: String { rawValue }
  var label: String {
    switch self {
    case .once: return "单次"
    case .daily: return "每天"
    case .weekday: return "工作日"
    }
  }
  var rowID: UInt32 {
    switch self {
    case .once: return 0
    case .daily: return 1
    case .weekday: return 2
    }
  }
}

struct BandAlarm: Identifiable, Equatable, Sendable {
  let id: UInt32
  let minutes: Int
  let smart: Bool
  let enabled: Bool
  let schedule: BandAlarmRepeat?
  let repeatLabel: String
  let editable: Bool
  fileprivate let caption: String

  fileprivate func matches(_ other: Self) -> Bool {
    minutes == other.minutes && smart == other.smart && enabled == other.enabled
      && repeatLabel == other.repeatLabel
  }
}

/// CIRQA real-time settings. Opening Add Alarm can itself create a record.
/// Only an explicit save of a new alarm may request that composition.
@MainActor enum BandAlarmService {
  typealias Send = (Data) async throws -> Data
  private typealias P = GFDIConnectIQ.Proto
  private static let n = P.integer
  private static let b = P.bytes
  private static let list: UInt32 = 197
  private enum Failure: Error { case changed }
  private static func check(_ condition: Bool) throws {
    if !condition { throw Failure.changed }
  }
  private static func sub(_ p: P, _ k: UInt64) throws -> P { try P(p.blob(k) ?? Data()) }
  private static func label(_ p: P, _ k: UInt64 = 3) throws -> String {
    try sub(p, k).text(2) ?? ""
  }
  private static func only(_ entries: [P]) throws -> P {
    guard entries.count == 1, let x = entries.first else { throw Failure.changed }
    return x
  }
  private static func row(_ page: P, _ field: UInt64, _ id: UInt32) throws -> P {
    try only(page.blobs(field).map { try P($0) }.filter { try $0.requiredUInt32(1) == id })
  }

  private static func call(_ method: UInt64, _ id: UInt32, _ payload: Data, _ send: Send)
    async throws -> P
  {
    try Task.checkCancellation()
    let request = b(42, b(method, n(1, UInt64(id)) + payload))
    let raw = try await send(request)
    try Task.checkCancellation()
    guard try GFDIRealtimeSettingsQuery(request)?.accepts(raw) == true else {
      throw Failure.changed
    }
    let result = try sub(sub(P(raw), 42), method + 1)
    try check(try result.number(1) == 0)
    return result
  }
  private static func page(_ id: UInt32, _ send: Send, state: Bool = false) async throws -> P {
    let params = state ? Data() : n(2, 0) + b(3, Data("en_US".utf8))
    let result = try await call(state ? 3 : 1, id, params, send)
    let p = try row(result, 2, id)
    try check(p.blobs(state ? 4 : 5).count <= 128)
    return p
  }
  /// Opt-in inspection of the button controls on a paired band. Follow only
  /// native settings links exposed in its menu. No edits, action rows, raw
  /// labels or values for unrelated settings leave this operation.
  static func buttonSettings(send: Send) async throws -> [String] {
    let root:UInt32 = 36352
    var pending = [(root, "root")], seen:Set<UInt32> = [root], flags = Set<String>()
    let sections = ["system":"system", "button controls":"controls",
                    "button control":"controls", "buttons":"controls",
                    "activities":"activities", "activities & apps":"activities",
                    "activity settings":"activities"]
    let fields = ["hold to start activity":"hold", "hold to start":"hold",
                  "hold to start/stop":"hold", "hold to start/stop activity":"hold",
                  "favorite activity":"favorite", "favourite activity":"favorite",
                  "activity shortcut":"favorite", "activity button":"activityButton",
                  "broadcast heart rate":"broadcast"]
    while !pending.isEmpty {
      let (id, section) = pending.removeFirst()
      let def:P
      do {def = try await page(id,send)}
      catch Failure.changed where id != root {flags.insert(section+"Unavailable");continue}
      flags.insert(section+"Read")
      var switches:[UInt32] = []
      for bytes in def.blobs(5) {
        let entry=try P(bytes)
        let title=try label(entry).trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        if let key=fields[title] {
          flags.insert(key)
          if key=="hold",try entry.number(2)==3 {switches.append(try entry.requiredUInt32(1))}
          continue
        }
        guard let destination=sections[title],
              section=="root" || (section=="system" && destination=="controls") else{continue}
        flags.insert(destination+"Listed")
        let link=try sub(entry,9)
        guard try link.number(1)==0,let target=try link.number(2),target>0,target<65536,
              target != UInt64(list),seen.count<6,seen.insert(UInt32(target)).inserted else{continue}
        pending.append((UInt32(target),destination))
      }
      if switches.count==1,let toggle=switches.first {
        let state=try await page(id,send,state:true)
        try check(try def.number(2)==state.number(2))
        let value=try sub(row(state,4,toggle),3)
        if let flag=try value.number(1),flag<2 {flags.insert(flag==1 ? "holdOn":"holdOff")}
      }
    }
    return flags.sorted()
  }
  private static func change(_ id: UInt32, _ row: UInt32, _ value: Data, _ send: Send) async throws
  {
    _ = try await call(5, id, n(2, UInt64(row)) + value, send)
  }
  // On this model an intelligent alarm is labelled "2:07-2:37 pm".
  // Use the deadline only. Reject ambiguous forms instead of guessing.
  private static func minutes(_ caption: String) throws -> Int {
    let parts = caption.lowercased().split(separator: "-")
    guard let last = parts.last, parts.count <= 2 else { throw Failure.changed }
    let time = last.split(separator: " ")
    guard let text = time.first else { throw Failure.changed }
    let hm = text.split(separator: ":")
    guard hm.count == 2, var h = Int(hm[0]), let m = Int(hm[1]), (0...59).contains(m) else {
      throw Failure.changed
    }
    if time.count == 2, ["am", "pm"].contains(time[1]), (1...12).contains(h) {
      h = h % 12 + (time[1] == "pm" ? 12 : 0)
    } else {
      try check(time.count == 1 && (0...23).contains(h))
    }
    return h * 60 + m
  }

  private struct Snapshot {
    var alarms = [BandAlarm]()
    var add: UInt32?
    var edit: UInt32?
  }
  private static func snapshot(_ send: Send) async throws -> Snapshot {
    let root = try await page(36352, send)
    let link = try only(root.blobs(5).map { try P($0) }.filter { try label($0) == "Alarms" })
    try check(try sub(link, 9).requiredUInt32(2) == list)
    let def = try await page(list, send)
    let values = try await page(list, send, state: true)
    try check(try label(def, 4) == "Alarms" && def.number(2) == values.number(2))
    var answer = Snapshot()
    var empty = false
    var smart: Bool?
    for data in def.blobs(6) {
      let menu = try P(data)
      if try label(menu) == "Edit", try sub(menu, 5).number(1) == 9 {
        answer.edit = try sub(menu, 5).requiredUInt32(2)
      }
    }
    var ids = Set<UInt32>()
    for data in def.blobs(5) {
      let r = try P(data)
      let id = try r.requiredUInt32(1)
      try check(ids.insert(id).inserted)
      let text = try label(r)
      let type = try r.number(2)
      if type == 19 && text == "No Alarms" {
        empty = true
        try check(def.blobs(5).count == 1 && values.blobs(4).count == 1)
      }
      if type == 0 {
        if text == "GENERAL ALARM" { smart = false }
        if text == "SMART WAKE ALARM" { smart = true }
      }
      if type == 3 {
        guard let smart else { throw Failure.changed }
        let toggle = try sub(row(values, 4, id), 3)
        guard let flag = try toggle.number(1), flag < 2 else { throw Failure.changed }
        let frequency = try label(toggle, 2)
        let schedule = BandAlarmRepeat(rawValue: frequency)
        let item = BandAlarm(
          id: id, minutes: try minutes(text), smart: smart, enabled: flag == 1,
          schedule: schedule, repeatLabel: schedule?.label ?? frequency,
          editable: answer.edit == 203 && schedule != nil, caption: text)
        answer.alarms.append(item)
      }
      if (type == 4 && text == "Add Alarm") || (empty && (try? label(sub(r, 15), 2)) == "Add Alarm")
      {
        let dest = try sub(r, 9)
        if try dest.number(1) == 9, try dest.number(2) == 655365 { answer.add = 655365 }
      }
    }
    try check(empty || !answer.alarms.isEmpty)
    return answer
  }
  static func read(send: Send) async throws -> [BandAlarm] { try await snapshot(send).alarms }

  private static func editLink(_ original: BandAlarm, _ snapshot: Snapshot, _ send: Send)
    async throws -> (page: UInt32, row: UInt32, detail: UInt32)
  {
    guard original.editable, snapshot.alarms.contains(original), let id = snapshot.edit,
      snapshot.alarms.filter({ $0.caption == original.caption }).count == 1
    else { throw Failure.changed }
    let menu = try await page(id, send)
    try check(try label(menu, 4) == "Edit Alarm")
    let selected = try only(
      menu.blobs(5).map { try P($0) }.filter {
        try $0.number(2) == 20 && label($0) == original.caption
      })
    let nav = try sub(selected, 9)
    try check(try selected.number(5) == 34 && nav.number(1) == 0)
    let detail = try nav.requiredUInt32(2)
    // RTS packs the selected slot in the upper word. Slot 10 opens
    // Add Alarm. Never visit it while changing an existing alarm.
    try check(detail & 0xffff == 5 && detail >> 16 < 10)
    try check(try menu.blobs(5).map { try P($0) }.filter {
      try $0.number(2) == 20 && sub($0, 9).number(2) == UInt64(detail)
    }.count == 1)
    return (id, try selected.requiredUInt32(1), detail)
  }
  private static func schedule(_ state: P) throws -> BandAlarmRepeat {
    let value = try label(sub(row(state, 4, 3), 4), 1)
    guard let result = BandAlarmRepeat(rawValue: value) else { throw Failure.changed }
    return result
  }

  private static func occupiedSlots(_ snapshot: Snapshot, _ send: Send) async throws -> Set<UInt32> {
    if snapshot.alarms.isEmpty { return [] }
    guard snapshot.edit == 203 else { throw Failure.changed }
    let menu = try await page(203, send)
    try check(try label(menu, 4) == "Edit Alarm")
    let targets = try menu.blobs(5).map { try P($0) }.filter { try $0.number(2) == 20 }
    try check(targets.count == snapshot.alarms.count)
    var occupied = Set<UInt32>()
    for item in targets {
      let link = try sub(item, 9)
      let detail = try link.requiredUInt32(2)
      try check(try link.number(1) == 0 && detail & 0xffff == 5 && detail >> 16 < 10)
      try check(occupied.insert(detail >> 16).inserted)
    }
    return occupied
  }

  private static func select(_ frequency: BandAlarmRepeat, editor: P, id: UInt32,
                             occupied: Set<UInt32>, _ send: Send)
    async throws
  {
    let control = try row(editor, 5, 3)
    let nav = try sub(control, 9)
    try check(try control.number(2) == 5 && label(control) == "Repeat" && nav.number(1) == 9)
    let dest = try nav.requiredUInt32(2)
    // Add uses a sentinel editor, but its Repeat link points to the
    // newly allocated slot. Validate it against the pre-add edit list.
    try check(dest & 0xffff == 7 && dest >> 16 < 10)
    if id == 655365 { try check(!occupied.contains(dest >> 16)) }
    else { try check(dest == id + 2) }
    let options = try await page(dest, send)
    let values = try await page(dest, send, state: true)
    try check(try label(options, 4) == "Repeat" && options.requiredUInt32(2) == values.requiredUInt32(2))
    let choice = try row(options, 5, frequency.rowID)
    let value = try row(values, 4, frequency.rowID)
    try check(try choice.number(2) == 7 && label(choice) == frequency.rawValue
      && choice.blob(10) == Data() && choice.blob(9) == nil && value.blob(9) == Data())
    // This row is a momentary action. The empty field in its *state* is
    // not a writable value. Confirm with the enclosing editor before Save.
    try await change(dest, frequency.rowID, Data(), send)
  }

  private static func verify(_ page: P, minutes: Int, smart: Bool, frequency: BandAlarmRepeat) throws {
    let clock = try sub(sub(row(page, 4, 2), 4), 4)
    try check(try clock.number(1) == UInt64(minutes * 60))
    try check(try sub(row(page, 4, 0), 3).number(1) == (smart ? 1 : 0))
    try check(try schedule(page) == frequency)
  }
  private static func checkOthers(
    _ before: [BandAlarm], _ original: BandAlarm?, _ after: [BandAlarm]
  ) throws -> [BandAlarm] {
    var rest = after
    for old in before where old != original {
      guard let i = rest.firstIndex(where: { $0.matches(old) }) else { throw Failure.changed }
      rest.remove(at: i)
    }
    return rest
  }
  static func save(_ original: BandAlarm?, minutes: Int, smart: Bool,
                   schedule requested: BandAlarmRepeat? = nil, send: Send) async throws
    -> [BandAlarm]
  {
    try check((0..<1440).contains(minutes))
    let before = try await snapshot(send)
    try check(!before.alarms.contains { $0 != original && $0.minutes == minutes })
    let id: UInt32
    var occupied = Set<UInt32>()
    if let original {
      id = try await editLink(original, before, send).detail
    } else {
      guard let dest = before.add else { throw Failure.changed }
      occupied = try await occupiedSlots(before, send)
      id = dest
    }
    let editor = try await page(id, send)
    try check(try label(editor, 4) == (original == nil ? "Add Alarm" : "Edit Alarm"))
    let time = try row(editor, 5, 2)
    let wake = try row(editor, 5, 0)
    try check(
      try label(time) == "Time" && sub(time, 9).number(1) == 3 && label(wake) == "Smart Wake Alarm"
        && wake.number(2) == 3)
    try check(try label(row(editor, 5, 3)) == "Repeat")
    let saveMenu = try only(
      editor.blobs(6).map { try P($0) }.filter { try $0.number(1) == 5 && label($0) == "Save" })
    try check(try saveMenu.blob(5) == nil && saveMenu.number(6) != 1 && saveMenu.blob(9) == nil)
    let saveID = try saveMenu.requiredUInt32(4)
    var state = try await page(id, send, state: true)
    let oldFrequency = try schedule(state)
    let target = requested ?? original?.schedule ?? .once
    if let original {
      try check(original.schedule == oldFrequency)
      try verify(state, minutes: original.minutes, smart: original.smart, frequency: oldFrequency)
    }
    let oldSmart = try sub(row(state, 4, 0), 3).requiredUInt32(1)
    try check(oldSmart <= 1)
    if original?.minutes != minutes {
      try await change(id, 2, b(6, n(1, UInt64(minutes * 60))), send)
      state = try await page(id, send, state: true)
      try verify(state, minutes: minutes, smart: oldSmart == 1, frequency: oldFrequency)
    }
    if smart != (oldSmart == 1) {
      try await change(id, 0, b(3, n(1, smart ? 1 : 0)), send)
      state = try await page(id, send, state: true)
      try verify(state, minutes: minutes, smart: smart, frequency: oldFrequency)
    }
    if oldFrequency != target {
      try await select(target, editor: editor, id: id, occupied: occupied, send)
      state = try await page(id, send, state: true)
    }
    try verify(state, minutes: minutes, smart: smart, frequency: target)
    _ = try await call(10, id, n(2, UInt64(saveID)), send)
    let after = try await read(send: send)
    let rest = try checkOthers(before.alarms, original, after)
    try check(
      rest.count == 1 && rest[0].minutes == minutes && rest[0].smart == smart
        && rest[0].enabled == (original?.enabled ?? true) && rest[0].schedule == target)
    return after
  }
  static func setEnabled(_ original: BandAlarm, enabled: Bool, send: Send) async throws
    -> [BandAlarm]
  {
    let before = try await read(send: send)
    try check(original.editable && before.contains(original))
    if original.enabled == enabled { return before }
    try await change(list, original.id, b(3, n(1, enabled ? 1 : 0)), send)
    let after = try await read(send: send)
    let rest = try checkOthers(before, original, after)
    try check(
      rest.count == 1 && rest[0].minutes == original.minutes && rest[0].smart == original.smart
        && rest[0].enabled == enabled && rest[0].repeatLabel == original.repeatLabel)
    return after
  }
  static func delete(_ original: BandAlarm, send: Send) async throws -> [BandAlarm] {
    let before = try await snapshot(send)
    let link = try await editLink(original, before, send)
    // Only the delete icon row in the edit list is an action. Never issue
    // an empty change against the main list or a guessed composition.
    try await change(link.page, link.row, Data(), send)
    let after = try await read(send: send)
    try check(try checkOthers(before.alarms, original, after).isEmpty)
    return after
  }
}
