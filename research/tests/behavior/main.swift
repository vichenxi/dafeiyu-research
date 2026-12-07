import Foundation

var taps = PetBehavior()
precondition(!taps.headPat(at: 0))
precondition(!taps.headPat(at: 0.4))
taps.breakHeadStreak()
for t in [0.8, 1.1, 1.4] { precondition(!taps.headPat(at: t)) }
precondition(taps.headPat(at: 1.6))
precondition(!taps.angerChanged(isAngry: true, at: 1.7))
for t in [4.0, 4.2, 4.4, 4.6] { precondition(!taps.headPat(at: t)) }
precondition(!taps.angerChanged(isAngry: true, at: 30))
precondition(!taps.angerChanged(isAngry: false, at: 31))
precondition(taps.angerChanged(isAngry: true, at: 32))
for t in [60.0, 61.0, 62.0, 63.0] { precondition(!taps.headPat(at: t)) }

var bursts = PetBehavior()
for t in [0.0, 0.5] {
    precondition(!bursts.bodyPokes.register(at:t))
    precondition(!bursts.completedDrags.register(at:t))
}
precondition(!bursts.bodyPokes.register(at:3))
precondition(bursts.completedDrags.register(at:3))
precondition(!bursts.bodyPokes.register(at:3.5))
precondition(bursts.bodyPokes.register(at:4))
for t in [4.5, 5.0, 5.5] {
    precondition(!bursts.bodyPokes.register(at:t))
    precondition(!bursts.completedDrags.register(at:t))
}
for t in [15.0, 15.6] {
    precondition(!bursts.bodyPokes.register(at:t))
    precondition(!bursts.completedDrags.register(at:t))
}
precondition(bursts.bodyPokes.register(at:17))
precondition(bursts.completedDrags.register(at:21))

var approach = PetBehavior()
precondition(!approach.approach(distance: 40, petMoved: true)) // first sample alone is insufficient
precondition(!approach.approach(distance: 100, petMoved: true))
precondition(!approach.approach(distance: 60, petMoved: false))
precondition(!approach.approach(distance: 30, petMoved: true))
precondition(!approach.approach(distance: 94, petMoved: true))
precondition(!approach.approach(distance: 58, petMoved: true))
precondition(!approach.approach(distance: 95, petMoved: true))
precondition(approach.approach(distance: 59, petMoved: true))
precondition(!approach.approach(distance: 40, petMoved: true))
approach.resetApproach()
precondition(!approach.approach(distance: 40, petMoved: true))

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
func local(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}
var tired = PetBehavior()
precondition(PetBehavior.isSleepyTime(at: local(7, 14, 59), calendar: calendar))
precondition(!PetBehavior.isSleepyTime(at: local(7, 15, 0), calendar: calendar))
precondition(!tired.shouldYawn(at: local(6, 23, 59), calendar: calendar))
precondition(tired.shouldYawn(at: local(7, 0, 0), calendar: calendar))
precondition(!tired.shouldYawn(at: local(7, 7, 59), calendar: calendar))
precondition(!tired.shouldYawn(at: local(7, 8, 0), calendar: calendar))
precondition(tired.shouldYawn(at: local(7, 13, 0), calendar: calendar))
precondition(!tired.shouldYawn(at: local(7, 14, 59), calendar: calendar))
precondition(!tired.shouldYawn(at: local(7, 15, 0), calendar: calendar))
precondition(tired.shouldYawn(at: local(8, 7, 59), calendar: calendar))
precondition(!tired.shouldYawn(at: local(7, 13, 1), calendar: calendar)) // clock adjustment
tired.sleepyStarted(at: 1000, roll: 0.5, delay: 45)
precondition(!tired.sleepDue(at: 1240))
tired.sleepyStarted(at: 2000, roll: 0.2, delay: 50)
precondition(tired.nextSleepUptime == 2050)
precondition(!tired.sleepDue(at: 2049))
precondition(tired.sleepDue(at: 2050))
precondition(tired.nextSleepUptime == nil)
precondition(!tired.sleepDue(at: 2051))
tired.sleepyStarted(at: 3000, roll: 0.3, delay: 230)
precondition(!tired.sleepDue(at: 3301))
tired.sleepyStarted(at: 4000, roll: 0, delay: 230)
tired.cancelSleep()
precondition(!tired.sleepDue(at: 4250))

var waking = PetBehavior()
precondition(waking.welcome(at: 10))
precondition(!waking.welcome(at: 11))
waking.sleepyStarted(at: 15, roll: 0.1, delay: 45)
waking.prepareForWake()
waking.prepareForWake()
precondition(!waking.sleepDue(at: 61))
precondition(waking.welcome(at: 62))
precondition(!waking.welcome(at: 92)) // second notification can arrive late
waking.prepareForWake()
precondition(waking.welcome(at: 93)) // rapid genuine display-off/on cycle
print("PASS: consecutive head taps, mood edges, approach hysteresis, local windows, sleep lottery, cancellation, wake deduplication")
