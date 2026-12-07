import Foundation

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Hong_Kong")!
func local(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
}

if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--restart" {
    var reloaded = MealRoutine(defaults: UserDefaults(suiteName: CommandLine.arguments[2])!, calendar: calendar)
    precondition(reloaded.takeIfDue(at: local(7, 8, 59)) == nil, "breakfast repeated after relaunch")
    exit(0)
}

var meals = MealRoutine(defaults: nil, calendar: calendar)
precondition(meals.takeIfDue(at: local(7, 6, 59)) == nil)
precondition(meals.takeIfDue(at: local(7, 7, 0)) == .breakfast)
precondition(meals.takeIfDue(at: local(7, 8, 59)) == nil)
precondition(meals.takeIfDue(at: local(7, 9, 0)) == nil)
precondition(meals.takeIfDue(at: local(7, 11, 59)) == nil)
precondition(meals.takeIfDue(at: local(7, 12, 0)) == .lunch)
precondition(meals.takeIfDue(at: local(7, 12, 59)) == nil)
precondition(meals.takeIfDue(at: local(7, 13, 0)) == nil)
precondition(meals.takeIfDue(at: local(7, 17, 59)) == nil)
precondition(meals.takeIfDue(at: local(7, 18, 0)) == .dinner)
precondition(meals.takeIfDue(at: local(7, 19, 59)) == nil)
precondition(meals.takeIfDue(at: local(7, 20, 0)) == nil)
precondition(meals.takeIfDue(at: local(7, 12, 15)) == nil, "clock rollback repeated lunch")
precondition(meals.takeIfDue(at: local(8, 8, 59)) == .breakfast)

// While the pet was busy no meal was claimed. A later idle heartbeat may
// still claim within the active window, or skip it entirely if already past.
var busy = MealRoutine(defaults: nil, calendar: calendar)
precondition(busy.takeIfDue(at: local(7, 9, 3)) == nil)
precondition(busy.takeIfDue(at: local(7, 12, 59)) == .lunch)
precondition(busy.takeIfDue(at: local(7, 19, 59)) == .dinner)

do {
    let suite = "org.localresearch.dafeiyu.meal-test." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }
    var first = MealRoutine(defaults: defaults, calendar: calendar)
    precondition(first.takeIfDue(at: local(7, 7, 5)) == .breakfast)
    precondition(defaults.synchronize())
    let child = Process()
    child.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    child.arguments = ["--restart", suite]
    try child.run()
    child.waitUntilExit()
    precondition(child.terminationStatus == 0)
    let stored = defaults.persistentDomain(forName: suite)!
    precondition(stored.count == 1 && stored.values.first as? Int == 2026120707)
}

precondition(BubblePokeResult.draw(roll: 0, lineIndex: 2) == .wake)
var dreamLines = Set<String>()
for roll in [1, 2] {
    for index in 0..<3 {
        guard case .sleepTalk(let words) = BubblePokeResult.draw(roll: roll, lineIndex: index) else {
            preconditionFailure("unexpected wake")
        }
        precondition(!words.isEmpty)
        dreamLines.insert(words)
    }
}
precondition(dreamLines.count == 3)
print("PASS: three local windows, idle retry, skipped meals, restart, clock rollback, memory isolation and both bubble outcomes")
