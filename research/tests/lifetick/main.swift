import Foundation

func check(_ condition: Bool, _ reason: String) {
    if !condition { fatalError(reason) }
}

let fields: [String:Any] = [
    "state":"想着晚饭", "thought":"一碗热乎乎的饭该多香呀。", "action":"晃晃尾巴",
    "emotion":"hope", "strength":0.42, "clip":"tail"
]
func envelope(_ object: [String:Any]) throws -> [String:Any] {
    let content = String(decoding:try JSONSerialization.data(withJSONObject:object), as:UTF8.self)
    return ["choices":[["finish_reason":"stop", "message":["role":"assistant", "content":content]]]]
}

let decision = try LifeDecision.parse(envelope(fields))
check(decision.clip == "tail" && decision.strength == 0.42, "structured result")
let persisted = try JSONDecoder().decode(LifeDecision.self, from:JSONEncoder().encode(decision))
check(persisted == decision, "persisted state roundtrip")
for (field, invalid) in [
    ("state", " "), ("thought", String(repeating:"鱼", count:121)), ("action", "动作\n另一行"),
    ("clip", "stroll_run"), ("emotion", "made-up"), ("strength", true), ("strength", 1.01),
    ("strength", "0.4"), ("strength", -0.4), ("command", "extra")
] as [(String, Any)] {
    var broken = fields
    broken[field] = invalid
    check((try? LifeDecision.parse(envelope(broken))) == nil, "accepted invalid \(field)")
}
check((try? LifeDecision.parse(envelope(fields.filter { $0.key != "thought" }))) == nil, "accepted missing thought")
let encoded = String(decoding:try JSONEncoder().encode(decision), as:UTF8.self)
for metadata in [
    ["function_call":NSNull(),"tool_calls":NSNull()],
    ["tool_calls":[],"server_tool_calls":[]]
] as [[String:Any]] {
    var message: [String:Any] = ["role":"assistant", "content":" \n" + encoded + "\n "]
    message.merge(metadata) { old,_ in old }
    let result = try LifeDecision.parse(["choices":[["message":message,"finish_reason":"stop"]]])
    check(result == decision, "compatible optional metadata rejected")
}
for (message, finish) in [
    (["role":"assistant","content":encoded,"tool_calls":[["type":"function"]]], "stop"),
    (["role":"assistant","content":encoded,"server_tool_calls":[["type":"function"]]], "stop"),
    (["role":"assistant","content":encoded,"function_call":["name":"anything"]], "stop"),
    (["role":"assistant","content":encoded], "length"),
    (["role":"user","content":encoded], "stop")
] as [([String:Any], String)] {
    check((try? LifeDecision.parse(["choices":[["message":message,"finish_reason":finish]]])) == nil, "accepted invalid choice")
}

let card = try Data(contentsOf:URL(fileURLWithPath:"research/persona.json"))
let manifest = try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:"assets/pet-manifest.json"))) as! [String:Any]
let extraClips = try JSONSerialization.jsonObject(with:Data(contentsOf:URL(fileURLWithPath:"assets/hobbies.json"))) as! [String:Any]
let assets = (manifest["clips"] as! [String:Any]).merging(extraClips) { _,new in new }
check(Set(assets.keys).isSuperset(of:LifeDecision.clips.keys), "unknown life animation")
var fish = try Persona(data:card, clips:Set(assets.keys).union(["stroll_run","stroll_walk"]))
_ = fish.react(.head_pat, at:1)
let snapshot = fish.projected(at:45)
let context = LifeTickContext(persona:snapshot, previous:decision, hour:12,
                              interactions:["head_pat":1, "riceReached":115, "not-for-model":1, "chat":0],
                              currentClip:"not-for-model", playing:true)
let messages = try context.messages()
check(messages.count == 2 && messages.first?["content"]?.hasPrefix("[fish-life-tick-v5]") == true, "wrong prompt version")
let example = messages[0]["content"]!.components(separatedBy:"\n").last!
check((try? JSONDecoder().decode(LifeDecision.self,from:Data(example.utf8))) != nil, "prompt lacks a usable JSON example")
for gesture in ["circle_play","corner_pull"] {
    check(LifeTickContext.interactionKinds.contains(gesture) && messages[0]["content"]!.contains(gesture),
          "missing gesture from life request vocabulary")
}
let input = messages[1]["content"]!
let json = try JSONSerialization.jsonObject(with:Data(input.utf8)) as! [String:Any]
check(!input.contains("not-for-model") && json["currentClip"] as? String == "unknown" && json["playing"] as? Bool == true,
      "raw event or unrecognized animation in prompt")
