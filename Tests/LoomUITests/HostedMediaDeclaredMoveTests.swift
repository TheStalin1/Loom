#if DEBUG || LOOM_TEST_CLOCK
import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class FramedMedia: LoomHostFramedControl {
    let view: NSView = layerBackedView()
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

@MainActor
final class HostedMediaDeclaredMoveTests: LoomUITestCase {
    private static let chips = """
    state video = 180.0
    state widths = ["heart": 64, "fire": 64]
    component Chip(c, w) {
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Rect().fill("#2a5db0").frame(width: w, height: 28)
                HStack(spacing: 0, alignment: .center) {
                    ZStack(alignment: .center) {
                        Media("emoji:\\(c)").frame(width: 20, height: 20).id("emoji_\\(c)")
                    }.frame(width: 20, height: 20)
                    Text("75").font(size: 13).counter().lineLimit(1).margin(leading: 6).id("count_\\(c)")
                }.pixelCenter().padding(leading: 9, trailing: 11).frame(width: w, height: 28)
            }.frame(width: w, height: 28).cornerRadius(14).clip()
        }.frame(width: w, height: 28)
            .pressScale(0.96).pressOpacity(1).onTap { }
            .transition("springGrow@0.2/0.2|shrink@0.1/0.2").animation(0.2).id("chip_\\(c)")
    }
    ScrollView {
        List(spacing: 0) {
            for k in [1] key k {
                ZStack(alignment: .topLeading) {
                    Rect().fill("#202020").frame(height: video).fillWidth()
                    Wrap(spacing: 6) {
                        for c in ["heart", "fire"] key c { Chip(c: c, w: widths[c]) }
                    }.frame(width: 240).margin(leading: 52, top: video + 8)
                }.fillWidth().frame(height: video + 48)
            }
        }
    }.fillWidth().fillHeight()
    """

    private static let rows = """
    state tall = false
    ScrollView {
        List(spacing: 0) {
            for r in [1, 2, 3] key r {
                HStack(spacing: 8, alignment: .center) {
                    Text("Row \\(r)").font(size: 13)
                    Media("emoji:\\(r)").frame(width: 20, height: 20).id("emoji_\\(r)")
                    Media("badge:\\(r)").frame(width: 16, height: 16).id("badge_\\(r)")
                }.padding(h: 12, v: 8).frame(height: r == 1 && tall ? 140 : 44).fillWidth().background("#f0f0f0")
                    .animation(spring: 0.4, bounce: 0.25).id("row_\\(r)")
            }
        }
    }.fillWidth().fillHeight()
    """

    private func host(_ source: String, media: @escaping () -> LoomNativeControl) throws -> (LoomView, LoomTestAnimationClock) {
        let doc = try Document(data: LoomCompiler.compile(source).encoded())
        let view = LoomView(document: doc, frame: NSRect(x: 0, y: 0, width: 360, height: 520), media: { _, _ in media() }, rendersInitially: false)
        view.hostedViewsFollowScroll = true
        let window = makeWindow(frame: view.frame, style: [.titled, .resizable])
        view.adoptBacking(of: window)
        window.contentView = view
        windows.append(window)
        return (view, try XCTUnwrap(LoomTestAnimationClock(view: view, framesPerSecond: 120)))
    }

    private func shown(_ layer: CALayer, in view: LoomView) throws -> CGPoint {
        let root = try XCTUnwrap(view.layer?.presentation())
        let presented = try XCTUnwrap(layer.presentation())
        let frame = presented.convert(presented.bounds, to: root)
        return CGPoint(x: frame.minX, y: frame.minY)
    }

    private func layer(_ id: String, _ view: LoomView) throws -> CALayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer, id)
    }

    private func native(_ id: String, _ view: LoomView) throws -> CALayer {
        try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: id), id))?.layer, id)
    }

    private func drift(_ view: LoomView, _ clock: LoomTestAnimationClock, pairs: [(CALayer, CALayer)], frames: Int, change: () -> Void) throws -> [[CGFloat]] {
        change()
        let root = try XCTUnwrap(view.layer)
        let rest = pairs.map { owner, media -> CGPoint in
            let o = owner.convert(owner.bounds, to: root), m = media.convert(media.bounds, to: root)
            return CGPoint(x: m.minX - o.minX, y: m.minY - o.minY)
        }
        var result = Array(repeating: [CGFloat](), count: pairs.count)
        for _ in 0..<frames {
            clock.advance()
            for (i, pair) in pairs.enumerated() {
                let o = try shown(pair.0, in: view), m = try shown(pair.1, in: view)
                result[i].append(max(abs(m.x - o.x - rest[i].x), abs(m.y - o.y - rest[i].y)).rounded())
            }
        }
        return result
    }

    func testReactionChipEmojiStaysOnItsPillWhileTheChipMovesOnItsOwnAnimation() throws {
        let (view, clock) = try host(Self.chips, media: { EmptyControl(layerBacked: true, followsOpacity: true, followsMotion: true) })
        let heart = try layer("chip_heart", view), fire = try layer("chip_fire", view)
        let heartEmoji = try native("emoji_heart", view), fireEmoji = try native("emoji_fire", view)
        let pairs = [(heart, heartEmoji), (fire, fireEmoji), (try layer("count_heart", view), heartEmoji), (try layer("count_fire", view), fireEmoji)]

        let down = try drift(view, clock, pairs: pairs, frames: 30) {
            view.runtime.set("video", .double(60))
            view.updateNow()
            XCTAssertNotNil(heart.animation(forKey: "position"), "the chip moves on its own animation")
        }
        XCTAssertEqual(down.flatMap { $0 }.max() ?? 0, 0, "emoji offset from its pill and its count per frame while the row moves up 120 pt: \(down)")

        let wider = try drift(view, clock, pairs: pairs, frames: 30) {
            view.runtime.set("widths", .record(["heart": .double(120), "fire": .double(64)]))
            view.updateNow()
            XCTAssertNotNil(heart.animation(forKey: "bounds"), "the tapped chip grows on its own animation")
            XCTAssertNotNil(fire.animation(forKey: "position"), "the next chip slides on its own animation")
        }
        XCTAssertEqual(wider.flatMap { $0 }.max() ?? 0, 0, "emoji offset from its pill and its count per frame while a chip widens and the next one slides: \(wider)")
    }

    func testCustomEmojiInARowFollowsTheRowSpringWithoutOptingIn() throws {
        let (view, clock) = try host(Self.rows, media: { EmptyControl(layerBacked: true) })
        let row = try layer("row_2", view)
        let emoji = try native("emoji_2", view)
        let badge = try native("badge_2", view)
        let settle = try drift(view, clock, pairs: [(row, emoji), (row, badge)], frames: 72) {
            view.runtime.set("tall", .bool(true))
            view.updateNow()
            XCTAssertNotNil(row.animation(forKey: "position") as? CASpringAnimation, "the row moves on its own spring")
        }
        XCTAssertEqual(settle[0].max() ?? 0, 0, "emoji offset from its row per frame through the spring: \(settle[0])")
        XCTAssertEqual(settle[1].max() ?? 0, 0)
        XCTAssertFalse(view.renderer.followHub.active, "following a move doesn't switch on opacity tracking for views that never asked for it")
    }

    func testMediaMovingOnItsOwnAnimationKeepsItsCentreOnItsLayer() throws {
        let source = """
        state shift = 0.0
        state big = false
        ScrollView {
            List(spacing: 0) {
                for r in [1] key r {
                    HStack(spacing: 0, alignment: .center) {
                        Rect().fill("#dddddd").frame(width: shift, height: 10)
                        Media("emoji:self").frame(width: big ? 40 : 20, height: big ? 40 : 20).animation(duration: 0.3, curve: "easeOut").id("self")
                    }.padding(12).fillWidth()
                }
            }
        }.fillWidth().fillHeight()
        """
        let (view, clock) = try host(source, media: { EmptyControl(layerBacked: true) })
        let drawn = try layer("self", view)
        let emoji = try native("self", view)
        func centre(_ layer: CALayer) throws -> CGPoint {
            let root = try XCTUnwrap(view.layer?.presentation())
            let presented = try XCTUnwrap(layer.presentation())
            let frame = presented.convert(presented.bounds, to: root)
            return CGPoint(x: frame.midX, y: frame.midY)
        }
        view.runtime.set("shift", .double(120))
        view.runtime.set("big", .bool(true))
        view.updateNow()
        XCTAssertNotNil(drawn.animation(forKey: "position"))
        var offsets: [CGFloat] = []
        for _ in 0..<40 {
            clock.advance()
            let a = try centre(drawn), b = try centre(emoji)
            offsets.append(max(abs(a.x - b.x), abs(a.y - b.y)).rounded())
        }
        XCTAssertEqual(offsets.max() ?? 0, 0, "centre of the view against its own animated layer per frame: \(offsets)")
    }

    func testAPooledViewLeavesItsMirrorsBehind() throws {
        let source = """
        state tall = false
        state rows = [1, 2, 3]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    HStack(spacing: 8, alignment: .center) {
                        Text("Row \\(r)").font(size: 13)
                        Media("emoji:\\(r)").frame(width: 20, height: 20).id("emoji_\\(r)")
                    }.padding(h: 12, v: 8).frame(height: r == 1 && tall ? 140 : 44).fillWidth()
                        .animation(duration: 0.4, curve: "easeOut").id("row_\\(r)")
                }
            }
        }.fillWidth().fillHeight()
        """
        let (view, clock) = try host(source, media: { EmptyControl(layerBacked: true) })
        view.mediaFollowsScroll = true
        view.retainsFollowedMedia = true
        view.updateNow()
        clock.advance()
        let emoji = try native("emoji_2", view)
        view.runtime.set("tall", .bool(true))
        view.updateNow()
        func mirrors() -> [String] { (emoji.animationKeys() ?? []).filter { $0.hasPrefix(LoomNativeFollow.keyPrefix) } }
        XCTAssertFalse(mirrors().isEmpty, "the row's move is mirrored")
        view.runtime.set("rows", .list([.int(1), .int(3)]))
        view.updateNow()
        XCTAssertTrue(mirrors().isEmpty, "a view kept for reuse doesn't carry the move it followed")
    }

    func testMirrorsCostNothingWithoutADeclaredMoveAndSkipHostFramedViews() throws {
        let still = """
        state label = "a"
        ScrollView {
            List(spacing: 0) {
                for r in [1, 2] key r {
                    HStack(spacing: 8) { Text(label); Media("emoji:\\(r)").frame(width: 20, height: 20).id("emoji_\\(r)") }.fillWidth().id("row_\\(r)")
                }
            }
        }.fillWidth().fillHeight()
        """
        let (plain, plainClock) = try host(still, media: { EmptyControl(layerBacked: true) })
        plain.runtime.set("label", .string("a longer label"))
        plain.updateNow()
        plainClock.advance()
        XCTAssertFalse(plain.renderer.followHub.active)
        XCTAssertEqual(plain.renderer.followHub.walks, 0)

        let (framed, framedClock) = try host(Self.rows, media: { FramedMedia() })
        let emoji = try native("emoji_2", framed)
        framed.runtime.set("tall", .bool(true))
        framed.updateNow()
        framedClock.advance()
        XCTAssertTrue((emoji.animationKeys() ?? []).allSatisfy { !$0.hasPrefix(LoomNativeFollow.keyPrefix) }, "a host-framed view keeps the frame its host gives it")
    }
}
#endif
