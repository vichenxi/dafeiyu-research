import Foundation

enum LifeActivity: String, CaseIterable {
    case dreaming, exploring, resting, anticipating, reading, gaming, journaling
    var emotion: String {
        switch self {
        case .dreaming, .resting, .journaling: return "relief"
        case .exploring, .gaming: return "joy"
        case .anticipating, .reading: return "hope"
        }
    }
    var label: String {
        switch self {
        case .dreaming: return "做梦"
        case .exploring: return "东张西望"
        case .resting: return "歇一会儿"
        case .anticipating: return "惦记下一件小事"
        case .reading: return "读《潮汐邮局》"
        case .gaming: return "自己玩接星星"
        case .journaling: return "写随手记"
        }
    }
}

struct LifeClock {
    var next: Date = .distantPast
    private(set) var activity: LifeActivity?
    init(next: Date = .distantPast, activity: LifeActivity? = nil) {
        self.next = next
        self.activity = activity
    }
    mutating func tick(at now: Date, hour: Int, feeling: String? = nil, valence: Double = 0) -> LifeActivity? {
        guard now >= next else { return nil }
        let night = (1..<8).contains(hour)
        var choices: [LifeActivity] = [.exploring, .resting, .anticipating]
        switch feeling {
        case "satisfaction", "relief", "bored", "relaxed": choices += [.resting, .resting]
        case "joy", "exuberant", "surprise": choices += [.exploring, .exploring]
        case "hope", "dependent": choices += [.anticipating, .anticipating]
        case "anger", "irritation", "disappointment", "fear", "anxious", "hostile": choices += [.resting, .resting]
        default: break
        }
        if valence < -0.2 { choices.append(.resting) }
        if !night {
            choices += [.reading, .reading, .journaling]
            if valence >= -0.1 { choices += [.gaming, .gaming] }
            if hour >= 19 { choices.append(.journaling) }
            if let activity { choices.removeAll { $0 == activity } }
        }
        let current: LifeActivity = night ? .dreaming : choices.randomElement()!
        next = now.addingTimeInterval(night ? 4 * 3600 : Double.random(in: 900...2700))
        activity = current
        return current
    }
}
