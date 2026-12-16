import AppKit
import SwiftUI

// The research display event follows a visible AppKit draw of the reply bubble.
private struct ReplyDraw: NSViewRepresentable {
    let acknowledge: () -> Void
    final class Marker: NSView {
        var acknowledge: (() -> Void)?
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if window?.occlusionState.contains(.visible) == true && !visibleRect.isEmpty { acknowledge?() }
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let window {
                NotificationCenter.default.addObserver(self, selector:#selector(refresh), name:NSWindow.didChangeOcclusionStateNotification, object:window)
            }
        }
        @objc private func refresh() { needsDisplay = true }
    }
    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.acknowledge = acknowledge; view.needsDisplay = true }
}

private struct ConversationView: View {
    @ObservedObject var chat: FishChat
    let settings: () -> Void
    @FocusState private var composing: Bool
    @State private var confirmClear = false
    private let ink = Color(red:0.23,green:0.27,blue:0.43)
    var body: some View {
        VStack(spacing:0) {
            HStack {
                if let url = Bundle.main.resourceURL?.appendingPathComponent("assets/pet/idle/idle_001.webp"), let fish = NSImage(contentsOf:url) {
                    Image(nsImage:fish).resizable().scaledToFit().frame(width:56,height:46).accessibilityHidden(true)
                }
                VStack(alignment:.leading,spacing:3) {
                    Text("大肥鱼").font(.system(size:19,weight:.semibold,design:.serif))
                    Text(chat.ready ? "消息将发送至 " + chat.destination : "尚未连接对话服务").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("接口设置",action:settings).controlSize(.small)
            }.padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        if chat.lines.isEmpty && (chat.quote == nil || !chat.ready) {
                            Text(chat.ready ? "想和我说什么？" : "先到接口设置连接 DeepSeek，再来和我聊天吧。")
                                .foregroundStyle(.secondary).padding(.vertical,10)
                        }
                        ForEach(chat.lines) { line in
                            HStack {
                                if line.role == "user" { Spacer(minLength:32) }
                                VStack(alignment:.leading,spacing:5) {
                                    if let original = line.replyingTo {
                                        Text("回复大肥鱼 · " + original).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Text(line.text).textSelection(.enabled)
                                }.padding(10)
                                    .background(line.role == "user" ? ink.opacity(0.13) : Color(nsColor:.controlBackgroundColor),
                                                in:RoundedRectangle(cornerRadius:12))
                                    .background(ReplyDraw { chat.didDisplay(line) })
                                    .accessibilityLabel((line.role == "user" ? "你：" : "大肥鱼：") + line.text)
                                if line.role != "user" { Spacer(minLength:32) }
                            }.id(line.id)
                        }
                        if chat.waiting { Text("大肥鱼正在回话…").font(.caption).foregroundStyle(.secondary) }
                    }.padding(14)
                }.onChange(of:chat.lines.last?.id) { _, id in if let id { proxy.scrollTo(id,anchor:.bottom) } }
            }
            Divider()
            VStack(alignment:.leading,spacing:8) {
                if let quote = chat.quote, !chat.waiting {
                    HStack(alignment:.top,spacing:8) {
                        Image(systemName:"arrowshape.turn.up.left.fill").font(.caption).foregroundStyle(.secondary)
                        VStack(alignment:.leading,spacing:3) {
                            Text("回复大肥鱼 · 随下一条消息发送").font(.caption).foregroundStyle(.secondary)
                            Text(quote.text).font(.callout).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer(minLength:0)
                        Button {
                            chat.cancelReply()
                            composing = true
                        } label: { Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).help("取消引用").accessibilityLabel("取消引用")
                    }.padding(9).background(ink.opacity(0.09),in:RoundedRectangle(cornerRadius:10))
                }
                if !chat.notice.isEmpty { Text(chat.notice).font(.caption).foregroundStyle(.secondary) }
                TextField("给大肥鱼写一句…",text:$chat.draft).textFieldStyle(.roundedBorder)
                    .focused($composing).onSubmit { chat.send() }.disabled(!chat.ready || chat.waiting)
                HStack {
                    Button("清空本次对话") { confirmClear = true }.buttonStyle(.link)
                        .disabled(chat.lines.isEmpty && chat.draft.isEmpty && chat.quote == nil)
                    Spacer()
                    Button("发送") { chat.send() }.buttonStyle(.borderedProminent).tint(ink)
                        .disabled(!chat.ready || chat.waiting || chat.draft.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.padding(12)
        }.frame(minWidth:355,minHeight:320)
        .onAppear { composing = true }
        .onChange(of:chat.quote?.id) { _, id in if id != nil { composing = true } }
        .confirmationDialog("清空本次对话？",isPresented:$confirmClear) {
            Button("清空",role:.destructive) { chat.clearConversation() }
        } message: { Text("聊天窗口和后续回复使用的近期上下文会一起清空。") }
    }
}

final class ChatWindow: NSObject, NSWindowDelegate {
    let window: NSPanel
    let chat: FishChat
    init(chat: FishChat, settings: @escaping () -> Void) {
        self.chat = chat
        window = NSPanel(contentRect:NSRect(x:0,y:0,width:408,height:422),
                         styleMask:[.titled,.closable,.resizable,.utilityWindow],backing:.buffered,defer:false)
        super.init()
        window.title = "与大肥鱼对话"
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = .floating
        window.minSize = NSSize(width:365,height:365)
        window.contentView = NSHostingView(rootView:ConversationView(chat:chat,settings:settings))
        window.delegate = self
    }
    func show(beside pet: PetController, replyingTo line: String? = nil, source: String? = nil) {
        chat.open(replyingTo:line,source:source)
        if !window.isVisible, let panel = pet.panel, let view = pet.contentView {
            let fish = panel.convertToScreen(view.convert(pet.petRect(),to:nil))
            let area = panel.screen?.visibleFrame ?? fish
            let size = window.frame.size
            let left = fish.maxX + 6 + size.width <= area.maxX ? fish.maxX + 6 : fish.minX - size.width - 6
            window.setFrameOrigin(NSPoint(x:max(area.minX,min(area.maxX-size.width,left)),
                                           y:max(area.minY,min(area.maxY-size.height,fish.midY-size.height/2))))
        }
        NSApp.activate(ignoringOtherApps:true)
        window.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) { chat.clearConversation() }
}
