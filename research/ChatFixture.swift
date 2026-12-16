import Foundation

/// Only used in the isolated API and smoke tests. Never contacts an external service.
final class ChatFixture: URLProtocol {
    static var turns: [[[String:String]]] = []
    static var lifeTurns: [[[String:String]]] = []
    static var requests = 0
    static var simulateOffline = false
    private static let faultLock = NSLock()
    private static var interrupted = Set<String>()
    private static func firstDisconnect(_ channel: String) -> Bool {
        faultLock.lock()
        defer { faultLock.unlock() }
        return interrupted.insert(channel).inserted
    }
    private var delivery: DispatchWorkItem?
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        var code = 200
        var simulateTimeout = false
        var simulateDisconnect = Self.simulateOffline
        var result: [String:Any] = ["data":[["id":"deepseek-flash"]]]
        if !["provider.invalid","api.deepseek.com"].contains(url.host ?? "") || !["Bearer synthetic-key","Bearer sk-synthetic-test-only"].contains(request.value(forHTTPHeaderField:"Authorization") ?? "") { code = 401 }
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
            let model = json?["model"] as? String ?? ""
            if model == "fixture-reconnect" {
                simulateDisconnect = Self.firstDisconnect(life ? "life" : json?["response_format"] != nil ? "diary" : "chat")
            }
            DispatchQueue.main.async {
                if life { Self.lifeTurns.append(messages) } else { Self.turns.append(messages) }
            }
            if messages.last?["content"] == "fixture-error" { code = 429 }
            var reply = "模拟回复：蓝色贝壳。"
            if life {
                let decision = LifeDecision(state:"试着哼一支小曲", thought:"刚想起一段旋律，趁现在哼两句。",
                                            action:"轻轻晃着身子哼歌", emotion:"satisfaction", strength:0.42, clip:"hum")
                reply = String(decoding:try! JSONEncoder().encode(decision), as:UTF8.self)
                if model == "fixture-life-malformed" { reply = "{\"clip\":\"missing\"}" }
                if model == "fixture-life-empty" { reply = "    " }
                if model.hasPrefix("fixture-life-"), let failure = Int(model.dropFirst("fixture-life-".count)),
                   (400...599).contains(failure) { code = failure }
                simulateTimeout = model == "fixture-life-timeout"
                if (json?["response_format"] as? [String:String])?["type"] != "json_object"
                    || json?["stream"] as? Bool != false || request.httpMethod != "POST" { code = 400 }
                if url.host == "api.deepseek.com", (json?["thinking"] as? [String:String])?["type"] != "disabled" { code = 422 }
            } else if json?["response_format"] != nil {
                let facts = (messages.last?["content"] ?? "").components(separatedBy:"\n")
                let body = try! JSONEncoder().encode(["lines":facts.map { "鱼记：" + $0 }])
                reply = String(decoding:body,as:UTF8.self)
                if model == "fixture-diary-malformed" { reply = "{\"lines\":[]}" }
            }
            let finish = model == "fixture-life-length" ? "length" : "stop"
            let message: [String:Any] = ["role":"assistant","content":reply,"function_call":NSNull(),"tool_calls":NSNull()]
            result = ["choices":[["message":message,"finish_reason":finish]]]
            if code >= 400 { result = ["error":["message":"synthetic-private-service-error"]] }
        }
        let response = HTTPURLResponse(url:url,statusCode:code,httpVersion:"HTTP/1.1",headerFields:["Content-Type":"application/json"])!
        let bytes = try! JSONSerialization.data(withJSONObject:result)
        DispatchQueue.main.async { Self.requests += 1 }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if simulateDisconnect {
                self.client?.urlProtocol(self,didFailWithError:URLError(.networkConnectionLost))
                return
            }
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
