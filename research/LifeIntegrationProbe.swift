import Foundation

private struct ProbeLifeStatus: Decodable {
    struct Health: Decodable { let code, recoveredFrom: String; let ms, http: Int }
    let health: [String:Health]
    let lifeRemoteEnabled: Bool
    let lifeBusy: Bool
    let lifeDecision: [String:String]
}

/// Runs after verifyChat, against its temporary journal, in-memory credentials and URLProtocol fixture.
@MainActor
func verifyLifeIntegration(_ companion: Companion) async throws {
    typealias Row = [String:String]
    func check(_ value: Bool, _ reason: String) throws {
        if !value { throw ChatIssue("life_probe",reason) }
    }
    let journal = companion.journal
    try check(CommandLine.arguments.contains("--chat-smoke-test") && journal.folder.lastPathComponent.hasPrefix("fish-smoke-"),
              "Life integration must run in the isolated chat fixture")
    try check(journal.mode == .paused && !(try companion.chat.config()).ready, "Unexpected initial fixture state")
    let url: URL = try await withCheckedThrowingContinuation { continuation in
        companion.web.start { continuation.resume(with:$0) }
    }
    guard url.host == "127.0.0.1", let port = url.port else { throw Journal.Failure() }
    let session = URLSession(configuration:.ephemeral)
    defer {
        session.invalidateAndCancel()
        _ = try? companion.lifeAction("disable")
        try? companion.chat.disconnect()
        if journal.mode == .active { companion.pause() }
    }
    @discardableResult
    func request(_ route: String, post: [String:Any]? = nil) async throws -> Data {
        var request = URLRequest(url:url.appendingPathComponent(route))
        if let post {
            request.httpMethod = "POST"
            request.setValue("http://127.0.0.1:\(port)", forHTTPHeaderField:"Origin")
            request.setValue("settings", forHTTPHeaderField:"X-Fish-Console")
            request.setValue("application/json", forHTTPHeaderField:"Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject:post)
        }
        let (data,response) = try await session.data(for:request)
        try check((response as? HTTPURLResponse)?.statusCode == 200,
                  route + " failed: " + String(decoding:data,as:UTF8.self))
        return data
    }
    func status() async throws -> ProbeLifeStatus {
        try JSONDecoder().decode(ProbeLifeStatus.self,from:await request("api/status"))
    }
    func configure(_ model: String) async throws {
        try await request("api/settings",post:["base":"https://provider.invalid/v1","model":model,
                                              "key":"synthetic-key","metadata":false,"enabled":true,"instruction":""])
    }
    func records() throws -> [Row] { try journal.rows(only:[.lifeTick]) }
    func fields(_ row: Row) throws -> Row {
        try JSONDecoder().decode(Row.self,from:Data((row["event_payload"] ?? "").utf8))
    }
    func wait(_ reason: String, until condition: () throws -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if try condition() { return }
            try await Task.sleep(nanoseconds:10_000_000)
        } while Date() < deadline
        throw ChatIssue("life_probe_timeout",reason)
    }
    func nextRow(after count: Int, source: String) async throws -> Row {
        try await wait("No new \(source) lifeTick") { try records().count > count }
        let added = try records().dropFirst(count)
        guard added.count == 1, let row = added.first, try fields(row)["source"] == source else {
            throw ChatIssue("life_probe","Expected exactly one new \(source) decision")
        }
        return row
    }
    func prompt() throws -> [String:Any] {
        guard let input = ChatFixture.lifeTurns.last?.last?["content"],
              let parsed = try JSONSerialization.jsonObject(with:Data(input.utf8)) as? [String:Any] else {
            throw ChatIssue("life_probe","Missing structured model context")
        }
        return parsed
    }
    companion.pause() // Resume the synthetic study after verifyChat.
    try await configure("deepseek-flash")
    try check(try await !status().lifeRemoteEnabled,"Configuring chat unexpectedly enabled model ticks")
    let preflight = try records().count
    for kind in ["chat","life","diary"] {
        try await request("api/settings/test-" + kind,post:[:])
    }
    let checked = try await status()
    try check(["probe","probeChat","probeDiary"].allSatisfy { checked.health[$0]?.code == "ok" && checked.health[$0]?.http == 200 }
              && ["chat","life","diary"].allSatisfy { checked.health[$0] == nil } && !checked.lifeRemoteEnabled,
              "Synthetic diagnostic leaked into the live decision source")
    try check(try records().count == preflight, "Diagnostic wrote a research event")
    let requestsBeforeLocal = ChatFixture.lifeTurns.count
    let beforeLocal = try records().count
    companion.heartbeat(forceLife:true)
    _ = try await nextRow(after:beforeLocal,source:"local")
    try check(ChatFixture.lifeTurns.count == requestsBeforeLocal, "Local tick contacted the fixture")

    try await request("api/life/enable",post:[:])
    let beforeModel = try records().count
    companion.feed()
    try await request("api/life/tick",post:[:])
    let row = try await nextRow(after:beforeModel,source:"model")
    let decision = try fields(row)
    let required = ["activity","thought","action","emotion","strength","clip","source","influences","presentation","prior_strength","active_strength"]
    try check(required.allSatisfy { !(decision[$0] ?? "").isEmpty } && decision["clip"] == "hum"
              && decision["emotion"] == "satisfaction" && Double(decision["strength"] ?? "") == 0.42,
              "Missing or incorrect fields in persisted model lifeTick")
    guard let prior = Double(decision["prior_strength"] ?? ""), let active = Double(decision["active_strength"] ?? ""),
          (0...1).contains(prior), (prior...1).contains(active),
          decision["influences"]?.contains("喂点心") == true else {
        throw ChatIssue("life_probe","Missing feed influence or ALMA intensity change in the decision")
    }
    let live = try await status()
    try check(!live.lifeBusy && live.lifeRemoteEnabled && live.lifeDecision["thought"] == decision["thought"],
              "Latest model result missing from status")
    try check(live.health["life"]?.code == "ok" && decision["http_status"] == "200" &&
              decision["request_result"] == "ok", "Missing provider response diagnostics")
    let firstPrompt = try prompt()
    try check((firstPrompt["interactions"] as? [String:Int])?["feed"] == 1
              && ((firstPrompt["emotions"] as? [String:Double])?["satisfaction"] ?? 0) > 0,
              "Feed appraisal missing from interaction counts or emotional context")
    for endpoint in ["api/events","api/behavior"] {
        let rows = try JSONDecoder().decode([Row].self,from:await request(endpoint))
        guard let match = rows.first(where:{ $0["event_id"] == row["event_id"] }) else {
            throw ChatIssue("life_probe","Missing model lifeTick in " + endpoint)
        }
        let details = try fields(match)
        try check(required.allSatisfy { !(details[$0] ?? "").isEmpty }
                  && details["thought"] == decision["thought"] && details["source"] == "model",
                  "Missing lifeTick detail in " + endpoint)
    }
    let beforeSecond = try records().count
    companion.heartbeat(forceLife:true)
    _ = try await nextRow(after:beforeSecond,source:"model")
    let previous = try prompt()["previous"] as? [String:Any]
    try check(previous?["state"] as? String == decision["activity"]
              && previous?["thought"] as? String == decision["thought"], "Prior decision missing from subsequent tick")

    // Run the game while a real asynchronous provider decision is delivered.
    companion.toggleRiceGame()
    guard let bowl = companion.pet.riceBowl else { throw ChatIssue("game_probe","饭碗未出现") }
    bowl.onMove?(true)
    try check(companion.pet.model.activeClipName == "stroll_run","饭碗没有触发追逐")
    let beforeChase = try records().count
    companion.heartbeat(forceLife:true)
    let duringChase = try fields(await nextRow(after:beforeChase,source:"model"))
    let playingPrompt = try prompt()
    try check(playingPrompt["playing"] as? Bool == true && playingPrompt["currentClip"] as? String == "stroll_run"
              && duringChase["presentation"]?.contains("陪玩") == true && companion.pet.model.activeClipName == "stroll_run",
              "模型生活节拍打断了饭碗追逐")
    companion.toggleRiceGame()

    // Wait for the provider to receive the request before exercising each cancellation boundary.
    for action in ["disable","pause"] {
        let before = try records().count
        let turns = ChatFixture.lifeTurns.count
        companion.heartbeat(forceLife:true)
        try await wait("Pending request never reached fixture") { ChatFixture.lifeTurns.count > turns }
        if action == "disable" { try await request("api/life/disable",post:[:]) }
        else { companion.pause() }
        try await Task.sleep(nanoseconds:350_000_000)
        let after = try await status()
        try check(try records().count == before && !after.lifeBusy, "Late life decision after " + action)
        if action == "disable" {
            try check(!after.lifeRemoteEnabled,"Revocation missing from status")
            try await request("api/life/enable",post:[:])
        } else { companion.pause() }
    }
    try await configure("fixture-life-malformed")
    try await request("api/life/enable",post:[:])
    let beforeFallback = try records().count
    companion.heartbeat(forceLife:true)
    let fallback = try fields(await nextRow(after:beforeFallback,source:"fallback"))
    let recovered = try await status()
    try check(fallback["request_result"] == "life_format" && fallback["http_status"] == "200" &&
              recovered.health["life"]?.code == "life_format", "Invalid reply was mistaken for disconnection")
    try check(required.allSatisfy { !(fallback[$0] ?? "").isEmpty },"Incomplete local fallback")
    // An offline request falls back immediately. Advancing only the local
    // clock must recover automatically without resending the old cue counts.
    try await configure("fixture-reconnect")
    let daytime = Calendar.current.nextDate(after:Date(),matching:DateComponents(hour:11),matchingPolicy:.nextTime)!
    let beforeDrop = try records().count
    companion.feed()
    companion.heartbeat(at:daytime,forceLife:true)
    let dropped = try fields(await nextRow(after:beforeDrop,source:"fallback"))
    let retry = Date(timeIntervalSince1970:Double(dropped["next_at"] ?? "") ?? 0)
    try check(dropped["request_result"] == "network" && (110...121).contains(retry.timeIntervalSinceNow),
              "Dropped connection wasn't given an early retry")
    let turns = ChatFixture.lifeTurns.count
    companion.heartbeat(at:retry.addingTimeInterval(-1))
    try check(!(try await status()).lifeBusy && ChatFixture.lifeTurns.count == turns,"Connection retry ran early")
    companion.heartbeat(at:retry.addingTimeInterval(1))
    _ = try await nextRow(after:beforeDrop+1,source:"model")
    let afterRetry = try await status()
    try check(afterRetry.health["life"]?.recoveredFrom == "network" && ChatFixture.lifeTurns.count == turns+1,
              "No visible recovery or duplicate requests")
    try check((try prompt()["interactions"] as? [String:Int])?["feed"] == nil,"Stale cue counts replayed")

    try await configure("fixture-life-401")
    let beforeDenied = try records().count
    companion.heartbeat(forceLife:true)
    let denied = try fields(await nextRow(after:beforeDenied,source:"fallback"))
    let due = Date(timeIntervalSince1970:Double(denied["next_at"] ?? "") ?? 0)
    let deniedTurns = ChatFixture.lifeTurns.count
    companion.heartbeat(at:due.addingTimeInterval(1))
    let skipped = try fields(await nextRow(after:beforeDenied+1,source:"fallback"))
    try check(skipped["request_skipped"] == "unauthorized" && skipped["http_status"] == nil
              && ChatFixture.lifeTurns.count == deniedTurns,"Repeated or misreported rejected authorization")
    try await configure("deepseek-flash")
    companion.heartbeat(forceLife:true)
    _ = try await nextRow(after:beforeDenied+2,source:"model")
    try await request("api/diary/enable",post:[:])
    try await request("api/settings/remove",post:[:])
    try check(try journal.lifeDestination() == nil && journal.diaryDestination() == nil,
              "Removing a provider left a previous background grant active")
    print("PASS: synthetic chat, life and diary probes, dropped connection, scheduled retry, 401 hold and grant removal")
    print("PASS: life API consent, manual model tick, database/timeline/behavior correlation, ALMA feed appraisal, continuity, pause/revocation and fallback")
}
