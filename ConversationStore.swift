import Foundation
import SQLite3

/// A user turn is committed before invoking the CLI. An interrupted turn stays
/// visible but is never mistaken for an answer or resubmitted automatically.
struct ConversationTurn: Identifiable, Equatable, Sendable {
  enum Kind: Int, Sendable { case message, report, note, observation }
  let id: Int64
  var created: Date
  var occurred: Date
  var kind: Kind
  var user: String
  var reply: String?
  var pinned: Bool
  var feedback: Int
  var excluded: Bool
  var revised: Bool
  var isQuestion: Bool { kind == .message || kind == .report }
  var isInquiry: Bool { kind == .observation && reply == nil }
  var canRecall: Bool { !isInquiry && !excluded && (kind == .note || reply != nil || revised || pinned) }
}

/// SQLite is part of macOS. File names are derived solely from the confirmed
/// band identifier. All user text is a bound parameter, never SQL or a path.
final class ConversationStore {
  enum Failure: Error { case invalidDevice, invalidText, unsafeLocation, storage, outdated }
  static let limit = 1200
  private var db: OpaquePointer?
  private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
  private enum Value { case number(Int64), instant(Date), text(String) }
  private let fields = "id,created,occurred,kind,user,reply,pinned,feedback,excluded,revised"

