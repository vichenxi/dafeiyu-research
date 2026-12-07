import Foundation
import SQLite3

let fm = FileManager.default
let folder = fm.temporaryDirectory.appendingPathComponent("fish-db-test-" + UUID().uuidString)
var now = Date()
var journal = try Journal(folder: folder, clock: { now })
func count(_ table: String = "events") -> Int {
    var db: OpaquePointer?
    precondition(sqlite3_open_v2(folder.appendingPathComponent("events.sqlite").path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
    defer { sqlite3_close(db) }
    var stmt: OpaquePointer?
    precondition(sqlite3_prepare_v2(db, "SELECT count(*) FROM " + table, -1, &stmt, nil) == SQLITE_OK)
    defer { sqlite3_finalize(stmt) }
    precondition(sqlite3_step(stmt) == SQLITE_ROW)
    return Int(sqlite3_column_int(stmt, 0))
}
try journal.record(.touch, "idle", "poke")
precondition(count() == 0)
try journal.enroll(state: "idle")
try journal.record(.drag, "idle", "dragging", id: "one-drag")
try journal.record(.drag, "idle", "dragging", id: "one-drag")
precondition(count() == 2)
try journal.togglePause(state: "idle")
journal = try Journal(folder: folder, clock: { now })
try journal.record(.touch, "idle", "poke")
precondition(journal.mode == .paused && count() == 3)
try journal.togglePause(state: "idle")
let day1 = now
for offset in 0..<14 {
    now = Calendar.current.date(byAdding: .day, value: offset, to: day1)!
    try journal.record(.touch, "idle", "poke")
}
precondition(count() == 18)
now = Calendar.current.date(byAdding: .day, value: 14, to: day1)!
try journal.record(.touch, "idle", "poke")
precondition(count() == 18 && journal.mode == .ended)
try journal.erase()
journal = try Journal(folder: folder, clock: { now })
precondition(journal.mode == .off && count() == 0 && count("enrollment") == 0)
print("PASS: opt-in, stable event ID, persisted pause, resume, 14 days, day 15, erase and reopen")

let config = try Data(contentsOf: URL(fileURLWithPath: "research/persona.json"))
let clips: Set<String> = ["meal_rice","idle","head_pat","poke","tail","dragging","dragging_release","eat_token","nap","stroll_walk","stroll_run","click_happy","look_around","startled","idle_stretch","hum","dependency","angry","sleepy","yawn","welcome","blanket_sleep"]
var gaitFish = try Persona(data: config, clips: clips)
precondition(gaitFish.react(.stroll, at: 0).clip == "stroll_walk")
for t in stride(from: 10.0, through: 180, by: 10) { _ = gaitFish.react(.poke, at: t) }
precondition(gaitFish.react(.stroll, at: 181).clip == "stroll_run")
var fish = try Persona(data: config, clips: clips)
_ = fish.react(.feed, at: 0)
_ = fish.react(.feed, at: 0)
precondition(fish.appraisal["rule"] == "satisfaction.feed")
let reinforced = fish.emotions["satisfaction"]!
let afterMinute = fish.projected(at: 60)
precondition(abs(afterMinute.emotions["satisfaction"]! - reinforced / 2) < 0.000001)
precondition(afterMinute.pad != fish.pad)
precondition(fish.projected(at: 100000).emotions.isEmpty)
precondition(abs(fish.projected(at: 100000).pad.x - fish.card.traits.rest.x) < 0.000001)
_ = fish.react(.feed, at: 10000)
precondition(fish.appraisal["rule"] == "feed")
for _ in 0..<100 { _ = fish.react(.feed, at: 10000) }
precondition(fish.emotions.values.allSatisfy { (0...1).contains($0) })
fish.reset()
precondition(fish.pad == fish.card.traits.rest && fish.emotions.isEmpty)
try journal.enroll(state: "idle")
do {
    try journal.record(.animationStarted, "idle", "poke", parent: "missing")
    preconditionFailure("accepted orphan")
} catch is Journal.Failure {}
let first = try journal.record(.touch, "idle", "idle")
try journal.record(.personaDecision, "idle", "idle", parent: first, actor: .pet, detail: ["rule":"head_pat"])
let full = try journal.rows()
let hits = try journal.rows(recentOnly: true, matching: first!)
precondition(hits.count == 2 && full.count == 3)
print("PASS: decay, saturation, state-dependent response, reset, orphan rejection, full-history relation search")

var life = LifeClock()
let noon = Date(timeIntervalSince1970:10_000)
precondition(life.tick(at:noon,hour:12) != .dreaming)
precondition((900...2700).contains(life.next.timeIntervalSince(noon)))
precondition(life.tick(at:noon,hour:12) == nil)
let late = noon.addingTimeInterval(86400)
precondition(life.tick(at:late,hour:3) == .dreaming && life.next.timeIntervalSince(late) == 14400)
let interactions: [Persona.Input:String] = [.head_pat:"liking",.poke:"surprise",.drop:"relief",.feed:"satisfaction",.chat:"hope",.stroll:"joy",.dependency:"dependency",.anger:"anger",.drowsiness:"drowsiness",.welcome:"welcome",.irritation:"irritation",.disappointment:"disappointment",.fear:"fear"]
for (input,emotion) in interactions {
    fish.reset()
    _ = fish.react(input,at:0)
    precondition(fish.expression.key == emotion && fish.expression.clip == fish.card.emotionClips[emotion])
    precondition(clips.contains(fish.expression.clip))
}
precondition(Set(fish.card.emotionClips.keys) == Set(interactions.values) && fish.card.moodClips.count == 8)
precondition(fish.card.moodClips["hostile"] == "angry" && fish.card.moodClips["dependent"] == "dependency")
fish.reset()
for _ in 0..<3 { _ = fish.react(.head_pat, at:0) }
let angry = fish.react(.anger, at:1)
precondition(angry.line == "哼再也不陪你玩了" && fish.isAngry && fish.expression.key == "anger")
let prior = fish.emotions
for _ in 0..<5 { _ = fish.response(for:.anger) }
precondition(fish.emotions == prior && !fish.projected(at:10000).isAngry)
fish.reset()
precondition(fish.react(.dependency, at:0).line == "陪我玩嘛")
precondition(fish.react(.drowsiness, at:1).clip == "sleepy")
precondition(fish.react(.blanketSleep, at:2).clip == "blanket_sleep")
precondition(fish.react(.welcome, at:3).line == "欢迎回家！" && fish.expression.key == "welcome")
precondition(["dependency","angry","sleepy","yawn","welcome","blanket_sleep"].allSatisfy(Persona.isBehaviorClip))
precondition(!Persona.isBehaviorClip("head_pat"))
print("PASS: gesture appraisals, read-only anger expression, settling to sleep, welcome after sleep")
fish.reset()
fish.live(.exploring,at:0)
precondition(fish.expression.key == "joy" && fish.projected(at:100).pad != fish.pad)
print("PASS: independent daytime/night LifeTick, missed intervals coalesced, ALMA and 13 emotion / 8 mood mappings")

let endpoint = "https://provider.invalid"
try journal.allowDiary(destination:endpoint)
let emptyDraft = try journal.draft(day:1,destination:endpoint)
precondition(emptyDraft == nil)
let source = try journal.record(.feed,"idle","idle")
let draft = try journal.draft(day:1,destination:endpoint)!
precondition(draft.signature == source)
try journal.saveDiary(draft,lines:["我吃到了点心。"],destination:endpoint,model:"fixture")
try journal.saveDiary(draft,lines:["重复"],destination:endpoint,model:"fixture")
let reopened = try Journal(folder:folder, clock:{ now })
let entries = try reopened.diaries()
precondition(entries.count == 1 && entries[0]["revision"] as? String == "1")
let noRepeat = try reopened.draft(day:1,destination:endpoint,manual:true)
precondition(noRepeat == nil)
let firstDay = now
now = Calendar.current.date(byAdding:.day,value:1,to:firstDay)!
let emptyNext = try journal.draft(day:2,destination:endpoint)
precondition(emptyNext == nil)
try journal.record(.feed,"idle","idle")
let nextDraft = try journal.draft(day:2,destination:endpoint)!
try journal.togglePause(state:"idle")
try journal.saveDiary(nextDraft,lines:["晚到的草稿"],destination:endpoint,model:"fixture")
precondition(count("diaries") == 1)
try journal.togglePause(state:"idle")
try journal.allowDiary(destination:nil)
let revoked = try journal.draft(day:2,destination:endpoint)
precondition(revoked == nil)
try journal.erase()
precondition(count("diaries") == 0 && count("diary_consent") == 0)
print("PASS: opt-in evidence boundary, correct source/day, idempotent save, reopen, pause, revoke and erase")

try journal.enroll(state:"idle")
try journal.record(.lifeTick,"idle","idle",detail:["activity":"exploring","next_at":"1234"])
let legacyClock = try journal.savedLifeClock()
precondition(legacyClock?.activity == .exploring && legacyClock?.next.timeIntervalSince1970 == 1234)
try journal.allowLife(destination:endpoint)
let preGrant = try journal.savedLifeFields(underCurrentGrant:true)
precondition(preGrant == nil)
let tick = try journal.record(.lifeTick,"idle","idle",detail:["activity":"伸懒腰","thought":"歇会儿。","next_at":"9876"])!
try journal.confirmLifeFrame(id:tick,presentation:"首帧已绘制")
let resumedJournal = try Journal(folder:folder,clock:{ now })
let resumedClock = try resumedJournal.savedLifeClock()
let recentLife = try resumedJournal.savedLifeFields(underCurrentGrant:true)
precondition(resumedClock?.next.timeIntervalSince1970 == 9876 && recentLife?["presentation"] == "首帧已绘制")
try journal.allowLife(destination:nil)
try journal.allowLife(destination:endpoint)
let reauthorized = try journal.savedLifeFields(underCurrentGrant:true)
precondition(reauthorized == nil)
try journal.erase()
let erasedService = try journal.lifeDestination()
precondition(erasedService == nil)
print("PASS: legacy and narrative LifeTick restart, actual frame persistence, service authorization boundary and erase")
