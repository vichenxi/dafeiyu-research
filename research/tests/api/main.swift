import Foundation

// Standalone transport checks. A private URLProtocol intercepts every request.
@MainActor
func exercise() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [ChatFixture.self]
    let store = ChatSettingsStore(temporary:true)
    var config = ChatSettings()
    config.key = "synthetic-key"
    config.enabled = true
    config.instruction = "synthetic-private-turn"
    try store.save(config)
    let card = try Data(contentsOf:URL(fileURLWithPath:"research/persona.json"))
    let manifest = try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:"assets/pet-manifest.json"))) as! [String:Any]
    let assets = manifest["clips"] as! [String:Any]
    let persona = try Persona(data:card,clips:Set(assets.keys).union(["stroll_walk","stroll_run"]))
    var reads = 0
    let chat = FishChat(store:store,character:"synthetic",configuration:configuration) {
        reads += 1
        return (persona,"idle",nil)
    }
    var calls = [(String,String,Int?)]()
    chat.onHealth = { kind,code,ms,http in
        dispatchPrecondition(condition:.onQueue(.main))
        precondition(ms >= 0)
        calls.append((kind,code,http))
    }
    func check(_ kind: String, _ code: String = "ok", _ http: Int? = 200) {
        precondition(calls.count == 1 && calls.removeFirst() == (kind,code,http), "bad diagnostics for \(kind) / \(code)")
    }
    let _: String = try await withCheckedThrowingContinuation { continuation in
        chat.testConnection { continuation.resume(with:$0) }
    }
    check("models")
    chat.draft = "synthetic-private-turn"
    let _: String = try await withCheckedThrowingContinuation { continuation in
        chat.testLife { continuation.resume(with:$0) }
    }
    check("probe")
    let messages = ChatFixture.lifeTurns.last!
    let synthetic = try LifeTickContext.diagnostic.messages()
    precondition(reads == 0 && chat.lines.isEmpty && chat.draft == "synthetic-private-turn" && messages == synthetic)
    precondition(!String(describing:messages).contains("synthetic-"))
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat")
    precondition(chat.lines.count == 2 && reads == 1)
    chat.draft = "synthetic-still-editing"
    for (test,kind) in [(chat.testChat,"probeChat"), (chat.testDiary,"probeDiary")] {
        let _: String = try await withCheckedThrowingContinuation { continuation in
            test { continuation.resume(with:$0) }
        }
        check(kind)
        precondition(chat.lines.count == 2 && reads == 1 && chat.draft == "synthetic-still-editing")
        let sent = ChatFixture.turns.last!
        precondition(sent.count == 2 && !String(describing:sent).contains("synthetic"))
    }

    func life(_ model: String, cancel: Bool = false) async throws -> LifeDecision {
        var settings = config
        settings.model = model
        return try await withCheckedThrowingContinuation { continuation in
            do {
                let request = try chat.decideLife(.diagnostic,using:settings) { continuation.resume(with:$0) }
                if cancel { request.cancel() }
            } catch { continuation.resume(throwing:error) }
        }
    }
    let moment = try await life("deepseek-flash")
    precondition(moment.clip == "hum")
    check("life")
    let cases: [(String,String,Int?)] = [
        ("empty","empty",200), ("length","truncated",200), ("malformed","life_format",200), ("timeout","timeout",nil),
        ("400","request",400), ("401","unauthorized",401), ("402","balance",402), ("404","not_found",404),
        ("429","limited",429), ("503","provider",503), ("cancel","cancelled",nil)
    ]
    for (model,code,http) in cases {
        do {
            _ = try await life("fixture-life-" + model,cancel:code == "cancelled")
            fatalError("accepted \(model)")
        } catch let issue as ChatIssue {
            precondition(issue.code == code && !issue.message.contains("synthetic-"))
        }
        if code == "cancelled" { precondition(calls.isEmpty) }
        else { check("life",code,http) }
    }
    let draft = Journal.DiaryDraft(owner:"synthetic-owner",day:1,
                                   facts:[("synthetic-id","吃饭"),("synthetic-id-2","散步")],
                                   consentBoundary:"synthetic-boundary")
    func diary(_ settings: ChatSettings) async throws -> [String] {
        try await withCheckedThrowingContinuation { continuation in
            do { _ = try chat.writeDiary(draft,using:settings) { continuation.resume(with:$0) } }
            catch { continuation.resume(throwing:error) }
        }
    }
    let written = try await diary(config)
    precondition(written.count == draft.facts.count)
    check("diary")
    precondition(!String(describing:ChatFixture.turns.last!).contains("synthetic-"))
    config.model = "fixture-diary-malformed"
    do {
        _ = try await diary(config)
        fatalError("accepted mismatched diary")
    } catch let issue as ChatIssue where issue.code == "diary_format" {}
    check("diary","diary_format")
    config.model = "fixture-reconnect"
    var fields = config.publicFields
    fields["key"] = ""
    try chat.save(fields)
    chat.draft = "Dropped message"
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat","network",nil)
    precondition(chat.draft == "Dropped message" && chat.lines.isEmpty)
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat")
    precondition(chat.lines.count == 2 && ChatFixture.turns.last?.count == 2)
    do {
        _ = try await diary(config)
        fatalError("Diary should have disconnected")
    } catch let issue as ChatIssue where issue.code == "network" {}
    check("diary","network",nil)
    let retry = try await diary(config)
    precondition(retry.count == 2)
    check("diary")
    do {
        _ = try await life(config.model)
        fatalError("Life tick should have disconnected")
    } catch let issue as ChatIssue where issue.code == "network" {}
    check("life","network",nil)
    _ = try await life(config.model)
    check("life")
    chat.reset()
    let before = ChatFixture.requests
    let cue = "synthetic-private-bubble"
    chat.draft = "An unsent draft"
    chat.open(replyingTo:cue)
    precondition(chat.draft == "An unsent draft" && chat.quote?.text == cue && chat.lines.isEmpty)
    chat.cancelReply()
    precondition(chat.quote == nil && chat.draft == "An unsent draft" && ChatFixture.requests == before)
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat")
    precondition(!String(describing:ChatFixture.turns.last!).contains(cue))
    chat.open(replyingTo:cue)
    chat.draft = "fixture-error"
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat","limited",429)
    precondition(chat.quote?.text == cue && chat.draft == "fixture-error")
    chat.draft = "Manual reply"
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat")
    precondition(chat.quote == nil && chat.lines[2].replyingTo == cue)
    precondition(ChatFixture.turns.last?.first?["content"]?.contains(cue) == true)
    precondition(ChatFixture.turns.last?.last?["content"] == "Manual reply")
    chat.draft = "Unrelated turn"
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat")
    precondition(!String(describing:ChatFixture.turns.last!).contains(cue))
    // Make the window close race all three independent background operations.
    // Each simulated response arrives later, after the generation has changed.
    func overlap(_ reset: () throws -> Void, all: Bool) async throws {
        var outcomes = [String:String]()
        func capture<T>(_ kind: String, _ result: Result<T,Error>) {
            switch result {
            case .success: outcomes[kind] = "ok"
            case .failure(let error): outcomes[kind] = (error as? ChatIssue)?.code ?? "unexpected"
            }
        }
        let active = try chat.config()
        _ = try chat.decideLife(.diagnostic,using:active) { capture("life",$0) }
        _ = try chat.writeDiary(draft,using:active) { capture("diary",$0) }
        chat.testChat { capture("probeChat",$0) }
        chat.open(replyingTo:cue)
        chat.draft = "synthetic-cancelled-turn"
        chat.send()
        precondition(chat.waiting && chat.quote != nil)
        try reset()
        precondition(!chat.waiting && chat.quote == nil && chat.lines.isEmpty)
        chat.draft = "New draft"
        for _ in 0..<100 where outcomes.count < 3 { try await Task.sleep(nanoseconds:30_000_000) }
        precondition(outcomes.count == 3 && outcomes.values.allSatisfy { $0 == (all ? "changed" : "ok") })
        precondition(chat.draft == "New draft" && chat.notice.isEmpty && chat.lines.isEmpty)
        let expected = all ? [] : ["diary","life","probeChat"]
        precondition(calls.map { $0.0 }.sorted() == expected && calls.allSatisfy { $0.1 == "ok" })
        calls.removeAll()
    }
    try await overlap(chat.clearConversation,all:false)
    chat.send()
    for _ in 0..<100 where chat.waiting { try await Task.sleep(nanoseconds:30_000_000) }
    check("chat")
    precondition(chat.lines.count == 2 && ChatFixture.turns.last?.count == 2)
    fields["model"] = "deepseek-flash"
    try await overlap({ try chat.save(fields) },all:true)
    try await overlap(chat.reset,all:true)
    try await overlap(chat.disconnect,all:true)
    print("PASS: closing chat preserves life, diary and checks; service and study changes invalidate pending responses")
    print("PASS: speech quote cancellation, explicit send, failure, retry, one-turn lifetime and cleanup")
    print("PASS: isolated probes, all 7 channels, null metadata, sanitized errors, cancellation and chat/life/diary recovery without reconfiguration")
}

try await exercise()
