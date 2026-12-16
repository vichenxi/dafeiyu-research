import Foundation
import Network

/// Capability-scoped localhost console. Launch URLs expire when the pet exits.
final class ResearchWeb {
    private let chat: FishChat
    private let journal: Journal
    private let diaryAction: (String) throws -> String
    private let lifeAction: (String) throws -> String
    private let settingsChanged: () -> Void
    private let folder: URL
    private let snapshot: () -> [String:Any]
    private var token = UUID().uuidString
    private var enrolled: String?
    private var permitted: Bool {
        guard let identity = journal.pilotAccessID else { return false }
        return identity == enrolled
    }
    func invalidate() {
        enrolled = nil
        token = UUID().uuidString
        listener?.cancel()
        listener = nil
        url = nil
        finish(.failure(Journal.Failure()))
    }
    func expireIfNeeded() {
        if enrolled != nil && !permitted { invalidate() }
    }
    private let reads = DispatchQueue(label: "dafeiyu.web.reads", qos: .utility)
    private let archive = MomentArchive()
    private var listener: NWListener?
    private var pending: [(Result<URL,Error>) -> Void] = []
    private(set) var url: URL?
    init(journal: Journal, chat: FishChat, diaryAction: @escaping (String) throws -> String, lifeAction: @escaping (String) throws -> String, settingsChanged: @escaping () -> Void, snapshot: @escaping () -> [String:Any]) {
        self.journal = journal
        self.diaryAction = diaryAction
        self.lifeAction = lifeAction
        self.settingsChanged = settingsChanged
        self.chat = chat
        folder = journal.folder
        self.snapshot = snapshot
    }
    func start(_ done: @escaping (Result<URL,Error>) -> Void) {
        expireIfNeeded()
        guard let identity = journal.pilotAccessID else { done(.failure(Journal.Failure())); return }
        enrolled = identity
        if let url = url { done(.success(url)); return }
        pending.append(done)
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
            let service = try NWListener(using: parameters)
            listener = service
            service.stateUpdateHandler = { [weak self, weak service] state in
                guard let self = self, self.listener === service, service != nil else { return }
                guard self.permitted else { self.invalidate(); return }
                switch state {
                case .ready:
                    guard let port = service?.port else { return }
                    let url = URL(string:"http://127.0.0.1:\(port.rawValue)/\(self.token)/")!
                    self.url = url
                    self.finish(.success(url))
                case .failed(let error):
                    service?.cancel()
                    self.listener = nil
                    self.url = nil
                    self.finish(.failure(error))
                default: break
                }
            }
            service.newConnectionHandler = { [weak self] connection in
                connection.start(queue: .main)
                self?.receive(connection, buffer: Data())
            }
            service.start(queue: .main)
        } catch { listener = nil; finish(.failure(error)) }
    }
    private func finish(_ result: Result<URL,Error>) {
        let callbacks = pending
        pending.removeAll()
        for done in callbacks { done(result) }
    }
    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, ended, error in
            guard let self = self, error == nil, let data = data else { connection.cancel(); return }
            let bytes = buffer + data
            guard bytes.count <= 16384 else { connection.cancel(); return }
            let separator = Data("\r\n\r\n".utf8)
            guard let split = bytes.range(of:separator) else {
                if ended { connection.cancel() } else { self.receive(connection,buffer:bytes) }
                return
            }
            guard let head = String(data:bytes[..<split.lowerBound],encoding:.utf8) else { connection.cancel(); return }
            let lines = head.components(separatedBy:"\r\n")
            var headers: [String:String] = [:]
            for line in lines.dropFirst() {
                let field = line.split(separator:":",maxSplits:1,omittingEmptySubsequences:false)
                guard field.count == 2 else { connection.cancel(); return }
                let name = field[0].lowercased()
                guard headers[name] == nil else { connection.cancel(); return }
                headers[name] = field[1].trimmingCharacters(in:.whitespaces)
            }
            guard headers["transfer-encoding"] == nil, let length = Int(headers["content-length"] ?? "0"),
                  (0...8192).contains(length) else { connection.cancel(); return }
            let body = Data(bytes[split.upperBound...])
            if body.count < length && !ended { self.receive(connection,buffer:bytes); return }
            guard body.count == length else { connection.cancel(); return }
            self.route(connection,lines[0],headers,body)
        }
    }
    private func route(_ connection: NWConnection, _ request: String, _ headers: [String:String], _ body: Data) {
        let parts = request.split(separator:" ")
        guard permitted, parts.count == 3, let port = url?.port, headers["host"] == "127.0.0.1:\(port)",
              let target = URLComponents(string:String(parts[1])), target.host == nil,
              target.path.hasPrefix("/" + token + "/") else {
            send(connection,"404 Not Found","text/plain",Data()); return
        }
        let path = String(target.path.dropFirst(token.count + 2))
        if parts[0] == "POST" {
            guard headers["origin"] == "http://127.0.0.1:\(port)", headers["x-fish-console"] == "settings",
                  headers["content-type"]?.lowercased().hasPrefix("application/json") == true,
                  let input = try? JSONSerialization.jsonObject(with:body) as? [String:Any] else {
                send(connection,"403 Forbidden","text/plain",Data()); return
            }
            do {
                switch path {
                case "api/settings": try chat.save(input); settingsChanged()
                case "api/settings/remove": try chat.disconnect(); settingsChanged()
                case "api/life/enable","api/life/disable","api/life/tick","api/life/play-review",
                     "api/life/reading","api/life/gaming","api/life/journaling","api/life/knowledge",
                     "api/life/knowledge-on","api/life/knowledge-off":
                    json(connection,["message":try lifeAction(String(path.split(separator:"/").last!))]); return
                case "api/diary/enable","api/diary/disable","api/diary/write":
                    json(connection,["message":try diaryAction(String(path.split(separator:"/").last!))]); return
                case "api/moments/exclusion":
                    guard let id = input["id"] as? String, let excluded = input["excluded"] as? Bool else {
                        json(connection,["message":"请选择一个片段。"],"400 Bad Request"); return
                    }
                    do {
                        try journal.setExcluded(id:id,excluded:excluded)
                        json(connection,["excluded":excluded])
                    } catch {
                        json(connection,["message":"未能保存。请刷新页面，确认该片段仍在本机。"],"400 Bad Request")
                    }
                    return
                #if PILOT8
                case "api/pilot/open", "api/pilot/mood":
                    _ = try journal.record(path == "api/pilot/open" ? .pilotDashboardOpened : .pilotMoodViewed,"","",actor:.system)
                    json(connection,[:]); return
                #endif
                case "api/diary/open":
                    if let day = input["day"] as? String, let revision = input["revision"] as? String,
                       try journal.diaries().contains(where: { $0["day"] as? String == day && $0["revision"] as? String == revision }) {
                        #if PILOT8
                        _ = try journal.record(.pilotDiaryViewed,"","",detail:["diary_day":day,"revision":revision])
                        #else
                        _ = try journal.record(.diaryOpened,"","",detail:["diary_day":day,"revision":revision])
                        #endif
                    }
                    json(connection,[:]); return
                case "api/settings/test","api/settings/test-life","api/settings/test-chat","api/settings/test-diary":
                    let test: (@escaping (Result<String,Error>) -> Void) -> Void
                    switch path {
                    case "api/settings/test-chat": test = chat.testChat
                    case "api/settings/test-life": test = chat.testLife
                    case "api/settings/test-diary": test = chat.testDiary
                    default: test = chat.testConnection
                    }
                    test { result in
                        switch result {
                        case .success(let message): self.json(connection,["message":message])
                        case .failure(let error): self.json(connection,["message":error.localizedDescription],"400 Bad Request")
                        }
                    }
                    return
                default: send(connection,"404 Not Found","text/plain",Data()); return
                }
                json(connection,try chat.config().publicFields)
            } catch { json(connection,["message":error.localizedDescription],"400 Bad Request") }
            return
        }
        guard parts[0] == "GET" else { send(connection,"405 Method Not Allowed","text/plain",Data()); return }
        if path == "api/settings" {
            do { json(connection,try chat.config().publicFields) }
            catch { json(connection,["message":error.localizedDescription],"503 Service Unavailable") }
            return
        }
        let needle = String((target.queryItems?.first(where: { $0.name == "q" })?.value ?? "").prefix(256))
        let day = target.queryItems?.first(where:{ $0.name == "day" })?.value.flatMap { $0.isEmpty ? nil : $0 }
        let reference = target.queryItems?.first(where:{ $0.name == "ref" })?.value
        let live = path == "api/status" ? snapshot() : [:]
        let grant = token
        reads.async {
            // A slow export may have finished after deletion, enrolment or expiry.
            func deliver(_ status: String,_ type: String,_ data: Data,_ extra: String = "") {
                DispatchQueue.main.async {
                    guard grant == self.token, self.permitted else {
                        self.send(connection,"403 Forbidden","text/plain",Data()); return
                    }
                    self.send(connection,status,type,data,extra)
                }
            }
            do {
                var data: Data
                var type: String
                var attachment = ""
                switch path {
                case "reading.webp","gaming.webp","journaling.webp":
                    let activity = String(path.dropLast(5))
                    let file = Bundle.main.resourceURL!.appendingPathComponent("assets/pet/"+activity+"/068.webp")
                    data = try Data(contentsOf:file)
                    type = "image/webp"
                case "", "style.css","app.js","fish.webp":
                    let base = Bundle.main.resourceURL!
                    let file = path == "fish.webp" ? base.appendingPathComponent("assets/pet/idle/idle_001.webp") :
                        base.appendingPathComponent("web").appendingPathComponent(path.isEmpty ? "index.html" : path)
                    data = try Data(contentsOf: file)
                    type = ["":"text/html; charset=utf-8","style.css":"text/css","app.js":"application/javascript","fish.webp":"image/webp"][path]!
                case "api/status","api/moments","api/moments/exclusion","api/events","api/behavior","api/diaries","events.csv","events.json":
                    if path == "api/status" {
                        var status = live
                        do { status["counts"] = try Journal(reading:self.folder).totals() }
                        catch { status["counts"] = [String:Int](); status["readFailed"] = true }
                        status["labels"] = Journal.labels
                        deliver("200 OK","application/json",try JSONSerialization.data(withJSONObject:status))
                        return
                    }
                    let journal = try Journal(reading:self.folder)
                    type = "application/json"
                    switch path {
                    case "api/moments":
                        data = try self.archive.page(journal,day:day,search:needle,reference:reference)
                    case "api/moments/exclusion": data = try JSONSerialization.data(withJSONObject:journal.excludedMoments())
                    case "api/diaries": data = try JSONSerialization.data(withJSONObject:journal.diaries())
                    case "api/behavior":
                        data = try JSONSerialization.data(withJSONObject:journal.rows(recentOnly:true,only:[
                            .playStarted,.riceMoved,.chaseStarted,.riceReached,.playEnded,
                            .touch,.drag,.dragRelease,.feed,.sleep,.mealFinished,.sleepBubblePopped,.dreamTalkDisplayed,.lifeTick,.expression,.behaviorTriggered,.walkStarted,.walkEnded,.walkSkipped,
                            .walkInterrupted,.animationDrawn,.animationInterrupted,.bubbleDrawn,.hidden,.shown,.chatDisplayed]))
                    case "api/events":
                        let types = Journal.labels.filter { !needle.isEmpty && $0.value.localizedCaseInsensitiveContains(needle) }.map(\.key)
                        data = try JSONSerialization.data(withJSONObject:journal.rows(recentOnly:true,matching:needle,types:types))
                    default:
                        let csv = path.hasSuffix(".csv")
                        data = try journal.export(csv:csv,on:day)
                        if csv { type = "text/csv; charset=utf-8" }
                        let filename = day.map { "events-" + $0 + (csv ? ".csv" : ".json") } ?? path
                        attachment = "Content-Disposition: attachment; filename=\"\(filename)\"\r\n"
                    }
                default: self.send(connection,"404 Not Found","text/plain",Data()); return
                }
                deliver("200 OK",type,data,attachment)
            } catch is Journal.InvalidCalendarDate {
                self.send(connection,"400 Bad Request","text/plain; charset=utf-8",Data("日期格式无效".utf8))
            } catch { self.send(connection,"500 Internal Server Error","text/plain",Data("Read failed".utf8)) }
        }
    }
    private func json(_ connection: NWConnection, _ object: [String:Any], _ status: String = "200 OK") {
        send(connection,status,"application/json",(try? JSONSerialization.data(withJSONObject:object)) ?? Data())
    }
    private func send(_ connection: NWConnection,_ status: String,_ type: String,_ data: Data,_ extra: String = "") {
        let headers = ["HTTP/1.1 " + status,"Content-Type: " + type,"Content-Length: \(data.count)",
                       "Cache-Control: no-store","Connection: close","X-Content-Type-Options: nosniff",
                       "Referrer-Policy: same-origin","Content-Security-Policy: default-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'"]
        let packet = Data((headers.joined(separator:"\r\n") + "\r\n" + extra + "\r\n").utf8) + data
        connection.send(content:packet,completion:.contentProcessed { _ in connection.cancel() })
    }
}