  /// Passing no root is reserved for an isolated in-memory demo.
  init(root: URL?, device: String) throws {
    var path = ":memory:"
    if let root {
      guard let id = UInt32(device), id > 0, String(id) == device else { throw Failure.invalidDevice }
      let fm = FileManager.default
      let base = root.resolvingSymlinksInPath()
      let dir = base.appendingPathComponent("Conversations", isDirectory: true)
      guard dir.standardizedFileURL == dir.resolvingSymlinksInPath().standardizedFileURL else {
        throw Failure.unsafeLocation
      }
      try fm.createDirectory(at: dir, withIntermediateDirectories: true,
                             attributes: [.posixPermissions: 0o700])
      guard try dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
        throw Failure.unsafeLocation
      }
      try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
      let file = dir.appendingPathComponent(device + ".sqlite")
      path = file.path
      for suffix in ["","-journal","-wal","-shm"] {
        let p = path + suffix
        if let attrs = try? fm.attributesOfItem(atPath:p) {
          guard attrs[.type] as? FileAttributeType == .typeRegular,
                (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else {
            throw Failure.unsafeLocation
          }
        }
      }
    }
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX | SQLITE_OPEN_NOFOLLOW
    guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
      sqlite3_close(db); db = nil; throw Failure.storage
    }
    do {
      if root != nil {
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
      }
      sqlite3_busy_timeout(db, 750)
      try execute("PRAGMA trusted_schema = OFF")
      try execute("PRAGMA foreign_keys = ON")
      try execute("PRAGMA journal_mode = DELETE")
      try execute("PRAGMA secure_delete = ON")
      try execute("PRAGMA synchronous = FULL")
      let version = try integer("PRAGMA user_version")
      guard version <= 1 else { throw Failure.outdated }
      try execute("""
        CREATE TABLE IF NOT EXISTS turns(
          id INTEGER PRIMARY KEY AUTOINCREMENT, created REAL NOT NULL, occurred REAL NOT NULL,
          kind INTEGER NOT NULL, user TEXT NOT NULL, reply TEXT, pinned INTEGER NOT NULL DEFAULT 0,
          feedback INTEGER NOT NULL DEFAULT 0, excluded INTEGER NOT NULL DEFAULT 0,
          revised INTEGER NOT NULL DEFAULT 0)
        """)
      try execute("CREATE INDEX IF NOT EXISTS eventTime ON turns(occurred)")
      try execute("CREATE TABLE IF NOT EXISTS options(name TEXT PRIMARY KEY,value INTEGER NOT NULL)")
      try execute("CREATE TABLE IF NOT EXISTS local_profile(id INTEGER PRIMARY KEY CHECK(id=1),json TEXT NOT NULL)")
      // Only the last visible question can interpret a short reply. Older
      // prompts remain ordinary, scrollable messages, never user evidence.
      try execute("CREATE TABLE IF NOT EXISTS pending_inquiry(id INTEGER PRIMARY KEY CHECK(id=1),turn_id INTEGER NOT NULL REFERENCES turns(id) ON DELETE CASCADE,json TEXT NOT NULL)")
      try execute("CREATE TRIGGER IF NOT EXISTS interruptInquiry AFTER INSERT ON turns BEGIN DELETE FROM pending_inquiry; END")
      // A token represents a window or episode already submitted, even
      // when the model elects to stay silent. It never holds measurements.
      try execute("CREATE TABLE IF NOT EXISTS auto_checks(token TEXT PRIMARY KEY,stamp REAL NOT NULL,done INTEGER NOT NULL DEFAULT 0)")
      // Only manual overrides are durable. Automatic topics are a view
      // over eligible user turns, so deleting the source erases its effect.
      try execute("CREATE TABLE IF NOT EXISTS local_topics(name TEXT PRIMARY KEY,active INTEGER NOT NULL CHECK(active IN (0,1)))")
      // Quoted answers can contain old notes. After deletion, exclusion
      // or correction never quote earlier replies, even in another turn.
      let watermark="""
          INSERT OR REPLACE INTO options(name,value)
          VALUES('ignoreRepliesThrough',max(
            coalesce((SELECT value FROM options WHERE name='ignoreRepliesThrough'),0),
            coalesce((SELECT max(id) FROM turns),0),old.id));
        """
      try execute("CREATE TRIGGER IF NOT EXISTS forgetDeleted AFTER DELETE ON turns WHEN old.reply IS NOT NULL OR old.kind=2 OR old.pinned=1 OR old.revised=1 BEGIN "+watermark+" END")
      try execute("CREATE TRIGGER IF NOT EXISTS forgetChanged AFTER UPDATE OF user,excluded ON turns WHEN new.excluded=1 OR new.user IS NOT old.user BEGIN "+watermark+" END")
      // Time-only corrections also change the meaning of relative dates.
      try execute("CREATE TRIGGER IF NOT EXISTS forgetRescheduled AFTER UPDATE OF occurred,kind ON turns WHEN new.occurred IS NOT old.occurred OR new.kind IS NOT old.kind BEGIN "+watermark+" END")
      try createActivityTables()
      if version == 0 { try execute("PRAGMA user_version = 1") }
    } catch {
      sqlite3_close(db); db = nil; throw error
    }
  }
  deinit { sqlite3_close(db) }

  private func execute(_ sql: String, _ arguments: [Value] = [], row: ((OpaquePointer) throws -> Void)? = nil) throws {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let q = stmt else {
      throw Failure.storage
    }
    defer { sqlite3_finalize(q) }
    for (offset, argument) in arguments.enumerated() {
      let i = Int32(offset + 1)
      let status: Int32
      switch argument {
      case .number(let v): status = sqlite3_bind_int64(q, i, v)
      case .instant(let v): status = sqlite3_bind_double(q, i, v.timeIntervalSince1970)
      case .text(let v): status = sqlite3_bind_text(q, i, v, -1, transient)
      }
      guard status == SQLITE_OK else { throw Failure.storage }
    }
    while true {
      switch sqlite3_step(q) {
      case SQLITE_ROW: try row?(q)
      case SQLITE_DONE: return
      default: throw Failure.storage
      }
    }
  }
  private func integer(_ sql: String) throws -> Int {
    var result = 0
    try execute(sql) { result = Int(sqlite3_column_int64($0, 0)) }
    return result
  }
  private func list(_ clause: String, _ args: [Value]) throws -> [ConversationTurn] {
    var rows: [ConversationTurn] = []
    try execute("SELECT \(fields) FROM turns " + clause, args) { q in
      func number(_ i:Int32)->Int { Int(sqlite3_column_int64(q,i)) }
      func date(_ i:Int32)->Date { Date(timeIntervalSince1970:sqlite3_column_double(q,i)) }
      guard let kind = ConversationTurn.Kind(rawValue: number(3)), let text = sqlite3_column_text(q,4) else {
        throw Failure.storage
      }
      let reply = sqlite3_column_text(q,5).map { String(cString:$0) }
      rows.append(.init(id:sqlite3_column_int64(q,0),created:date(1),occurred:date(2),kind:kind,
                        user:String(cString:text),reply:reply,pinned:number(6) != 0,
                        feedback:number(7),excluded:number(8) != 0,revised:number(9) != 0))
    }
    return rows
  }
  func facts() throws ->ProfileFacts {
    var answer=ProfileFacts()
    try execute("SELECT json FROM local_profile WHERE id=1") {q in
      guard let ptr=sqlite3_column_text(q,0),sqlite3_column_bytes(q,0)<=8*1024*1024 else{throw Failure.storage}
      answer=try JSONDecoder().decode(ProfileFacts.self,from:Data(String(cString:ptr).utf8))
    }
    return answer
  }
  // Update the latest revision, including changes from a second connection.
  @discardableResult func updateFacts(resetTopics:Bool=false,_ transform:(inout ProfileFacts)throws->Void)throws->ProfileFacts {
    try execute("BEGIN IMMEDIATE")
    do {
      let prior=try facts()
      var value=prior
      try transform(&value)
      try purgeActivitySources(previous:prior,current:value,reset:resetTopics)
      if !value.prompts || resetTopics {try dismissInquiry()}
      if resetTopics {try execute("DELETE FROM local_topics")}
      let data=try JSONEncoder().encode(value)
      guard data.count<=8*1024*1024,let text=String(data:data,encoding:.utf8) else{throw Failure.storage}
      try execute("INSERT INTO local_profile(id,json) VALUES(1,?) ON CONFLICT(id) DO UPDATE SET json=excluded.json",[.text(text)])
      try execute("COMMIT")
      return value
    } catch {
      try? execute("ROLLBACK");throw error
    }
  }
  func isRecallEnabled() throws -> Bool {
    try integer("SELECT COUNT(*) FROM options WHERE name='recall' AND value=0") == 0
  }
  func setRecall(_ value:Bool) throws {
    if !value {try dismissInquiry();try execute("DELETE FROM activity_questions");try execute("UPDATE auto_checks SET done=1 WHERE done=0")}
    try execute("INSERT OR REPLACE INTO options(name,value) VALUES('recall',?)",[.number(value ? 1:0)])
  }
  func dismissInquiry() throws {try execute("DELETE FROM pending_inquiry")}
  func pendingInquiry(at now:Date,zone:TimeZone)throws->DailyInquiry? {
    guard try isRecallEnabled(),try facts().prompts else{return nil}
    var result:DailyInquiry?
    try execute("""
      SELECT p.json FROM pending_inquiry p JOIN turns t ON p.turn_id=t.id
      WHERE t.excluded=0 AND t.kind=3 AND t.reply IS NULL AND t.created<=?
      AND t.id=(SELECT max(id) FROM turns)
      """,[.instant(now)]) {row in
      guard let ptr=sqlite3_column_text(row,0) else{return}
      let question=try JSONDecoder().decode(DailyInquiry.self,from:Data(String(cString:ptr).utf8))
      if question.id.hasPrefix(ProfileFacts.key(now,zone:zone)+"/") {result=question}
    }
    return result
  }
  @discardableResult func presentInquiry(_ question:DailyInquiry,at stamp:Date,after last:Int64?)throws->Bool {
    var shown=false
    try updateFacts {facts in
      guard facts.prompts,!facts.surveys.contains(question.id),try isRecallEnabled(),try pendingActivity(at:stamp)==nil,
        try page(limit:1).last?.id==last else{return}
      let id=try append(question.text,kind:.observation,created:stamp)
      let json=String(decoding:try JSONEncoder().encode(question),as:UTF8.self)
      try execute("INSERT INTO pending_inquiry(id,turn_id,json) VALUES(1,?,?)",[.number(id),.text(json)])
      facts.surveys.insert(question.id)
      shown=true
    }
    return shown
  }
  func lastFollowUp(at now:Date,zone:TimeZone)throws->String? {
    guard try isRecallEnabled(),let turn=try page(limit:1).last,turn.canRecall,
          turn.feedback>=0,!turn.revised,let reply=turn.reply,
          (0...900).contains(now.timeIntervalSince(turn.created)),
          ProfileFacts.key(now,zone:zone)==ProfileFacts.key(turn.created,zone:zone),
          turn.id>Int64(try integer("SELECT value FROM options WHERE name='ignoreRepliesThrough'"))
    else{return nil}
    return reply
  }
  func count() throws -> Int { try integer("SELECT COUNT(*) FROM turns") }
  func page(limit:Int=40, before:Int64 = .max, search:String="", memories:Bool=false,notesOnly:Bool?=nil) throws -> [ConversationTurn] {
    var clause = "WHERE id < ?"
    var args:[Value] = [.number(before)]
    if memories {
      clause += " AND excluded=0"
      if let notesOnly {clause += notesOnly ? " AND kind=2":" AND pinned=1"}
      else {clause += " AND (pinned=1 OR kind=2 OR revised=1)"}
    }
    let term = search.trimmingCharacters(in:.whitespacesAndNewlines)
    if !term.isEmpty {
      clause += " AND (instr(lower(user),lower(?))>0 OR instr(lower(reply),lower(?))>0)"
      args += [.text(term),.text(term)]
    }
    clause += " ORDER BY id DESC LIMIT ?"
    args.append(.number(Int64(max(1,limit))))
    return try list(clause,args).reversed()
  }

  @discardableResult func append(_ text:String,kind:ConversationTurn.Kind,created:Date=Date(),
                                 occurred:Date?=nil,pinned:Bool=false) throws -> Int64 {
    let value = try checked(text)
    try execute("INSERT INTO turns(created,occurred,kind,user,pinned) VALUES(?,?,?,?,?)",
                [.instant(created),.instant(occurred ?? created),.number(Int64(kind.rawValue)),.text(value),.number(pinned ? 1:0)])
    return sqlite3_last_insert_rowid(db)
  }
  /// Re-ask a failed question against today's records. Move it to the end
  /// atomically so an old search result can neither hide nor backdate a reply.
  func retry(_ turn:ConversationTurn,at now:Date=Date()) throws -> Int64 {
    guard turn.reply == nil, turn.isQuestion, !turn.excluded else {throw Failure.outdated}
    try execute("BEGIN IMMEDIATE")
    do {
      try execute("""
        INSERT INTO turns(created,occurred,kind,user,pinned)
        SELECT ?,?,kind,user,pinned FROM turns
        WHERE id=? AND user=? AND kind=? AND reply IS NULL AND excluded=0 AND revised=0
        """,[.instant(now),.instant(now),.number(turn.id),.text(turn.user),.number(Int64(turn.kind.rawValue))])
      guard sqlite3_changes(db)==1 else {throw Failure.outdated}
      let fresh=sqlite3_last_insert_rowid(db)
      try remove(turn.id)
      try execute("COMMIT")
      return fresh
    } catch {
      try? execute("ROLLBACK")
      throw error
    }
  }
  private func checked(_ text:String) throws -> String {
    let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
    guard !value.isEmpty, value.count <= Self.limit, value.utf8.count <= 8192, !value.utf8.contains(0) else {
      throw Failure.invalidText
    }
    return value
  }
  func finish(_ id:Int64,reply:String) throws {
    guard !reply.isEmpty,!reply.utf8.contains(0),reply.utf8.count<=65536 else {throw Failure.invalidText}
    try execute("UPDATE turns SET reply=? WHERE id=? AND kind IN (0,1) AND reply IS NULL AND revised=0",
                [.text(reply),.number(id)])
    guard sqlite3_changes(db)==1 else {throw Failure.outdated}
  }
  func revise(_ id:Int64,text:String,at:Date) throws {
    // Prior answers may describe a mistaken premise. Keep them out of future recall.
    let value = try checked(text)
    try execute("UPDATE turns SET user=?,occurred=?,revised=1,reply=NULL,feedback=0,kind=2 WHERE id=?",
                [.text(value),.instant(at),.number(id)])
    guard sqlite3_changes(db)==1 else {throw Failure.outdated}
  }
  func pin(_ id:Int64,_ enabled:Bool) throws {
    try execute("UPDATE turns SET pinned=?,excluded=CASE WHEN ?=1 THEN 0 ELSE excluded END WHERE id=?",
                [.number(enabled ? 1:0),.number(enabled ? 1:0),.number(id)])
  }
  func exclude(_ id:Int64,_ enabled:Bool) throws {
    try execute("UPDATE turns SET excluded=?,pinned=CASE WHEN ?=1 THEN 0 ELSE pinned END WHERE id=?",
                [.number(enabled ? 1:0),.number(enabled ? 1:0),.number(id)])
  }
  func feedback(_ id:Int64,_ mark:Int) throws {
    guard (-1...1).contains(mark) else {throw Failure.invalidText}
    try execute("UPDATE turns SET feedback=? WHERE id=? AND reply IS NOT NULL",[.number(Int64(mark)),.number(id)])
  }
  func remove(_ id:Int64) throws { try execute("DELETE FROM turns WHERE id=?",[.number(id)]) }
  func clear() throws {
    try execute("UPDATE auto_checks SET done=1 WHERE done=0")
    try execute("DELETE FROM turns")
  }
  // Bind clear confirmation to the exact conversation. New turns, including
  // background observations, must never be swept up by an older request.
  func clear(through last:Int64,count expected:Int)throws {
    try execute("BEGIN IMMEDIATE")
    do {
      guard try page(limit:1).last?.id==last,try count()==expected else {throw Failure.outdated}
      try clear()
      try execute("COMMIT")
    } catch {try? execute("ROLLBACK");throw error}
  }
  func correct(_ prior:ConversationTurn,to replacement:String,at now:Date)throws {
    try execute("BEGIN IMMEDIATE")
    do {
      guard try page(limit:1).last==prior else {throw Failure.outdated}
      try exclude(prior.id,true)
      try append(replacement,kind:.note,created:now,pinned:prior.pinned)
      try execute("COMMIT")
    } catch {try? execute("ROLLBACK");throw error}
  }
  func checkedReview(_ token:String)throws->Bool {
    var found=false
    try execute("SELECT 1 FROM auto_checks WHERE token=?",[.text(token)]){_ in found=true}
    return found
  }
  func reserveReview(_ tokens:[String],at now:Date)throws->Bool {
    guard !tokens.isEmpty,Set(tokens).count==tokens.count else{return false}
    try execute("BEGIN IMMEDIATE")
    do {
      try execute("DELETE FROM auto_checks WHERE stamp<?",[.instant(now.addingTimeInterval(-10*86400))])
      for token in tokens {
        try execute("INSERT OR IGNORE INTO auto_checks(token,stamp) VALUES(?,?)",[.text(token),.instant(now)])
        if sqlite3_changes(db) != 1 {try execute("ROLLBACK");return false}
      }
      try execute("COMMIT");return true
    } catch {try? execute("ROLLBACK");throw error}
  }
  // A single atomic commit. Never leave a half-written unsolicited question.
  @discardableResult func concludeReview(_ tokens:[String],at stamp:Date,title:String,answer:String?,
                                       activity:ActivityTrace?=nil, posted:Date?=nil)throws->Bool {
    guard !tokens.isEmpty else{return false}
    try execute("BEGIN IMMEDIATE")
    do {
      for token in tokens {
        try execute("UPDATE auto_checks SET done=1 WHERE token=? AND stamp=? AND done=0",[.text(token),.instant(stamp)])
        if sqlite3_changes(db) != 1 {try execute("ROLLBACK");return false}
      }
      let now=posted ?? stamp
      let settings=try facts()
      let latest=try page(limit:1).last
      let waitingForReply=latest.map { $0.isQuestion && $0.reply==nil && (0...300).contains(now.timeIntervalSince($0.created)) } ?? false
      if try pendingActivity(at:now) != nil || waitingForReply {
        try execute("COMMIT");return false
      }
      if let activity, settings.prompts, settings.autoResponses==true,try isRecallEnabled(),
          tokens.contains("change/"+String(SignalReview.minute(activity.at))),
          (0...245).contains(now.timeIntervalSince(activity.at)),
          (latest?.created ?? .distantPast)<=stamp,
          (activity.screen==nil || settings.mac), (activity.travelling==nil || settings.usesPlaces==true) {
        let examples=try activities(at:now,limit:1000)
        let question=activity.question(from:examples)
        let line=answer.flatMap { text -> String? in
          guard text.count<=100,!text.contains("?"),!text.contains("？"),
            !text.contains("你在"),!text.contains("你正在"),!text.contains("你刚"),
            !activity.detail.isEmpty || !text.contains("走动"),
            !(activity.motion == .wrist || activity.counterDuringMacUse) || !["走","跑","步","运动"].contains(where:text.contains)
          else{return nil}
          return text
        }
        try attachQuestion(question,at:now,insight:line)
        try execute("COMMIT");return true
      }
      if let answer {
        let value=try checked(title),result=try checked(answer)
        try execute("INSERT INTO turns(created,occurred,kind,user,reply) VALUES(?,?,?,?,?)",
          [.instant(stamp),.instant(stamp),.number(Int64(ConversationTurn.Kind.observation.rawValue)),.text(value),.text(result)])
      }
      try execute("COMMIT");return answer != nil
    } catch {try? execute("ROLLBACK");throw error}
  }
}

