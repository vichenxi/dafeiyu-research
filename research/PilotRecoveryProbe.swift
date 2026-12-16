import Foundation
import SQLite3

/// Called only in the isolated in-memory provider / temporary database smoke test.
@MainActor
func verifyPilotRecovery(_ companion: Companion) async throws {
    let journal = companion.journal
    func check(_ ok: Bool, _ reason: String) throws {
        if !ok { throw ChatIssue("pilot_probe",reason) }
    }
    guard CommandLine.arguments.contains("--chat-smoke-test"),
          journal.folder.lastPathComponent.hasPrefix("fish-smoke-"),
          journal.folder.deletingLastPathComponent().standardizedFileURL.path == FileManager.default.temporaryDirectory.standardizedFileURL.path,
          journal.mode == .paused else { throw ChatIssue("pilot_probe","Expected an isolated paused fixture") }
    try check(journal.studyDays == Journal.defaultStudyDays,"Unexpected study duration")
    var db: OpaquePointer?
    try check(sqlite3_open_v2(journal.folder.appendingPathComponent("events.sqlite").path,&db,SQLITE_OPEN_READWRITE,nil) == SQLITE_OK,
              "Couldn't open fixture")
    defer {
        sqlite3_exec(db,"DROP TRIGGER IF EXISTS simulate_pilot_fault",nil,nil,nil)
        sqlite3_close(db)
        _ = try? companion.diaryAction("disable")
        try? companion.chat.disconnect()
        if journal.mode == .active { companion.pause() }
    }
    _ = try companion.diaryAction("disable")
    companion.pause()
    let previous = try journal.rows(only:[.trackingGap]).count
    let failure = """
        CREATE TRIGGER simulate_pilot_fault BEFORE INSERT ON events WHEN NEW.event_type='heartbeat'
        BEGIN SELECT RAISE(ABORT,'sensitive-test-error'); END
        """
    try check(sqlite3_exec(db,failure,nil,nil,nil) == SQLITE_OK,"Couldn't inject storage failure")
    companion.heartbeat()
    try check(journal.logErrorCode == "db_constraint","Storage fault wasn't detected")
    try check(sqlite3_exec(db,"DROP TRIGGER simulate_pilot_fault",nil,nil,nil) == SQLITE_OK,"Couldn't lift failure")
    companion.heartbeat()
    companion.heartbeat()
    let gaps = try journal.rows(only:[.trackingGap])
    try check(gaps.count == previous + 1 && journal.logErrorCode.isEmpty &&
              gaps.last?["event_payload"]?.contains("db_constraint") == true &&
              gaps.last?["event_payload"]?.contains("sensitive-test-error") == false,"Missed/duplicated gap or exposed SQLite detail")
    let recent = try journal.rows(only:[.trackingGap,.heartbeat])
    try check(recent.suffix(3).compactMap { $0["event_type"] } == ["trackingGap","heartbeat","heartbeat"],"Heartbeat did not recover")

    func configure(key: String) throws {
        try companion.chat.save(["base":"https://provider.invalid/v1","model":"deepseek-flash",
                                 "metadata":false,"instruction":"","enabled":true,"key":key])
    }
    func waitFor(_ kind: Journal.Kind, after count: Int) async throws {
        for _ in 0..<120 {
            if try journal.rows(only:[kind]).count > count { return }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        throw ChatIssue("pilot_probe","Missing \(kind.rawValue)")
    }
    let failures = try journal.rows(only:[.diaryFailed]).count
    let saved = try journal.rows(only:[.diaryWritten]).count
    try configure(key:"fixture-denied")
    _ = try companion.diaryAction("enable")
    companion.feed()
    _ = try companion.diaryAction("write")
    try await waitFor(.diaryFailed,after:failures)
    let payload = try journal.rows(only:[.diaryFailed]).last?["event_payload"] ?? ""
    let fields = try JSONDecoder().decode([String:String].self,from:Data(payload.utf8))
    try check(fields == ["diary_day":String(journal.studyDay),"code":"unauthorized"],"Diary failure persisted more than day and category")
    companion.heartbeat()
    try await Task.sleep(nanoseconds:400_000_000)
    try check(try journal.rows(only:[.diaryFailed]).count == failures+1,"Unauthorized credentials repeatedly polled")
    try configure(key:"synthetic-key")
    _ = try companion.diaryAction("write")
    try await waitFor(.diaryWritten,after:saved)
    print("PASS: injected SQLite failure, automatic recovery on next heartbeat, one sanitized gap, rejected diary and manual retry")
}
