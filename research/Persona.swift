import Foundation
import CryptoKit

/// Native implementation of ALMA's three layers for the desktop pet's event vocabulary.
struct Persona {
    enum Input: String, CaseIterable { case head_pat, poke, tail, drag, drop, feed, sleep, stroll, chat }
    struct Response: Decodable {
        let emotion: String
        var clip: String
        var line: String?
        let strength: Double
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
        let traits: Traits
        let briskStrollArousalDelta: Double
        let strollInterval, halfLifeSeconds, moodChangeSeconds, moodReturnSeconds, overrideThreshold: Double
        let responses: [String:Response], overrides: [String:String]
    }
    private static let coordinates: [String:SIMD3<Double>] = [
        "liking":SIMD3(0.4,-0.16,-0.24), "hope":SIMD3(0.2,0.2,-0.1),
        "surprise":SIMD3(-0.15,0.55,-0.15), "relief":SIMD3(0.2,-0.3,0.4),
        "satisfaction":SIMD3(0.3,-0.2,0.4), "joy":SIMD3(0.4,0.2,0.1)
    ]
    let card: Card
    let revision: String
    private(set) var pad: SIMD3<Double>
    private(set) var emotions: [String:Double] = [:]
    private var updatedAt: TimeInterval?
    private(set) var appraisal: [String:String] = [:]
    var mood: String {
        let octant = (pad.x >= 0 ? 4 : 0) + (pad.y >= 0 ? 2 : 0) + (pad.z >= 0 ? 1 : 0)
        return ["bored","disdainful","anxious","hostile","docile","relaxed","dependent","exuberant"][octant]
    }
    init(data: Data, clips: Set<String>) throws {
        let c = try JSONDecoder().decode(Card.self, from: data)
        guard (0...1).contains(c.briskStrollArousalDelta), c.strollInterval >= 1, c.halfLifeSeconds > 0, c.moodChangeSeconds >= 1, c.moodReturnSeconds >= 1,
              (0...1).contains(c.overrideThreshold), clips.contains("stroll_run"),
              [c.traits.openness,c.traits.conscientiousness,c.traits.extraversion,c.traits.agreeableness,c.traits.neuroticism].allSatisfy({ (-1...1).contains($0) }),
              Input.allCases.allSatisfy({ c.responses[$0.rawValue] != nil }),
              c.responses.values.allSatisfy({ clips.contains($0.clip) && Self.coordinates[$0.emotion] != nil && (0...1).contains($0.strength) }) else {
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
    mutating func react(_ input: Input, at now: TimeInterval = Date().timeIntervalSince1970) -> Response {
        advance(to: now)
        let before = mood
        var response = card.responses[input.rawValue]!
        let previous = emotions[response.emotion, default: 0]
        let key = response.emotion + "." + input.rawValue
        let override = previous >= card.overrideThreshold ? card.overrides[key] : nil
        if let override = override { response.line = override }
        if input == .stroll && pad.y >= card.traits.rest.y + card.briskStrollArousalDelta {
            response.clip = "stroll_run"
        }
        let congruence = (pad * Self.coordinates[response.emotion]!).sum()
        let impulse = min(1, max(0, response.strength * (1 + 0.25 * congruence)))
        emotions[response.emotion] = previous + (1 - previous) * impulse
        appraisal = ["engine":"ALMA-native-1","rule":override == nil ? input.rawValue : key,
                     "emotion":response.emotion,"strength":String(emotions[response.emotion]!),
                     "prior_strength":String(previous),"impulse":String(impulse),"mood":before,
                     "pleasure":String(pad.x),"arousal":String(pad.y),"dominance":String(pad.z)]
        return response
    }
    mutating func reset() { pad = card.traits.rest; emotions = [:]; updatedAt = nil; appraisal = [:] }
}