extension ConversationStore {
  func following(now:Date=Date(),zone:TimeZone = .current)throws->[String] {
    guard try isRecallEnabled() else{return []}
    var included=Set<String>(),stopped=Set<String>()
    try execute("SELECT name,active FROM local_topics"){q in
      guard let n=sqlite3_column_text(q,0) else{return}
      let name=String(cString:n)
      if sqlite3_column_int(q,1)==1 {included.insert(name)} else {stopped.insert(name)}
    }
    let rows=try list("""
      WHERE occurred<=? AND occurred>=? AND kind IN (0,2) AND excluded=0
      AND (kind=2 OR reply IS NOT NULL OR pinned=1 OR revised=1)
      ORDER BY occurred DESC,id DESC LIMIT 1800
      """,[.instant(now),.instant(now.addingTimeInterval(-57*86400))])
    for t in rows {
      let reports=PersonalEvent.mentions(t.user,at:t.occurred,entered:t.created,explicit:t.kind == .note,zone:zone)
      for r in reports where r.yes && !ProfileFacts.topics.contains(r.key) &&
          PersonalEvent.validTopic(r.key) && !stopped.contains(r.key) {included.insert(r.key)}
    }
    return included.sorted()
  }
  func follow(_ name:String)throws {
    guard try isRecallEnabled(),PersonalEvent.validTopic(name),!ProfileFacts.topics.contains(name) else{throw Failure.invalidText}
    try execute("INSERT OR REPLACE INTO local_topics(name,active) VALUES(?,1)",[.text(name)])
  }
  func stopFollowing(_ name:String)throws {
    try execute("INSERT OR REPLACE INTO local_topics(name,active) VALUES(?,0)",[.text(name)])
  }

