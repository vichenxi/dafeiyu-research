import AppKit

/// A short speech bubble becomes a small, non-activating reply button inside
/// the same floating window. Drawing and mouse routing share one geometry.
final class InvitationOverlay: NSObject, PetInvitationPresenting {
    enum Choice: String, CaseIterable {
        case fly = "带你飞", bowl = "陪你玩", chat = "聊聊", later = "稍后"
        var symbol: String {
            switch self {
            case .fly: return "wind"
            case .bowl: return "takeoutbag.and.cup.and.straw"
            case .chat: return "bubble.left.and.bubble.right"
            case .later: return "clock"
            }
        }
    }
    static let hint = "点这里回应 ▾"
    private weak var view: PetView?
    private let pending: () -> Bool
    private let opened: (String) -> Void
    private let selected: (Choice) -> Void
    private var expiry: Timer?
    private weak var menu: NSMenu?
    var onBadgeDraw: (() -> Void)?
    // A probe can dispatch actual menu items without blocking in the menu loop.
    var present: (NSMenu,NSPoint,PetView) -> Void = { menu, point, view in
        menu.popUp(positioning:nil,at:point,in:view)
    }

    init(view: PetView, pending: @escaping () -> Bool, opened: @escaping (String) -> Void,
         selected: @escaping (Choice) -> Void) {
        self.view = view
        self.pending = pending
        self.opened = opened
        self.selected = selected
        super.init()
        // Remove a static badge even when reduced motion suppresses animation redraws.
        // Invitation timing and any emotional response remain owned by PlayInvitation.
        let end = Date().addingTimeInterval(PlayInvitation.responseWindow)
        let timer = Timer(fire:end,interval:0,repeats:false) { [weak self] _ in self?.close() }
        expiry = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    deinit { expiry?.invalidate() }
    func close() {
        expiry?.invalidate()
        menu?.cancelTracking()
        if let view, view.invitation === self { view.invitation = nil }
    }

    var isSpeech: Bool { view?.controller?.currentCard()?.detail == Self.hint }
    var target: NSRect? {
        guard let view, view.invitation === self, let pet = view.controller, !pet.dragging,
              let window = view.window, window.isVisible, pet.bubbleMode != "hidden", pending() else { return nil }
        let speech = pet.bubbleVisible() ? pet.bubbleRect() : nil
        if isSpeech { return speech?.isEmpty == true ? nil : speech }
        #if PILOT8
        var bounds = pet.visiblePetBounds
        #else
        var bounds = view.bounds
        if let screen = window.screen {
            bounds = bounds.intersection(view.convert(window.convertFromScreen(screen.visibleFrame),from:nil))
        }
        #endif
        bounds = bounds.insetBy(dx:4,dy:4)
        let petRect = pet.petRect()
        let width: CGFloat = 68, height: CGFloat = 29
        guard bounds.width >= width, bounds.height >= height else { return nil }
        func fit(_ x: CGFloat, _ y: CGFloat) -> NSRect {
            NSRect(x:max(bounds.minX,min(x,bounds.maxX-width)),
                   y:max(bounds.minY,min(y,bounds.maxY-height)),width:width,height:height)
        }
        let centeredX = petRect.midX-width/2
        let normal = fit(centeredX,petRect.minY-height-4)
        // An unrelated short line may appear during the two minutes. Its
        // own hit area must stay separate from the pending invitation.
        guard let card = speech, card.intersects(normal) else { return normal }
        return [fit(card.maxX+6,card.midY-height/2), fit(card.minX-width-6,card.midY-height/2),
                fit(centeredX,card.minY-height-6), fit(centeredX,card.maxY+6)]
            .first { !$0.intersects(card.insetBy(dx:-3,dy:-3)) }
    }

    func draw() {
        guard !isSpeech, let rect = target else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        let pill = NSBezierPath(roundedRect:rect,xRadius:rect.height/2,yRadius:rect.height/2)
        NSColor(srgbRed:0.96,green:0.98,blue:1,alpha:1).setFill()
        pill.fill()
        NSColor(srgbRed:0.46,green:0.65,blue:0.91,alpha:1).setStroke()
        pill.lineWidth = 1.25
        pill.stroke()
        let ink = NSColor(srgbRed:0.15,green:0.33,blue:0.63,alpha:1)
        ink.setFill()
        let cloud = NSRect(x:rect.minX+10,y:rect.midY-7,width:17,height:13)
        NSBezierPath(roundedRect:cloud,xRadius:5,yRadius:5).fill()
        let tail = NSBezierPath()
        tail.move(to:NSPoint(x:cloud.minX+4,y:cloud.maxY-2))
        tail.line(to:NSPoint(x:cloud.minX+3,y:cloud.maxY+3))
        tail.line(to:NSPoint(x:cloud.minX+9,y:cloud.maxY-2))
        tail.fill()
        NSColor.white.setFill()
        for x in [-4.0,0.0,4.0] {
            NSBezierPath(ovalIn:NSRect(x:cloud.midX+CGFloat(x)-1,y:cloud.midY-1,width:2,height:2)).fill()
        }
        let label = "回应" as NSString
        let attrs: [NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:12,weight:.semibold),.foregroundColor:ink]
        let size = label.size(withAttributes:attrs)
        label.draw(at:NSPoint(x:rect.midX+10-size.width/2,y:rect.midY-size.height/2),withAttributes:attrs)
        let acknowledge = onBadgeDraw
        onBadgeDraw = nil
        acknowledge?()
    }

    func open(at point: NSPoint) {
        guard let view, target != nil else { return }
        opened(isSpeech ? "invitation_bubble" : "invitation_badge")
        let options = NSMenu(title:"回应大肥鱼")
        for choice in Choice.allCases {
            let item = options.addItem(withTitle:choice.rawValue,action:#selector(choose(_:)),keyEquivalent:"")
            item.image = NSImage(systemSymbolName:choice.symbol,accessibilityDescription:nil)
            item.target = self
        }
        menu = options
        present(options,point,view)
        menu = nil
    }

    @objc private func choose(_ sender: NSMenuItem) {
        guard let choice = Choice(rawValue:sender.title), target != nil else { return }
        menu = nil
        selected(choice)
    }
}
