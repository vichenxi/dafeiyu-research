import AppKit

/// Exercise the menu selectors, motion and rendering with an isolated journal.
/// Only the invitation/focus clock advances artificially.
@MainActor
func verifyFocus(_ fish: Companion, advance:(TimeInterval) -> Void) throws {
    let pet = fish.pet, log = fish.journal
    guard let view = pet.contentView, let panel = pet.panel, let frame = panel.screen?.visibleFrame else { throw Journal.Failure() }
    func check(_ test:Bool, _ problem:String) throws {
        guard test else { throw NSError(domain:"FocusProbe",code:1,userInfo:[NSLocalizedDescriptionKey:problem]) }
    }
    func choose(_ key:String) throws {
        let controls = fish.menu().items.first { $0.title.hasPrefix("专注与打扰") }?.submenu
        let list = controls?.items.flatMap { $0.submenu?.items ?? [$0] } ?? []
        guard let item = list.first(where:{ $0.representedObject as? String == key }), let action = item.action else {
            throw NSError(domain:"FocusProbe",code:2,userInfo:[NSLocalizedDescriptionKey:"Missing " + key])
        }
        try check(NSApp.sendAction(action,to:item.target,from:item),"Dispatch failed " + key)
    }
    func idle() { pet.apply(["kind":"play","clip":"idle","loop":true]) }
    func area() -> NSRect { panel.convertToScreen(view.convert(pet.petRect(),to:nil)) }
    let at = Calendar.current.date(bySettingHour:10,minute:20,second:0,of:Date())!
    try fish.beginObservation()
    pet.moveToPet(frame.midX-area().width/2,frame.minY)
    try choose("bottom")
    fish.feed()
    fish.feed()
    idle()
    fish.attemptStroll(roll:0)
    try check(!pet.excursionActive && pet.model.activeClipName=="stroll_walk","Floor-only gate")
    fish.toggleRoaming()
    fish.toggleRoaming()
    try choose("bottom")
    fish.attemptStroll(roll:0)
    let start = Date()
    while area().minY < frame.minY+3 && Date().timeIntervalSince(start)<4 {
        RunLoop.current.run(until:Date().addingTimeInterval(0.04))
    }
    try check(pet.excursionActive && area().minY>frame.minY+1,"Trip failed to leave the floor")
    try choose("halfHour")
    try check(fish.focused && pet.roamingMode=="return","Focus failed to turn her around")
    let deadline = Date().addingTimeInterval(8)
    while pet.excursionActive && Date()<deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.04)) }
    try check(pet.model.activeClipName=="idle" && abs(area().minY-frame.minY)<1.1,"Focus landing")
    fish.attemptStroll(roll:0)
    fish.heartbeat(at:at,forceLife:true)
    try check(!pet.bubbleVisible() && pet.model.activeClipName=="idle" && log.mode == .active,"Focus disturbed work or changed consent")
    try check(try log.rows(only:[.lifeTick]).count==1,"Missing life tick during focus")
    try choose("remark.0")
    _ = try fish.requestPastime(.reading)
    view.display()
    try check(pet.currentCard()?.detail=="点气泡聊天","Manual request blocked")
    pet.dismissCharacterLine()
    idle()
    advance(1799)
    fish.resumeIfDue()
    try check(fish.focused,"Ended early")
    advance(1)
    fish.resumeIfDue()
    try check(!fish.focused && fish.roamingEnabled,"Failed to resume")
    try choose("invite.60")
    advance(3601)
    fish.heartbeat(at:at)
    view.display()
    try check(pet.currentCard()?.title=="陪我玩嘛","Disabling remarks suppressed invitations")
    try choose("focus")
    advance(7200)
    fish.heartbeat(at:at)
    let end = try probePayload(log.rows(only:[.playInvitationReply]).last ?? [:])
    try check(fish.focused && end["reason"]=="focus" && end["result"]=="interrupted" && !pet.bubbleVisible(),"Focus mishandled invitation")
    try choose("invite.0")
    try choose("resume")
    advance(18000)
    idle()
    fish.heartbeat(at:at)
    try check(!fish.focused && view.invitation?.target==nil,"Disabled invitation resurfaced")
    try check(try log.rows(only:[.playInvitationReply]).count==1,"Duplicate or negative response after focus")
    print("PASS: focus menu, floor-only gate, smooth early landing, half-hour timer, diary clock, manual activity, independent invite/remark toggles, neutral interruption")
}
