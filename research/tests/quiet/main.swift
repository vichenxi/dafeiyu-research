import Foundation

let suite = "org.localresearch.dafeiyu.attention-test." + UUID().uuidString
let store = UserDefaults(suiteName:suite)!
defer { store.removePersistentDomain(forName:suite) }
let start = Date(timeIntervalSince1970:1_800_000_000)
func t(_ seconds:Int) -> Date { start.addingTimeInterval(Double(seconds)) }
var behavior = QuietHours(store:store,now:start)
let invitations = PlayInvitation(defaults:store,now:start)
precondition(!behavior.active(at:start) && !behavior.bottomOnly && behavior.remarkMinutes == 30)
precondition(behavior.canShare(at:start) && invitations.minutes == 120)
behavior.shared(at:start)
precondition(!behavior.canShare(at:t(1799)) && behavior.canShare(at:t(1800)))
behavior.setFocus(true,until:t(3600))
behavior.setBottomOnly(true)
behavior = QuietHours(store:store,now:t(1900))
precondition(behavior.active(at:t(3599)) && !behavior.canShare(at:t(3599)))
precondition(!behavior.active(at:t(3600)) && behavior.canShare(at:t(3600)))
behavior.setFocus(true)
precondition(QuietHours(store:store,now:t(9000)).active(at:t(9500)))
behavior.setFocus(false)
behavior.setRemarks(0)
precondition(!behavior.canShare(at:t(10000)) && invitations.requestDue(at:t(7200),approached:false,roll:1))
invitations.setMinutes(0,at:t(7202))
precondition(!invitations.pending(at:t(7203)) && !invitations.requestDue(at:t(90000),approached:true,roll:0))
behavior.setRemarks(15)
behavior.shared(at:t(8100))
let later = QuietHours(store:store,now:t(8500))
precondition(later.bottomOnly && !later.canShare(at:t(8999)) && later.canShare(at:t(9000)))
precondition(!PlayInvitation(defaults:store,now:t(8600)).isEnabled)
invitations.setMinutes(60,at:t(9000))
precondition(!invitations.requestDue(at:t(11699),approached:true,roll:0))
precondition(invitations.requestDue(at:t(11700),approached:true,roll:0))
invitations.setMinutes(240,at:t(12000))
let next = PlayInvitation(defaults:store,now:t(14000))
precondition(!next.requestDue(at:t(26399),approached:false,roll:0))
precondition(next.requestDue(at:t(26400),approached:false,roll:1))
for (style,seconds) in [("neutral",240),("exuberant",240),("docile",360),("hostile",480),("sleepy",600)] {
    precondition(QuietHours.rest(seconds:240,style:style) == Double(seconds))
}
print("PASS: focus expiry and persistence, independent frequencies, disabled invites, no catch-up, affective rest")
