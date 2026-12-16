import Foundation

/// Positions are the bottom-left corner of the pet in AppKit display coordinates.
/// All route choices use the current screen's visible frame, excluding the Dock.
struct DesktopRoam {
    enum Route: String { case settle, bottom, explore, `return` }
    struct Leg {
        let route: Route
        let target: CGPoint
        let gait: PetMotion.DesktopGait
    }
    static let threshold = 0.60
    static let chance = 0.12
    static let cooldown: TimeInterval = 45 * 60

    static func eligible(valence: Double, roll: Double, now: TimeInterval, last: TimeInterval?) -> Bool {
        valence >= threshold && roll < chance && (last.map { now - $0 >= cooldown } ?? true)
    }

    let bounds: CGRect
    let deadline: TimeInterval?
    private let template: PetMotion.DesktopGait
    private let stride: CGFloat
    private let playback: Double

    init(screen: CGRect, size: CGSize, stride: CGFloat, gait: PetMotion.DesktopGait,
         playback: Double, deadline: TimeInterval?) {
        bounds = CGRect(x:screen.minX, y:screen.minY, width:max(0,screen.width-size.width),
                        height:max(0,screen.height-size.height))
        self.deadline = deadline
        self.stride = max(1,stride)
        self.template = gait
        self.playback = max(0.1,playback)
    }

    func next(from origin: CGPoint, after previous: Route?, now: TimeInterval,
              keepExploring: Bool, random: () -> CGFloat = { CGFloat.random(in: 0..<1) }) -> Leg? {
        guard previous != .bottom && previous != .return else { return nil }
        let x = min(bounds.maxX, max(bounds.minX, origin.x))
        let floor = CGPoint(x:x,y:bounds.minY)
        func leg(_ route: Route, _ target: CGPoint) -> Leg? {
            let distance = hypot(target.x-origin.x,target.y-origin.y)
            guard distance > 0.5 else { return nil }
            let strides = max(1, Int((distance/stride).rounded()))
            let gait = PetMotion.DesktopGait(lead:template.lead,cycle:template.cycle,
                                            frameCount:template.frameCount,frameMs:template.frameMs,strides:strides)
            return Leg(route:route,target:target,gait:gait)
        }
        func shifted(_ distance: CGFloat) -> CGFloat {
            let left = x-bounds.minX, right = bounds.maxX-x
            let toRight = left < distance || (right >= distance && random() < 0.5)
            if left < distance && right < distance { return right >= left ? bounds.maxX : bounds.minX }
            return toRight ? x+distance : x-distance
        }
        guard let deadline else {
            if abs(origin.y-floor.y) > 0.5 || abs(origin.x-x) > 0.5 {
                // A user may have left her on a window. Descend once, then walk horizontally.
                let side = min(bounds.width*0.20, abs(origin.y-floor.y)*0.65)
                return leg(.settle,CGPoint(x:shifted(side), y:floor.y))
            }
            let reach = min(bounds.width*0.38, 360) * (0.48+0.52*random())
            return leg(.bottom,CGPoint(x:shifted(reach),y:floor.y))
        }

        // Reserve the trip back *before* each new leg. The sideward component
        // keeps the side-facing gait moving diagonally as the pet comes down.
        let height = abs(origin.y-floor.y)
        let landing = CGPoint(x:shifted(min(height*0.55,bounds.width*0.22)),y:floor.y)
        let home = leg(.return,landing)
        guard keepExploring, bounds.height >= 1, bounds.width >= 1 else { return home }
        let secondsPerStride = Double(template.cycle * template.frameMs) / (1000 * playback)
        let speed = stride / CGFloat(secondsPerStride)
        let overhead = template.durationMs / (1000 * playback)
        // Triangle inequality with additional space for diagonal descent, turns
        // and rounding to whole gait cycles. Recheck against monotonic time.
        let margin = CGFloat(deadline-now-2*overhead) * speed - height*1.15
        let maxDistance = margin / 2.2
        guard maxDistance >= min(stride,80) else { return home }
        let y = bounds.minY + bounds.height * (0.07 + 0.90*random())
        let reach = min(bounds.width*0.85, 1100) * (0.42 + 0.58*random())
        let proposed = CGPoint(x:shifted(reach), y:y)
        let dx = proposed.x-origin.x, dy = proposed.y-origin.y
        let fraction = min(1,maxDistance / max(1,hypot(dx,dy)))
        let target = CGPoint(x:origin.x+fraction*dx, y:origin.y+fraction*dy)
        return leg(.explore,target) ?? home
    }
}
