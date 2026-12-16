import AppKit

/// Standalone GUI probe with a temporary journal, local artwork, a suspended
/// dummy task and injected completion. Even a logic failure sends no request.
@MainActor func verifyPastimes(_ companion: Companion) async throws {
    let pet = companion.pet
    func check(_ ok:Bool,_ message:String) throws {
        if !ok { throw NSError(domain:"PastimeProbe",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }
    }
    func wait(_ condition:()->Bool) async throws {
        for _ in 0..<160 {
            if condition(){ return }
            try await Task.sleep(nanoseconds:70_000_000)
        }
        try check(false,"Timed out at " + pet.model.activeClipName)
    }
    var callbacks = [(Result<FishKnowledge.Fact,Error>)->Void]()
    var topics=[String]()
    companion.knowledgeFetch = { topic,completion in
        topics.append(topic)
        callbacks.append(completion)
        return URLSession.shared.dataTask(with:URL(string:"https://example.invalid/unused")!)
    }
    func noPermission() throws {
        do { _ = try companion.requestPastime(.knowledge); try check(false,"Lookup with no consent") }
        catch let error as ChatIssue { try check(error.code=="off","Wrong permission check") }
    }
    try noPermission()
    try companion.beginObservation()
    guard let entry = companion.menu().item(withTitle:"大肥鱼的日常")?.submenu?.item(withTitle:Pastimes.Kind.reading.label),
          let action = entry.action else { throw Journal.Failure() }
    try check(entry.isEnabled && NSApp.sendAction(action,to:entry.target,from:entry),"Menu unavailable")
    try await wait { companion.shelfStatus["page"] as? Int == 1 && pet.bubbleVisible() }
    try check(pet.model.activeClipName=="reading" && pet.currentCard()?.detail=="点气泡聊天","First page not shown")
    try check(topics.isEmpty && !companion.chat.waiting,"Reading started web or chat")
    do { _ = try companion.requestPastime(.gaming); try check(false,"Busy reading interrupted") }
    catch let error as ChatIssue { try check(error.code=="busy","No busy guard") }
    func finish() throws {
        let model = pet.model, clip=model.activeClipName
        try check(model.activeClip.frames.count>=100,"Missing motion frames")
        let ended=model.advance(elapsedMs:model.activeClip.frameMs * model.activeClip.frames.count)
        try check(ended==clip && model.held,"Hobby must complete once")
        companion.receive(["kind":"pass","clip":clip])
        try check(model.activeClipName=="idle","Did not return to idle")
    }
    try finish()
    pet.dismissCharacterLine()
    _ = try companion.lifeAction("gaming")
    try await wait { companion.shelfStatus["rounds"] as? Int == 1 }
    try check(pet.model.activeClipName=="gaming","Game sprite missing")
    try finish()
    try check(pet.currentCard()?.title.contains("颗星")==true,"Missing score bubble")
    pet.dismissCharacterLine()
    _ = try companion.lifeAction("journaling")
    try await wait { (companion.shelfStatus["notes"] as? [String])?.first?.contains("颗星")==true }
    try check(pet.model.activeClipName=="journaling","Notebook sprite missing")
    try await wait { pet.model.activeClipName=="idle" }
    try check(pet.bubbleVisible() && (try companion.journal.diaries()).isEmpty,"Note triggered model diary")
    pet.dismissCharacterLine()
    let ticks = try companion.journal.rows(only:[.lifeTick])
    try check(try ticks.map { try probePayload($0)["pastime"] ?? "" } == ["reading","gaming","journaling"],"Unlinked shelf events")
    let displayed = try ticks.allSatisfy { try probePayload($0)["presentation"] == "已在桌面绘制动作首帧" }
    try check(displayed,"Activity requested but not drawn")
    _ = try companion.lifeAction("knowledge-on")
    _ = try companion.lifeAction("knowledge")
    try await wait { callbacks.count == 1 }
    try check(FishKnowledge.topics.contains(topics[0]),"Unknown query topic")
    let sample = FishKnowledge.Fact(title:"日出与日落",text:"fixture-only-fact",source:URL(string:"https://data.gov.hk/")!,line:"香港今天 18:06 日落。")
    _ = try companion.lifeAction("knowledge-off")
    callbacks[0](.success(sample))
    try check(companion.shelfStatus["article"] == nil && !pet.bubbleVisible(),"Revoked response got through")
    try finish()
    _ = try companion.lifeAction("knowledge-on")
    _ = try companion.lifeAction("knowledge")
    try await wait { callbacks.count == 2 }
    callbacks[1](.success(sample))
    try check((companion.shelfStatus["article"] as? [String:String])?["text"] == sample.text &&
              pet.currentCard()?.title == sample.line,"Public fact missing")
    let logged = try companion.journal.rows()
    try check(!logged.contains(where: { ($0["event_payload"] ?? "").contains(sample.text) }),"External body in study data")
    try finish()
    companion.pause()
    try check(companion.shelfStatus["article"] == nil && companion.shelfStatus["page"] as? Int == 0,"Shelf retained across pause")
    print("PASS: real hobby frames, menu, shelf, score, note, diary separation, optional knowledge, revocation, late response and pause")
}
