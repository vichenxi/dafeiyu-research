import Foundation

// Dates, dialogue and numeric inputs below are invented test fixtures.
typealias Row = [String:String]

func row(_ n: Int, _ kind: String, parent: Int? = nil, session: String = "s", owner: String = "one",
         clip: String = "idle", _ fields: [String:String] = [:]) -> Row {
    ["sequence_no":String(n),"event_id":"e\(n)","parent_event_id":parent.map { "e\($0)" } ?? "",
     "session_id":session,"participant_id":owner,"event_type":kind,"timestamp":String(format:"2004-04-15T07:20:%02d.000Z",n),
     "agent_state_after":clip,"event_payload":String(decoding:try! JSONEncoder().encode(fields),as:UTF8.self)]
}

let logs = [
    row(1,"heartbeat"),row(2,"animationPass"),row(3,"playStarted"),
    row(4,"riceMoved",parent:3),row(5,"chaseStarted",parent:4),row(6,"riceReached",parent:5),
    row(7,"personaDecision",parent:6,["input":"play","emotion":"joy","mood_after":"exuberant","prior_strength":"0.25","strength":"0.75"]),
    row(8,"playEnded",parent:3),
    row(9,"lifeTick",session:"next",["reference_event":"e8","source":"model","thought":"样例甲：纸月亮滚过了方格。","action":"在方格中央摇一次尾巴。","emotion":"hope","prior_strength":"0.0","active_strength":"0.44"]),
    row(10,"lifeTick",session:"next",owner:"two",["reference_event":"e8","source":"model","thought":"样例乙：蓝方块在发光。","activity":"数方格"]),
    row(11,"riceMoved",parent:3,session:"different"),row(12,"personaDecision",parent:11,["input":"play","emotion":"anger"])
]
let moments = MomentProjector.project(logs.reversed())
precondition(moments.count==2)
let play = moments[1]
precondition(play.title == "一起追饭碗" && play.thought == "样例甲：纸月亮滚过了方格。" && play.behavior.contains("拖动了 1 次") && play.behavior.contains("追到了 1 次"))
precondition(play.emotion=="喜悦" && play.mood=="雀跃" && play.before=="0.250" && play.after=="0.750")
precondition(play.reviewEmotion=="期待" && play.reviewBefore=="0.000" && play.reviewAfter=="0.440" && play.thoughtTimestamp == logs[8]["timestamp"])
precondition(Set(play.sourceIDs) == Set((3...9).map { "e\($0)" }))
precondition(moments[0].id=="e10" && moments[0].thought != play.thought)

