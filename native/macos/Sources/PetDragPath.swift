import CoreGraphics
import Foundation

/// Short-lived, screen-relative pet positions. Only the gesture and completed
/// circle count leave the controller. No mouse motion outside a drag is observed.
struct PetDragPath {
    enum Gesture: String {
        case circlePlay = "circle_play"
        case cornerPull = "corner_pull"
        case reposition
    }

    struct Result {
        let gesture: Gesture
        let circles: Int
        let longMove: Bool
    }

    private var points: [CGPoint]
    init(start: CGPoint) { points = [start] }

    mutating func visit(_ point: CGPoint) {
        let last = points[points.count - 1]
        guard hypot(last.x - point.x, last.y - point.y) >= 8 else { return }
        // Bound memory and work even when someone holds on for a very long time.
        if points.count == 512 {
            points = stride(from: 0, to: points.count, by: 2).map { points[$0] }
        }
        points.append(point)
    }

    // A preview only. The signed-area/closure test on release remains the
    // sole arbiter of a successful play, including turns ending at a corner.
    var isBanking: Bool {
        guard points.count >= 5, let end = points.last else { return false }
        var bounds = CGRect(origin:end,size:.zero)
        var area: CGFloat = 0
        var length: CGFloat = 0
        for i in stride(from:points.count-2,through:0,by:-1) {
            let a=points[i], b=points[i+1]
            bounds = bounds.union(CGRect(origin:a,size:.zero))
            length += hypot(b.x-a.x,b.y-a.y)
            area += (a.x-end.x)*(b.y-end.y)-(a.y-end.y)*(b.x-end.x)
            let chord = hypot(end.x-a.x,end.y-a.y)
            if i <= points.count-5, min(bounds.width,bounds.height) >= 64,
               chord < 0.65*length, abs(area) > bounds.width*bounds.height,
               2*CGFloat.pi*abs(area) > 0.43*pow(length+chord,2) { return true }
        }
        return false
    }

    mutating func finish(pet: CGRect, screen: CGRect) -> Result {
        let end = CGPoint(x: pet.midX, y: pet.midY)
        visit(end)
        let count = completedLoops()
        if count > 0 { return Result(gesture: .circlePlay, circles: count, longMove: false) }

        let start = points[0]
        let distance = hypot(start.x - end.x, start.y - end.y)
        // Both edges must be close. A nudge of an already parked fish is neutral.
        let xMargin = min(96, screen.width * 0.07)
        let yMargin = min(72, screen.height * 0.08)
        let nearSide = pet.minX <= screen.minX + xMargin || pet.maxX >= screen.maxX - xMargin
        let nearEnd = pet.minY <= screen.minY + yMargin || pet.maxY >= screen.maxY - yMargin
        let pulled = distance >= 80 && nearSide && nearEnd
        return Result(gesture: pulled ? .cornerPull : .reposition, circles: 0, longMove: distance >= 180)
    }

    /// Find non-overlapping loops, allowing a lead-in or an exit toward a corner.
    /// A closed path must enclose a substantial fraction of its bounds. Signed
    /// area cancels retraced lines and jitter, and works in either direction.
    private func completedLoops() -> Int {
        var count = 0, cursor = 0
        while cursor + 4 < points.count {
            let origin = points[cursor]
            var bounds = CGRect(origin: origin, size: .zero)
            var twiceArea: CGFloat = 0
            var length: CGFloat = 0
            var next = cursor + 1
            for index in (cursor + 1)..<points.count {
                let p = points[index-1], q = points[index]
                bounds = bounds.union(CGRect(origin: q, size: .zero))
                twiceArea += (p.x-origin.x)*(q.y-origin.y) - (q.x-origin.x)*(p.y-origin.y)
                length += hypot(q.x-p.x, q.y-p.y)
                let short = min(bounds.width, bounds.height)
                guard index - cursor >= 4, short >= 84 else { continue }
                let gap = hypot(q.x-origin.x, q.y-origin.y)
                let perimeter = length + gap
                guard gap <= 0.25 * short,
                      abs(twiceArea) >= 1.06 * bounds.width * bounds.height,
                      2 * .pi * abs(twiceArea) > 0.43 * perimeter * perimeter else { continue }
                count += 1
                next = index
                break
            }
            cursor = next
        }
        return count
    }
}
