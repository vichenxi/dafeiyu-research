import AppKit

/// Drive the same meal scheduler, pet view and journal as the running desktop pet.
@MainActor
func verifyRoutines(_ companion: Companion) async throws {
    let pet = companion.pet
    let journal = companion.journal
    func check(_ ok: Bool, _ error: String) throws {
        guard ok else { throw NSError(domain:"RoutineProbe",code:1,userInfo:[NSLocalizedDescriptionKey:error]) }
    }
    func draw() { pet.contentView?.display() }
    func end(_ clip: String) throws {
        let model = pet.model
        try check(model.activeClipName == clip,"Expected " + clip + ", got " + model.activeClipName)
        draw()
        let ended = model.advance(elapsedMs:model.activeClip.frameMs * model.activeClip.frames.count)
        try check(ended == clip && model.held,"Clip did not finish")
        companion.receive(["kind":"pass","clip":clip])
        draw()
    }
    func click(_ point: NSPoint) throws {
        guard let view = pet.contentView, let window = pet.panel else { throw Journal.Failure() }
        let inWindow = view.convert(point,to:nil)
        for type: NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with:type,location:inWindow,modifierFlags:[],timestamp:0,
                windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1) else { throw Journal.Failure() }
            if type == .leftMouseDown { view.mouseDown(with:event) } else { view.mouseUp(with:event) }
        }
        draw()
    }

    try companion.beginObservation()
    try journal.allowDiary(destination:"https://fixture.invalid")
    let noon = Calendar.current.date(bySettingHour:12,minute:5,second:0,of:Date())!
    companion.toggleVisible()
    companion.heartbeat(at:noon)
    companion.toggleVisible()
    companion.feed()
    companion.heartbeat(at:noon)
    try end("eat_token")
    companion.heartbeat(at:noon)
    try check(try journal.rows(only:[.mealFinished]).isEmpty,"Meal was recorded as finished before the animation ended")
    try end("meal_rice")
    companion.heartbeat(at:noon.addingTimeInterval(30))
    let served = try journal.rows(only:[.behaviorTriggered]).filter { $0["event_payload"]?.contains("mealtime_lunch") == true }
    try check(served.count == 1 && pet.model.activeClipName != "meal_rice","Duplicate lunch")

    companion.nap()
    try end("blanket_sleep")
    guard let first = pet.sleepBubbleCenter() else { throw Journal.Failure() }
    try click(first)
    try check(pet.model.activeClipName == "blanket_sleep" && pet.sleepBubbleCenter() == nil,"Dream branch must stay under blanket with the bubble gone")
    try check((pet.currentCard()?.title.isEmpty == false),"Missing dream line")
    try click(first)
    try check(pet.model.activeClipName == "blanket_sleep","Fast repeat woke the fish without another bubble")
    try check(try journal.rows(only:[.sleepBubblePopped]).count == 1,"Duplicate pop")
    try await Task.sleep(nanoseconds:1_900_000_000)
    for _ in 0..<30 {
        if pet.sleepBubbleCenter() != nil { break }
        try await Task.sleep(nanoseconds:100_000_000)
    }
    guard let next = pet.sleepBubbleCenter() else { throw Journal.Failure() }
    try click(next)
    try check(pet.model.activeClipName == "idle_stretch" && pet.sleepBubbleCenter() == nil,"Second pop should wake and stretch")
    try end("idle_stretch")
    let seen = try journal.rows(only:[.sleepBubblePopped,.dreamTalkDisplayed,.mealFinished])
    try check(seen.filter{$0["event_type"]=="sleepBubblePopped"}.count == 2 &&
              seen.filter{$0["event_type"]=="dreamTalkDisplayed"}.count == 1 &&
              seen.filter{$0["event_type"]=="mealFinished"}.count == 1, "Incorrect behavior records")
    let facts = try journal.draft(day:1,destination:"https://fixture.invalid")?.facts.map(\.text) ?? []
    try check(facts.contains(where:{$0.contains("电饭煲")}) && facts.contains(where:{$0.contains("梦话")}),"Diary missing verified facts")
    print("PASS: visible idle mealtime, one lunch, real clip completion, pet-view bubble hits, suppressed repeat, dream display, regrowth, waking stretch, local behavior and diary evidence")
}
