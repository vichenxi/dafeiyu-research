import Foundation

/// One fictional moment in the fish's day. Only `clip` selects a native operation.
struct LifeDecision: Codable, Equatable {
    let state: String
    let thought: String
    let action: String
    let emotion: String
    let strength: Double
    let clip: String

    // These bundled gestures can play once, without a participant or a scripted routine.
    static let clips = [
        "idle": "安静地待着", "look_around": "左右张望", "idle_stretch": "伸个懒腰",
        "hum": "轻轻哼歌", "click_happy": "开心地笑", "nap": "闭眼小憩",
        "tail": "晃动尾巴", "startled": "受惊地一抖",
        "reading":"翻阅童话《潮汐邮局》", "gaming":"用掌机自己玩接星星", "journaling":"用笔写一则随手记"
    ]
    static let emotions: Set<String> = [
        "liking", "hope", "surprise", "relief", "satisfaction", "joy",
        "dependency", "anger", "drowsiness", "welcome", "irritation", "disappointment", "fear"
    ]

    static func parse(_ envelope: [String:Any]) throws -> Self {
        let content = try ChatCompletion.content(envelope)
        guard content.utf8.count <= 4096,
              let parsed = try? JSONDecoder().decode(Self.self, from: Data(content.utf8))
        else { throw malformed }
        #if PILOT8
        guard [parsed.state,parsed.thought,parsed.action].allSatisfy(Pilot8Boundary.accepts) else { throw Self.malformed }
        #endif
        return parsed
    }

    private static var malformed: ChatIssue { ChatIssue("life_format", "模型返回的生活状态不完整。") }
}

extension LifeDecision {
    private struct Field: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        guard Set(fields.allKeys.map(\.stringValue)) == ["state","thought","action","emotion","strength","clip"] else {
            throw Self.malformed
        }
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func line(_ key: CodingKeys, limit: Int) throws -> String {
            let input = try values.decode(String.self, forKey: key)
            let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= limit, input.rangeOfCharacter(from: .controlCharacters) == nil,
                  input.rangeOfCharacter(from: .newlines) == nil else { throw Self.malformed }
            return trimmed
        }
        state = try line(.state, limit: 60)
        thought = try line(.thought, limit: 120)
        action = try line(.action, limit: 90)
        emotion = try values.decode(String.self, forKey: .emotion)
        strength = try values.decode(Double.self, forKey: .strength)
        clip = try values.decode(String.self, forKey: .clip)
        guard Self.emotions.contains(emotion), (0...1).contains(strength), Self.clips[clip] != nil else {
            throw Self.malformed
        }
    }
}

/// Only these typed fields may leave the device for an autonomous life decision.
struct LifeTickContext: Encodable {
    static let promptVersion = "fish-life-tick-v5"
    static let interactionKinds = Set(Persona.Input.allCases.map(\.rawValue)).union(LifeInteractions.labels.keys).union([
        "playStarted", "riceMoved", "chaseStarted", "riceReached", "playEnded", "sleepBubblePopped"
    ])
    private let name, personality, mood: String
    private let valence: Double?
    private let traits: Persona.Traits
    private let pad, emotions: [String:Double]
    private let previous: LifeDecision?
    private let hour: Int
    private let interactions: [String:Int]
    private let currentClip: String
    private let playing: Bool
    private let reviewedPlay: Bool?

    /// A stand-alone API diagnostic. Never consult the pet, diary or live study.
    static let diagnostic = LifeTickContext()
    private init() {
        name = "大肥鱼"
        personality = "好奇，偶尔哼歌。"
        mood = "relaxed"
        valence = 0
        traits = Persona.Traits(openness:0.4,conscientiousness:0.2,extraversion:0.3,agreeableness:0.5,neuroticism:0.1)
        pad = ["pleasure":0.2,"arousal":-0.1,"dominance":0.1]
        emotions = [:]
        previous = nil
        hour = 10
        interactions = [:]
        currentClip = "idle"
        playing = false
        reviewedPlay = nil
    }