  // Recall is rebuilt for each explicit request. No hidden transcript, embedding
  // or model-generated user profile can outlive an edit or deletion.
  // Local profile only. No prompts, model replies or feedback are facts.
  // Keep every source editable through the ordinary conversation actions.
  func personalRecords(now: Date,zone:TimeZone) throws -> (observations:[PersonalEvent],notes:[ConversationTurn]) {
    guard try isRecallEnabled() else {return ([],[])}
    var calendar=Calendar(identifier:.gregorian);calendar.timeZone=zone
    let lower=calendar.date(byAdding:.day,value:-56,to:calendar.startOfDay(for:now))!
    let rows = try list("WHERE occurred<=? AND occurred>=? AND excluded=0 AND kind IN (0,2) AND (kind=2 OR reply IS NOT NULL OR pinned=1 OR revised=1) ORDER BY occurred DESC,id DESC LIMIT 1800",
                        [.instant(now),.instant(lower)])
    let custom=Set(try following(now:now,zone:zone))
    let diary=rows.flatMap { t in
      PersonalEvent.observations(t.user,at:t.occurred,entered:t.created,explicit:t.kind == .note,zone:zone,following:custom)
    }
    let kept=try list("WHERE occurred<=? AND excluded=0 AND kind IN (0,2) AND (kind=2 OR pinned=1 OR revised=1) ORDER BY occurred DESC,id DESC LIMIT 4",[.instant(now)])
    return (diary,kept)
  }
  func recall(question: String?, excluding: Int64, at now: Date, zone: TimeZone = .current) throws -> ConversationRecall {
    guard try isRecallEnabled() else {return .init()}
    let watermark=try integer("SELECT value FROM options WHERE name='ignoreRepliesThrough'")
    let args:[Value] = [.number(excluding),.instant(now)]
    let visible = "WHERE id<>? AND occurred<=? AND excluded=0 AND NOT (kind=3 AND reply IS NULL) AND (kind=2 OR reply IS NOT NULL OR pinned=1 OR revised=1)"
    let recent = try list(visible + " ORDER BY id DESC LIMIT 6", args)
    let favorites = try list(visible + " AND (pinned=1 OR revised=1) ORDER BY id DESC LIMIT 12", args)
    let notes = try list(visible + " AND kind=2 ORDER BY occurred DESC LIMIT 6",args)
    var matches = [ConversationTurn]()
    let terms = ConversationRecall.terms(question ?? "")
    if !terms.isEmpty {
      let search = terms.map { _ in "instr(lower(user),lower(?))>0" }.joined(separator:" OR ")
      matches = try list(visible + " AND kind IN (0,2) AND (" + search + ") ORDER BY id DESC LIMIT 12",
                         args + terms.map{.text($0)})
    }
    let votes=try list(visible + " AND feedback<>0 AND kind=? AND reply IS NOT NULL AND id>? ORDER BY id DESC LIMIT 40",
                       args+[.number(question == nil ? 1:0),.number(Int64(watermark))])
    let preference=ConversationRecall.preferredStyle(votes.compactMap{ t in
      t.reply.map{(t.feedback,$0)}
    })
    let events = try list(visible + " AND kind IN (0,2) AND occurred>=? ORDER BY id DESC LIMIT 1800",
                          args + [.instant(now.addingTimeInterval(-57*86400))])
    // Never feed the assistant's past claims into the diary. Only verbatim
    // user disclosures are eligible to enter matched-day comparisons.
    let context=try facts()
    let custom=context.share ? Set(try following(now:now,zone:zone)):Set<String>()
    let diary=events.flatMap{t in
      PersonalEvent.observations(t.user,at:t.occurred,entered:t.created,explicit:t.kind == .note,zone:zone,following:custom)
    }
    let candidates = Array(recent.prefix(2)) + Array(favorites.prefix(4)) + Array(matches.prefix(5))
      + Array(notes.prefix(4)) + recent + favorites
    let day=DateFormatter()
    day.calendar=Calendar(identifier:.gregorian);day.locale=Locale(identifier:"en_US_POSIX")
    day.timeZone=zone;day.dateFormat="yyyy-MM-dd HH:mm"
    var seen = Set<Int64>(), budget = 7800-preference.utf8.count
    var saved = [(Int64,String)]()
    var allowPrevious = question != nil
    let lastID = recent.first?.id
    for t in candidates where seen.insert(t.id).inserted {
      guard t.canRecall, saved.count < 14 else {continue}
      var data = ["时间":day.string(from:t.occurred)]
      if t.kind == .report || t.kind == .observation { data["类型"]=t.kind == .report ? "曾请求分析":"主动分析" }
      else {
        data[t.revised ? "用户更正" : t.pinned ? "用户标记" : t.kind == .note ? "用户记录" : "用户发言"] =
          t.user.count<=420 ? t.user : String(t.user.prefix(200))+"〔中间省略〕"+String(t.user.suffix(200))
      }
      // A short quotation can resolve a pronoun, never substantiate a new claim.
      if let answer=t.reply, t.id>Int64(watermark),t.feedback >= 0, !t.revised, allowPrevious,
         t.id==lastID || (recent.prefix(3).contains(where:{$0.id==t.id}) && t.kind == .report) {
        data["曾经的回复，仅供追问指代"]=String(answer.prefix(430))
        allowPrevious=false
      }
      if t.feedback != 0 {data["用户反馈"]=t.feedback>0 ? "有帮助":"这次解读没帮助，重新分析"}
      if t.kind == .report || t.kind == .observation, data.count==2 { continue }
      guard let bin=try? JSONSerialization.data(withJSONObject:data,options:[.sortedKeys,.withoutEscapingSlashes]),
            bin.count <= budget, let text=String(data:bin,encoding:.utf8) else {continue}
      budget-=bin.count; saved.append((t.id,text))
    }
    var rows=saved.sorted{$0.0<$1.0}.map{$0.1}
    if !preference.isEmpty {rows.append(preference)}
    let marks=context.share ? context.observations(now:now,zone:zone,following:custom):[]
    return .init(transcript:rows.joined(separator:"\n"),events:diary+marks,profile:context.analysisContext(at:now,zone:zone,following:custom))
  }
}

