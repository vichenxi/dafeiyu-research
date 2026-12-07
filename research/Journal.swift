import Foundation
import SQLite3

/// Single-user local pilot. Consent and events live in the same private database.
final class Journal {
    enum Mode: String { case off, active, paused, ended }
    enum Kind: String {
        case playStarted, riceMoved, chaseStarted, riceReached, playEnded, playInvitationReply
        case mealFinished, sleepBubblePopped, dreamTalkDisplayed
        case started, resumed, paused, launched, quit, touch, drag, feed, sleep, hidden, shown
        case roamingChanged, pressBegan, displaySleep, displayWake, dragRelease, stroll, mute, unmute, menuOpened
        case personaDecision, animationStarted, animationContinued, animationDrawn, animationEnded
        case animationInterrupted, walkStarted, walkEnded, walkSkipped, walkInterrupted
        case bubbleRequested, bubbleDrawn, bubbleEnded, soundRequested
        case chatOpened, chatSent, chatReceived, chatDisplayed, chatFailed, chatCancelled
        case heartbeat, lifeTick, expression, behaviorTriggered, diaryWritten, diaryOpened
        case idleReturned, animationPass, trackingGap
    }
    struct Failure: Error {}
    let session = UUID().uuidString
    let folder: URL
    private var db: OpaquePointer?
    private let clock: () -> Date
    private var participant = ""
    private var start = Date()
    private var zone = TimeZone.current
    private var storedMode = Mode.off

