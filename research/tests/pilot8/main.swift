// The 4+4 pilot must never touch any other study, credentials, or network.
import Foundation
import SQLite3

func check(_ ok: Bool, _ message: String) { if !ok { fatalError(message) } }
let iso = ISO8601DateFormatter()
func instant(_ stamp: String) -> Date { iso.date(from:stamp)! }
let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilot8-fixture-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at:folder) }
let zone = TimeZone(identifier:"America/New_York")!
let first = instant("2026-03-04T22:45:00-05:00")
let unlock = instant("2026-03-08T00:00:00-05:00")
let end = instant("2026-03-12T00:00:00-04:00")
var now = first
func restart() throws -> Journal { try Journal(folder:folder,clock:{now}) }
var journal = try restart()
check(!journal.pilotDashboardAllowed && !journal.pilotCompleted && journal.pilotUnlockDate == nil,"unenrolled access")
for days in [7,14] {
    do {
        try journal.enroll(state:"idle",days:days)
        fatalError("accepted another protocol")
    } catch is Journal.Failure {}
}
try journal.enroll(state:"idle",timeZone:zone)
check(journal.studyDays == 8 && journal.studyDay == 1 && journal.cutoff == end,"pilot dates")
check(journal.pilotUnlockDate == unlock && !journal.pilotDashboardAllowed,"starts at calendar day five")
check(try journal.record(.pilotDashboardOpened,"","") == nil,"tracked non-existent visit")
now = first.addingTimeInterval(-1)
check(!journal.pilotCompleted && !journal.pilotDashboardAllowed && journal.mode != .active,"rollback before enrollment")
check(try journal.record(.touch,"idle","idle") == nil,"wrote before enrollment")

// Under separate consent, prepare a genuine local entry while the entire console is locked.
now = first
let provider = "https://fixture.invalid"
try journal.allowDiary(destination:provider)
let source = try journal.record(.touch,"idle","idle")!
now = instant("2026-03-04T23:05:00-05:00")
let draft = try journal.nextDiaryDraft(destination:provider,manual:false)!
check(try journal.saveDiary(draft,lines:["fixture"],destination:provider,model:"fixture"),"day one entry")
for day in 2...4 {
    now = instant("2026-03-0\(day + 3)T20:00:00-05:00")
    journal = try restart()
    check(journal.studyDay == day && !journal.pilotDashboardAllowed && journal.pilotAccessID == nil,"premature access")
    check(try journal.record(.heartbeat,"idle","idle") != nil,"recording stopped during hidden phase")
}
now = unlock.addingTimeInterval(-1)
try journal.togglePause(state:"idle")
check(journal.mode == .paused && !journal.pilotDashboardAllowed,"D4 paused early unlock")
now = unlock
journal = try restart()
check(journal.recordingTimeZone == zone.identifier && journal.studyDay == 5 && journal.mode == .paused,"lost paused day five")
check(journal.pilotDashboardAllowed && !journal.pilotCompleted && journal.cutoff == end,"paused calendar drift")
let identity = journal.pilotAccessID!
check(!identity.isEmpty && identity == journal.enrollmentIdentity,"missing credential scope")
check(try journal.record(.pilotDiaryViewed,"","") == nil,"tracked while paused")
try journal.togglePause(state:"idle")
check(journal.pilotAccessID == identity,"access identity changed on resume")
let reader = try Journal(reading:folder)
check(!reader.pilotDashboardAllowed && reader.mode == .off && reader.studyDays == 8,"reader gained a write capability")
check(try reader.diaries().first?["day"] as? String == "1","first-phase entry lost")
check(try journal.record(.pilotDashboardOpened,"","") != nil,"no console event")
check(try journal.record(.pilotMoodViewed,"","") != nil,"no mood event")
check(try journal.record(.pilotDiaryViewed,"","",detail:["diary_day":"1","revision":"1"]) != nil,"no diary visit")
try journal.setExcluded(id:source,excluded:true)
check(try reader.diaries().isEmpty && reader.rows(only:[.pilotDiaryViewed]).isEmpty,"excluded diary visit leaked")
try journal.setExcluded(id:source,excluded:false)
check(try reader.diaries().count == 1 && reader.rows(only:[.pilotDiaryViewed]).count == 1,"restore failed")
for day in 6...8 {
    now = end.addingTimeInterval(-86400 * Double(9-day))
    journal = try restart()
    check(journal.studyDay == day && journal.pilotAccessID == identity && journal.pilotDashboardAllowed,"wrong late-phase access")
    check(try journal.record(.heartbeat,"idle","idle") != nil,"lost second-phase record")
}
now = end.addingTimeInterval(-1)
check(journal.pilotDashboardAllowed && !journal.pilotCompleted,"locked too early")
try journal.record(.feed,"idle","idle")
let closing = try journal.nextDiaryDraft(destination:provider,manual:false)!
check(closing.day == 8,"delayed final diary")
let json = try journal.export(csv:false)
let csv = try journal.export(csv:true)
now = end
check(journal.pilotDashboardAllowed && journal.pilotAccessID == identity && journal.pilotCompleted,"D9 hid dashboard or failed to end collection")
check(journal.mode == .ended && journal.studyDay == 9,"not ended")
try journal.togglePause(state:"idle")
check(try !journal.saveDiary(closing,lines:["late"],destination:provider,model:"fixture"),"late diary committed")
check(try journal.record(.heartbeat,"idle","idle") == nil,"late heartbeat")
for view in [Journal.Kind.pilotDashboardOpened,.pilotMoodViewed,.pilotDiaryViewed,.diaryOpened] {
    check(try journal.record(view,"","") == nil,"post-study view written")
}
journal = try restart()
check(journal.pilotCompleted && journal.pilotAccessID == identity && journal.mode == .ended,"restart changed collection or access")
now = end.addingTimeInterval(86400 * 100)
journal = try restart()
check(journal.pilotDashboardAllowed && journal.pilotCompleted && journal.mode == .ended,"dashboard closed after day 9")
check(try journal.record(.pilotDashboardOpened,"","") == nil,"delayed visit written")
check(try journal.export(csv:false) == json && reader.export(csv:true) == csv,"final export changed")
check(try reader.rows().allSatisfy { $0["protocol_version"] == "pilot-8d-4plus4-11" && $0["schema_version"] == "11" &&
          $0["system_version"] == "0.15" && (1...8).contains(Int($0["study_day"]!)!) },"wrong version or day")
