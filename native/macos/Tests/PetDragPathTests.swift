import CoreGraphics
import XCTest
@testable import BigFishCore

final class PetDragPathTests: XCTestCase {
    let screen = CGRect(x: -1600, y: 200, width: 1600, height: 900)
    let center = CGPoint(x: -800, y: 650)

    func classify(_ points: [CGPoint]) -> PetDragPath.Result {
        var path = PetDragPath(start: points[0])
        for p in points.dropFirst().dropLast() { path.visit(p) }
        let end = points.last!
        let pet = CGRect(x: end.x - 75, y: end.y - 60, width: 150, height: 120)
        return path.finish(pet: pet, screen: screen)
    }

    func loop(radius: CGFloat = 100, turns: CGFloat = 1, samples: Int = 36) -> [CGPoint] {
        (0...samples).map { i in
            let angle = 2 * .pi * turns * CGFloat(i) / CGFloat(samples)
            return CGPoint(x: center.x + 1.5 * radius * cos(angle), y: center.y + radius * sin(angle))
        }
    }

    func testFreehandLoopsBothDirectionsAndCounts() {
        let one = classify(loop(turns: 0.96))
        XCTAssertEqual(one.gesture, .circlePlay)
        XCTAssertEqual(one.circles, 1)
        XCTAssertEqual(classify(loop(turns: -1)).circles, 1)
        XCTAssertEqual(classify(loop(turns: 2, samples: 160)).circles, 2)
        XCTAssertEqual(classify(loop(radius: 300, turns: -2, samples: 1800)).circles, 2)
        XCTAssertEqual(classify(loop(radius: 48)).gesture, .circlePlay)
    }

    func testWideCircuitAndCornerExitPreferPlay() {
        let a = CGPoint(x: -1500, y: 280), b = CGPoint(x: -100, y: 280)
        let c = CGPoint(x: -100, y: 1020), d = CGPoint(x: -1500, y: 1020)
        XCTAssertEqual(classify([a, b, c, d, a]).gesture, .circlePlay)
        XCTAssertEqual(classify([a] + loop() + [d]).gesture, .circlePlay)
    }

    func testFourCornersRequireMovingFarEnoughOnBothAxesOfTheScreen() {
        for x in [-1500.0, -110.0] {
            for y in [290.0, 1020.0] {
                let near = CGPoint(x: x, y: y)
                XCTAssertEqual(classify([center, near]).gesture, .cornerPull)
                let nudge = classify([near, CGPoint(x: x+22, y: y+12)])
                XCTAssertEqual(nudge.gesture, .reposition)
                XCTAssertFalse(nudge.longMove)
            }
        }
        let side = classify([center, CGPoint(x: -1400, y: 650)])
        XCTAssertEqual(side.gesture, .reposition)
        XCTAssertTrue(side.longMove)
        XCTAssertEqual(classify([center, CGPoint(x: -800, y: 1040)]).gesture, .reposition)
    }

    func testPartialArcsTinyLoopsAndShakingAreNotPlay() {
        XCTAssertEqual(classify(loop(turns: 0.78)).gesture, .reposition)
        XCTAssertEqual(classify(loop(radius: 15, turns: 3)).gesture, .reposition)
        let arc = loop(turns: 0.6)
        XCTAssertEqual(classify(arc + arc.reversed()).gesture, .reposition)
        let shakes = (0...200).map { CGPoint(x: $0 % 2 == 0 ? -1000 : -600, y: 500 + $0) }
        XCTAssertEqual(classify(shakes).gesture, .reposition)
        XCTAssertEqual(classify([center, center]).gesture, .reposition)
    }
}

extension PetDragPathTests {
    func testFlightBanksBeforeReleaseWithoutChangingScoring() {
        for sign: CGFloat in [-1,1] {
            let points = loop(turns:sign)
            var path = PetDragPath(start:points[0])
            for p in points[1...6] { path.visit(p) }
            XCTAssertFalse(path.isBanking)
            for p in points[7...23] { path.visit(p) }
            XCTAssertTrue(path.isBanking)
            XCTAssertEqual(classify(Array(points.prefix(24))).gesture,.reposition)
            XCTAssertEqual(classify(points).gesture,.circlePlay)
        }
        var path = PetDragPath(start:.zero)
        for i in 1...140 {
            path.visit(CGPoint(x:i*4, y:i*5))
            XCTAssertFalse(path.isBanking)
        }
    }
}
