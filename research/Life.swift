import Foundation

enum LifeActivity: String, CaseIterable {
    case dreaming, exploring, resting, anticipating
    var emotion: String {
        switch self {
        case .dreaming, .resting: return "relief"
        case .exploring: return "joy"
        case .anticipating: return "hope"
        }
    }
    var label: String {
        switch self {
        case .dreaming: return "做梦"
        case .exploring: return "东张西望"
        case .resting: return "歇一会儿"
        case .anticipating: return "惦记下一件小事"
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
        let current: LifeActivity = night ? .dreaming : choices.randomElement()!
        next = now.addingTimeInterval(night ? 4 * 3600 : Double.random(in: 900...2700))
        activity = current
        return current
    }
}
