import Foundation

enum FishMeal: String {
    case breakfast, lunch, dinner

    var label: String {
        switch self {
        case .breakfast: return "早餐"
        case .lunch: return "午餐"
        case .dinner: return "晚餐"
        }
    }
}

struct MealRoutine {
    private let defaults: UserDefaults?
    private let calendar: Calendar
    private var lastInMemory = 0
    private static let lastMealKey = "fish.routine.lastMealSlot"
    private static let claimLock = NSLock()

    /// nil selects a private in-memory schedule, e.g. for an isolated GUI probe.
    init(defaults: UserDefaults? = .standard, calendar: Calendar = .autoupdatingCurrent) {
        self.defaults = defaults
        self.calendar = calendar
    }

    /// Call only when the animation can start. No missed meal is queued.
    mutating func takeIfDue(at date: Date) -> FishMeal? {
        var local = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        let parts = local.dateComponents([.year, .month, .day, .hour], from: date)
        guard let year = parts.year, let month = parts.month,
              let day = parts.day, let hour = parts.hour else { return nil }
        let meal: FishMeal
        let startHour: Int
        switch hour {
        case 7..<9: (meal, startHour) = (.breakfast, 7)
        case 12..<13: (meal, startHour) = (.lunch, 12)
        case 18..<20: (meal, startHour) = (.dinner, 18)
        default: return nil
        }
        // A single ordered marker, e.g. 2026120707: no event history or identity.
        let slot = ((year * 100 + month) * 100 + day) * 100 + startHour
        Self.claimLock.lock()
        defer { Self.claimLock.unlock() }
        let previous = defaults?.integer(forKey: Self.lastMealKey) ?? lastInMemory
        guard slot > previous else { return nil }
        defaults?.set(slot, forKey: Self.lastMealKey)
        lastInMemory = slot
        return meal
    }
}

enum BubblePokeResult: Equatable {
    case wake
    case sleepTalk(String)

    private static let dreamLines = [
        "唔……最后一颗虾饺归我。",
        "再游一圈……就上岸吃饭。",
        "我的小勺子……别飘走呀。"
    ]

    /// Draw from three equally likely outcomes. Only one wakes the fish.
    static func draw(roll: Int = .random(in: 0..<3),
                     lineIndex: Int = .random(in: 0..<dreamLines.count)) -> Self {
        if roll == 0 { return .wake }
        return .sleepTalk(dreamLines[dreamLines.indices.contains(lineIndex) ? lineIndex : 0])
    }
}
