import XCTest
@testable import LoomUI

final class DocumentModalReadinessTests: XCTestCase {
    func testSynchronousReadinessKeepsTheSubscriptionUntilDismissal() {
        let readiness = DocumentModalReadiness()
        var presentations = 0
        var cancellations = 0
        readiness.start { ready in
            ready()
            ready()
            return { cancellations += 1 }
        } present: {
            presentations += 1
        }
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(cancellations, 0)
        readiness.cancel()
        XCTAssertFalse(readiness.canStart)
        XCTAssertEqual(cancellations, 1)
    }

    func testSynchronousPresentationCanDismissBeforeSubscriptionReturns() {
        let readiness = DocumentModalReadiness()
        var events: [String] = []
        readiness.start { ready in
            ready()
            events.append("subscribed")
            return { events.append("cancelled") }
        } present: {
            events.append("presented")
            readiness.cancel()
        }
        XCTAssertEqual(events, ["presented", "subscribed", "cancelled"])
        readiness.cancel()
        XCTAssertEqual(events.count, 3)
    }

    func testRepeatedShowAndReentrantReadinessPresentOnce() {
        let readiness = DocumentModalReadiness()
        var notify: (() -> Void)?
        var presentations = 0
        var cancellations = 0
        func show() {
            readiness.start { ready in
                XCTAssertNil(notify)
                notify = ready
                return { cancellations += 1 }
            } present: {
                presentations += 1
                if presentations == 1 { notify?() }
            }
        }
        XCTAssertTrue(readiness.canStart)
        show()
        XCTAssertFalse(readiness.canStart)
        show()
        XCTAssertEqual(presentations, 0)
        notify?()
        notify?()
        show()
        XCTAssertEqual(presentations, 1)
        XCTAssertEqual(cancellations, 0)
        readiness.cancel()
        XCTAssertFalse(readiness.canStart)
        XCTAssertEqual(cancellations, 1)
    }

    func testDismissalIgnoresReadinessDuringAndAfterCancellation() {
        let readiness = DocumentModalReadiness()
        var notify: (() -> Void)?
        var cancellations = 0
        readiness.start { ready in
            notify = ready
            return {
                cancellations += 1
                ready()
            }
        } present: {
            XCTFail("A closing modal must not present")
        }
        readiness.cancel()
        notify?()
        readiness.cancel()
        XCTAssertEqual(cancellations, 1)
    }

    func testDismissalBeforeShowPreventsSubscription() {
        let readiness = DocumentModalReadiness()
        readiness.cancel()
        readiness.start { _ in
            XCTFail("A dismissed modal must not subscribe")
            return {}
        } present: {
            XCTFail("A dismissed modal must not present")
        }
    }
}
