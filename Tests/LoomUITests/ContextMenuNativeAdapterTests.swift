import AppKit
import LoomUI
import XCTest

final class ContextMenuNativeAdapterTests: XCTestCase {
    func testNativeImagesKeepOriginalIdentityAndSize() throws {
        let original = NSImage(size: CGSize(width: 14, height: 18))
        let image = LoomImage(original)
        let item = ContextMenuItem("Action", image: image)
        item.templateImage = image
        item.stateOnImage = image
        item.lockImage = image

        for native in [item.image, item.templateImage, item.stateOnImage, item.lockImage] {
            XCTAssertTrue(native?.nsImage === original)
        }

        original.size = CGSize(width: 21, height: 17)
        for icon in [item.menuItemIcon, item.menuItemTemplateIcon, item.menuItemStateOnIcon, item.menuItemLockIcon] {
            XCTAssertEqual(icon?.size, original.size)
        }

        item.image = nil
        XCTAssertNil(item.menuItemIcon)
        XCTAssertNil(item.image)
        XCTAssertTrue(item.templateImage?.nsImage === original)
    }
    func testPortablePixelIconKeepsStableNativeImage() throws {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: 255, count: 16) as CFData))
        let pixels = try XCTUnwrap(CGImage(width: 2, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 8,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let item = ContextMenuItem("Action")
        item.menuItemIcon = LoomMenuIcon(pixels, size: CGSize(width: 1, height: 1))
        let native = try XCTUnwrap(item.image?.nsImage)

        XCTAssertTrue(item.image?.nsImage === native)
        XCTAssertEqual(native.size, CGSize(width: 1, height: 1))
        XCTAssertTrue(item.menuItemIcon?.pixels === pixels)
        native.size = CGSize(width: 3, height: 2)
        XCTAssertTrue(item.image?.nsImage === native)
        XCTAssertEqual(item.menuItemIcon?.size, native.size)
        XCTAssertTrue(item.menuItemIcon?.pixels === pixels)
    }
}
