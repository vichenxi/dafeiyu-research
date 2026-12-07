import AppKit
import WebKit

/// Only installed by the isolated smoke-test entry point. Never contacts an external service.
final class ChatFixture: URLProtocol {
    static var turns: [[[String:String]]] = []
    static var lifeTurns: [[[String:String]]] = []
    static var requests = 0
    private var delivery: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var code = 200
        var simulateTimeout = false
        var result: [String:Any] = ["data":[["id":"deepseek-flash"]]]
        if !["provider.invalid","api.deepseek.com"].contains(url.host ?? "") || request.value(forHTTPHeaderField:"Authorization") != "Bearer synthetic-key" { code = 401 }
        if url.path.hasSuffix("/chat/completions") {
            var body = request.httpBody ?? Data()
            if body.isEmpty, let stream = request.httpBodyStream {
                stream.open()
                var bytes = [UInt8](repeating:0,count:4096)
                while true { let n = stream.read(&bytes,maxLength:bytes.count); if n <= 0 { break }; body.append(contentsOf:bytes.prefix(n)) }
                stream.close()
            }
            let json = (try? JSONSerialization.jsonObject(with:body)) as? [String:Any]
            let messages = json?["messages"] as? [[String:String]] ?? []
            let life = messages.first?["content"]?.hasPrefix("[\(LifeTickContext.promptVersion)]") == true
            DispatchQueue.main.async {
                if life { Self.lifeTurns.append(messages) } else { Self.turns.append(messages) }
            }
            if messages.last?["content"] == "fixture-error" { code = 429 }
            var reply = "模拟回复：蓝色贝壳。"
            if life {
                let decision = LifeDecision(state:"试着哼一支小曲", thought:"刚想起一段旋律，趁现在哼两句。",
                                            action:"轻轻晃着身子哼歌", emotion:"satisfaction", strength:0.42, clip:"hum")
                reply = String(decoding:try! JSONEncoder().encode(decision), as:UTF8.self)
                if json?["model"] as? String == "fixture-life-malformed" { reply = "{\"clip\":\"missing\"}" }
                if json?["model"] as? String == "fixture-life-429" { code = 429 }
                simulateTimeout = json?["model"] as? String == "fixture-life-timeout"
            } else if json?["response_format"] != nil {
                let facts = (messages.last?["content"] ?? "").components(separatedBy:"\n")
                let body = try! JSONEncoder().encode(["lines":facts.map { "鱼记：" + $0 }])
                reply = String(decoding:body,as:UTF8.self)
            }
            result = ["choices":[["message":["role":"assistant","content":reply]]]]
        }
        let response = HTTPURLResponse(url:url,statusCode:code,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        let bytes = try! JSONSerialization.data(withJSONObject:result)
        DispatchQueue.main.async { Self.requests += 1 }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if simulateTimeout {
                self.client?.urlProtocol(self,didFailWithError:URLError(.timedOut))
                return
            }
            self.client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            self.client?.urlProtocol(self,didLoad:bytes)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        delivery = item
        DispatchQueue.main.asyncAfter(deadline:.now()+0.18,execute:item)
    }
    override func stopLoading() { delivery?.cancel() }
}

