import Foundation

struct Moment: Codable {
    let id, timestamp, title, behavior: String
    let mood, emotion, before, after, thought, speech, source: String?
    let thoughtTimestamp, reviewEmotion, reviewBefore, reviewAfter, reviewMood: String?
    let valenceBefore, valenceAfter, reviewValenceBefore, reviewValenceAfter: Double?
    let sourceIDs: [String]
}

/// A read-only view of actions. Parent IDs are the only way to join independent interactions.
enum MomentProjector {
    private struct Event {
        let id, parent, session, participant, time, kind, clip: String
        let seq: Int
        let data: [String:String]

        init?(_ row: [String:String]) {
            guard let id = row["event_id"], !id.isEmpty, let kind = row["event_type"], let time = row["timestamp"] else { return nil }
            self.id = id; self.kind = kind; self.time = time
            seq = Int(row["sequence_no"] ?? "") ?? 0
            parent = row["parent_event_id"] ?? ""
            session = row["session_id"] ?? ""
            participant = row["participant_id"] ?? ""
            clip = row["agent_state_after"] ?? ""
            if let raw = row["event_payload"], raw != "{}" {
                data = (try? JSONDecoder().decode([String:String].self,from:Data(raw.utf8))) ?? [:]
            } else { data = [:] }
        }
    }

    private static let feelings = ["joy":"喜悦","hope":"期待","liking":"喜爱","surprise":"惊讶","satisfaction":"满足","relief":"释然",
                                   "dependency":"依赖","anger":"生气","irritation":"烦躁","disappointment":"失落","fear":"害怕","drowsiness":"困意","welcome":"重逢的欢喜"]
    private static let moods = ["relaxed":"舒展","exuberant":"雀跃","docile":"温顺","dependent":"依恋",
                                "bored":"沉闷","anxious":"不安","hostile":"愠怒","disdainful":"冷淡"]
    private static let legacyActivities = ["dreaming":"做梦","exploring":"四处张望","resting":"歇一会儿","anticipating":"惦记下一件小事"]
    private static let poses = ["meal_rice":"打开电饭煲，用勺子舀饭", "dependency":"抱着手摇了摇尾巴", "angry":"叉着腰嘟起了嘴",
                                "sleepy":"闭着眼揉了揉眼睛", "yawn":"打了个哈欠", "blanket_sleep":"钻进小被子睡觉",
                                "welcome":"伸开双手迎了上来", "eat_token":"吃了一口点心", "idle_stretch":"伸了个懒腰",
                                "hum":"哼起了小曲", "look_around":"向左右张望", "nap":"闭上眼打盹", "click_happy":"开心地晃了晃",
                                "tail":"摇了摇尾巴", "startled":"吓得抖了一下"]
    private static let anchors: Set<String> = ["playStarted","playInvitationReply","lifeTick","touch","feed","sleep","drag","stroll","sleepBubblePopped",
                                                "chatSent","diaryWritten","shown","hidden","displayWake"]
    private static let invitationReasons: Set<String> = ["pet_approached_pointer","invitation_due"]
    private static let outcomes: Set<String> = ["riceMoved","chaseStarted","riceReached","playEnded","personaDecision","expression",
            "behaviorTriggered","walkStarted","walkEnded","walkSkipped","walkInterrupted","animationStarted","animationContinued",
            "animationDrawn","animationEnded","idleReturned","bubbleRequested","bubbleDrawn","dreamTalkDisplayed","mealFinished",
            "dragRelease","chatReceived","chatDisplayed","chatFailed","chatCancelled"]

    static var eventKinds: [String] { anchors.union(outcomes).sorted() }

