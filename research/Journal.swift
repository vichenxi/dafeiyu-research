import Foundation
import SQLite3

/// Single-user local pilot. Consent and events live in the same private database.
final class Journal {
    enum Mode: String { case off, active, paused, ended }
    enum Kind: String {
        case started, resumed, paused, launched, quit, touch, drag, feed, sleep, hidden, shown
        case roamingChanged, pressBegan, displaySleep, displayWake, dragRelease, stroll, mute, unmute, menuOpened
        case personaDecision, animationStarted, animationContinued, animationDrawn, animationEnded
        case animationInterrupted, walkStarted, walkEnded, walkSkipped, walkInterrupted
        case bubbleRequested, bubbleDrawn, bubbleEnded, soundRequested
        case chatOpened, chatSent, chatReceived, chatDisplayed, chatFailed, chatCancelled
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
        participant = try query("SELECT participant FROM enrollment").first?.first ?? ""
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
        try transaction { try run("DELETE FROM events"); try run("DELETE FROM enrollment") }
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
        VALUES(?,?,?,?,?,?,?,?,?,?,NULLIF(?,''),?,'0.4',4,'local-pilot-4') ON CONFLICT(event_id) DO NOTHING
        """, [id,participant,session,format.string(from: now),zone.identifier,String(d),
              actor.rawValue,kind.rawValue,before,after,parent ?? "",String(decoding: payload, as: UTF8.self)])
    }

    static let columns = ["sequence_no","timestamp","initiator","event_type","agent_state_before","agent_state_after",
                          "event_id","parent_event_id","event_payload","participant_id","session_id","study_day",
                          "timezone","system_version","schema_version","protocol_version"]
    func rows(recentOnly: Bool = false, matching needle: String = "", types: [String] = []) throws -> [[String:String]] {
        let order = recentOnly ? "DESC LIMIT 300" : "ASC"
        var sql = "SELECT " + Self.columns.joined(separator: ",") + " FROM events WHERE participant_id=?"
        var values = [participant]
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

    func export(csv: Bool) throws -> Data {
        let events = try rows()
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
