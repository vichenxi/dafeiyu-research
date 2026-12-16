import Foundation
import Network

// The provider is a fixture. Only the loopback server receives actual requests.
struct CheckFailure: Error { let reason: String }
func check(_ valid: Bool, _ reason: String) throws {
    if !valid { throw CheckFailure(reason:reason) }
}
final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor
func exercise() async throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("pilotweb-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at:folder) }
    let zone = TimeZone(identifier:"Asia/Shanghai")!
    let first = ISO8601DateFormatter().date(from:"2026-03-01T21:15:00+08:00")!
    var now = first
    let journal = try Journal(folder:folder,clock:{now})
    let fake = URLSessionConfiguration.ephemeral
    fake.protocolClasses = [ChatFixture.self]
    let chat = FishChat(store:ChatSettingsStore(temporary:true,allowInteraction:false), character:"fixture", configuration:fake) {
        fatalError("The participant dashboard must never request model context")
    }
    var actions = 0
    let web = ResearchWeb(journal:journal,chat:chat,
                          diaryAction:{ _ in actions += 1; return "" },
                          lifeAction:{ _ in actions += 1; return "" },
                          settingsChanged:{ actions += 1 }) {
        ["mode":journal.mode.rawValue,
         "study":["day":journal.studyDay,"days":journal.studyDays,"cutoff":journal.cutoff?.timeIntervalSince1970 ?? 0]]
    }
    defer { web.invalidate() }
    let options = URLSessionConfiguration.ephemeral
    options.urlCache = nil
    options.urlCredentialStorage = nil
    options.httpCookieStorage = nil
    options.connectionProxyDictionary = [:]
    options.timeoutIntervalForRequest = 5
    let session = URLSession(configuration:options,delegate:NoRedirects(),delegateQueue:nil)
    defer { session.invalidateAndCancel() }
    func start() async -> Result<URL,Error> {
        await withCheckedContinuation { continuation in
            web.start { result in continuation.resume(returning:result) }
        }
    }
    func blocked() async throws {
        let result = await start()
        guard case .failure(let reason) = result, reason is Journal.Failure, web.url == nil else {
            throw CheckFailure(reason:"console launched while access closed")
        }
    }
    func allowed() async throws -> URL {
        let url = try await start().get()
        guard url.host == "127.0.0.1", url.scheme == "http", url.port != nil else {
            throw CheckFailure(reason:"could not launch loopback listener")
        }
        return url
    }
    var requestNumber = 0
    @discardableResult
    func request(_ base: URL, _ resource: String, post: [String:Any]? = nil, expect: Int = 200,
                 origin: String? = nil, marker: Bool = true) async throws -> String {
        requestNumber += 1
        guard let target = URL(string:resource.isEmpty ? "./" : resource,relativeTo:base)?.absoluteURL,
              target.scheme == "http", target.host == "127.0.0.1", target.port == base.port else {
            throw CheckFailure(reason:"non-local test request")
        }
        var req = URLRequest(url:target)
        if let post {
            req.httpMethod = "POST"
            req.httpBody = try JSONSerialization.data(withJSONObject:post)
            req.setValue(origin ?? "http://127.0.0.1:\(base.port!)",forHTTPHeaderField:"Origin")
            if marker { req.setValue("settings",forHTTPHeaderField:"X-Fish-Console") }
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        }
        let (body, response) = try await session.data(for:req)
        guard let http = response as? HTTPURLResponse else { throw CheckFailure(reason:"not an HTTP response") }
        try check(http.statusCode == expect,"request \(requestNumber) returned HTTP \(http.statusCode), expected \(expect)")
        try check(http.value(forHTTPHeaderField:"Cache-Control") == "no-store","response can be cached")
        if expect == 403 || expect == 404 { try check(body.isEmpty,"refused request disclosed content") }
        return String(decoding:body,as:UTF8.self)
    }
    try await blocked()
    try journal.enroll(state:"idle",timeZone:zone)
    try await blocked()
    let destination = "https://provider.invalid"
    try check(try journal.nextDiaryDraft(destination:destination,manual:true) == nil,"unapproved diary")
    try journal.allowDiary(destination:destination)
    let event = try journal.record(.touch,"idle","idle")!
    let draft = try journal.nextDiaryDraft(destination:destination,manual:true)!
    try check(try journal.saveDiary(draft,lines:["fixture-entry"],destination:destination,model:"fixture"),"fixture diary")
    let unlock = journal.pilotUnlockDate!, end = journal.cutoff!
    now = unlock.addingTimeInterval(-1)
    try check(journal.studyDay == 4,"expected D4")
    try await blocked()
    now = unlock
    let firstURL = try await allowed()
    try check(journal.studyDay == 5 && !firstURL.path.contains(journal.enrollmentIdentity),"D5 or token binding")
    func checkConsole(_ base: URL) async throws {
        let html = try await request(base,"")
        for panel in ["home","life","events","affect","settings"] {
            try check(html.contains("id=\"\(panel)\""),"missing console panel")
        }
        for path in ["style.css","app.js","fish.webp","reading.webp","gaming.webp","journaling.webp",
                     "api/status","api/moments?day=2026-03-01","api/moments/exclusion","api/events","api/behavior",
                     "events.csv","events.json"] {
            try await request(base,path)
        }
        let settings = try await request(base,"api/settings")
        let fields = try JSONSerialization.jsonObject(with:Data(settings.utf8)) as? [String:Any]
        try check(fields?["hasKey"] is Bool && fields?["pilotChat"] is Bool && fields?["key"] == nil,
                  "missing or unsafe public settings")
    }
    try await checkConsole(firstURL)
    func checkEntry() async throws {
        let response = try await request(firstURL,"api/diaries")
        let rows = try JSONSerialization.jsonObject(with:Data(response.utf8)) as? [[String:Any]]
        try check(rows?.count == 1 && rows?.first?["day"] as? String == "1" &&
                  rows?.first?["lines"] as? [String] == ["fixture-entry"],"earlier diary not available")
    }
    try await checkEntry()
    try await request(firstURL,"/wrong/api/diaries",expect:404)
    for path in ["api/life/enable","api/pilot/open"] {
        try await request(firstURL,path,expect:404)
    }
    let paths = ["api/life/enable","api/life/tick","api/life/disable","api/life/play-review",
                 "api/life/reading","api/life/gaming","api/life/journaling","api/life/knowledge",
                 "api/life/knowledge-on","api/life/knowledge-off","api/diary/write","api/diary/enable","api/diary/disable"]
    for path in paths {
        try await request(firstURL,path,post:[:])
    }
    var fields = ChatSettings().publicFields
    fields["key"] = "fixture-test-only"
    fields["enabled"] = true
    fields["pilotChat"] = false
    let saved = try await request(firstURL,"api/settings",post:fields)
    try check(!saved.contains("fixture-test-only") && !chat.ready,"key leaked or chat enabled without consent")
    fields["pilotChat"] = true
    fields["key"] = ""
    try await request(firstURL,"api/settings",post:fields)
    try check(chat.ready,"explicit chat consent lost")
    try await request(firstURL,"api/settings/remove",post:[:])
    try await request(firstURL,"events.csv",post:[:],expect:404)
    try check(!chat.ready && actions == paths.count + 3 && ChatFixture.requests == 0,"missing control, consent, or unexpected request")
    try await request(firstURL,"api/settings",post:fields,expect:403,origin:"null")
    try await request(firstURL,"api/pilot/open",post:[:],expect:403,origin:"null")
    try await request(firstURL,"api/pilot/mood",post:[:],expect:403,marker:false)
    try await request(firstURL,"api/diary/open",post:["day":"1","revision":"99"])
    let views: [Journal.Kind] = [.pilotDashboardOpened,.pilotMoodViewed,.pilotDiaryViewed]
    try check(try journal.rows(only:views).isEmpty,"invalid access or polling created an exposure")
    let opened = ["day":"1","revision":"1"]
    func report(_ base: URL) async throws {
        try await request(base,"api/pilot/open",post:[:])
        try await request(base,"api/pilot/mood",post:[:])
        try await request(base,"api/diary/open",post:opened)
    }
    try await report(firstURL)
    let visits = try journal.rows(only:views)
    try check(visits.compactMap { $0["event_type"] } == views.map(\.rawValue) &&
              visits.allSatisfy { $0["study_day"] == "5" },"wrong visit events or day")
    for path in ["events.csv","events.json"] {
        let export = try await request(firstURL,path)
        try check(export.contains("pilotDiaryViewed") && !export.contains("fixture-entry"),"export privacy or visit missing")
    }
    try await request(firstURL,"api/moments/exclusion",post:["id":event,"excluded":true])
    try check(try await request(firstURL,"api/diaries") == "[]","excluded diary leaked")
    try check(try journal.rows(only:[.pilotDiaryViewed]).isEmpty,"excluded exposure leaked")
    try await request(firstURL,"api/moments/exclusion",post:["id":event,"excluded":false])
    try journal.togglePause(state:"idle")
    let paused = try journal.export(csv:false)
    try await checkEntry()
    try await report(firstURL)
    try check(try journal.export(csv:false) == paused,"recorded while paused")
    try journal.togglePause(state:"idle")
    print("PASS: loopback D1–4 blocked, D5 full console, settings and controls, identity, history, viewing, exclusion and pause")
    now = end.addingTimeInterval(-1)
    let lastURL = try await allowed()
    try check(journal.studyDay == 8 && lastURL == firstURL,"D8 did not keep URL")
    try await checkEntry()
    let beforeEnd = try journal.export(csv:false)
    now = end
    web.expireIfNeeded()
    try await checkConsole(firstURL)
    try await checkEntry()
    try await report(firstURL)
    try check(journal.mode == .ended && journal.studyDay == 9,"D9 recording did not stop")
    now = end.addingTimeInterval(100 * 86400)
    try await checkConsole(firstURL)
    try await report(firstURL)
    try check(try journal.export(csv:false) == beforeEnd,"post-study visit or polling changed data")
    // The clock must not grant access in the hidden phase, even using a known URL.
    now = unlock.addingTimeInterval(-1)
    try await request(firstURL,"api/status",expect:404)
    try await request(firstURL,"api/settings",post:fields,expect:404)
    try await blocked()
    now = end
    let postStudyURL = try await allowed()
    try await checkConsole(postStudyURL)
    try journal.erase()
    try await request(postStudyURL,"api/diaries",expect:404)
    try journal.enroll(state:"idle",timeZone:zone)
    try await blocked()
    now = journal.pilotUnlockDate!
    let secondURL = try await allowed()
    try check(postStudyURL.path != secondURL.path,"deletion retained previous token")
    try await request(secondURL,postStudyURL.appendingPathComponent("api/diaries").path,expect:404)
    try journal.erase()
    try await request(secondURL,"api/status",expect:404)
    try journal.enroll(state:"idle",timeZone:zone)
    try await request(secondURL,"api/diaries",expect:404)
    now = journal.pilotUnlockDate!
    try await request(secondURL,"api/diaries",expect:404)
    let thirdURL = try await allowed()
    try check(thirdURL.path != secondURL.path,"deletion retained token")
    try await request(thirdURL,secondURL.appendingPathComponent("api/diaries").path,expect:404)
    try check(try await request(thirdURL,"api/diaries") == "[]","new enrollment inherited data")
    print("PASS: D8 full access, D9 and D109 no new recordings with full access, rollback, erase/re-enrollment isolation")
}

do { try await exercise() }
catch let failure as CheckFailure { print("FAIL: " + failure.reason); exit(1) }
catch NWError.posix(let status) { print("FAIL: loopback listener POSIX error \(status.rawValue)"); exit(1) }
catch let failure as Journal.Failure { print("FAIL: journal status \(failure.code)"); exit(1) }
catch let error as URLError { print("FAIL: loopback transport code \(error.code.rawValue)"); exit(1) }
catch { print("FAIL: isolated web fixture failed"); exit(1) }
