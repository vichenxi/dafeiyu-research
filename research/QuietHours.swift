import Foundation

/// Per-app display preferences. Only timers and user choices survive a restart.
/// These never alter study consent, the API destination or the in-memory shelf.
struct QuietHours {
    static let remarkChoices = [15, 30, 60, 120, 0]
    private let store: UserDefaults?
    private static let key = "fish.attention.v1."
    private(set) var until: Date?
    private(set) var indefinite: Bool
    private(set) var bottomOnly: Bool
    private(set) var remarkMinutes: Int
    private var lastRemark: Date?

    init(store: UserDefaults?, now: Date = Date()) {
        self.store = store
        let key = Self.key
        indefinite = store?.bool(forKey:key+"focus") ?? false
        until = (store?.object(forKey:key+"until") as? Date).flatMap { $0 > now ? $0 : nil }
        #if PILOT8
        bottomOnly = true
        #else
        bottomOnly = store?.bool(forKey:key+"bottomOnly") ?? false
        #endif
        let saved = store?.object(forKey:key+"minutes") as? Int
        remarkMinutes = saved.flatMap { Self.remarkChoices.contains($0) ? $0 : nil } ?? 30
        lastRemark = store?.object(forKey:key+"lastRemark") as? Date
    }
    func active(at now: Date) -> Bool {
        indefinite || (until.map { now < $0 } ?? false)
    }
    mutating func setFocus(_ on: Bool, until deadline: Date? = nil) {
        indefinite = on && deadline == nil
        until = on ? deadline : nil
        store?.set(indefinite,forKey:Self.key+"focus")
        store?.set(until,forKey:Self.key+"until")
    }
    mutating func setBottomOnly(_ value: Bool) {
        bottomOnly = value
        store?.set(value,forKey:Self.key+"bottomOnly")
    }
    mutating func setRemarks(_ minutes: Int) {
        guard Self.remarkChoices.contains(minutes) else { return }
        remarkMinutes = minutes
        store?.set(minutes,forKey:Self.key+"minutes")
    }
    func canShare(at now: Date) -> Bool {
        guard !active(at:now), remarkMinutes > 0 else { return false }
        return lastRemark.map { now.timeIntervalSince($0) >= Double(remarkMinutes * 60) } ?? true
    }
    mutating func shared(at now: Date) {
        lastRemark = now
        store?.set(now,forKey:Self.key+"lastRemark")
    }

    // Never shorten the baseline rest, including after a cheerful stroll.
    static func rest(seconds: TimeInterval, style: String) -> TimeInterval {
        switch style {
        case "sleepy": return seconds * 2.5
        case "anxious", "hostile", "bored", "disdainful": return seconds * 2
        case "relaxed", "docile": return seconds * 1.5
        default: return seconds
        }
    }
}