extension ConversationStore {
  // Extra tables, with foreign keys into the existing conversation. The
  // prompt is a one-turn capability. Inserting any other turn consumes it.
  private func createActivityTables() throws {
    try execute("""
      CREATE TABLE IF NOT EXISTS activity_questions(
        id INTEGER PRIMARY KEY CHECK(id=1), question INTEGER NOT NULL REFERENCES turns(id) ON DELETE CASCADE,
        trace TEXT NOT NULL, guess TEXT NOT NULL)
      """)
    try execute("""
      CREATE TABLE IF NOT EXISTS activity_examples(
        turn INTEGER PRIMARY KEY REFERENCES turns(id) ON DELETE CASCADE,
        trace TEXT NOT NULL, name TEXT NOT NULL)
      """)
    try execute("CREATE TRIGGER IF NOT EXISTS supersedeActivity AFTER INSERT ON turns BEGIN DELETE FROM activity_questions; END")
    try execute("CREATE TRIGGER IF NOT EXISTS changedActivity AFTER UPDATE OF user,occurred,kind ON turns BEGIN DELETE FROM activity_examples WHERE turn=old.id; DELETE FROM activity_questions WHERE question=old.id; END")
  }

  private func encodeTrace(_ value:ActivityTrace)throws->String {
    String(decoding:try JSONEncoder().encode(value),as:UTF8.self)
  }
  private func decodeTrace(_ row:OpaquePointer)throws->ActivityTrace {
    guard let text=sqlite3_column_text(row,1),sqlite3_column_bytes(row,1)<4096 else{throw Failure.storage}
    return try JSONDecoder().decode(ActivityTrace.self,from:Data(String(cString:text).utf8))
  }

