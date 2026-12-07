import AppKit

/// The fixture advances the invitation schedule independently of animation and ALMA time.
@MainActor
func verifyInvitations(_ companion: Companion, advance: (TimeInterval)->Void) throws {
    let pet = companion.pet
    let journal = companion.journal
    let calendar = Calendar.current
    let yesterday = calendar.date(byAdding:.day,value:-1,to:Date())!
    let morning = calendar.date(bySettingHour:10,minute:30,second:0,of:yesterday)!
    let decline = "这次不陪玩"

    func check(_ condition: Bool, _ message:String) throws {
        guard condition else { throw NSError(domain:"InvitationProbe",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    func hasOffer() -> Bool { companion.menu().item(withTitle:decline) != nil }
    func select(_ title: String) throws {
        guard let item = companion.menu().item(withTitle:title), let action = item.action else {
            throw NSError(domain:"InvitationProbe",code:2,userInfo:[NSLocalizedDescriptionKey:title])
        }
        try check(NSApp.sendAction(action,to:item.target,from:item),"Menu did not dispatch " + title)
    }
    func pulseAtRest() {
        // Only the native heartbeat can issue invitations; skip the wall-clock wait for previous clips.
        if pet.model.activeClipName != "idle" { pet.apply(["kind":"play","clip":"idle","loop":true]) }
        companion.heartbeat(at:morning)
    }
    func decisions(_ input:String) throws -> [[String:String]] {
        try journal.rows(only:[.personaDecision]).filter { try probePayload($0)["input"] == input }
    }
    func issue() throws -> String {
        let count = try decisions("dependency").count
        advance(7201)
        pulseAtRest()
        let issued = try decisions("dependency")
        try check(issued.count == count+1 && hasOffer() && pet.model.activeClipName == "dependency" &&
                  pet.currentCard()?.title == "陪我玩嘛","Scheduled invitation did not appear")
        guard let latest = issued.last, let id = latest["event_id"],
              let trigger = try journal.rows(only:[.behaviorTriggered]).first(where:{ $0["event_id"] == latest["parent_event_id"] }) else { throw Journal.Failure() }
        try check(try probePayload(trigger)["reason"] == "invitation_due","Missing scheduled reason")
        return id
    }
    func drag() {
        pet.beginPress()
        pet.beginDrag()
        pet.updateDrag()
        pet.endDrag()
    }
    func result(_ input:String, _ reason:String, emotion:String, clip:String, increasing:Bool,
                source:Journal.Kind) throws -> [String:String] {
        guard let decision = try journal.rows(only:[.personaDecision]).last,
              let trigger = try journal.rows(only:[.behaviorTriggered]).first(where:{ $0["event_id"] == decision["parent_event_id"] }),
              let gesture = try journal.rows(only:[source]).first(where:{ $0["event_id"] == trigger["parent_event_id"] }) else {
            throw NSError(domain:"InvitationProbe",code:3,userInfo:[NSLocalizedDescriptionKey:"Missing journal chain for " + input])
        }
        let fields = try probePayload(decision)
        try check(fields["input"] == input && fields["emotion"] == emotion && fields["clip"] == clip &&
                  pet.model.activeClipName == clip && probeSignedChange(fields,increasing:increasing) &&
                  (try probePayload(trigger))["reason"] == reason,"Wrong pose, emotion or signed change for " + input)
        return try probePayload(gesture)
    }
    try companion.beginObservation()
    pulseAtRest()
    try check(!hasOffer() && (try decisions("dependency")).isEmpty,"Invited on first launch before cooldown")

    let first = try issue()
    try select(decline)
    let refusal = try result("declinedPlay","declined_play",emotion:"disappointment",clip:"idle",increasing:false,source:.playInvitationReply)
    try check(!hasOffer() && refusal["result"] == "declined" && refusal["invitation_event"] == first,"Menu refusal lost its invitation")
    drag()
    _ = try result("dragDistress","drag_distress",emotion:"disappointment",clip:"idle",increasing:false,source:.dragRelease)
    companion.feed()
    drag()
    _ = try result("dragExcitement","drag_excitement",emotion:"joy",clip:"click_happy",increasing:true,source:.dragRelease)

    // Just-fed positive trend is still live when the invitation comes due on the independent schedule.
    let movedAway = try issue()
    drag()
    let ignored = try result("ignoredPlay","ignored_play",emotion:"disappointment",clip:"idle",increasing:false,source:.dragRelease)
    try check(!hasOffer() && ignored["invitation_event"] == movedAway,"Dragging away did not resolve the invitation")

    let accepted = try issue()
    try select("陪大肥鱼玩")
    guard let game = try journal.rows(only:[.playStarted]).last else { throw Journal.Failure() }
    let started = try probePayload(game)
    try check(companion.riceGameActive && !hasOffer() && started["invitation"] == "accepted" &&
              started["invitation_event"] == accepted,"Rice game did not accept its pending invitation")
    try select("结束陪玩")

    let expired = try issue()
    advance(119)
    pulseAtRest()
    try check(hasOffer() && (try decisions("unansweredPlay")).isEmpty,"Response window expired before two minutes")
    advance(1)
    pulseAtRest()
    let silence = try result("unansweredPlay","unanswered_play",emotion:"disappointment",clip:"idle",increasing:false,source:.playInvitationReply)
    try check(!hasOffer() && silence["result"] == "unanswered" && silence["invitation_event"] == expired,"Timeout lost its invitation")
    pulseAtRest()
    try check(try decisions("unansweredPlay").count == 1,"One timeout created more than one reaction")

    _ = try issue()
    companion.toggleVisible()
    advance(121)
    companion.toggleVisible()
    pulseAtRest()
    try check(!hasOffer() && (try decisions("unansweredPlay")).count == 1 &&
              (try decisions("ignoredPlay")).count == 1 && (try decisions("declinedPlay")).count == 1,
              "Hiding a pending invitation created an emotional response")
    print("PASS: native scheduled invitation, explicit refusal, trend amplification, drag-away precedence, bowl acceptance, two-minute expiry and hide cancellation")
}
