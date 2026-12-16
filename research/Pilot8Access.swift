#if PILOT8
import AppKit

enum Pilot8 {
    static let base = "https://api.deepseek.com"
    static let model = "deepseek-flash"
    static let localDiary = "local-facts"
    static let folder = "DafeiyuResearch-Pilot8"
}

/// Unlike a life tick this probes /models only. No participant data, prompts,
/// diary material or generated messages are sent with a health check.
struct PilotBeat {
    private(set) var next = Date.distantPast
    private(set) var failures = 0
    private(set) var blocked = false
    private(set) var checking = false
    private(set) var label = "等待检查"
    mutating func start(at now: Date, manual: Bool = false) -> Bool {
        guard !checking, manual || (!blocked && now >= next) else { return false }
        checking = true
        label = "正在检查连接…"
        return true
    }
    mutating func finish(_ code: String, at now: Date) {
        checking = false
        blocked = ["unauthorized","balance","request","disabled","changed","model_missing","not_found","rejected"].contains(code)
        if code == "ok" {
            failures = 0
            next = now.addingTimeInterval(1800)
            label = "DeepSeek 可连接 · 模型列表已核对"
        } else if blocked {
            next = .distantFuture
            label = (code == "balance" ? "服务额度不足" : code == "unauthorized" ? "密钥无效" : "接口设置需核对") + " · 已停自动请求"
        } else {
            let delays = [60,120,300,900]
            let seconds = delays[min(failures,delays.count-1)]
            next = now.addingTimeInterval(TimeInterval(seconds))
            failures += 1
            label = (code == "keychain" ? "钥匙串未就绪" : "暂未连接") + " · \(seconds / 60) 分钟后重试"
        }
    }
}

/// No web view, no prefilled key, no ordinary-text field for the secret.
final class PilotAPIWindow: NSObject, NSWindowDelegate {
    private let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:490,height:464),
                                styleMask:[.titled,.closable], backing:.buffered, defer:false)
    private let key = NSSecureTextField()
    private let status = NSTextField(wrappingLabelWithString:"")
    private let enableChat = NSButton(checkboxWithTitle:"对话　发送本轮消息、可选气泡及最近六轮上下文", target:nil, action:nil)
    private let enableLife = NSButton(checkboxWithTitle:"生活节拍　定时发送模拟状态和近期互动计数", target:nil, action:nil)
    private let enableDiary = NSButton(checkboxWithTitle:"模型日记　发送授权后的动作摘要，生成角色手记",target:nil,action:nil)
    private let metadata = NSButton(checkboxWithTitle:"本机记录对话事件和轮次，不保存对话原文",target:nil,action:nil)
    var save: ((String,Bool,Bool,Bool,Bool) throws -> Void)?
    var remove: (() throws -> Void)?
    var verify: (() -> Void)?
    var visible: Bool { panel.isVisible }
    override init() {
        super.init()
        panel.title = "DeepSeek 设置 · 八天预试"
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.hidesOnDeactivate = false
        panel.sharingType = .none
        panel.delegate = self
        func add(_ v: NSView, _ top: CGFloat, _ height: CGFloat, x: CGFloat = 24, width: CGFloat = 442) {
            v.frame = NSRect(x:x,y:464-top-height,width:width,height:height)
            panel.contentView!.addSubview(v)
        }
        func note(_ text: String, _ y: CGFloat, _ h: CGFloat, _ size: CGFloat = 12) {
            let label = NSTextField(wrappingLabelWithString:text)
            label.font = .systemFont(ofSize:size,weight:size > 14 ? .semibold : .regular)
            label.textColor = size > 14 ? .labelColor : .secondaryLabelColor
            add(label,y,h)
        }
        note("实验室提供的 API Key",20,26,19)
        note("api.deepseek.com   ·   deepseek-flash   ·   使用密钥所属账户的额度",52,21)
        key.placeholderString = "输入 API Key，保存后留空即可沿用"
        key.setAccessibilityLabel("DeepSeek API Key")
        key.bezelStyle = .roundedBezel
        add(key,81,27)
        note("密钥仅保存在这台 Mac 的登录钥匙串。请和研究者确认可用服务，勾选同意的项目。不联网也可以继续试用。",119,43)
        for (i,option) in [enableChat,enableLife,enableDiary,metadata].enumerated() {
            add(option,167 + CGFloat(i)*28,24)
        }
        note("联网期间会在启动、唤醒、恢复后和约每 30 分钟检查模型列表。暂停记录也会暂停联网。未启用模型日记时，手记使用本机动作摘记。",289,52)
        status.font = .systemFont(ofSize:12,weight:.medium)
        status.textColor = .secondaryLabelColor
        add(status,346,47)
        func button(_ name:String, _ action:Selector, _ x:CGFloat, _ w:CGFloat) -> NSButton {
            let b = NSButton(title:name,target:self,action:action)
            b.bezelStyle = .rounded
            add(b,408,32,x:x,width:w)
            return b
        }
        _ = button("移除密钥…",#selector(clearKey),18,106)
        _ = button("检查已存连接",#selector(check),199,125)
        button("保存并检查",#selector(store),330,144).keyEquivalent = "\r"
        panel.initialFirstResponder = key
    }
    func show(chat:Bool,life:Bool,diary:Bool,record:Bool,label:String) {
        if !panel.isVisible {
            key.stringValue = ""
            for (button,on) in [(enableChat,chat),(enableLife,life),(enableDiary,diary),(metadata,record)] {
                button.state = on ? .on : .off
            }
            report(label)
            panel.center()
        }
        NSApp.activate(ignoringOtherApps:true)
        panel.makeKeyAndOrderFront(nil)
    }
    func report(_ message:String) { status.stringValue = message }
    func close() { key.stringValue = ""; panel.close() }
    func windowWillClose(_ notification:Notification) { key.stringValue = "" }
    @objc private func store() {
        defer { key.stringValue = "" }
        do {
            try save?(key.stringValue.trimmingCharacters(in:.whitespacesAndNewlines),
                      enableChat.state == .on, enableLife.state == .on, enableDiary.state == .on, metadata.state == .on)
        } catch { report((error as? ChatIssue)?.message ?? "未能保存，请检查试记状态。") }
    }
    @objc private func check() { verify?() }
    @objc private func clearKey() {
        let alert = NSAlert()
        alert.messageText = "移除八天预试的密钥？"
        alert.informativeText = "将中止请求，恢复本地节拍和动作摘记。已发送的内容无法撤回。"
        alert.addButton(withTitle:"取消")
        alert.addButton(withTitle:"移除")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        do {
            try remove?()
            key.stringValue = ""
            for b in [enableChat,enableLife,enableDiary,metadata] { b.state = .off }
            report("已移除，当前仅离线运行。")
        } catch { report("未能移除。请解锁钥匙串后重试。") }
    }
}
#endif