now = unlock
journal = try restart()
check(journal.mode == .ended && !journal.pilotDashboardAllowed && !journal.pilotCompleted,"rollback revived dashboard")
check(try journal.record(.heartbeat,"idle","idle") == nil,"rollback resumed recording")
now = first
check(!journal.pilotDashboardAllowed && journal.mode == .ended,"rollback to first day opened console")
now = end
check(journal.pilotDashboardAllowed && journal.mode == .ended,"corrected clock did not restore post-study access")
print("PASS: pilot8 DST, D1–4 hidden, D5 onward available, D9 stops recording only, pause, restart, export and clock rollback")

try journal.erase()
check(journal.enrollmentIdentity.isEmpty,"credential scope survived deletion")
check(!journal.pilotCompleted && !journal.pilotDashboardAllowed && journal.pilotUnlockDate == nil,"erasure retained access")
check(try reader.rows().isEmpty && reader.diaries().isEmpty && reader.diaryDestination() == nil,"data retained")
now = instant("2026-10-28T20:00:00-04:00")
try journal.enroll(state:"idle",timeZone:zone)
let autumn = instant("2026-11-01T00:00:00-04:00")
check(journal.pilotUnlockDate == autumn && journal.cutoff == instant("2026-11-05T00:00:00-05:00"),"fall DST")
check(journal.pilotAccessID == nil && !journal.pilotDashboardAllowed,"stale access after enrollment")
now = autumn
check(journal.pilotDashboardAllowed && journal.pilotAccessID != identity,"reused previous capability")
let stale = try restart()
try journal.erase()
check(!stale.pilotDashboardAllowed && journal.mode == .off && !journal.pilotDashboardAllowed,"erasing during open phase left an entry")
try journal.enroll(state:"idle",timeZone:zone)
check(!stale.pilotDashboardAllowed && !journal.pilotDashboardAllowed,"stale handle authorized new enrollment")
try journal.togglePause(state:"idle")
now = journal.cutoff!
journal = try restart()
check(journal.mode == .ended && journal.pilotCompleted && journal.pilotDashboardAllowed,"paused on expiry")
print("PASS: day-one diary retained, exclusion hides its view, private reader, erase/re-enroll, stale handle, paused expiry")
