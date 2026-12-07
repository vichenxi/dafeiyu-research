import Foundation

/// A completed rice-bowl game and a local reconstruction of the fish at its end.
struct PlayRound {
    let persona: Persona
    let counts: [String:Int]
    let end: Date
    let source: String
    let sequence: String
    let previous: LifeDecision?
    let catchJoyBefore: Double
    let catchJoyAfter: Double

    private typealias Row = [String:String]
    private static let boundaries: Set<String> = ["started","resumed","paused","trackingGap"]
    private static var noRound: ChatIssue { ChatIssue("no_round","最近 24 小时内没有记录完整、且追到过饭碗的陪玩。") }
    private static var incomplete: ChatIssue { ChatIssue("incomplete_round","这局缺少能够核对的情绪记录。") }

    static func latest(journal: Journal, baseline: Persona, now: Date = Date(),
                       archived: (String) throws -> Persona? = { _ in nil }) throws -> PlayRound {
        guard journal.mode == .active else { throw ChatIssue("trial_off","请先开启或恢复本地试记。") }
        let games = try journal.rows(only:[.started,.paused,.resumed,.trackingGap,.playStarted,.riceMoved,.chaseStarted,.riceReached,.playEnded])
        let window = games.suffix(from:games.lastIndex { boundaries.contains($0["event_type"] ?? "") }.map { $0 + 1 } ?? 0)
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
        // Pin each round to its start event; two concurrently running sessions cannot be mixed.
        for finish in window.reversed() where finish["event_type"] == "playEnded" {
            guard let end = dates.date(from:finish["timestamp"] ?? ""),
                  (0...86400).contains(now.timeIntervalSince(end)),
                  let session = finish["session_id"], let startID = finish["parent_event_id"], !startID.isEmpty,
                  let from = window.firstIndex(where:{ $0["event_id"] == startID && $0["session_id"] == session && $0["event_type"] == "playStarted" }),
                  let finishID = finish["event_id"], let until = window.firstIndex(where:{ $0["event_id"] == finishID }), from < until
            else { continue }
            let game = window[from...until].filter { $0["session_id"] == session }
            let moves = ids(in:game, kind:.riceMoved, parents:[startID])
            let chases = ids(in:game, kind:.chaseStarted, parents:moves)
            let catches = ids(in:game, kind:.riceReached, parents:chases)
            guard !catches.isEmpty else { continue }
            let counts = ["playStarted":1,"riceMoved":moves.count,"chaseStarted":chases.count,"riceReached":catches.count,"playEnded":1]
            return try replay(journal:journal,baseline:baseline,finish:finish,end:end,session:session,catches:catches,counts:counts,dates:dates,archived:archived)
        }
        throw noRound
    }

    private static func ids(in game: [Row], kind: Journal.Kind, parents: Set<String>) -> Set<String> {
        Set(game.compactMap { row in
            guard row["event_type"] == kind.rawValue, parents.contains(row["parent_event_id"] ?? "") else { return nil }
            return row["event_id"]
        })
    }

    private static func replay(journal: Journal, baseline: Persona, finish: Row, end: Date, session: String,
                               catches: Set<String>, counts: [String:Int], dates: ISO8601DateFormatter,
                               archived: (String) throws -> Persona?) throws -> PlayRound {
        let history = try journal.rows(matching:session,only:[.started,.resumed,.trackingGap,.heartbeat,.lifeTick,.personaDecision,.chatSent,.playEnded])
        var fish = baseline
        if let capture = history.first(where:{ $0["event_type"] == "personaDecision" && catches.contains($0["parent_event_id"] ?? "") }),
           let raw = capture["event_payload"],
           let version = try JSONDecoder().decode([String:String].self,from:Data(raw.utf8))["version"],
           version != baseline.card.version {
            guard let original = try archived(version), original.card.version == version else { throw incomplete }
            fish = original
        }
        fish.reset()
        var previous: LifeDecision?
        var verified = Set<String>()
        var lastCatch: (Double,Double)?
        for row in history where row["session_id"] == session {
            if row["event_id"] == finish["event_id"] { break }
            guard let date = dates.date(from:row["timestamp"] ?? "") else { throw incomplete }
            let t = date.timeIntervalSince1970
            let data = Data((row["event_payload"] ?? "{}").utf8)
            let fields = try JSONDecoder().decode([String:String].self, from:data)
            switch row["event_type"] {
            case "started","resumed","trackingGap": fish.reset(); previous = nil
            case "heartbeat": fish = fish.projected(at:t)
            case "chatSent": _ = fish.react(.chat,at:t)
            case "lifeTick":
                if let decision = LifeDecision(record:fields) {
                    fish.live(emotion:decision.emotion,strength:decision.strength,at:t)
                    if fields["reference_event"] == nil { previous = decision }
                } else if let activity = fields["activity"].flatMap(LifeActivity.init(rawValue:)) {
                    fish.live(activity,at:t)
                }
            case "personaDecision":
                guard fields["prior_strength"] != nil, let name = fields["input"], fish.card.responses[name] != nil,
                      let input = Persona.Input(rawValue:name) else { continue }
                _ = fish.react(input,at:t)
                if input == .play, let parent = row["parent_event_id"], catches.contains(parent) {
                    // Journal timestamps follow appraisal by a few milliseconds.
                    guard fields["emotion"] == "joy", fields["version"].map({ $0 == fish.card.version }) ?? true,
                          let before = Double(fields["prior_strength"] ?? ""), let after = Double(fields["strength"] ?? ""),
                          let predictedPrior = Double(fish.appraisal["prior_strength"] ?? ""),
                          abs(before - predictedPrior) <= 0.01, abs(after - (fish.emotions["joy"] ?? 0)) <= 0.01,
                          fields["mood"].map({ $0 == fish.mood }) ?? true,
                          !fish.tracksValence || ["valence_before","valence_after"].allSatisfy({ key in
                              guard let recorded = Double(fields[key] ?? ""), let predicted = Double(fish.appraisal[key] ?? "") else { return false }
                              return abs(recorded - predicted) <= 0.01
                          }),
                          zip(["pleasure","arousal","dominance"], [fish.pad.x,fish.pad.y,fish.pad.z]).allSatisfy({ field, expected in
                              guard let recorded = Double(fields[field] ?? "") else { return false }
                              return abs(recorded - expected) <= 0.01
                          })
                    else { throw incomplete }
                    verified.insert(parent)
                    lastCatch = (before,after)
                }
            default: break
            }
        }
        guard verified == catches, let joy = lastCatch, let source = finish["event_id"], let sequence = finish["sequence_no"] else { throw incomplete }
        return PlayRound(persona:fish.projected(at:end.timeIntervalSince1970),counts:counts,end:end,source:source,sequence:sequence,
                         previous:previous,catchJoyBefore:joy.0,catchJoyAfter:joy.1)
    }
}
