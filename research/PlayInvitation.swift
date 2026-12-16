import Foundation

/// The cycle starts at installation, then restarts when a visible invitation is issued.
/// Only the schedule survives relaunch. An invitation belongs to the current pet window.
final class PlayInvitation {
    private static let scheduleKey = "fish.routine.playInvitation"
    static let choices = [60,120,240,0]
    private(set) var minutes: Int
    var isEnabled: Bool { minutes > 0 }
    private var cooldown: TimeInterval { deadline * 0.75 }
    private var deadline: TimeInterval { Double(minutes * 60) }
    private static let attemptSpacing: TimeInterval = 10 * 60
    static let responseWindow: TimeInterval = 120
    private let defaults: UserDefaults?
    private var cycleStart: Date
    private var nextAttempt: Date
    private var invitedAt: Date?
    var nextDeadline: Date { cycleStart.addingTimeInterval(deadline) }

    init(defaults: UserDefaults? = .standard, now: Date = Date()) {
        self.defaults = defaults
        let saved = defaults?.dictionary(forKey: Self.scheduleKey) as? [String:Date]
        let stored = defaults?.object(forKey:Self.scheduleKey + ".minutes") as? Int
        minutes = stored.flatMap { Self.choices.contains($0) ? $0 : nil } ?? 120
        cycleStart = saved?["cycleStart"] ?? now
        nextAttempt = saved?["nextAttempt"] ?? cycleStart.addingTimeInterval(Double(minutes * 45))
        if saved == nil { saveSchedule() }
    }

    /// A deliberate frequency change starts a new cycle. Re-enabling after a
    /// long break never consumes a backlog or immediately asks for play.
    func setMinutes(_ value: Int, at now: Date) {
        guard Self.choices.contains(value), value != minutes else { return }
        minutes = value
        defaults?.set(value,forKey:Self.scheduleKey + ".minutes")
        dismiss()
        cycleStart = now
        nextAttempt = now.addingTimeInterval(cooldown)
        saveSchedule()
    }

    /// Call when the fish can actually show the invitation. Missed cycles never queue.
    func requestDue(at now: Date, approached: Bool, roll: Double) -> Bool {
        guard isEnabled else { return false }
        let elapsed = now.timeIntervalSince(cycleStart)
        guard elapsed >= cooldown else { return false }
        if elapsed < deadline {
            guard approached, now >= nextAttempt else { return false }
            if !(0..<0.2).contains(roll) {
                nextAttempt = now.addingTimeInterval(Self.attemptSpacing)
                saveSchedule()
                return false
            }
        }
        invitedAt = now
        cycleStart = now
        nextAttempt = now.addingTimeInterval(cooldown)
        saveSchedule()
        return true
    }

    func pending(at now: Date) -> Bool {
        guard let issued = invitedAt else { return false }
        return (0..<Self.responseWindow).contains(now.timeIntervalSince(issued))
    }

    func expireIfUnanswered(at now: Date) -> Bool {
        guard let issued = invitedAt, now.timeIntervalSince(issued) >= Self.responseWindow else { return false }
        dismiss()
        return true
    }

    func consume(at now: Date) -> Bool {
        guard pending(at:now) else { return false }
        dismiss()
        return true
    }

    func dismiss() { invitedAt = nil }

    private func saveSchedule() {
        defaults?.set(["cycleStart": cycleStart, "nextAttempt": nextAttempt], forKey: Self.scheduleKey)
    }
}
