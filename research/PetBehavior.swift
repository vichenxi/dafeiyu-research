import Foundation

/// The third gesture in a short window starts one reaction. A quiet gap rearms it.
struct GestureBurst {
    let window: TimeInterval
    private var recent: [TimeInterval] = []
    private var reacted = false
    init(window: TimeInterval) { self.window = window }
    mutating func register(at time: TimeInterval) -> Bool {
        recent.removeAll { time - $0 > window }
        if recent.isEmpty { reacted = false }
        recent.append(time)
        if recent.count > 3 { recent.removeFirst() }
        guard recent.count == 3, !reacted else { return false }
        reacted = true
        return true
    }
}

/// Trigger state for the native pet. Only the two daily windows use local wall time.
/// Pointer samples and click times stay in memory.
struct PetBehavior {
    var bodyPokes = GestureBurst(window:2)
    var completedDrags = GestureBurst(window:6)
    private var headTaps: [TimeInterval] = []
    private var lastAnger: TimeInterval?
    private var wasAngry = false
    private var nearPointer: Bool?
    private var previousDistance: Double?
    private var lastSleepyWindow: Date?
    private var sleepAttempt: (due: TimeInterval, expires: TimeInterval)?
    private var wakeArmed: Bool?
    private var lastWelcome: TimeInterval?
    var nextSleepUptime: TimeInterval? { sleepAttempt?.due }

    mutating func breakHeadStreak() { headTaps.removeAll(keepingCapacity: true) }

    /// Four uninterrupted head taps in a rolling two seconds.
    mutating func headPat(at uptime: TimeInterval) -> Bool {
        guard canShowAnger(at: uptime) else { return false }
        headTaps.removeAll { uptime - $0 > 2 }
        headTaps.append(uptime)
        guard headTaps.count >= 4 else { return false }
        return showAnger(at: uptime)
    }

    /// An ongoing angry mood triggers a single reaction, including after the cooldown.
    mutating func angerChanged(isAngry: Bool, at uptime: TimeInterval) -> Bool {
        let entered = isAngry && !wasAngry
        wasAngry = isAngry
        guard entered, canShowAnger(at: uptime) else { return false }
        return showAnger(at: uptime)
    }

    private func canShowAnger(at uptime: TimeInterval) -> Bool {
        guard let lastAnger else { return true }
        return uptime - lastAnger >= 20
    }

    private mutating func showAnger(at uptime: TimeInterval) -> Bool {
        breakHeadStreak()
        lastAnger = uptime
        cancelSleep()
        return true
    }

    mutating func resetApproach() {
        nearPointer = nil
        previousDistance = nil
    }

    /// Sample the visible pet's distance from the cursor in screen points.
    /// A cursor entering a stationary pet's radius consumes the crossing silently.
    mutating func approach(distance: Double, petMoved: Bool) -> Bool {
        guard distance.isFinite, distance >= 0 else { resetApproach(); return false }
        let previous = previousDistance
        previousDistance = distance
        guard let near = nearPointer, let previous else {
            nearPointer = distance <= 60
            return false
        }
        if near {
            if distance >= 95 { nearPointer = false }
            return false
        }
        guard distance <= 60 else { return false }
        nearPointer = true
        return petMoved && distance < previous
    }

    private static func windowStart(at date: Date, calendar: Calendar) -> Date? {
        let startHour: Int
        switch calendar.component(.hour, from: date) {
        case 0..<8: startHour = 0
        case 13..<15: startHour = 13
        default: return nil
        }
        return calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: date)
    }

    static func isSleepyTime(at date: Date, calendar: Calendar = .current) -> Bool {
        windowStart(at: date, calendar: calendar) != nil
    }

    /// Call only when the rub-eyes → yawn sequence can actually start.
    mutating func shouldYawn(at date: Date, calendar: Calendar = .current) -> Bool {
        guard let start = Self.windowStart(at: date, calendar: calendar),
              lastSleepyWindow.map({ start > $0 }) ?? true else { return false }
        lastSleepyWindow = start
        return true
    }

    /// One draw per performed sleepy sequence. Leave the remaining minute as
    /// scheduling slack; a delayed callback after the five-minute limit expires.
    mutating func sleepyStarted(at uptime: TimeInterval,
                                roll: Double = Double.random(in: 0..<1),
                                delay: TimeInterval = .random(in: 45...240)) {
        cancelSleep()
        guard (0..<0.5).contains(roll), (0...300).contains(delay) else { return }
        sleepAttempt = (uptime + delay, uptime + 300)
    }

    mutating func cancelSleep() { sleepAttempt = nil }

    mutating func sleepDue(at uptime: TimeInterval) -> Bool {
        guard let attempt = sleepAttempt, uptime >= attempt.due else { return false }
        cancelSleep()
        return uptime <= attempt.expires
    }

    /// Pair both macOS sleep notifications with a shared wake latch.
    mutating func prepareForWake() {
        wakeArmed = true
        breakHeadStreak()
        resetApproach()
        cancelSleep()
    }

    mutating func welcome(at uptime: TimeInterval) -> Bool {
        if let armed = wakeArmed {
            guard armed else { return false }
            wakeArmed = false
        } else if let lastWelcome, uptime - lastWelcome < 10 {
            // App launched in the middle of a wake cycle, without a sleep notification.
            return false
        }
        lastWelcome = uptime
        cancelSleep()
        return true
    }
}
