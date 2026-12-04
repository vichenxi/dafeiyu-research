import AppKit

let fm = FileManager.default
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
do {
    let resources = Bundle.main.resourceURL!
    let assetRoot = resources.appendingPathComponent("assets")
    let data = try Data(contentsOf: assetRoot.appendingPathComponent("pet-manifest.json"))
    guard let manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Journal.Failure() }
    let chatTest = CommandLine.arguments.contains("--chat-smoke-test")
    let test = chatTest || CommandLine.arguments.contains("--smoke-test")
    let folder = test ? fm.temporaryDirectory.appendingPathComponent("fish-smoke-" + UUID().uuidString)
                      : try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                              .appendingPathComponent("DafeiyuResearch")
    let journal = try Journal(folder: folder)
    let model = ClipPlayer(manifest: manifest)
    let pet = PetController(model: model, manifest: manifest, assetRoot: assetRoot.appendingPathComponent("pet"),
                            layoutURL: folder.appendingPathComponent("layout.json"), webuiURL: "",
                            eventLogURL: nil, snapshotURL: nil, standalone: true)
    let card = try Data(contentsOf: resources.appendingPathComponent("persona.json"))
    let persona = try Persona(data: card, clips: Set(model.clips.keys))
    let character = try String(contentsOf:resources.appendingPathComponent("character.txt"), encoding:.utf8)
    let configuration = URLSessionConfiguration.ephemeral
    if test { configuration.protocolClasses = [ChatFixture.self] }
    let companion = Companion(pet:pet, journal:journal, persona:persona, character:character,
                              chatStore:ChatSettingsStore(temporary:test), transport:configuration, scheduleStrolls:!test)
    app.delegate = companion
    companion.launch()
    if !test && CommandLine.arguments.contains("--dashboard") { companion.showTimeline() }
    if chatTest {
        Task { @MainActor in
            do { try await verifyChat(companion); app.terminate(nil) }
            catch { print("Chat verification failed:", error.localizedDescription); exit(1) }
        }
    } else if test {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            do {
                guard pet.panel?.isVisible == true, pet.panel?.isOpaque == false, pet.panel?.level == .floating,
                      let view = pet.contentView, let panel = pet.panel else { throw Journal.Failure() }
                let rect = pet.petRect()
                guard let image = NSImage(contentsOf: pet.assetRoot.appendingPathComponent(model.frame)), image.isValid else { throw Journal.Failure() }
                // Exercise complete trips using real render timers and the real visible frame.
                let home = panel.frame.origin
                var visitedGaits = Set<String>()
                var directions = Set<Bool>()
                for leg in 0..<3 {
                    if leg == 2 { try companion.beginObservation() }
                    if leg == 1 {
                        // Exercise the brisk gait even with a fresh, calm persona.
                        pet.apply(["kind":"play", "clip":"stroll_run", "loop":true])
                        pet.apply(["kind":"walk", "clip":"stroll_run"])
                    } else { companion.attemptStroll() }
                    visitedGaits.insert(model.activeClipName)
                    guard let gaits = manifest["moveClips"] as? [String:[String:Any]],
                          let gait = gaits[model.activeClipName],
                          let lead = gait["leadFrames"] as? Int,
                          let cycle = gait["cycleFrames"] as? Int else { throw Journal.Failure() }
                    let departure = panel.frame.origin
                    var movingPoses = Set<Int>()
                    var atRest: NSPoint?
                    guard model.activeClipName != "idle" else { throw Journal.Failure() }
                    guard let displaySize = panel.screen?.visibleFrame.size else { throw Journal.Failure() }
                    let diagonal = hypot(Double(displaySize.width), Double(displaySize.height))
                    let deadline = Date().addingTimeInterval(6 + diagonal / 32)
                    while model.activeClipName != "idle" && Date() < deadline {
                        RunLoop.current.run(until: Date().addingTimeInterval(0.04))
                        guard let screen = panel.screen else { throw Journal.Failure() }
                        if model.activeClipName != "idle" {
                            if model.frameIndex < lead {
                                guard panel.frame.origin == departure else { print("Slid during turn"); throw Journal.Failure() }
                            } else if model.frameIndex < lead + cycle {
                                if panel.frame.origin != departure { movingPoses.insert(model.frameIndex) }
                            } else {
                                if let atRest, panel.frame.origin != atRest { print("Slid after landing"); throw Journal.Failure() }
                                atRest = panel.frame.origin
                            }
                        }
                        let petArea = panel.convertToScreen(view.convert(pet.petRect(),to:nil))
                        guard screen.visibleFrame.insetBy(dx:-1,dy:-1).contains(petArea) else {
                            print("Roaming outside usable display"); throw Journal.Failure()
                        }
                    }
                    directions.insert(panel.frame.minX > departure.x)
                    guard model.activeClipName == "idle", movingPoses.count >= 4, atRest != nil else {
                        print("Incomplete gait", movingPoses.count, atRest as Any); throw Journal.Failure()
                    }
                }
                guard directions.count == 2, visitedGaits == ["stroll_walk","stroll_run"] else { throw Journal.Failure() }
                guard hypot(panel.frame.minX-home.x,panel.frame.minY-home.y) < 2 else {
                    print("Did not return home"); throw Journal.Failure()
                }
                companion.attemptStroll()
                companion.toggleVisible()
                let hiddenOrigin = panel.frame.origin
                RunLoop.current.run(until:Date().addingTimeInterval(0.25))
                guard !panel.isVisible, hiddenOrigin == panel.frame.origin, model.activeClipName == "idle" else { throw Journal.Failure() }
                companion.toggleVisible()
                print("PASS: two full 2D trips, return to anchor, hidden stop")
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
                guard completedRoutes.count == 1,
                      let route = captured.first(where: { $0["event_id"] == completedRoutes[0]["parent_event_id"] }),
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
    withExtendedLifetime(companion) { app.run() }
} catch {
    let alert = NSAlert()
    alert.messageText = "大肥鱼启动失败"
    alert.informativeText = "请检查应用资源及本地数据目录的读写权限。"
    alert.runModal()
    exit(1)
}