let gestures = [
    row(1,"touch",["region":"head_pat"]),row(2,"behaviorTriggered",parent:1,["clip":"angry"]),
    row(3,"personaDecision",parent:2,["input":"anger","emotion":"anger","mood":"anxious","strength":"0.8"]),
    row(4,"animationStarted",parent:3,clip:"angry"),row(5,"animationDrawn",parent:4,clip:"angry"),
    row(6,"bubbleRequested",parent:3,["line":"样例丙：收起小旗。"]),row(7,"bubbleDrawn",parent:6),
    row(8,"bubbleRequested",parent:3,["line":"样例丁：小旗升起。"]),
    row(9,"stroll"),row(10,"personaDecision",parent:9,["input":"stroll","emotion":"joy"]),
    row(11,"walkStarted",parent:10),row(12,"walkEnded",parent:11),row(13,"animationInterrupted",parent:11),
    row(14,"heartbeat"),row(15,"behaviorTriggered",parent:14,["reason":"mealtime_lunch","clip":"meal_rice"]),
    row(16,"personaDecision",parent:15,["emotion":"satisfaction","clip":"meal_rice"]),
    row(17,"animationStarted",parent:16),row(18,"animationEnded",parent:17),row(19,"mealFinished",parent:18)
]
let cards = MomentProjector.project(gestures)
precondition(cards.map(\.id) == ["e15","e9","e1"])
precondition(cards[0].behavior.contains("吃了一口饭") && cards[0].emotion=="满足")
precondition(cards[1].behavior.contains("走完") && cards[1].thought == nil)
precondition(cards[2].behavior.contains("叉着腰") && cards[2].emotion=="生气" && cards[2].speech=="样例丙：收起小旗。" && cards[2].thought==nil)
let older = MomentProjector.project([row(1,"lifeTick",["activity":"dreaming","emotion":"relief"]),row(2,"chatSent",["content":"聊天正文不应在摘要出现"]),row(3,"chatFailed",parent:2)])
precondition(older.map(\.title)==["聊了几句","做梦"] && older.allSatisfy { $0.thought == nil })
precondition(!String(decoding:try! JSONEncoder().encode(older),as:UTF8.self).contains("聊天正文"))
precondition(MomentProjector.project([row(1,"heartbeat"),row(2,"animationPass"),row(3,"animationDrawn"),row(4,"menuOpened")]).isEmpty)
let unreviewedGame = [
    row(1,"playStarted"),row(2,"riceMoved",parent:1),row(3,"chaseStarted",parent:2),
    row(4,"riceMoved",parent:1),row(5,"riceReached",parent:3),
    row(6,"personaDecision",parent:5,["input":"play","emotion":"joy","mood_after":"exuberant",
                                      "prior_strength":"0.31234","strength":"0.68766"]),
    row(7,"riceMoved",parent:1),row(8,"chaseStarted",parent:7),row(9,"playEnded",parent:1),
    row(10,"heartbeat",["trigger":"play_review","reference_event":"e9"])
]
let unreviewedGameCards = MomentProjector.project(unreviewedGame.filter { MomentProjector.eventKinds.contains($0["event_type"]!) })
precondition(unreviewedGameCards.count == 1 && unreviewedGameCards[0].behavior.contains("拖动了 3 次") && unreviewedGameCards[0].behavior.contains("追了 2 次"))
precondition(unreviewedGameCards[0].before == "0.312" && unreviewedGameCards[0].after == "0.688" && unreviewedGameCards[0].thought == nil)
precondition(unreviewedGameCards[0].valenceBefore == nil && unreviewedGameCards[0].valenceAfter == nil)
let missed = [
    row(1,"playStarted"),row(2,"riceMoved",parent:1),row(3,"chaseStarted",parent:2),
    row(4,"playEnded",parent:1),row(5,"behaviorTriggered",parent:4,["reason":"missed_rice","clip":"idle"]),
    row(6,"personaDecision",parent:5,["input":"disappointment","emotion":"disappointment","prior_strength":"0","strength":"0.6",
                                      "valence_before":"0","valence_after":"-0.60"]),
    row(7,"lifeTick",["reference_event":"e4","emotion":"hope","prior_strength":"0.12","active_strength":"0.23",
                      "valence_before":"-0.2","valence_after":"0.1"])
]
let missedCards = MomentProjector.project(missed)
precondition(missedCards.count == 1 && missedCards[0].behavior.contains("没有追到") && missedCards[0].emotion == "失落")
precondition(missedCards[0].valenceBefore == 0 && missedCards[0].valenceAfter == -0.6)
precondition(missedCards[0].after == "0.600" && missedCards[0].reviewValenceBefore == -0.2 && missedCards[0].reviewValenceAfter == 0.1)
let startled = MomentProjector.project([
    row(1,"drag"),row(2,"dragRelease",parent:1),row(3,"behaviorTriggered",parent:2,["reason":"repeat_drag"]),
    row(4,"personaDecision",parent:3,["input":"fear","emotion":"fear","valence_before":"+1","valence_after":"-1"])])
precondition(startled.count == 1 && startled[0].emotion == "害怕" && startled[0].valenceBefore == 1 && startled[0].valenceAfter == -1)
let invalid = MomentProjector.project([row(1,"lifeTick",["emotion":"irritation","valence_before":"nan","valence_after":"-1.01"])])
precondition(invalid[0].emotion == "烦躁" && invalid[0].valenceBefore == nil && invalid[0].valenceAfter == nil)