    init(folder: URL, clock: @escaping () -> Date = Date.init) throws {
        self.folder = folder
        self.clock = clock
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let path = folder.appendingPathComponent("events.sqlite").path
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw Failure() }
        sqlite3_busy_timeout(db, 2000)
        try run("PRAGMA secure_delete=ON")
        try run("CREATE TABLE IF NOT EXISTS enrollment (id INTEGER PRIMARY KEY CHECK(id=1), participant TEXT, start TEXT, zone TEXT, mode TEXT)")
        try run("""
        CREATE TABLE IF NOT EXISTS events (
          sequence_no INTEGER PRIMARY KEY AUTOINCREMENT, event_id TEXT UNIQUE NOT NULL,
          participant_id TEXT, session_id TEXT, parent_event_id TEXT, timestamp TEXT, timezone TEXT,
          study_day INTEGER, initiator TEXT, event_type TEXT, agent_state_before TEXT, agent_state_after TEXT,
          event_payload TEXT DEFAULT '{}', system_version TEXT DEFAULT '0.1', schema_version INTEGER DEFAULT 1,
          protocol_version TEXT DEFAULT 'local-pilot-1')
        """)
        try run("CREATE INDEX IF NOT EXISTS event_parent ON events(parent_event_id)")
        try run("""
        CREATE TRIGGER IF NOT EXISTS validate_event_parent BEFORE INSERT ON events
        WHEN NEW.parent_event_id IS NOT NULL AND NOT EXISTS
        (SELECT 1 FROM events WHERE event_id=NEW.parent_event_id AND participant_id=NEW.participant_id AND session_id=NEW.session_id)
        BEGIN SELECT RAISE(ABORT, 'invalid event parent'); END
        """)
        try run("CREATE TABLE IF NOT EXISTS diary_consent (participant TEXT PRIMARY KEY, destination TEXT NOT NULL, after_seq INTEGER NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS life_service (id INTEGER PRIMARY KEY CHECK(id=1), destination TEXT NOT NULL, after_seq INTEGER NOT NULL)")
        try run("CREATE TABLE IF NOT EXISTS diaries (participant TEXT NOT NULL, day INTEGER NOT NULL, revision INTEGER NOT NULL, sources TEXT NOT NULL, body TEXT NOT NULL, model TEXT NOT NULL, PRIMARY KEY(participant,day,revision))")
        try run("CREATE INDEX IF NOT EXISTS diary_facts ON events(participant_id,study_day,event_type,sequence_no)")
        try run("CREATE INDEX IF NOT EXISTS life_review_source ON events(participant_id,json_extract(event_payload,'$.reference_event')) WHERE event_type='lifeTick'")
        if let row = try query("SELECT participant,start,zone,mode FROM enrollment").first {
            guard let time = Double(row[1]), let tz = TimeZone(identifier: row[2]),
                  let mode = Mode(rawValue: row[3]) else { throw Failure() }
            participant = row[0]; start = Date(timeIntervalSince1970: time); zone = tz; storedMode = mode
        }
    }
    // Open a fresh read-only view per web request. It cannot change consent or collect events.
    init(reading folder: URL) throws {
        self.folder = folder
        self.clock = Date.init
        guard sqlite3_open_v2(folder.appendingPathComponent("events.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { throw Failure() }
        sqlite3_busy_timeout(db, 2000)
        if let entry = try query("SELECT participant,start,zone FROM enrollment").first,
           let time = Double(entry[1]), let enrolledZone = TimeZone(identifier:entry[2]) {
            participant = entry[0]; start = Date(timeIntervalSince1970:time); zone = enrolledZone
        }
    }
    func totals() throws -> [String:Int] {
        let rows = try query("SELECT event_type, count(*) FROM events WHERE participant_id=? GROUP BY event_type", [participant])
        return Dictionary(uniqueKeysWithValues: rows.map { ($0[0],Int($0[1]) ?? 0) })
    }
    deinit { sqlite3_close(db) }

    private func query(_ sql: String, _ values: [String] = []) throws -> [[String]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw Failure() }
        defer { sqlite3_finalize(stmt) }
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(stmt, Int32(index+1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { throw Failure() }
        }
        var rows: [[String]] = []
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_DONE: return rows
            case SQLITE_ROW:
                rows.append((0..<sqlite3_column_count(stmt)).map { sqlite3_column_text(stmt, $0).map { String(cString: $0) } ?? "" })
            default: throw Failure()
            }
        }
    }
    private func run(_ sql: String, _ values: [String] = []) throws { _ = try query(sql, values) }
    private func transaction(_ body: () throws -> Void) throws {
        try run("BEGIN IMMEDIATE")
        do { try body(); try run("COMMIT") }
        catch { try? run("ROLLBACK"); throw error }
    }
    private func day(_ date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return 1 + (cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: date)).day ?? 14)
    }
    var mode: Mode { storedMode != .off && !(1...14).contains(day(clock())) ? .ended : storedMode }

    func enroll(state: String) throws {
        guard mode == .off else { return }
        participant = UUID().uuidString; start = clock(); zone = .current
        try transaction {
            try run("INSERT INTO enrollment VALUES(1,?,?,?,'active')", [participant, String(start.timeIntervalSince1970), zone.identifier])
            try insert(.started, state, state)
        }
        storedMode = .active
    }
    func togglePause(state: String) throws {
        let previous = mode
        guard previous == .active || previous == .paused else { return }
        let next: Mode = previous == .active ? .paused : .active
        try transaction {
            try run("UPDATE enrollment SET mode=?", [next.rawValue])
            try insert(next == .paused ? .paused : .resumed, state, state)
        }
        storedMode = next
    }
    func erase() throws {
        try transaction { try run("DELETE FROM diaries"); try run("DELETE FROM diary_consent"); try run("DELETE FROM life_service"); try run("DELETE FROM events"); try run("DELETE FROM enrollment") }
        storedMode = .off; participant = ""
    }
    enum Actor: String { case participant, pet, system }
    @discardableResult
    func record(_ kind: Kind, _ before: String, _ after: String, id: String = UUID().uuidString,
                parent: String? = nil, actor: Actor = .participant, detail: [String:String] = [:]) throws -> String? {
        guard mode == .active else { return nil }
        let now = clock()
        guard (1...14).contains(day(now)) else { return nil }
        try insert(kind, before, after, id: id, parent: parent, actor: actor, detail: detail, at: now)
        return id
    }
    private func insert(_ kind: Kind, _ before: String, _ after: String, id: String = UUID().uuidString,
                        parent: String? = nil, actor: Actor = .participant, detail: [String:String] = [:], at time: Date? = nil) throws {
        let now = time ?? clock()
        let d = day(now)
        guard (1...14).contains(d) else { return }
        let payload = try JSONEncoder().encode(detail)
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        try run("""
        INSERT INTO events (event_id,participant_id,session_id,timestamp,timezone,study_day,initiator,
            event_type,agent_state_before,agent_state_after,parent_event_id,event_payload,system_version,schema_version,protocol_version)
        VALUES(?,?,?,?,?,?,?,?,?,?,NULLIF(?,''),?,'0.9',9,'local-pilot-9') ON CONFLICT(event_id) DO NOTHING
        """, [id,participant,session,format.string(from: now),zone.identifier,String(d),
              actor.rawValue,kind.rawValue,before,after,parent ?? "",String(decoding: payload, as: UTF8.self)])
    }

    static let columns = ["sequence_no","timestamp","initiator","event_type","agent_state_before","agent_state_after",
                          "event_id","parent_event_id","event_payload","participant_id","session_id","study_day",
                          "timezone","system_version","schema_version","protocol_version"]
    func rows(recentOnly: Bool = false, matching needle: String = "", types: [String] = [], only: [Kind] = []) throws -> [[String:String]] {
        let order = recentOnly ? "DESC LIMIT 300" : "ASC"
        var sql = "SELECT " + Self.columns.joined(separator: ",") + " FROM events WHERE participant_id=?"
        var values = [participant]
        if !only.isEmpty {
            sql += " AND event_type IN (" + Array(repeating:"?",count:only.count).joined(separator:",") + ")"
            values += only.map(\.rawValue)
        }
        if !needle.isEmpty {
            let fields = ["event_id","parent_event_id","session_id","timestamp","event_type","event_payload","agent_state_after","initiator"]
            let search = fields.map { "instr(lower(coalesce(" + $0 + ",'')),lower(?)) > 0" }
            var alternatives = search
            values += Array(repeating: needle, count: fields.count)
            if !types.isEmpty {
                alternatives.append("event_type IN (" + Array(repeating: "?", count: types.count).joined(separator: ",") + ")")
                values += types
            }
            sql += " AND (" + alternatives.joined(separator: " OR ") + ")"
        }
        let result = try query(sql + " ORDER BY sequence_no " + order, values)
        return result.map { Dictionary(uniqueKeysWithValues: zip(Self.columns, $0)) }
    }

    func export(csv: Bool, on date: String? = nil) throws -> Data {
        let events: [[String:String]]
        if let date {
            let number = try calendarDay(date).number
            let sql = "SELECT " + Self.columns.joined(separator:",") + " FROM events WHERE participant_id=? AND study_day=? ORDER BY sequence_no"
            events = try query(sql,[participant,String(number)]).map { Dictionary(uniqueKeysWithValues:zip(Self.columns,$0)) }
        } else { events = try rows() }
        if csv {
            func quote(_ value: String) -> String {
                "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            let lines = [Self.columns] + events.map { row in Self.columns.map { row[$0] ?? "" } }
            return Data(lines.map { $0.map(quote).joined(separator: ",") }.joined(separator: "\r\n").utf8)
        }
        return try JSONSerialization.data(withJSONObject: events, options: [.prettyPrinted,.sortedKeys])
    }
}

