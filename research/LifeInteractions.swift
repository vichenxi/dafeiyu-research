import Foundation

extension LifeDecision {
    init?(record: [String:String]) {
        guard let state = record["activity"], let thought = record["thought"], let action = record["action"],
              let emotion = record["emotion"], let raw = record["strength"], let strength = Double(raw),
              let clip = record["clip"], Self.emotions.contains(emotion),
              (0...1).contains(strength), Self.clips[clip] != nil || Persona.isBehaviorClip(clip) || clip == "stroll_run" else { return nil }
        self.init(state:state,thought:thought,action:action,emotion:emotion,strength:strength,clip:clip)
    }
}

enum LifeInteractions {
    static let labels = ["head_pat":"摸头", "poke":"轻戳", "tail":"碰尾巴", "drag":"拖动大肥鱼",
                         "feed":"喂点心", "sleep":"哄睡", "chat":"聊了一句", "anger":"连续摸头引起抗议",
                         "irritation":"连续轻戳引起烦躁", "fear":"连续拖动受到惊吓", "disappointment":"追逐结束时没追到饭碗",
                         "declined_play":"邀玩被明确婉拒", "ignored_play":"发出邀约后被拖走", "unanswered_play":"邀约未收到回应",
                         "circle_play":"一起转圈飞行", "corner_pull":"被拉到角落", "drag_excitement":"被拖动时兴奋", "drag_distress":"被拖动时不舒服",
                         "playStarted":"邀她玩饭碗", "riceMoved":"拖动饭碗", "riceReached":"追到饭碗",
                         "sleepBubblePopped":"戳破睡眠泡泡"]

    static func key(_ kind: Journal.Kind, detail: [String:String]) -> String? {
        switch kind {
        case .touch: return detail["region"].flatMap { ["head_pat","poke","tail"].contains($0) ? $0 : nil }
        case .behaviorTriggered:
            let reason = detail["reason"] ?? ""
            switch reason {
            case "declined_play","ignored_play","unanswered_play","drag_excitement","drag_distress": return reason
            default: break
            }
            return ["head_streak":"anger", "repeat_poke":"irritation", "repeat_drag":"fear",
                    "missed_rice":"disappointment"][reason]
        case .dragRelease:
            guard let gesture = detail["gesture"], ["circle_play","corner_pull"].contains(gesture) else { return nil }
            return gesture
        case .chatSent: return "chat"
        case .drag, .feed, .sleep, .playStarted, .riceMoved, .riceReached, .sleepBubblePopped: return kind.rawValue
        default: return nil
        }
    }

    static func summary(_ counts: [String:Int]) -> String {
        let items = counts.keys.sorted().compactMap { key in labels[key].map { $0 + " × " + String(counts[key]!) } }
        return items.isEmpty ? "这段时间没有新的互动" : items.joined(separator:"、")
    }

