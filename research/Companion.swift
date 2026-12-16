import AppKit
import AVFoundation

// Standalone transport for the native upstream controller. No stdin, daemon or hooks.
final class ProtocolIO {
    static let shared = ProtocolIO()
    weak var companion: Companion?
    func write(_ message: [String: Any]) { companion?.receive(message) }
}

final class Companion: NSObject, NSMenuDelegate, NSApplicationDelegate {
    #if PILOT8
    private var pilotPanel: PilotAPIWindow?
    private(set) var pilotBeat = PilotBeat()
    private var pilotEpoch = UUID()
    private var pilotUnlockedNotice: Timer?
    private var pilotHasNetwork = false
    private var pilotCanConnect: Bool { journal.mode == .active && !failed && isAwake }
    #endif
    #if PILOT7 || PILOT8
    static let isPilotBuild = true
    #else
    static let isPilotBuild = false
    #endif
    private var health = RuntimeHealth()
    private var recovery = LifeRecovery()
    let pet: PetController
    let journal: Journal
    let status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var logErrorCode: String { journal.logErrorCode }
    private var failed: Bool { !logErrorCode.isEmpty && journal.mode == .active }
    private var logRetry = Date.distantPast
    private var logRetryInterval: TimeInterval = 30
    private var studyEndTimer: Timer?
    private var stroll: Timer?
    private var menuTimer: Timer?
    private var focusTimer: Timer?
    private var quiet: QuietHours
    private var life = LifeClock()
    private var shelf = Pastimes()
    private var afterPastime: (clip:String,line:String,parent:String?,requested:Bool)?
    private var knowledgeEnabled = false
    private var knowledgeFact: FishKnowledge.Fact?
    private var lookupNotice = ""
    private var lookup: URLSessionDataTask?
    private var lastLookup: Date?
    private var knowledgeEpoch = UUID()
    var knowledgeFetch: (String, @escaping (Result<FishKnowledge.Fact,Error>)->Void)->URLSessionDataTask = FishKnowledge.fetch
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
    private var invitationShown = false
    private var invitationOpened = false
    private var invitationFlightAttempted = false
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
    private var diaryErrorCode = ""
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
    private var strollDecision: String?
    private var lastExcursion: TimeInterval?
    private var walkMode = "bottom"
    private var bubble: String?
    init(pet: PetController, journal: Journal, persona: Persona, character: String, chatStore: ChatSettingsStore, transport: URLSessionConfiguration = .ephemeral, scheduleStrolls: Bool = true,
         meals: MealRoutine = MealRoutine(), invitations: PlayInvitation = PlayInvitation(defaults:.standard),
         invitationClock: @escaping () -> Date = Date.init, bubbleOutcome: @escaping () -> BubblePokeResult = { .draw() }) {
        self.quiet = QuietHours(store:scheduleStrolls ? .standard : nil,now:invitationClock())
        self.meals = meals
        self.invitations = invitations
        self.invitationClock = invitationClock
        self.bubbleOutcome = bubbleOutcome
        self.automaticRoaming = scheduleStrolls
        if scheduleStrolls {
            knowledgeEnabled = UserDefaults.standard.bool(forKey:Self.knowledgeKey)
            lastLookup = UserDefaults.standard.object(forKey:Self.knowledgeKey + ".last") as? Date
        }
        self.character = character
        self.chatStore = chatStore
        #if PILOT8
        chatStore.pilotOwner = journal.enrollmentIdentity
        #endif
        self.transport = transport
        self.persona = persona
        self.pet = pet
        self.journal = journal
        self.lifeDestination = try? journal.lifeDestination()
        #if PILOT8
        if !journal.pilotDashboardAllowed { knowledgeEnabled = false }
        #endif
        super.init()
        ProtocolIO.shared.companion = self
        journal.onExclusionsChanged = { [weak self] in
            self?.resetShelf()
            self?.resetLifeContext()
            self?.invalidateDiary()
            self?.lifeFields = [:]
            self?.chatPanel?.chat.cancelReply()
        }
        pet.companionMenu = { [weak self] in self?.menu() ?? NSMenu() }
        pet.contentView?.onSpeechTap = { [weak self] line in
            guard let self, self.visible, self.isAwake, !self.pet.dragging,
                  self.pet.currentCard()?.detail == Self.chatHint else { return }
            let source = self.bubble
            self.endBubble("reply")
            self.pet.dismissCharacterLine()
            self.presentChat(replyingTo:line,source:source)
        }
        pet.statusDetail = ""
        pet.statusMessage = ""
        pet.apply(["kind":"config","scale":0.5,"soundEnabled":false,"dragPhysics":false,"slingshot":false])
        status.menu = NSMenu()
        status.menu?.delegate = self
        refresh()
        pet.continueExcursion = { [weak self] in
            guard let self else { return false }
            let mood = self.persona.projected()
            // Hysteresis lets normal mood decay finish an outing. A negative
            // turn, anger or the decision to nap sends her home at the next turn.
            return !self.focused && !self.quiet.bottomOnly && mood.valence >= 0.40 && !mood.isAngry && self.lifeFields["clip"] != "nap"
        }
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
        scheduleStudyEnd()
        if failed { retryLogging() }
        if journal.mode == .active, let clock = try? journal.savedLifeClock() {
            life = clock
            if let saved = try? journal.savedLifeFields(), saved["thought"] != nil { lifeFields = saved }
            if lifeDestination != nil, let allowed = try? journal.savedLifeFields(underCurrentGrant:true) {
                previousRemoteDecision = LifeDecision(record:allowed)
            }
        }
        #if PILOT8
        if journal.mode == .active { checkPilotConnection() }
        #endif
        pet.show()
        let launched = event(.launched,actor:.system)
        observeCurrentClip(parent:launched)
        setFocusTimer()
        if automaticRoaming && !focused { _ = tryMeal(at:Date(),parent:launched) }
        scheduleInvitationDeadline()
    }
    func applicationWillTerminate(_ notification: Notification) {
        #if PILOT8
        stopPilotNetwork()
        web.invalidate()
        #endif
        interruptInvitation("quit"); cancelLookup(); cancelLifeRequest(); invalidateDiary(); endRiceGame("quit"); event(.quit, actor: .system) }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !visible { toggleVisible() }
        return true
    }
    @objc func sleeping(_ notification: Notification) {
        let wasAwake = isAwake
        if notification.name == NSWorkspace.willSleepNotification { systemSleeping = true }
        else { screenSleeping = true }
        if wasAwake {
            #if PILOT8
            invalidatePilotBeat()
            invalidateDiary()
            #endif
            cancelLookup()
            pet.cancelPickup()
            interruptInvitation("sleep")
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
        if journal.mode == .ended { finishStudy() }
        #if PILOT8
        web.expireIfNeeded()
        if isAwake { checkPilotConnection() }
        refresh()
        #endif
        resumeIfDue()
        guard isAwake, !focused, behavior.welcome(at:ProcessInfo.processInfo.systemUptime) else { return }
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
        catch { interruptLogging(error) }
    }
    private func interruptLogging(_ error: Error, pause: Bool = false) {
        journal.noteWriteFailure(error, pause:pause)
        if failed {
            #if PILOT8
            stopPilotNetwork()
            #endif
            resetLifeContext()
            invalidateDiary()
            logRetry = .distantPast
            logRetryInterval = 30
        }
        refresh()
    }
    @discardableResult
    private func event(_ kind: Journal.Kind, actor: Journal.Actor = .pet, parent: String? = nil,
                       before: String? = nil, detail: [String:String] = [:]) -> String? {
        guard !failed else { return nil }
        if let key = LifeInteractions.key(kind, detail:detail), journal.mode != .paused, journal.mode != .ended {
            recentInteractions[key] = min(99, recentInteractions[key, default:0] + 1)
        }
        do { return try journal.record(kind, before ?? state, state, parent: parent, actor: actor, detail: detail.merging(["visible":visible ? "yes" : "no"]) { first, _ in first }) }
        catch { interruptLogging(error); return nil }
    }
    @discardableResult
    private func effect(_ kind: Journal.Kind, parent: String?, before: String? = nil,
                        detail: [String:String] = [:]) -> String? {
        guard let parent = parent else { return nil }
        return event(kind, parent: parent, before: before, detail: detail)
    }
    private func resetObservation() {
        #if PILOT8
        stopPilotNetwork()
        chatStore.pilotOwner = journal.enrollmentIdentity
        #endif
        resetShelf()
        dismissInvitation()
        clearDragContext()
        resetLifeContext()
        health = RuntimeHealth()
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
        strollDecision = nil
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
        refreshPresence()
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
    private func refreshPresence() {
        let style = persona.projected().presenceStyle
        if pet.model.presence != style {
            pet.model.setPresence(style)
            pet.contentView?.needsDisplay = true
        }
    }
    private func play(_ clip: String, parent: String?, loop: Bool = false, completed: Bool = false) {
        afterPastime = nil
        performanceTimer?.cancel()
        performanceTimer = nil
        if clip != "blanket_sleep" { manualNapUntil = nil }
        let previous = state
        let continues = state == clip && !pet.model.held
        if !continues && !pet.model.held {
            effect(completed ? .animationEnded : .animationInterrupted, parent: animation)
        }
        pet.apply(["kind":"play","clip":clip,"loop":loop])
        if clip == "idle" { refreshPresence() }
        animation = effect(continues ? .animationContinued : .animationStarted, parent: parent, before: previous,
                           detail: ["idle","stroll_walk"].contains(clip) ? ["presence":pet.model.presence] : [:])
        watchFrame()
    }
    private func endBubble(_ reason: String) {
        effect(.bubbleEnded, parent: bubble, detail: ["reason":reason])
        bubble = nil
        pet.onBubbleDraw = nil
        pet.onOverlayClear = nil
    }
    private func respond(_ input: Persona.Input, parent: String?, excursionSeconds: Double? = nil) {
        if input == .stroll { refreshPresence() }
        let previous = persona.projected().mood
        var response = persona.react(input)
        if input == .stroll { response.clip = excursionSeconds == nil ? "stroll_walk" : "stroll_run" }
        let decision = effect(.personaDecision, parent: parent, detail: [
            "profile":persona.card.id, "version":persona.card.version, "sha256":persona.revision,
            "input":input.rawValue, "mood_before":previous, "mood_after":persona.mood, "clip":response.clip].merging(persona.appraisal) { first, _ in first })
        play(response.clip, parent: decision, loop: input == .drag || input == .stroll)
        if let line = response.line { say(line,parent:decision) }
        if input == .stroll {
            strollDecision = decision
            walk = decision
            walkMode = excursionSeconds == nil ? "bottom" : "excursion"
            var command: [String:Any] = ["kind":"walk","clip":response.clip]
            command["excursionSeconds"] = excursionSeconds
            pet.apply(command)
            if pet.excursionActive { lastExcursion = ProcessInfo.processInfo.systemUptime }
        }
    }
    func attemptStroll(roll: Double = Double.random(in:0..<1)) {
        let resting = lifeFields.isEmpty ? life.activity == .dreaming : lifeFields["clip"] == "nap"
        guard !focused, available, behavior.nextSleepUptime == nil, !resting, roamingEnabled, state == "idle" else { return }
        // Eligibility is measured BEFORE the one appraisal for this entire outing.
        let mood = persona.projected()
        let run = !quiet.bottomOnly && !mood.isAngry && DesktopRoam.eligible(valence:mood.valence,roll:roll,
                            now:ProcessInfo.processInfo.systemUptime,last:lastExcursion)
        let seconds = run ? Double.random(in:255...285) : nil
        var fields = ["mode":run ? "excursion" : "bottom","trigger":"timer",
                      "valence_at_start":String(mood.valence)]
        if let seconds { fields["planned_seconds"] = String(Int(seconds.rounded())) }
        respond(.stroll,parent:event(.stroll,detail:fields),excursionSeconds:seconds)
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
            interruptInvitation("touch")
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
            // Freeze eligibility at pickup, but wait for the path before resolving an offer.
            draggedAfterInvitation = invitationShown && invitations.pending(at:now)
            trendAtPickup = persona.dragTrend()
            interruptPerformance()
            behavior.breakHeadStreak()
            behavior.resetApproach()
            drag = event(.drag, actor: .participant, parent: press)
            dragTime = drag == nil ? nil : ProcessInfo.processInfo.systemUptime
            press = nil
            pressTime = nil
            respond(.drag, parent: drag)
        case "drag-flight":
            guard pet.dragging, state == "dragging" else { return }
            play("circle_flight",parent:drag,loop:true)
        case "drag-cancel":
            let cancelled = event(.dragRelease,actor:.participant,parent:drag,detail:["gesture":"cancelled"])
            dragTime = nil
            drag = nil
            clearDragContext()
            play("idle",parent:cancelled,loop:true)
        case "drag-end":
            let gesture = (message["gesture"] as? String).flatMap(PetDragPath.Gesture.init(rawValue:)) ?? .reposition
            let circles = message["circles"] as? Int ?? 0
            let invited = draggedAfterInvitation && gesture != .reposition
            var fields = ["gesture":gesture.rawValue]
            if gesture == .circlePlay { fields["circles"] = String(circles) }
            if let start = dragTime { fields["duration_ms"] = String(Int(1000 * (ProcessInfo.processInfo.systemUptime - start))) }
            if invited {
                fields["invitation_event"] = invitationEvent
                fields["invitation"] = gesture == .circlePlay ? "accepted" : "moved_away"
                dismissInvitation()
            }
            let root = event(.dragRelease, actor: .participant, parent: drag, detail: fields)
            dragTime = nil
            drag = nil
            // Delay only automatic movement. A deliberate menu walk and rice chase remain available.
            if let stroll {
                let delay = gesture == .cornerPull ? 12 * 60 : persona.card.strollInterval
                stroll.fireDate = max(stroll.fireDate, Date().addingTimeInterval(delay))
            }
            let repeated = !draggedAfterInvitation && message["longMove"] as? Bool == true &&
                behavior.completedDrags.register(at:ProcessInfo.processInfo.systemUptime)
            if gesture == .circlePlay {
                perform(.play,reason:"circle_play",parent:root,line:circles > 1 ? "转了好几圈，有点晕乎乎的！" : "嘿嘿，飞起来啦！")
            } else if invited {
                perform(.ignoredPlay,reason:"ignored_play",parent:root)
            } else if gesture == .cornerPull && trendAtPickup > 0 {
                perform(.dragExcitement,reason:"drag_excitement",parent:root)
            } else if gesture == .cornerPull && trendAtPickup < 0 {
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
            walk = effect(.walkStarted,parent:strollDecision,
                          detail:["route":message["route"] as? String ?? "bottom","mode":walkMode])
        case "walk-end", "walk-skipped", "walk-interrupted":
            let finished = message["type"] as? String == "walk-end"
            let interrupted = message["type"] as? String == "walk-interrupted"
            let more = (finished || interrupted) && message["continues"] as? Bool == true
            let kind: Journal.Kind = interrupted ? .walkInterrupted : (finished ? .walkEnded : .walkSkipped)
            let end = effect(kind,parent:walk,detail:["mode":walkMode,"route":message["route"] as? String ?? "",
                                                      "continues":more ? "yes" : "no"])
            walk = more ? strollDecision : nil
            if more { break }
            strollDecision = nil
            if let stroll {
                let rest = QuietHours.rest(seconds:persona.card.strollInterval,style:persona.projected().presenceStyle)
                stroll.fireDate = max(stroll.fireDate,Date().addingTimeInterval(rest))
            }
            if !interrupted {
                play("idle",parent:effect(.idleReturned,parent:end),loop:true,completed:finished)
            }
        default: break
        }
    }
    private func refresh() {
        let labels: [Journal.Mode:String] = [.off:"未记录",.active:"记录中",.paused:"已暂停",.ended:"已结束"]
        #if PILOT8
        let phase = journal.mode == .active || journal.mode == .paused ? "第\(journal.studyDay)天" : "八天预试"
        status.button?.title = "鲸 · " + phase + " · " + (failed ? "故障" : labels[journal.mode]!)
        if journal.pilotDashboardAllowed { status.button?.title += " · 后台" }
        #else
        status.button?.title = (Self.isPilotBuild ? "鲸 · 预试 · " : "鲸 · ") + (failed ? "记录故障" : labels[journal.mode]!)
        #endif
        if focused { status.button?.title += " · 静" }
        status.button?.toolTip = focused ? focusSummary : "大肥鱼 · 点击管理桌宠"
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
        #if PILOT8
        if (journal.mode == .active && !failed) || journal.pilotCompleted {
            item("和大肥鱼聊天…", #selector(openChat))
        }
        #else
        item("和大肥鱼聊天…", #selector(openChat))
        #endif
        if visible {
            if pet.carrying { item("取消拿起 · Esc", #selector(cancelPickup)) }
            else {
                item("带她飞 · 滑动后轻点放下", #selector(pickUpToFly))
                item("触控板轻点拿起模式", #selector(toggleTapPickup))
                menu.items.last?.state = pet.tapPickupEnabled ? .on : .off
            }
        }
        if visible {
            item(riceGameActive ? "结束陪玩" : "陪大肥鱼玩", #selector(toggleRiceGame))
            if invitations.pending(at:invitationClock()) { item("这次不陪玩", #selector(declinePlay)) }
            addPastimeMenu(menu)
            item("喂一口点心", #selector(feed))
            item("打个盹", #selector(nap))
        }
        addAttentionMenu(menu)
        item(roamingEnabled ? "暂停自动散步" : "开启自动散步", #selector(toggleRoaming))
        if !riceGameActive && roamingEnabled && visible && chatPanel?.window.isVisible != true && state == "idle" { item("现在去散步", #selector(walkNow)) }
        item(isMuted ? "开启角色语音与触摸提示音" : "关闭角色语音与触摸提示音", #selector(mute))
        menu.addItem(.separator())
        if failed { item(journal.pendingPause ? "已停记 · 重试保存暂停状态" : "记录中断 · 重试并标记缺口", #selector(retryLogging)) }
        let duration = "\(journal.studyDays) 天"
        switch journal.mode {
        case .off:
            #if PILOT8
            item("了解并开启 8 天预试…", #selector(consentPilot))
            #else
            item("了解并开启 7 天预试…", #selector(consentPilot))
            if !Self.isPilotBuild { item("了解并开启 14 天试记…", #selector(consentStudy)) }
            #endif
        case .active:
            if !journal.pendingPause { item("暂停记录 · \(duration)试记", #selector(pause)) }
        case .paused: item("恢复记录 · \(duration)试记", #selector(pause))
        case .ended: item("\(duration)试记已结束", nil)
        }
        #if PILOT8
        if journal.mode == .active && !failed {
            item("DeepSeek 设置…", #selector(showPilotSettings))
            item(pilotConnectionLabel, nil)
        }
        if journal.pilotDashboardAllowed {
            item("打开网页后台…", #selector(showTimeline))
        }
        if journal.mode != .off {
            if journal.mode != .active { item("移除预试密钥…", #selector(removePausedCredential)) }
            item("删除全部试记…", #selector(erase))
        }
        #else
        item("打开网页后台…", #selector(showTimeline))
        if journal.mode != .off {
            item("查看本地记录文件", #selector(reveal))
            item("删除全部试记…", #selector(erase))
        }
        #endif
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
        if invitationShown && invitations.consume(at:invitationClock()) {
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
        respond(.stroll, parent: event(.stroll, actor: .participant, detail:["trigger":"menu","mode":"bottom"]))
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
    @objc func pickUpToFly() {
        guard isAwake, visible, !pet.dragging else { return }
        pet.pickUp()
    }
    @objc private func toggleTapPickup() { pet.tapPickupEnabled.toggle() }
    @objc private func cancelPickup() { pet.cancelPickup() }
    @objc func toggleVisible() {
        pet.cancelPickup()
        let wasVisible = visible
        if wasVisible { cancelLookup(); interruptInvitation("hidden"); clearDragContext(); endRiceGame("hidden",actor:.participant); interruptPerformance(); behavior.breakHeadStreak(); behavior.resetApproach(); cancelRoute(); chatPanel?.window.close() }
        pet.setCompanionVisible(!wasVisible)
        event(wasVisible ? .hidden : .shown, actor: .participant)
    }
    @objc func feed() { pet.cancelPickup(); interruptInvitation("feed"); endRiceGame("feed",actor:.participant); interruptPerformance(); behavior.breakHeadStreak(); cancelRoute(); respond(.feed, parent: event(.feed, actor: .participant)) }
    @objc func nap() {
        pet.cancelPickup()
        interruptInvitation("nap")
        endRiceGame("nap",actor:.participant)
        interruptPerformance()
        behavior.breakHeadStreak()
        cancelRoute()
        perform(.sleep,reason:"menu_nap",parent:event(.sleep,actor:.participant))
        manualNapUntil = Date().addingTimeInterval(5 * 60)
    }
    @objc func mute() { isMuted.toggle(); if isMuted { speech.stopSpeaking(at:.immediate) }; event(isMuted ? .mute : .unmute, actor: .participant) }
    @objc private func retryLogging() {
        guard failed else { return }
        do {
            guard let marker = try journal.recoverLog(state:state) else { return }
            logRetryInterval = 30
            resetObservation()
            if journal.mode == .active { observeCurrentClip(parent:marker) }
        } catch {
            logRetry = Date().addingTimeInterval(logRetryInterval)
            logRetryInterval = min(300, 2 * logRetryInterval)
        }
        refresh()
    }
    lazy var chat: FishChat = {
        let service = FishChat(store:chatStore, character:character, configuration:transport) { [unowned self] in
            self.interruptInvitation("chat_sent")
            _ = self.persona.react(.chat)
            return (self.persona.projected(), self.state, self.lifeFields["activity"] ?? self.life.activity?.label)
        }
        #if PILOT8
        service.pilotPermission = { [weak self] kind in
            guard let self else { return false }
            if self.journal.pilotCompleted { return true }
            return self.pilotCanConnect
        }
        #endif
        service.onHealth = { [weak self] channel,code,elapsed,http in
            self?.health.record(channel,code,elapsed,http)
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
    @objc func openChat() { presentChat() }
    private func presentChat(replyingTo line: String? = nil, source: String? = nil) {
        #if PILOT8
        guard pilotCanConnect || journal.pilotCompleted else { return }
        #endif
        pet.cancelPickup()
        endRiceGame("chat",actor:.participant)
        if !visible { toggleVisible() }
        interruptPerformance()
        behavior.breakHeadStreak()
        cancelRoute()
        if chatPanel == nil { chatPanel = ChatWindow(chat:chat) { [weak self] in self?.showSettings() } }
        chatPanel?.show(beside:pet,replyingTo:line,source:source)
    }
    private func showSettings() {
        #if PILOT8
        if journal.pilotCompleted { openDashboard(settings:true) } else { showPilotSettings() }
        #else
        openDashboard(settings:true)
        #endif
    }
    lazy var web = ResearchWeb(journal:journal, chat:chat, diaryAction:{ [unowned self] action in try self.diaryAction(action) },
                               lifeAction:{ [unowned self] in try self.lifeAction($0) },
                               settingsChanged:{ [unowned self] in self.providerChanged() }) { [weak self] in self?.dashboardStatus() ?? [:] }
    private func dashboardStatus() -> [String:Any] {
        let live = persona.projected()
        let study: [String:Any] = ["days":journal.studyDays,"day":journal.studyDay,
                                   "cutoff":journal.cutoff?.timeIntervalSince1970 ?? 0,
                                   "zone":journal.recordingTimeZone,"pilotBuild":Self.isPilotBuild]
        return ["mode":journal.mode.rawValue,"failed":failed,"clip":state,"visible":visible,"roaming":roamingEnabled,
                "pastimes":shelfStatus,"study":study,"health":health.snapshot,"logError":logErrorCode,"diaryError":diaryErrorCode,
                "roamingSeconds":QuietHours.rest(seconds:live.card.strollInterval,style:live.presenceStyle),"presence":pet.model.presence,
                "focus":focusSummary,"bottomOnly":quiet.bottomOnly,"remarkMinutes":quiet.remarkMinutes,"inviteMinutes":invitations.minutes,
                "roamingMode":roamingEnabled ? pet.roamingMode : "paused",
                "excursionRemainingSeconds":pet.excursionRemainingSeconds,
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
        guard journal.pilotDashboardAllowed else { return }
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
    @objc func consentPilot() {
        #if PILOT8
        consent(days:8)
        #else
        consent(days:7)
        #endif
    }
    @objc private func consentStudy() { consent(days:14) }
    private func consent(days: Int) {
        #if PILOT8
        guard journal.mode == .off, days == 8, confirm("参加 8 天桌宠预试？",
            "用于研究桌宠的日常相处。今天为第 1 天，固定使用 \(TimeZone.current.identifier)。第 5 天起开放完整网页后台、模拟心情和日记。第 9 天零时停止采集，仍可回看、排除、导出。暂停和关机不会顺延。\n\n同意后，本机保存随机编号、时间、动作与回应、角色状态、界面展示、技术故障和基于动作的本地摘记。模拟情绪不代表真实感受，无需回应或照顾。不会录屏、保存指针坐标或聊天原文。\n\nDeepSeek 联网、日记生成和对话事件另选。研究者不会自动收到记录。资料保存在当前账户「DafeiyuResearch-Pilot8」至自行删除。可用「鲸」暂停、退出、删除或选择导出。取消也能离线玩。",
            "同意并开始 8 天预试") else { return }
        #else
        guard journal.mode == .off, confirm("开启 \(days) 天本机交互试记？",
            "今天为第 1 天，按当前时区 \(TimeZone.current.identifier) 记录至第 \(days) 天结束，暂停不会顺延。到期自动停记，保留至你删除。\n\n用于检查桌宠交互。保存随机代号、会话、时间、心跳、生活节拍、动作、人格版本、模拟状态、角色固定台词、绘制回调和故障类别。可另选记录对话事件。试记不保存聊天原文、鼠标坐标或屏幕内容。联网服务需单独授权。\n\n记录保存在当前 Mac 账户的应用支持目录「\(journal.folder.lastPathComponent)」。可随时暂停、删除或只玩桌宠。",
            "同意并开启 \(days) 天试记") else { return }
        #endif
        do {
            try beginObservation(days:days)
            #if PILOT8
            showPilotSettings()
            #endif
        }
        catch { reportStudyError(error) }
        refresh()
    }
    func beginObservation(days: Int = Journal.defaultStudyDays) throws {
        guard journal.mode == .off, !Self.isPilotBuild || days == Journal.defaultStudyDays else { throw Journal.Failure() }
        try journal.enroll(state:state,days:days)
        #if PILOT8
        do { try journal.allowDiary(destination:Pilot8.localDiary) }
        catch { try journal.erase(); throw error }
        #endif
        scheduleStudyEnd()
        resetObservation()
        observeCurrentClip(parent: try journal.rows(recentOnly: true).first?["event_id"])
    }
    private func scheduleStudyEnd() {
        studyEndTimer?.invalidate()
        studyEndTimer = nil
        #if PILOT8
        pilotUnlockedNotice?.invalidate()
        if let day5 = journal.pilotUnlockDate, day5 > Date(), journal.mode == .active || journal.mode == .paused {
            let timer = Timer(fire:day5,interval:0,repeats:false) { [weak self] _ in self?.refresh() }
            RunLoop.main.add(timer,forMode:.common)
            pilotUnlockedNotice = timer
        }
        #endif
        guard journal.mode == .active || journal.mode == .paused, let end = journal.cutoff else { return }
        let timer = Timer(fire:end, interval:0, repeats:false) { [weak self] _ in self?.finishStudy() }
        studyEndTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    private func finishStudy() {
        guard journal.mode == .ended else { return }
        guard let timer = studyEndTimer else { return }
        #if PILOT8
        web.expireIfNeeded()
        stopPilotNetwork()
        #endif
        dismissInvitation()
        timer.invalidate()
        studyEndTimer = nil
        resetShelf()
        resetLifeContext()
        invalidateDiary()
        refresh()
    }
    private func reportStudyError(_ error: Error, pause: Bool = false) {
        interruptLogging(error,pause:pause)
        let alert = NSAlert()
        alert.messageText = "未能保存这次操作"
        alert.informativeText = failed ? "记录已中断。请在鲸菜单重试保存，并核对试记状态。删除失败时需要重新选择删除。" : "请检查本机存储后重试，并在鲸菜单中核对试记状态。"
        alert.runModal()
    }
    @objc func pause() {
        let pausing = journal.mode == .active
        do {
            if failed {
                journal.noteWriteFailure(Journal.Failure(),pause:true)
                _ = try journal.recoverLog(state:state)
            } else {
                if pausing { interruptInvitation("pause") }
                try journal.togglePause(state: state)
            }
            resetObservation()
            if journal.mode == .active {
                observeCurrentClip(parent: try journal.rows(recentOnly: true).first?["event_id"])
                #if PILOT8
                checkPilotConnection()
                #endif
            }
        } catch { reportStudyError(error,pause:pausing) }
        refresh()
    }
    @objc private func erase() {
        guard confirm("删除本机全部试记？", "将清除这份本地数据库中的记录及研究代号，并关闭采集。你自行复制的副本需要单独删除。", "删除记录") else { return }
        do {
            #if PILOT8
            web.invalidate()
            stopPilotNetwork()
            knowledgeAccess(false)
            try chatStore.remove()
            #endif
            try journal.erase(); scheduleStudyEnd(); resetObservation()
        }
        catch { reportStudyError(error,pause:true) }
        refresh()
    }
    @objc private func reveal() { NSWorkspace.shared.activateFileViewerSelecting([journal.folder.appendingPathComponent("events.sqlite")]) }
    @objc private func stop() { pet.quit(reason: "user", reportClosed: false) }
}

extension Companion {
    func heartbeat(at now: Date = Date(), forceLife: Bool = false) {
        if journal.mode == .ended { finishStudy() }
        #if PILOT8
        web.expireIfNeeded()
        if pilotCanConnect { checkPilotConnection(at:now) }
        #endif
        guard isAwake else { return }
        resumeIfDue()
        if failed, now >= logRetry { retryLogging() }
        lastPulse = now
        let time = now.timeIntervalSince1970
        persona = persona.projected(at:time)
        if state == "idle" { refreshPresence() }
        let pulse = event(.heartbeat, actor:.system, detail:["mood":persona.mood,"valence":String(persona.valence)])
        if forceLife && !lifeBusy { life.next = .distantPast }
        if state == "blanket_sleep",
           manualNapUntil.map({ now >= $0 }) ?? !PetBehavior.isSleepyTime(at:now) { interruptPerformance() }
        if !focused && available && state == "idle" {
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
                startLife(activity, at:now, hour:hour, parent:pulse, manual:forceLife)
            } else if !focused && available && state == "idle" {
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
            catch { if error is Journal.Failure { interruptLogging(error) } }
        }
        refresh()
    }
    private func invalidateDiary() {
        diaryEpoch = UUID()
        diaryTask?.cancel()
        diaryTask = nil
        diaryRetry = .distantPast
        diaryNote = ""
        diaryErrorCode = ""
    }
    private func cancelLifeRequest() {
        lifeEpoch = UUID()
        if lifeTask != nil && reviewCompletion == nil { life.next = .distantPast }
        lifeTask?.cancel()
        lifeTask = nil
        if reviewCompletion != nil { finishReview(.failure(ChatIssue("cancelled","这次陪玩回看已取消。"))) }
    }
    private func resetLifeContext() {
        recovery = LifeRecovery()
        cancelLifeRequest()
        recentInteractions.removeAll()
        previousRemoteDecision = nil
        lifeNote = ""
    }
    private func providerChanged() {
        #if PILOT8
        invalidatePilotBeat()
        pilotPanel?.close()
        #endif
        health = RuntimeHealth()
        invalidateDiary()
        resetLifeContext()
        let config = try? chat.config()
        let enabledDestination = config?.ready == true ? config?.base : nil
        if lifeDestination != nil && lifeDestination != enabledDestination {
            lifeDestination = nil
            write { try journal.allowLife(destination:nil) }
        }
        write {
            if let destination = try journal.diaryDestination(), destination != enabledDestination, destination != "local-facts" {
                try journal.allowDiary(destination:nil)
            }
        }
        #if PILOT8
        checkPilotConnection()
        #endif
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
        case "knowledge-on": knowledgeAccess(true); return "已允许查阅公开主题。"
        case "knowledge-off": knowledgeAccess(false); return "已关闭联网查知识。"
        case "reading","gaming","journaling","knowledge":
            guard let kind = Pastimes.Kind(rawValue:action) else { throw Journal.Failure() }
            return try requestPastime(kind)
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
                let archive = ["2.6-alma-life":"persona-2.6", "2.7-alma-valence":"persona-2.7"]
                guard let card = archive[version], let url = Bundle.main.url(forResource:card,withExtension:"json") else { return nil }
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
    private func startLife(_ activity: LifeActivity, at now: Date, hour: Int, parent: String?, manual: Bool) {
        let cues = recentInteractions
        recentInteractions.removeAll()
        let local = LifeInteractions.localDecision(activity:activity,feeling:persona.expression.key,cues:cues,playing:riceGameActive,currentClip:state,valence:persona.valence)
        let mode = journal.mode
        guard let destination = lifeDestination, !failed, mode != .paused, mode != .ended else {
            lifeNote = (mode == .paused || mode == .ended) ? "试记暂停或结束期间使用本地节拍。" : "生活状态已在本机更新。"
            if failed { lifeNote = "记录异常期间只使用本地生活节拍。" }
            applyLife(local,source:"local",cues:cues,parent:parent,at:now)
            return
        }
        #if PILOT8
        if !manual && pilotBeat.blocked {
            applyLife(local,source:"fallback",cues:cues,parent:parent,at:now,additional:["request_skipped":"check_settings"])
            return
        }
        #endif
        if !manual, let code = recovery.blockedCode {
            // Keep living locally until manual retry or a settings change. Avoid
            // repeating an invalid request or attaching a prior HTTP response.
            lifeNote = "自动请求已暂停，继续本地生活。检查接口后可点「现在过一个节拍」重试。"
            previousRemoteDecision = local
            applyLife(local,source:"fallback",cues:cues,parent:parent,at:now,
                      additional:["request_skipped":code])
            return
        }
        do {
            let config = try chat.config()
            guard config.ready, config.base == destination else { throw ChatIssue("changed","当前模型服务需要重新授权。") }
            guard !failed, journal.mode == mode, lifeDestination == destination else { return }
            let context = LifeTickContext(persona:persona,previous:previousRemoteDecision,hour:hour,interactions:cues,currentClip:state,playing:riceGameActive)
            let epoch = lifeEpoch
            lifeNote = "大肥鱼正在想这一刻要做什么。"
            lifeTask = try chat.decideLife(context,using:config) { [weak self] result in
                guard let self, self.lifeEpoch == epoch, self.lifeDestination == destination else { return }
                self.lifeTask = nil
                guard !self.failed, self.journal.mode == mode else { return }
                switch result {
                case .success(let decision):
                    self.recovery = LifeRecovery()
                    self.previousRemoteDecision = decision
                    self.lifeNote = "已收到模型的生活决定。"
                    self.applyLife(decision,source:"model",cues:cues,parent:parent,at:Date(),model:config.model,additional:self.health.lifeFields)
                case .failure(let error):
                    self.previousRemoteDecision = local
                    self.lifeNote = "本次采用本地决定。" + error.localizedDescription
                    let code = (error as? ChatIssue)?.code ?? "unknown"
                    let delay = self.recovery.delay(for:code)
                    if self.recovery.blockedCode != nil {
                        self.lifeNote += " 自动请求已暂停，检查接口后可手动重试。"
                    } else if activity != .dreaming, let delay {
                        self.life.next = min(self.life.next, Date().addingTimeInterval(delay))
                        self.lifeNote += " 约 " + String(Int(delay / 60)) + " 分钟后将用当时的状态再试。"
                    }
                    self.applyLife(local,source:"fallback",cues:cues,parent:parent,at:Date(),model:config.model,
                                   additional:self.health.lifeFields)
                }
            }
        } catch {
            previousRemoteDecision = local
            lifeNote = "本次采用本地决定。" + error.localizedDescription
            let code = (error as? ChatIssue)?.code ?? "configuration"
            _ = recovery.delay(for:code)
            if recovery.blockedCode != nil { lifeNote += " 自动请求已暂停，检查接口后可手动重试。" }
            health.record("life",code,0,nil)
            applyLife(local,source:"fallback",cues:cues,parent:parent,at:now,additional:health.lifeFields)
        }
    }
    @discardableResult
    private func applyLife(_ proposed: LifeDecision, source: String, cues: [String:Int], parent: String?, at now: Date,
                           model: String? = nil, additional: [String:String] = [:], requested: Pastimes.Turn? = nil) -> String? {
        let isPastime = Pastimes.Kind(rawValue:proposed.clip) != nil
        let canPresent = (!focused || requested != nil) && available && state == "idle" && LifeDecision.clips[proposed.clip] != nil &&
            (!isPastime || (additional["reference_event"] == nil && behavior.nextSleepUptime == nil &&
                            !invitations.pending(at:invitationClock())))
        let turn = canPresent ? (requested ?? preparePastime(proposed.clip,at:now)) : nil
        let decision: LifeDecision
        if let turn, source == "model" {
            // Preserve the model's motive and affect. The local book, game and
            // pen own all concrete actions; no model-generated web queries.
            decision = LifeDecision(state:turn.decision.state,thought:proposed.thought,
                action:turn.decision.action,emotion:proposed.emotion,strength:proposed.strength,clip:turn.kind.clip)
        } else { decision = turn?.decision ?? proposed }
        let before = persona.projected(at:now.timeIntervalSince1970)
        persona.live(emotion:decision.emotion,strength:decision.strength,at:now.timeIntervalSince1970)
        let presentation: String
        if canPresent { presentation = "已请求播放，尚无首帧记录" }
        else if focused { presentation = "专注中，本次只更新生活状态" }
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
        if let turn {
            fields["pastime"] = turn.kind.rawValue
            if turn.kind == .journaling { fields["note"] = turn.content }
        }
        fields.merge(additional) { existing,_ in existing }
        lifeFields = fields
        let id = effect(.lifeTick,parent:parent,detail:fields)
        if state == "idle" { refreshPresence() }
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
            if let turn { self.presentPastime(turn,requested:requested != nil,id:id,at:now) }
            if let id { self.write { try self.journal.confirmLifeFrame(id:id,presentation:shown) } }
        }
        return id
    }
    func diaryAction(_ action: String) throws -> String {
        switch action {
        case "enable":
            guard !failed, journal.mode == .active else { throw ChatIssue("off","请先在鲸菜单开启或恢复本地试记。") }
            let config = try chat.config()
            guard config.ready else { throw ChatIssue("no_model","先在对话接口中配置并启用模型。") }
            if try journal.diaryDestination() != config.base {
                invalidateDiary()
                try journal.allowDiary(destination:config.base)
            }
            return "已启用。从现在起记录的动作可以写进日记。"
        case "disable":
            invalidateDiary()
            do { try journal.allowDiary(destination:nil) }
            catch { interruptLogging(error,pause:true); throw error }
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
        // No credential lookup until a permitted draft exists. Check consent
        // again after a possible Keychain prompt, just before sending.
        guard let draft = try journal.nextDiaryDraft(destination:destination,manual:manual) else {
            if manual { diaryNote = "今天还没有新的可写事件。" }
            return
        }
        #if PILOT8
        if !manual && pilotBeat.blocked && destination != Pilot8.localDiary { return }
        if destination == Pilot8.localDiary {
            _ = try journal.saveDiary(draft,lines:draft.facts.map { $0.text + "。" },destination:destination,model:Pilot8.localDiary)
            return
        }
        #endif
        let epoch = diaryEpoch
        do {
            let config = try chat.config()
            guard config.ready, config.base == destination else {
                throw ChatIssue("changed","请检查模型设置，并为当前服务重新启用写作。")
            }
            guard diaryEpoch == epoch, !failed, try journal.acceptsDiary(draft,destination:destination) else { return }
            diaryNote = "大肥鱼正在写第 " + String(draft.day) + " 天的日记。"
            if !focused && hobbyReady && available && !pet.bubbleVisible() {
                let intent = event(.expression,detail:["basis":"diary","clip":"journaling"])
                showBehaviorClip("journaling",parent:intent)
            }
            diaryTask = try chat.writeDiary(draft,using:config) { [weak self] result in
                guard let self, self.diaryEpoch == epoch else { return }
                self.diaryTask = nil
                guard self.journal.mode == .active, !self.failed else { self.diaryNote = ""; return }
                do {
                    let lines = try result.get()
                    let saved = try self.journal.saveDiary(draft,lines:lines,destination:destination,model:config.model)
                    self.diaryNote = saved ? "第 \(draft.day) 天的日记已写好。" : ""
                    self.diaryErrorCode = ""
                    self.diaryRetry = .distantPast
                } catch {
                    self.diaryFailure(error,day:draft.day)
                }
            }
        } catch {
            if diaryEpoch == epoch { diaryFailure(error,day:draft.day) }
            if manual { throw error }
        }
    }
    private func diaryFailure(_ error: Error, day: Int) {
        guard journal.mode == .active, !failed else { return }
        if error is Journal.Failure { interruptLogging(error); return }
        let code = (error as? ChatIssue)?.code ?? "diary_error"
        guard code != "cancelled" else { return }
        let transient = ["network","timeout","limited","provider","empty","diary_format","format","truncated"].contains(code)
        diaryErrorCode = code
        diaryRetry = transient ? Date().addingTimeInterval(900) : .distantFuture
        diaryNote = transient ? "第 \(day) 天的日记没写完，15 分钟后重试。" : "日记写作暂停，请检查模型和授权后重试。"
        // Unlike an interaction this is only a diagnostic. Retain no UI metadata.
        write { try journal.record(.diaryFailed,"","",actor:.system,detail:["diary_day":String(day),"code":code]) }
    }
}

extension Companion {
    private static let chatHint = "点气泡聊天"
    private func say(_ line: String, parent: String?, voiced: Bool = false, dream: Bool = false, invitation: Bool = false) {
        endBubble("replaced")
        bubble = effect(.bubbleRequested,parent:parent,detail:["line":line])
        let speechCommand: [String:Any] = ["kind":"say","message":line,
            "detail":invitation ? InvitationOverlay.hint : Self.chatHint, "ttlMs":invitation ? 6000 : 9000]
        pet.apply(speechCommand)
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
        var response = appraise ? persona.react(input) : persona.response(for:input)
        if reason == "circle_play" { response.clip = "dizzy" }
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
        if let text = line ?? response.line { say(text,parent:decision,voiced:true,invitation:input == .dependency) }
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
        let remark = afterPastime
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
            if let remark, completed == remark.clip {
                share(remark.line,parent:remark.parent,requested:remark.requested)
            }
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
        if Persona.isBehaviorClip(state) || Pastimes.Kind(rawValue:state) != nil {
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
        invitationShown = false
        invitationOpened = false
        invitationFlightAttempted = false
        (pet.contentView?.invitation as? InvitationOverlay)?.close()
        if pet.currentCard()?.detail == InvitationOverlay.hint {
            endBubble("invitation_closed")
            pet.dismissCharacterLine()
        }
    }
    // Display acknowledges actual drawing, never a claim that the user noticed it.
    // Only record a termination within the same consent period as its source.
    private func interruptInvitation(_ reason: String) {
        let id = invitationEvent
        let result = invitationShown ? "interrupted" : "not_shown"
        // An unrelated conversation may have opted out of chat telemetry.
        let cause = reason == "chat_sent" ? "other" : reason
        let opened = invitationOpened
        dismissInvitation()
        draggedAfterInvitation = false
        if let id {
            event(.playInvitationReply,actor:.system,detail:["invitation_event":id,"result":result,
                   "reason":cause,"menu_opened":String(opened)])
        }
    }
    private func confirmInvitationShown(_ surface: String) {
        guard !invitationShown, invitations.pending(at:invitationClock()), isAwake, visible else { return }
        invitationShown = true
        effect(.playInvitationShown,parent:invitationEvent,detail:["surface":surface])
    }
    private func presentInvitation() {
        guard let view = pet.contentView, pet.currentCard()?.detail == InvitationOverlay.hint,
              let invitationLine = pet.currentCard()?.title, pet.bubbleVisible() else { interruptInvitation("unavailable"); return }
        let offer = InvitationOverlay(view:view,pending:{ [weak self] in
            guard let self else { return false }
            return self.isAwake && self.invitations.pending(at:self.invitationClock())
        },opened:{ [weak self] surface in
            guard let self else { return }
            self.invitationOpened = true
            self.event(.menuOpened,actor:.participant,parent:self.invitationEvent,detail:["surface":surface])
        },selected:{ [weak self] choice in
            self?.answerInvitation(choice, line:invitationLine)
        })
        offer.onBadgeDraw = { [weak self] in self?.confirmInvitationShown("badge") }
        let acknowledge = pet.onBubbleDraw
        pet.onBubbleDraw = { [weak self, weak offer] in
            acknowledge?()
            guard let self, let offer, self.pet.contentView?.invitation === offer, offer.isSpeech else { return }
            self.confirmInvitationShown("bubble")
        }
        view.invitation = offer
    }
    private func answerInvitation(_ choice: InvitationOverlay.Choice, line: String) {
        guard isAwake, visible, !pet.dragging, !riceGameActive, invitations.pending(at:invitationClock()) else { return }
        switch choice {
        case .fly:
            // A pickup may be cancelled or end in a nudge. Only a completed
            // circle counts as accepting the offer and earns the play response.
            invitationFlightAttempted = true
            pickUpToFly()
        case .bowl: toggleRiceGame()
        case .chat, .later:
            var fields = ["result":choice == .chat ? "chat" : "later"]
            fields["invitation_event"] = invitationEvent
            dismissInvitation()
            let source = event(.playInvitationReply,actor:.participant,detail:fields)
            if choice == .chat { presentChat(replyingTo:line,source:source) }
            else if state == "dependency" { interruptPerformance() }
        }
    }
    @objc private func declinePlay() { _ = declinePendingInvitation() }
    private func declinePendingInvitation() -> String? {
        guard invitations.consume(at:invitationClock()) else { return nil }
        finishInvitation(input:.declinedPlay,result:"declined",reason:"declined_play",actor:.participant)
        return persona.response(for:.declinedPlay).line
    }
    private func finishInvitation(input:Persona.Input,result:String,reason:String,actor:Journal.Actor) {
        var fields = ["result":result,"menu_opened":String(invitationOpened)]
        fields["invitation_event"] = invitationEvent
        dismissInvitation()
        let reply = event(.playInvitationReply,actor:actor,detail:fields)
        cancelRoute()
        perform(input,reason:reason,parent:reply)
    }
    private func checkInvitation(at now:Date,approached:Bool,parent:String?) {
        guard !focused && invitations.isEnabled else { return }
        // A scheduled invitation may wait until she lands. Never strand her mid-screen.
        guard !pet.excursionActive else { return }
        if invitations.expireIfUnanswered(at:now) {
            guard invitationShown, !invitationFlightAttempted, pet.bubbleMode != "hidden" else {
                interruptInvitation(invitationFlightAttempted ? "unfinished_flight" : "unavailable")
                return
            }
            finishInvitation(input:.unansweredPlay,result:"unanswered",reason:"unanswered_play",actor:.system)
            return
        }
        guard pet.bubbleMode != "hidden" else { return }
        guard invitations.requestDue(at:now,approached:approached,roll:Double.random(in:0..<1)) else { return }
        cancelRoute()
        cancelBedtime()
        invitationEvent = perform(.dependency,reason:approached ? "pet_approached_pointer" : "invitation_due",parent:parent)
        presentInvitation()
        scheduleInvitationDeadline()
    }
    private func scheduleInvitationDeadline() {
        guard automaticRoaming else { return }
        invitationTimer?.invalidate()
        guard !focused && invitations.isEnabled else { return }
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

extension Companion {
    // Only the installed app remembers a service choice. Tests use a fresh
    // in-memory shelf and an injected transport. A pilot has its own defaults.
    private static var knowledgeKey: String { "fish.knowledge." + FishKnowledge.provider }
    // Menu construction happens with the secondary mouse button down.
    private var hobbyReady: Bool {
        isAwake && visible && !riceGameActive && !pet.dragging && chatPanel?.window.isVisible != true &&
        state == "idle" && !lifeBusy && behavior.nextSleepUptime == nil &&
        !invitations.pending(at:invitationClock())
    }
    var shelfStatus: [String:Any] {
        var value = shelf.snapshot
        value["ready"] = hobbyReady
        value["knowledgeEnabled"] = knowledgeEnabled
        value["provider"] = FishKnowledge.provider
        value["busy"] = lookup != nil
        value["notice"] = lookupNotice
        if let fact = knowledgeFact {
            value["article"] = ["title":fact.title,"text":fact.text,"url":fact.source.absoluteString,
                                "credit":FishKnowledge.attribution]
        }
        return value
    }
    private func cancelLookup(clear: Bool = false) {
        knowledgeEpoch = UUID()
        if lookup != nil { lookupNotice = "已停止查阅。" }
        lookup?.cancel()
        lookup = nil
        if clear { knowledgeFact = nil; lookupNotice = "" }
    }
    private func resetShelf() {
        cancelLookup(clear:true)
        afterPastime = nil
        shelf = Pastimes()
    }
    private func knowledgeAccess(_ allow: Bool) {
        knowledgeEnabled = allow
        if automaticRoaming { UserDefaults.standard.set(allow, forKey:Self.knowledgeKey) }
        if !allow { cancelLookup(clear:true) }
    }
    private func lookUp(_ topic: String, now: Date, requested:Bool, parent:String?) {
        #if PILOT8
        guard journal.pilotDashboardAllowed, journal.mode != .paused, !failed, journal.mode != .ended || requested else { return }
        #endif
        guard isAwake, visible, knowledgeEnabled, lookup == nil, FishKnowledge.topics.contains(topic) else { return }
        cancelLookup(clear:true)
        lastLookup = now
        if automaticRoaming { UserDefaults.standard.set(now,forKey:Self.knowledgeKey + ".last") }
        let token = knowledgeEpoch
        let tick = lifeFields["tick_id"]
        lookupNotice = "正在查阅「" + topic + "」…"
        lookup = knowledgeFetch(topic) { [weak self] result in
            guard let self, self.knowledgeEpoch == token, self.knowledgeEnabled else { return }
            self.lookup = nil
            let canSpeak = self.lifeFields["tick_id"] == tick && self.available &&
                ["reading","idle"].contains(self.state) && !self.pet.bubbleVisible() &&
                !self.invitations.pending(at:self.invitationClock())
            switch result {
            case .success(let fact):
                self.knowledgeFact = fact
                self.lookupNotice = "刚刚查到的资料"
                // Only a local phrase formatted from validated public times
                // may appear as a chat-ready quote. Never quote web prose.
                if canSpeak, !fact.line.isEmpty {
                    self.share(fact.line,parent:parent,requested:requested)
                }
            case .failure:
                self.lookupNotice = "暂时没查到「" + topic + "」。可以稍后重试，读书和小游戏仍可用。"
                if canSpeak { self.share("这次没查到，晚点再试吧。",parent:parent,requested:requested) }
            }
        }
    }

    private func addPastimeMenu(_ menu: NSMenu) {
        let entry = menu.addItem(withTitle:"大肥鱼的日常",action:nil,keyEquivalent:"")
        let options = NSMenu(title:"大肥鱼的日常")
        options.autoenablesItems = false
        func add(_ label:String,_ id:String,enabled:Bool=true) {
            let option = options.addItem(withTitle:label,action:#selector(pastimeChosen(_:)),keyEquivalent:"")
            option.representedObject = id
            option.target = self
            option.isEnabled = enabled
        }
        for kind in Pastimes.Kind.allCases {
            if kind == .knowledge && !knowledgeEnabled { continue }
            add(kind.label,kind.rawValue,enabled:hobbyReady && (kind != .knowledge || lookup == nil))
        }
        if journal.pilotDashboardAllowed {
            options.addItem(.separator())
            add("查看书签、得分和随手记…","shelf")
            add(knowledgeEnabled ? "关闭联网查知识" : "允许联网查知识…","toggle")
        }
        entry.submenu = options
    }
    @objc private func pastimeChosen(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        if (id == "toggle" || id == "shelf") && !journal.pilotDashboardAllowed { return }
        if id == "toggle" {
            if knowledgeEnabled { knowledgeAccess(false) }
            else if confirm("允许大肥鱼向" + FishKnowledge.provider + "查资料吗？",
                            "只查香港日月出没时间。服务会看到公开日期、数据类别和网络地址，不发送你的位置、对话、日记、研究记录或密钥。自动查阅至少间隔两小时，随时可关。",
                            "允许联网查知识") { knowledgeAccess(true) }
        } else if id == "shelf" {
            web.start { result in
                if case .success(let url) = result, let life = URL(string:"#life",relativeTo:url) {
                    NSWorkspace.shared.open(life.absoluteURL)
                }
            }
        } else if let kind = Pastimes.Kind(rawValue:id) {
            do { _ = try requestPastime(kind) }
            catch { if !pet.bubbleVisible() && !pet.dragging { say("等我忙完再来吧。",parent:nil) } }
        }
    }
    @discardableResult
    func requestPastime(_ kind: Pastimes.Kind) throws -> String {
        guard hobbyReady && available else { throw ChatIssue("busy","等她手上的事结束后再试。") }
        if kind == .knowledge {
            guard knowledgeEnabled else { throw ChatIssue("off","联网查知识尚未开启。") }
            guard lookup == nil else { throw ChatIssue("busy","她还在查资料。") }
        }
        let now = Date()
        let hour = Calendar.current.component(.hour,from:now)
        let topic = kind == .knowledge ? FishKnowledge.topics.randomElement() : nil
        let turn = shelf.plan(kind,hour:hour,topic:topic)
        if pet.bubbleVisible() { pet.dismissCharacterLine() }
        // Deliberate play is labeled separately and does not reset the
        // autonomous life clock or consume unprocessed interaction counts.
        let parent = event(.menuOpened,actor:.participant,detail:["surface":"pastime","choice":kind.rawValue])
        applyLife(turn.decision,source:"local",cues:[:],parent:parent,at:now,
                  additional:["trigger":"requested"],requested:turn)
        return turn.decision.state
    }
    private func preparePastime(_ clip:String, at now:Date) -> Pastimes.Turn? {
        guard let kind = Pastimes.Kind(rawValue:clip), kind != .knowledge else { return nil }
        let hour = Calendar.current.component(.hour,from:now)
        if kind == .reading, lookup == nil, !failed, journal.mode != .paused,
           Pastimes.mayLookUp(enabled:knowledgeEnabled,now:now,last:lastLookup),
           let topic = FishKnowledge.topics.randomElement() {
            return shelf.plan(.knowledge,hour:hour,topic:topic)
        }
        return shelf.plan(kind,hour:hour)
    }
    private func presentPastime(_ turn:Pastimes.Turn, requested:Bool, id:String?, at now:Date) {
        shelf.commit(turn)
        // Let her finish a game or finish writing before she talks about it.
        if turn.kind == .gaming || turn.kind == .journaling {
            afterPastime = (turn.kind.clip,turn.line,id,requested)
            return
        }
        if let topic = turn.topic {
            lookUp(topic,now:now,requested:requested,parent:id)
        } else { share(turn.line,parent:id,requested:requested) }
    }
}

extension Companion {
    var focused: Bool { quiet.active(at:invitationClock()) }
    private var focusSummary: String {
        guard focused else { return "" }
        if let end = quiet.until {
            return "安静到 " + DateFormatter.localizedString(from:end,dateStyle:.none,timeStyle:.short)
        }
        return "专注模式"
    }

    private func addAttentionMenu(_ menu: NSMenu) {
        let controls = NSMenu(title:"专注与打扰")
        controls.autoenablesItems = false
        let root = menu.addItem(withTitle:focused ? "专注与打扰 · " + focusSummary : "专注与打扰",action:nil,keyEquivalent:"")
        root.submenu = controls
        func option(_ parent: NSMenu, _ label: String, _ key: String, _ checked: Bool) {
            let item = parent.addItem(withTitle:label,action:#selector(changeAttention(_:)),keyEquivalent:"")
            item.target = self
            item.representedObject = key
            item.state = checked ? .on : .off
        }
        option(controls,"正常陪伴","resume",!focused)
        option(controls,"安静半小时","halfHour",focused && quiet.until != nil)
        option(controls,"专注到手动恢复","focus",quiet.indefinite)
        controls.addItem(.separator())
        #if PILOT8
        controls.addItem(withTitle:"自动散步仅限屏幕下沿",action:nil,keyEquivalent:"").isEnabled = false
        #else
        option(controls,"禁止全屏小跑","bottom",quiet.bottomOnly)
        #endif
        for (label,kind,choices,current) in [("自言自语","remark",QuietHours.remarkChoices,quiet.remarkMinutes),
                                             ("主动邀玩","invite",PlayInvitation.choices,invitations.minutes)] {
            let list = NSMenu(title:label)
            controls.addItem(withTitle:label,action:nil,keyEquivalent:"").submenu = list
            for minutes in choices {
                let text = minutes == 0 ? "关闭" : (kind == "remark" ? "至少间隔 \(minutes) 分钟" : "每 \(minutes*3/4)–\(minutes) 分钟")
                option(list,text,kind + "." + String(minutes),current == minutes)
            }
        }
    }

    @objc private func changeAttention(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        selectAttention(key)
    }

    func selectAttention(_ key: String) {
        let now = invitationClock()
        switch key {
        case "resume", "halfHour", "focus":
            quiet.setFocus(key != "resume", until:key == "halfHour" ? now.addingTimeInterval(1800) : nil)
            if focused {
                interruptInvitation("focus")
                clearDragContext()
                cancelLookup()
                // Do not cancel a user's chat, rice chase, diary or study clock.
                if !riceGameActive && !pet.dragging {
                    if !pet.returnExcursionToFloor() { cancelRoute() }
                    if state != "blanket_sleep" { interruptPerformance() }
                }
                speech.stopSpeaking(at:.immediate)
                if pet.bubbleVisible() { endBubble("focus"); pet.dismissCharacterLine() }
                cancelBedtime()
            }
            setFocusTimer()
            scheduleInvitationDeadline()
        case "bottom":
            quiet.setBottomOnly(!quiet.bottomOnly)
            if quiet.bottomOnly { _ = pet.returnExcursionToFloor() }
        default:
            let pair = key.split(separator:".")
            guard pair.count == 2, let value = Int(pair[1]) else { return }
            if pair[0] == "remark", QuietHours.remarkChoices.contains(value) {
                quiet.setRemarks(value)
            } else if pair[0] == "invite", PlayInvitation.choices.contains(value), invitations.minutes != value {
                interruptInvitation("focus")
                clearDragContext()
                invitations.setMinutes(value,at:now)
                scheduleInvitationDeadline()
            } else { return }
        }
        event(.roamingChanged,actor:.participant,detail:["setting":key,"bottom_only":String(quiet.bottomOnly),
               "remark_minutes":String(quiet.remarkMinutes),"invitation_minutes":String(invitations.minutes)])
        refresh()
    }

    private func setFocusTimer() {
        focusTimer?.invalidate()
        focusTimer = nil
        guard automaticRoaming, let end = quiet.until else { return }
        let timer = Timer(fire:end,interval:0,repeats:false) { [weak self] _ in self?.resumeIfDue() }
        focusTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func resumeIfDue() {
        guard let until = quiet.until, invitationClock() >= until else { return }
        quiet.setFocus(false)
        setFocusTimer()
        scheduleInvitationDeadline()
        event(.roamingChanged,actor:.system,detail:["setting":"focus_expired"])
        refresh()
    }

    /// Only an actual automatic remark consumes its quota. Manual choices
    /// remain available even with focus enabled or automatic sharing disabled.
    private func share(_ line:String, parent:String?, requested:Bool) {
        let now = invitationClock()
        guard available, !invitations.pending(at:now),
              requested || (!pet.bubbleVisible() && quiet.canShare(at:now)) else { return }
        say(line,parent:parent)
        if !requested && pet.currentCard()?.title == line { quiet.shared(at:now) }
    }
}

#if PILOT8
extension Companion {
    private var pilotConnectionLabel: String {
        if pilotBeat.checking || pilotBeat.failures > 0 || pilotBeat.blocked { return pilotBeat.label }
        if !pilotHasNetwork { return "本机模式 · 未启用服务" }
        return pilotBeat.label
    }

    private func invalidatePilotBeat() {
        pilotEpoch = UUID()
        pilotBeat = PilotBeat()
    }
    private func stopPilotNetwork() {
        invalidatePilotBeat()
        pilotHasNetwork = false
        pilotPanel?.close()
        chatPanel?.window.close()
        cancelLifeRequest()
        invalidateDiary()
        cancelLookup()
        chat.forgetPilot()
    }
    private func reportPilot() { pilotPanel?.report(pilotConnectionLabel) }

    // Probe only when awake, consented and recording. The authorization and key
    // are re-read after launch. A locked keychain must not latch the app offline.
    func checkPilotConnection(at now:Date = Date(), manual:Bool = false) {
        guard pilotCanConnect, pilotBeat.start(at:now,manual:manual) else { return }
        let generation = pilotEpoch
        let identity = journal.enrollmentIdentity
        func finish(_ code:String) {
            guard pilotEpoch == generation, journal.enrollmentIdentity == identity, pilotCanConnect else { return }
            let retrying = pilotBeat.failures > 0 || pilotBeat.blocked
            pilotBeat.finish(code, at:now)
            if code == "ok" && (retrying || manual || recovery.blockedCode == "keychain" || diaryErrorCode == "keychain") {
                recovery = LifeRecovery()
                diaryRetry = .distantPast
                if lifeDestination != nil && !lifeBusy { life.next = .distantPast }
            }
            reportPilot()
        }
        do {
            let saved = try chat.config()
            guard pilotEpoch == generation, pilotCanConnect else { return }
            pilotHasNetwork = saved.ready
            guard saved.ready else {
                pilotBeat.finish("ok",at:now)
                reportPilot()
                return
            }
            reportPilot()
            chat.testConnection(heartbeat:true) { [weak self] result in
                guard self?.pilotEpoch == generation else { return }
                switch result {
                case .success: finish("ok")
                case .failure(let error): finish((error as? ChatIssue)?.code ?? "network")
                }
            }
        } catch { finish((error as? ChatIssue)?.code ?? "keychain") }
    }

    @objc func showPilotSettings() {
        guard pilotCanConnect else { return }
        let screen = pilotPanel ?? PilotAPIWindow()
        pilotPanel = screen
        screen.save = { [weak self] key,conversation,ticks,diaries,metadata in
            try self?.configurePilot(key:key,conversation:conversation,ticks:ticks,diaries:diaries,metadata:metadata)
        }
        screen.remove = { [weak self] in try self?.removePilotCredential() }
        screen.verify = { [weak self] in self?.checkPilotConnection(manual:true) }
        let config = try? chat.config()
        guard pilotCanConnect else { return }
        if let config, config.base != Pilot8.base || config.model != Pilot8.model {
            if journal.pilotDashboardAllowed { openDashboard(settings:true) }
            return
        }
        screen.show(chat:config?.pilotChat == true,life:lifeDestination == Pilot8.base,
                    diary:(try? journal.diaryDestination()) == Pilot8.base,record:config?.metadata == true,label:pilotConnectionLabel)
    }

    func configurePilot(key:String, conversation:Bool, ticks:Bool, diaries:Bool, metadata:Bool) throws {
        guard pilotCanConnect else { throw Journal.Failure() }
        let owner = journal.enrollmentIdentity
        let current = try chat.config()
        let network = conversation || ticks || diaries
        if !key.isEmpty && !(key.hasPrefix("sk-") && key.count >= 16) {
            throw ChatIssue("invalid_key","请检查 API Key 的格式。")
        }
        if !network && !key.isEmpty {
            throw ChatIssue("off","请先选择允许的联网项目。未保存新密钥。")
        }
        let fields:[String:Any] = ["base":Pilot8.base,"model":Pilot8.model,"key":key,
                          "enabled":network,"metadata":metadata,"instruction":""]
        var next = try current.applying(fields)
        next.pilotChat = conversation
        guard pilotCanConnect, journal.enrollmentIdentity == owner else { throw Journal.Failure() }
        try chatStore.save(next)
        invalidatePilotBeat()
        chat.forgetPilot()
        resetLifeContext()
        invalidateDiary()
        do {
            guard pilotCanConnect, journal.enrollmentIdentity == owner else { throw Journal.Failure() }
            if ticks { _ = try lifeAction("enable") }
            else { _ = try lifeAction("disable") }
            if diaries { _ = try diaryAction("enable") }
            else if try journal.diaryDestination() != Pilot8.localDiary { try journal.allowDiary(destination:Pilot8.localDiary) }
        } catch {
            try? chatStore.remove()
            chat.forgetPilot()
            lifeDestination = nil
            throw error
        }
        pilotHasNetwork = network
        if ticks { life.next = .distantPast }
        checkPilotConnection(manual:true)
    }

    func removePilotCredential() throws {
        invalidatePilotBeat()
        chat.forgetPilot()
        resetLifeContext()
        invalidateDiary()
        pilotHasNetwork = false
        try chatStore.remove()
        lifeDestination = nil
        try journal.allowLife(destination:nil)
        if try journal.diaryDestination() != Pilot8.localDiary {
            try journal.allowDiary(destination:journal.mode == .active ? Pilot8.localDiary : nil)
        }
    }
    @objc private func removePausedCredential() {
        guard confirm("移除这次预试的密钥？","删除钥匙串中的预试密钥，并撤销联网许可。","移除密钥") else { return }
        do { try removePilotCredential() } catch { NSAlert(error:error).runModal() }
    }

}
#endif
