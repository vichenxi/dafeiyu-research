import CoreGraphics
import Foundation

/// One visible circle shared by AppKit drawing and pointer hit testing.
/// The 412 × 344 coordinates follow the authored blanket animation (flipped, top-left origin).
struct SleepNoseBubble {
    let center: CGPoint
    let radius: CGFloat
    let opacity: CGFloat

    static let burstDuration = 0.24
    static let restoreDuration = 1.8

    static func pose(frame: Int, count: Int, in pet: CGRect, mirrored: Bool,
                     angle: CGFloat = 0, sincePop: TimeInterval? = nil,
                     reducedMotion: Bool = false) -> Self? {
        guard count >= 2, (0..<count).contains(frame), pet.width > 0, pet.height > 0 else { return nil }
        func smooth(_ x: Double) -> Double {
            let n = max(0, min(1, x))
            return n * n * (3 - 2 * n)
        }
        let t = Double(frame) / Double(count - 1)
        let rise = smooth((t - 0.26) / 0.44)
        let growth: Double
        if let elapsed = sincePop {
            growth = reducedMotion ? (elapsed >= restoreDuration ? 1 : 0)
                : smooth((elapsed - 0.65) / (restoreDuration - 0.65))
        } else { growth = 1 }
        let breath = (0.68 + 0.32 * sin(t * 2 * .pi * 2.25)) * rise * growth
        let radius = 11 * breath * pet.width / 412
        guard radius >= 0.3 && rise >= 0.01 else { return nil }
        var x = ((205 + 8 * breath) / 412 - 0.5) * pet.width
        if mirrored { x = -x }
        let y = ((228 - 7 * breath) / 344 - 0.5) * pet.height
        let a = Double(angle) * Double.pi / 180
        let sine = CGFloat(sin(a)), cosine = CGFloat(cos(a))
        return Self(center: CGPoint(x: pet.midX + x*cosine - y*sine,
                                    y: pet.midY + x*sine + y*cosine),
                    radius: radius, opacity: rise)
    }

    /// Keep the burst and debounce target attached to the nose if a dream-text card resizes the window.
    func anchored(from old: CGRect, to current: CGRect) -> Self {
        let sx = current.width/old.width, sy = current.height/old.height
        return Self(center:CGPoint(x:current.minX+(center.x-old.minX)*sx,
                                   y:current.minY+(center.y-old.minY)*sy),
                    radius:radius*sx,opacity:opacity)
    }

    func contains(_ p: CGPoint) -> Bool {
        // Include the painted outline, but exclude the rectangular corners and barely visible first frame.
        opacity >= 0.15 && radius >= 1 &&
            hypot(p.x - center.x, p.y - center.y) <= radius + 0.35
    }
}
