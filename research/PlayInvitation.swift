import Foundation

/// The cycle starts at installation, then restarts when a visible invitation is issued.
/// Only the schedule survives relaunch. An invitation belongs to the current pet window.
final class PlayInvitation {
    private static let scheduleKey = "fish.routine.playInvitation"
    private static let cooldown: TimeInterval = 90 * 60
    private static let deadline: TimeInterval = 120 * 60
    private static let attemptSpacing: TimeInterval = 10 * 60
    private static let responseWindow: TimeInterval = 120
    private let defaults: UserDefaults?
    private var cycleStart: Date
    private var nextAttempt: Date
    private var invitedAt: Date?
    var nextDeadline: Date { cycleStart.addingTimeInterval(Self.deadline) }

    init(defaults: UserDefaults? = .standard, now: Date = Date()) {
        self.defaults = defaults
        let saved = defaults?.dictionary(forKey: Self.scheduleKey) as? [String:Date]
        cycleStart = saved?["cycleStart"] ?? now
        nextAttempt = saved?["nextAttempt"] ?? cycleStart.addingTimeInterval(Self.cooldown)
        if saved == nil { saveSchedule() }
    }

    /// Call when the fish can actually show the invitation. Missed cycles never queue.
    func requestDue(at now: Date, approached: Bool, roll: Double) -> Bool {
        let elapsed = now.timeIntervalSince(cycleStart)
        guard elapsed >= Self.cooldown else { return false }
        if elapsed < Self.deadline {
            guard approached, now >= nextAttempt else { return false }
            if !(0..<0.2).contains(roll) {
                nextAttempt = now.addingTimeInterval(Self.attemptSpacing)
                saveSchedule()
                return false
            }
        }
        invitedAt = now
        cycleStart = now
        nextAttempt = now.addingTimeInterval(Self.cooldown)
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
