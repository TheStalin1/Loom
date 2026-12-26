import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class NativeFollowTests: LoomUITestCase {
    private func makeView(_ source: String, scrolls: Bool = true, followsOpacity: Bool = true, followsMotion: Bool = true) throws -> LoomView {
        let view = try loomView(source, width: 300, height: 400, encoded: true)
        view.hostedViewsFollowScroll = scrolls
        view.mediaFollowsScroll = scrolls
        view.media = { _, _ in EmptyControl(followsOpacity: followsOpacity, followsMotion: followsMotion) }
        keepWindow(view, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        view.updateNow()
        CATransaction.flush()
        return view
    }

    private func mirrors(_ layer: CALayer?) -> [String: CAAnimation] {
        var found: [String: CAAnimation] = [:]
        for key in layer?.animationKeys() ?? [] where key.hasPrefix(LoomNativeFollow.keyPrefix) {
            if let animation = layer?.animation(forKey: key) { found[key] = animation }
        }
        return found
    }

    private func single(_ layer: CALayer?) throws -> CAPropertyAnimation {
        let all = mirrors(layer)
        XCTAssertEqual(all.count, 1, "\(all.keys)")
        return try XCTUnwrap(all.values.first as? CAPropertyAnimation)
    }

    func testFeedJumpSpringOfTheScrollViewIsMirroredOntoItsMediaContainer() throws {
        let view = try makeView(#"""
        state rows = [1, 2, 3, 4, 5]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
            }
        }.fillWidth().fillHeight().id("feed")
        """#)
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(mirrors(container.layer).isEmpty)
        let feed = try XCTUnwrap(view.element(id: "feed")?.renderObject as? ScrollLayer)
        let curve = LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.5, delay: 0)
        feed.add(curve.animation(keyPath: "transform", from: NSValue(caTransform3D: CATransform3DMakeTranslation(0, 40, 0))), forKey: "transform")
        view.syncNativesAfterPluginMove()
        let spring = try XCTUnwrap(try single(container.layer) as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertTrue(spring.isAdditive)
        XCTAssertNil(spring.delegate)
        let from = try XCTUnwrap((spring.fromValue as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(from.m42, 40, accuracy: 0.001)
        XCTAssertTrue(CATransform3DIsIdentity(try XCTUnwrap((spring.toValue as? NSValue)?.caTransform3DValue)))
        XCTAssertEqual(spring.mass, 3)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
        feed.removeAnimation(forKey: "transform")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(container.layer).isEmpty)
    }

    func testRowKeyframesAreMirroredOntoTheHostedNativesIncludingOnesCreatedLater() throws {
        let view = try makeView(#"""
        state rows = [1, 2, 3]
        state show = false
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth()
                        .keyframes(opacity: show ? [0, 1] : [], y: show ? [12, 0] : [], duration: 0.4, curve: "linear")
                        .id("row\(r)")
                }
            }
        }
        """#)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
        view.runtime.set("show", .bool(true))
        view.runtime.set("rows", .list([1, 2, 3, 4].map { .int($0) }))
        view.updateNow()
        let all = natives(view)
        XCTAssertEqual(all.count, 4)
        for native in all {
            let opacity = try XCTUnwrap(mirrors(native.layer).values.compactMap { $0 as? CAPropertyAnimation }.first { $0.keyPath == "opacity" })
            XCTAssertEqual(opacity.keyPath, "opacity")
            XCTAssertFalse(opacity.isAdditive)
            XCTAssertNil(opacity.delegate)
            let offset = try XCTUnwrap(mirrors(native.layer).first { $0.value is CAKeyframeAnimation && ($0.value as? CAPropertyAnimation)?.keyPath == "position.y" }?.value as? CAKeyframeAnimation)
            XCTAssertTrue(offset.isAdditive)
            XCTAssertEqual((offset.values as? [NSNumber])?.map { $0.doubleValue }, [12, 0])
        }
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
    }

    func testKeyframesWithSinceKeepTheirAbsoluteStartOnTheNative() throws {
        let view = try makeView(#"""
        state rows = [1, 2]
        state at = 0.0
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth()
                        .keyframes(opacity: at > 0 ? [0, 1] : [], duration: 0.4, since: at, curve: "linear")
                }
            }
        }
        """#)
        let start = CACurrentMediaTime()
        view.runtime.set("at", .double(start))
        view.updateNow()
        for native in natives(view) {
            let opacity = try single(native.layer)
            XCTAssertEqual(opacity.beginTime, native.layer?.convertTime(start, from: nil) ?? -1, accuracy: 0.001)
            XCTAssertEqual(opacity.fillMode, .backwards)
        }
    }

    func testStaticOpacityOfTheNativeAndItsAncestorsScalesTheMirroredOpacityAndIsAppliedToTheView() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) {
            Media("a").frame(height: 50).fillWidth().opacity(0.5).id("m")
        }.fillWidth().keyframes(opacity: show ? [0, 1] : [], duration: 0.4, curve: "linear").id("row")
        """#, scrolls: false)
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertEqual(native.layer?.opacity, 0.5)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let keyframes = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual((keyframes.values as? [NSNumber])?.map { $0.floatValue }, [0, 0.5])
        XCTAssertEqual(native.layer?.opacity, 0.5)
    }

    func testAppearanceReloadDoesNotReplayHostedPaneEntrance() throws {
        let view = try makeView(#"Media("pane").frame(height: 40).fillWidth()"#, scrolls: false)
        let next = try LoomCompiler.compile(#"""
        VStack(spacing: 0) {
            Media("pane").frame(height: 40).fillWidth()
        }.fillWidth().keyframes(opacity: [0, 1], duration: 0.4).id("container")
        """#)
        LoomView.replaceAppearance { view.reload(context: LoomUIContext(theme: .dark, localize: { $0 }), document: next) }
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertTrue(mirrors(native.layer).isEmpty)
        XCTAssertNil((view.element(id: "container")?.renderObject as? CALayer)?.animation(forKey: "loom.kf.opacity"))
    }

    func testRepeatingOpacityKeyframesOfTheMediaItselfAreMirroredUntilTheyStop() throws {
        let view = try makeView(#"""
        state pulse = false
        VStack(spacing: 0) {
            Media("a").frame(width: 50, height: 50)
                .keyframes(opacity: pulse ? [1, 0.2] : [], duration: 2.0, repeat: 1000, autoreverse: true, curve: "easeOut").id("m")
        }.fillWidth().fillHeight()
        """#, scrolls: false, followsMotion: false)
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertTrue(mirrors(native.layer).isEmpty)
        view.runtime.set("pulse", .bool(true))
        view.updateNow()
        let source = try XCTUnwrap(view.element(id: "m")?.renderObject as? CALayer)
        let drawn = try XCTUnwrap(source.animationKeys()?.compactMap { source.animation(forKey: $0) as? CAKeyframeAnimation }.first { $0.keyPath == "opacity" })
        let keyframes = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual(keyframes.keyPath, "opacity")
        XCTAssertEqual((keyframes.values as? [NSNumber])?.map { $0.floatValue }, [1, 0.2])
        XCTAssertEqual(keyframes.duration, 2.0, accuracy: 0.001)
        XCTAssertEqual(keyframes.repeatCount, drawn.repeatCount)
        XCTAssertGreaterThan(keyframes.repeatCount, 1)
        XCTAssertTrue(keyframes.autoreverses)
        XCTAssertEqual(keyframes.timingFunctions?.count, drawn.timingFunctions?.count)
        view.runtime.set("pulse", .bool(false))
        view.updateNow()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testRepeatingOpacityKeyframesOfAnAncestorStayOnTheDrawnLayers() throws {
        let view = try makeView(#"""
        state pulse = false
        VStack(spacing: 0) {
            Media("a").frame(width: 50, height: 50).id("m")
        }.fillWidth().keyframes(opacity: pulse ? [1, 0.2] : [], duration: 2.0, repeat: 1000, autoreverse: true).id("row")
        """#, scrolls: false, followsMotion: false)
        let native = try XCTUnwrap(natives(view).first)
        view.runtime.set("pulse", .bool(true))
        view.updateNow()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testStaticAncestorOpacityDimsHostedNativesAndTheMediaContainer() throws {
        let view = try makeView(#"""
        state dim = false
        ScrollView {
            List(spacing: 0) {
                for r in range(3) key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth().opacity(dim ? 0.5 : 1).id("row\(r)")
                }
            }
        }.opacity(dim ? 0.4 : 1).id("feed")
        """#)
        XCTAssertTrue(natives(view).allSatisfy { $0.layer?.opacity == 1 })
        view.runtime.set("dim", .bool(true))
        view.updateNow()
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertEqual(container.layer?.opacity ?? 0, 0.4, accuracy: 0.0001)
        XCTAssertTrue(natives(view).allSatisfy { abs(($0.layer?.opacity ?? 0) - 0.5) < 0.0001 })
        view.runtime.set("dim", .bool(false))
        view.updateNow()
        XCTAssertEqual(container.layer?.opacity, 1)
        XCTAssertTrue(natives(view).allSatisfy { $0.layer?.opacity == 1 })
    }

    func testNativesInAMediaContainerAppearAndLeaveWithTheirOwnerTransition() throws {
        let view = try makeView(#"""
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    Media("row:\(r)").frame(height: 50).fillWidth().transition("fade/0.5|fade/0.5").animation(duration: 0.5).id("m\(r)")
                }
            }
        }
        """#)
        let before = natives(view)
        XCTAssertEqual(before.count, 2)
        XCTAssertTrue(before.allSatisfy { $0.layer?.animation(forKey: "loom.appearOpacity") == nil })
        view.runtime.set("rows", .list([1, 2, 3].map { .int($0) }))
        view.updateNow()
        let added = natives(view).filter { v in !before.contains { $0 === v } }
        XCTAssertEqual(added.count, 1)
        XCTAssertNotNil(added.first?.layer?.animation(forKey: "loom.appearOpacity"))
        view.runtime.set("rows", .list([1, 3].map { .int($0) }))
        view.updateNow()
        let leaving = try XCTUnwrap(before.last)
        XCTAssertNotNil(leaving.superview)
        XCTAssertNotNil(leaving.layer?.animation(forKey: "loom.retire"))
        let deadline = Date().addingTimeInterval(5)
        while leaving.superview != nil && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(leaving.superview)
    }

    func testScaleKeyframesPivotOnTheAncestorCentre() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) {
            Media("a").frame(width: 100, height: 50).id("m")
        }.frame(width: 200, height: 100).keyframes(scale: show ? [0.5, 1] : [], duration: 0.4, curve: "linear").id("row")
        """#, scrolls: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        let keyframes = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual(keyframes.keyPath, "transform")
        XCTAssertTrue(keyframes.isAdditive)
        let first = try XCTUnwrap((keyframes.values?.first as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(first.m11, 0.5, accuracy: 0.001)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? CALayer)
        let layer = try XCTUnwrap(native.layer)
        let space = try XCTUnwrap(layer.superlayer)
        let centre = space.convert(row.position, from: row.superlayer)
        let pivot = CGPoint(x: centre.x - layer.position.x, y: centre.y - layer.position.y)
        XCTAssertEqual(first.m41, (1 - 0.5) * pivot.x, accuracy: 0.01)
        XCTAssertEqual(first.m42, (1 - 0.5) * pivot.y, accuracy: 0.01)
    }

    func testPagerSettleSpringIsMirroredOntoThePageNativesAndCancelledWithTheReveal() throws {
        let view = try makeView(#"""
        state page = 0
        Pager(selection: $page) {
            Media("p0").frame(width: 300, height: 200).id("p0")
            Media("p1").frame(width: 300, height: 200).id("p1")
        }.frame(width: 300, height: 200).id("pager")
        """#, scrolls: false)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
        view.runtime.set("page", .int(1))
        view.updateNow()
        let pager = try XCTUnwrap(view.element(id: "pager"))
        let scroll = try XCTUnwrap(pager.renderObject as? ScrollLayer)
        let content = try XCTUnwrap(scroll.content.animation(forKey: LoomRevealMotion.key) as? CASpringAnimation)
        let all = natives(view)
        XCTAssertFalse(all.isEmpty)
        for native in all {
            let spring = try XCTUnwrap(try single(native.layer) as? CASpringAnimation)
            XCTAssertEqual(spring.keyPath, "position.x")
            XCTAssertTrue(spring.isAdditive)
            XCTAssertNil(spring.delegate)
            XCTAssertEqual(spring.speed, content.speed)
            let from = (spring.fromValue as? NSNumber)?.doubleValue ?? .nan
            let expected = ((content.fromValue as? NSNumber)?.doubleValue ?? .nan) - ((content.toValue as? NSNumber)?.doubleValue ?? .nan)
            XCTAssertEqual(from, expected, accuracy: 0.001)
        }
        scroll.cancelReveal()
        view.updateNow()
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty })
    }

    private func transformMirrors(_ layer: CALayer?) -> [CAPropertyAnimation] {
        mirrors(layer).values.compactMap { $0 as? CAPropertyAnimation }.filter { $0.keyPath != "opacity" }
    }

    func testAnAncestorAppearIsDrivenOnlyByTheNativeAppear() throws {
        let view = try makeView(#"""
        state show = false
        ZStack(alignment: .topLeading) {
            if show {
                VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }
                    .fillWidth().transition("springGrow@0.1|fade").animation(duration: 0.4).id("owner")
            }
        }
        """#, scrolls: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertNotNil(native.layer?.animation(forKey: "loom.appear"))
        XCTAssertTrue(transformMirrors(native.layer).isEmpty)
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testSwipeRevealAndPressScaleAnimationsAreNotMirrored() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }.fillWidth().background(.card).id("row")
        """#, scrolls: false)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? LoomLayer)
        let reveal = CAKeyframeAnimation("transform.translation.x", values: [0, -40], seconds: 0.3)
        row.add(reveal, forKey: "loom.reveal.transform")
        let press = CABasicAnimation("transform.scale", from: 1.03, to: 1, seconds: 0.3)
        row.add(press, forKey: LoomView.pressScaleKey)
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(try XCTUnwrap(natives(view).first).layer).isEmpty)
        let ordinary = CABasicAnimation("transform.translation.x", from: 30, to: 0, seconds: 0.3)
        row.add(ordinary, forKey: "other")
        view.syncNativesAfterPluginMove()
        XCTAssertEqual(mirrors(try XCTUnwrap(natives(view).first).layer).count, 1)
    }

    func testFollowedOpacityIsResetWhenAViewLeavesAndIsNotAppliedWithoutTheFlag() throws {
        let source = #"""
        state dim = false
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }.fillWidth().opacity(dim ? 0.5 : 1).id("row\(r)")
                }
            }
        }
        """#
        let view = try makeView(source)
        view.runtime.set("dim", .bool(true))
        view.updateNow()
        let leaving = try XCTUnwrap(natives(view).last)
        XCTAssertEqual(leaving.layer?.opacity ?? 0, 0.5, accuracy: 0.0001)
        view.runtime.set("rows", .list([.int(1)]))
        view.updateNow()
        XCTAssertEqual(leaving.layer?.opacity, 1)
        let plain = try makeView(source, followsOpacity: false)
        plain.runtime.set("dim", .bool(true))
        plain.updateNow()
        XCTAssertTrue(natives(plain).allSatisfy { $0.layer?.opacity == 1 })
    }

    func testOnlyTheInnermostOpacityAnimationIsFollowed() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) {
            VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }
                .fillWidth().keyframes(opacity: show ? [0, 1] : [], duration: 0.4, curve: "linear").id("inner")
        }.fillWidth().keyframes(opacity: show ? [1, 0.5] : [], duration: 0.4, curve: "linear").id("outer")
        """#, scrolls: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        let opacity = try XCTUnwrap(try single(native.layer) as? CAKeyframeAnimation)
        XCTAssertEqual((opacity.values as? [NSNumber])?.map { $0.floatValue }, [0, 1])
        XCTAssertEqual(native.layer?.opacity, 1)
    }

    func testCombinedOffsetAndScaleTransformMirrorsAndRotationDoesNot() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(width: 100, height: 50).id("m") }.frame(width: 200, height: 100).background(.card).id("row")
        """#, scrolls: false)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? LoomLayer)
        let native = try XCTUnwrap(natives(view).first)
        var from = CATransform3DMakeScale(0.5, 0.5, 1)
        from = CATransform3DConcat(from, CATransform3DMakeTranslation(0, 20, 0))
        let combined = CABasicAnimation("transform", from: NSValue(caTransform3D: from), seconds: 0.3)
        row.add(combined, forKey: "combined")
        view.syncNativesAfterPluginMove()
        let mirrored = try XCTUnwrap(try single(native.layer) as? CABasicAnimation)
        let delta = try XCTUnwrap((mirrored.fromValue as? NSValue)?.caTransform3DValue)
        XCTAssertEqual(delta.m11, 0.5, accuracy: 0.001)
        XCTAssertNotEqual(delta.m42, 0)
        row.removeAnimation(forKey: "combined")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
        let rotated = CABasicAnimation("transform", from: NSValue(caTransform3D: CATransform3DMakeRotation(0.5, 0, 0, 1)), seconds: 0.3)
        row.add(rotated, forKey: "rotated")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testANativeMovingOnItsOwnFrameAnimationIgnoresAncestorTranslation() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }.fillWidth().background(.card).id("row")
        """#, scrolls: false)
        let row = try XCTUnwrap(view.element(id: "row")?.renderObject as? LoomLayer)
        let media = try XCTUnwrap(view.element(id: "m"))
        let native = try XCTUnwrap(natives(view).first)
        view.suppressFollow(ObjectIdentifier(media), for: 1)
        let slide = CABasicAnimation("transform.translation.y", from: 20, to: 0, seconds: 0.3)
        row.add(slide, forKey: "slide")
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(native.layer).isEmpty)
    }

    func testANativeKeepsItsOwnKeyframesWhileAnAnimatedUpdateGlidesItsFrame() throws {
        let source = #"""
        state shift = 50
        state run = 0
        VStack(spacing: 0) {
            Media("a").frame(width: 50, height: 50).offset(x: shift).keyframes(y: run > 0 ? [-80, 0] : nil, duration: 3, restart: run).id("m")
            if run > 0 { Text("new") }
        }.fillWidth()
        """#
        let view = try loomView(source, width: 300, height: 400, encoded: true)
        view.media = { _, _ in EmptyControl(followsOpacity: true, followsMotion: true) }
        view.structuralAnimation = 0.2
        let window = makeWindow(view, frame: NSRect(x: 0, y: 0, width: 300, height: 400))
        defer { window.close() }
        view.updateNow()
        CATransaction.flush()
        let native = try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: "m"))))
        view.runtime.set("shift", .int(0))
        view.runtime.set("run", .int(1))
        view.updateNow()
        func tracks() -> [String] { (native.layer?.animationKeys() ?? []).filter { $0.hasPrefix(LoomNativeFollow.keyPrefix) && $0.hasSuffix(".y") } }
        let during = tracks()
        let end = Date(timeIntervalSinceNow: 0.6)
        while Date() < end {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
            view.updateNow()
        }
        XCTAssertFalse(during.isEmpty, "while the frame glides")
        XCTAssertFalse(tracks().isEmpty, "after the frame has landed")
    }

    func testNativesScrolledOutOfTheViewportDoNotRunTheirExit() throws {
        let view = try makeView(#"""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r { Media("row:\(r)").frame(height: 50).fillWidth().transition("fade/0.5|fade/0.5").animation(duration: 0.5).id("m\(r)") }
            }
        }
        """#)
        view.runtime.set("rows", .list((1...60).map { .int($0) }))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        view.scroll(scroll, by: scroll.maxScrollOffset)
        view.updateNow()
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(container.document.subviews.allSatisfy { $0.layer?.animation(forKey: "loom.retire") == nil })
    }

    func testPlainScrollingAndRecyclingWalksNothing() throws {
        let view = try makeView(#"""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for r in rows key r { VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }.fillWidth().id("row\(r)") }
            }
        }
        """#)
        view.runtime.set("rows", .list((1...60).map { .int($0) }))
        view.updateNow()
        let scroll = try XCTUnwrap(view.firstScroll())
        let hub = view.renderer.followHub
        view.syncNativesAfterPluginMove()
        let walks = hub.dirtyWalks
        for offset in stride(from: 0, through: scroll.maxScrollOffset, by: 400) {
            view.scroll(scroll, by: CGFloat(offset) - scroll.scrollOffset.y)
        }
        for offset in stride(from: scroll.maxScrollOffset, through: 0, by: -400) {
            view.scroll(scroll, by: CGFloat(offset) - scroll.scrollOffset.y)
        }
        XCTAssertGreaterThan(natives(view).count, 0)
        XCTAssertEqual(hub.dirtyWalks, walks)
        XCTAssertTrue(hub.dirty.isEmpty)
    }

    func testNativesThatDoNotOptInAreLeftAloneEntirely() throws {
        let source = #"""
        state show = false
        ScrollView {
            List(spacing: 0) {
                for r in range(3) key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }
                        .fillWidth().opacity(show ? 0.5 : 1)
                        .keyframes(opacity: show ? [0, 1] : [], y: show ? [12, 0] : [], scale: show ? [0.5, 1] : [], duration: 0.4, curve: "linear").id("row\(r)")
                }
            }
        }.id("feed")
        """#
        let view = try makeView(source, followsOpacity: false, followsMotion: false)
        let feed = try XCTUnwrap(view.element(id: "feed")?.renderObject as? ScrollLayer)
        view.runtime.set("show", .bool(true))
        feed.add(CABasicAnimation(keyPath: "transform.translation.y"), forKey: "other")
        view.updateNow()
        let container = try XCTUnwrap(view.mediaContainers.values.first)
        XCTAssertTrue(mirrors(container.layer).isEmpty)
        XCTAssertTrue(natives(view).allSatisfy { mirrors($0.layer).isEmpty && $0.layer?.opacity == 1 })
        XCTAssertFalse(view.renderer.followHub.active)
        XCTAssertTrue(view.renderer.followHub.dirty.isEmpty)
        XCTAssertEqual(view.renderer.followHub.walks, 0)
    }

    func testMotionOnlyControlsFollowTranslationButNotOpacity() throws {
        let view = try makeView(#"""
        state show = false
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }
            .fillWidth().keyframes(opacity: show ? [0, 1] : [], y: show ? [12, 0] : [], duration: 0.4, curve: "linear").id("row")
        """#, scrolls: false, followsOpacity: false)
        view.runtime.set("show", .bool(true))
        view.updateNow()
        let native = try XCTUnwrap(natives(view).first)
        let kinds = mirrors(native.layer).values.compactMap { ($0 as? CAPropertyAnimation)?.keyPath }
        XCTAssertEqual(kinds, ["position.y"])
    }

    func testTheHubDeactivatesWhenTheLastNativeLeavesWithoutWork() throws {
        let view = try makeView(#"""
        state rows = [1]
        ScrollView { List(spacing: 0) { for r in rows key r { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") } } }
        """#)
        let hub = view.renderer.followHub
        XCTAssertTrue(hub.active)
        view.runtime.set("rows", .list([]))
        view.updateNow()
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(natives(view).isEmpty)
        XCTAssertFalse(hub.active)
        XCTAssertTrue(hub.dirty.isEmpty)
        XCTAssertTrue(hub.pending.isEmpty)
    }

    private func pressMirror(_ native: NSView) -> CASpringAnimation? {
        native.layer?.animation(forKey: LoomView.pressFollowKey) as? CASpringAnimation
    }

    private func assertScale(_ value: Any?, _ scale: CGFloat, pivot: CGPoint, file: StaticString = #filePath, line: UInt = #line) throws {
        let t = try XCTUnwrap(value as? NSValue, file: file, line: line).caTransform3DValue
        XCTAssertEqual(t.m11, scale, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(t.m22, scale, accuracy: 0.0001, file: file, line: line)
        XCTAssertEqual(t.m41, pivot.x * (1 - scale), accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(t.m42, pivot.y * (1 - scale), accuracy: 0.001, file: file, line: line)
    }

    private func pivot(of row: CALayer, for native: NSView) throws -> CGPoint {
        let layer = try XCTUnwrap(native.layer)
        let space = try XCTUnwrap(layer.superlayer)
        let center = space.convert(row.position, from: try XCTUnwrap(row.superlayer))
        return CGPoint(x: center.x - layer.position.x, y: center.y - layer.position.y)
    }

    func testPressScaleOfAnAncestorScalesItsNativesAroundTheSameCenterWithTheSameSpring() throws {
        let view = try makeView(#"""
        VStack(spacing: 0) {
            Rect().frame(height: 30).fillWidth()
            Media("a").frame(height: 50).fillWidth().id("m")
        }.fillWidth().pressScale(0.95).onTap { }.id("row")
        """#, scrolls: false)
        let rowElement = try XCTUnwrap(view.element(id: "row"))
        let row = try XCTUnwrap(rowElement.renderObject as? CALayer)
        let native = try XCTUnwrap(natives(view).first)
        let center = try pivot(of: row, for: native)
        XCTAssertNil(pressMirror(native))

        XCTAssertTrue(view.pressScale(rowElement, on: true))
        let source = try XCTUnwrap(row.animation(forKey: LoomView.pressScaleKey) as? CASpringAnimation)
        let down = try XCTUnwrap(pressMirror(native))
        XCTAssertEqual(down.keyPath, "transform")
        XCTAssertTrue(down.isAdditive)
        XCTAssertFalse(down.isRemovedOnCompletion)
        XCTAssertEqual(down.fillMode, .forwards)
        XCTAssertEqual(down.mass, source.mass)
        XCTAssertEqual(down.stiffness, source.stiffness)
        XCTAssertEqual(down.damping, source.damping)
        XCTAssertEqual(down.duration, source.duration)
        XCTAssertEqual(down.speed, source.speed)
        try assertScale(down.fromValue, 1, pivot: center)
        try assertScale(down.toValue, 0.95, pivot: center)
        XCTAssertTrue(mirrors(native.layer).isEmpty)

        XCTAssertTrue(view.pressScale(rowElement, on: false))
        let up = try XCTUnwrap(pressMirror(native))
        XCTAssertTrue(up.isRemovedOnCompletion)
        try assertScale(up.fromValue, 0.95, pivot: center)
        try assertScale(up.toValue, 1, pivot: center)
    }

    func testPressScaleReachesNativesHostedInAScrollAndSkipsOthers() throws {
        let view = try makeView(#"""
        state rows = [1, 2]
        ScrollView {
            List(spacing: 0) {
                for r in rows key r {
                    VStack(spacing: 0) { Media("row:\(r)").frame(height: 50).fillWidth().id("m\(r)") }.fillWidth().pressScale(0.97).onTap { }.id("row\(r)")
                }
            }
        }.fillWidth().fillHeight()
        """#)
        let first = try XCTUnwrap(view.element(id: "row1"))
        let firstNative = try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: "m1"))))
        let secondNative = try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: "m2"))))
        XCTAssertTrue(firstNative.superview is LoomMediaScrollContainer.Document)
        XCTAssertTrue(view.pressScale(first, on: true))
        let down = try XCTUnwrap(pressMirror(firstNative))
        try assertScale(down.toValue, 0.97, pivot: try pivot(of: try XCTUnwrap(first.renderObject as? CALayer), for: firstNative))
        XCTAssertNil(pressMirror(secondNative))
        XCTAssertFalse(LoomView.pressScale(try XCTUnwrap(first.renderObject as? CALayer), 0.97, true))
    }

    func testPressScaleIsNotMirroredOntoNativesThatDoNotFollowMotionAndLeavesWithTheNative() throws {
        let still = try makeView(#"""
        VStack(spacing: 0) { Media("a").frame(height: 50).fillWidth().id("m") }.fillWidth().pressScale(0.95).onTap { }.id("row")
        """#, scrolls: false, followsMotion: false)
        XCTAssertTrue(still.pressScale(try XCTUnwrap(still.element(id: "row")), on: true))
        XCTAssertNil(pressMirror(try XCTUnwrap(natives(still).first)))

        let view = try makeView(#"""
        state show = true
        VStack(spacing: 0) {
            if show { Media("a").frame(height: 50).fillWidth().id("m") }
        }.fillWidth().pressScale(0.95).onTap { }.id("row")
        """#, scrolls: false)
        let native = try XCTUnwrap(natives(view).first)
        XCTAssertTrue(view.pressScale(try XCTUnwrap(view.element(id: "row")), on: true))
        XCTAssertNotNil(pressMirror(native))
        view.runtime.set("show", .bool(false))
        view.updateNow()
        XCTAssertNil(pressMirror(native))
    }

    func testAMatchedGeometryMoveCarriesItsNativesAlongAndLeavesNothingAfterwards() throws {
        let view = try makeView(#"""
        state moved = false
        ZStack(alignment: .topLeading) {
            if moved {
                VStack(spacing: 0) { Media("a").frame(width: 100, height: 40).id("m2") }.frame(width: 160, height: 80).matchedGeometry("card").animation(duration: 0.3).margin(leading: 60, top: 120).id("to")
            } else {
                VStack(spacing: 0) { Media("a").frame(width: 100, height: 40).id("m1") }.frame(width: 120, height: 60).matchedGeometry("card").animation(duration: 0.3).margin(leading: 10, top: 20).id("from")
            }
        }.fillWidth().fillHeight()
        """#, scrolls: false)
        view.structuralAnimation = 0
        view.runtime.set("moved", .bool(true))
        view.updateNow()
        let card = try XCTUnwrap(view.element(id: "to")?.renderObject as? LoomLayer)
        XCTAssertNotNil(card.animation(forKey: LoomNativeFollow.matchedPositionKey))
        let native = try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: "m2"))))
        let layer = try XCTUnwrap(native.layer)
        let found = mirrors(layer)
        let x = try XCTUnwrap(found.first { $0.key.hasSuffix(".x") }?.value as? CABasicAnimation)
        let y = try XCTUnwrap(found.first { $0.key.hasSuffix(".y") }?.value as? CABasicAnimation)
        XCTAssertEqual(x.keyPath, "position.x")
        XCTAssertTrue(x.isAdditive)
        XCTAssertEqual((x.fromValue as? NSNumber)?.doubleValue ?? 0, -50, accuracy: 0.5)
        XCTAssertEqual((x.toValue as? NSNumber)?.doubleValue, 0)
        let space = try XCTUnwrap(layer.superlayer)
        let down = space.convert(CGPoint(x: 0, y: 1), from: try XCTUnwrap(card.superlayer)).y - space.convert(CGPoint.zero, from: try XCTUnwrap(card.superlayer)).y
        XCTAssertEqual((y.fromValue as? NSNumber)?.doubleValue ?? 0, -100 * Double(down), accuracy: 0.5)
        XCTAssertEqual(x.duration, try XCTUnwrap(card.animation(forKey: LoomNativeFollow.matchedPositionKey)).duration)
        card.removeAnimation(forKey: LoomNativeFollow.matchedPositionKey)
        card.removeAnimation(forKey: LoomNativeFollow.matchedSizeKey)
        view.syncNativesAfterPluginMove()
        XCTAssertTrue(mirrors(layer).isEmpty)
    }
}
