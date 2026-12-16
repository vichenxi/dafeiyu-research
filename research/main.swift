import AppKit
import OSLog

let fm = FileManager.default
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
do {
    let resources = Bundle.main.resourceURL!
    let assetRoot = resources.appendingPathComponent("assets")
    let data = try Data(contentsOf: assetRoot.appendingPathComponent("pet-manifest.json"))
    guard let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Journal.Failure() }
    #if !PILOT8
    if CommandLine.arguments.contains("--test-deepseek") || CommandLine.arguments.contains("--test-deepseek-with-prompt") {
        guard CommandLine.arguments.count == 2 else { exit(2) }
        Task { @MainActor in await runDeepSeekDiagnostics(allowInteraction:CommandLine.arguments.contains("--test-deepseek-with-prompt")) }
        dispatchMain()
    }
    #endif
    #if PILOT8
    let chatTest = false, behaviorTest = false, invitationTest = false, riceTest = false
    let routinesTest = false, hobbiesTest = false, focusTest = false, test = false
    #else
    let chatTest = CommandLine.arguments.contains("--chat-smoke-test")
    let behaviorTest = CommandLine.arguments.contains("--behavior-smoke-test")
    let invitationTest = CommandLine.arguments.contains("--invitation-smoke-test")
    let riceTest = CommandLine.arguments.contains("--rice-play-smoke-test")
    let routinesTest = CommandLine.arguments.contains("--routines-smoke-test")
    let hobbiesTest = CommandLine.arguments.contains("--pastime-smoke-test")
    let focusTest = CommandLine.arguments.contains("--focus-smoke-test")
    let test = focusTest || hobbiesTest || riceTest || routinesTest || behaviorTest || invitationTest || chatTest || CommandLine.arguments.contains("--smoke-test")
    #endif
    #if PILOT8
    let dataFolder = Pilot8.folder
    #else
    let dataFolder = Companion.isPilotBuild ? "DafeiyuResearch-Pilot7" : "DafeiyuResearch"
    #endif
    let folder = test ? fm.temporaryDirectory.appendingPathComponent("fish-smoke-" + UUID().uuidString)
                      : try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                              .appendingPathComponent(dataFolder)
    #if PILOT8
    if !test {
        try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let fd = open(folder.appendingPathComponent(".pilot8.lock").path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw Journal.Failure() }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 { exit(0) } // held until process exit
    }
    #endif
    // A fixed late evening makes the automatic diary schedule test independent of wall time.
    let fixtureTime = Calendar.current.date(bySettingHour:23,minute:5,second:0,of:Date()) ?? Date()
    let journal = try Journal(folder: folder, clock:chatTest ? { fixtureTime } : Date.init)
    let model = ClipPlayer(manifest: manifest)
    let pet = PetController(model: model, manifest: manifest, assetRoot: assetRoot.appendingPathComponent("pet"),
                            layoutURL: folder.appendingPathComponent("layout.json"), webuiURL: "",
                            eventLogURL: nil, snapshotURL: nil, standalone: true)
    let card = try Data(contentsOf: resources.appendingPathComponent("persona.json"))
    let persona = try Persona(data: card, clips: Set(model.clips.keys))
    let character = try String(contentsOf:resources.appendingPathComponent("character.txt"), encoding:.utf8)
    let configuration = URLSessionConfiguration.ephemeral
    #if !PILOT8
    if test { configuration.protocolClasses = [ChatFixture.self] }
    #endif
    var fixturePop = 0
    var invitationTime = Date()
    let companion = Companion(pet:pet, journal:journal, persona:persona, character:character,
                              chatStore:ChatSettingsStore(temporary:test), transport:configuration, scheduleStrolls:!test,
                              meals:MealRoutine(defaults:test ? nil : .standard),
                              invitations:PlayInvitation(defaults:test ? nil : .standard,now:behaviorTest ? invitationTime.addingTimeInterval(-7201) : invitationTime),
                              invitationClock:(invitationTest || focusTest) ? { invitationTime } : Date.init,
                              bubbleOutcome:{
                                  if routinesTest {
                                      defer { fixturePop += 1 }
                                      return .draw(roll:fixturePop == 0 ? 1 : 0,lineIndex:0)
                                  }
                                  return .draw()
                              })
    app.delegate = companion
    companion.launch()
    #if PILOT8
    if !test && journal.mode == .off {
        DispatchQueue.main.async { companion.consentPilot() }
    }
    #endif
    if !test && journal.pilotDashboardAllowed && CommandLine.arguments.contains("--review-last-play") {
        // The same one-shot action used by the Life page; the pet owns the credential and transport.
        DispatchQueue.main.async {
            let log = Logger(subsystem:"org.localresearch.dafeiyu",category:"PlayReview")
            log.notice("Starting requested review")
            companion.reviewLastPlay { result in
                switch result {
                case .success: log.notice("Saved model play review")
                case .failure(let error): log.error("Play review stopped: \(error.localizedDescription, privacy: .public)")
                }
                companion.web.start { outcome in
                    if case .success(let url) = outcome, let life = URL(string:"#life",relativeTo:url) {
                        NSWorkspace.shared.open(life.absoluteURL)
                    }
                }
            }
        }
    } else if !test && CommandLine.arguments.contains("--dashboard") { companion.showTimeline() }
    #if !PILOT8
    if focusTest {
        Task { @MainActor in
            do { try verifyFocus(companion) { invitationTime.addTimeInterval($0) }; app.terminate(nil) }
            catch { print("Focus verification failed:",error.localizedDescription); exit(1) }
        }
    } else if hobbiesTest {
        Task { @MainActor in
            do { try await verifyPastimes(companion); app.terminate(nil) }
            catch { print("Pastime verification failed:",error.localizedDescription); exit(1) }
        }
    } else if invitationTest {
        Task { @MainActor in
            do { try verifyInvitations(companion) { invitationTime.addTimeInterval($0) }; app.terminate(nil) }
            catch { print("Invitation verification failed:",error.localizedDescription); exit(1) }
        }
    } else if riceTest {
        Task { @MainActor in
            do { try await verifyRicePlay(companion); app.terminate(nil) }
            catch { print("Rice play verification failed:",error.localizedDescription); exit(1) }
        }
    } else if routinesTest {
        Task { @MainActor in
            do { try await verifyRoutines(companion); app.terminate(nil) }
            catch { print("Routine verification failed:",error.localizedDescription); exit(1) }
        }
    } else if behaviorTest {
        Task { @MainActor in
            do { try verifyBehaviors(companion); app.terminate(nil) }
            catch { print("Behavior verification failed:",error.localizedDescription); exit(1) }
        }
    } else if chatTest {
        Task { @MainActor in
            do {
                try await verifyChat(companion)
                try await verifyLifeIntegration(companion)
                try await verifyPilotRecovery(companion)
                app.terminate(nil)
            }
            catch { print("Chat verification failed:", error.localizedDescription); exit(1) }
        }
    } else if test {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            do {
                guard pet.panel?.isVisible == true, pet.panel?.isOpaque == false, pet.panel?.level == .floating,
                      let view = pet.contentView, let panel = pet.panel else { throw Journal.Failure() }
                let rect = pet.petRect()
                guard let image = NSImage(contentsOf: pet.assetRoot.appendingPathComponent(model.frame)), image.isValid else { throw Journal.Failure() }
                try verifyRoaming(companion)
                let start = panel.frame.origin
                companion.attemptStroll()
                RunLoop.current.run(until: Date().addingTimeInterval(0.85))
                guard hypot(panel.frame.minX - start.x, panel.frame.minY - start.y) > 1 else {
                    print("Roaming did not start"); throw Journal.Failure()
                }
                guard panel.styleMask.contains(.nonactivatingPanel), view.acceptsFirstMouse(for: nil),
                      !pet.isInteractive(at: NSPoint(x: rect.minX + 1, y: rect.minY + 1)) else { throw Journal.Failure() }
                var head: NSPoint?
                for y in stride(from: rect.minY, to: rect.minY + rect.height * 0.45, by: 4) {
                    let candidate = NSPoint(x: rect.midX, y: y)
                    if pet.isInteractive(at: candidate) { head = candidate; break }
                }
                guard let head = head else { throw Journal.Failure() }
                let point = view.convert(head, to: nil)
                let event = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: 0,
                                               windowNumber: panel.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0)!
                view.mouseDown(with: event)
                view.mouseUp(with: event)
                guard model.activeClipName == "head_pat" else { throw Journal.Failure() }
                view.display()
                let origin = panel.frame.origin
                pet.beginDrag(); pet.beginDrag()
                panel.setFrameOrigin(NSPoint(x: origin.x - 16, y: origin.y + 8))
                pet.updateDrag(); pet.endDrag()
                guard panel.frame.origin != origin else { throw Journal.Failure() }
                guard model.activeClipName == "dragging_release" else { throw Journal.Failure() }
                companion.toggleVisible()
                guard !panel.isVisible else { throw Journal.Failure() }
                companion.toggleVisible()
                guard panel.isVisible else { throw Journal.Failure() }
                companion.nap()
                view.mouseDown(with: event)
                view.mouseUp(with: event)
                view.display()
                companion.feed()
                view.display()
                companion.feed()
                view.display()
                companion.mute()
                companion.mute()

                companion.pause()
                let captured = try journal.rows()
                view.mouseDown(with: event)
                view.mouseUp(with: event)
                view.display()
                let afterPause = try journal.rows()
                guard captured == afterPause else { throw Journal.Failure() }
                let types = Set(captured.compactMap { $0["event_type"] })
                let required: Set<String> = ["touch","drag","dragRelease","feed","sleep","stroll","personaDecision",
                    "animationStarted","animationInterrupted","animationDrawn","bubbleRequested","bubbleDrawn",
                    "hidden","shown","paused","mute","unmute","animationEnded","animationPass","walkStarted","walkEnded","walkInterrupted"]
                guard required.isSubset(of: types) else {
                    print("Missing events", required.subtracting(types)); throw Journal.Failure()
                }
                let completedRoutes = captured.filter { $0["event_type"] == "walkEnded" }
                guard completedRoutes.count == 3,
                      let route = captured.first(where: { $0["event_id"] == completedRoutes.last?["parent_event_id"] }),
                      route["event_type"] == "walkStarted", route["event_payload"]?.contains("return") == true
                else { print("Missing completed homeward route"); throw Journal.Failure() }
                var ids = Set<String>()
                for row in captured {
                    let parent = row["parent_event_id"] ?? ""
                    guard parent.isEmpty || ids.contains(parent) else { throw Journal.Failure() }
                    guard ids.insert(row["event_id"]!).inserted else { throw Journal.Failure() }
                }
                let decisions = captured.filter { $0["event_type"] == "personaDecision" }
                guard decisions.allSatisfy({ $0["event_payload"]!.contains("ALMA-native-1") }),
                      decisions.contains(where: { $0["event_payload"]!.contains("satisfaction.feed") }) else { throw Journal.Failure() }
                try journal.export(csv: true).write(to: folder.appendingPathComponent("smoke.csv"))
                try journal.export(csv: false).write(to: folder.appendingPathComponent("smoke.json"))
                print("Verified event count:", captured.count, "unique types:", types.sorted())
                print("PASS: NSPanel, frame decode, touch, drag, hide/show, pause. Synthetic database: " + folder.path)
                companion.web.start { result in
                    do {
                        let url = try result.get()
                        let probe = DashboardProbe(url: url, expectedCount: captured.count)
                        probe.run { success in
                            withExtendedLifetime(probe) { }
                            if success { print("PASS: WebKit dashboard and local API"); app.terminate(nil) }
                            else { exit(1) }
                        }
                    } catch { print("Web listener unavailable"); exit(1) }
                }
            } catch { print("GUI smoke failed"); exit(1) }
        }
    }
    #endif
    withExtendedLifetime(companion) { app.run() }
} catch {
    let alert = NSAlert()
    alert.messageText = "大肥鱼启动失败"
    alert.informativeText = "请检查应用资源及本地数据目录的读写权限。"
    alert.runModal()
    exit(1)
}
