import AppKit

/// Exercise the real window, drawing timer, decision gate and event chain. The
/// long middle of a run is covered by simulated clocks in DesktopRoamTests.
func verifyRoaming(_ companion: Companion) throws {
    let pet = companion.pet, journal = companion.journal
    guard let panel = pet.panel, let view = pet.contentView,
          let screen = panel.screen?.visibleFrame else { throw Journal.Failure() }
    func area() -> NSRect { panel.convertToScreen(view.convert(pet.petRect(),to:nil)) }
    func check(_ ok: Bool,_ message: String) throws {
        if !ok { print("Roaming verification failed:",message); throw Journal.Failure() }
    }
    func follow(run: Bool) throws {
        let start = area()
        let clip = run ? "stroll_run" : "stroll_walk"
        try check(pet.model.activeClipName == clip,"unexpected gait")
        let deadline = Date().addingTimeInterval(10+Double(hypot(screen.width,screen.height))/28)
        var frames = Set<Int>()
        var above = false, returning = false
        while pet.model.activeClipName != "idle", Date() < deadline {
            RunLoop.current.run(until:Date().addingTimeInterval(0.03))
            let rect = area()
            try check(screen.insetBy(dx:-1,dy:-1).contains(rect),"outside visibleFrame")
            if !run { try check(abs(rect.minY-screen.minY) < 1.1,"left bottom line") }
            if rect.minY > screen.minY+4 { above = true }
            if pet.roamingMode == "return" { returning = true }
            if pet.model.activeClipName == clip && rect.origin != start.origin { frames.insert(pet.model.frameIndex) }
        }
        try check(frames.count >= 4 && pet.model.activeClipName == "idle","missing frames or no finish")
        try check(abs(area().minY-screen.minY)<1.1 && !pet.excursionActive,"failed to land")
        try check(run ? above && returning : abs(area().minX-start.minX)>3,"incorrect route")
    }
    pet.moveToPet(screen.midX - area().width/2,screen.minY)
    try companion.beginObservation()
    companion.attemptStroll(roll:0) // Winning draw cannot override a neutral mood.
    try follow(run:false)
    companion.feed()
    companion.feed()
    pet.apply(["kind":"play","clip":"idle","loop":true])
    companion.attemptStroll(roll:0)
    try check(pet.excursionActive && (240...300).contains(pet.excursionRemainingSeconds),"positive gate")
    // The next turn must now follow the return route, without a second stroll timer.
    pet.roamClock = { ProcessInfo.processInfo.systemUptime + 300 }
    try follow(run:true)
    pet.roamClock = { ProcessInfo.processInfo.systemUptime }
    let ends = try journal.rows(only:[.walkEnded])
    let routes = try ends.map { try probePayload($0)["route"] ?? "" }
    try check(routes == ["bottom","explore","return"],"missing completed legs")
    let decisions = try journal.rows(only:[.personaDecision]).filter { try probePayload($0)["input"] == "stroll" }
    try check(decisions.count == 2,"multiple mood rewards on one outing")
    let moments = MomentProjector.project(try journal.rows())
    try check(moments.contains { $0.behavior.contains("回到了屏幕下沿") },"missing timeline return")
    companion.attemptStroll(roll:0)
    try check(!pet.excursionActive && pet.model.activeClipName == "stroll_walk","cooldown failed")
    companion.toggleVisible()
    let hiddenOrigin = panel.frame.origin
    RunLoop.current.run(until:Date().addingTimeInterval(0.25))
    try check(!panel.isVisible && hiddenOrigin == panel.frame.origin && pet.model.activeClipName == "idle","hidden walk")
    companion.toggleVisible()
    // Stop a separate in-flight trip with a press. Advancing its old clock must not move the pet.
    pet.apply(["kind":"play","clip":"stroll_run","loop":true])
    pet.apply(["kind":"walk","clip":"stroll_run","excursionSeconds":270.0])
    RunLoop.current.run(until: Date().addingTimeInterval(0.7))
    try check(pet.excursionActive,"interruption fixture")
    pet.beginPress()
    let stopped = panel.frame.origin
    pet.roamClock = { ProcessInfo.processInfo.systemUptime + 300 }
    RunLoop.current.run(until:Date().addingTimeInterval(0.25))
    try check(!pet.excursionActive && stopped == panel.frame.origin,"press failed to cancel")
    pet.roamClock = { ProcessInfo.processInfo.systemUptime }
    print("PASS: horizontal floor, gated excursion, accelerated deadline, return, timeline, cooldown, hide and press cancellation")
}
