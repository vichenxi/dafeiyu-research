import Foundation

let root = FileManager.default.temporaryDirectory.appendingPathComponent("fish-playround-" + UUID().uuidString)
let card = try Data(contentsOf:URL(fileURLWithPath:"research/persona.json"))
let clips: Set<String> = ["meal_rice","idle","head_pat","poke","tail","dragging","dragging_release","eat_token","nap","stroll_walk","stroll_run","click_happy","look_around","startled","idle_stretch","hum","dependency","angry","sleepy","yawn","welcome","blanket_sleep"]
let baseline = try Persona(data:card,clips:clips)
precondition(baseline.card.strollInterval == 240)
var now = Date(timeIntervalSince1970:1_800_000_000)
let journal = try Journal(folder:root,clock:{ now })
func mustFail(_ f: () throws -> PlayRound, code:String) throws {
    do { _ = try f(); fatalError("unexpected review") }
    catch let error as ChatIssue { precondition(error.code == code) }
}
func review() throws -> PlayRound { try PlayRound.latest(journal:journal,baseline:baseline,now:now) }
try mustFail(review,code:"trial_off")
try journal.enroll(state:"idle")
let first = try journal.record(.playStarted,"idle","idle")!
var actual = baseline
func catchBowl(start:String, journal:Journal, fish:inout Persona) throws -> String {
    let move = try journal.record(.riceMoved,"idle","idle",parent:start)!
    let chase = try journal.record(.chaseStarted,"idle","stroll_run",parent:move)!
    now.addTimeInterval(5)
    let result = try journal.record(.riceReached,"stroll_run","stroll_run",parent:chase)!
    let moodBefore = fish.projected(at:now.timeIntervalSince1970).mood
    _ = fish.react(.play,at:now.timeIntervalSince1970)
    let meta = ["input":"play","mood_before":moodBefore,"mood_after":fish.mood,
                "profile":fish.card.id,"version":fish.card.version,"clip":"stroll_run"]
    try journal.record(.personaDecision,"stroll_run","stroll_run",parent:result,detail:meta.merging(fish.appraisal) { first,_ in first })
    return result
}
_ = try catchBowl(start:first,journal:journal,fish:&actual)
_ = try catchBowl(start:first,journal:journal,fish:&actual)
now.addTimeInterval(1)
let event = try journal.record(.playEnded,"idle","idle",parent:first)!
let round = try review()
precondition(round.source == event && round.end == now && round.counts == ["playStarted":1,"riceMoved":2,"chaseStarted":2,"riceReached":2,"playEnded":1])
precondition(round.catchJoyAfter > round.catchJoyBefore && round.persona.emotions == actual.projected(at:now.timeIntervalSince1970).emotions)
let resumed = try Journal(folder:root,clock:{now})
let sameGame = try PlayRound.latest(journal:resumed,baseline:baseline,now:now)
precondition(sameGame.source == event)
let incomplete = try journal.record(.playStarted,"idle","idle")!
try journal.record(.riceReached,"idle","idle",parent:incomplete)
try journal.record(.playEnded,"idle","idle",parent:incomplete)
let stillSame = try review()
precondition(stillSame.source == event)
try mustFail({ try PlayRound.latest(journal:journal,baseline:baseline,now:now.addingTimeInterval(86401)) },code:"no_round")
try journal.togglePause(state:"idle")
try journal.togglePause(state:"idle")
try mustFail(review,code:"no_round")
let newRound = try journal.record(.playStarted,"idle","idle")!
let m = try journal.record(.riceMoved,"idle","idle",parent:newRound)!
let c = try journal.record(.chaseStarted,"idle","stroll_run",parent:m)!
let hit = try journal.record(.riceReached,"stroll_run","stroll_run",parent:c)!
var invalid = actual.appraisal
invalid["input"]="play"; invalid["strength"]="0"
try journal.record(.personaDecision,"stroll_run","stroll_run",parent:hit,detail:invalid)
try journal.record(.playEnded,"idle","idle",parent:newRound)
try mustFail(review,code:"incomplete_round")
let archivedData = try Data(contentsOf:URL(fileURLWithPath:"research/legacy/persona-2.6.json"))
let archived = try Persona(data:archivedData,clips:clips)
precondition(archived.card.version == "2.6-alma-life" && !archived.tracksValence && baseline.tracksValence)
var original = archived
let oldJournal = try Journal(folder:root.appendingPathComponent("old-trial"),clock:{ now })
try oldJournal.enroll(state:"idle")
let oldStart = try oldJournal.record(.playStarted,"idle","idle")!
_ = try catchBowl(start:oldStart,journal:oldJournal,fish:&original)
_ = try catchBowl(start:oldStart,journal:oldJournal,fish:&original)
let before = Double(original.appraisal["prior_strength"]!)!
let after = Double(original.appraisal["strength"]!)!
precondition(before > 0 && after > before && original.appraisal["valence_after"] == nil)
now.addTimeInterval(4)
let oldEnd = try oldJournal.record(.playEnded,"idle","idle",parent:oldStart,detail:["reason":"menu"])!
try mustFail({ try PlayRound.latest(journal:oldJournal,baseline:baseline,now:now) },code:"incomplete_round")
var requested: [String] = []
let replay = try PlayRound.latest(journal:oldJournal,baseline:baseline,now:now) { version in
    requested.append(version)
    return version == archived.card.version ? archived : nil
}
precondition(requested == [archived.card.version] && replay.source == oldEnd && !replay.persona.tracksValence)
precondition(replay.catchJoyBefore == before && replay.catchJoyAfter == after)
let historicalJoy = original.projected(at:now.timeIntervalSince1970).emotions["joy"]!
precondition(replay.persona.emotions["joy"] == historicalJoy)
let context = LifeTickContext(persona:replay.persona,previous:nil,hour:19,interactions:replay.counts,reviewedPlay:true)
let messages = try context.messages()
let payload = try JSONSerialization.jsonObject(with:Data(messages[1]["content"]!.utf8)) as! [String:Any]
precondition(payload["valence"] == nil && (payload["emotions"] as? [String:Double])?["joy"] == historicalJoy)
let signedCard = try Data(contentsOf:URL(fileURLWithPath:"research/legacy/persona-2.7.json"))
let signed = try Persona(data:signedCard,clips:clips)
precondition(signed.card.version == "2.7-alma-valence" && signed.card.strollInterval == 26)
var earlier = signed
let priorJournal = try Journal(folder:root.appendingPathComponent("signed-trial"),clock:{ now })
try priorJournal.enroll(state:"idle")
let priorStart = try priorJournal.record(.playStarted,"idle","idle")!
_ = try catchBowl(start:priorStart,journal:priorJournal,fish:&earlier)
let priorEnd = try priorJournal.record(.playEnded,"idle","idle",parent:priorStart)!
let signedReplay = try PlayRound.latest(journal:priorJournal,baseline:baseline,now:now) { version in
    version == signed.card.version ? signed : nil
}
precondition(signedReplay.source == priorEnd && signedReplay.persona.revision == signed.revision)
precondition(signedReplay.persona.valence == earlier.valence)
print("PASS: round causality, duplicate catches, observed joy and decay, reopened enrollment, pause and age boundaries, mismatch rejection, archived 2.6 and 2.7 reviews")