@MainActor
func verifyChat(_ companion: Companion) async throws {
    func check(_ value: Bool, _ reason: String) throws { if !value { print(reason); throw Journal.Failure() } }
    func wait(_ predicate: () -> Bool) async throws {
        for _ in 0..<100 {
            if predicate() { return }
            try await Task.sleep(nanoseconds:50_000_000)
        }
        throw ChatIssue("test_timeout","等待测试状态超时")
    }
    let url: URL = try await withCheckedThrowingContinuation { continuation in companion.web.start { continuation.resume(with:$0) } }
    // Exercise the actual dashboard controls, including a browser-origin POST.
    let browser = WKWebView()
    browser.load(URLRequest(url:URL(string:"#settings",relativeTo:url)!.absoluteURL))
    let until = Date().addingTimeInterval(8)
    while Date() < until {
        if (try? await browser.evaluateJavaScript("document.getElementById('providerFields')?.disabled === false")) as? Bool == true { break }
        try await Task.sleep(nanoseconds:80_000_000)
    }
    let result = try await browser.callAsyncJavaScript("""
        const el=id=>document.getElementById(id);
        el('providerBase').value='https://provider.invalid/v1/chat/completions';
        el('providerModel').value='deepseek-flash';
        el('providerKey').value='synthetic-key';
        el('allowChat').checked=true; el('logChat').checked=true;
        el('providerForm').requestSubmit();
        const wait=ms=>new Promise(r=>setTimeout(r,ms));
        for(let i=0;i<90&&el('providerFields').disabled;i++)await wait(45);
        if(!el('providerNote').textContent.includes('已保存')||el('providerKey').value!=='')return 'save failed: '+el('providerNote').textContent;
        const cfg=await(await fetch('api/settings')).text();
        if(cfg.includes('synthetic-key')||!JSON.parse(cfg).hasKey||JSON.parse(cfg).base!=='https://provider.invalid/v1')return 'settings mismatch';
        const denied=await fetch('api/settings/remove',{method:'POST',body:'{}'});
        if(denied.status!==403)return 'write guard';
        el('testProvider').click();
        for(let i=0;i<90&&el('providerFields').disabled;i++)await wait(45);
        return el('providerNote').textContent;
        """,arguments:[:],in:nil,contentWorld:.page) as? String
    try check(result?.contains("连接成功") == true,result ?? "no settings result")
    try companion.beginObservation()
    companion.heartbeat(at:Calendar.current.date(bySettingHour:11,minute:0,second:0,of:Date())!)
    companion.pet.contentView?.display()
    let pulseRows = try companion.journal.rows()
    let byID = Dictionary(uniqueKeysWithValues:pulseRows.map { ($0["event_id"]!, $0) })
    var chain = pulseRows.last { $0["event_type"] == "animationDrawn" }
    for kind in ["animationDrawn","animationStarted","expression","lifeTick","heartbeat"] {
        try check(chain?["event_type"] == kind, "missing visible expression chain " + kind)
        chain = chain?["parent_event_id"].flatMap { byID[$0] }
    }
    companion.openChat()
    let chat = companion.chat
    chat.draft = "synthetic-private-turn"
    chat.send()
    chat.send()
    try await wait { !chat.waiting }
    try check(chat.lines.count == 2 && ChatFixture.turns.count == 1,"first reply")
    try await wait { (try? companion.journal.rows(types:[]).contains { $0["event_type"] == "chatDisplayed" }) == true }
    chat.draft = "还记得吗"
    chat.send()
    try await wait { !chat.waiting }
    let history = ChatFixture.turns.last ?? []
    try check(history.count == 4 && history[0]["content"]?.contains("鲸鱼娘") == true &&
              history[0]["content"]?.contains("模拟心境") == true &&
              history[1]["content"] == "synthetic-private-turn" && history[2]["role"] == "assistant","persona/history")
    chat.draft = "fixture-error"
    chat.send()
    try await wait { !chat.waiting }
    try check(chat.draft == "fixture-error" && !chat.notice.isEmpty,"provider error and retry")
    let recorded = try companion.journal.rows()
    let reply = recorded.first { $0["event_type"] == "chatReceived" }!
    try check(recorded.contains { $0["event_type"] == "chatDisplayed" && $0["parent_event_id"] == reply["event_id"] } &&
              recorded.contains { $0["event_type"] == "chatSent" && $0["event_id"] == reply["parent_event_id"] } &&
              recorded.contains { $0["event_type"] == "chatFailed" },"event linkage")
    let exported = String(decoding:try companion.journal.export(csv:false),as:UTF8.self)
    try check(!exported.contains("synthetic-private-turn") && !exported.contains("synthetic-key") && !exported.contains("模拟回复"),"export privacy")
    _ = try companion.diaryAction("enable")
    companion.feed()
    companion.heartbeat()
    let behavior = try companion.journal.rows(only:[.feed,.lifeTick])
    try check(behavior.contains { $0["event_type"] == "lifeTick" },"heartbeat did not advance life")
    try await wait { (try? companion.journal.diaries().isEmpty) == false }
    let diaryPrompt = ChatFixture.turns.last ?? []
    try check(diaryPrompt.count == 2 && !(diaryPrompt.last?["content"] ?? "").contains("synthetic-private-turn"),"diary isolation")
    let diaryUI = try await browser.callAsyncJavaScript("""
        navigate("life"); const wait=ms=>new Promise(r=>setTimeout(r,ms));
        for(let i=0;i<80&&!document.querySelector("#diaryEntries details");i++)await wait(50);
        const entry=document.querySelector("#diaryEntries details");
        if(!entry||!document.querySelector("#behaviors article.moment"))return false;
        entry.open=true;return entry.textContent.includes("鱼记") && entry.textContent.includes("来源动作");
        """,arguments:[:],in:nil,contentWorld:.page) as? Bool
    try check(diaryUI == true,"diary missing from dashboard")
    try await wait { (try? companion.journal.rows(only:[.diaryOpened]).isEmpty) == false }
    let diaryLink = try await browser.callAsyncJavaScript("""
        const first=(await(await fetch('api/diaries')).json())[0].sources[0];
        const ref=await(await fetch('api/moments?ref='+encodeURIComponent(first))).json();
        const target=ref.moments.find(m=>m.id===first || m.sourceIDs.includes(first));
        if(!target)return false;
        document.querySelector('#diaryEntries details button').click();
        for(let i=0;i<50;i++){
            if(!document.getElementById('events').hidden && [...document.querySelectorAll('#rows article.moment')].some(c=>c.dataset.id===target.id))return true;
            await new Promise(r=>setTimeout(r,60));
        }
        return false;
        """,arguments:[:],in:nil,contentWorld:.page) as? Bool
    try check(diaryLink == true,"diary source did not open its readable moment")
    companion.feed()
    _ = try companion.diaryAction("write")
    chat.draft = "取消模拟"
    chat.send()
    companion.pause()
    let paused = try companion.journal.rows()
    try await Task.sleep(nanoseconds:400_000_000)
    try check(chat.lines.isEmpty && !chat.waiting && paused == (try companion.journal.rows()),"late response after pause")
    let saved = try companion.journal.diaries()
    try check(saved.count == 1 && saved.first?["revision"] as? String == "1","late diary after pause")
    print("PASS: life tick, behavior log, isolated diary request, web diary display, source links and late draft cancellation")
    companion.chatPanel?.window.close()
    let settings = try chat.config()
    var changed = settings.publicFields
    changed["key"] = ""
    changed["base"] = "https://other.invalid"
    try check((try? settings.applying(changed)) == nil,"credential reuse across base URLs")
    try await verifyLifeTransport(chat, settings:settings)
    try chat.disconnect()
    let before = ChatFixture.requests
    chat.draft = "未联网"
    chat.send()
    try check(!chat.ready && !chat.waiting && ChatFixture.requests == before,"disabled outbound")
    print("PASS: WebKit settings, write guard, model check, native conversation, two turns, persona and ALMA, failure/retry, linked display, pause cancellation, private exports, disconnect")
}