  private func purgeActivitySources(previous:ProfileFacts,current:ProfileFacts,reset:Bool)throws {
    let screen=previous.mac && !current.mac
    let movement=previous.usesPlaces==true && current.usesPlaces != true
    if reset || !current.prompts || current.autoResponses != true || screen || movement {
      try execute("DELETE FROM activity_questions")
    }
    if reset {try execute("DELETE FROM activity_examples");return}
    guard screen || movement else{return}
    var rows=[(Int64,ActivityTrace)]()
    try execute("SELECT turn,trace FROM activity_examples") { row in
      var trace=try self.decodeTrace(row)
      if screen {trace.screen=nil}
      if movement {trace.travelling=nil}
      rows.append((sqlite3_column_int64(row,0),trace))
    }
    for (id,entry) in rows {
      try execute("UPDATE activity_examples SET trace=? WHERE turn=?",[.text(try encodeTrace(entry)),.number(id)])
    }
  }

  func activities(at now:Date, limit:Int?=nil)throws->[ActivityExample] {
    guard try isRecallEnabled() else{return []}
    var rows=[ActivityExample]()
    try execute("""
      SELECT a.turn,a.trace,a.name FROM activity_examples a JOIN turns t ON t.id=a.turn
      WHERE t.kind=2 AND t.excluded=0 AND t.created<=? AND t.occurred<=?
      ORDER BY t.occurred DESC, t.id DESC LIMIT ?
      """,[.instant(now),.instant(now),.number(Int64(limit.map{max(0,$0)} ?? -1))]) { row in
        guard let label=sqlite3_column_text(row,2) else {throw Failure.storage}
        rows.append(ActivityExample(id:sqlite3_column_int64(row,0),trace:try self.decodeTrace(row),name:String(cString:label)))
      }
    return rows
  }

