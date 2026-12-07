import Foundation

let start = Date(timeIntervalSince1970: 1_800_000_000)
func at(_ minute: Double, seconds: Double = 0) -> Date {
    start.addingTimeInterval(minute * 60 + seconds)
}

// Check the persisted cycle and the next chance in a fresh process.
let args = CommandLine.arguments
if args.count == 3, args[1] == "--restart" {
    let reloaded = PlayInvitation(defaults:UserDefaults(suiteName:args[2])!,now:at(96))
    precondition(!reloaded.requestDue(at:at(96),approached:true,roll:0), "relaunch reset failed draw")
    precondition(reloaded.requestDue(at:at(100),approached:true,roll:0.19), "relaunch lost existing cycle")
    precondition(UserDefaults(suiteName:args[2])!.synchronize())
    exit(0)
}

let suite = "org.localresearch.dafeiyu.invitation-test." + UUID().uuidString
let defaults = UserDefaults(suiteName:suite)!
defer { defaults.removePersistentDomain(forName:suite) }
let first = PlayInvitation(defaults:defaults,now:start)
precondition(!first.requestDue(at:at(89,seconds:59),approached:true,roll:0), "new install solicited too early")
precondition(!first.requestDue(at:at(90),approached:false,roll:0), "random request without approach")
precondition(!first.requestDue(at:at(90),approached:true,roll:0.20), "draw boundary")
precondition(!first.requestDue(at:at(90,seconds:1),approached:true,roll:0), "draw repeated per frame")
precondition(defaults.synchronize())
let child = Process()
child.executableURL = URL(fileURLWithPath:args[0])
child.arguments = ["--restart",suite]
try child.run()
child.waitUntilExit()
precondition(child.terminationStatus == 0)
let relaunched = PlayInvitation(defaults:UserDefaults(suiteName:suite)!,now:at(101))
precondition(!relaunched.pending(at:at(101)), "old window's prompt restored")
precondition(!relaunched.requestDue(at:at(101),approached:true,roll:0), "success lost on restart")
precondition(!relaunched.requestDue(at:at(189,seconds:59),approached:true,roll:0), "cooldown truncated")
precondition(!relaunched.requestDue(at:at(219,seconds:59),approached:false,roll:0), "early idle fallback")
precondition(relaunched.requestDue(at:at(220),approached:false,roll:1), "deadline requires approach or good roll")
precondition(relaunched.pending(at:at(221,seconds:59)))
precondition(!relaunched.expireIfUnanswered(at:at(221,seconds:59)))
precondition(relaunched.consume(at:at(221,seconds:59)))
precondition(!relaunched.consume(at:at(221,seconds:59)) && !relaunched.expireIfUnanswered(at:at(222)), "duplicate acceptance/refusal")

let isolated = PlayInvitation(defaults:nil,now:start)
precondition(isolated.requestDue(at:at(24*60),approached:false,roll:1), "missed wake/idle window")
precondition(!isolated.requestDue(at:at(24*60),approached:true,roll:0), "backlogged invitation")
precondition(!isolated.pending(at:at(24*60+2)) && !isolated.consume(at:at(24*60+2)), "timeout boundary")
precondition(isolated.expireIfUnanswered(at:at(24*60+2)), "pure pending check swallowed expiry")
precondition(!isolated.expireIfUnanswered(at:at(24*60+2)), "duplicate timeout")
precondition(isolated.requestDue(at:at(26*60),approached:false,roll:1))
isolated.dismiss()
precondition(!isolated.consume(at:at(26*60,seconds:5)) && !isolated.expireIfUnanswered(at:at(26*60+2)), "hidden or dismissed prompt affected mood")
precondition(!isolated.requestDue(at:start,approached:true,roll:0), "clock rollback bypassed cooldown")
print("PASS: 90-minute cooldown, 20% draws spaced 10 minutes, 2-hour fallback, process restart, one-shot response/expiry and dismissal")
