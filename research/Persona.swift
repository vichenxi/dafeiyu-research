import Foundation
import CryptoKit

/// Native implementation of ALMA's three layers for the desktop pet's event vocabulary.
struct Persona {
    enum Input: String, CaseIterable {
        case head_pat, poke, tail, drag, drop, feed, sleep, stroll, chat, play
        case dependency, anger, drowsiness, welcome, blanketSleep, meal, bubbleWake
        case irritation, disappointment, fear
        case dragExcitement, dragDistress, declinedPlay, ignoredPlay, unansweredPlay
    }
    struct Response: Decodable {
        var emotion: String
        var clip: String
        var line: String?
        let strength: Double
        let valenceWeight: Double?
    }
    struct Traits: Codable {
        let openness, conscientiousness, extraversion, agreeableness, neuroticism: Double
        var rest: SIMD3<Double> {
            SIMD3(0.21 * extraversion + 0.59 * agreeableness + 0.19 * neuroticism,
                  0.15 * openness + 0.30 * agreeableness - 0.57 * neuroticism,
                  0.25 * openness + 0.17 * conscientiousness + 0.60 * extraversion - 0.32 * agreeableness)
        }
    }
    struct Card: Decodable {
        let id, version, name, description: String
        let emotionClips, moodClips: [String:String]
        let emotionValence: [String:Double]?
        let traits: Traits
        let briskStrollArousalDelta: Double
        let angerThreshold: Double
        let strollInterval, halfLifeSeconds, moodChangeSeconds, moodReturnSeconds, overrideThreshold: Double
        let responses: [String:Response], overrides: [String:String]
    }
    private static let coordinates: [String:SIMD3<Double>] = [
        "liking":SIMD3(0.4,-0.16,-0.24), "hope":SIMD3(0.2,0.2,-0.1),
        "surprise":SIMD3(-0.15,0.55,-0.15), "relief":SIMD3(0.2,-0.3,0.4),
        "satisfaction":SIMD3(0.3,-0.2,0.4), "joy":SIMD3(0.4,0.2,0.1),
        "dependency":SIMD3(0.38,0.22,-0.45), "anger":SIMD3(-0.65,0.6,0.45),
        "drowsiness":SIMD3(0.08,-0.62,-0.25), "welcome":SIMD3(0.62,0.5,0.16),
        "irritation":SIMD3(-0.45,0.36,0.15), "disappointment":SIMD3(-0.50,-0.32,-0.35),
        "fear":SIMD3(-0.64,0.72,-0.55)
    ]
    let card: Card
    let revision: String
    private(set) var pad: SIMD3<Double>
    private(set) var valence: Double = 0
    var tracksValence: Bool { card.emotionValence != nil }
    private(set) var emotions: [String:Double] = [:]
    private var updatedAt: TimeInterval?
    private var lastTrend: (time:TimeInterval, direction:Int, emotion:String)?
    private(set) var appraisal: [String:String] = [:]
    var mood: String {
        let octant = (pad.x >= 0 ? 4 : 0) + (pad.y >= 0 ? 2 : 0) + (pad.z >= 0 ? 1 : 0)
        return Self.moods[octant]
    }
    static let moods = ["bored","disdainful","anxious","hostile","docile","relaxed","dependent","exuberant"]
    // These gestures have context-specific triggers, speech or follow-up clips.
    // Generic idle expression playback must leave them to the behavior controller.
    private static let behaviorClips: Set<String> = ["dependency","angry","sleepy","yawn","welcome","blanket_sleep","meal_rice"]
    static func isBehaviorClip(_ clip: String) -> Bool { behaviorClips.contains(clip) }
    var isAngry: Bool { mood == "hostile" || emotions["anger", default:0] >= card.angerThreshold }
    // This is a read-only projection. Idle art and gait cannot award emotion
    // points or change the source of a life decision. A stroll's own tiny
    // joy stimulus must not turn an otherwise neutral walk into a celebration.
    var presenceStyle: String {
        if isAngry { return "hostile" }
        if let key = emotions.keys.sorted().max(by: { emotions[$0]! < emotions[$1]! }),
           emotions[key,default:0] >= 0.16 {
            switch key {
            case "anger","irritation": return "hostile"
            case "fear": return "anxious"
            case "disappointment": return "bored"
            case "drowsiness": return "sleepy"
            case "liking": return "docile"
            case "dependency","hope": return "dependent"
            case "satisfaction","relief": return "relaxed"
            case "welcome": return "exuberant"
            case "joy" where valence > 0.15: return "exuberant"
            case "surprise" where valence < -0.1: return "anxious"
            default: break
            }
        }
        if valence >= 0.60 { return "exuberant" }
        if valence < -0.20 && pad.x >= 0 { return pad.y > 0.18 ? "anxious" : "bored" }
        if abs(valence) < 0.12 && abs(pad.x - card.traits.rest.x) < 0.1 { return "neutral" }
        return mood
    }

