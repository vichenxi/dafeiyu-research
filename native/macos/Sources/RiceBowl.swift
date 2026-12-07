import AppKit

/// A small, nonactivating drag target. Only mouse events delivered to the bowl
/// are used; screen coordinates live in memory for this round alone.
final class RiceBowl: NSPanel {
    private let playArea: CGRect
    var onMove: ((_ firstInDrag: Bool) -> Void)?
    var onCancel: (() -> Void)?
    var center: CGPoint { CGPoint(x:frame.midX, y:frame.midY) }

    init(near point: CGPoint, area: CGRect) {
        playArea = area
        let size = CGSize(width:56, height:48)
        super.init(contentRect:CGRect(origin:.zero, size:size), styleMask:[.borderless,.nonactivatingPanel],
                   backing:.buffered, defer:false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        let bowl = RiceBowlView(frame:CGRect(origin:.zero, size:size))
        bowl.toolTip = "把饭碗拖远，让大肥鱼来追。右键可结束游戏。"
        bowl.setAccessibilityElement(true)
        bowl.setAccessibilityRole(.button)
        bowl.setAccessibilityLabel("可拖动的饭碗")
        contentView = bowl
        _ = place(at:point)
    }

    @discardableResult
    fileprivate func place(at point: CGPoint) -> Bool {
        let x = min(max(point.x,playArea.minX),playArea.maxX)
        let y = min(max(point.y,playArea.minY),playArea.maxY)
        guard hypot(x-center.x,y-center.y) > 0.25 else { return false }
        setFrameOrigin(CGPoint(x:x-frame.width/2,y:y-frame.height/2))
        return true
    }
}

private final class RiceBowlView: NSView {
    private var offset: CGPoint?
    private var moved = false
    private var bowl: RiceBowl? { window as? RiceBowl }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.openHand) }

    override func mouseDown(with event:NSEvent) {
        guard let bowl else { return }
        let point = bowl.convertPoint(toScreen:event.locationInWindow)
        offset = CGPoint(x:point.x-bowl.center.x,y:point.y-bowl.center.y)
        moved = false
    }

    override func mouseDragged(with event:NSEvent) {
        guard let bowl, let offset else { return }
        let pointer = bowl.convertPoint(toScreen:event.locationInWindow)
        let target = CGPoint(x:pointer.x-offset.x,y:pointer.y-offset.y)
        guard moved || hypot(target.x-bowl.center.x,target.y-bowl.center.y) >= 3,
              bowl.place(at:target) else { return }
        bowl.onMove?(!moved)
        moved = true
    }

    override func mouseUp(with event:NSEvent) { offset = nil }

    override func rightMouseDown(with event:NSEvent) {
        let menu = NSMenu()
        menu.addItem(withTitle:"结束陪玩",action:#selector(endPlay),keyEquivalent:"").target = self
        NSMenu.popUpContextMenu(menu,with:event,for:self)
    }

    @objc private func endPlay() { bowl?.onCancel?() }

    override func draw(_ dirtyRect:NSRect) {
        let rim = NSColor(srgbRed:0.14,green:0.27,blue:0.37,alpha:1)
        let rice = NSBezierPath()
        rice.move(to:CGPoint(x:6,y:24))
        rice.curve(to:CGPoint(x:16,y:34),controlPoint1:CGPoint(x:5,y:31),controlPoint2:CGPoint(x:11,y:35))
        rice.curve(to:CGPoint(x:29,y:38),controlPoint1:CGPoint(x:18,y:39),controlPoint2:CGPoint(x:25,y:42))
        rice.curve(to:CGPoint(x:42,y:34),controlPoint1:CGPoint(x:35,y:40),controlPoint2:CGPoint(x:41,y:38))
        rice.curve(to:CGPoint(x:51,y:24),controlPoint1:CGPoint(x:49,y:34),controlPoint2:CGPoint(x:51,y:28))
        rice.close()
        NSColor(srgbRed:1,green:0.98,blue:0.9,alpha:1).setFill()
        rice.fill()
        rim.setStroke()
        rice.lineWidth = 1.6
        rice.stroke()
        NSColor(srgbRed:0.86,green:0.81,blue:0.65,alpha:1).setFill()
        for (x,y) in [(15,29),(22,34),(29,30),(36,34),(41,29)] {
            NSBezierPath(ovalIn:CGRect(x:CGFloat(x),y:CGFloat(y),width:3,height:1.6)).fill()
        }
        let dish = NSBezierPath()
        dish.move(to:CGPoint(x:4,y:25))
        dish.curve(to:CGPoint(x:20,y:8),controlPoint1:CGPoint(x:6,y:16),controlPoint2:CGPoint(x:11,y:10))
        dish.line(to:CGPoint(x:22,y:5))
        dish.line(to:CGPoint(x:35,y:5))
        dish.line(to:CGPoint(x:37,y:8))
        dish.curve(to:CGPoint(x:52,y:25),controlPoint1:CGPoint(x:46,y:11),controlPoint2:CGPoint(x:50,y:18))
        dish.curve(to:CGPoint(x:4,y:25),controlPoint1:CGPoint(x:42,y:21),controlPoint2:CGPoint(x:15,y:21))
        dish.close()
        NSColor(srgbRed:0.55,green:0.84,blue:0.91,alpha:1).setFill()
        dish.fill()
        rim.setStroke()
        dish.lineWidth = 1.7
        dish.stroke()
    }
}