    static func project(_ rows: [[String:String]], onDay: ((String)->Bool)? = nil) -> [Moment] {
        var owner: [String:Int] = [:]
        var groups: [[Event]] = []
        var endedGames: [String:Int] = [:]
        let events = rows.compactMap(Event.init).sorted { $0.seq < $1.seq }
        var origins: [String:(String,String)] = [:]

        for event in events {
            guard anchors.contains(event.kind) || outcomes.contains(event.kind), origins[event.id] == nil else { continue }
            origins[event.id] = (event.participant,event.session)
            let inherited: Int?
            if let p = origins[event.parent], p.0 == event.participant, p.1 == event.session {
                inherited = owner[event.parent]
            } else { inherited = nil }

            var group = inherited
            if event.kind == "lifeTick",
               let ref = event.data["reference_event"], let game = endedGames[ref],
               groups[game][0].participant == event.participant,
               !(onDay?(event.time) == true && onDay?(groups[game][0].time) == false) {
                group = game
            } else if anchors.contains(event.kind) {
                group = nil
            }
            if event.kind == "behaviorTriggered", let old = group,
               invitationReasons.contains(event.data["reason"] ?? "") ||
               !["touch","sleep","sleepBubblePopped","displayWake","playStarted","playInvitationReply","drag","dragRelease"].contains(groups[old][0].kind) {
                group = nil
            }
            if group == nil {
                guard anchors.contains(event.kind) || ["behaviorTriggered","expression","personaDecision","dragRelease","mealFinished","dreamTalkDisplayed","walkEnded","riceReached"].contains(event.kind) else { continue }
                group = groups.count
                groups.append([])
            }
            guard let index = group else { continue }
            owner[event.id] = index
            groups[index].append(event)
            if event.kind == "playEnded", groups[index][0].kind == "playStarted" { endedGames[event.id] = index }
        }
        return groups.reversed().compactMap(makeMoment)
    }

    private static func readableStrength(_ raw: String?) -> String? {
        guard let raw, let value = Double(raw), value.isFinite, (0...1).contains(value) else { return nil }
        return String(format:"%.3f", locale:Locale(identifier:"en_US_POSIX"),value)
    }
    private static func recordedValence(_ raw: String?) -> Double? {
        guard let raw, let value = Double(raw), value.isFinite, (-1...1).contains(value) else { return nil }
        return value
    }

