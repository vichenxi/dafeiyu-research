import AppKit

/// Resolve decisions from their persisted payload so the smoke checks use what the dashboard receives.
func probePayload(_ row: [String:String]) throws -> [String:String] {
    guard let data = row["event_payload"]?.data(using:.utf8),
          let fields = try JSONSerialization.jsonObject(with:data) as? [String:String] else { throw Journal.Failure() }
    return fields
}

func probeSignedChange(_ fields: [String:String], increasing: Bool) -> Bool {
    guard let before = fields["valence_before"].flatMap(Double.init), let after = fields["valence_after"].flatMap(Double.init),
          (-1...1).contains(before), (-1...1).contains(after) else { return false }
    return increasing ? after > before : after < before
}

/// Isolated end-to-end checks for the actual controller, frame callbacks, bubble and journal.
@MainActor
func verifyBehaviors(_ companion: Companion) throws {
    let pet = companion.pet
    let journal = companion.journal
    func check(_ ok: Bool, _ message: String) throws {
        guard ok else { throw NSError(domain:"FishBehaviorTest",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    func pose(_ expected: String) throws {
        try check(pet.model.activeClipName == expected,"Expected " + expected + " but saw " + pet.model.activeClipName)
        pet.contentView?.display()
    }
    func end(_ clip: String) throws {
        try pose(clip)
        let model = pet.model
        let ended = model.advance(elapsedMs:model.activeClip.frameMs * model.activeClip.frames.count)
        try check(ended == clip && model.held,"Missing one-shot clip end")
        companion.receive(["kind":"pass","clip":clip])
    }
    func taps(_ n: Int) {
        let rect = pet.petRect()
        for _ in 0..<n {
            companion.receive(["kind":"input","type":"press"])
            pet.handleClick(at:NSPoint(x:rect.midX,y:rect.minY + 0.25*rect.height),clickCount:1)
        }
    }

    try companion.beginObservation()
    try journal.allowDiary(destination:"https://fixture.invalid")
    func checkReaction(input:String, emotion:String, clip:String, reason:String, source:Journal.Kind) throws {
        let rows = try journal.rows()
        let decisions = try rows.filter {
            guard $0["event_type"] == Journal.Kind.personaDecision.rawValue else { return false }
            return try probePayload($0)["input"] == input
        }
        guard decisions.count == 1, let decision = decisions.first,
              let trigger = rows.first(where:{ $0["event_id"] == decision["parent_event_id"] }),
              let gesture = rows.first(where:{ $0["event_id"] == trigger["parent_event_id"] }) else {
            throw NSError(domain:"FishBehaviorTest",code:2,userInfo:[NSLocalizedDescriptionKey:"Missing single linked decision for " + input])
        }
        let fields = try probePayload(decision)
        try check(gesture["event_type"] == source.rawValue && trigger["event_type"] == Journal.Kind.behaviorTriggered.rawValue &&
                  (try probePayload(trigger))["reason"] == reason, "Wrong gesture behind " + input)
        try check(fields["emotion"] == emotion && fields["clip"] == clip && probeSignedChange(fields,increasing:false),
                  "Missing negative mood change for " + input)
        try pose(clip)
    }
    // Tiny adjustments should never add to a rapid burst of long drags.
    guard let panel = pet.panel, let frame = panel.screen?.visibleFrame else { throw Journal.Failure() }
    pet.moveToPet(frame.midX - pet.petRect().width / 2, frame.midY - pet.petRect().height / 2)
    for _ in 1...3 {
        pet.beginPress()
        pet.beginDrag()
        panel.setFrameOrigin(CGPoint(x:panel.frame.minX + 9,y:panel.frame.minY))
        pet.updateDrag()
        pet.endDrag()
        try pose("dragging_release")
    }
    for n in 1...3 {
        pet.beginPress()
        pet.beginDrag()
        try pose("dragging")
        panel.setFrameOrigin(CGPoint(x:panel.frame.minX + (n == 2 ? -210 : 210),y:panel.frame.minY))
        pet.updateDrag()
        pet.endDrag()
        if n < 3 { try pose("dragging_release") }
    }
    try checkReaction(input:"fear",emotion:"fear",clip:"startled",reason:"repeat_drag",source:.dragRelease)
    try end("startled")
    for n in 1...3 {
        let rect = pet.petRect()
        let point = CGPoint(x:rect.midX,y:rect.minY+0.7*rect.height)
        pet.beginPress(at:point)
        pet.handleClick(at:point,clickCount:1)
        if n < 3 { try pose("poke") }
    }
    try checkReaction(input:"irritation",emotion:"irritation",clip:"angry",reason:"repeat_poke",source:.touch)
    companion.feed()
    guard let feeding = try journal.rows(only:[.personaDecision]).last else { throw Journal.Failure() }
    let comfort = try probePayload(feeding)
    try check(comfort["input"] == "feed" && comfort["emotion"] == "satisfaction" &&
              probeSignedChange(comfort,increasing:true), "Feeding failed to improve a negative mood")
    try end("eat_token")
    // Keep the test pointer still and let the actual native gait cross its radius.
    var fixedPointer: CGPoint?
    pet.onRoamStep = { from,to in
        if fixedPointer == nil {
            let dx = to.x-from.x, dy = to.y-from.y
            let length = hypot(dx,dy)
            guard length > 0 else { return }
            fixedPointer = CGPoint(x:from.x + 64*dx/length, y:from.y + 64*dy/length)
        }
        if let fixedPointer { companion.roamed(from:from,to:to,pointer:fixedPointer) }
    }
    companion.walkNow()
    let deadline = Date().addingTimeInterval(7)
    while pet.model.activeClipName != "dependency" && Date() < deadline {
        RunLoop.current.run(until:Date().addingTimeInterval(0.04))
    }
    pet.onRoamStep = nil
    try pose("dependency")
    try check(pet.currentCard()?.title == "陪我玩嘛","Missing dependent invitation")
    try end("dependency")
    taps(3)
    try pose("head_pat")
    taps(1)
    try pose("angry")
    try check(pet.currentCard()?.title == "哼再也不陪你玩了","Missing anger protest")
    taps(1)
    try pose("angry")
    try end("angry")

    let sleepNotification = Notification(name:NSWorkspace.willSleepNotification)
    let wakeNotification = Notification(name:NSWorkspace.didWakeNotification)
    let brightNotification = Notification(name:NSWorkspace.screensDidWakeNotification)
    companion.sleeping(sleepNotification)
    companion.waking(wakeNotification)
    try pose("welcome")
    try check(pet.currentCard()?.title == "欢迎回家！","Missing system welcome")
    companion.waking(brightNotification)
    let welcomeCount = try journal.rows(only:[.behaviorTriggered]).filter { $0["event_payload"]?.contains("welcome") == true }.count
    try check(welcomeCount == 1,"Duplicate welcome for a single wake")
    try end("welcome")
    companion.sleeping(Notification(name:NSWorkspace.screensDidSleepNotification))
    companion.waking(brightNotification)
    try pose("welcome")
    try check(pet.currentCard()?.title == "用户你来了！","Missing screen welcome")
    try end("welcome")

    let afternoon = Calendar.current.date(bySettingHour:13,minute:5,second:0,of:Date())!
    companion.heartbeat(at:afternoon)
    try end("sleepy")
    try end("yawn")
    try pose("idle")
    let t = ProcessInfo.processInfo.systemUptime
    companion.beginSleepy(parent:nil,uptime:t,roll:0,delay:180)
    try end("sleepy")
    try end("yawn")
    try check(!companion.tryBedtime(uptime:t+179),"Slept early")
    try check(companion.tryBedtime(uptime:t+180),"Missed the sleep decision")
    try end("blanket_sleep")
    try pose("blanket_sleep")
    companion.feed()
    try pose("eat_token")
    companion.beginSleepy(parent:nil,uptime:t,roll:0,delay:180)
    companion.feed()
    try end("eat_token")
    try check(!companion.tryBedtime(uptime:t+181),"A user interruption should cancel sleep")

    let all = try journal.rows()
    let special = all.filter { $0["event_type"] == "animationDrawn" }.compactMap { $0["agent_state_after"] }
    try check(Set(["dependency","angry","sleepy","yawn","welcome","blanket_sleep"]).isSubset(of:Set(special)),"Missing on-screen pose evidence")
    let draft = try journal.draft(day:1,destination:"https://fixture.invalid")
    try check(draft?.facts.contains(where:{ $0.text.contains("被子") }) == true,"Diary missing actual covered-sleep pose")
    let exported = String(decoding:try journal.export(csv:false),as:UTF8.self)
    try check(!exported.contains("mouseLocation") && !exported.contains("pointer_x"),"Unexpected pointer coordinates")
    print("PASS: approach, repeated head touches, both wake notifications and deduplication, sleepy → yawn → sleep, cancellation, visible frames, bubble text and diary evidence")
}
