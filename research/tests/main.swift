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
let clips: Set<String> = ["idle","head_pat","poke","tail","dragging","dragging_release","eat_token","nap","stroll_walk","stroll_run"]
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