@MainActor
private func verifyLifeTransport(_ chat: FishChat, settings: ChatSettings) async throws {
    let snapshot = LifeTickContext(persona:chat.context().0.projected(), previous:nil, hour:11,
                                   interactions:["head_pat":3, "synthetic-private-turn":1])
    func call(_ config: ChatSettings, cancel: Bool = false) async throws -> LifeDecision {
        try await withCheckedThrowingContinuation { continuation in
            do {
                let task = try chat.decideLife(snapshot, using:config) { continuation.resume(with:$0) }
                if cancel { task.cancel() }
            } catch { continuation.resume(throwing:error) }
        }
    }
    let decision = try await call(settings)
    guard decision.clip == "hum", decision.strength == 0.42,
          let payload = ChatFixture.lifeTurns.last?.last?["content"],
          payload.contains("head_pat"), !payload.contains("synthetic-private-turn"), !payload.contains("synthetic-key")
    else { throw Journal.Failure() }
    for (model, expected) in [("fixture-life-malformed","life_format"), ("fixture-life-429","limited"),
                              ("fixture-life-timeout","timeout"), ("fixture-life-cancel","cancelled"),
                              ("fixture-life-disabled","disabled")] {
        var config = settings
        config.model = model
        if expected == "disabled" { config.enabled = false }
        do {
            _ = try await call(config, cancel:expected == "cancelled")
            throw Journal.Failure()
        } catch let error as ChatIssue where error.code == expected {}
    }
    print("PASS: isolated LifeTick provider response, privacy, malformed body, 429, timeout, cancellation and disabled networking")
}
