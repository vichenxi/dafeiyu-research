import Foundation

// Invented fixture data spans midnight so the review and the game have different local dates.
let root = FileManager.default.temporaryDirectory.appendingPathComponent("fish-archive-" + UUID().uuidString)
defer { try? FileManager.default.removeItem(at:root) }
var cal = Calendar(identifier:.gregorian)
cal.timeZone = .current
var now = cal.date(from:DateComponents(year:2004,month:4,day:15,hour:23,minute:59,second:50))!
let db = try Journal(folder:root,clock:{now})
try db.enroll(state:"idle")
let start = try db.record(.playStarted,"idle","idle")!
let move = try db.record(.riceMoved,"idle","idle",parent:start)!
let chase = try db.record(.chaseStarted,"idle","stroll_run",parent:move)!
let catchID = try db.record(.riceReached,"stroll_run","stroll_run",parent:chase)!
try db.record(.personaDecision,"stroll_run","stroll_run",parent:catchID,detail:["input":"play","emotion":"joy","prior_strength":"0.125","strength":"0.625","mood_after":"exuberant"])
let end = try db.record(.playEnded,"idle","idle",parent:start)!
try db.record(.animationPass,"idle","idle")
let archive = MomentArchive()
func page(day: String? = nil, query: String = "", ref: String? = nil) throws -> [String:Any] {
    let data = try archive.page(db,day:day,search:query,reference:ref)
    return try JSONSerialization.jsonObject(with:data) as! [String:Any]
}
func cards(_ p: [String:Any]) -> [[String:Any]] { p["moments"] as! [[String:Any]] }
let initial = try cards(page(query:"喜悦"))
precondition(initial.count == 1 && initial[0]["thought"] == nil)
now = now.addingTimeInterval(30)
let tick = try db.record(.lifeTick,"idle","idle",detail:["activity":"样例活动：数格子","thought":"样例己：纸月亮停在蓝格。","emotion":"hope","mood":"exuberant","source":"model","reference_event":end])!
let today = try page()
let byID = try page(ref:catchID)
let yesterday = try page(day:"2004-04-15",query:"纸月亮停在蓝格")
precondition(today["day"] as? String == "2004-04-16" && cards(today).first?["id"] as? String == tick)
precondition(cards(yesterday).first?["id"] as? String == start && byID["day"] as? String == "2004-04-15")
precondition(cards(byID).first?["before"] as? String == "0.125")
let dayRows = try JSONSerialization.jsonObject(with:db.export(csv:false,on:"2004-04-15")) as! [[String:String]]
let dayCSV = String(decoding:try db.export(csv:true,on:"2004-04-16"),as:UTF8.self)
precondition(dayRows.contains { $0["event_type"] == "animationPass" } && !dayRows.contains { $0["event_id"] == tick })
precondition(dayCSV.contains(tick) && !dayCSV.contains(start))
do { _ = try db.export(csv:false,on:"2004-02-31"); fatalError("invalid date") } catch is Journal.InvalidCalendarDate {}
// A prior cached page, subsequent cross-session review and each export format
// must all agree on a reversible exclusion, even while collection is paused.
func ensure(_ result: Bool, _ message: String) { precondition(result,message) }
let visibleFeed = try db.record(.feed,"idle","eat_token")!
try db.togglePause(state:"idle")
var changed=0
db.onExclusionsChanged = { changed += 1 }
try db.setExcluded(id:start,excluded:true)
ensure(changed == 1 && db.mode == .paused,"exclusion changed consent")
ensure(try db.excludedMoments().map { $0["id"] } == [start],"restore list")
ensure(try cards(page(ref:catchID)).isEmpty,"reference still accessible")
ensure(try cards(page(day:"2004-04-15")).isEmpty,"yesterday's cache persisted")
ensure(try cards(page(query:"纸月亮")).isEmpty,"cross-midnight review leaked")
let reader=try Journal(reading:root)
ensure(try reader.totals()["lifeTick"] == nil,"hidden review counted")
for csv in [true,false] {
    for day: String? in [nil,"2004-04-15","2004-04-16"] {
        let data = String(decoding:try reader.export(csv:csv,on:day),as:UTF8.self)
        ensure(![start,move,chase,catchID,end,tick,"纸月亮"].contains(where:data.contains),"export leaked private data")
        ensure(day == "2004-04-15" || data.contains(visibleFeed),"unrelated interaction dropped")
    }
}
let pauseID = try db.rows(only:[.paused]).last!["event_id"]!
for key in [pauseID,UUID().uuidString,"not an id"] {
    do { try db.setExcluded(id:key,excluded:true); fatalError("invalid exclusion") } catch is Journal.Failure {}
}
try db.setExcluded(id:start,excluded:false)
ensure(try cards(page(day:"2004-04-15",query:"纸月亮")).count == 1,"restoration didn't invalidate cached moments")
try db.togglePause(state:"idle")
let provider="https://example.invalid"
try db.allowDiary(destination:provider)
let press=try db.record(.pressBegan,"idle","idle")!
let touch=try db.record(.touch,"idle","head_pat",parent:press)!
let draft=try db.nextDiaryDraft(destination:provider,manual:true)!
ensure(try db.saveDiary(draft,lines:["synthetic"],destination:provider,model:"fixture"),"fixture diary")
ensure(try db.diaries().count == 1,"visible diary missing")
let write=try db.rows(only:[.diaryWritten]).last!["event_id"]!
try db.record(.diaryOpened,"","",detail:["diary_day":"2","revision":"1"])
try db.setExcluded(id:write,excluded:true)
ensure(try db.diaries().isEmpty,"direct exclusion kept diary")
ensure(try db.rows(only:[.diaryOpened]).isEmpty,"direct exclusion kept opens")
try db.setExcluded(id:write,excluded:false)
try db.setExcluded(id:touch,excluded:true)
try db.record(.animationDrawn,"idle","head_pat",parent:touch)
ensure(try db.rows(only:[.pressBegan,.touch,.animationDrawn,.diaryWritten,.diaryOpened]).isEmpty,"linked press, late frame or diary escaped")
ensure(try db.diaries().isEmpty,"dependent diary escaped")
ensure(try !db.acceptsDiary(draft,destination:provider),"excluded draft still allowed")
ensure(try db.nextDiaryDraft(destination:provider,manual:true)==nil,"excluded fact re-entered draft")
try db.setExcluded(id:touch,excluded:false)
ensure(try db.diaries().count == 1,"diary did not return")
let invite=try db.record(.behaviorTriggered,"idle","dependency",detail:["reason":"invitation_due","clip":"dependency"])!
let offer=try db.record(.personaDecision,"idle","dependency",parent:invite)!
let displayed=try db.record(.playInvitationShown,"idle","dependency",parent:offer,detail:["surface":"bubble"])!
ensure(try cards(page(query:"已展示气泡")).count==1,"missing invitation display")
let menu=try db.record(.menuOpened,"idle","dependency",parent:offer,detail:["surface":"invitation_bubble"])!
ensure(try cards(page(query:"已打开回应菜单")).count==1,"stale invitation menu status")
let answer=try db.record(.playInvitationReply,"idle","idle",detail:["invitation_event":offer,"result":"interrupted","reason":"sleep"])!
ensure(try cards(page(query:"邀请中断")).count==1,"missing interruption")
try db.setExcluded(id:invite,excluded:true)
ensure(try db.rows(matching:answer).isEmpty,"linked invitation response escaped")
for csv in [true,false] {
    let data = String(decoding:try db.export(csv:csv),as:UTF8.self)
    ensure(![invite,offer,displayed,menu,answer].contains(where:data.contains),"invitation export leaked")
}
ensure(try cards(page(query:"邀请中断")).isEmpty,"hidden interruption still visible")
try db.setExcluded(id:invite,excluded:false)
ensure(try cards(page(query:"邀请中断")).count==1,"restored invitation still hidden")
try db.setExcluded(id:invite,excluded:true)
try db.setExcluded(id:start,excluded:true)
let reopened=try Journal(folder:root,clock:{now})
ensure(try reopened.excludedMoments().count==2,"lost exclusions on restart")
let review=try reopened.record(.heartbeat,"idle","idle",detail:["trigger":"play_review","reference_event":end])!
try reopened.record(.lifeTick,"idle","idle",parent:review,detail:["reference_event":end])
ensure(try reopened.rows(only:[.lifeTick,.heartbeat]).isEmpty,"later review leaked")
now = reopened.cutoff!
ensure(try reopened.record(.feed,"idle","idle") == nil,"late event after cutoff")
try reopened.setExcluded(id:visibleFeed,excluded:true)
ensure(try reopened.rows(only:[.feed]).isEmpty,"could not exclude after cutoff")
try reopened.setExcluded(id:visibleFeed,excluded:false)
ensure(try reopened.rows(only:[.feed]).count == 1,"could not restore after cutoff")
try db.erase()
ensure(try reader.excludedMoments().isEmpty,"erase kept exclusions")
ensure(try reader.diaries().isEmpty,"erase kept diary")
print("PASS: reversible exclusions and cache, cross-session and late effects, diary consent, pause, cutoff, erase and CSV/JSON privacy")
let empty = try cards(page(day:"2004-04-15"))
precondition(empty.isEmpty)
print("PASS: joined game, actual/missing thought, midnight and returned review date, source lookup, local-day raw exports, invalid dates and cache invalidation")