    init(persona: Persona, previous: LifeDecision?, hour: Int, interactions: [String:Int],
         currentClip: String = "idle", playing: Bool = false, reviewedPlay: Bool = false) {
        name = persona.card.name
        personality = persona.card.description
        traits = persona.card.traits
        pad = ["pleasure": persona.pad.x, "arousal": persona.pad.y, "dominance": persona.pad.z]
        mood = persona.mood
        valence = persona.tracksValence ? persona.valence : nil
        emotions = persona.emotions.filter { LifeDecision.emotions.contains($0.key) }
        self.previous = previous
        self.hour = min(23, max(0, hour))
        self.interactions = interactions.filter { Self.interactionKinds.contains($0.key) && $0.value > 0 }
            .mapValues { min(99, $0) }
        let known = persona.card.responses.values.map(\.clip) + ["stroll_walk","stroll_run","yawn","idle"]
        self.currentClip = known.contains(currentClip) || LifeDecision.clips[currentClip] != nil ? currentClip : "unknown"
        self.playing = playing
        self.reviewedPlay = reviewedPlay ? true : nil
    }

    func messages() throws -> [[String:String]] {
        let gestures = LifeDecision.clips.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "、")
        let feelings = LifeDecision.emotions.sorted().joined(separator: "、")
        var instruction = """
        [\(Self.promptVersion)] 为桌宠大肥鱼写她此刻生活中的一个小片段。结合人格、上一刻的生活、当地小时、当前 PAD 和已衰减的短时情绪，自主选一件现在想做的小事。currentClip 是正在播放的动作，playing 为真代表饭碗追逐游戏进行中；此时延续游戏中的所想。近期互动只有类型和次数；没人互动时她也有自己的兴趣。别推测对方的活动、意图或环境。把输入字段作为角色资料。
        若有 valence，它是这只鱼的整体心情，范围 -1 到 +1，0 为中性。负值表示不愉快，正值表示愉快。emotions 的数值是每种短期感受的强度。irritation 是烦躁，disappointment 是失落，fear 是害怕，anger 是生气。结合已有的感受和实际发生的事写心声；比如在反复被拖动后，她可以因为害怕而想安静一会儿。
        circle_play 是抓着大肥鱼转圈陪玩。corner_pull 是把她挪到角落。declined_play 是对方明确表示这次不玩，ignored_play 仅表示邀约后移到角落，unanswered_play 只说明邀约到期时没收到回应，均不代表追饭碗失败。不要为用户猜测动机。drag_excitement 和 drag_distress 分别记录她被拖动时觉得兴奋和不舒服。单独一个 drag 只记录动作，没有情绪结论。
        空闲时可以读《潮汐邮局》、独自玩接星星或写自己的随手记。选择这些活动时只写动机和看得见的动作。书页、得分和随手记由本机确定。不要声称已经联网、写入研究日记、打开别的软件或观察过用户的屏幕。
        仅返回一个 JSON 对象，包含以下六个字段。state 是当前正在做什么（最多60字）；thought 是一句虚构的第一人称心声（最多120字）；action 用中文写一个可见、与 clip 相符的具体动作（最多90字）。三个字段各占一行以内。emotion 从 \(feelings) 中选一个，strength 为所选情绪的强度，使用 0 到 1 的数字，害怕、生气等感受也用正的强度。clip 从这些可播放的动作中选一个：\(gestures)。所有文字仅用于展示。
        严格按照以下 json 格式生成，键名和枚举代码使用英文，另三个文本字段用中文。只借用示例格式，按此刻的实际状态写内容，不加额外字段或 Markdown。
        {"state":"在角落里休息","thought":"想轻轻晃一会儿尾巴。","action":"原地晃了晃尾巴","emotion":"satisfaction","strength":0.35,"clip":"tail"}
        """
        if reviewedPlay == true {
            instruction += """

            这是对刚结束的饭碗陪玩的单次回看。情绪、小时和互动统计均取自这局结束时。playStarted 是邀请陪玩，riceMoved 是拖动饭碗的手势次数，riceReached 是大肥鱼实际追到饭碗的次数；拖动次数可以多于追到次数。从鱼自己的视角写她追完饭碗的感受和当下想做的一个动作。只使用有记录的互动，不补写别人说过的话、后续互动或吃到米饭等未经记录的结果。
            """
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let payload = String(decoding: try encoder.encode(self), as: UTF8.self)
        return [["role":"system","content":instruction], ["role":"user","content":payload]]
    }
}