check(json["interactions"] as? [String:Int] == ["head_pat":1,"riceReached":99], "interaction aggregation")
check((json["previous"] as? [String:Any])?["thought"] as? String == decision.thought, "missing previous state")
check(json["personality"] as? String == fish.card.description && json["mood"] as? String == snapshot.mood, "missing personality/mood")
check((json["emotions"] as? [String:Double])?["liking"] == snapshot.emotions["liking"] && snapshot.emotions["liking"]! < fish.emotions["liking"]!,
      "missing decayed emotion")
check((json["pad"] as? [String:Double])?["arousal"] == snapshot.pad.y, "missing projected PAD")
check(snapshot.valence > 0 && json["valence"] as? Double == snapshot.valence, "positive mood missing from model input")

for feeling in ["irritation","disappointment","fear","anger"] {
    var response = fields
    response["emotion"] = feeling
    let negative = try LifeDecision.parse(envelope(response))
    var affected = fish
    affected.reset()
    affected.live(emotion:negative.emotion,strength:negative.strength,at:100)
    let turn = LifeTickContext(persona:affected,previous:negative,hour:18,interactions:[feeling:1])
    let payload = try JSONSerialization.jsonObject(with:JSONEncoder().encode(turn)) as! [String:Any]
    check(affected.valence < 0 && payload["valence"] as? Double == affected.valence, "negative mood lost: " + feeling)
    check((payload["emotions"] as? [String:Double])?[feeling] ?? 0 > 0, "negative emotion magnitude lost: " + feeling)
    check((payload["interactions"] as? [String:Int])?[feeling] == 1, "negative cue lost: " + feeling)
}
let legacyData = try Data(contentsOf:URL(fileURLWithPath:"research/legacy/persona-2.6.json"))
let legacy = try Persona(data:legacyData,clips:Set(assets.keys).union(["stroll_run","stroll_walk"]))
let oldReview = LifeTickContext(persona:legacy,previous:decision,hour:19,interactions:["riceReached":1],reviewedPlay:true)
let oldInput = try JSONSerialization.jsonObject(with:JSONEncoder().encode(oldReview)) as! [String:Any]
check(oldInput["valence"] == nil, "legacy play was assigned a signed mood")
for (reason, feeling) in [("repeat_poke","irritation"),("repeat_drag","fear"),("missed_rice","disappointment")] {
    let kind = LifeInteractions.key(.behaviorTriggered,detail:["reason":reason])
    check(kind == feeling, "negative interaction classification")
    let moment = LifeInteractions.localDecision(activity:.exploring,feeling:"docile",cues:[feeling:1],playing:false,currentClip:"idle",valence:-0.5)
    check(moment.emotion == feeling && LifeDecision.clips[moment.clip] != nil && !moment.thought.isEmpty, "missing offline expression")
}
let withoutCause = LifeInteractions.localDecision(activity:.resting,feeling:"disappointment",cues:[:],playing:false,currentClip:"idle",valence:-0.5)
check(!withoutCause.thought.contains("碗"), "disappointment invented a missed game")
for (reason, emotion) in [("declined_play","disappointment"),("ignored_play","disappointment"),
                          ("unanswered_play","disappointment"),("drag_distress","irritation"),("drag_excitement","joy")] {
    let cue = LifeInteractions.key(.behaviorTriggered,detail:["reason":reason])
    check(cue == reason && LifeTickContext.interactionKinds.contains(reason), "missing interaction in model input")
    let moment = LifeInteractions.localDecision(activity:.resting,feeling:"docile",cues:[reason:1],playing:false,currentClip:"idle",valence:0)
    check(moment.emotion == emotion && !moment.thought.contains("碗"), "incorrect context for new interaction")
    check(LifeInteractions.summary([reason:1]).contains(LifeInteractions.labels[reason]!), "cue missing from journal text")
    if reason == "unanswered_play" {
        check(moment.thought.contains("没等到回应") && moment.strength < 0.2, "timeout misrepresented as rejection")
    }
}
let distressed = LifeInteractions.localDecision(activity:.resting,feeling:"fear",cues:["drag_excitement":1,"drag_distress":1],playing:false,currentClip:"idle",valence:-0.3)
check(distressed.emotion == "fear", "drag overrode current negative feeling")
let asleep = LifeInteractions.localDecision(activity:.dreaming,feeling:"fear",cues:["fear":1],playing:false,currentClip:"blanket_sleep",valence:-0.5)
check(asleep.clip == "blanket_sleep", "mood interrupted the active bedtime routine")
print("PASS: strict LifeTick output, contextual input, signed mood, negative emotions, legacy review, interaction privacy and gesture vocabulary")
