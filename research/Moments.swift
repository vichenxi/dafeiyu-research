import Foundation

struct Moment: Codable {
    let id, timestamp, title, behavior: String
    let mood, emotion, before, after, thought, speech, source: String?
    let thoughtTimestamp, reviewEmotion, reviewBefore, reviewAfter, reviewMood: String?
    let valenceBefore, valenceAfter, reviewValenceBefore, reviewValenceAfter: Double?
    let sourceIDs: [String]
    var invitationStatus: String? = nil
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
    private static let poses = ["reading":"捧着书翻了一页", "gaming":"捧起掌机玩接星星", "journaling":"握着笔写了几行字", "dizzy":"落地后晕乎乎地晃了晃", "circle_flight":"张开手飞了起来", "meal_rice":"打开电饭煲，用勺子舀饭", "dependency":"抱着手摇了摇尾巴", "angry":"叉着腰嘟起了嘴",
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
            "dragRelease","chatReceived","chatDisplayed","chatFailed","chatCancelled","playInvitationShown","menuOpened"]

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

    /// One stroll may have several legs. Only the last movement event determines
    /// whether a return has actually completed, even when an earlier leg ended.
    private static func strollSummary(_ events: [Event]) -> (String,String) {
        guard let last = events.last(where: { ["walkStarted","walkEnded","walkSkipped","walkInterrupted"].contains($0.kind) })
        else { return ("在桌面散步","她准备出发去散步。") }
        let start = events.last { $0.kind == "walkStarted" }
        let mode = last.data["mode"] ?? start?.data["mode"]
        let route = last.data["route"] ?? start?.data["route"]
        let ended = last.kind == "walkEnded"
        let stopped = last.kind == "walkInterrupted" || last.kind == "walkSkipped"
        if start == nil && !ended {
            return ("在桌面散步","她准备散步，这一趟没迈开步。")
        }
        if mode == "excursion" {
            if route == "return" && ended && last.data["continues"] != "yes" {
                return ("全屏小跑","她在屏幕上跑了一阵，最后回到了屏幕下沿。")
            }
            if stopped { return ("全屏小跑","她在屏幕上跑了一段，途中停了下来。") }
            if route == "return" { return ("全屏小跑","她跑了一阵，正往屏幕下沿跑。") }
            return ("全屏小跑",ended ? "她在屏幕上跑了一段，停下来歇了歇。" : "她迈开步子，在屏幕上跑了起来。")
        }
        if mode == "bottom" {
            if route == "settle" {
                if stopped { return ("走向屏幕下沿","她往屏幕下沿走，途中停了下来。") }
                return ("走向屏幕下沿",ended ? "她走到了屏幕下沿。" : "她正往屏幕下沿走。")
            }
            if route == "bottom" {
                let title = "沿屏幕下沿散步"
                if stopped { return (title,"她沿着屏幕下沿走了一段，途中停了下来。") }
                return (title,ended ? "她沿着屏幕下沿走完了一段路。" : "她正在屏幕下沿散步。")
            }
        }
        // Historical "return" meant an arbitrary anchor, not the bottom of a display.
        if ended { return ("在桌面散步","她在桌面上走完了一段路。") }
        if stopped { return ("在桌面散步","她在桌面走了一段，途中停了下来。") }
        return ("在桌面散步","她迈开步子，在桌面上散起步来。")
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
        var invitationStatus: String?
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
            if accepted {
                invitationStatus = "已回应 · 陪她玩"
                behavior = "你答应了她的陪玩邀请。" + behavior
            }
            if let action = tick?.data["action"] { behavior += "回看这局时，她想做的动作是「" + action + "」。" }
        case "playInvitationReply":
            invitationStatus = "已回应"
            switch root.data["result"] {
            case "declined": title = "婉拒了陪玩邀请"; behavior = "你告诉她这次先不玩。"
            case "later": title = "稍后再玩"; behavior = "你点了「稍后」，她收起了邀请。"
            case "chat": title = "回应邀请，打开聊天"; behavior = "你点了「聊聊」，打开了对话窗口。"
            case "unanswered":
                title = "陪玩邀请未获回应"
                invitationStatus = "超时未回应"
                behavior = root.data["menu_opened"] == "true" ?
                    "你打开过回应菜单，两分钟内没有选定回应。" : "她等了一会儿，这次邀请没有收到答复。"
            case "not_shown":
                title = "陪玩邀请未确认展示"
                invitationStatus = "未确认展示"
                behavior = "这次没有记录到气泡或回应按钮的绘制，未计入超时。"
            case "interrupted":
                title = "陪玩邀请中断"
                invitationStatus = "中断"
                let causes = ["sleep":"屏幕或电脑休眠了","hidden":"你收起了大肥鱼","nap":"你让她去打盹",
                              "quit":"应用退出了","focus":"自动邀玩已暂停","pause":"试记暂停了",
                              "touch":"你碰了碰她","feed":"你给她喂了点心","unfinished_flight":"选择了带她飞，但没有完成转圈",
                              "unavailable":"回应入口不可用"]
                behavior = (causes[root.data["reason"] ?? ""] ?? "其他活动打断了这次等待") + "，未计入超时。"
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
            (title,behavior) = strollSummary(events)
        case "drag","dragRelease":
            title = "挪个位置"
            behavior = kinds.contains("dragRelease") ? "你拖动她，然后松开了手。" : "你伸手拖动了她。"
            let release = events.last { $0.kind == "dragRelease" }?.data
            if release?["invitation"] == "accepted" { invitationStatus = "已回应 · 转圈飞行" }
            if release?["invitation"] == "moved_away" { invitationStatus = "邀约后移开" }
            let corner = release?["gesture"] == "corner_pull"
            if release?["gesture"] == "cancelled" {
                title = "取消拿起"
                behavior = "她回到了被拿起前的位置。"
            } else if release?["gesture"] == "circle_play" {
                title = "一起转圈飞行"
                let laps = Int(release?["circles"] ?? "") ?? 1
                behavior = "你带她转了 " + String(max(1,laps)) + " 圈，松手让她落地。"
            } else if corner {
                title = "被拉到角落"
                behavior = "你把她拉到了屏幕角落。"
            }
            if let trigger = events.last(where: { $0.kind == "behaviorTriggered" }) {
                switch trigger.data["reason"] {
                case "ignored_play" where corner:
                    title = "邀约后被拉到角落"
                    behavior = "她刚发出邀约，你把她拉到了屏幕角落。"
                case "ignored_play": title = "邀约后被挪开"; behavior = "她刚邀请你一起玩，你把她拖到了别处。"
                case "drag_excitement" where !corner: title = "越玩越起劲"
                case "drag_distress" where !corner: title = "被挪动时有点难受"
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
                let marker = events.first { $0.kind == "playInvitationShown" }
                let shown = marker != nil || speech != nil
                title = shown ? "邀请你陪她玩" : "准备发出陪玩邀请"
                invitationStatus = shown ? (marker?.data["surface"] == "badge" ? "已展示回应按钮" : "已展示气泡") : "未确认展示"
                if kinds.contains("menuOpened") { invitationStatus = "已打开回应菜单" }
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
                      sourceIDs:events.map(\.id),invitationStatus:invitationStatus)
    }
}