    private static func makeMoment(_ events: [Event]) -> Moment? {
        guard let root = events.first else { return nil }
        let kinds = Set(events.map(\.kind))
        let drawings = events.filter { $0.kind == "animationDrawn" }.map(\.clip)
        let displayedPose = drawings.compactMap { poses[$0] }.first
        let decision = events.last { $0.kind == "personaDecision" }
        let tick = events.last { $0.kind == "lifeTick" }
        let game = root.kind == "playStarted"
        // A later reflection supplies a thought, while the game still shows how catching the bowl felt.
        let remembered = game ? events.last {
            $0.kind == "personaDecision" && ["play","disappointment"].contains($0.data["input"] ?? "")
        } : nil
        let affect = game ? (remembered ?? root).data : (tick ?? decision ?? root).data
        let isTick = !game && tick != nil
        let feeling = affect["emotion"].flatMap { feelings[$0] }
        let mood = (affect["mood_after"] ?? affect["mood"]).flatMap { moods[$0] }
        let before = readableStrength(affect["prior_strength"])
        let after = readableStrength(isTick ? affect["active_strength"] : affect["strength"])
        let source = tick?.data["source"].flatMap { ["model":"模型","local":"本地生活规则","fallback":"本地回退"][$0] }
        let review = game ? tick?.data : nil
        let thought = tick?.data["thought"].flatMap { $0.isEmpty ? nil : $0 }
        let lineRequests = Dictionary(uniqueKeysWithValues:events.filter { $0.kind == "bubbleRequested" }.compactMap { e in
            e.data["line"].map { (e.id,$0) }
        })
        let lines = events.filter { $0.kind == "bubbleDrawn" }.compactMap { lineRequests[$0.parent] }
        let speech = lines.isEmpty ? nil : lines.joined(separator:"\n")
        var title: String
        var behavior: String
        switch root.kind {
        case "playStarted":
            title = "一起追饭碗"
            let accepted = root.data["invitation"] == "accepted"
            let moves = events.filter { $0.kind == "riceMoved" }.count
            let chases = events.filter { $0.kind == "chaseStarted" }.count
            let catches = events.filter { $0.kind == "riceReached" }.count
            if moves > 0 {
                behavior = "你拖动了 \(moves) 次饭碗"
                if chases > 0 { behavior += "，她起跑追了 \(chases) 次" }
                if catches > 0 { behavior += "，追到了 \(catches) 次" }
                else if chases > 0 && kinds.contains("playEnded") { behavior += "，结束时还没有追到" }
                behavior += "。"
            } else { behavior = accepted ? "桌面上出现了一碗饭。" : "你喊她一起玩，桌面上出现了一碗饭。" }
            if accepted { behavior = "你答应了她的陪玩邀请。" + behavior }
            if let action = tick?.data["action"] { behavior += "回看这局时，她想做的动作是「" + action + "」。" }
        case "playInvitationReply":
            switch root.data["result"] {
            case "declined": title = "婉拒了陪玩邀请"; behavior = "你告诉她这次先不玩。"
            case "unanswered": title = "陪玩邀请未获回应"; behavior = "她等了一会儿，这次邀请没有收到答复。"
            default: return nil
            }
        case "lifeTick":
            let activity = root.data["activity"] ?? ""
            title = legacyActivities[activity] ?? (activity.isEmpty ? "大肥鱼的生活节拍" : activity)
            if let action = root.data["action"], !action.isEmpty {
                let shown = root.data["clip"].map(drawings.contains) == true || root.data["presentation"] == "已在桌面绘制动作首帧"
                behavior = shown ? action : "她想做的动作是「" + action + "」。"
            } else { behavior = legacyActivities[activity].map { "这会儿她在" + $0 + "。" } ?? "她更新了自己的生活状态。" }
        case "touch":
            (title,behavior) = ["head_pat":("摸摸头","你摸了摸大肥鱼的头。"),"tail":("碰了碰尾巴","你碰了碰她的尾巴。"),
                                "poke":("轻轻戳她","你轻轻戳了她一下。")][root.data["region"] ?? ""] ?? ("碰了碰大肥鱼","你碰了她一下。")
        case "stroll", "walkEnded":
            title = "在桌面散步"
            if kinds.contains("walkEnded") { behavior = "她在桌面上走完了一段路。" }
            else if kinds.contains("walkInterrupted") { behavior = "她在桌面走了一段，途中停了下来。" }
            else if kinds.contains("walkStarted") { behavior = "她迈开步子，在桌面上散起步来。" }
            else if kinds.contains("walkSkipped") { behavior = "她准备散步，这一趟没迈开步。" }
            else { behavior = "她准备出发去散步。" }
        case "drag","dragRelease":
            title = "挪个位置"
            behavior = kinds.contains("dragRelease") ? "你拖动她，然后松开了手。" : "你伸手拖动了她。"
            if let trigger = events.last(where: { $0.kind == "behaviorTriggered" }) {
                switch trigger.data["reason"] {
                case "ignored_play": title = "邀约后被挪开"; behavior = "她刚邀请你一起玩，你把她拖到了别处。"
                case "drag_excitement": title = "越玩越起劲"
                case "drag_distress": title = "被挪动时有点难受"
                default: break
                }
                if let clip = decision?.data["clip"], events.contains(where: { $0.kind == "animationDrawn" && $0.seq > trigger.seq && $0.clip == clip }),
                   let pose = poses[clip] { behavior += "她" + pose + "。" }
            }
        case "sleepBubblePopped":
            title = "戳破小鼻泡"
            behavior = "你戳破了她睡觉时吹起的小泡泡。"
            if kinds.contains("dreamTalkDisplayed") { behavior += "她嘟囔了一句梦话。" }
        case "feed": title = "喂一口点心"; behavior = "你给她喂了一口点心。"
        case "sleep": title = "哄她打个盹"; behavior = "你让她休息一会儿。"
        case "displayWake": title = "屏幕亮了"; behavior = "屏幕重新亮了起来。"
        case "shown": title = "回到桌面"; behavior = "你把大肥鱼叫回了桌面。"
        case "hidden": title = "收起大肥鱼"; behavior = "你暂时把她从桌面收了起来。"
        case "chatSent":
            title = "聊了几句"
            if kinds.contains("chatDisplayed") { behavior = "你给她发了一条消息，她的回复出现在聊天窗口。" }
            else if kinds.contains("chatReceived") { behavior = "你给她发了一条消息，她收到了模型的回复。" }
            else if kinds.contains("chatFailed") { behavior = "你发来一条消息，这次回复没有成功。" }
            else if kinds.contains("chatCancelled") { behavior = "你发来一条消息，这次回复已取消。" }
            else { behavior = "你给大肥鱼发了一条消息。" }
        case "diaryWritten":
            title = "写下日记"
            behavior = root.data["diary_day"].flatMap(Int.init).map { "她写下了第 \($0) 天的日记。" } ?? "她写下了一篇日记。"
        case "mealFinished": title = "到了饭点"; behavior = "她从电饭煲里舀了一勺饭，大大地吃了一口。"
        case "dreamTalkDisplayed": title = "梦里嘟囔"; behavior = "她睡着时说了一句梦话。"
        case "riceReached": title = "追到饭碗"; behavior = "她跑到了饭碗旁边。"
        case "expression","behaviorTriggered","personaDecision":
            let clip = root.data["clip"] ?? root.clip
            if root.kind == "behaviorTriggered", let reason = root.data["reason"], invitationReasons.contains(reason) {
                title = "邀请你陪她玩"
                behavior = reason == "pet_approached_pointer" ? "她凑到鼠标旁，想请你陪她玩一会儿。" : "她想请你陪她玩一会儿。"
                if let displayedPose { behavior += "她" + displayedPose + "。" }
            } else if kinds.contains("mealFinished") {
                title = "到了饭点"; behavior = "她打开电饭煲，用勺子大大地吃了一口饭。"
            } else if let displayedPose {
                title = ["dependency":"凑过来撒娇","angry":"闹了点脾气","sleepy":"困意上来了","yawn":"打了个哈欠",
                         "blanket_sleep":"钻进被窝","welcome":"欢迎你回来","meal_rice":"到了饭点"][clip] ?? "大肥鱼的小动作"
                behavior = "她" + displayedPose + "。"
                if clip == "sleepy" && drawings.contains("yawn") { behavior += "接着打了个哈欠。" }
            } else {
                // A pose request alone is not proof it appeared on the desktop.
                guard root.kind != "expression", let description = poses[clip] else { return nil }
                title = "大肥鱼准备动一动"
                behavior = "她准备" + description + "。"
            }
        default: return nil
        }
        if ["touch","sleep","displayWake","sleepBubblePopped"].contains(root.kind), let displayedPose {
            behavior += "她" + displayedPose + "。"
        }
        return Moment(id:root.id,timestamp:root.time,title:title,behavior:behavior,mood:mood,emotion:feeling,before:before,after:after,
                      thought:thought,speech:speech,source:source,thoughtTimestamp:thought == nil ? nil : tick?.time,
                      reviewEmotion:review?["emotion"].flatMap { feelings[$0] },reviewBefore:readableStrength(review?["prior_strength"]),
                      reviewAfter:readableStrength(review?["active_strength"]),reviewMood:review?["mood"].flatMap { moods[$0] },
                      valenceBefore:recordedValence(affect["valence_before"]),valenceAfter:recordedValence(affect["valence_after"]),
                      reviewValenceBefore:recordedValence(review?["valence_before"]),reviewValenceAfter:recordedValence(review?["valence_after"]),
                      sourceIDs:events.map(\.id))
    }
}