    var expression: (key:String, clip:String) {
        if let key = emotions.keys.sorted().max(by: { emotions[$0]! < emotions[$1]! }), emotions[key]! >= 0.10 {
            return (key, card.emotionClips[key]!)
        }
        return (mood, card.moodClips[mood]!)
    }
    init(data: Data, clips: Set<String>) throws {
        let c = try JSONDecoder().decode(Card.self, from: data)
        let addedInputs: Set<Input> = [.irritation,.disappointment,.fear,.dragExcitement,.dragDistress,.declinedPlay,.ignoredPlay,.unansweredPlay]
        var requiredInputs = Set(Input.allCases)
        var requiredEmotions = Set(Self.coordinates.keys)
        if let impacts = c.emotionValence {
            guard Set(impacts.keys) == requiredEmotions,
                  impacts.values.allSatisfy({ (-1...1).contains($0) }) else {
                throw NSError(domain:"PersonaCard",code:1)
            }
        } else {
            // Earlier cards can be used to reproduce their recorded PAD and appraisals.
            requiredInputs.subtract(addedInputs)
            requiredEmotions.subtract(["irritation","disappointment","fear"])
        }
        guard (0...1).contains(c.briskStrollArousalDelta), c.strollInterval >= 1, c.halfLifeSeconds > 0, c.moodChangeSeconds >= 1, c.moodReturnSeconds >= 1,
              (0...1).contains(c.overrideThreshold), c.angerThreshold > 0, c.angerThreshold <= 1,
              clips.contains("stroll_run"), clips.isSuperset(of: Self.behaviorClips),
              [c.traits.openness,c.traits.conscientiousness,c.traits.extraversion,c.traits.agreeableness,c.traits.neuroticism].allSatisfy({ (-1...1).contains($0) }),
              Set(c.emotionClips.keys) == requiredEmotions, Set(c.moodClips.keys) == Set(Self.moods),
              clips.isSuperset(of: c.emotionClips.values), clips.isSuperset(of: c.moodClips.values),
              requiredInputs.allSatisfy({ c.responses[$0.rawValue] != nil }),
              c.responses.values.allSatisfy({ clips.contains($0.clip) && requiredEmotions.contains($0.emotion)
                  && (0...1).contains($0.strength) && (0...1).contains($0.valenceWeight ?? 1) }) else {
            throw NSError(domain: "PersonaCard", code: 1)
        }
        card = c
        pad = c.traits.rest
        revision = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    private func bounded(_ value: SIMD3<Double>) -> SIMD3<Double> {
        SIMD3(min(1,max(-1,value.x)), min(1,max(-1,value.y)), min(1,max(-1,value.z)))
    }
    private mutating func advance(to now: TimeInterval) {
        var remaining = max(0, now - (updatedAt ?? now))
        updatedAt = max(now, updatedAt ?? now)
        if tracksValence { valence *= pow(0.5, remaining / card.moodReturnSeconds) }
        // Once the strongest impulse has expired, return to rest analytically.
        while remaining > 0, !emotions.isEmpty {
            let dt = min(1, remaining)
            remaining -= dt
            let decay = pow(0.5, dt / card.halfLifeSeconds)
            emotions = emotions.mapValues { $0 * decay }.filter { $0.value >= 0.01 }
            guard !emotions.isEmpty else { break }
            var sum = 0.0
            var center = SIMD3<Double>.zero
            for key in emotions.keys.sorted() {
                let weight = emotions[key]!
                center += Self.coordinates[key]! * weight
                sum += weight
            }
            center /= sum
            let sameOctant = center.x * pad.x > 0 && center.y * pad.y > 0 && center.z * pad.z > 0
            let outside = (pad * center).sum() >= (center * center).sum()
            // Pull toward the emotion center, or reinforce the current octant beyond it.
            let target = sameOctant && outside ? SIMD3(center.x.sign == .minus ? -1.0 : 1,
                                                       center.y.sign == .minus ? -1.0 : 1,
                                                       center.z.sign == .minus ? -1.0 : 1) : center
            let gain = 1 - exp(-dt * sum / Double(emotions.count) / card.moodChangeSeconds)
            pad = bounded(pad + (target - pad) * gain)
        }
        if remaining > 0 {
            pad = card.traits.rest + (pad - card.traits.rest) * pow(0.5, remaining / card.moodReturnSeconds)
        }
    }
    /// An observation cannot change the simulation.
    func projected(at now: TimeInterval = Date().timeIntervalSince1970) -> Persona {
        var copy = self
        copy.advance(to: now)
        return copy
    }
    /// Reflect an existing feeling without appraising its own animation as a new stimulus.
    func response(for input: Input) -> Response { card.responses[input.rawValue]! }

    /// Direction of the most recent meaningful interaction or LifeTick within five minutes.
    func dragTrend(at now: TimeInterval = Date().timeIntervalSince1970) -> Int {
        guard let lastTrend, (0...300).contains(now-lastTrend.time) else { return 0 }
        return lastTrend.direction
    }

    private mutating func noteTrend(from before: Double, emotion: String, at time: TimeInterval) {
        let change = valence-before
        guard abs(change) >= 0.01 else { return }
        lastTrend = (time,change > 0 ? 1 : -1,emotion)
    }

    mutating func react(_ input: Input, at now: TimeInterval = Date().timeIntervalSince1970) -> Response {
        advance(to: now)
        let before = mood
        let priorValence = valence
        var response = response(for: input)
        if input == .dragDistress, let trend = lastTrend, trend.direction < 0,
           let clip = card.emotionClips[trend.emotion], (card.emotionValence?[trend.emotion] ?? 0) < 0 {
            response.emotion = trend.emotion
            response.clip = clip
        }
        // A head pat changes meaning once repeated touches cross the pet's boundary.
        // Waking also interrupts the preceding sleepy episode.
        let interrupted: String?
        switch input {
        case .anger: interrupted = "liking"
        case .welcome, .bubbleWake: interrupted = "drowsiness"
        default: interrupted = nil
        }
        if let interrupted, let strength = emotions[interrupted] {
            emotions[interrupted] = strength * (1 - response.strength)
        }
        let previous = emotions[response.emotion, default: 0]
        let key = response.emotion + "." + input.rawValue
        let override = previous >= card.overrideThreshold ? card.overrides[key] : nil
        if let override = override { response.line = override }
        if input == .stroll && pad.y >= card.traits.rest.y + card.briskStrollArousalDelta {
            response.clip = "stroll_run"
        }
        let impulse = reinforce(response.emotion, strength: response.strength, valenceWeight:response.valenceWeight ?? 1)
        appraisal = ["engine":"ALMA-native-1","rule":override == nil ? input.rawValue : key,
                     "emotion":response.emotion,"strength":String(emotions[response.emotion]!),
                     "prior_strength":String(previous),"impulse":String(impulse),"mood":before,
                     "pleasure":String(pad.x),"arousal":String(pad.y),"dominance":String(pad.z)]
        if tracksValence {
            appraisal["valence_before"] = String(priorValence)
            appraisal["valence_after"] = String(valence)
            switch input {
            case .drag, .drop, .dragExcitement, .dragDistress, .stroll, .dependency, .drowsiness, .blanketSleep, .meal:
                break // Movement, invitations and their animations cannot perpetuate a drag trend.
            default:
                noteTrend(from:priorValence,emotion:response.emotion,at:now)
            }
        }
        return response
    }
    mutating func live(_ activity: LifeActivity, at now: TimeInterval) {
        live(emotion:activity.emotion, strength:0.28, at:now)
    }
    mutating func live(emotion: String, strength: Double, at now: TimeInterval) {
        guard card.emotionClips[emotion] != nil, strength.isFinite, (0...1).contains(strength) else { return }
        advance(to: now)
        let before = valence
        _ = reinforce(emotion, strength:strength)
        noteTrend(from:before,emotion:emotion,at:now)
    }
    private mutating func reinforce(_ emotion: String, strength: Double, valenceWeight: Double = 1) -> Double {
        let previous = emotions[emotion, default: 0]
        let congruence = (pad * Self.coordinates[emotion]!).sum()
        let impulse = min(1, max(0, strength * (1 + 0.25 * congruence)))
        emotions[emotion] = previous + (1 - previous) * impulse
        if let impact = card.emotionValence?[emotion], impact != 0 {
            // An impulse moves the current feeling a fraction of the way toward its positive or negative pole.
            let pole: Double = impact > 0 ? 1 : -1
            valence += (pole - valence) * abs(impact) * impulse * valenceWeight
            valence = min(1,max(-1,valence))
        }
        return impulse
    }
    mutating func reset() { pad = card.traits.rest; valence = 0; emotions = [:]; updatedAt = nil; lastTrend = nil; appraisal = [:] }
}
