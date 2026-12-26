import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RaisedPlacementTests: XCTestCase {
    @MainActor func testUnmovedRaisedLayersOpenNoTransaction() throws {
        let view = try loomView("""
        state label = "a"
        state gap = 10
        VStack(alignment: .leading) {
            Text(label).frame(height: gap)
            ZStack {
                Media("player").frame(width: 60, height: 40)
                Text("over").aboveNatives().id("over")
            }
        }
        """, width: 200, height: 200, trust: .app)
        view.media = { _, _ in EmptyControl(layerBacked: true) }
        let window = makeWindow(view, deferred: true)
        defer { window.close() }
        view.updateNow()
        XCTAssertFalse(view.renderer.raised.isEmpty)
        let placed = view.renderer.placements
        view.runtime.set("label", .string("b"))
        view.updateNow()
        view.updateNow()
        XCTAssertEqual(view.renderer.placements, placed, "updates that leave the raised layer where it is open no Core Animation transaction for it")
        view.runtime.set("gap", .double(30))
        view.updateNow()
        let over = try XCTUnwrap(view.element(id: "over"))
        let layer = try XCTUnwrap(over.renderObject as? CALayer)
        let drawn = layer.convert(layer.bounds, to: view.layer)
        XCTAssertEqual(drawn.minY, view.rect(of: over).minY, accuracy: 0.001, "a raised layer still follows its element when it moves")
    }
}
