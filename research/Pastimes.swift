import Foundation

/// A session-only shelf. It contains no user text, paths, account or tracking IDs.
/// Plan before drawing, commit only on an actual first frame so an interrupted
/// animation never turns a page, awards points, starts a lookup or makes a note.
struct Pastimes {
    enum Kind: String, CaseIterable {
        case reading, gaming, journaling, knowledge
        var clip: String { self == .knowledge ? "reading" : rawValue }
        var label: String {
            switch self {
            case .reading: return "读一页《潮汐邮局》"
            case .gaming: return "自己玩一局接星星"
            case .journaling: return "写一则随手记"
            case .knowledge: return "查个小知识"
            }
        }
    }

    struct Turn {
        let kind: Kind
        let decision: LifeDecision
        let line: String
        let content: String
        var score: Int?
        var topic: String?
    }

    private static let pages: [(String,String)] = [
        ("退潮时，礁石上露出一个蓝邮筒。小鲸鱼打开它，里面只有一张湿漉漉的邮票。","退潮了，邮筒才露出脑袋。"),
        ("邮票上画着一扇窗，窗里亮着灯。她凑近去听，有人在里面轻轻敲了三下。","咦，邮票里面有人敲窗。"),
        ("她也敲了三下。一封小得要用两根手指捏住的信，从窗缝里滑了出来。","我想给小鲸鱼借个放大镜。"),
        ("收件人写着「第一朵知道天亮的浪花」。小鲸鱼决定，今晚先不睡了。","哪朵浪花会最先醒呢？"),
        ("天快亮时，她还是睡着了。一朵小浪花拍了拍她的尾巴，问她是不是邮差。","邮差睡过头啦。"),
        ("信里只有半张日出。浪花把它贴在海面上，太阳把另一半补齐了。","原来日出也能寄一半呀。"),
        ("小鲸鱼收到一张回执。她把它折成纸船，船底写着明天潮水会来的时间。","回信折成了小船。"),
        ("涨潮前，她把纸船放进蓝邮筒。远处另一片海，一扇小窗刚刚亮起。","故事读完了，我想再看一遍。")
    ]

    private(set) var page = 0
    private(set) var rounds = 0
    private(set) var best = 0
    private(set) var lastScore: Int?
    private(set) var notes: [String] = []
    private var lastSubject: Kind?
    private var noteIndex = 0
    var snapshot: [String:Any] {
        ["page":page,"pages":Self.pages.count,"passage":page == 0 ? "" : Self.pages[page-1].0,
         "rounds":rounds,"best":best,"score":lastScore ?? 0,"notes":notes]
    }

    static func mayLookUp(enabled: Bool, now: Date, last: Date?) -> Bool {
        enabled && (last.map { now.timeIntervalSince($0) >= 7200 } ?? true)
    }

    /// Eight stars arrive in three lanes. Her little player moves at most
    /// one lane per beat. A slow reaction can still catch a star in her lane.
    static func catchStars(random: () -> Int) -> Int {
        var lane = 1, points = 0
        for _ in 0..<8 {
            let star = random() % 3
            if random() % 6 != 0 { lane += (star-lane).signum() }
            if lane == star { points += 1 }
        }
        return points
    }

    func plan(_ kind: Kind, hour: Int, topic:String? = nil, random: () -> Int = { Int.random(in:0..<60) }) -> Turn {
        switch kind {
        case .reading:
            let i = page % Self.pages.count
            let passage = Self.pages[i]
            let decision = LifeDecision(state:"读《潮汐邮局》第 \(i+1) 页",thought:passage.1,
                action:"捧起小书，翻到第 \(i+1) 页。",emotion:"hope",strength:0.19,clip:kind.clip)
            return Turn(kind:kind,decision:decision,line:passage.1,content:passage.0)
        case .gaming:
            let points = Self.catchStars(random:random)
            let record = lastScore != nil && points > best
            let feeling = record ? "我刷新纪录啦！" : points >= 6 ? "手感还不错嘛。" : "下次要提前挪一步。"
            let line = "接到 \(points) 颗星！" + feeling
            let decision = LifeDecision(state:"自己玩接星星",thought:line,
                action:"捧着掌机按左右键，这局接到了 \(points) 颗星，一共有 8 颗。",emotion:points >= 6 ? "joy" : "hope",
                strength:points >= 6 ? 0.24 : 0.14,clip:kind.clip)
            return Turn(kind:kind,decision:decision,line:line,content:feeling,score:points)
        case .journaling:
            let text: String
            if lastSubject == .reading, page > 0 {
                text = "今天读到《潮汐邮局》第 \(page) 页。" + Self.pages[page-1].1
            } else if lastSubject == .gaming, let lastScore {
                text = "刚接到 \(lastScore) 颗星。" + (lastScore == 8 ? "一颗没漏，我要画个金边。" : "下次先站中间，两边都能接。")
            } else {
                let entries = ["给今天留了一小块空白，刚好够画一条弯弯的尾巴。",
                               "我写了三个「哗」，就把浪花装进了日记里。",
                               "给明天的自己留句话，饭要慢慢吃。"]
                let period = hour < 6 ? "夜里" : hour < 12 ? "早上" : hour < 18 ? "下午" : "晚上"
                text = period + "，" + entries[noteIndex % entries.count]
            }
            let decision = LifeDecision(state:"写自己的随手记",thought:text,action:"打开小本子，握着笔写下几行字。",
                                        emotion:"relief",strength:0.17,clip:kind.clip)
            return Turn(kind:kind,decision:decision,line:text,content:text)
        case .knowledge:
            // Topic comes only from the app's allowlist. Web prose is
            // never inserted in the prompt. Captions use validated times only.
            let subject = topic ?? "海洋"
            let line = "我想查查「" + subject + "」。"
            let decision = LifeDecision(state:"查阅「" + subject + "」",thought:line,
                action:"摊开书，准备查一条公开资料。",emotion:"hope",strength:0.12,clip:kind.clip)
            return Turn(kind:kind,decision:decision,line:line,content:"",topic:topic)
        }
    }

    mutating func commit(_ turn: Turn) {
        switch turn.kind {
        case .reading: page = page % Self.pages.count + 1
        case .gaming:
            if let score = turn.score { rounds += 1; lastScore = score; best = max(best,score) }
        case .journaling:
            notes.insert(turn.content,at:0)
            notes = Array(notes.prefix(5))
            noteIndex += 1
        case .knowledge: return
        }
        lastSubject = turn.kind
    }
}
