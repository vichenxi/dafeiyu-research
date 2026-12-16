import Foundation

func readFish(_ path: String) throws -> Persona {
    let bytes = try Data(contentsOf:URL(fileURLWithPath:path))
    let source = try Data(contentsOf:URL(fileURLWithPath:"assets/pet-manifest.json"))
    let manifest = try JSONSerialization.jsonObject(with:source) as! [String:Any]
    let clips = Set((manifest["clips"] as! [String:Any]).keys).union(["stroll_run","stroll_walk"])
    return try Persona(data:bytes,clips:clips)
}

var fish = try readFish("research/persona.json")
precondition(fish.tracksValence && fish.valence == 0)
_ = fish.react(.play,at:100)
let happy = fish.valence
precondition(happy > 0 && Double(fish.appraisal["valence_before"]!) == 0 && Double(fish.appraisal["valence_after"]!) == happy)
let angry = fish.react(.anger,at:100)
precondition(angry.emotion == "anger" && fish.valence < 0 && Double(fish.appraisal["valence_before"]!) == happy)
let unhappy = fish.valence
let half = fish.projected(at:100 + fish.card.moodReturnSeconds).valence
precondition(abs(half - unhappy / 2) < 1e-9 && fish.valence == unhappy)
for _ in 0..<3 { _ = fish.react(.feed,at:101) }
precondition(fish.valence > 0)
fish.reset()
for input in [Persona.Input.irritation,.disappointment,.fear] {
    let reaction = fish.react(input,at:200)
    precondition(reaction.emotion == input.rawValue && fish.valence < 0 && fish.expression.clip == reaction.clip)
    precondition(fish.emotions[input.rawValue,default:0] > 0)
    fish.reset()
}
fish.live(emotion:"fear",strength:1,at:210)
precondition(fish.valence < 0)
for _ in 0..<200 { fish.live(emotion:"anger",strength:1,at:210) }
precondition((-1...1).contains(fish.valence) && fish.valence < -0.999)
for _ in 0..<200 { fish.live(emotion:"joy",strength:1,at:210) }
precondition((-1...1).contains(fish.valence) && fish.valence > 0.999)
let saturated = fish.valence
fish.live(emotion:"fear",strength:.nan,at:210)
fish.live(emotion:"unknown",strength:1,at:210)
precondition(fish.valence == saturated)
fish.reset()
_ = fish.react(.poke,at:300)
precondition(fish.valence == 0 && fish.emotions["surprise",default:0] > 0)
_ = fish.react(.stroll,at:310)
let walking = fish.valence
fish.reset()
_ = fish.react(.play,at:310)
precondition(walking > 0 && walking < fish.valence / 4)

fish.reset()
for t in [100.0, 101.0, 102.0] {
    _ = fish.react(.drag,at:t)
    _ = fish.react(.drop,at:t)
    precondition(fish.dragTrend(at:t) == 0 && fish.valence == 0)
}
for input in [Persona.Input.declinedPlay,.ignoredPlay,.unansweredPlay] {
    fish.reset()
    precondition(fish.react(input,at:150).emotion == "disappointment" && fish.dragTrend(at:150) == -1)
}
precondition(fish.response(for:.unansweredPlay).strength < fish.response(for:.declinedPlay).strength)
fish.reset()
for _ in 0..<4 { _ = fish.react(.feed,at:170) }
_ = fish.react(.unansweredPlay,at:175)
let falling = fish.valence
precondition(falling > 0 && fish.dragTrend(at:175) == -1)  // positive, but falling
let distress = fish.react(.dragDistress,at:180)
precondition(distress.emotion == "disappointment" && distress.clip == "idle" && fish.valence < falling)
_ = fish.react(.stroll,at:460)
_ = fish.react(.dependency,at:470)
precondition(fish.dragTrend(at:475) == -1 && fish.dragTrend(at:476) == 0)
fish.reset()
_ = fish.react(.anger,at:500)
_ = fish.react(.chat,at:501)
let rising = fish.valence
precondition(rising < 0 && fish.dragTrend(at:501) == 1)  // negative, but recovering
let excitement = fish.react(.dragExcitement,at:700)
precondition(excitement.emotion == "joy" && excitement.clip == "click_happy" && fish.valence > rising)
_ = fish.react(.drag,at:801)
_ = fish.react(.drop,at:801)
precondition(fish.dragTrend(at:802) == 0)
fish.live(emotion:"fear",strength:0.8,at:810)
precondition(fish.dragTrend(at:811) == -1)
let stillScared = fish.react(.dragDistress,at:812)
precondition(stillScared.emotion == "fear" && stillScared.clip == "startled")
fish.live(emotion:"joy",strength:0,at:820)
precondition(fish.dragTrend(at:821) == -1)
fish.reset()
precondition(fish.dragTrend(at:821) == 0)

// Old records retain the exact PAD and short-term intensities produced by the earlier card.
var archive = try readFish("research/legacy/persona-2.6.json")
fish.reset()
for (index,input) in [Persona.Input.stroll,.head_pat,.drag,.drop,.play,.anger].enumerated() {
    let t = Double(index) * 17
    _ = archive.react(input,at:t)
    _ = fish.react(input,at:t)
    precondition(archive.pad == fish.pad && archive.emotions == fish.emotions)
    precondition(!archive.tracksValence && archive.appraisal["valence_after"] == nil)
    precondition(archive.dragTrend(at:t) == 0)
}
archive.live(emotion:"disappointment",strength:1,at:400)
precondition(archive.emotions["disappointment"] == nil)
print("PASS: signed mood reversals, bounds, decay, recent interaction direction, drag amplification, declined invitations, LifeTick and legacy ALMA")

// Visual selection observes ALMA, never feeds an appraisal back into it.
let baseline = try readFish("research/persona.json")
precondition(baseline.presenceStyle == "neutral")
for (event, look) in [(Persona.Input.play,"exuberant"),(.anger,"hostile"),(.fear,"anxious"),
                      (.dependency,"dependent"),(.feed,"relaxed"),(.head_pat,"docile"),
                      (.disappointment,"bored"),(.drowsiness,"sleepy"),(.stroll,"neutral")] {
    var instance = baseline
    _ = instance.react(event,at:500)
    let valence = instance.valence
    let classification = instance.presenceStyle
    precondition(classification == look && instance.valence == valence, "Unexpected appearance for \(event): \(classification)")
    precondition(instance.projected(at:500+86400).presenceStyle == "neutral")
}
let extras = try Data(contentsOf:URL(fileURLWithPath:"assets/flight.json"))
let supplemental = try JSONSerialization.jsonObject(with:extras) as! [String:Any]
for key in Persona.moods + ["sleepy"] {
    let clip = supplemental["walk_" + key] as! [String:Any]
    let frames = clip["frames"] as! [String]
    precondition(frames.count == 15 && frames.allSatisfy { FileManager.default.fileExists(atPath:"assets/pet/"+$0) })
}
print("PASS: mood-driven poses, neutral recovery and 9 synchronized gait cycles")
