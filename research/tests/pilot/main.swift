// swiftc research/{Life,Journal}.swift research/tests/pilot/main.swift -o "$TMPDIR/fish-pilot-test"
import Foundation
import SQLite3

func check(_ ok: Bool, _ message: String) { if !ok { fatalError(message) } }
let root = FileManager.default.temporaryDirectory.appendingPathComponent("pilot-fixture-" + UUID().uuidString)
try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
defer { try? FileManager.default.removeItem(at:root) }
let iso = ISO8601DateFormatter()
func time(_ instant: String) -> Date { iso.date(from:instant)! }
let newYork = TimeZone(identifier:"America/New_York")!
let provider = "https://provider.invalid"
var now = time("2026-03-04T21:15:00-05:00")
let folder = root.appendingPathComponent("pilot")
var journal = try Journal(folder:folder,clock:{now})
do {
    try journal.enroll(state:"idle",days:8)
    fatalError("accepted undefined duration")
} catch is Journal.Failure {}
try journal.enroll(state:"idle",days:7,timeZone:newYork)
let end = time("2026-03-11T00:00:00-04:00")
check(journal.studyDays == 7 && journal.cutoff == end,"spring DST boundary")
try journal.togglePause(state:"idle")
now = time("2026-03-07T12:00:00-05:00")
journal = try Journal(folder:folder,clock:{now})
check(journal.mode == .paused && journal.studyDay == 4 && journal.cutoff == end,"restart extended the study")
try journal.togglePause(state:"idle")
try journal.allowDiary(destination:provider)
check(try journal.nextDiaryDraft(destination:provider,manual:false) == nil,"no eligible material yet")
try journal.record(.feed,"idle","idle")
check(try journal.nextDiaryDraft(destination:provider,manual:false) == nil,"early auto draft on regular day")
let prior = try journal.nextDiaryDraft(destination:provider,manual:true)!
try journal.allowDiary(destination:nil)
try journal.allowDiary(destination:provider)
check(try !journal.saveDiary(prior,lines:["discard"],destination:provider,model:"fixture"),"late save crossed consent boundary")
try journal.record(.touch,"idle","idle")
now = time("2026-03-10T09:03:00-04:00")
try journal.record(.dragRelease,"idle","idle",detail:["gesture":"circle_play","circles":"2"])
try journal.record(.dragRelease,"idle","idle",detail:["gesture":"corner_pull"])
let closing = try journal.nextDiaryDraft(destination:provider,manual:false)!
check(closing.day == 7 && closing.facts.count == 2 && closing.facts.first!.text.contains("飞了 2 圈") && closing.facts.last!.text.contains("角落"),
      "final-day facts missing or lost behind earlier backlog")
func save(_ draft: Journal.DiaryDraft) throws -> Bool {
    try journal.saveDiary(draft,lines:draft.facts.map(\.text),destination:provider,model:"fixture")
}
check(try save(closing),"save final day")
let missing = try journal.nextDiaryDraft(destination:provider,manual:false)!
check(missing.day == 4,"missing prior entry")
check(try save(missing),"save prior day")
now = time("2026-03-10T23:00:00-04:00")
check(try journal.nextDiaryDraft(destination:provider,manual:false) == nil,"duplicate final diary")
try journal.record(.feed,"idle","idle")
let revised = try journal.nextDiaryDraft(destination:provider,manual:false)!
check(try save(revised),"final evening update")
try journal.record(.touch,"idle","idle")
check(try journal.nextDiaryDraft(destination:provider,manual:false) == nil,"unbounded revisions")
let late = try journal.nextDiaryDraft(destination:provider,manual:true)!
now = end.addingTimeInterval(-1)
try journal.allowLife(destination:provider)
let tick = try journal.record(.lifeTick,"idle","idle",detail:["activity":"最后一天翻书","presentation":"等待绘制"])!
check(try journal.record(.heartbeat,"idle","idle") != nil,"stopped a second early")
let finalJSON = try journal.export(csv:false)
let finalCSV = try journal.export(csv:true,on:"2026-03-10")
now = end
check(journal.mode == .ended,"not ended at midnight")
check(try journal.record(.heartbeat,"idle","idle") == nil,"recorded after cutoff")
try journal.confirmLifeFrame(id:tick,presentation:"迟到的首帧")
check(try journal.record(.animationDrawn,"idle","reading",parent:tick) == nil,"late frame recorded")
check(try journal.record(.chatReceived,"idle","idle") == nil,"late chat recorded")
check(try journal.nextDiaryDraft(destination:provider,manual:true) == nil,"generated after cutoff")
check(try !save(late),"saved after cutoff")
try journal.togglePause(state:"idle")
try journal.enroll(state:"idle",days:14)
journal = try Journal(folder:folder,clock:{now})
check(journal.mode == .ended && journal.studyDays == 7,"ended pilot silently extended")
let pilotRows = try journal.rows()
check(pilotRows.allSatisfy { $0["protocol_version"] == "pilot-7d-10" && $0["schema_version"] == "10" && $0["system_version"] == "0.14" && Int($0["study_day"]!)! <= 7 },"version or horizon")
let reader = try Journal(reading:folder)
check(reader.studyDays == 7 && reader.cutoff == end && reader.mode == .off,"read-only enrollment")
check(try reader.export(csv:false) == finalJSON,"callbacks modified the final export")
check(try reader.export(csv:true,on:"2026-03-10") == finalCSV,"last-day CSV changed after cutoff")
try journal.setExcluded(id:tick,excluded:true)
check(try !String(decoding:reader.export(csv:false),as:UTF8.self).contains(tick),"expired pilot exclusion leaked")
try journal.erase()
journal = try Journal(folder:folder,clock:{now})
check(journal.mode == .off && journal.cutoff == nil,"erased enrollment reopened")
check(try reader.rows().isEmpty && reader.diaries().isEmpty && reader.excludedMoments().isEmpty,"old read handle retained erased data")
check(try reader.lifeDestination() == nil && reader.diaryDestination() == nil,"erased study retained grants")
check(try reader.savedLifeFields() == nil && reader.recordedDays().isEmpty,"erased study retained life state")
try journal.enroll(state:"idle",days:7,timeZone:newYork)
try journal.allowDiary(destination:provider)
check(try !save(late),"late diary crossed into a new participant's pilot")
check(try journal.rows().count == 1 && reader.rows().isEmpty,"participant isolation after erase")
print("PASS: calendar pilot, consent, DST, restart, gesture diary, priority, closing revision and late replies")
print("PASS: cutoff export stability, post-study exclusion, erase, grant removal and re-enrollment isolation")