extension Journal {
    struct CalendarDay {
        let name: String
        let number: Int
        let lower, upper: String
        func contains(_ timestamp: String) -> Bool { lower <= timestamp && timestamp < upper }
    }
    struct InvalidCalendarDate: Error {}
    var recordingTimeZone: String { zone.identifier }
    private var recordingCalendar: Calendar {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = zone
        return calendar
    }
    private var dateLabel: DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier:"en_US_POSIX")
        format.calendar = recordingCalendar
        format.timeZone = zone
        format.dateFormat = "yyyy-MM-dd"
        format.isLenient = false
        return format
    }
    func calendarDay(_ requested: String?) throws -> CalendarDay {
        let format = dateLabel
        let name = requested ?? format.string(from:clock())
        guard name.utf8.count == 10, let date = format.date(from:name), format.string(from:date) == name,
              let bounds = recordingCalendar.dateInterval(of:.day,for:date) else { throw InvalidCalendarDate() }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        return CalendarDay(name:name,number:day(date),lower:iso.string(from:bounds.start),upper:iso.string(from:bounds.end))
    }
    private func dayName(_ index: String) -> String? {
        guard let number = Int(index), let date = recordingCalendar.date(byAdding:.day,value:number-1,to:recordingCalendar.startOfDay(for:start)) else { return nil }
        return dateLabel.string(from:date)
    }
    func recordedDays() throws -> [String] {
        try query("SELECT DISTINCT study_day FROM events WHERE participant_id=? ORDER BY study_day DESC",[participant])
            .compactMap { $0.first.flatMap(dayName) }
    }
    func recordedDay(forEvent id: String) throws -> String? {
        try query("SELECT study_day FROM events WHERE event_id=? AND participant_id=?",[id,participant]).first?.first.flatMap(dayName)
    }
    func momentRevision() throws -> String {
        let last = try query("""
            SELECT sequence_no FROM events NOT INDEXED WHERE participant_id=?
            AND event_type NOT IN ('heartbeat','animationPass','menuOpened','soundRequested','bubbleEnded','pressBegan')
            ORDER BY sequence_no DESC LIMIT 1
            """,[participant]).first?.first ?? "0"
        return participant + "/" + last
    }
    func momentRows(on selected: CalendarDay, including kinds: [String]) throws -> [[String:String]] {
        // Action chains can cross midnight. A later model review can also refer back to a game in another session.
        // Seed by study day, then follow the same causal links the projector uses.
        let accepted = kinds.compactMap(Kind.init(rawValue:)).map { "'" + $0.rawValue + "'" }.joined(separator:",")
        guard !accepted.isEmpty else { return [] }
        let columns = ["sequence_no","event_id","parent_event_id","participant_id","session_id","timestamp","event_type","agent_state_after","event_payload"]
        let sql = """
        WITH RECURSIVE linked(id) AS (
          SELECT event_id FROM events WHERE participant_id=?1 AND study_day=?2 AND event_type IN (\(accepted))
          UNION
          SELECT p.event_id FROM linked l JOIN events e ON e.event_id=l.id JOIN events p ON p.event_id=e.parent_event_id
            WHERE p.participant_id=?1 AND p.session_id=e.session_id AND p.event_type IN (\(accepted))
          UNION
          SELECT e.event_id FROM linked l JOIN events e ON e.parent_event_id=l.id
            WHERE e.participant_id=?1 AND e.event_type IN (\(accepted))
          UNION
          SELECT g.event_id FROM linked l JOIN events t ON t.event_id=l.id
            JOIN events g ON g.event_id=json_extract(t.event_payload,'$.reference_event')
            WHERE t.event_type='lifeTick' AND g.participant_id=?1 AND g.event_type='playEnded'
          UNION
          SELECT t.event_id FROM linked l JOIN events t
            ON t.participant_id=?1 AND t.event_type='lifeTick' AND json_extract(t.event_payload,'$.reference_event')=l.id
        )
        SELECT \(columns.map { "e." + $0 }.joined(separator:",")) FROM linked l JOIN events e ON e.event_id=l.id
        """
        return try query(sql,[participant,String(selected.number)]).map { Dictionary(uniqueKeysWithValues:zip(columns,$0)) }
    }

    struct DiaryDraft {
        let owner: String
        let day: Int
        let facts: [(id:String, text:String)]
        var signature: String { facts.map(\.id).joined(separator:",") }
    }
    static let diaryFacts = ["riceReached":"我跑到了你拖动的饭碗旁", "mealFinished":"我打开电饭煲，用勺子吃了一大口饭", "sleepBubblePopped":"你戳破了我的鼻泡",
                             "dreamTalkDisplayed":"我睡着时嘟囔了一句梦话", "touch":"你碰了我一下", "feed":"你给我喂了点心", "sleep":"你让我打了个盹",
                             "walkEnded":"我走完了一段路", "dragRelease":"你拖动我之后松开了手",
                             "shown":"我又出现在桌面上", "hidden":"我被收了起来"]
    private static let poseFacts = [
        "dependency":"我靠近鼠标，摇了摇尾巴", "angry":"我摆出了生气的样子",
        "sleepy":"我困得揉了揉眼睛", "yawn":"我打了个哈欠",
        "welcome":"我张开手跑上前打招呼", "blanket_sleep":"我钻进了小被子"
    ]
    var studyDay: Int { day(clock()) }
    var enrollmentHour: Int {
        var calendar = Calendar(identifier:.gregorian)
        calendar.timeZone = zone
        return calendar.component(.hour, from:clock())
    }
    func diaryDestination() throws -> String? {
        try query("SELECT destination FROM diary_consent WHERE participant=?", [participant]).first?.first
    }
    func allowDiary(destination: String?) throws {
        if destination != nil && mode != .active { throw Failure() }
        try transaction {
            try run("DELETE FROM diary_consent WHERE participant=?", [participant])
            if let destination {
                try run("INSERT INTO diary_consent SELECT ?,?,COALESCE(MAX(sequence_no),0) FROM events WHERE participant_id=?", [participant,destination,participant])
            }
        }
    }
    func draft(day d: Int, destination: String, manual: Bool = false) throws -> DiaryDraft? {
        guard mode == .active, (1...studyDay).contains(d), try diaryDestination() == destination else { return nil }
        let previous = try query("SELECT sources FROM diaries WHERE participant=? AND day=? ORDER BY revision DESC LIMIT 1", [participant,String(d)]).first?.first
        if previous != nil && !manual { return nil }
        let names = Self.diaryFacts.keys.sorted() + ["lifeTick"]
        let holes = Array(repeating:"?",count:names.count).joined(separator:",")
        let poses = Self.poseFacts.keys.sorted()
        let poseHoles = Array(repeating:"?",count:poses.count).joined(separator:",")
        // SQLite's single MAX selects the associated row. Pick the latest fact of each type.
        let rows = try query("""
        SELECT event_id,event_type,event_payload,agent_state_after,MAX(sequence_no) AS seq FROM events WHERE participant_id=? AND study_day=?
        AND sequence_no>(SELECT after_seq FROM diary_consent WHERE participant=?) AND (event_type IN (\(holes)) OR (event_type='animationDrawn' AND agent_state_after IN (\(poseHoles))))
        GROUP BY event_type, CASE WHEN event_type='animationDrawn' THEN agent_state_after ELSE '' END ORDER BY seq
        """, [participant,String(d),participant] + names + poses)
        let facts: [(String,String)] = rows.compactMap { row in
            if row[1] == "animationDrawn", let fact = Self.poseFacts[row[3]] { return (row[0],fact) }
            if let fact = Self.diaryFacts[row[1]] { return (row[0], fact) }
            guard let detail = try? JSONDecoder().decode([String:String].self,from:Data(row[2].utf8)),
                  let raw = detail["activity"] else { return nil }
            let label = LifeActivity(rawValue:raw)?.label ?? String(raw.prefix(60))
            return (row[0],"我的模拟生活状态是「" + label + "」")
        }
        let draft = DiaryDraft(owner:participant,day:d,facts:facts)
        return draft.facts.isEmpty || draft.signature == previous ? nil : draft
    }
    func saveDiary(_ draft: DiaryDraft, lines: [String], destination: String, model: String) throws {
        guard mode == .active, participant == draft.owner, try diaryDestination() == destination,
              lines.count == draft.facts.count, !lines.isEmpty else { return }
        let body = String(decoding:try JSONEncoder().encode(lines),as:UTF8.self)
        try transaction {
            let versions = try query("SELECT revision,sources FROM diaries WHERE participant=? AND day=? ORDER BY revision DESC LIMIT 1", [participant,String(draft.day)])
            guard versions.first?.last != draft.signature else { return }
            let version = (versions.first.flatMap { Int($0[0]) } ?? 0) + 1
            try run("INSERT INTO diaries VALUES(?,?,?,?,?,?)", [participant,String(draft.day),String(version),draft.signature,body,model])
            try insert(.diaryWritten,"","",actor:.pet,detail:["diary_day":String(draft.day),"revision":String(version),"model":model,"prompt":"fish-diary-1"])
        }
    }
    func diaries() throws -> [[String:Any]] {
        try query("""
        SELECT day,MAX(revision),sources,body,model FROM diaries WHERE participant=? GROUP BY day ORDER BY day DESC
        """,[participant]).map { row in
            ["day":row[0], "revision":row[1], "sources":row[2].components(separatedBy:","),
             "lines":try JSONDecoder().decode([String].self,from:Data(row[3].utf8)), "model":row[4]]
        }
    }
}

