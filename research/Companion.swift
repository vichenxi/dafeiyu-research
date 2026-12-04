import AppKit

// Standalone transport for the native upstream controller. No stdin, daemon or hooks.
final class ProtocolIO {
    static let shared = ProtocolIO()
    weak var companion: Companion?
    func write(_ message: [String: Any]) { companion?.receive(message) }
}

final class Companion: NSObject, NSMenuDelegate, NSApplicationDelegate {
    let pet: PetController
    let journal: Journal
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var failed = false
    private var stroll: Timer?
    private var menuTimer: Timer?
    private(set) var roamingEnabled = true
    private var isMuted = true
    private var visible: Bool { pet.panel?.isVisible == true }
    private var state: String { pet.model.activeClipName }
    private let chatStore: ChatSettingsStore
    private let character: String
    private let transport: URLSessionConfiguration
    private var persona: Persona
    private var press: String?
    private var pressTime: TimeInterval?
    private var dragTime: TimeInterval?
    private var animation: String?
    private var drag: String?
    private var walk: String?
    private var bubble: String?
    init(pet: PetController, journal: Journal, persona: Persona, character: String, chatStore: ChatSettingsStore, transport: URLSessionConfiguration = .ephemeral, scheduleStrolls: Bool = true) {
        self.character = character
        self.chatStore = chatStore
        self.transport = transport
        self.persona = persona
        self.pet = pet
        self.journal = journal
        super.init()
        ProtocolIO.shared.companion = self
        pet.companionMenu = { [weak self] in self?.menu() ?? NSMenu() }
        pet.statusDetail = ""
        pet.statusMessage = ""
        pet.apply(["kind":"config","scale":0.5,"soundEnabled":false,"dragPhysics":false,"slingshot":false])
        status.menu = NSMenu()
        status.menu?.delegate = self
        refresh()
        menuTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
        if scheduleStrolls {
            stroll = Timer.scheduledTimer(withTimeInterval: persona.card.strollInterval, repeats: true) { [weak self] _ in
                self?.attemptStroll()
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
    }
    func launch() {
        pet.show()
        observeCurrentClip(parent: event(.launched, actor: .system))
    }
    func applicationWillTerminate(_ notification: Notification) { event(.quit, actor: .system) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !visible { toggleVisible() }
        return true
    }
    @objc private func sleeping() { cancelRoute(); event(.displaySleep, actor: .system) }
    @objc private func waking() { event(.displayWake, actor: .system) }
    private func write(_ body: () throws -> Void) {
        do { try body() }
        catch { failed = true; refresh() }
    }
    @discardableResult
    private func event(_ kind: Journal.Kind, actor: Journal.Actor = .pet, parent: String? = nil,
                       before: String? = nil, detail: [String:String] = [:]) -> String? {
        guard !failed else { return nil }
        do { return try journal.record(kind, before ?? state, state, parent: parent, actor: actor, detail: detail.merging(["visible":visible ? "yes" : "no"]) { first, _ in first }) }
        catch { failed = true; refresh(); return nil }
    }
    @discardableResult
    private func effect(_ kind: Journal.Kind, parent: String?, before: String? = nil,
                        detail: [String:String] = [:]) -> String? {
        guard let parent = parent else { return nil }
        return event(kind, parent: parent, before: before, detail: detail)
    }
    private func resetObservation() {
        chat.reset()
        animation = nil
        press = nil
        pressTime = nil
        dragTime = nil
        drag = nil
        walk = nil
        bubble = nil
        pet.onPetDraw = nil
        pet.onBubbleDraw = nil
        pet.onOverlayClear = nil
        persona.reset()
    }
    private func observeCurrentClip(parent: String?) {
        animation = effect(.animationContinued, parent: parent, detail: ["reason":"observation_began"])
        watchFrame()
    }
    private func watchFrame() {
        let id = animation
        pet.onPetDraw = { [weak self] in self?.effect(.animationDrawn, parent: id) }
        pet.contentView?.needsDisplay = true
    }
    private func play(_ clip: String, parent: String?, loop: Bool = false, completed: Bool = false) {
        let previous = state
        let continues = state == clip && !pet.model.held
        if !continues && !pet.model.held {
            effect(completed ? .animationEnded : .animationInterrupted, parent: animation)
        }
        pet.apply(["kind":"play","clip":clip,"loop":loop])
        animation = effect(continues ? .animationContinued : .animationStarted, parent: parent, before: previous)
        watchFrame()
    }
    private func endBubble(_ reason: String) {
        effect(.bubbleEnded, parent: bubble, detail: ["reason":reason])
        bubble = nil
        pet.onBubbleDraw = nil
        pet.onOverlayClear = nil
    }
    private func respond(_ input: Persona.Input, parent: String?) {
        let previous = persona.projected().mood
        let response = persona.react(input)
        let decision = effect(.personaDecision, parent: parent, detail: [
            "profile":persona.card.id, "version":persona.card.version, "sha256":persona.revision,
            "input":input.rawValue, "mood_before":previous, "mood_after":persona.mood, "clip":response.clip].merging(persona.appraisal) { first, _ in first })
        play(response.clip, parent: decision, loop: input == .drag || input == .stroll)
        if let line = response.line {
            endBubble("replaced")
            bubble = effect(.bubbleRequested, parent: decision, detail: ["line":line])
            pet.apply(["kind":"say","message":line])
            if pet.currentCard()?.title == line && visible {
                pet.onBubbleDraw = { [weak self] in
                    guard let self = self else { return }
                    self.effect(.bubbleDrawn, parent: self.bubble)
                }
                pet.onOverlayClear = { [weak self] in self?.endBubble("expired") }
            } else { endBubble("not_presented") }
        }
        if input == .stroll {
            walk = decision
            pet.apply(["kind":"walk","clip":response.clip])
        }
    }
    func attemptStroll() {
        guard roamingEnabled, visible, chatPanel?.window.isVisible != true, state == "idle", !pet.dragging else { return }
        respond(.stroll, parent: event(.stroll))
    }
    func receive(_ message: [String: Any]) {
        if message["kind"] as? String == "pass" {
            if pet.model.held {
                let ended = effect(.animationEnded, parent: animation)
                play("idle", parent: effect(.idleReturned, parent: ended), loop: true)
            } else { effect(.animationPass, parent: animation) }
            return
        }
        guard message["kind"] as? String == "input" else { return }
        switch message["type"] as? String {
        case "press":
            press = event(.pressBegan, actor: .participant)
            pressTime = press == nil ? nil : ProcessInfo.processInfo.systemUptime
            cancelRoute()
        case "click":
            guard let region = message["region"] as? String, ["head_pat","poke","tail"].contains(region),
                  let input = Persona.Input(rawValue: region) else { return }
            var fields = ["region":region]
            if let start = pressTime { fields["duration_ms"] = String(Int(1000 * (ProcessInfo.processInfo.systemUptime - start))) }
            let root = event(.touch, actor: .participant, parent: press, detail: fields)
            press = nil
            pressTime = nil
            respond(input, parent: root)
            if !isMuted { NSSound.beep(); effect(.soundRequested, parent: root) }
        case "drag-start":
            drag = event(.drag, actor: .participant, parent: press)
            dragTime = drag == nil ? nil : ProcessInfo.processInfo.systemUptime
            press = nil
            pressTime = nil
            respond(.drag, parent: drag)
        case "drag-end":
            var fields: [String:String] = [:]
            if let start = dragTime { fields["duration_ms"] = String(Int(1000 * (ProcessInfo.processInfo.systemUptime - start))) }
            let root = event(.dragRelease, actor: .participant, parent: drag, detail: fields)
            dragTime = nil
            drag = nil
            respond(.drop, parent: root)
        case "display-route-reset":
            play("idle", parent: event(.idleReturned, actor: .system, detail:["reason":"display_changed"]), loop:true)
        case "walk-start":
            walk = effect(.walkStarted, parent: walk, detail: ["route":message["route"] as? String ?? "explore"])
        case "walk-end", "walk-skipped":
            let completed = message["type"] as? String == "walk-end"
            let end = effect(completed ? .walkEnded : .walkSkipped, parent: walk)
            walk = nil
            play("idle", parent: effect(.idleReturned, parent: end), loop: true, completed: completed)
        case "walk-interrupted":
            effect(.walkInterrupted, parent: walk)
            walk = nil
        default: break
        }
    }
    private func refresh() {
        let labels: [Journal.Mode:String] = [.off:"未记录",.active:"记录中",.paused:"已暂停",.ended:"已结束"]
        status.button?.title = "鲸 · " + (failed ? "记录故障" : labels[journal.mode]!)
        status.button?.toolTip = "大肥鱼 · 点击管理桌宠"
    }
    func menuNeedsUpdate(_ menu: NSMenu) { populate(menu) }
    func menuWillOpen(_ menu: NSMenu) { event(.menuOpened, actor: .participant, detail: ["surface":"status"]) }
    func menu() -> NSMenu { event(.menuOpened, actor: .participant, detail: ["surface":"pet"]); let result = NSMenu(); populate(result); return result }
    private func populate(_ menu: NSMenu) {
        menu.removeAllItems()
        func item(_ title: String, _ selector: Selector?) {
            let entry = menu.addItem(withTitle: title, action: selector, keyEquivalent: "")
            entry.target = self
        }
        item(visible ? "收起大肥鱼" : "叫回大肥鱼", #selector(toggleVisible))
        item("和大肥鱼聊天…", #selector(openChat))
        if visible {
            item("喂一口点心", #selector(feed))
            item("打个盹", #selector(nap))
        }
        item(roamingEnabled ? "暂停全屏漫游" : "开启全屏漫游", #selector(toggleRoaming))
        if roamingEnabled && visible && chatPanel?.window.isVisible != true && state == "idle" { item("现在去散步", #selector(walkNow)) }
        item(isMuted ? "开启触摸提示音" : "关闭触摸提示音", #selector(mute))
        menu.addItem(.separator())
        if failed { item("记录中断 · 重试并标记缺口", #selector(retryLogging)) }
        else {
            switch journal.mode {
            case .off: item("了解并开启本地试记…", #selector(consent))
            case .active: item("暂停记录", #selector(pause))
            case .paused: item("恢复记录", #selector(pause))
            case .ended: item("14 天试记已结束", nil)
            }
        }
        item("打开网页后台…", #selector(showTimeline))
        if journal.mode != .off {
            item("查看本地记录文件", #selector(reveal))
            item("删除全部试记…", #selector(erase))
        }
        menu.addItem(.separator())
        item("退出大肥鱼", #selector(stop))
    }
    @objc func walkNow() {
        guard roamingEnabled, visible, chatPanel?.window.isVisible != true, state == "idle", !pet.dragging else { return }
        respond(.stroll, parent: event(.stroll, actor: .participant, detail:["trigger":"menu"]))
    }
    private func cancelRoute() {
        let origin = walk
        if pet.stopRoaming() { play("idle", parent: effect(.idleReturned, parent: origin), loop: true) }
    }
    @objc func toggleRoaming() {
        roamingEnabled.toggle()
        if !roamingEnabled { cancelRoute() }
        event(.roamingChanged, actor: .participant, detail:["enabled":String(roamingEnabled)])
    }
    @objc func toggleVisible() {
        let wasVisible = visible
        if wasVisible { cancelRoute(); chatPanel?.window.close() }
        pet.setCompanionVisible(!wasVisible)
        event(wasVisible ? .hidden : .shown, actor: .participant)
    }
    @objc func feed() { respond(.feed, parent: event(.feed, actor: .participant)) }
    @objc func nap() { respond(.sleep, parent: event(.sleep, actor: .participant)) }
    @objc func mute() { isMuted.toggle(); event(isMuted ? .mute : .unmute, actor: .participant) }
    @objc private func retryLogging() {
        write {
            try journal.record(.trackingGap, state, state, actor: .system, detail: ["reason":"write_error"])
            failed = false
            resetObservation()
            if journal.mode == .active { observeCurrentClip(parent: try journal.rows(recentOnly: true).first?["event_id"]) }
        }
        refresh()
    }
    lazy var chat: FishChat = {
        let service = FishChat(store:chatStore, character:character, configuration:transport) { [unowned self] in
            _ = self.persona.react(.chat)
            return (self.persona.projected(), self.state)
        }
        service.record = { [weak self] kind,parent,fields in
            let actor: Journal.Actor = [.chatOpened,.chatSent].contains(kind) ? .participant : (kind == .chatReceived ? .pet : .system)
            return self?.event(kind, actor:actor, parent:parent, detail:fields)
        }
        return service
    }()
    private(set) var chatPanel: ChatWindow?
    @objc func openChat() {
        if !visible { toggleVisible() }
        cancelRoute()
        if chatPanel == nil { chatPanel = ChatWindow(chat:chat) { [weak self] in self?.showSettings() } }
        chatPanel?.show(beside:pet)
    }
    private func showSettings() { openDashboard(settings:true) }
    lazy var web = ResearchWeb(journal: journal, chat:chat) { [weak self] in self?.dashboardStatus() ?? [:] }
    private func dashboardStatus() -> [String:Any] {
        let live = persona.projected()
        return ["mode":journal.mode.rawValue,"failed":failed,"clip":state,"visible":visible,"roaming":roamingEnabled,
                "mood":live.mood,"pad":[live.pad.x,live.pad.y,live.pad.z],"emotions":live.emotions,
                "profile":live.card.name,"revision":live.card.version,"description":live.card.description]
    }
    @objc func showTimeline() { openDashboard(settings:false) }
    private func openDashboard(settings: Bool) {
        web.start { result in
            switch result {
            case .success(let url): NSWorkspace.shared.open(settings ? URL(string:"#settings",relativeTo:url)!.absoluteURL : url)
            case .failure(let error): NSAlert(error: error).runModal()
            }
        }
    }
    private func confirm(_ title: String, _ body: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title; alert.informativeText = body
        alert.addButton(withTitle: "取消"); alert.addButton(withTitle: action)
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
    @objc private func consent() {
        guard confirm("开启本机交互试记？",
            "用于检查桌宠交互。仅当前 Mac 账户可访问。保存随机代号、会话、时间、动作、人格版本、模拟状态、角色固定台词及绘制回调，可在接口设置中另外选择记录对话事件。试记不保存聊天原文、鼠标坐标或屏幕内容。联网对话需单独授权。自今天起最多记录 14 天，存于个人应用支持目录「DafeiyuResearch」内，保留至你删除。可随时暂停、删除或继续只玩桌宠。",
            "同意并试记") else { return }
        write { try beginObservation() }; refresh()
    }
    func beginObservation() throws {
        try journal.enroll(state: state)
        resetObservation()
        observeCurrentClip(parent: try journal.rows(recentOnly: true).first?["event_id"])
    }
    @objc func pause() {
        write {
            try journal.togglePause(state: state)
            resetObservation()
            if journal.mode == .active { observeCurrentClip(parent: try journal.rows(recentOnly: true).first?["event_id"]) }
        }
        refresh()
    }
    @objc private func erase() {
        guard confirm("删除本机全部试记？", "将清除这份本地数据库中的记录及研究代号，并关闭采集。你自行复制的副本需要单独删除。", "删除记录") else { return }
        write { try journal.erase(); resetObservation(); failed = false }; refresh()
    }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([journal.folder.appendingPathComponent("events.sqlite")]) }
    @objc private func stop() { pet.quit(reason: "user", reportClosed: false) }
}
