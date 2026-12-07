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
try db.erase()
let empty = try cards(page(day:"2004-04-15"))
precondition(empty.isEmpty)
print("PASS: joined game, actual/missing thought, midnight and returned review date, source lookup, local-day raw exports, invalid dates and cache invalidation")