let invite = [
    row(1,"drag"),row(2,"dragRelease",parent:1),
    row(3,"behaviorTriggered",parent:2,["reason":"pet_approached_pointer","clip":"dependency"]),
    row(4,"personaDecision",parent:3,["input":"dependency","emotion":"dependency","valence_before":"0.12","valence_after":"0.17"]),
    row(5,"bubbleRequested",parent:4,["line":"样例戊：来玩纸风车吗？"]),row(6,"bubbleDrawn",parent:5),
    row(7,"playInvitationReply",parent:3,["invitation_event":"e3","result":"declined"]),
    row(8,"behaviorTriggered",parent:7,["reason":"declined_play","clip":"idle"]),
    row(9,"personaDecision",parent:8,["emotion":"disappointment","valence_before":"0.17","valence_after":"-0.24"]),
    row(10,"behaviorTriggered",["reason":"invitation_due","clip":"dependency"]),
    row(11,"playInvitationReply",["invitation_event":"e10","result":"unanswered"]),
    row(12,"personaDecision",parent:11,["emotion":"disappointment","valence_before":"0.08","valence_after":"-0.03"])
]
let replies = MomentProjector.project(invite)
let neutralReplies = MomentProjector.project([
    row(13,"playInvitationReply",["invitation_event":"e10","result":"later"]),
    row(14,"playInvitationReply",["invitation_event":"e10","result":"chat"])
])
precondition(neutralReplies.map(\.title) == ["回应邀请，打开聊天","稍后再玩"])
precondition(neutralReplies.allSatisfy { $0.emotion == nil && $0.valenceAfter == nil })
precondition(replies.map(\.id) == ["e11","e10","e7","e3","e1"])
precondition(replies[3].title.contains("邀请") && replies[3].behavior.contains("鼠标旁") && replies[3].speech == "样例戊：来玩纸风车吗？")
precondition(replies[3].valenceBefore == 0.12 && replies[3].valenceAfter == 0.17)
precondition(replies[2].title.contains("婉拒") && replies[2].sourceIDs == ["e7","e8","e9"])
precondition(replies[2].emotion == "失落" && replies[2].valenceBefore == 0.17 && replies[2].valenceAfter == -0.24)
precondition(replies[1].title.contains("邀请") && !replies[1].behavior.contains("鼠标旁") && replies[1].speech == nil)
precondition(replies[0].title.contains("未获回应") && replies[0].valenceBefore == 0.08 && replies[0].valenceAfter == -0.03)
precondition(replies[3].invitationStatus == "已展示气泡" && replies[1].invitationStatus == "未确认展示")
let interruptedOffers = MomentProjector.project([
    row(1,"behaviorTriggered",["reason":"invitation_due","clip":"dependency"]),
    row(2,"personaDecision",parent:1,["input":"dependency"]),
    row(3,"playInvitationShown",parent:2,["surface":"badge"]),
    row(4,"playInvitationReply",["result":"interrupted","invitation_event":"e2","reason":"hidden"]),
    row(5,"playInvitationReply",["result":"not_shown","reason":"unavailable"])
])
precondition(interruptedOffers.compactMap(\.invitationStatus) == ["未确认展示","中断","已展示回应按钮"])
precondition(interruptedOffers[1].behavior.contains("收起") && interruptedOffers[1].valenceAfter == nil)

let accepted = MomentProjector.project([
    row(1,"playStarted",["invitation":"accepted","valence_before":"0.08","valence_after":"0.18"]),
    row(2,"playEnded",parent:1)
])
precondition(accepted[0].behavior.contains("答应了她的陪玩邀请") && accepted[0].valenceAfter == 0.18)
precondition(!unreviewedGameCards[0].behavior.contains("答应"))

