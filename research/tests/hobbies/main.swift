import Foundation

var shelf = Pastimes()
let start = Date(timeIntervalSince1970:1800000000)
let draft = shelf.plan(.reading,hour:9)
precondition(shelf.page == 0 && !draft.content.isEmpty)
shelf.commit(draft)
let wrote = shelf.plan(.journaling,hour:9)
precondition(wrote.content.contains("第 1 页") && shelf.notes.isEmpty)
shelf.commit(wrote)
var seen = Set([draft.content])
for _ in 1..<8 {
    let turn = shelf.plan(.reading,hour:9)
    shelf.commit(turn)
    seen.insert(turn.content)
}
precondition(seen.count == 8 && shelf.page == 8 && shelf.plan(.reading,hour:9).content == draft.content)
for val in [1,0,2,5,7,12,0,1] {
    let game = shelf.plan(.gaming,hour:9,random:{val})
    let prior = shelf.best
    shelf.commit(game)
    precondition(shelf.best >= prior && (0...8).contains(game.score!))
    let note = shelf.plan(.journaling,hour:9)
    precondition(note.content.contains(String(game.score!) + " 颗星"))
    shelf.commit(note)
}
precondition(shelf.notes.count == 5 && shelf.rounds == 8 && shelf.best == 8)
precondition(!Pastimes.mayLookUp(enabled:false,now:start,last:nil))
precondition(!Pastimes.mayLookUp(enabled:true,now:start.addingTimeInterval(7199),last:start))
precondition(Pastimes.mayLookUp(enabled:true,now:start.addingTimeInterval(7200),last:start))
for choice in [LifeActivity.reading,.gaming,.journaling] {
    let decision = LifeInteractions.localDecision(activity:choice,feeling:"relief",cues:[:],playing:false,currentClip:"idle")
    precondition(decision.clip == choice.rawValue)
    let json = try JSONEncoder().encode(decision)
    let parsed = try JSONDecoder().decode(LifeDecision.self,from:json)
    precondition(parsed == decision)
    let game = LifeInteractions.localDecision(activity:choice,feeling:"joy",cues:[:],playing:true,currentClip:"stroll_run")
    precondition(game.clip == "stroll_run")
}
var clock = LifeClock()
var date = start, options = Set<LifeActivity>()
for _ in 0..<500 {
    let previous = clock.activity
    let option = clock.tick(at:date,hour:14,feeling:"joy",valence:0.4)!
    precondition(option != previous && option != .dreaming)
    options.insert(option)
    date = clock.next
}
precondition(options.isSuperset(of:[.reading,.gaming,.journaling]))
precondition(clock.tick(at:date,hour:3) == .dreaming)
print("PASS: 8-page book, star simulation, bounded journal, opt-in/cooldowns, hobby scheduling and chat model action whitelist")
