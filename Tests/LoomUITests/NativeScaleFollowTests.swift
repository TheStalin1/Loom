import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NativeScaleFollowTests: LoomUITestCase {
    static let behaviour = [
        "a hosted native of a view with nativesFollowAncestorScale is placed at its unscaled frame and scaled about the same point as the ancestor that scales, with no animation involved",
        "inside a ScrollView that hosts its natives the scale lands on the media container, so the rows and the natives scale together",
        "going back to scale 1 restores the identity transform",
        "a view that does not opt in places natives as before (at the scaled frame, no transform)",
    ]

    private func makeView(_ source: String, follows: Bool, scrolls: Bool) throws -> LoomView {
        let view = try loomView(source, width: 300, height: 400, encoded: true)
        view.structuralAnimation = 0
        view.hostedViewsFollowScroll = scrolls
        view.mediaFollowsScroll = scrolls
        view.nativesFollowAncestorScale = follows
        view.media = { _, _ in EmptyControl(followsMotion: true) }
        keepWindow(view, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private static let scrolled = """
    state pinch = 1
    state settle = 0
    ZStack(alignment: .topLeading) {
        ScrollView {
            List(spacing: 0) { for r in [1, 2, 3] key r { ZStack(alignment: .topLeading) { Rect().fill("#3366cc").frame(width: 100, height: 50).id("d\\(r)"); Media("row:\\(r)").frame(width: 100, height: 50).id("m\\(r)") }.frame(height: 50).fillWidth() } }
        }.fillWidth().fillHeight().id("feed")
    }.fillWidth().fillHeight().scale(pinch).animation(duration: settle, curve: "easeOut").id("page")
    """

    private static let direct = """
    state pinch = 1
    ZStack(alignment: .topLeading) {
        Rect().fill("#3366cc").frame(width: 100, height: 50).id("d1")
        Media("row:1").frame(width: 100, height: 50).id("m1")
    }.fillWidth().fillHeight().scale(pinch).id("page")
    """

    private func frame(of layer: CALayer, in view: LoomView) throws -> CGRect {
        layer.convert(layer.bounds, to: try XCTUnwrap(view.layer))
    }

    func testScaleLandsOnTheMediaContainerOfAScrollingPage() throws {
        let view = try makeView(Self.scrolled, follows: true, scrolls: true)
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(container.layer).transform))
        for pinch in [0.9, 1.04] {
            view.runtime.set("pinch", .double(pinch))
            view.updateNow()
            let scaled = try XCTUnwrap(container.layer).transform
            XCTAssertEqual(scaled.m11, CGFloat(pinch), accuracy: 0.0001)
            XCTAssertEqual(scaled.m22, CGFloat(pinch), accuracy: 0.0001)
            let native = try XCTUnwrap(natives(view).first { $0.frame.minY == 0 })
            let drawn = try XCTUnwrap(view.element(id: "d1")?.renderObject as? CALayer)
            let drawnFrame = try frame(of: drawn, in: view)
            let nativeFrame = try frame(of: try XCTUnwrap(native.layer), in: view)
            XCTAssertEqual(nativeFrame.minX, drawnFrame.minX, accuracy: 0.01)
            XCTAssertEqual(nativeFrame.minY, drawnFrame.minY, accuracy: 0.01)
            XCTAssertEqual(nativeFrame.width, drawnFrame.width, accuracy: 0.01)
            XCTAssertEqual(nativeFrame.height, drawnFrame.height, accuracy: 0.01)
            XCTAssertTrue(natives(view).allSatisfy { CATransform3DIsIdentity($0.layer?.transform ?? CATransform3DIdentity) })
        }
        view.runtime.set("pinch", .double(1))
        view.updateNow()
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(container.layer).transform))
    }

    func testScaleLandsOnADirectNative() throws {
        let view = try makeView(Self.direct, follows: true, scrolls: false)
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(native.layer).transform))
        for pinch in [1.04, 0.96] {
            view.runtime.set("pinch", .double(pinch))
            view.updateNow()
            let drawn = try XCTUnwrap(view.element(id: "d1")?.renderObject as? CALayer)
            let drawnFrame = try frame(of: drawn, in: view)
            let nativeFrame = try frame(of: try XCTUnwrap(native.layer), in: view)
            XCTAssertEqual(try XCTUnwrap(native.layer).transform.m11, CGFloat(pinch), accuracy: 0.0001)
            XCTAssertEqual(nativeFrame.minX, drawnFrame.minX, accuracy: 0.01)
            XCTAssertEqual(nativeFrame.minY, drawnFrame.minY, accuracy: 0.01)
            XCTAssertEqual(nativeFrame.width, drawnFrame.width, accuracy: 0.01)
        }
        view.runtime.set("pinch", .double(1))
        view.updateNow()
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(native.layer).transform))
    }

    func testTheAnimatedReturnToScaleOneIsMirroredOntoTheMediaContainer() throws {
        let view = try makeView(Self.scrolled, follows: true, scrolls: true)
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        view.runtime.set("pinch", .double(0.96))
        view.updateNow()
        XCTAssertEqual(try XCTUnwrap(container.layer).transform.m11, 0.96, accuracy: 0.0001)
        CATransaction.flush()
        view.runtime.set("settle", .double(0.18))
        view.runtime.set("pinch", .double(1))
        view.updateNow()
        let layer = try XCTUnwrap(container.layer)
        XCTAssertTrue(CATransform3DIsIdentity(layer.transform))
        let page = try XCTUnwrap(view.element(id: "page")?.renderObject as? CALayer)
        XCTAssertFalse((page.animationKeys() ?? []).isEmpty)
        let mirrored = (layer.animationKeys() ?? []).filter { $0.hasPrefix(LoomNativeFollow.keyPrefix) }
        XCTAssertFalse(mirrored.isEmpty, "\(layer.animationKeys() ?? [])")
        let animation = try XCTUnwrap(mirrored.first.flatMap { layer.animation(forKey: $0) } as? CAPropertyAnimation)
        XCTAssertEqual(animation.keyPath, "transform")
    }

    func testANativeThatDoesNotOptInIsLeftAlone() throws {
        let view = try makeView(Self.direct, follows: false, scrolls: false)
        view.runtime.set("pinch", .double(0.9))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertTrue(CATransform3DIsIdentity(native.layer?.transform ?? CATransform3DIdentity))
        let scrolled = try makeView(Self.scrolled, follows: false, scrolls: true)
        scrolled.runtime.set("pinch", .double(0.9))
        scrolled.updateNow()
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap(scrolled.mediaContainers.values.first?.layer).transform))
    }
}
