import AppKit
import Foundation

// Separate executable. No time overrides or test commands ship in the pilot.
let fm = FileManager.default
let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
guard root.lastPathComponent.hasPrefix("eight-smoke."), let stage = Int(CommandLine.arguments[2]) else { exit(2) }
let day = [1,4,5,5,8,9][stage]
let date = ISO8601DateFormatter().date(from:"2037-04-0\(day)T10:00:00Z")!
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
func check(_ ok:Bool, _ label:String) throws {
    if !ok { print("FAIL stage \(stage): \(label)"); throw Journal.Failure() }
}
func spin(_ t:TimeInterval = 0.47) { RunLoop.main.run(until:Date().addingTimeInterval(t)) }
func names(_ menu:NSMenu) -> [String] { menu.items.flatMap { [$0.title] + ($0.submenu.map(names) ?? []) } }
func runTest() throws {
    let resources = Bundle.main.resourceURL!
    let assetRoot = resources.appendingPathComponent("assets")
    let manifest = try JSONSerialization.jsonObject(with:Data(contentsOf:assetRoot.appendingPathComponent("pet-manifest.json"))) as! [String:Any]
    let journal = try Journal(folder:root,clock:{date})
    let player = ClipPlayer(manifest:manifest)
    let pet = PetController(model:player, manifest:manifest,assetRoot:assetRoot.appendingPathComponent("pet"),layoutURL:root.appendingPathComponent("layout.json"), webuiURL:"",eventLogURL:nil,snapshotURL:nil,standalone:true)
    let persona = try Persona(data:Data(contentsOf:resources.appendingPathComponent("persona.json")),clips:Set(player.clips.keys))
    let character = try String(contentsOf:resources.appendingPathComponent("character.txt"),encoding:.utf8)
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [ChatFixture.self]
    let store = ChatSettingsStore(allowInteraction:false)
    let fish = Companion(pet:pet,journal:journal,persona:persona,character:character,chatStore:store,transport:config,
                         scheduleStrolls:false,meals:MealRoutine(defaults:nil),invitations:PlayInvitation(defaults:nil))
    let identity = root.appendingPathComponent("identity.txt")
    let previous = try journal.rows().count
    if stage == 1 { ChatFixture.simulateOffline = true }
    fish.launch()
    spin()
    try check(pet.panel?.isVisible == true,"native panel")
    if stage == 0 {
        try check(journal.mode == .off && !journal.pilotDashboardAllowed && ChatFixture.requests == 0,"off")
        try fish.beginObservation()
        try journal.enrollmentIdentity.write(to:identity,atomically:true,encoding:.utf8)
        fish.showPilotSettings()
        let panel = NSApp.windows.first { $0.title.hasPrefix("DeepSeek 设置") && $0.isVisible }
        let views = panel?.contentView?.subviews ?? []
        let key = views.first { $0 is NSSecureTextField } as? NSSecureTextField
        try check(panel != nil && key != nil && key!.stringValue.isEmpty,"independent secure window")
        key!.stringValue = "sk-synthetic-test-only"
        for v in views.compactMap({$0 as? NSButton}) where v.title.hasPrefix("对话") || v.title.hasPrefix("生活节拍") || v.title.hasPrefix("模型日记") { v.state = .on }
        views.compactMap { $0 as? NSButton }.first { $0.title == "保存并检查" }?.performClick(nil)
        spin()
        try check(key!.stringValue.isEmpty && !fish.pilotBeat.checking,"settings save and clear")
        panel?.close()
        try check(try store.read().ready,"saved in isolated Keychain account")
        // The mock server expects a known invalid token. No real URL is requested.
        try check(try store.read().pilotChat == true,"saved chat permission")
        try check(fish.pilotBeat.label.contains("可连接"),"initial model probe")
        fish.feed()
        fish.heartbeat(forceLife:true)
        spin()
        _ = try fish.diaryAction("write")
        spin()
        try check(try journal.diaries().count == 1,"first-day diary")
    } else {
        try check(journal.enrollmentIdentity == (try String(contentsOf:identity,encoding:.utf8)) && journal.studyDay == day,"enrollment continuity")
        try check(previous > 0 && journal.studyDays == 8,"history and duration")
        try check(try journal.diaries().contains(where: { $0["day"] as? String == "1" }),"prior diary")
        try check(try journal.lifeDestination() == Pilot8.base && journal.diaryDestination() == Pilot8.base,"saved grants")
    }
    let menu = names(fish.menu())
    try check(menu.contains("打开网页后台…") == (day >= 5),"console menu")
    try check(menu.contains("查看书签、得分和随手记…") == (day >= 5),"secondary route")
    try check(journal.pilotDashboardAllowed == (day >= 5),"phase")
    if stage == 1 {
        try check(fish.pilotBeat.failures == 1,"boot offline")
        let requests = ChatFixture.requests
        ChatFixture.simulateOffline = false
        fish.checkPilotConnection(at:Date().addingTimeInterval(20))
        spin(0.05)
        try check(ChatFixture.requests == requests,"no retry burst")
        fish.checkPilotConnection(at:Date().addingTimeInterval(65))
        spin()
        try check(fish.pilotBeat.label.contains("可连接"),"automatic reconnection without re-entry")
        fish.heartbeat(forceLife:true)
        spin()
        try check(try journal.rows(only:[.lifeTick]).contains { $0["session_id"] == journal.session && ($0["event_payload"] ?? "").contains("model") },"fresh model life tick")
    }
    if stage == 2 || stage == 4 {
        try check(ChatFixture.requests == 1 && fish.pilotBeat.label.contains("可连接"),"boot check")
        fish.sleeping(Notification(name:NSWorkspace.willSleepNotification))
        fish.heartbeat(forceLife:true)
        spin(0.05)
        try check(ChatFixture.requests == 1,"no calls while asleep")
        fish.waking(Notification(name:NSWorkspace.didWakeNotification))
        spin()
        try check(ChatFixture.requests == 2,"wake reconnect")
        if stage == 2 { fish.pause() }
    }
    if stage == 3 {
        try check(journal.mode == .paused && ChatFixture.requests == 0,"pause survived restart")
        fish.heartbeat(forceLife:true)
        spin()
        try check(try journal.rows().count == previous && ChatFixture.requests == 0,"pause inhibited I/O")
        fish.pause()
        spin()
        try check(journal.mode == .active && fish.pilotBeat.label.contains("可连接"),"restored after pause")
    }
    if stage == 5 {
        fish.heartbeat(forceLife:true)
        spin()
        try check(journal.mode == .ended && journal.pilotDashboardAllowed,"ended with full console")
        try check(try journal.rows().count == previous && ChatFixture.requests == 0,"no recording or automated calls after day 8")
        let json = String(decoding:try journal.export(csv:false),as:UTF8.self)
        try check(!json.contains("synthetic-key") && !json.contains("synthetic-test-only"),"secret excluded")
        try store.remove()
        try check(try !store.read().ready,"test key removed")
    }
    fish.applicationWillTerminate(Notification(name:NSApplication.willTerminateNotification))
    print("PASS process \(stage+1), day \(day), \(journal.mode.rawValue), full dashboard \(journal.pilotDashboardAllowed), isolated keychain + mock network")
    pet.panel?.orderOut(nil)
}
do { try runTest() }
catch { print("FAIL \(stage):",(error as? ChatIssue)?.code ?? String(describing:type(of:error))); exit(1) }
