import AppKit
import AVFoundation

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
    private var life = LifeClock()
    private var lifeDestination: String?
    private var lifeTask: URLSessionDataTask?
    private var reviewCompletion: ((Result<String,Error>) -> Void)?
    private var reviewLock: Int32 = -1
    private var lifeBusy: Bool { lifeTask != nil || reviewCompletion != nil }
    private var lifeEpoch = UUID()
    private var lifeNote = ""
    private var lifeFields: [String:String] = [:]
    private var previousRemoteDecision: LifeDecision?
    private var recentInteractions: [String:Int] = [:]
    private var lastPulse: Date?
    private var expressed: String?
    private var systemSleeping = false
    private var screenSleeping = false
    private var behavior = PetBehavior()
    private let invitations: PlayInvitation
    private let invitationClock: () -> Date
    private var invitationTimer: Timer?
    private var invitationEvent: String?
    private var draggedAfterInvitation = false
    private var trendAtPickup = 0
    private var meals: MealRoutine
    private let bubbleOutcome: () -> BubblePokeResult
    private var manualNapUntil: Date?
    private var performanceTimer: DispatchWorkItem?
    private var bedtimeTimer: DispatchWorkItem?
    private var sleepyOrigin: String?
    private let speech = AVSpeechSynthesizer()
    private let automaticRoaming: Bool
    private var isAwake: Bool { !systemSleeping && !screenSleeping }
    private var available: Bool {
        isAwake && visible && !riceGameActive && !pet.dragging && NSEvent.pressedMouseButtons == 0 && chatPanel?.window.isVisible != true
    }
    private var diaryTask: URLSessionDataTask?
    private var diaryEpoch = UUID()
    private var diaryRetry = Date.distantPast
    private var diaryNote = ""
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
    var riceGameActive: Bool { pet.riceBowl != nil }
    private var riceSession: String?
    private var riceMove: String?
    private var riceChase: String?
    private var riceCatch: String?
    private var chasedThisGame = false
    private var caughtThisGame = false
    private var walk: String?
    private var bubble: String?
    init(pet: PetController, journal: Journal, persona: Persona, character: String, chatStore: ChatSettingsStore, transport: URLSessionConfiguration = .ephemeral, scheduleStrolls: Bool = true,
         meals: MealRoutine = MealRoutine(), invitations: PlayInvitation = PlayInvitation(defaults:.standard),
         invitationClock: @escaping () -> Date = Date.init, bubbleOutcome: @escaping () -> BubblePokeResult = { .draw() }) {
        self.meals = meals
        self.invitations = invitations
        self.invitationClock = invitationClock
        self.bubbleOutcome = bubbleOutcome
        self.automaticRoaming = scheduleStrolls
        self.character = character
        self.chatStore = chatStore
        self.transport = transport
        self.persona = persona
        self.pet = pet
        self.journal = journal
        self.lifeDestination = try? journal.lifeDestination()
        super.init()
        ProtocolIO.shared.companion = self
        pet.companionMenu = { [weak self] in self?.menu() ?? NSMenu() }
        pet.statusDetail = ""
        pet.statusMessage = ""
        pet.apply(["kind":"config","scale":0.5,"soundEnabled":false,"dragPhysics":false,"slingshot":false])
        status.menu = NSMenu()
        status.menu?.delegate = self
        refresh()
        if scheduleStrolls {
            pet.onRoamStep = { [weak self] from, to in
                self?.roamed(from:from,to:to,pointer:NSEvent.mouseLocation)
            }
            menuTimer = Timer.scheduledTimer(withTimeInterval:30, repeats:true) { [weak self] _ in self?.heartbeat() }
            menuTimer?.tolerance = 2
            stroll = Timer.scheduledTimer(withTimeInterval: persona.card.strollInterval, repeats: true) { [weak self] _ in
                self?.attemptStroll()
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.willSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(waking), name: NSWorkspace.didWakeNotification, object: nil)
        center.addObserver(self, selector: #selector(sleeping), name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.addObserver(self, selector: #selector(waking), name: NSWorkspace.screensDidWakeNotification, object: nil)
    }
    func launch() {
        if journal.mode == .active, let clock = try? journal.savedLifeClock() {
            life = clock
            if let saved = try? journal.savedLifeFields(), saved["thought"] != nil { lifeFields = saved }
            if lifeDestination != nil, let allowed = try? journal.savedLifeFields(underCurrentGrant:true) {
                previousRemoteDecision = LifeDecision(record:allowed)
            }
        }
        pet.show()
        let launched = event(.launched,actor:.system)
        observeCurrentClip(parent:launched)
        if automaticRoaming { _ = tryMeal(at:Date(),parent:launched) }
        scheduleInvitationDeadline()
    }
    func applicationWillTerminate(_ notification: Notification) { cancelLifeRequest(); endRiceGame("quit"); event(.quit, actor: .system) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !visible { toggleVisible() }
        return true
    }
    @objc func sleeping(_ notification: Notification) {
        let wasAwake = isAwake
        if notification.name == NSWorkspace.willSleepNotification { systemSleeping = true }
        else { screenSleeping = true }
        if wasAwake {
            dismissInvitation()
            clearDragContext()
            cancelLifeRequest()
            endRiceGame("display_sleep")
            behavior.prepareForWake()
            interruptPerformance()
            cancelRoute()
            event(.displaySleep, actor:.system)
        }
    }
    @objc func waking(_ notification: Notification) {
        let display = notification.name == NSWorkspace.screensDidWakeNotification
        if !display { systemSleeping = false }
        screenSleeping = false
        guard isAwake, behavior.welcome(at:ProcessInfo.processInfo.systemUptime) else { return }
        let source = display ? "screen" : "system"
        let root = event(.displayWake,actor:.system,detail:["source":source])
        if visible && !pet.dragging {
            interruptPerformance()
            cancelRoute()
            perform(.welcome,reason:source,parent:root,line:display ? "用户你来了！" : "欢迎回家！")
        }
    }
    private func write(_ body: () throws -> Void) {
        do { try body() }
        catch { failed = true; refresh() }
    }
    @discardableResult
    private func event(_ kind: Journal.Kind, actor: Journal.Actor = .pet, parent: String? = nil,
                       before: String? = nil, detail: [String:String] = [:]) -> String? {
        if let key = LifeInteractions.key(kind, detail:detail), journal.mode != .paused, journal.mode != .ended {
            recentInteractions[key] = min(99, recentInteractions[key, default:0] + 1)
        }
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
        dismissInvitation()
        clearDragContext()
        resetLifeContext()
        lifeFields = [:]
        lifeDestination = try? journal.lifeDestination()
        invalidateDiary()
        cancelBedtime()
        behavior = PetBehavior()
        life = LifeClock()
        expressed = nil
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
        riceSession = nil
        riceMove = nil
        riceChase = nil
        riceCatch = nil
        chasedThisGame = false
        caughtThisGame = false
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
        performanceTimer?.cancel()
        performanceTimer = nil
        if clip != "blanket_sleep" { manualNapUntil = nil }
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
        if let line = response.line { say(line,parent:decision) }
        if input == .stroll {
            walk = decision
            pet.apply(["kind":"walk","clip":response.clip,"visitPointer":automaticRoaming && Int.random(in:0..<3) == 0])
        }
    }
    func attemptStroll() {
        let resting = lifeFields.isEmpty ? life.activity == .dreaming : lifeFields["clip"] == "nap"
        guard !riceGameActive, isAwake, behavior.nextSleepUptime == nil, !resting, roamingEnabled, visible, chatPanel?.window.isVisible != true, state == "idle", !pet.dragging else { return }
        respond(.stroll, parent: event(.stroll))
    }
    func receive(_ message: [String: Any]) {
        if message["kind"] as? String == "pass" {
            if pet.model.held {
                finishClip()
            } else { effect(.animationPass, parent: animation) }
            return
        }
        guard message["kind"] as? String == "input" else { return }
        switch message["type"] as? String {
        case "rice-moved":
            riceMove = event(.riceMoved,actor:.participant,parent:riceSession)
        case "rice-chase":
            chasedThisGame = true
            riceChase = event(.chaseStarted,parent:riceMove)
            play("stroll_run",parent:riceChase,loop:true)
        case "rice-reached":
            caughtThisGame = true
            riceCatch = event(.riceReached,parent:riceChase)
            let before = persona.projected().mood
            _ = persona.react(.play)
            effect(.personaDecision,parent:riceCatch,detail:[
                "input":"play","mood_before":before,"mood_after":persona.mood,
                "profile":persona.card.id,"version":persona.card.version,"clip":"stroll_run"
            ].merging(persona.appraisal) { first,_ in first })
        case "rice-settled":
            play("idle",parent:riceCatch,loop:true,completed:true)
        case "rice-cancel": endRiceGame("menu",actor:.participant)
        case "rice-display-changed": endRiceGame("display_changed")
        case "press":
            endRiceGame("pet_touch",actor:.participant)
            cancelBedtime()
            if state == "blanket_sleep", message["region"] as? String != "sleep_bubble" { interruptPerformance() }
            press = event(.pressBegan, actor: .participant)
            pressTime = press == nil ? nil : ProcessInfo.processInfo.systemUptime
            cancelRoute()
        case "sleep-bubble-pop":
            guard state == "blanket_sleep", isAwake, visible else { return }
            let root = event(.sleepBubblePopped,actor:.participant,parent:press)
            press = nil
            pressTime = nil
            behavior.breakHeadStreak()
            switch bubbleOutcome() {
            case .wake:
                cancelBedtime()
                pet.dismissCharacterLine()
                perform(.bubbleWake,reason:"sleep_bubble_wake",parent:root)
            case .sleepTalk(let line):
                say(line,parent:root,voiced:true,dream:true)
            }
        case "click":
            guard let region = message["region"] as? String, ["head_pat","poke","tail"].contains(region),
                  let input = Persona.Input(rawValue: region) else { return }
            dismissInvitation()
            var fields = ["region":region]
            if let start = pressTime { fields["duration_ms"] = String(Int(1000 * (ProcessInfo.processInfo.systemUptime - start))) }
            let root = event(.touch, actor: .participant, parent: press, detail: fields)
            press = nil
            pressTime = nil
            if input == .head_pat {
                if behavior.headPat(at:ProcessInfo.processInfo.systemUptime) {
                    perform(.anger,reason:"head_streak",parent:root)
                } else if state != "angry" {
                    respond(input,parent:root)
                }
            } else {
                behavior.breakHeadStreak()
                if input == .poke && behavior.bodyPokes.register(at:ProcessInfo.processInfo.systemUptime) {
                    perform(.irritation,reason:"repeat_poke",parent:root)
                } else if input != .poke || state != "angry" {
                    respond(input,parent:root)
                }
            }
            if !isMuted { NSSound.beep(); effect(.soundRequested, parent: root) }
        case "drag-start":
            let now = invitationClock()
            draggedAfterInvitation = invitations.consume(at:now)
            trendAtPickup = persona.dragTrend()
            interruptPerformance()
            behavior.breakHeadStreak()
            behavior.resetApproach()
            drag = event(.drag, actor: .participant, parent: press)
            dragTime = drag == nil ? nil : ProcessInfo.processInfo.systemUptime
            press = nil
            pressTime = nil
            respond(.drag, parent: drag)
        case "drag-end":
            var fields: [String:String] = [:]
            if let start = dragTime { fields["duration_ms"] = String(Int(1000 * (ProcessInfo.processInfo.systemUptime - start))) }
            if draggedAfterInvitation { fields["invitation_event"] = invitationEvent }
            let root = event(.dragRelease, actor: .participant, parent: drag, detail: fields)
            dragTime = nil
            drag = nil
            let repeated = behavior.completedDrags.register(at:ProcessInfo.processInfo.systemUptime)
            if draggedAfterInvitation {
                perform(.ignoredPlay,reason:"ignored_play",parent:root)
                invitationEvent = nil
            } else if trendAtPickup > 0 {
                perform(.dragExcitement,reason:"drag_excitement",parent:root)
            } else if trendAtPickup < 0 {
                perform(.dragDistress,reason:"drag_distress",parent:root)
            } else if repeated {
                perform(.fear,reason:"repeat_drag",parent:root)
            } else {
                respond(.drop, parent:root)
            }
            clearDragContext()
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
            item(riceGameActive ? "结束陪玩" : "陪大肥鱼玩", #selector(toggleRiceGame))
            if invitations.pending(at:invitationClock()) { item("这次不陪玩", #selector(declinePlay)) }
            item("喂一口点心", #selector(feed))
            item("打个盹", #selector(nap))
        }
        item(roamingEnabled ? "暂停全屏漫游" : "开启全屏漫游", #selector(toggleRoaming))
        if !riceGameActive && roamingEnabled && visible && chatPanel?.window.isVisible != true && state == "idle" { item("现在去散步", #selector(walkNow)) }
        item(isMuted ? "开启角色语音与触摸提示音" : "关闭角色语音与触摸提示音", #selector(mute))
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
    @objc func toggleRiceGame() {
        if riceGameActive { endRiceGame("menu",actor:.participant); return }
        guard isAwake, visible, !pet.dragging, pet.showRiceBowl() else { return }
        chatPanel?.window.close()
        interruptPerformance()
        cancelRoute()
        behavior.breakHeadStreak()
        chasedThisGame = false
        caughtThisGame = false
        var fields: [String:String] = [:]
        if invitations.consume(at:invitationClock()) {
            fields["invitation"] = "accepted"
            fields["invitation_event"] = invitationEvent
        }
        dismissInvitation()
        riceSession = event(.playStarted,actor:.participant,detail:fields)
        if state != "idle" { play("idle",parent:riceSession,loop:true) }
    }
    private func endRiceGame(_ reason:String,actor:Journal.Actor = .system) {
        guard riceGameActive else { return }
        pet.dismissRiceBowl()
        let end = event(.playEnded,actor:actor,parent:riceSession,detail:["reason":reason])
        if state == "stroll_run" { play("idle",parent:end,loop:true) }
        if reason == "menu", actor == .participant, chasedThisGame, !caughtThisGame {
            perform(.disappointment,reason:"missed_rice",parent:end)
        }
        riceSession = nil
        riceMove = nil
        riceChase = nil
        riceCatch = nil
    }
    @objc func walkNow() {
        guard !riceGameActive, roamingEnabled, visible, chatPanel?.window.isVisible != true, state == "idle", !pet.dragging else { return }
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
        if wasVisible { dismissInvitation(); clearDragContext(); endRiceGame("hidden",actor:.participant); interruptPerformance(); behavior.breakHeadStreak(); behavior.resetApproach(); cancelRoute(); chatPanel?.window.close() }
        pet.setCompanionVisible(!wasVisible)
        event(wasVisible ? .hidden : .shown, actor: .participant)
    }
    @objc func feed() { dismissInvitation(); endRiceGame("feed",actor:.participant); interruptPerformance(); behavior.breakHeadStreak(); cancelRoute(); respond(.feed, parent: event(.feed, actor: .participant)) }
    @objc func nap() {
        dismissInvitation()
        endRiceGame("nap",actor:.participant)
        interruptPerformance()
        behavior.breakHeadStreak()
        cancelRoute()
        perform(.sleep,reason:"menu_nap",parent:event(.sleep,actor:.participant))
        manualNapUntil = Date().addingTimeInterval(5 * 60)
    }
    @objc func mute() { isMuted.toggle(); if isMuted { speech.stopSpeaking(at:.immediate) }; event(isMuted ? .mute : .unmute, actor: .participant) }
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
            self.dismissInvitation()
            _ = self.persona.react(.chat)
            return (self.persona.projected(), self.state, self.lifeFields["activity"] ?? self.life.activity?.label)
        }
        service.invitationReply = { [weak self] text in
            let reply = text.trimmingCharacters(in:.punctuationCharacters.union(.whitespacesAndNewlines))
            guard ["不陪玩","这次不陪玩","不玩","先不玩","现在不玩"].contains(reply) else { return nil }
            return self?.declinePendingInvitation()
        }
        service.record = { [weak self] kind,parent,fields in
            let actor: Journal.Actor = [.chatOpened,.chatSent].contains(kind) ? .participant : (kind == .chatReceived ? .pet : .system)
            return self?.event(kind, actor:actor, parent:parent, detail:fields)
        }
        return service
    }()
    private(set) var chatPanel: ChatWindow?
    @objc func openChat() {
        endRiceGame("chat",actor:.participant)
        if !visible { toggleVisible() }
        interruptPerformance()
        behavior.breakHeadStreak()
        cancelRoute()
        if chatPanel == nil { chatPanel = ChatWindow(chat:chat) { [weak self] in self?.showSettings() } }
        chatPanel?.show(beside:pet)
    }
    private func showSettings() { openDashboard(settings:true) }
    lazy var web = ResearchWeb(journal:journal, chat:chat, diaryAction:{ [unowned self] action in try self.diaryAction(action) },
                               lifeAction:{ [unowned self] in try self.lifeAction($0) },
                               settingsChanged:{ [unowned self] in self.providerChanged() }) { [weak self] in self?.dashboardStatus() ?? [:] }
    private func dashboardStatus() -> [String:Any] {
        let live = persona.projected()
        return ["mode":journal.mode.rawValue,"failed":failed,"clip":state,"visible":visible,"roaming":roamingEnabled,
                "mood":live.mood,"valence":live.valence,"pad":[live.pad.x,live.pad.y,live.pad.z],"emotions":live.emotions,
                "lifeActivity":lifeFields["activity"] ?? life.activity?.label ?? "等待生活节拍","nextTick":life.next == .distantPast ? 0 : life.next.timeIntervalSince1970,
                "lifeDecision":lifeFields,"lifeRemoteEnabled":lifeDestination != nil,"lifeBusy":lifeBusy,"lifeNote":lifeNote,
                "lastPulse":lastPulse?.timeIntervalSince1970 ?? 0,"expression":live.expression.clip,
                "emotionClips":live.card.emotionClips,"moodClips":live.card.moodClips,
                "diaryNote":diaryNote,"diaryBusy":diaryTask != nil,"diaryDestination":(try? journal.diaryDestination()) ?? "",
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
            "用于检查桌宠交互。仅当前 Mac 账户可访问。保存随机代号、会话、时间、心跳、生活节拍、动作、人格版本、模拟状态、角色固定台词及绘制回调，可在接口设置中另外选择记录对话事件。试记不保存聊天原文、鼠标坐标或屏幕内容。联网对话需单独授权。自今天起最多记录 14 天，存于个人应用支持目录「DafeiyuResearch」内，保留至你删除。可随时暂停、删除或继续只玩桌宠。",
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

extension Companion {
    func heartbeat(at now: Date = Date(), forceLife: Bool = false) {
        guard isAwake else { return }
        lastPulse = now
        let time = now.timeIntervalSince1970
        persona = persona.projected(at:time)
        let pulse = event(.heartbeat, actor:.system, detail:["mood":persona.mood,"valence":String(persona.valence)])
        if forceLife && !lifeBusy { life.next = .distantPast }
        if state == "blanket_sleep",
           manualNapUntil.map({ now >= $0 }) ?? !PetBehavior.isSleepyTime(at:now) { interruptPerformance() }
        if available && state == "idle" {
            let uptime = ProcessInfo.processInfo.systemUptime
            if tryMeal(at:now,parent:pulse) {
                // Give a due meal the idle slot before roaming or drowsiness.
            } else if behavior.angerChanged(isAngry:persona.isAngry,at:uptime) {
                perform(.anger,reason:"angry_mood",parent:pulse,appraise:false)
            } else if tryBedtime(uptime:uptime) {
                // The selected sleep transition owns this heartbeat.
            } else if behavior.shouldYawn(at:now) {
                beginSleepy(parent:pulse,uptime:uptime)
            } else {
                checkInvitation(at:invitationClock(),approached:false,parent:pulse)
            }
        }
        if !lifeBusy {
            let hour = Calendar.current.component(.hour,from:now)
            if let activity = life.tick(at:now,hour:hour,feeling:persona.expression.key,valence:persona.valence) {
                startLife(activity, at:now, hour:hour, parent:pulse)
            } else if available && state == "idle" {
                let expression = persona.expression
                if expressed != expression.key && !Persona.isBehaviorClip(expression.clip) {
                    let intent = effect(.expression,parent:pulse,detail:["basis":expression.key,"clip":expression.clip])
                    if expression.clip != "idle" { play(expression.clip,parent:intent) }
                    expressed = expression.key
                }
            }
        }
        if journal.mode == .active, !failed, diaryTask == nil, now >= diaryRetry {
            do { try startDiary(manual:false) }
            catch { diaryNote = "自动写作暂缓，可在日记页重试。"; diaryRetry = now.addingTimeInterval(900) }
        }
        refresh()
    }
    private func invalidateDiary() {
        diaryEpoch = UUID()
        diaryTask?.cancel()
        diaryTask = nil
        diaryRetry = .distantPast
        diaryNote = ""
    }
    private func cancelLifeRequest() {
        lifeEpoch = UUID()
        if lifeTask != nil && reviewCompletion == nil { life.next = .distantPast }
        lifeTask?.cancel()
        lifeTask = nil
        if reviewCompletion != nil { finishReview(.failure(ChatIssue("cancelled","这次陪玩回看已取消。"))) }
    }
    private func resetLifeContext() {
        cancelLifeRequest()
        recentInteractions.removeAll()
        previousRemoteDecision = nil
        lifeNote = ""
    }
    private func providerChanged() {
        invalidateDiary()
        resetLifeContext()
        if let destination = lifeDestination {
            let config = try? chat.config()
            if config?.ready != true || config?.base != destination {
                lifeDestination = nil
                write { try journal.allowLife(destination:nil) }
            }
        }
    }
    func lifeAction(_ action: String) throws -> String {
        switch action {
        case "enable":
            let config = try chat.config()
            guard config.ready else { throw ChatIssue("off","请先在「对话接口」中保存并启用模型。") }
            if lifeDestination != config.base {
                try journal.allowLife(destination:config.base)
                resetLifeContext()
                lifeDestination = config.base
            }
            return "已允许大肥鱼在生活节拍时联系当前模型。"
        case "disable":
            try journal.allowLife(destination:nil)
            lifeDestination = nil
            resetLifeContext()
            return "已切换到本地生活节拍。"
        case "tick":
            guard isAwake else { throw ChatIssue("sleeping","屏幕唤醒后可以更新生活。") }
            guard !lifeBusy else { return "大肥鱼正在想这一刻要做什么。" }
            heartbeat(forceLife:true)
            return lifeNote
        case "play-review":
            try beginPlayReview { _ in }
            return lifeNote
        default: throw Journal.Failure()
        }
    }
    func reviewLastPlay(done: @escaping (Result<String,Error>) -> Void) {
        do { try beginPlayReview(done:done) }
        catch { done(.failure(error)) }
    }
    private func finishReview(_ result: Result<String,Error>) {
        if reviewLock >= 0 { close(reviewLock); reviewLock = -1 }
        let completion = reviewCompletion
        reviewCompletion = nil
        switch result {
        case .success: lifeNote = "大肥鱼对刚才陪玩的心里话已记入行为日志。"
        case .failure(let error): lifeNote = error.localizedDescription
        }
        completion?(result)
    }
    private func beginPlayReview(done: @escaping (Result<String,Error>) -> Void) throws {
        guard isAwake, journal.mode == .active, !failed else {
            throw ChatIssue("review_off","请在屏幕唤醒且本地试记正常记录时回看。")
        }
        guard !riceGameActive else { throw ChatIssue("playing","请先结束这一局陪玩。") }
        guard !lifeBusy else { throw ChatIssue("busy","请等当前生活节拍结束。") }
        // A second open copy of the pet must not send the same paid request.
        let fd = open(journal.folder.appendingPathComponent(".play-review.lock").path,O_CREAT|O_RDWR|O_CLOEXEC,0o600)
        guard fd >= 0 else { throw Journal.Failure() }
        guard flock(fd,LOCK_EX|LOCK_NB) == 0 else {
            close(fd); throw ChatIssue("busy","大肥鱼正在回看一局陪玩。")
        }
        reviewLock = fd
        reviewCompletion = done
        let epoch = lifeEpoch
        do {
            let round = try PlayRound.latest(journal:journal,baseline:persona) { version in
                guard version == "2.6-alma-life", let url = Bundle.main.url(forResource:"persona-2.6",withExtension:"json") else { return nil }
                return try Persona(data:Data(contentsOf:url), clips:Set(self.pet.model.clips.keys))
            }
            let prior = try journal.rows(matching:round.source,only:[.lifeTick])
            for row in prior {
                guard let data = row["event_payload"]?.data(using:.utf8),
                      let saved = try? JSONDecoder().decode([String:String].self,from:data),
                      saved["source"] == "model", saved["reference_event"] == round.source,
                      let id = row["event_id"] else { continue }
                finishReview(.success(id))
                return
            }
            let config = try chat.config()
            guard config.ready, let endpoint = URLComponents(string:config.base), endpoint.scheme?.lowercased() == "https",
                  endpoint.host?.lowercased() == "api.deepseek.com", endpoint.port == nil || endpoint.port == 443 else {
                throw ChatIssue("provider","请先在大肥鱼的对话接口中启用已配置的官方 DeepSeek 服务。")
            }
            guard epoch == lifeEpoch else { return }
            guard journal.mode == .active else { throw ChatIssue("off","这次试记已停止。") }
            let context = LifeTickContext(persona:round.persona,previous:nil,hour:Calendar.current.component(.hour,from:round.end),
                                          interactions:round.counts,currentClip:"idle",playing:false,reviewedPlay:true)
            guard let parent = event(.heartbeat,actor:.participant,detail:["trigger":"play_review","reference_event":round.source]) else {
                throw Journal.Failure()
            }
            lifeNote = "大肥鱼正在回想刚结束的陪玩。"
            lifeTask = try chat.decideLife(context,using:config) { [weak self] result in
                guard let self, self.lifeEpoch == epoch else { return }
                self.lifeTask = nil
                do {
                    guard self.journal.mode == .active, !self.failed else { throw ChatIssue("off","这次试记已停止。") }
                    let decision = try result.get()
                    var fields = ["trigger":"play_review","reference_event":round.source,
                                  "round_end":ISO8601DateFormatter().string(from:round.end),"round_mood":round.persona.mood,
                                  "catch_joy_before":String(round.catchJoyBefore),"catch_joy_after":String(round.catchJoyAfter),
                                  "round_joy":String(round.persona.emotions["joy",default:0]),
                                  "round_emotion_strength":String(round.persona.emotions[decision.emotion,default:0])]
                    if round.persona.tracksValence { fields["round_valence"] = String(round.persona.valence) }
                    guard let id = self.applyLife(decision,source:"model",cues:round.counts,parent:parent,at:Date(),
                                                  model:config.model,additional:fields) else { throw Journal.Failure() }
                    self.finishReview(.success(id))
                } catch { self.finishReview(.failure(error)) }
            }
        } catch {
            // A synchronous rejection is returned through the caller's normal error path.
            guard lifeEpoch == epoch else { return }
            reviewCompletion = nil
            finishReview(.failure(error))
            throw error
        }
    }
    private func startLife(_ activity: LifeActivity, at now: Date, hour: Int, parent: String?) {
        let cues = recentInteractions
        recentInteractions.removeAll()
        let local = LifeInteractions.localDecision(activity:activity,feeling:persona.expression.key,cues:cues,playing:riceGameActive,currentClip:state,valence:persona.valence)
        let mode = journal.mode
        guard let destination = lifeDestination, mode != .paused, mode != .ended else {
            lifeNote = (mode == .paused || mode == .ended) ? "试记暂停或结束期间使用本地节拍。" : "生活状态已在本机更新。"
            applyLife(local,source:"local",cues:cues,parent:parent,at:now)
            return
        }
        do {
            let config = try chat.config()
            guard config.ready, config.base == destination else { throw ChatIssue("changed","当前模型服务需要重新授权。") }
            let context = LifeTickContext(persona:persona,previous:previousRemoteDecision,hour:hour,interactions:cues,currentClip:state,playing:riceGameActive)
            let epoch = lifeEpoch
            lifeNote = "大肥鱼正在想这一刻要做什么。"
            lifeTask = try chat.decideLife(context,using:config) { [weak self] result in
                guard let self, self.lifeEpoch == epoch, self.lifeDestination == destination else { return }
                self.lifeTask = nil
                guard self.journal.mode == mode else { return }
                switch result {
                case .success(let decision):
                    self.previousRemoteDecision = decision
                    self.lifeNote = "已收到模型的生活决定。"
                    self.applyLife(decision,source:"model",cues:cues,parent:parent,at:Date(),model:config.model)
                case .failure(let error):
                    self.previousRemoteDecision = local
                    self.lifeNote = "本次采用本地决定。" + error.localizedDescription
                    self.applyLife(local,source:"fallback",cues:cues,parent:parent,at:Date(),model:config.model)
                }
            }
        } catch {
            previousRemoteDecision = local
            lifeNote = "本次采用本地决定。" + error.localizedDescription
            applyLife(local,source:"fallback",cues:cues,parent:parent,at:now)
        }
    }
    @discardableResult
    private func applyLife(_ decision: LifeDecision, source: String, cues: [String:Int], parent: String?, at now: Date,
                           model: String? = nil, additional: [String:String] = [:]) -> String? {
        let before = persona.projected(at:now.timeIntervalSince1970)
        persona.live(emotion:decision.emotion,strength:decision.strength,at:now.timeIntervalSince1970)
        let canPresent = available && state == "idle" && LifeDecision.clips[decision.clip] != nil
        let presentation: String
        if canPresent { presentation = "已请求播放，尚无首帧记录" }
        else if riceGameActive { presentation = "正在陪玩，继续当前游戏动作" }
        else if !visible { presentation = "桌宠已收起，本次仅更新生活状态" }
        else { presentation = "保留当前动作，本次仅更新生活状态" }
        let tickID = UUID().uuidString
        var fields = ["activity":decision.state, "thought":decision.thought, "action":decision.action,
                      "emotion":decision.emotion, "strength":String(decision.strength), "clip":decision.clip,
                      "source":source, "influences":LifeInteractions.summary(cues), "presentation":presentation,
                      "mood_before":before.mood, "mood":persona.mood, "current_clip":state,
                      "valence_before":String(before.valence), "valence_after":String(persona.valence),
                      "prior_strength":String(before.emotions[decision.emotion,default:0]),
                      "next_at":String(life.next.timeIntervalSince1970), "tick_id":tickID,
                      "active_strength":String(persona.emotions[decision.emotion,default:0])]
        if let model { fields["model"] = model; fields["prompt"] = LifeTickContext.promptVersion }
        fields.merge(additional) { existing,_ in existing }
        lifeFields = fields
        let id = effect(.lifeTick,parent:parent,detail:fields)
        expressed = persona.expression.key
        guard canPresent else { return id }
        let intent = effect(.expression,parent:id,detail:["basis":decision.emotion,"clip":decision.clip])
        if decision.clip == "idle" { play("idle",parent:intent,loop:true) }
        else { showBehaviorClip(decision.clip,parent:intent) }
        let onDraw = pet.onPetDraw
        pet.onPetDraw = { [weak self] in
            onDraw?()
            guard let self, self.lifeFields["tick_id"] == tickID else { return }
            let shown = "已在桌面绘制动作首帧"
            self.lifeFields["presentation"] = shown
            if let id { self.write { try self.journal.confirmLifeFrame(id:id,presentation:shown) } }
        }
        return id
    }
    func diaryAction(_ action: String) throws -> String {
        switch action {
        case "enable":
            let config = try chat.config()
            guard config.ready else { throw ChatIssue("no_model","先在对话接口中配置并启用模型。") }
            guard journal.mode == .active else { throw ChatIssue("off","请先在鲸菜单开启或恢复本地试记。") }
            if try journal.diaryDestination() != config.base {
                invalidateDiary()
                try journal.allowDiary(destination:config.base)
            }
            return "已启用。从现在起记录的动作可以写进日记。"
        case "disable":
            invalidateDiary()
            try journal.allowDiary(destination:nil)
            return "已停止日记写作。"
        case "write":
            try startDiary(manual:true)
            return diaryNote
        default: throw Journal.Failure()
        }
    }
    private func startDiary(manual: Bool) throws {
        guard diaryTask == nil else { return }
        guard !failed, journal.mode == .active, let destination = try journal.diaryDestination() else {
            if manual { throw ChatIssue("off","请先启用试记和日记写作。") }
            return
        }
        let config = try chat.config()
        guard config.ready, config.base == destination else {
            if manual { throw ChatIssue("changed","请检查模型设置，并为当前服务重新启用写作。") }
            return
        }
        let today = journal.studyDay
        let end = manual || journal.enrollmentHour >= 23 ? today : today - 1
        guard end >= 1 else { return }
        for day in (manual ? today : 1)...end {
            guard let draft = try journal.draft(day:day,destination:destination,manual:manual) else { continue }
            let epoch = diaryEpoch
            diaryNote = "大肥鱼正在写第 " + String(day) + " 天的日记。"
            diaryTask = try chat.writeDiary(draft,using:config) { [weak self] result in
                guard let self, self.diaryEpoch == epoch else { return }
                self.diaryTask = nil
                guard self.journal.mode == .active, !self.failed else { self.diaryNote = ""; return }
                do {
                    let lines = try result.get()
                    try self.journal.saveDiary(draft,lines:lines,destination:destination,model:config.model)
                    self.diaryNote = "日记已写好。"
                } catch {
                    self.diaryRetry = Date().addingTimeInterval(900)
                    self.diaryNote = "这次没写完，稍后会重试，也可以手动再试。"
                }
            }
            return
        }
        if manual { diaryNote = "今天还没有新的可写事件。摸摸我，或者喂我一口点心吧。" }
    }
}

extension Companion {
    private func say(_ line: String, parent: String?, voiced: Bool = false, dream: Bool = false) {
        endBubble("replaced")
        bubble = effect(.bubbleRequested,parent:parent,detail:["line":line])
        pet.apply(["kind":"say","message":line])
        guard pet.currentCard()?.title == line && visible else { endBubble("not_presented"); return }
        let id = bubble
        pet.onBubbleDraw = { [weak self] in
            guard let self else { return }
            let drawn = self.effect(.bubbleDrawn,parent:id)
            if dream { self.effect(.dreamTalkDisplayed,parent:drawn) }
        }
        pet.onOverlayClear = { [weak self] in self?.endBubble("expired") }
        if voiced && !isMuted {
            let utterance = AVSpeechUtterance(string:line)
            utterance.voice = AVSpeechSynthesisVoice(language:"zh-CN")
            speech.stopSpeaking(at:.immediate)
            speech.speak(utterance)
            effect(.soundRequested,parent:parent,detail:["reason":"character_voice"])
        }
    }

    @discardableResult
    private func perform(_ input: Persona.Input, reason: String, parent: String?,
                         line: String? = nil, appraise: Bool = true) -> String? {
        let before = persona.projected()
        let response = appraise ? persona.react(input) : persona.response(for:input)
        let trigger = event(.behaviorTriggered,parent:parent,detail:["reason":reason,"clip":response.clip])
        var detail = ["input":input.rawValue,"clip":response.clip,"profile":persona.card.id,"version":persona.card.version,
                      "sha256":persona.revision,"mood_before":before.mood,"mood_after":persona.mood]
        if appraise { detail.merge(persona.appraisal) { saved,_ in saved } }
        else {
            detail["rule"] = reason
            detail["emotion"] = response.emotion
            // Expressing a feeling already present creates no new mood impulse.
            detail["valence_before"] = String(before.valence)
            detail["valence_after"] = String(before.valence)
        }
        let decision = effect(.personaDecision,parent:trigger,detail:detail)
        showBehaviorClip(response.clip,parent:decision)
        if let text = line ?? response.line { say(text,parent:decision,voiced:true) }
        if input == .anger {
            _ = behavior.angerChanged(isAngry:true,at:ProcessInfo.processInfo.systemUptime)
            cancelBedtime()
        }
        return decision
    }

    private func showBehaviorClip(_ clip: String, parent: String?) {
        play(clip,parent:parent)
        // With reduced motion AppKit shows one still; the same sequence still advances.
        if pet.reducedMotion && pet.model.held {
            let timer = DispatchWorkItem { [weak self] in
                guard let self, self.state == clip, self.pet.model.held else { return }
                self.finishClip()
            }
            performanceTimer = timer
            DispatchQueue.main.asyncAfter(deadline:.now()+1.5,execute:timer)
        }
    }
    private func finishClip() {
        let completed = state
        let ended = effect(.animationEnded,parent:animation)
        switch state {
        case "meal_rice":
            let finished = effect(.mealFinished,parent:ended)
            play("idle",parent:effect(.idleReturned,parent:finished),loop:true)
        case "sleepy":
            showBehaviorClip("yawn",parent:ended)
        case "blanket_sleep":
            break   // Keep the last covered pose until interrupted or the window ends.
        default:
            play("idle",parent:effect(.idleReturned,parent:ended),loop:true)
            if completed == "yawn" { _ = tryBedtime(uptime:ProcessInfo.processInfo.systemUptime) }
        }
    }
    @discardableResult
    private func tryMeal(at date: Date, parent: String?) -> Bool {
        guard available, state == "idle", let meal = meals.takeIfDue(at:date) else { return false }
        cancelBedtime()
        perform(.meal,reason:"mealtime_" + meal.rawValue,parent:parent)
        return true
    }
    private func cancelBedtime() {
        bedtimeTimer?.cancel()
        bedtimeTimer = nil
        sleepyOrigin = nil
        behavior.cancelSleep()
    }
    private func interruptPerformance() {
        cancelBedtime()
        if Persona.isBehaviorClip(state) {
            let root = event(.idleReturned,actor:.system,parent:animation,detail:["reason":"performance_interrupted"])
            play("idle",parent:root,loop:true)
            pet.dismissCharacterLine()
            speech.stopSpeaking(at:.immediate)
        }
    }
    func roamed(from: CGPoint, to: CGPoint, pointer: CGPoint) {
        guard available, state == "stroll_walk" || state == "stroll_run" else { return }
        _ = behavior.approach(distance:hypot(from.x-pointer.x,from.y-pointer.y),petMoved:false)
        guard behavior.approach(distance:hypot(to.x-pointer.x,to.y-pointer.y),petMoved:from != to) else { return }
        checkInvitation(at:invitationClock(),approached:true,parent:walk)
    }
    private func clearDragContext() {
        draggedAfterInvitation = false
        trendAtPickup = 0
    }
    private func dismissInvitation() {
        invitations.dismiss()
        invitationEvent = nil
    }
    @objc private func declinePlay() { _ = declinePendingInvitation() }
    private func declinePendingInvitation() -> String? {
        guard invitations.consume(at:invitationClock()) else { return nil }
        finishInvitation(input:.declinedPlay,result:"declined",reason:"declined_play",actor:.participant)
        return persona.response(for:.declinedPlay).line
    }
    private func finishInvitation(input:Persona.Input,result:String,reason:String,actor:Journal.Actor) {
        var fields = ["result":result]
        fields["invitation_event"] = invitationEvent
        invitationEvent = nil
        let reply = event(.playInvitationReply,actor:actor,detail:fields)
        cancelRoute()
        perform(input,reason:reason,parent:reply)
    }
    private func checkInvitation(at now:Date,approached:Bool,parent:String?) {
        if invitations.expireIfUnanswered(at:now) {
            finishInvitation(input:.unansweredPlay,result:"unanswered",reason:"unanswered_play",actor:.system)
            return
        }
        guard invitations.requestDue(at:now,approached:approached,roll:Double.random(in:0..<1)) else { return }
        cancelRoute()
        cancelBedtime()
        invitationEvent = perform(.dependency,reason:approached ? "pet_approached_pointer" : "invitation_due",parent:parent)
        scheduleInvitationDeadline()
    }
    private func scheduleInvitationDeadline() {
        guard automaticRoaming else { return }
        invitationTimer?.invalidate()
        invitationTimer = Timer.scheduledTimer(withTimeInterval:max(0.1,invitations.nextDeadline.timeIntervalSinceNow),repeats:false) { [weak self] _ in
            guard let self, self.available, ["idle","stroll_walk","stroll_run"].contains(self.state) else { return }
            self.checkInvitation(at:self.invitationClock(),approached:false,parent:self.walk)
        }
    }
    func beginSleepy(parent: String?, uptime: TimeInterval, roll: Double = Double.random(in:0..<1),
                     delay: TimeInterval = Double.random(in:45...240)) {
        cancelBedtime()
        sleepyOrigin = perform(.drowsiness,reason:"sleepy_window",parent:parent)
        behavior.sleepyStarted(at:uptime,roll:roll,delay:delay)
        guard let due = behavior.nextSleepUptime else { return }
        let timer = DispatchWorkItem { [weak self] in
            guard let self else { return }
            _ = self.tryBedtime(uptime:ProcessInfo.processInfo.systemUptime)
        }
        bedtimeTimer = timer
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0,due-uptime),execute:timer)
    }
    @discardableResult
    func tryBedtime(uptime: TimeInterval) -> Bool {
        guard available, state == "idle", behavior.sleepDue(at:uptime) else { return false }
        let origin = sleepyOrigin
        cancelBedtime()
        perform(.blanketSleep,reason:"sleepy_followup",parent:origin)
        return true
    }
}
