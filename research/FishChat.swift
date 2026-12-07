import Foundation
import Combine

private final class FixedDestination: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

final class FishChat: ObservableObject {
    struct Line: Identifiable {
        let id = UUID()
        let role: String
        let text: String
        var event: String?
    }
    static let promptVersion = "fish-reply-3"
    let store: ChatSettingsStore
    private let session: URLSession
    private var settings: ChatSettings?
    let character: String
    var context: () -> (Persona,String,String?)
    var invitationReply: (String) -> String? = { _ in nil }
    var record: (Journal.Kind, String?, [String:String]) -> String? = { _,_,_ in nil }
    @Published private(set) var lines: [Line] = []
    @Published private(set) var waiting = false
    @Published private(set) var notice = ""
    @Published private(set) var ready = false
    @Published private(set) var destination = ""
    @Published var draft = ""
    private var task: URLSessionDataTask?
    private var testTask: URLSessionDataTask?
    private var generation = UUID()
    private var pendingEvent: String?
    private var shown = Set<UUID>()
    // Completed pairs only; an abandoned or failed turn cannot enter the next prompt.
    private var recent: [[String:String]] = []

    init(store: ChatSettingsStore, character: String, configuration: URLSessionConfiguration = .ephemeral,
         context: @escaping () -> (Persona,String,String?)) {
        self.store = store
        self.character = character
        self.context = context
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 35
        configuration.timeoutIntervalForResource = 55
        session = URLSession(configuration:configuration, delegate:FixedDestination(), delegateQueue:nil)
    }
    private func apply(_ value: ChatSettings) {
        settings = value
        ready = value.ready
        destination = URL(string:value.base)?.host ?? ""
    }
    func config() throws -> ChatSettings {
        if let settings { return settings }
        let value = try store.read()
        apply(value)
        return value
    }
    func open() {
        do {
            let value = try config()
            if value.metadata { _ = record(.chatOpened,nil,[:]) }
        } catch { notice = error.localizedDescription }
    }
    func save(_ input: [String:Any]) throws {
        let next = try config().applying(input)
        try store.save(next)
        reset()
        apply(next)
    }
    func disconnect() throws {
        try store.remove()
        reset()
        apply(ChatSettings())
    }
    func reset() {
        if let pendingEvent { _ = record(.chatCancelled,pendingEvent,[:]) }
        pendingEvent = nil
        generation = UUID()
        task?.cancel()
        testTask?.cancel()
        task = nil
        testTask = nil
        waiting = false
        recent.removeAll()
        lines.removeAll()
        shown.removeAll()
        draft = ""
        notice = ""
    }
    private func request(_ config: ChatSettings, path: String) throws -> URLRequest {
        guard config.ready, let root = URL(string:config.base) else {
            throw ChatIssue("disabled","请先在后台保存密钥并允许联网。")
        }
        var request = URLRequest(url:root.appendingPathComponent(path))
        request.setValue("Bearer " + config.key, forHTTPHeaderField:"Authorization")
        return request
    }
    private static func checked(_ data: Data?, _ response: URLResponse?, _ error: Error?) throws -> [String:Any] {
        if let e = error as? URLError, e.code == .timedOut { throw ChatIssue("timeout","服务响应超时。可以重新发送。") }
        guard error == nil, let http = response as? HTTPURLResponse else { throw ChatIssue("network","未能连接模型服务，请检查网络和服务地址。") }
        switch http.statusCode {
        case 200..<300: break
        case 401,403: throw ChatIssue("unauthorized","密钥无效或没有访问权限。")
        case 402: throw ChatIssue("balance","服务账户余额不足。")
        case 404: throw ChatIssue("not_found","找不到接口或模型，请检查后台设置。")
        case 429: throw ChatIssue("limited","请求过于频繁，请稍后重试。")
        default: throw ChatIssue("provider","模型服务暂时无法完成请求，请检查模型名称或稍后重试。")
        }
        guard let data, data.count <= 2_000_000,
              let json = try? JSONSerialization.jsonObject(with:data) as? [String:Any] else {
            throw ChatIssue("format","服务返回了无法读取的内容。")
        }
        return json
    }
    func testConnection(_ done: @escaping (Result<String,Error>) -> Void) {
        do {
            let c = try config()
            let req = try request(c,path:"models")
            let epoch = generation
            testTask?.cancel()
            testTask = session.dataTask(with:req) { data, response, error in
                DispatchQueue.main.async {
                    guard self.generation == epoch else { done(.failure(ChatIssue("changed","设置已变更，请重新测试。"))); return }
                    do {
                        let json = try Self.checked(data,response,error)
                        guard let models = json["data"] as? [[String:Any]], models.contains(where:{ $0["id"] as? String == c.model }) else {
                            throw ChatIssue("model_missing","连接成功，但模型列表中没有所填的名称。")
                        }
                        done(.success("连接成功，服务已列出所选模型。"))
                    } catch { done(.failure(error)) }
                }
            }
            testTask?.resume()
        } catch { done(.failure(error)) }
    }
    func send() {
        let text = draft.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !waiting, !text.isEmpty else { return }
        guard text.count <= 2000 else { notice = "每条消息最多 2000 个字符。"; return }
        if let reply = invitationReply(text) {
            lines.append(Line(role:"user",text:text,event:nil))
            lines.append(Line(role:"assistant",text:reply,event:nil))
            draft = ""
            notice = ""
            return
        }
        do {
            let c = try config()
            var req = try request(c,path:"chat/completions")
            req.httpMethod = "POST"
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            let (fish,clip,activity) = context()
            let moodScore = String(format:"%+.2f",locale:Locale(identifier:"en_US_POSIX"),fish.valence)
            let feeling = fish.expression.key
            let system = [character, fish.card.description,
                          "这只鱼当前的模拟心境是 " + fish.mood + "，桌宠动作是 " + clip + "。",
                          fish.tracksValence ? "大肥鱼此刻的整体心情是 " + moodScore + "（-1 到 +1，负值不愉快，0 中性，正值愉快）。结合这个心情自然回应。" : "",
                          fish.emotions[feeling] != nil ? "此刻最明显的短期感受是 " + feeling + "。" : "",
                          activity.map { "我这一段时间的模拟生活状态是「" + $0 + "」。" } ?? "",
                          c.instruction.isEmpty ? "" : "补充说话偏好：" + c.instruction].filter { !$0.isEmpty }.joined(separator:"\n")
            let user = ["role":"user","content":text]
            var body: [String:Any] = ["model":c.model,"messages":[["role":"system","content":system]] + recent + [user],"stream":false,"max_tokens":800]
            if req.url?.host == "api.deepseek.com" { body["thinking"] = ["type":"disabled"] }
            req.httpBody = try JSONSerialization.data(withJSONObject:body)
            var meta = ["model":c.model,"prompt_version":Self.promptVersion,"persona_version":fish.card.version,
                        "persona_sha256":fish.revision,"mood":fish.mood,"clip":clip]
            meta["emotion"] = fish.appraisal["emotion"]
            meta["valence_before"] = fish.appraisal["valence_before"]
            meta["valence_after"] = fish.appraisal["valence_after"]
            meta["appraisal_rule"] = fish.appraisal["rule"]
            meta["context_turns"] = String(recent.count / 2)
            let parent = c.metadata ? record(.chatSent,nil,meta) : nil
            pendingEvent = parent
            let epoch = generation
            lines.append(Line(role:"user",text:text,event:parent))
            waiting = true
            notice = ""
            draft = ""
            task = session.dataTask(with:req) { data,response,error in
                DispatchQueue.main.async {
                    guard self.generation == epoch else { return }
                    self.waiting = false
                    self.pendingEvent = nil
                    self.task = nil
                    do {
                        let json = try Self.checked(data,response,error)
                        let first = (json["choices"] as? [[String:Any]])?.first
                        let message = first?["message"] as? [String:Any]
                        guard let answer = (message?["content"] as? String)?.trimmingCharacters(in:.whitespacesAndNewlines),
                              !answer.isEmpty, answer.count <= 12000 else { throw ChatIssue("empty","回复内容为空或过长，请重新发送。") }
                        self.recent.append(contentsOf:[user,["role":"assistant","content":answer]])
                        self.recent = Array(self.recent.suffix(12))
                        let id = parent.flatMap { self.record(.chatReceived,$0,[:]) }
                        self.lines.append(Line(role:"assistant",text:answer,event:id))
                    } catch {
                        let issue = error as? ChatIssue ?? ChatIssue("response","无法读取回复。")
                        if let parent { _ = self.record(.chatFailed,parent,["reason":issue.code]) }
                        self.notice = issue.message
                        self.draft = text
                        if self.lines.last?.role == "user" { self.lines.removeLast() }
                    }
                }
            }
            task?.resume()
        } catch { notice = error.localizedDescription }
    }
    func didDisplay(_ line: Line) {
        guard line.role == "assistant", let event = line.event, !shown.contains(line.id),
              lines.contains(where:{ $0.id == line.id }) else { return }
        shown.insert(line.id)
        _ = record(.chatDisplayed,event,[:])
    }
}