for (reason,emotion,label,title,before,after,clip) in [
    ("ignored_play","disappointment","失落","邀约后被挪开",0.05,-0.12,"idle"),
    ("drag_excitement","joy","喜悦","越玩越起劲",0.12,0.28,"click_happy"),
    ("drag_distress","fear","害怕","被挪动时有点难受",-0.24,-0.36,"startled")
] {
    let events = [row(1,"drag"),row(2,"personaDecision",parent:1,["emotion":"surprise"]),
                  row(3,"dragRelease",parent:1),row(4,"behaviorTriggered",parent:3,["reason":reason]),
                  row(5,"personaDecision",parent:4,["emotion":emotion,"valence_before":String(before),"valence_after":String(after),"clip":clip]),
                  row(6,"animationDrawn",parent:5,clip:clip)]
    let cards = MomentProjector.project(events)
    precondition(cards.count == 1 && cards[0].title == title && cards[0].emotion == label)
    precondition(cards[0].sourceIDs.count == 6 && cards[0].valenceBefore == before && cards[0].valenceAfter == after)
    if reason == "drag_distress" { precondition(cards[0].behavior.contains("吓得抖了一下")) }
}
print("PASS: invitations, replies, contextual drags, linked games and reflections, recorded ALMA, speech, privacy and legacy events")

for (gesture, title) in [("circle_play","一起转圈飞行"),("corner_pull","被拉到角落"),("reposition","挪个位置")] {
    let batch = [row(1,"drag"),row(2,"dragRelease",parent:1,["gesture":gesture,"circles":"2"])]
    let result = MomentProjector.project(batch)
    precondition(result.count == 1 && result.first?.title == title)
    if gesture == "circle_play" { precondition(result.first?.behavior.contains("2 圈") == true) }
}
print("PASS: distinguish circle play, corner pull and reposition in the timeline")

// Repeated legs of one excursion should remain one readable, searchable story.
let roamingStart = [row(1,"stroll"), row(2,"personaDecision",parent:1,["emotion":"joy"])]
func leg(_ seq:Int, _ route:String, mode:String, completed:Bool = false, interrupted:Bool = false, more:Bool = false) -> [Row] {
    var result = [row(seq,"walkStarted",parent:2,["mode":mode,"route":route])]
    if completed || interrupted {
        result.append(row(seq+1,interrupted ? "walkInterrupted" : "walkEnded",parent:seq,
                          ["mode":mode,"route":route,"continues":more ? "yes" : "no"]))
    }
    return result
}
let ordinary = MomentProjector.project(roamingStart+leg(3,"bottom",mode:"bottom",completed:true))
precondition(ordinary.count == 1 && ordinary[0].title.contains("沿屏幕下沿") && ordinary[0].behavior.contains("走完"))
let settling = MomentProjector.project(roamingStart+leg(3,"settle",mode:"bottom",completed:true))
precondition(settling[0].behavior.contains("走到了屏幕下沿"))
let running = roamingStart+leg(3,"explore",mode:"excursion",completed:true,more:true)
let moving = MomentProjector.project(running)
precondition(moving[0].title.contains("全屏") && !moving[0].behavior.contains("回到了"))
let returning = MomentProjector.project(running+leg(5,"return",mode:"excursion"))
precondition(returning[0].behavior.contains("正往") && !returning[0].behavior.contains("回到了"))
let interrupted = MomentProjector.project(running+leg(5,"return",mode:"excursion",interrupted:true))
precondition(interrupted[0].behavior.contains("途中停") && !interrupted[0].behavior.contains("回到了"))
let arrived = MomentProjector.project(running+leg(5,"return",mode:"excursion",completed:true))
precondition(arrived.count == 1 && arrived[0].behavior.contains("回到了屏幕下沿") && arrived[0].emotion == "喜悦")
precondition(arrived[0].sourceIDs.count == 6)
let oldReturn = MomentProjector.project(roamingStart+[row(3,"walkStarted",parent:2,["route":"return"]),row(4,"walkEnded",parent:3)])
precondition(!oldReturn[0].behavior.contains("下沿") && oldReturn[0].title == "在桌面散步")
let noMovement = MomentProjector.project(roamingStart+[row(3,"walkSkipped",parent:2,["mode":"excursion","route":"return"])])
precondition(noMovement[0].behavior.contains("没迈开步"))
print("PASS: horizontal walks, settling, single multi-leg excursion including interruption and return, legacy history")