  struct PromptLink {
    let id:Int64
    let trace:ActivityTrace
    let guess:String?
    let asked:Date
  }
  func pendingActivity(at now:Date)throws->PromptLink? {
    guard try isRecallEnabled() else{return nil}
    var result:PromptLink?
    try execute("""
      SELECT t.id,p.trace,p.guess,t.created FROM activity_questions p JOIN turns t ON p.question=t.id
      WHERE t.id=(SELECT max(id) FROM turns) AND t.kind=3 AND t.excluded=0
        AND t.reply IS NULL AND t.created<=? AND t.created>=?
      """,[.instant(now),.instant(now.addingTimeInterval(-3600))]) { row in
      let text=sqlite3_column_text(row,2).map{String(cString:$0)} ?? ""
      result=PromptLink(id:sqlite3_column_int64(row,0),trace:try self.decodeTrace(row),
        guess:text.isEmpty ? nil:text,asked:Date(timeIntervalSince1970:sqlite3_column_double(row,3)))
    }
    return result
  }

  private func attachQuestion(_ question:ActivityQuestion, at now:Date, insight:String?)throws {
    let line=insight.map{$0+"\n"+question.text} ?? question.text
    let key=try append(line,kind:.observation,created:now,occurred:question.trace.at)
    try execute("INSERT INTO activity_questions(id,question,trace,guess) VALUES(1,?,?,?)",
      [.number(key),.text(try encodeTrace(question.trace)),.text(question.guess ?? "")])
  }
  private func saveActivity(_ label:String, trace:ActivityTrace, answered:Date)throws {
    let id=try append(label,kind:.note,created:answered,occurred:trace.at)
    try execute("INSERT INTO activity_examples(turn,trace,name) VALUES(?,?,?)",
      [.number(id),.text(try encodeTrace(trace)),.text(label)])
  }

