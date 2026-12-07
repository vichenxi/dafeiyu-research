import AppKit

/// Production menu target, synthetic window-local drag events and the normal
/// AppKit timer. No global mouse movement, account settings or live study data.
@MainActor
func verifyRicePlay(_ companion: Companion) async throws {
    let pet = companion.pet
    let journal = companion.journal
    func check(_ ok: Bool,_ message:String) throws {
        if !ok { throw NSError(domain:"RicePlayProbe",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    func choose(_ title:String) throws {
        let menu = companion.menu()
        guard let item = menu.item(withTitle:title), let selector = item.action else {
            throw NSError(domain:"RicePlayProbe",code:2,userInfo:[NSLocalizedDescriptionKey:title])
        }
        try check(NSApp.sendAction(selector,to:item.target,from:item),"Menu did not dispatch " + title)
    }
    guard let window = pet.panel, let view = pet.contentView, let screen = window.screen?.visibleFrame else { throw Journal.Failure() }
    func fish() -> CGPoint {
        let frame = window.convertToScreen(view.convert(pet.petRect(),to:nil))
        return CGPoint(x:frame.midX,y:frame.midY)
    }
    func mouse(_ type:NSEvent.EventType, _ point:CGPoint, in bowl:RiceBowl) throws {
        guard let contents = bowl.contentView, let event = NSEvent.mouseEvent(with:type,
            location:bowl.convertPoint(fromScreen:point),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
            windowNumber:bowl.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1) else { throw Journal.Failure() }
        switch type {
        case .leftMouseDown: contents.mouseDown(with:event)
        case .leftMouseDragged: contents.mouseDragged(with:event)
        default: contents.mouseUp(with:event)
        }
    }
    func drag(_ bowl:RiceBowl,to point:CGPoint) throws {
        try mouse(.leftMouseDown,bowl.center,in:bowl)
        try mouse(.leftMouseDragged,point,in:bowl)
        try mouse(.leftMouseUp,bowl.center,in:bowl)
    }
    func destination(_ origin:CGPoint) -> CGPoint {
        let sign:CGFloat = origin.x < screen.midX ? 1 : -1
        return CGPoint(x:origin.x + sign*170,y:screen.midY)
    }
    func complete(_ bowl:RiceBowl,steer:Bool) async throws {
        let start = fish()
        let point = destination(start)
        try drag(bowl,to:point)
        try check(fish()==start,"Fish teleported when the bowl moved")
        try check(pet.model.activeClipName=="stroll_run","Run animation did not start")
        var last = start
        var poses = Set<Int>()
        var steered = false
        let until = Date().addingTimeInterval(16)
        while Date()<until && pet.model.activeClipName=="stroll_run" {
            try await Task.sleep(nanoseconds:20_000_000)
            let current = fish()
            if current != last {
                try check(hypot(current.x-last.x,current.y-last.y)<26,"Movement skipped across the screen")
                poses.insert(pet.model.frameIndex)
                last = current
                if steer && !steered && hypot(current.x-start.x,current.y-start.y)>18 {
                    try mouse(.leftMouseDown,bowl.center,in:bowl)
                    try mouse(.leftMouseDragged,CGPoint(x:point.x,y:point.y+20),in:bowl)
                    try mouse(.leftMouseDragged,CGPoint(x:point.x,y:point.y+36),in:bowl)
                    try mouse(.leftMouseUp,bowl.center,in:bowl)
                    steered = true
                }
            }
        }
        try check(!steer || steered,"Mid-chase drag was skipped")
        try check(pet.model.activeClipName=="idle" && hypot(fish().x-start.x,fish().y-start.y)>30,"Chase did not reach and settle")
        try check(hypot(fish().x-bowl.center.x,fish().y-bowl.center.y)<=max(26,pet.petRect().width*0.17)+1.5,"Stopped far from bowl")
        if !pet.reducedMotion { try check(poses.count>=4,"Run cycle did not animate") }
    }

    pet.moveToPet(screen.midX-pet.petRect().width/2,screen.midY-pet.petRect().height/2)
    try choose("陪大肥鱼玩")
    guard let offBowl = pet.riceBowl else { throw Journal.Failure() }
    try completeReady(offBowl)
    try await complete(offBowl,steer:false)
    try choose("结束陪玩")
    try check(try journal.rows().isEmpty,"Unconsented play produced a study row")

    try companion.beginObservation()
    try choose("陪大肥鱼玩")
    guard let bowl = pet.riceBowl else { throw Journal.Failure() }
    try await complete(bowl,steer:true)
    try await complete(bowl,steer:false)
    try choose("结束陪玩")
    let kinds:[Journal.Kind] = [.playStarted,.riceMoved,.chaseStarted,.riceReached,.playEnded]
    let rows = try journal.rows(only:kinds)
    let expected:[Journal.Kind] = [.playStarted,.riceMoved,.chaseStarted,.riceMoved,.riceReached,.riceMoved,.chaseStarted,.riceReached,.playEnded]
    try check(rows.compactMap { $0["event_type"] } == expected.map(\.rawValue),"Gestures/chases missing or duplicated")
    for row in rows {
        let data = Data((row["event_payload"] ?? "").utf8)
        let obj = try JSONSerialization.jsonObject(with:data) as? [String:String] ?? [:]
        try check(Set(obj.keys).isSubset(of:["reason","visible"]),"Position or unexpected game metadata persisted")
    }
    let decisions = try journal.rows(only:[.personaDecision]).filter { $0["event_payload"]?.contains("\"play\"") == true }
    let catches = rows.filter { $0["event_type"] == Journal.Kind.riceReached.rawValue }
    try check(decisions.compactMap { $0["parent_event_id"] } == catches.compactMap { $0["event_id"] },"ALMA did not appraise each catch exactly once")
    for decision in decisions {
        try check(probeSignedChange(try probePayload(decision),increasing:true),"Catching the bowl did not lift mood")
    }

    // All smoke modes inject ChatFixture and an in-memory settings store in main.swift.
    try companion.chat.save(["base":"https://api.deepseek.com","model":"deepseek-flash","enabled":true,
                             "metadata":false,"instruction":"","key":"synthetic-key"])
    let turns = ChatFixture.lifeTurns.count
    func review() async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            companion.reviewLastPlay { continuation.resume(with:$0) }
        }
    }
    let tick = try await review()
    let repeated = try await review()
    guard let record = try journal.rows(matching:tick,only:[.lifeTick]).first,
          let payload = record["event_payload"]?.data(using:.utf8),
          let fields = try JSONSerialization.jsonObject(with:payload) as? [String:String],
          let input = ChatFixture.lifeTurns.last?.last?["content"]?.data(using:.utf8),
          let context = try JSONSerialization.jsonObject(with:input) as? [String:Any] else { throw Journal.Failure() }
    try check(repeated == tick && ChatFixture.lifeTurns.count == turns+1 && (try journal.lifeDestination()) == nil,
              "One-shot review duplicated a request or enabled scheduled uploads")
    try check(fields["source"] == "model" && fields["reference_event"] == rows.last?["event_id"] &&
              context["reviewedPlay"] as? Bool == true && (context["interactions"] as? [String:Int])?["riceReached"] == 2,
              "Model decision did not reference the completed game")
    print("PASS: first-party post-game LifeTick, provider request, real event linkage and duplicate suppression (isolated fixture)")

    func misses() throws -> [[String:String]] {
        try journal.rows(only:[.personaDecision]).filter { try probePayload($0)["input"] == "disappointment" }
    }
    try choose("陪大肥鱼玩")
    try choose("结束陪玩")
    try check(try misses().isEmpty,"Leaving before a chase or after a catch counted as a miss")
    try choose("陪大肥鱼玩")
    guard let missed = pet.riceBowl else { throw Journal.Failure() }
    let from = fish()
    try drag(missed,to:destination(from))
    let startedBy = Date().addingTimeInterval(2)
    while fish() == from && Date() < startedBy { try await Task.sleep(nanoseconds:20_000_000) }
    try check(fish() != from && pet.model.activeClipName == "stroll_run","Miss fixture needs a moving, uncaught bowl")
    try choose("结束陪玩")
    let reactions = try misses()
    guard reactions.count == 1, let decision = reactions.first,
          let trigger = try journal.rows(only:[.behaviorTriggered]).first(where:{ $0["event_id"] == decision["parent_event_id"] }),
          let ended = try journal.rows(only:[.playEnded]).last else { throw Journal.Failure() }
    let emotion = try probePayload(decision)
    try check(trigger["parent_event_id"] == ended["event_id"] && (try probePayload(trigger))["reason"] == "missed_rice" &&
              (try probePayload(ended))["reason"] == "menu" && emotion["emotion"] == "disappointment" &&
              emotion["clip"] == "idle" && probeSignedChange(emotion,increasing:false),
              "Uncaught chase lacked its linked disappointment and mood decrease")

    try choose("陪大肥鱼玩")
    guard let edge = pet.riceBowl else { throw Journal.Failure() }
    try drag(edge,to:CGPoint(x:screen.minX-999,y:screen.maxY+999))
    try check(screen.contains(edge.frame),"Bowl escaped the usable display")
    companion.toggleVisible()
    let parked = fish()
    try await Task.sleep(nanoseconds:250_000_000)
    try check(pet.riceBowl==nil && !edge.isVisible && parked==fish(),"Hide left a chase running")
    try check(try misses().count == 1,"Hiding during a chase created another disappointment")
    companion.toggleVisible()
    try choose("陪大肥鱼玩")
    companion.openChat()
    try check(!companion.riceGameActive,"Chat did not dismiss the bowl")
    companion.chatPanel?.window.close()
    try choose("陪大肥鱼玩")
    companion.sleeping(Notification(name:NSWorkspace.screensDidSleepNotification))
    try check(!companion.riceGameActive,"Display sleep left a bowl running")
    print("PASS: rice menu, consent-off play, real drag delivery, smooth retargeting, repeated catches, ALMA causality, bounds and interruption cleanup")

    func completeReady(_ bowl:RiceBowl) throws {
        try check(bowl.isVisible && bowl.styleMask.contains(.nonactivatingPanel),"Rice panel is not visible and nonactivating")
    }
}
