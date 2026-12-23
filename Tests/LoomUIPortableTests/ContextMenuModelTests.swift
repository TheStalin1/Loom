import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import LoomCore
import LoomUI
import XCTest

final class ContextMenuModelTests: XCTestCase {
    private final class Menu: ContextMenuSource {
        let presentationPalette: AnyObject = NSObject()
        var items: [ContextMenuItem]
        weak var parentItem: ContextMenuItem?
        private(set) var refreshes = 0

        init(_ items: [ContextMenuItem], parent: ContextMenuItem? = nil) {
            self.items = items
            parentItem = parent
            for item in items { item.owningMenu = self }
        }

        func refresh() { refreshes += 1 }
    }

    func testNestedMenuKeepsItemsAndCommands() throws {
        let parent = ContextMenuItem("Actions")
        var invocations = 0
        let child = ContextMenuItem("Delete", handler: { invocations += 1 }, destructive: true, keyEquivalent: .cmdr)
        let menu = Menu([parent])
        let submenu = Menu([child], parent: parent)
        parent.childMenu = submenu

        let restored = try XCTUnwrap(menu.items.first?.childMenu?.items.first)
        XCTAssertTrue(restored === child)
        XCTAssertTrue(submenu.parentItem === parent)
        XCTAssertTrue(restored.owningMenu === submenu)
        XCTAssertEqual(restored.title, "Delete")
        XCTAssertEqual(restored.keyEquivalentValue, .cmdr)
        XCTAssertTrue(restored.destructive)
        restored.keyEquivalent = "r"
        restored.keyEquivalentModifierMask = [.command, .shift]
        restored.isEnabled = false
        XCTAssertFalse(restored.entry.enabled)
        XCTAssertEqual(restored.keyEquivalent, "r")
        XCTAssertEqual(restored.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertEqual(submenu.refreshes, 3)
        restored.handler?()
        XCTAssertEqual(invocations, 1)
    }

    private final class AttachedItem: ContextMenuItem {
        private(set) var attachments = 0
        override func didAttachToMenu() { attachments += 1 }
    }

    func testMenuModelRetainsVisibilityAndAttachmentSemantics() {
        let fullTitle = String(repeating: "A", count: 40)
        let item = AttachedItem(fullTitle, state: .on)
        let menu = Menu([item, .separator()])
        XCTAssertEqual(item.title, String(repeating: "A", count: 30) + "…")
        XCTAssertTrue(item.isEqual(ContextMenuItem(fullTitle, state: .on)))
        XCTAssertFalse(item.isEqual(ContextMenuItem(fullTitle, state: .off)))
        XCTAssertEqual(item.attachments, 1)
        item.owningMenu = menu
        XCTAssertEqual(item.attachments, 1)
        item.isHidden = true
        XCTAssertTrue(item.isHidden)
        XCTAssertEqual(menu.refreshes, 1)
        XCTAssertTrue(menu.items.last?.isSeparatorItem == true)
        item.owningMenu = nil
        item.owningMenu = menu
        XCTAssertEqual(item.attachments, 2)
    }

    func testIconSurvivesNestedMenuAndKeepsLogicalSize() throws {
        #if canImport(CoreGraphics)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: 255, count: 16) as CFData))
        let pixels = try XCTUnwrap(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        #else
        let pixels = try XCTUnwrap(LoomPixelImage(width: 2, height: 2, bytesPerRow: 8, pixels: Array(repeating: 255, count: 16)))
        #endif
        let icon = LoomMenuIcon(pixels, size: CGSize(width: 1, height: 1))
        let parent = ContextMenuItem("Actions")
        let child = ContextMenuItem("Delete", destructive: true, keyEquivalent: .cmdr)
        child.menuItemIcon = icon
        let submenu = Menu([child], parent: parent)
        parent.childMenu = submenu
        let menu = Menu([parent])

        let restored = try XCTUnwrap(menu.items.first?.childMenu?.items.first?.menuItemIcon)
        XCTAssertTrue(restored.pixels === pixels)
        XCTAssertEqual(restored.size, CGSize(width: 1, height: 1))
        #if !canImport(CoreGraphics)
        XCTAssertTrue(child.image?.pixels === pixels)
        child.image = nil
        #else
        child.menuItemIcon = nil
        #endif
        XCTAssertNil(child.menuItemIcon)
        XCTAssertEqual(submenu.refreshes, 1)
    }

    private final class Presenter: LoomMenuPresenting {
        var menuFrame: CGRect?
        var entries: [LoomMenuEntry] = []
        var key: String?
        var closed = false

        func update(source: AnyObject, entries: [LoomMenuEntry]) { self.entries = entries }
        func invokeKeyEquivalent(_ key: String) { self.key = key }
        func close() { closed = true }
    }

    func testPortablePresenterContractReceivesNestedEntries() {
        let host = Presenter()
        #if os(Linux) || os(Windows)
        let presenter: any LoomMenuPresenter = host
        #else
        let presenter: any LoomMenuPresenting = host
        #endif
        let nested = LoomMenuEntry(title: "Actions", submenu: [
            LoomMenuEntry(title: "Delete", key: "⌘R")
        ])
        presenter.update(source: host, entries: [nested])
        presenter.invokeKeyEquivalent("⌘R")
        presenter.close()
        XCTAssertEqual(host.entries.first?.submenu.first?.key, "⌘R")
        XCTAssertEqual(host.key, "⌘R")
        XCTAssertTrue(host.closed)
    }
}
