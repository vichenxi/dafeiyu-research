import CoreGraphics
import XCTest
@testable import BigFishCore

final class SleepNoseBubbleTests: XCTestCase {
    let rect = CGRect(x:39, y:71, width:206, height:172)

    func testTracksVisibleBubbleAndIgnoresCorners() throws {
        XCTAssertNil(SleepNoseBubble.pose(frame:0,count:84,in:rect,mirrored:false))
        XCTAssertNil(SleepNoseBubble.pose(frame:19,count:84,in:rect,mirrored:false))
        let full = try XCTUnwrap(SleepNoseBubble.pose(frame:83,count:84,in:rect,mirrored:false))
        XCTAssertEqual(full.center.x,rect.minX + 213/2,accuracy:0.0001)
        XCTAssertEqual(full.center.y,rect.minY + 221/2,accuracy:0.0001)
        XCTAssertEqual(full.radius,5.5,accuracy:0.0001)
        XCTAssertTrue(full.contains(full.center))
        XCTAssertFalse(full.contains(CGPoint(x:full.center.x+full.radius,y:full.center.y+full.radius)))
        XCTAssertFalse(full.contains(CGPoint(x:full.center.x+full.radius+2,y:full.center.y)))
    }

    func testMirrorScaleAndRotationFollowPet() throws {
        let left = try XCTUnwrap(SleepNoseBubble.pose(frame:83,count:84,in:rect,mirrored:false))
        let right = try XCTUnwrap(SleepNoseBubble.pose(frame:83,count:84,in:rect,mirrored:true))
        XCTAssertEqual(left.center.x+right.center.x,rect.midX*2,accuracy:0.0001)
        XCTAssertEqual(left.center.y,right.center.y,accuracy:0.0001)
        let rotated = try XCTUnwrap(SleepNoseBubble.pose(frame:83,count:84,in:rect,mirrored:true,angle:90))
        XCTAssertEqual(rotated.center.x,rect.midX-(right.center.y-rect.midY),accuracy:0.0001)
        XCTAssertEqual(rotated.center.y,rect.midY+(right.center.x-rect.midX),accuracy:0.0001)
        let scaled = try XCTUnwrap(SleepNoseBubble.pose(frame:83,count:84,in:CGRect(origin:.zero,size:CGSize(width:412,height:344)),mirrored:false))
        XCTAssertEqual(scaled.radius,left.radius*2,accuracy:0.0001)
        let newRect = CGRect(x:74,y:88,width:412,height:344)
        let anchored = left.anchored(from:rect,to:newRect)
        XCTAssertEqual(anchored.center.x,newRect.minX+213,accuracy:0.0001)
        XCTAssertEqual(anchored.center.y,newRect.minY+221,accuracy:0.0001)
        XCTAssertTrue(anchored.contains(anchored.center))
    }

    func testRegrowthAtHeldPoseAndReducedMotion() throws {
        func pose(_ t: Double, reduced: Bool = false) -> SleepNoseBubble? {
            SleepNoseBubble.pose(frame:83,count:84,in:rect,mirrored:false,sincePop:t,reducedMotion:reduced)
        }
        XCTAssertNil(pose(0))
        XCTAssertNil(pose(0.55))
        let growing = try XCTUnwrap(pose(1.3))
        let full = try XCTUnwrap(pose(SleepNoseBubble.restoreDuration))
        XCTAssertLessThan(growing.radius,full.radius)
        XCTAssertTrue(full.contains(full.center))
        XCTAssertNil(pose(1.5,reduced:true))
        XCTAssertEqual(try XCTUnwrap(pose(1.8,reduced:true)).radius,full.radius,accuracy:0.0001)
    }
}