extension Journal {
    func lifeDestination() throws -> String? {
        try query("SELECT destination FROM life_service WHERE id=1").first?.first
    }
    func allowLife(destination: String?) throws {
        if let destination { try run("INSERT OR REPLACE INTO life_service SELECT 1,?,COALESCE(MAX(sequence_no),0) FROM events",[destination]) }
        else { try run("DELETE FROM life_service") }
    }
    func confirmLifeFrame(id: String, presentation: String) throws {
        guard mode == .active else { return }
        try run("UPDATE events SET event_payload=json_set(event_payload,'$.presentation',?) WHERE event_type='lifeTick' AND event_id=? AND participant_id=? AND session_id=?",
                [presentation,id,participant,session])
    }
    func savedLifeFields(underCurrentGrant: Bool = false) throws -> [String:String]? {
        let boundary = underCurrentGrant ? "AND sequence_no > (SELECT after_seq FROM life_service WHERE id=1)" : ""
        let rows = try query("""
        SELECT event_payload FROM events WHERE participant_id=? AND event_type='lifeTick'
        AND sequence_no>COALESCE((SELECT MAX(sequence_no) FROM events WHERE participant_id=? AND event_type IN ('paused','resumed','trackingGap')),0)
        \(boundary) ORDER BY sequence_no DESC LIMIT 1
        """,[participant,participant])
        guard let payload = rows.first?.first else { return nil }
        return try JSONDecoder().decode([String:String].self,from:Data(payload.utf8))
    }
    func savedLifeClock() throws -> LifeClock? {
        guard let fields = try savedLifeFields(), let raw = fields["next_at"], let value = Double(raw), value.isFinite else { return nil }
        return LifeClock(next:Date(timeIntervalSince1970:value),activity:fields["activity"].flatMap(LifeActivity.init))
    }
}
