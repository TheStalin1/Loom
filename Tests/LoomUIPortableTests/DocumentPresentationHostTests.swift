#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomUI

final class DocumentPresentationHostTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private func modal() throws -> LoomDocumentModalView {
        let document = try LoomCompiler.compile("""
        state count = 1
        VStack { Rect().frame(width: count * 10, height: 24).id("body") }
        """)
        let chrome = LoomDocumentModal.Chrome(document: document, state: ["count": .int(3)], context: LoomUIContext(theme: .light, localize: { $0 }))
        return LoomDocumentModalView(frame: CGRect(x: 12, y: 30, width: 140, height: 120), chrome: chrome, measurer: Measurer())
    }

    func testHeadlessHostPresentsDocumentWithInitialStateAndDismisses() throws {
        let host = LoomPresentationHost(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let document = try modal()
        XCTAssertFalse(host.presentModal(document))
        host.attachToWindow(screenOrigin: CGPoint(x: 100, y: 200))
        XCTAssertTrue(host.presentModal(document))
        XCTAssertFalse(host.presentModal(document))
        XCTAssertEqual(host.presented.count, 1)
        XCTAssertTrue(host.childHosts.first === document.containerHost)
        XCTAssertEqual(document.session.runtime.value(of: "count"), .int(3))
        var body: Element?
        document.session.runtime.root.forEachDescendant { if $0.style.id == "body" { body = $0 } }
        XCTAssertEqual(try XCTUnwrap(body).frame.width, 30)
        XCTAssertTrue(document.containerHost.isAttachedToWindow)

        let anchor = InteractionContentAnchor(host: document.containerHost)
        let resolved = try XCTUnwrap(anchor.resolve())
        XCTAssertEqual(resolved.screenFrame, CGRect(x: 112, y: 230, width: 140, height: 120))
        XCTAssertEqual(resolved.frame(in: host), document.containerHost.frame)

        XCTAssertTrue(host.dismissModal(document))
        XCTAssertFalse(host.dismissModal(document))
        XCTAssertFalse(anchor.isAttached)
        XCTAssertNil(anchor.resolve())
        XCTAssertTrue(host.childHosts.isEmpty)
    }

    func testHeadlessModalReceivesRealThemeAndContextEnvironment() throws {
        var theme = LoomTheme.dark
        LoomThemeStyle(fontSizes: ["body": 23]).apply(to: &theme)
        var context = LoomUIContext(theme: theme, localize: { "<" + $0 + ">" })
        context.locale = Locale(identifier: "de_DE")
        context.timeZone = TimeZone(identifier: "Asia/Dubai")
        context.format = { key, args in "\(key):\(args.count)" }
        let document = try LoomCompiler.compile("Rect()")
        let chrome = LoomDocumentModal.Chrome(document: document, state: [:], context: context)
        let modal = LoomDocumentModalView(frame: CGRect(x: 0, y: 0, width: 200, height: 200), chrome: chrome, measurer: Measurer())
        let host = LoomPresentationHost(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        host.attachToWindow(screenOrigin: .zero)
        XCTAssertTrue(host.presentModal(modal))
        let environment = try XCTUnwrap(modal.session.runtime.environment as? ContextEnvironment)
        XCTAssertEqual(environment.theme.identity, theme.identity)
        XCTAssertEqual(environment.localized("Title"), "<Title>")
        XCTAssertEqual(environment.formatted("Count", [.int(2)]), "Count:1")
        XCTAssertEqual(environment.loomLocale.identifier, "de_DE")
        XCTAssertEqual(environment.loomTimeZone.identifier, "Asia/Dubai")
        XCTAssertEqual(environment.loomTextFont(style: "body", weight: nil, size: nil)?.pointSize, 23)
        XCTAssertTrue(host.dismissModal(modal))
    }

    func testReparentingDetachesOldModalAndRejectsCycles() throws {
        let first = LoomPresentationHost(frame: .zero)
        first.attachToWindow(screenOrigin: .zero)
        let second = LoomPresentationHost(frame: .zero)
        second.attachToWindow(screenOrigin: CGPoint(x: 20, y: 20))
        let document = try modal()
        XCTAssertTrue(first.presentModal(document))
        XCTAssertTrue(second.presentModal(document))
        XCTAssertTrue(first.presented.isEmpty)
        XCTAssertFalse(document.containerHost.presentModal(document))

        let nested = try modal()
        XCTAssertTrue(document.containerHost.presentModal(nested))
        XCTAssertFalse(nested.containerHost.presentModal(document))
        XCTAssertTrue(second.dismissModal(document))
        XCTAssertFalse(nested.containerHost.isAttachedToWindow)
    }

    func testAnchorSnapshotIsCapturedAndHandoffConsumesItOnce() throws {
        let root = LoomPresentationHost(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        root.attachToWindow(screenOrigin: CGPoint(x: 4, y: 5))
        let document = try modal()
        XCTAssertTrue(root.presentModal(document))
        let host = document.containerHost
        let region = CGRect(x: 0, y: 0, width: 2, height: 2)
        #if canImport(CoreGraphics)
        let context = CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let image = try XCTUnwrap(context?.makeImage())
        #else
        let image = try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: [UInt8](repeating: 255, count: 16)))
        #endif
        host.capture = { rect in
            XCTAssertEqual(rect, region)
            return image
        }
        let anchor = InteractionContentAnchor(region: { .init(host: host, rect: region) })
        let resolved = try XCTUnwrap(anchor.resolve())
        let snapshot = try XCTUnwrap(resolved.snapshotImage())
        XCTAssertTrue(snapshot === image)
        LoomModalMorphContext.register(image: snapshot, screenRect: resolved.screenFrame)
        defer { LoomModalMorphContext.clear() }
        XCTAssertTrue(LoomModalMorphContext.hasSnapshot)
        XCTAssertTrue(LoomModalMorphContext.consumeSnapshot()?.image === image)
        XCTAssertNil(LoomModalMorphContext.consumeSnapshot())
    }

    func testMorphContextRoutesWeakAttachedOwnersAndRegion() throws {
        let root = LoomPresentationHost(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        root.attachToWindow(screenOrigin: .zero)
        let document = try modal()
        root.presentModal(document)
        let host = document.containerHost
        let region = InteractionContentAnchor.Region(host: host, rect: CGRect(x: 4, y: 5, width: 20, height: 30))
        LoomModalMorphContext.withRegion({ region }) {
            XCTAssertTrue(LoomModalMorphContext.currentRegion?()?.view === host)
            LoomModalMorphContext.withSource(host: host) {
                XCTAssertTrue(LoomModalMorphContext.current?() === host)
            }
            XCTAssertNil(LoomModalMorphContext.current)
        }
        XCTAssertNil(LoomModalMorphContext.currentRegion)
        LoomModalMorphContext.registerOwner(host)
        XCTAssertTrue(LoomModalMorphContext.consumeOwner() === host)
        XCTAssertNil(LoomModalMorphContext.consumeOwner())
        LoomModalMorphContext.registerOwner(host)
        root.dismissModal(document)
        XCTAssertNil(LoomModalMorphContext.consumeOwner())
    }
}
#endif