extension FishChat {
    func decideLife(_ context: LifeTickContext, using config: ChatSettings,
                    done: @escaping (Result<LifeDecision,Error>) -> Void) throws -> URLSessionDataTask {
        var req = try request(config, path: "chat/completions")
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body: [String:Any] = ["model":config.model, "messages":try context.messages(),
                                  "response_format":["type":"json_object"], "max_tokens":600, "stream":false]
        if req.url?.host == "api.deepseek.com" { body["thinking"] = ["type":"disabled"] }
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        let task = session.dataTask(with:req) { data, response, error in
            let result = Result { () throws -> LifeDecision in
                if (error as? URLError)?.code == .cancelled {
                    throw ChatIssue("cancelled", "生活心跳请求已取消。")
                }
                return try LifeDecision.parse(Self.checked(data, response, error))
            }
            DispatchQueue.main.async { done(result) }
        }
        task.resume()
        return task
    }

    func writeDiary(_ draft: Journal.DiaryDraft, using c: ChatSettings, done: @escaping (Result<[String],Error>) -> Void) throws -> URLSessionDataTask {
        var req = try request(c,path:"chat/completions")
        req.httpMethod = "POST"
        req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let instruction = character + "\n你在写自己的日记。每条事实依次写一句第一人称中文手记，保留原意，可以写自己的感受。不要编造新的事件、细节、次数或对方的心理。只返回 JSON 对象，lines 是与事实按顺序逐条对应的字符串数组。"
        let messages = [["role":"system","content":instruction],["role":"user","content":draft.facts.map(\.text).joined(separator:"\n")]]
        var body: [String:Any] = ["model":c.model,"messages":messages,"response_format":["type":"json_object"],"max_tokens":1000,"stream":false]
        if req.url?.host == "api.deepseek.com" { body["thinking"] = ["type":"disabled"] }
        req.httpBody = try JSONSerialization.data(withJSONObject:body)
        let job = session.dataTask(with:req) { data,response,error in
            let result = Result { () throws -> [String] in
                let json = try Self.checked(data,response,error)
                guard let first = (json["choices"] as? [[String:Any]])?.first,
                      let content = (first["message"] as? [String:Any])?["content"] as? String,
                      let decoded = try? JSONDecoder().decode([String:[String]].self,from:Data(content.utf8)),
                      let lines = decoded["lines"], lines.count == draft.facts.count,
                      lines.allSatisfy({ !$0.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.count <= 300 })
                else { throw ChatIssue("diary_format","日记格式不完整，稍后可以重试。") }
                return lines
            }
            DispatchQueue.main.async { done(result) }
        }
        job.resume()
        return job
    }
}
