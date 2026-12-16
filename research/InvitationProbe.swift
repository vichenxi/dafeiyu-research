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
    func issue(draw:Bool = true) throws -> String {
        let count = try decisions("dependency").count
        advance(7201)
        pulseAtRest()
        let issued = try decisions("dependency")
        try check(issued.count == count+1 && hasOffer() && pet.model.activeClipName == "dependency" &&
                  pet.currentCard()?.title == "陪我玩嘛","Scheduled invitation did not appear")
        guard let latest = issued.last, let id = latest["event_id"],
              let trigger = try journal.rows(only:[.behaviorTriggered]).first(where:{ $0["event_id"] == latest["parent_event_id"] }) else { throw Journal.Failure() }
        try check(try probePayload(trigger)["reason"] == "invitation_due","Missing scheduled reason")
        if draw {
            pet.contentView?.display()
            pet.contentView?.display()
            let shows = try journal.rows(only:[.playInvitationShown]).filter { $0["parent_event_id"] == id }
            try check(shows.count == 1 && (try probePayload(shows[0]))["surface"] == "bubble","Missing or repeated invitation display")
        }
        return id
    }
    // Send real view events, replacing only the blocking system menu loop.
    func clickOffer(_ choice: InvitationOverlay.Choice?, badge: Bool) throws {
        guard let view = pet.contentView, let window = view.window,
              let offer = view.invitation as? InvitationOverlay, let rect = offer.target else {
            throw NSError(domain:"InvitationProbe",code:4,userInfo:[NSLocalizedDescriptionKey:"Missing clickable offer"])
        }
        view.display()
        let point = NSPoint(x:rect.midX,y:rect.midY)
        try check(offer.isSpeech != badge && pet.isInteractive(at:point) &&
                  (badge ? rect.width < 90 : rect == pet.bubbleRect()),"Wrong reply target")
        let prior = try journal.rows(only:[.touch,.pressBegan]).count
        let location = view.convert(point,to:nil)
        func input(_ type:NSEvent.EventType) throws -> NSEvent {
            guard let event = NSEvent.mouseEvent(with:type,location:location,modifierFlags:[],
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,
                context:nil,eventNumber:1,clickCount:1,pressure:1) else { throw Journal.Failure() }
            return event
        }
        var shown = false
        offer.present = { menu,_,_ in
            guard menu.items.map(\.title) == ["带你飞","陪你玩","聊聊","稍后"] else { return }
            shown = true
            if let choice {
                guard let item = menu.item(withTitle:choice.rawValue), let action = item.action else { shown = false; return }
                shown = NSApp.sendAction(action,to:item.target,from:item)
            }
        }
        view.mouseDown(with:try input(.leftMouseDown))
        view.mouseUp(with:try input(.leftMouseUp))
        let after = try journal.rows(only:[.touch,.pressBegan]).count
        try check(shown && (choice == .fly || prior == after),"Invitation click skipped menu or reached pet")
        guard let last = try journal.rows(only:[.menuOpened]).last else { throw Journal.Failure() }
        try check(try probePayload(last)["surface"] == (badge ? "invitation_badge" : "invitation_bubble"),
                  "Missing invitation click source")
    }
    func drag(_ gesture: PetDragPath.Gesture) throws {
        guard let panel = pet.panel, let frame = panel.screen?.visibleFrame else { throw Journal.Failure() }
        let rect = pet.petRect()
        let start = CGPoint(x:frame.midX - rect.width / 2, y:frame.midY - rect.height / 2)
        pet.moveToPet(start.x, start.y)
        pet.beginPress()
        pet.beginDrag()
        let origin = panel.frame.origin
        func move(_ dx: CGFloat, _ dy: CGFloat) {
            panel.setFrameOrigin(CGPoint(x:origin.x + dx,y:origin.y + dy))
            pet.updateDrag()
        }
        switch gesture {
        case .cornerPull: move(frame.minX + 12 - start.x, frame.minY + 12 - start.y)
        case .reposition: move(16, 0)
        case .circlePlay:
            for i in 1...40 {
                let angle = 2 * CGFloat.pi * CGFloat(i) / 40
                move(80 * (cos(angle) - 1), 80 * sin(angle))
                if i == 30 { try check(pet.model.activeClipName == "circle_flight","Missing in-flight stroke") }
            }
        }
        pet.endDrag()
        guard let release = try journal.rows(only:[.dragRelease]).last else { throw Journal.Failure() }
        let fields = try probePayload(release)
        try check(fields["gesture"] == gesture.rawValue && fields["duration_ms"] != nil,
                  "Wrong physical drag classification or missing duration")
        try check(Set(fields.keys).isSubset(of:["duration_ms","gesture","circles","invitation","invitation_event","visible"]),
                  "Unexpected drag telemetry")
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
    try clickOffer(nil,badge:false)
    try check(hasOffer(),"Closing the reply menu consumed an invitation")
    try select(decline)
    let refusal = try result("declinedPlay","declined_play",emotion:"disappointment",clip:"idle",increasing:false,source:.playInvitationReply)
    try check(!hasOffer() && refusal["result"] == "declined" && refusal["invitation_event"] == first,"Menu refusal lost its invitation")
    try drag(.cornerPull)
    _ = try result("dragDistress","drag_distress",emotion:"disappointment",clip:"idle",increasing:false,source:.dragRelease)
    companion.feed()
    try drag(.cornerPull)
    _ = try result("dragExcitement","drag_excitement",emotion:"joy",clip:"click_happy",increasing:true,source:.dragRelease)

    let circleOffer = try issue()
    try drag(.reposition)
    try check(hasOffer() && pet.model.activeClipName == "dragging_release","A nudge consumed the pending invitation")
    try drag(.circlePlay)
    let flight = try result("play","circle_play",emotion:"joy",clip:"dizzy",increasing:true,source:.dragRelease)
    try check(!hasOffer() && flight["circles"] == "1" && flight["invitation"] == "accepted" &&
              flight["invitation_event"] == circleOffer,"Circle did not accept the invitation")

    // Positive trend is still live when the invitation comes due on the independent schedule.
    let movedAway = try issue()
    try drag(.cornerPull)
    let ignored = try result("ignoredPlay","ignored_play",emotion:"disappointment",clip:"idle",increasing:false,source:.dragRelease)
    try check(!hasOffer() && ignored["invitation_event"] == movedAway && ignored["invitation"] == "moved_away",
              "Dragging to a corner did not resolve the invitation")

    let accepted = try issue()
    try clickOffer(.bowl,badge:false)
    guard let game = try journal.rows(only:[.playStarted]).last else { throw Journal.Failure() }
    let started = try probePayload(game)
    try check(companion.riceGameActive && !hasOffer() && started["invitation"] == "accepted" &&
              started["invitation_event"] == accepted,"Rice game did not accept its pending invitation")
    try select("结束陪玩")

    let expired = try issue()
    pet.dismissCharacterLine()
    advance(119)
    try clickOffer(nil,badge:true)
    pulseAtRest()
    try check(hasOffer() && (try decisions("unansweredPlay")).isEmpty,"Response window expired before two minutes")
    advance(1)
    try check(pet.contentView?.invitation?.target == nil,"Badge remained clickable at cutoff")
    pulseAtRest()
    let silence = try result("unansweredPlay","unanswered_play",emotion:"disappointment",clip:"idle",increasing:false,source:.playInvitationReply)
    try check(!hasOffer() && silence["result"] == "unanswered" && silence["invitation_event"] == expired,"Timeout lost its invitation")
    pulseAtRest()
    try check(try decisions("unansweredPlay").count == 1,"One timeout created more than one reaction")

    let hidden = try issue()
    companion.toggleVisible()
    let stopped = try probePayload(journal.rows(only:[.playInvitationReply]).last!)
    try check(stopped["invitation_event"] == hidden && stopped["result"] == "interrupted" && stopped["reason"] == "hidden",
              "Missing hide interruption")
    advance(121)
    companion.toggleVisible()
    pulseAtRest()
    try check(!hasOffer() && (try decisions("unansweredPlay")).count == 1 &&
              (try decisions("ignoredPlay")).count == 1 && (try decisions("declinedPlay")).count == 1,
              "Hiding a pending invitation created an emotional response")
    let unseen = try issue(draw:false)
    pet.dismissCharacterLine()
    advance(121)
    pulseAtRest()
    let notShown = try probePayload(journal.rows(only:[.playInvitationReply]).last!)
    try check(notShown["invitation_event"] == unseen && notShown["result"] == "not_shown" &&
              (try decisions("unansweredPlay")).count == 1,"Undrawn invitation counted as unanswered")
    let deferred = try issue(draw:false)
    pet.dismissCharacterLine()
    let before = try journal.rows(only:[.personaDecision]).count
    try clickOffer(.later,badge:true)
    let badge = try journal.rows(only:[.playInvitationShown]).filter { $0["parent_event_id"] == deferred }
    try check(badge.count == 1 && (try probePayload(badge[0]))["surface"] == "badge","Badge-only invitation display lost")
    guard let last = try journal.rows(only:[.playInvitationReply]).last else { throw Journal.Failure() }
    let answer = try probePayload(last)
    try check(!hasOffer() && pet.contentView?.invitation == nil && answer["result"] == "later" &&
              answer["invitation_event"] == deferred && (try journal.rows(only:[.personaDecision])).count == before,
              "Later did not close the reply window neutrally")
    advance(121)
    pulseAtRest()
    try check(try decisions("unansweredPlay").count == 1,"Deferral triggered disappointment")
    guard let panel = pet.panel, let view = pet.contentView, let frame = panel.screen?.visibleFrame else { throw Journal.Failure() }
    _ = try issue()
    let original = panel.frame.origin
    try clickOffer(.fly,badge:false)
    try check(pet.carrying && pet.dragging && hasOffer(),"Flight invitation did not start pickup")
    guard let esc = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,
                                     context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53) else { throw Journal.Failure() }
    panel.sendEvent(esc)
    try check(!pet.carrying && !pet.dragging && abs(panel.frame.minX-original.x)<1.1 &&
              abs(panel.frame.minY-original.y)<1.1 && hasOffer(),"Escape did not return the fish or lost the invitation")
    let start = CGPoint(x:frame.midX+92,y:frame.midY)
    pet.pickUp(at:start)
    for i in 1...80 {
        let a = 4 * CGFloat.pi * CGFloat(i) / 80
        pet.slidePickup(to:CGPoint(x:frame.midX + 92*cos(a),y:frame.midY+92*sin(a)))
    }
    try check(pet.model.activeClipName == "circle_flight","Tap flight did not animate")
    pet.placePickup(at:start)
    try check(!pet.dragging && !hasOffer() && pet.model.activeClipName == "dizzy","Dizzy landing did not appear")
    let summary = try probePayload(journal.rows(only:[.dragRelease]).last!)
    try check(summary["circles"] == "2" && summary["invitation"] == "accepted","Flight lap count or attribution")
    RunLoop.current.run(until:Date().addingTimeInterval(3.6))
    try check(pet.model.activeClipName == "idle","Dizzy animation did not recover")
    try select("触控板轻点拿起模式")
    func tapBody() throws {
        let point = view.convert(NSPoint(x:pet.petRect().midX,y:pet.petRect().midY),to:nil)
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:panel.windowNumber,
                                             context:nil,eventNumber:2,clickCount:1,pressure:1) else { throw Journal.Failure() }
            if type == .leftMouseDown { view.mouseDown(with:e) } else { view.mouseUp(with:e) }
        }
    }
    let touches = try journal.rows(only:[.touch]).count
    try tapBody()
    try check(pet.carrying,"Tap did not lift")
    try tapBody()
    try check(!pet.carrying && !pet.dragging && (try journal.rows(only:[.touch])).count == touches,"Tap drop leaked a touch")
    try select("触控板轻点拿起模式")
    _ = try issue()
    pet.dismissCharacterLine()
    let requests = ChatFixture.requests
    try clickOffer(.chat,badge:true)
    try check(!hasOffer() && companion.chatPanel?.window.isVisible == true && companion.chat.quote?.text == "陪我玩嘛" &&
              companion.chat.lines.isEmpty && ChatFixture.requests == requests,"Invitation lost chat context or sent a message")
    companion.chatPanel?.window.close()
    try check(companion.chat.quote == nil,"Close retained an invitation quote")
    let unfinished = try issue()
    try clickOffer(.fly,badge:false)
    pet.cancelPickup()
    advance(121)
    pulseAtRest()
    let stoppedFlight = try probePayload(journal.rows(only:[.playInvitationReply]).last!)
    try check(stoppedFlight["invitation_event"] == unfinished && stoppedFlight["reason"] == "unfinished_flight" &&
              (try decisions("unansweredPlay")).count == 1,"Attempted flight classified as ignored")
    print("PASS: invitation first draw, badge-only presentation, hidden, undrawn and incomplete flight attribution")
    print("PASS: invitation chat kept original speech after badge transition and cleared on close")
    print("PASS: tap pickup, cancellation via Esc, two laps, invitation acceptance, dizzy recovery and touch isolation")
    print("PASS: invitation bubble, small badge, menu dismissal, separate hit target, neutral deferral and expiry")
    print("PASS: native scheduled invitation, explicit refusal, trend amplification, neutral nudge, circle play, corner pull, bowl acceptance, two-minute expiry and hide cancellation")
}
