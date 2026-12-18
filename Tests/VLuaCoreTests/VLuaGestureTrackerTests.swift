import XCTest
@testable import VLuaCore

/// Pure state-machine tests for the touch bookkeeping used by OnScreenWidgetView.
final class VLuaGestureTrackerTests: XCTestCase {
    private final class DummyTouch {}
    // Keep the dummy touch objects alive: ObjectIdentifier of a deallocated
    // temporary can be reused by the next allocation and alias another touch.
    private let touchA = DummyTouch()
    private let touchB = DummyTouch()
    private let touchUnknown = DummyTouch()
    private var a: ObjectIdentifier { ObjectIdentifier(touchA) }
    private var b: ObjectIdentifier { ObjectIdentifier(touchB) }
    private var unknown: ObjectIdentifier { ObjectIdentifier(touchUnknown) }

    func testDuplicateBeganAndUnknownTouchesAreIgnored() {
        let tracker = VLuaGestureTracker()
        XCTAssertTrue(tracker.began(a, x: 10, y: 20))
        XCTAssertFalse(tracker.began(a, x: 99, y: 99), "same touch must not fire on_down again")
        XCTAssertEqual(tracker.count, 1)
        XCTAssertNil(tracker.moved(unknown, x: 1, y: 1))
        XCTAssertFalse(tracker.ended(unknown), "unknown touch must not remove active touches")
        XCTAssertFalse(tracker.cancelled(unknown))
        XCTAssertEqual(tracker.count, 1)
        XCTAssertTrue(tracker.ended(a))
        XCTAssertFalse(tracker.ended(a), "second end must not fire on_up again")
        XCTAssertTrue(tracker.isEmpty)
    }

    func testMovedReturnsDeltaOnlyWhenCoordinatesChange() {
        let tracker = VLuaGestureTracker()
        XCTAssertTrue(tracker.began(a, x: 100, y: 200))
        XCTAssertNil(tracker.moved(a, x: 100, y: 200), "no movement -> no move command")
        let first = tracker.moved(a, x: 90, y: 180)
        XCTAssertEqual(first?.dx ?? .nan, -10, accuracy: 1e-9)
        XCTAssertEqual(first?.dy ?? .nan, -20, accuracy: 1e-9)
        let back = tracker.moved(a, x: 90.5, y: 180)
        XCTAssertEqual(back?.dx ?? .nan, 0.5, accuracy: 1e-9)
        XCTAssertEqual(back?.dy ?? 0, 0, accuracy: 1e-9)
    }

    func testOnlyLastFingerEndOrCancelFiresCallback() {
        let tracker = VLuaGestureTracker()
        XCTAssertTrue(tracker.began(a, x: 0, y: 0))
        XCTAssertFalse(tracker.began(b, x: 10, y: 10))
        XCTAssertFalse(tracker.ended(a), "first finger lifting != widget release")
        XCTAssertEqual(tracker.count, 1)
        XCTAssertTrue(tracker.ended(b), "last finger lifting fires on_up")
        XCTAssertTrue(tracker.isEmpty)

        XCTAssertTrue(tracker.began(a, x: 0, y: 0))
        XCTAssertFalse(tracker.began(b, x: 10, y: 10), "second finger must not fire on_down")
        XCTAssertFalse(tracker.cancelled(a))
        XCTAssertTrue(tracker.cancelled(b), "last cancelled touch fires on_cancel")
        XCTAssertTrue(tracker.isEmpty)
    }

    func testResetDropsStuckTouchesAfterViewReload() {
        let tracker = VLuaGestureTracker()
        XCTAssertTrue(tracker.began(a, x: 1, y: 2))
        XCTAssertFalse(tracker.began(b, x: 3, y: 4))
        tracker.reset()
        XCTAssertTrue(tracker.isEmpty)
        XCTAssertEqual(tracker.count, 0)
        XCTAssertNil(tracker.moved(a, x: 5, y: 6))
        XCTAssertTrue(tracker.began(a, x: 0, y: 0), "fresh touch after reset fires on_down")
    }
}
