import AppKit
import WebKit

/// Only installed by the isolated smoke-test entry point. Never contacts an external service.
final class ChatFixture: URLProtocol {
    static var turns: [[[String:String]]] = []
    static var requests = 0
    private var delivery: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var code = 200
        var result: [String:Any] = ["data":[["id":"deepseek-flash"]]]
        if url.host != "provider.invalid" || request.value(forHTTPHeaderField:"Authorization") != "Bearer synthetic-key" { code = 401 }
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
            DispatchQueue.main.async { Self.turns.append(messages) }
            if messages.last?["content"] == "fixture-error" { code = 429 }
            result = ["choices":[["message":["role":"assistant","content":"模拟回复：蓝色贝壳。"]]]]
        }
        let response = HTTPURLResponse(url:url,statusCode:code,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        let bytes = try! JSONSerialization.data(withJSONObject:result)
        DispatchQueue.main.async { Self.requests += 1 }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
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
    chat.draft = "取消模拟"
    chat.send()
    companion.pause()
    let paused = try companion.journal.rows()
    try await Task.sleep(nanoseconds:400_000_000)
    try check(chat.lines.isEmpty && !chat.waiting && paused == (try companion.journal.rows()),"late response after pause")
    companion.chatPanel?.window.close()
    let settings = try chat.config()
    var changed = settings.publicFields
    changed["key"] = ""
    changed["base"] = "https://other.invalid"
    try check((try? settings.applying(changed)) == nil,"credential reuse across base URLs")
    try chat.disconnect()
    let before = ChatFixture.requests
    chat.draft = "未联网"
    chat.send()
    try check(!chat.ready && !chat.waiting && ChatFixture.requests == before,"disabled outbound")
    print("PASS: WebKit settings, write guard, model check, native conversation, two turns, persona and ALMA, failure/retry, linked display, pause cancellation, private exports, disconnect")
}
