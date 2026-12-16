import AppKit

/// The pet's window. AppKit keeps a window's top edge below the menu bar,
/// but the upper part of this window is transparent room for the bubble, so
/// that limit stopped an upward drag while the pet itself was still about a
/// fifth of the screen down. The pet's own position is clamped by
/// PetGeometry.clamp instead.
final class PetPanel: NSPanel {
    override var canBecomeKey: Bool {
        if let pet = (contentView as? PetView)?.controller, pet.standalone { return pet.carrying }
        return super.canBecomeKey
    }
    override func sendEvent(_ event:NSEvent) {
        if event.type == .keyDown, event.keyCode == 53,
           let pet = (contentView as? PetView)?.controller, pet.carrying {
            pet.cancelPickup()
            return
        }
        super.sendEvent(event)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Optional standalone UI. Keep the helper independent of the study app.
protocol PetInvitationPresenting: AnyObject {
    var target: NSRect? { get }
    func draw()
    func open(at point: NSPoint)
}

/// Content view: draws the pet + status card and handles mouse interactions.
/// Uses a flipped coordinate system (top-left origin) to match the original
/// Qt helper's drawing math.
final class PetView: NSView {
    weak var controller: PetController?
    var invitation: PetInvitationPresenting? { didSet { needsDisplay = true } }
    var onSpeechTap: ((String) -> Void)?
    private var cardPress: (rect: NSRect, offer: PetInvitationPresenting?, title: String?, token: UUID?)?

    func invitationTarget(at point: NSPoint) -> Bool {
        invitation?.target?.contains(point) == true
    }

    /// Mouse-to-window grab offset, captured at mouseDown, used for 1:1 drag.
    private var grabOffset: NSPoint?
    private var windowOrigin: NSPoint?
    /// Whether this press may move the pet (锁定位置 / SHIFT+左键拖动).
    private var dragAllowed = true

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        controller?.standalone == true || super.acceptsFirstMouse(for: event)
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var liftOnRelease = false
    private var placedOnPress = false
    override func mouseDown(with event: NSEvent) {
        liftOnRelease = false
        placedOnPress = controller?.carrying == true
        if placedOnPress { controller?.placePickup(); return }
        guard let window = window else { return }
        // Reserve the whole down/drag/up sequence even if the bubble expires
        // under the pointer. Never turn an invitation click into a head pat.
        cardPress = nil
        let point = convert(event.locationInWindow, from: nil)
        if let offer = invitation, let rect = offer.target, rect.contains(point) {
            cardPress = (rect, offer, nil, nil)
            return
        }
        if let pet = controller, pet.standalone, pet.bubbleVisible(), pet.bubbleRect().contains(point) {
            cardPress = (pet.bubbleRect(), nil, pet.currentCard()?.title, pet.speechToken)
            return
        }
        if let pet = controller, pet.tapPickupEnabled, pet.model.activeClipName != "blanket_sleep" {
            windowOrigin = nil
            grabOffset = nil
            liftOnRelease = true
            return
        }
        controller?.catchFling()
        controller?.beginPress(at: point)
        dragAllowed = controller?.canDrag(shiftHeld: event.modifierFlags.contains(.shift)) ?? true
        windowOrigin = window.frame.origin
        let mouse = NSEvent.mouseLocation
        grabOffset = NSPoint(x: mouse.x - window.frame.origin.x,
                             y: mouse.y - window.frame.origin.y)
    }

    override func mouseDragged(with event: NSEvent) {
        guard cardPress == nil, !placedOnPress else { return }
        if controller?.aiming == true {
            controller?.updateSlingshot(cursor: NSEvent.mouseLocation)
            return
        }
        guard dragAllowed, let grabOffset = grabOffset,
              let windowOrigin = windowOrigin,
              window != nil else { return }
        // Use absolute screen coordinates so the drag tracks the cursor 1:1.
        // View-relative deltas would fight the moving window and feel laggy.
        let mouse = NSEvent.mouseLocation
        let newOrigin = NSPoint(x: mouse.x - grabOffset.x,
                                y: mouse.y - grabOffset.y)
        if !(controller?.dragging ?? false) {
            let manhattan = abs(newOrigin.x - windowOrigin.x)
                + abs(newOrigin.y - windowOrigin.y)
            if manhattan <= 5 { return }
            controller?.beginDrag()
        }
        controller?.updateDrag(to: newOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        if placedOnPress { placedOnPress = false; return }
        if liftOnRelease { liftOnRelease = false; controller?.pickUp(); return }
        let point = convert(event.locationInWindow, from: nil)
        if let card = cardPress {
            cardPress = nil
            guard card.rect.contains(point) else { return }
            if let offer = card.offer {
                if invitation === offer { offer.open(at: point) }
            } else if let pet = controller, let title = card.title, let token = card.token,
                      pet.speechToken == token, pet.currentCard()?.title == title, pet.bubbleVisible(),
                      pet.bubbleRect().contains(point), window?.isVisible == true {
                onSpeechTap?(title)
            }
            return
        }
        let clickCount = event.clickCount
        let wasDragging = controller?.dragging ?? false
        grabOffset = nil
        windowOrigin = nil
        if wasDragging {
            controller?.endDrag()
        } else {
            controller?.handleClick(at: point, clickCount: clickCount)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let controller = controller else { return }
        if controller.carrying { controller.cancelPickup(); return }
        // 弹弓弹射: a right click while dragging aims instead of opening the menu.
        if controller.dragging {
            if !controller.toggleSlingshot(cursor: NSEvent.mouseLocation), let window = window {
                // Back to dragging from where the pointer is now, without a jump.
                let mouse = NSEvent.mouseLocation
                grabOffset = NSPoint(x: mouse.x - window.frame.origin.x, y: mouse.y - window.frame.origin.y)
            }
            return
        }
        controller.showMenu(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, controller?.carrying == true { controller?.cancelPickup(); return }
        // Esc cancels aiming (when the panel has keyboard focus).
        if event.keyCode == 53, controller?.aiming == true {
            controller?.cancelSlingshot()
            grabOffset = nil
            windowOrigin = nil
            return
        }
        super.keyDown(with: event)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let controller = controller else { return }
        #if PILOT8
        // A tilted frame, a bubble shadow or a burst can otherwise spill
        // into an adjacent screen even when the upright sprite fits.
        let visible = controller.visiblePetBounds
        guard !visible.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current?.cgContext.clip(to: visible)
        #endif
        controller.drawPet(in: self)
        controller.drawCard(in: self)
        invitation?.draw()
    }
}
