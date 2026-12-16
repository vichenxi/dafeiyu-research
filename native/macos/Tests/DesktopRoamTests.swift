import CoreGraphics
import XCTest
@testable import BigFishCore

final class DesktopRoamTests: XCTestCase {
    // A secondary display left of the main one, with space reserved for the Dock.
    private let visible = CGRect(x: -1680, y: 72, width: 1680, height: 956)
    private let pet = CGSize(width: 170, height: 150)

    private func plan(on screen: CGRect, deadline: TimeInterval? = nil, speed: Double = 1) -> DesktopRoam {
        // The shipped run clip has a seven-frame turn on each end and a 124 pt stride at 1×.
        let gait = PetMotion.DesktopGait(lead: 7, cycle: 13, frameCount: 27, frameMs: 42, strides: 1)
        return DesktopRoam(screen: screen, size: pet, stride: 62, gait: gait, playback: speed, deadline: deadline)
    }

    func testFullScreenRequiresHighPositiveMoodChanceAndCooldown() {
        let now: TimeInterval = 10_000
        for low in [-1.0, 0, DesktopRoam.threshold.nextDown] {
            XCTAssertFalse(DesktopRoam.eligible(valence: low, roll: 0, now: now, last: nil))
        }
        XCTAssertTrue(DesktopRoam.eligible(valence: DesktopRoam.threshold, roll: DesktopRoam.chance.nextDown, now: now, last: nil))
        XCTAssertFalse(DesktopRoam.eligible(valence: 1, roll: DesktopRoam.chance, now: now, last: nil))
        XCTAssertFalse(DesktopRoam.eligible(valence: 1, roll: 0, now: now, last: now - DesktopRoam.cooldown + 1))
        XCTAssertTrue(DesktopRoam.eligible(valence: 1, roll: 0, now: now, last: now - DesktopRoam.cooldown))
        XCTAssertLessThan(DesktopRoam.chance, 0.5)
        XCTAssertGreaterThan(DesktopRoam.threshold, 0.5)
    }

    func testBottomWalkStaysAtTheVisibleFloorAndEndsAfterOneLeg() throws {
        let path = plan(on: visible)
        XCTAssertEqual(path.bounds, CGRect(x: -1680, y: 72, width: 1510, height: 806))
        for x in [path.bounds.minX, path.bounds.midX, path.bounds.maxX] {
            let start = CGPoint(x: x, y: visible.minY)
            let leg = try XCTUnwrap(path.next(from: start, after: nil, now: 20, keepExploring: true, random: { 0.7 }))
            XCTAssertEqual(leg.route, .bottom)
            XCTAssertNotEqual(leg.target.x, x)
            XCTAssertEqual(leg.target.y, start.y)
            XCTAssertTrue(visible.contains(CGRect(origin: leg.target, size: pet)))
            XCTAssertNil(path.next(from: leg.target, after: leg.route, now: 28, keepExploring: true))
        }
    }

    func testOffFloorPetDescendsBeforeHorizontalWalk() throws {
        let path = plan(on: visible)
        // A manual drag can leave part of the pet outside the work area.
        for start in [CGPoint(x: -380, y: 680), CGPoint(x: -80, y: 72), CGPoint(x: -1700, y: 0)] {
            let descent = try XCTUnwrap(path.next(from: start, after: nil, now: 0, keepExploring: false, random: { 0 }))
            XCTAssertEqual(descent.route, .settle)
            XCTAssertEqual(descent.target.y, visible.minY)
            XCTAssertTrue(visible.contains(CGRect(origin: descent.target, size: pet)))
            let walk = try XCTUnwrap(path.next(from: descent.target, after: .settle, now: 5, keepExploring: false, random: { 0 }))
            XCTAssertEqual(walk.route, .bottom)
            XCTAssertEqual(walk.target.y, visible.minY)
            XCTAssertNotEqual(walk.target.x, descent.target.x)
        }
    }

    func testDimmingMoodAndOverdueDeadlineBothForceLanding() throws {
        let path = plan(on: visible, deadline: 270)
        let high = CGPoint(x: -200, y: 740)
        for (time, positive) in [(20.0, false), (274.0, true)] {
            let leg = try XCTUnwrap(path.next(from: high, after: .explore, now: time, keepExploring: positive))
            XCTAssertEqual(leg.route, .return)
            XCTAssertEqual(leg.target.y, visible.minY)
            XCTAssertTrue(visible.contains(CGRect(origin: leg.target, size: pet)))
            XCTAssertNil(path.next(from: leg.target, after: leg.route, now: time + 10, keepExploring: true))
            XCTAssertNil(path.next(from: leg.target, after: .explore, now: time, keepExploring: positive))
        }
    }

    func testNoTravelRoomCannotGenerateEmptyCycles() {
        let exact = CGRect(origin: visible.origin, size: pet)
        for deadline: TimeInterval? in [nil, 270] {
            XCTAssertNil(plan(on: exact, deadline: deadline).next(from: exact.origin, after: nil, now: 0, keepExploring: true))
        }
    }

    func testExcursionIncludesItsReturnWithinFourToFiveMinutes() throws {
        let portrait = CGRect(x: 1600, y: -250, width: 920, height: 1750)
        for screen in [visible, portrait] {
            for duration: TimeInterval in [255, 270, 285] {
                for speed in [0.75, 1.0, 1.5] {
                    let start: TimeInterval = 2_500
                    let path = plan(on: screen, deadline: start + duration, speed: speed)
                    var position = CGPoint(x: path.bounds.maxX, y: screen.minY)
                    var previous: DesktopRoam.Route?
                    var now = start
                    var peak = position.y
                    // Fixed sampling and a virtual clock exercise the real gait durations, without sleeping.
                    var seed: UInt64 = 73
                    func random() -> CGFloat {
                        seed = seed &* 6364136223846793005 &+ 1
                        return CGFloat(seed >> 32) / 4294967296
                    }
                    for _ in 0..<512 {
                        guard let leg = path.next(from: position, after: previous, now: now,
                                                  keepExploring: true, random: random) else { break }
                        XCTAssertTrue([DesktopRoam.Route.explore, .return].contains(leg.route))
                        XCTAssertTrue(screen.contains(CGRect(origin: leg.target, size: pet)))
                        XCTAssertNotEqual(position, leg.target)
                        previous = leg.route
                        position = leg.target
                        peak = max(peak, position.y)
                        now += leg.gait.durationMs / (1_000 * speed)
                    }
                    XCTAssertEqual(previous, .return)
                    XCTAssertGreaterThan(peak, path.bounds.midY)
                    XCTAssertEqual(position.y, screen.minY)
                    XCTAssertTrue((240...300).contains(now - start), "Duration = \(now-start)s at speed \(speed)")
                }
            }
        }
    }
}