// A quote crosses from an autonomous pastime into the chat window. Excluding
// the pastime must also hide a reply that arrives later, even after a restart.
do {
    let folder = root.appendingPathComponent("quotes")
    let writer = try Journal(folder:folder,clock:{now})
    try writer.enroll(state:"idle",days:7)
    let earlier = try writer.record(.lifeTick,"idle","idle",detail:["activity":"resting","next_at":"100"])!
    try writer.allowLife(destination:provider)
    try writer.allowDiary(destination:provider)
    let note = try writer.record(.lifeTick,"idle","idle",detail:[
        "activity":"写随手记","next_at":"200","thought":"样例红风筝","note":"样例紫风筝","pastime":"journaling"
    ])!
    let bubble = try writer.record(.bubbleRequested,"idle","idle",parent:note,detail:["line":"样例蓝风筝"])!
    let opened = try writer.record(.chatOpened,"idle","idle",parent:bubble,detail:["surface":"bubble"])!
    let sent = try writer.record(.chatSent,"idle","idle",parent:opened,detail:["surface":"bubble"])!
    let pending = try writer.nextDiaryDraft(destination:provider,manual:true)!
    ensure(pending.signature == note,"diary crossed grant boundary")
    ensure(try writer.savedLifeFields(underCurrentGrant:true)?["next_at"] == "200","missing granted decision")
    try writer.setExcluded(id:sent,excluded:true)
    try writer.setExcluded(id:note,excluded:true)
    let answer = try writer.record(.chatReceived,"idle","idle",parent:sent)!
    let shown = try writer.record(.chatDisplayed,"idle","idle",parent:answer)!
    let fresh = try Journal(folder:folder,clock:{now})
    ensure(try fresh.savedLifeClock()?.next.timeIntervalSince1970 == 100,"excluded decision restored")
    ensure(try fresh.savedLifeFields(underCurrentGrant:true) == nil,"excluded or pre-grant decision sent to model")
    ensure(try !fresh.saveDiary(pending,lines:["fixture"],destination:provider,model:"fixture"),"excluded draft saved")
    ensure(try fresh.nextDiaryDraft(destination:provider,manual:true) == nil,"excluded note entered new draft")
    let view = try Journal(reading:folder)
    let day = try writer.calendarDay(nil).name
    for csv in [false,true] {
        let text = String(decoding:try view.export(csv:csv,on:day),as:UTF8.self)
        ensure(text.contains(earlier) && ![note,bubble,opened,sent,answer,shown,"风筝"].contains(where:text.contains),
               "quoted reply chain leaked or unrelated event dropped")
    }
    try fresh.setExcluded(id:note,excluded:false)
    ensure(try view.savedLifeFields(underCurrentGrant:true)?["note"] == "样例紫风筝","note not restored")
    ensure(try view.rows(only:[.chatSent,.chatReceived,.chatDisplayed]).isEmpty,"child exclusion lost on parent restore")
    try fresh.setExcluded(id:sent,excluded:false)
    ensure(try view.rows(only:[.chatSent,.chatReceived,.chatDisplayed]).count == 3,"quoted thread not restored")
    print("PASS: nested pastime and quoted chat exclusions, late replies, restart, diary and LifeTick grant boundaries")
}