  /// An answer must refer to the same question the user saw. A delayed
  /// acknowledgement, a new topic or another device can never train a guess.
  func answerActivity(_ words:String, after visible:Int64?, at now:Date)throws->String? {
    guard let visible,try isRecallEnabled() else{return nil}
    try execute("BEGIN IMMEDIATE")
    do {
      let result=try handleActivity(words,after:visible,at:now)
      try execute("COMMIT")
      return result
    } catch {try? execute("ROLLBACK");throw error}
  }
  private func handleActivity(_ words:String,after visible:Int64,at now:Date)throws->String? {
    guard try isRecallEnabled(),let last=try page(limit:1).last,last.id==visible,!last.excluded else{return nil}
    if let question=try pendingActivity(at:now),question.id==visible {
      let f=try facts()
      guard f.prompts,f.autoResponses==true else{return nil}
      let answer=ActivityReply.parse(words,guess:question.guess,shortAnswer:now.timeIntervalSince(question.asked)<=900)
      switch answer {
      case .skip:
        try execute("DELETE FROM activity_questions")
        return "这次跳过。"
      case .reject:
        try attachQuestion(.init(trace:question.trace,guess:nil,text:"那会儿你在做什么？"),at:now,insight:nil)
        return ""
      case .accept(let name):
        try saveActivity(name,trace:question.trace,answered:now)
        return "已记进健康档案，"+question.trace.time+"在"+name+"。"
      case .unrelated: return nil
      }
    }
    guard last.kind == .note,(0...3600).contains(now.timeIntervalSince(last.created)),
          let previous=try activities(at:now,limit:1).first,previous.id==last.id else{return nil}
    let input=ActivityReply.compact(words)
    if ["不是","不是的","猜错了","记错了","刚才记错了","刚才说错了","删掉这次活动","忘掉这次活动"].contains(input) {
      try exclude(last.id,true)
      return "已从健康档案移除这次活动。"
    }
    guard ["刚才说错了","刚刚说错了","我说错了","我记错了","我刚才说错了","说错了","更正","纠正","记错了","不对","不是","猜错了"].contains(where:input.hasPrefix),
          case .accept(let name)=ActivityReply.parse(words,guess:previous.name,shortAnswer:false) else{return nil}
    try exclude(last.id,true)
    try saveActivity(name,trace:previous.trace,answered:now)
    return "已改好，"+previous.trace.time+"在"+name+"。"
  }
}