// Open a 0.9 enrollment before any writer migration.
let legacy = root.appendingPathComponent("legacy")
try FileManager.default.createDirectory(at:legacy,withIntermediateDirectories:true)
var other: OpaquePointer?
check(sqlite3_open(legacy.appendingPathComponent("events.sqlite").path,&other) == SQLITE_OK,"open old database")
defer { sqlite3_close(other) }
func sql(_ statement: String) {
    check(sqlite3_exec(other,statement,nil,nil,nil) == SQLITE_OK,"fixture SQL error")
}
now = time("2026-10-27T21:15:00-04:00")
sql("CREATE TABLE enrollment (id INTEGER PRIMARY KEY, participant TEXT, start TEXT, zone TEXT, mode TEXT)")
sql("INSERT INTO enrollment VALUES (1,'legacy','\(now.timeIntervalSince1970)','America/New_York','active')")
let oldReader = try Journal(reading:legacy)
check(oldReader.studyDays == 14,"old read-only view")
journal = try Journal(folder:legacy,clock:{now})
check(journal.studyDays == 14 && journal.cutoff == time("2026-11-10T00:00:00-05:00"),"legacy duration across fall DST")
let before = try journal.record(.heartbeat,"idle","idle")
check(before != nil,"legacy writer failed")

// Exercise real SQLite write errors without exposing SQLite messages or event text.
sql("CREATE TRIGGER simulated BEFORE INSERT ON events BEGIN SELECT RAISE(ABORT,'private failure detail'); END")
do {
    try journal.record(.touch,"idle","idle",detail:["secret":"private interaction"])
    fatalError("trigger didn't fire")
} catch let error as Journal.Failure {
    check(error.code == "db_constraint","unsafe error classification")
    journal.noteWriteFailure(error)
}
check(try journal.record(.touch,"idle","idle") == nil,"kept recording while interrupted")
let sidecar = legacy.appendingPathComponent(".pending-write.json")
check(try !String(contentsOf:sidecar,encoding:.utf8).contains("private"),"private content persisted")
journal = try Journal(folder:legacy,clock:{now})
check(journal.logErrorCode == "db_constraint","restart forgot first failure")
do {
    _ = try journal.recoverLog(state:"idle")
    fatalError("recovery succeeded with failing storage")
} catch is Journal.Failure {}
sql("DROP TRIGGER simulated")
now.addTimeInterval(30)
let marker = try journal.recoverLog(state:"idle")
check(marker != nil && journal.logErrorCode.isEmpty,"recovery state")
check(try journal.recoverLog(state:"idle") == nil,"duplicate recovery")
try journal.record(.heartbeat,"idle","idle",parent:marker)
let gaps = try journal.rows(only:[.trackingGap])
check(gaps.count == 1 && gaps[0]["event_id"] == marker && gaps[0]["event_payload"]!.contains("db_constraint"),"missing marker")
check(try journal.rows(only:[.touch]).isEmpty,"replayed missing interaction")
check(!FileManager.default.fileExists(atPath:sidecar.path),"persisted recovered state")
journal.noteWriteFailure(Journal.Failure(SQLITE_BUSY),pause:true)
journal = try Journal(folder:legacy,clock:{now})
check(journal.pendingPause,"failed pause intent was lost")
try journal.recoverLog(state:"idle")
check(journal.mode == .paused,"recovery bypassed pause")
now = journal.cutoff!
try journal.togglePause(state:"idle")
check(journal.mode == .ended,"resumed expired trial")
try journal.erase()
check(journal.mode == .off && journal.cutoff == nil,"erase")
print("PASS: 0.9 migration, SQLite write failure, recovery after restart, single gap, pause and erase")