    static func localDecision(activity: LifeActivity, feeling: String, cues: [String:Int], playing: Bool, currentClip: String, valence: Double = 0) -> LifeDecision {
        func moment(_ state: String, _ thought: String, _ action: String, _ emotion: String, _ clip: String,
                    strength: Double = 0.28) -> LifeDecision {
            LifeDecision(state:state,thought:thought,action:action,emotion:emotion,strength:strength,clip:clip)
        }
        if playing {
            if currentClip == "stroll_run" {
                return moment("正追着被拖远的饭碗","盯住碗沿，再跑几步就够得着了！","保持小跑，朝着饭碗追过去。","hope","stroll_run")
            }
            return moment("守着饭碗等下一轮","这次我可要盯紧碗沿。","晃晃尾巴，等饭碗再挪动。","hope","tail")
        }
        switch currentClip {
        case "blanket_sleep": return moment("盖着被子睡觉","再让我梦一会儿……","闭着眼睛缩在被子里，鼻尖的泡泡一起一伏。","drowsiness",currentClip)
        case "meal_rice": return moment("捧着电饭煲吃饭","锅底那一口也要舀干净。","掀开锅盖，用勺子舀一大口饭。","satisfaction",currentClip)
        case "sleepy": return moment("困得直揉眼睛","眼皮好重呀。","闭上眼，抬手轻轻揉一揉。","drowsiness",currentClip)
        case "yawn": return moment("打了个大哈欠","刚才揉了眼睛，还是想睡。","张大嘴巴，慢慢打个哈欠。","drowsiness",currentClip)
        case "angry" where feeling == "irritation":
            return moment("烦得嘟起了嘴","让我清静一会儿嘛。","叉着腰，撅了撅嘴。","irritation",currentClip)
        case "angry": return moment("正叉着腰闹脾气","哼，我还气着呢。","俯下身，叉腰嘟嘴。","anger",currentClip)
        default: break
        }
        if cues["circle_play",default:0] > 0, cues["corner_pull",default:0] == 0, valence >= 0 {
            return moment("刚转完圈","刚才飞起来了，尾巴还想再晃一下。","落稳后轻轻晃一晃尾巴。","joy","tail")
        }
        let negativeFeelings = ["anger","fear","irritation","disappointment"]
        func has(_ cue: String) -> Bool { cues[cue,default:0] > 0 }
        let activeFeeling: String?
        if negativeFeelings.contains(feeling) { activeFeeling = feeling }
        else if valence > 0 { activeFeeling = nil }
        else if has("drag_distress") { activeFeeling = "irritation" }
        else if has("declined_play") || has("ignored_play") || has("unanswered_play") { activeFeeling = "disappointment" }
        else { activeFeeling = negativeFeelings.first(where:has) }
        if has("drag_distress"), let emotion = activeFeeling {
            return moment("落稳后歇一会儿","刚刚被拖动时有点难受，先停一停吧。","在原地站稳，安静地歇一会儿。",emotion,"idle")
        }
        switch activeFeeling {
        case "anger":
            return moment("自己安静一会儿","我还有点气，想自己待一会儿。","收住尾巴，在原地站一会儿。","anger","idle")
        case "fear":
            return moment("定一定神","心还怦怦跳，等我看看四周。","轻轻转过头，朝左右张望。","fear","look_around")
        case "irritation":
            return moment("想清静片刻","我这会儿有点烦，先让我静一静嘛。","停在原地，安静地站一会儿。","irritation","idle")
        case "disappointment":
            if has("declined_play") {
                return moment("收回邀玩的小手","这次先不玩呀。那我歇会儿，等下再找点别的玩。","放慢动作，在原地待一会儿。","disappointment","idle")
            }
            if has("ignored_play") {
                return moment("在新位置站稳","刚想一起玩，就被挪到这儿了。我先站稳。","停在新位置，左右看一看。","disappointment","look_around")
            }
            if has("unanswered_play") {
                return moment("等了一会儿，自己找点事做","好像还没等到回应。我先晃会儿尾巴吧。","慢慢地摇了摇尾巴。","disappointment","tail",strength:0.12)
            }
            let thought = cues["disappointment",default:0] > 0 ? "没追上那碗饭……我也有跑得慢的时候嘛。" : "有点提不起劲，先歇一会儿。"
            return moment("有些失落",thought,"站定后慢慢摇一摇尾巴。","disappointment","tail")
        default: break
        }
        if has("drag_excitement") {
            return moment("还在回味刚才被带着移动的感觉","刚才那一下好过瘾！尾巴都想跟着晃呀。","开心地弯起眼睛，笑了一下。","joy","click_happy")
        }
        if cues["riceReached"] != nil {
            return moment("回味刚才追饭碗的游戏","刚刚那一碗，我可是凭本事追上的！","弯起眼睛，开心地笑一下。","joy","click_happy")
        }
        if cues["feed"] != nil {
            return moment("吃过点心，歇一歇","那一口还挺香，值得我哼两句。","眯起眼睛，轻轻哼一段小调。","satisfaction","hum")
        }
        if valence < -0.2 && activity != .dreaming {
            return moment("稍微缓一缓","这会儿兴致不高，舒展一下身子吧。","抬起手，慢慢伸一个懒腰。","relief","idle_stretch")
        }
        switch activity {
        case .reading: return moment("读《潮汐邮局》","想翻开书，看看下一页。","捧起小书，轻轻翻页。","hope","reading",strength:0.19)
        case .gaming: return moment("想玩接星星","再练习一局接星星吧。","拿起掌机，按动左右键。","hope","gaming",strength:0.14)
        case .journaling: return moment("想写随手记","今天想写点什么呢？","翻开本子，握住笔。","relief","journaling",strength:0.17)
        case .dreaming: return moment("打盹做梦","梦里的饭团怎么长出尾巴了……","闭上眼睛，把身子缩起来小憩。","drowsiness","nap")
        case .exploring: return moment("四处张望","换个方向看看，会遇见什么呢？","转过头，向左右各看一眼。","joy","look_around")
        case .resting: return moment("松松肩膀","游累了，先把腰伸直。","抬起手，慢慢伸一个懒腰。","relief","idle_stretch")
        case .anticipating: return moment("给自己挑一首小曲","下一句该怎么哼来着？","轻轻摇晃身子，哼起小调。","hope","hum")
        }
    }
}
