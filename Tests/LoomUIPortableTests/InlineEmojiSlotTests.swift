import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class InlineEmojiSlotTests: XCTestCase {
    private typealias Item = (rect: CGRect, id: String, spoiler: Bool)

    private final class Icon: LoomInlineMedia, LoomNativeContentProvider {
        let firstLayer = LoomPlatformLayer()
        var nativeContent: LoomHostLayer { firstLayer.superlayer == nil ? firstLayer : LoomPlatformLayer() }
        var host: LoomHost?
        func setPlayable(_ playable: Bool) {}
        func attached(to host: LoomHost?) { self.host = host }
    }

    private final class Source: LoomImageSource {
        var media: [TintedArtwork] = []
        var icons: [Icon] = []
        var loads: [(name: String, show: (LoomPixelImage?, Bool) -> Void)] = []
        var cancelled: [String] = []

        func handles(_ name: String) -> Bool { name != "emoji:unknown" }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            loads.append((name, update))
            return LoomImageRequest { [weak self] in self?.cancelled.append(name) }
        }

        func inlineMedia(_ id: String, size: CGSize, tint: LoomColor) -> LoomInlineMedia? {
            if id.hasPrefix("image:") {
                icons.append(Icon())
                return icons.last
            }
            guard id.hasPrefix("play:") else { return nil }
            media.append(TintedArtwork(tint))
            return media.last
        }
    }

    private let parent = LoomPlatformLayer(), emoji = LoomInlineEmoji(), source = Source()
    private let black = LoomColor(red: 0, green: 0, blue: 0, alpha: 1), red = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let picture = LoomRaster.image(in: CGRect(x: 0, y: 0, width: 1, height: 1), scale: 1) { _ in }
    private var hasContents: [Bool] { emoji.layers.map { $0.layer.contents != nil } }
    private var opacities: [Float] { emoji.layers.map { $0.layer.opacity } }

    private func item(_ id: String, x: CGFloat = 0, side: CGFloat = 20, spoiler: Bool = false) -> Item { (CGRect(x: x, y: 0, width: side, height: side), id, spoiler) }

    @discardableResult
    private func update(_ items: [Item], at origin: CGPoint = .zero, tint: LoomColor? = nil, host: LoomHost? = nil, themed: ((String) -> LoomPixelImage?)? = nil) -> Bool {
        emoji.update(items, at: origin, in: parent, revealed: false, tint: tint ?? black, images: source, themed: themed, host: host)
    }

    private func deliver(_ load: Int) {
        source.loads[load].show(picture, true)
        LoomFrameCommit.drainInFrame()
    }

    func testAPlayingLayerGoesBeforeAPictureOfTheThemeAndThatBeforeANamedPicture() {
        var themed: [String] = []
        let needsPlayback = update([item("play:1"), item("theme:1", x: 20), item("42", x: 40), item("unknown", x: 60)]) {
            themed.append($0)
            return self.picture
        }
        XCTAssertTrue(needsPlayback)
        XCTAssertEqual(source.media.count, 1)
        XCTAssertTrue(emoji.layers[0].layer === source.media.first?.inlineLayer)
        XCTAssertEqual(themed, ["theme:1"])
        XCTAssertEqual(source.loads.map { $0.name }, ["emoji:42"])
        XCTAssertEqual(emoji.layers.map { $0.isKnown }, [true, true, true, false])
        XCTAssertEqual(hasContents, [false, true, false, false])
        deliver(0)
        XCTAssertEqual(hasContents, [false, true, true, false])
        XCTAssertEqual(parent.sublayers?.count, 4)
    }

    func testEmojiThatOnlyMoveKeepTheirLayersAndAskForNothing() {
        update([item("play:1"), item("42", x: 20)])
        let layers = emoji.layers.map { $0.layer }
        XCTAssertFalse(update([item("play:1", x: 5), item("42", x: 25)], at: CGPoint(x: 1, y: 7)))
        XCTAssertTrue(zip(layers, emoji.layers).allSatisfy { $0 === $1.layer })
        XCTAssertEqual(layers.map { $0.frame }, [CGRect(x: 6, y: 7, width: 20, height: 20), CGRect(x: 26, y: 7, width: 20, height: 20)])
        XCTAssertEqual([source.media.count, source.loads.count, source.cancelled.count], [1, 1, 0])
    }

    func testANewInkOrSizeAsksAgainAndLetsTheOldLayerGo() {
        update([item("play:1"), item("42", x: 20)])
        emoji.updatePlayback(visible: CGRect(x: 0, y: 0, width: 100, height: 100)) { $0 }
        update([item("play:1"), item("42", x: 20)], tint: red)
        XCTAssertEqual(source.media.map { $0.playback }, [[true, false], []])
        XCTAssertEqual(source.media.map { $0.tint }, [black, red])
        XCTAssertEqual(source.loads.count, 1)
        update([item("play:1", side: 30), item("42", x: 20, side: 30)], tint: red)
        XCTAssertEqual([source.media.count, source.loads.count], [3, 2])
        XCTAssertEqual(source.cancelled, ["emoji:42"])
        XCTAssertTrue(emoji.layers[0].layer === source.media.last?.inlineLayer)
        XCTAssertNil(source.media[0].inlineLayer?.superlayer)
        XCTAssertEqual(parent.sublayers?.count, 2)
    }

    func testAPictureThatComesTooLateIsNotShown() {
        update([item("42")])
        update([item("43")])
        deliver(0)
        XCTAssertEqual(hasContents, [false])
        deliver(1)
        XCTAssertEqual(hasContents, [true])
    }

    func testAPictureFromAnotherThreadIsShownOnTheMainOne() {
        update([item("42")])
        let sent = DispatchGroup()
        DispatchQueue.global().async(group: sent) { self.source.loads[0].show(self.picture, true) }
        sent.wait()
        XCTAssertEqual(hasContents, [false])
        for _ in 0..<20 where hasContents == [false] { _ = RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(hasContents, [true])
    }

    func testAClosedSpoilerHidesItsEmojiAndHoldsItStill() {
        let all = CGRect(x: 0, y: 0, width: 100, height: 100)
        update([item("play:1", spoiler: true), item("play:2", x: 20)])
        emoji.updatePlayback(visible: all) { $0 }
        XCTAssertEqual(opacities, [0, 1])
        XCTAssertEqual(source.media.map { $0.playback }, [[], [true]])
        XCTAssertTrue(update([item("play:1"), item("play:2", x: 20)]))
        emoji.updatePlayback(visible: all) { $0 }
        XCTAssertEqual(opacities, [1, 1])
        XCTAssertEqual(source.media.map { $0.playback }, [[true], [true]])
        XCTAssertFalse(update([item("play:1"), item("play:2", x: 20, spoiler: true)]))
        XCTAssertEqual(opacities, [1, 0])
        XCTAssertEqual(source.media.map { $0.playback }, [[true], [true, false]])
    }

    func testOnlyEmojiInsideTheVisibleRectPlay() {
        update([item("play:1"), item("play:2", x: 50)])
        func playing(in visible: CGRect?) -> [Bool?] {
            emoji.updatePlayback(visible: visible) { $0.offsetBy(dx: 0, dy: 100) }
            return source.media.map { $0.playback.last }
        }
        XCTAssertEqual(playing(in: CGRect(x: 0, y: 0, width: 100, height: 50)), [nil, nil])
        XCTAssertEqual(playing(in: CGRect(x: 0, y: 100, width: 30, height: 50)), [true, nil])
        XCTAssertEqual(playing(in: CGRect(x: 0, y: 100, width: 100, height: 50)), [true, true])
        XCTAssertEqual(playing(in: nil), [false, false])
    }

    func testRemovedEmojiStopAndLeaveTheirHost() {
        let host = LoomHostView(frame: .zero)
        update([item("play:1"), item("42", x: 20)], host: host)
        emoji.updatePlayback(visible: CGRect(x: 0, y: 0, width: 100, height: 100)) { $0 }
        XCTAssertTrue(source.media[0].attachedHost === host)
        update([item("play:1")], host: host)
        XCTAssertEqual(source.cancelled, ["emoji:42"])
        XCTAssertEqual(parent.sublayers?.count, 1)
        emoji.removeAll()
        XCTAssertNil(source.media[0].attachedHost)
        XCTAssertEqual(source.media[0].playback, [true, false])
        XCTAssertTrue(emoji.isEmpty)
        XCTAssertNil(source.media[0].inlineLayer?.superlayer)
    }

    func testAnIconThatOnlyProvidesItsContentIsShownAndKnowsItsHost() {
        let host = LoomHostView(frame: .zero)
        update([item("image:gem"), item("42", x: 20)], host: host)
        update([item("image:gem"), item("image:star", x: 20)], host: host)
        XCTAssertEqual(source.loads.map { $0.name }, ["emoji:42"])
        XCTAssertEqual(source.icons.count, 2)
        let layers = emoji.layers
        XCTAssertEqual(layers.count, 2)
        for (shown, icon) in zip(layers, source.icons) {
            XCTAssertTrue(shown.isKnown)
            XCTAssertTrue(shown.layer === icon.firstLayer)
            XCTAssertTrue(shown.layer.superlayer === parent)
            XCTAssertTrue(icon.host === host)
        }
        emoji.removeAll()
        XCTAssertTrue(source.icons.allSatisfy { $0.host == nil })
        XCTAssertTrue(layers.allSatisfy { $0.layer.superlayer == nil })
    }

    func testASpoilerCoversTheEmojiWhoseCenterItHolds() {
        let rect = CGRect(x: 10, y: 0, width: 20, height: 20)
        XCTAssertTrue(LoomInlineEmoji.isConcealed(rect, by: [CGRect(x: 0, y: 0, width: 5, height: 20), CGRect(x: 15, y: 0, width: 20, height: 20)]))
        XCTAssertFalse(LoomInlineEmoji.isConcealed(rect, by: [CGRect(x: 0, y: 0, width: 19, height: 20), CGRect(x: 22, y: 0, width: 20, height: 20)]))
        XCTAssertFalse(LoomInlineEmoji.isConcealed(rect, by: []))
    }
}
