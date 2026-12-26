#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableSlotMotionTests: HeldMotionTestCase {
    private final class Clip: LoomHostProvider, LoomNativePlaybackControl, LoomNativeMotionControl, LoomNativeAnimatedControl {
        let nativeHost: LoomHost
        let appearanceSpringPivot: CGPoint?
        let followsAncestorOpacity: Bool
        let playsInBackgroundWindow = false
        let clipsToScrollViewport = false
        private(set) var changes: [Bool] = []
        private(set) var updates: [Bool] = []
        private(set) var moves: [(frame: CGRect, curve: LoomCurve?)] = []

        init(_ view: LoomHostView, pivot: CGPoint? = nil, opacity: Bool = false) {
            nativeHost = view
            appearanceSpringPivot = pivot
            followsAncestorOpacity = opacity
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) { updates.append(animated) }
        func setPlayable(_ playable: Bool) { changes.append(playable) }
        func apply(_ values: [String: Double]) {}
        func move(to frame: CGRect, curve: LoomCurve?) {
            moves.append((frame, curve))
            nativeHost.frame = frame
        }
    }

    private final class Framed: LoomHostProvider, LoomHostFramedControl {
        let nativeHost: LoomHost = LoomHostView(frame: .zero)
        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
        func slotChanged(_ frame: CGRect) { nativeHost.frame = frame }
    }

    private final class Watched: LoomHostView {
        private(set) var windows = 0
        override func viewDidMoveToWindow() { windows += 1 }
    }

    private let window = LoomViewWindow(size: CGSize(width: 300, height: 300))

    private func screen(_ source: String, trust: LoomTrust = .app, attached: Bool = true, _ media: @escaping LoomNativeControlFactory) throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: trust)
        view.media = media
        if attached { window.root.addSubview(view) }
        view.updateNow()
        return view
    }

    private func hosted(_ source: String, trust: LoomTrust = .app, control: @escaping (LoomHostView) -> LoomNativeControl = { LoomHostedControl($0) }) throws -> (LoomView, LoomHostView) {
        let one = LoomHostView(frame: .zero)
        return (try screen(source, trust: trust) { _, _ in control(one) }, one)
    }

    private func steps(_ transition: String, around modifiers: String = "") -> String {
        """
        state step = 1
        ZStack(alignment: .topLeading) {
            if step == 1 { Media("one").frame(width: 80, height: 40).transition("\(transition)") }
            if step == 2 { Media("two").frame(width: 80, height: 40).transition("\(transition)") }
        }.padding(20).frame(width: 300, height: 300)\(modifiers)
        """
    }

    private func show(_ step: Int, in view: LoomView) { set("step", step, in: view) }

    private func set(_ slot: String, _ value: Int, in view: LoomView, _ curve: LoomCurve? = nil) {
        if let curve { view.runtime.animateNextFlush(curve.duration, curve: curve) }
        view.runtime.set(slot, .int(value))
        view.updateNow()
    }

    private static let linear = LoomCurve(kind: .timing("linear"), duration: 0.4, delay: 0)

    private func card(_ modifiers: String = "", of card: String = ".clip()", on page: String = "") -> String {
        """
        state step = 1
        state left = 0
        state top = 0
        ZStack(alignment: .topLeading) {
            if step > 0 {
                ZStack(alignment: .topLeading) { Media("one").frame(width: 80, height: 40).margin(leading: 10, top: 10)\(modifiers) }.frame(width: 100, height: 60 + top)\(card).margin(leading: left, top: top)
            }
        }.frame(width: 300, height: 300)\(page)
        """
    }

    private func hosts() -> (LoomHostView, LoomHostView) { (LoomHostView(frame: .zero), LoomHostView(frame: .zero)) }

    func testAViewEntersAndTheOldOneLeavesWithTheTransitionOfTheirElements() throws {
        let (one, two) = hosts()
        let view = try screen(steps("slideRight/0.4/linear|fade/0.2/linear")) { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
        let place = one.frame
        XCTAssertEqual(place, CGRect(x: 20, y: 20, width: 80, height: 40))
        XCTAssertEqual(one.shownFrame, place)
        XCTAssertFalse(LoomHostMotion.isRunning)
        show(2, in: view)
        XCTAssertEqual(two.frame, place)
        XCTAssertEqual(two.shownFrame, place.offsetBy(dx: 80, dy: 0))
        XCTAssertEqual(two.shownOpacity, 1)
        XCTAssertTrue(one.superview === view)
        XCTAssertNil(view.element(mounting: one))
        pass(0.1)
        XCTAssertEqual(two.shownFrame.minX, place.minX + 60, accuracy: 0.01)
        XCTAssertEqual(one.shownOpacity, 0.5, accuracy: 0.001)
        XCTAssertEqual(one.shownFrame, place)
        pass(0.11)
        XCTAssertNil(one.superview)
        XCTAssertEqual(one.shownOpacity, 1)
        XCTAssertEqual(two.shownFrame.minX, place.minX + 38, accuracy: 0.01)
        pass(0.2)
        XCTAssertEqual(two.shownFrame, place)
        XCTAssertFalse(LoomHostMotion.isRunning)
        show(2, in: view)
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testAKeyedStepLeavesWhileTheNextOneEnters() throws {
        var made: [String: LoomHostView] = [:]
        let view = try screen("""
        state name = "phone"
        ZStack(alignment: .topLeading) {
            for step in [name] key step { VStack { Media(step).frame(width: 80, height: 40) }.transition("slideBottom@30/0.2/linear|slideLeft@30/0.2/linear") }
        }.frame(width: 300, height: 300)
        """) { element, _ in
            let host = LoomHostView(frame: .zero)
            made[element.style.image] = host
            return LoomHostedControl(host)
        }
        view.runtime.set("name", .string("code"))
        view.updateNow()
        let phone = try XCTUnwrap(made["phone"]), code = try XCTUnwrap(made["code"])
        pass(0.1)
        XCTAssertEqual(code.shownFrame.minY - code.frame.minY, 15, accuracy: 0.01)
        XCTAssertEqual(phone.shownFrame.minX - phone.frame.minX, -15, accuracy: 0.01)
        XCTAssertTrue(phone.superview === view)
        pass(0.11)
        XCTAssertEqual(code.shownFrame, code.frame)
        XCTAssertNil(phone.superview)
    }

    func testAViewGrowsAndShrinksAroundItsMiddle() throws {
        let (one, two) = hosts()
        let view = try screen(steps("grow@0.5/0.4/linear|shrink@0.5/0.2/linear")) { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
        let place = one.frame
        show(2, in: view)
        XCTAssertEqual(two.shownFrame, place.insetBy(dx: 20, dy: 10))
        XCTAssertEqual(two.shownScale, CGSize(width: 0.5, height: 0.5))
        XCTAssertEqual(two.shownOpacity, 0)
        XCTAssertEqual(one.shownFrame, place)
        pass(0.1)
        XCTAssertEqual(two.shownScale.width, 0.625, accuracy: 0.001)
        XCTAssertEqual(two.shownOpacity, 0.25, accuracy: 0.001)
        XCTAssertEqual(one.shownScale.width, 0.75, accuracy: 0.001)
        XCTAssertEqual(one.shownFrame.midX, place.midX, accuracy: 0.001)
        XCTAssertEqual(one.shownOpacity, 0.5, accuracy: 0.001)
        pass(0.31)
        XCTAssertEqual(two.shownFrame, place)
        XCTAssertNil(one.superview)
        XCTAssertEqual(one.shownScale, CGSize(width: 1, height: 1))
    }

    func testASoftGrowthTakesTheSoftSpringAndAShortFade() throws {
        let (one, two) = hosts()
        let view = try screen(steps("nativeSoftGrow@0.5/0.4|nativeSoftShrink@0.5/0.4")) { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
        show(2, in: view)
        XCTAssertEqual(two.shownScale.width, 0.5)
        pass(0.1)
        let grown = two.shownScale.width
        XCTAssertGreaterThan(grown, 0.5)
        XCTAssertEqual(one.shownScale.width, 1.5 - grown, accuracy: 0.001)
        XCTAssertGreaterThan(two.shownOpacity, 0.5)
        pass(0.11)
        XCTAssertEqual(two.shownOpacity, 1)
        XCTAssertLessThan(two.shownScale.width, 1)
        XCTAssertEqual(one.shownOpacity, 0)
        XCTAssertTrue(one.superview === view)
        pass(0.2)
        XCTAssertEqual(two.shownScale.width, 1)
        XCTAssertNil(one.superview)
    }

    func testASpringingGrowthStartsAtThePivotOfTheControl() throws {
        let (one, two) = hosts()
        let view = try screen(steps("springGrow@0.5/0.4|springShrink@0.5/0.4")) { element, _ in
            Clip(element.style.image == "one" ? one : two, pivot: CGPoint(x: 80, y: 40))
        }
        let place = one.frame
        show(2, in: view)
        XCTAssertEqual(two.shownFrame, CGRect(x: place.minX + 40, y: place.minY + 20, width: 40, height: 20))
        pass(0.2)
        XCTAssertEqual(two.shownFrame.maxX, place.maxX, accuracy: 0.001)
        XCTAssertEqual(one.shownFrame.midX, place.midX, accuracy: 0.001)
        XCTAssertLessThan(one.shownScale.width, 1)
        pass(0.21)
        XCTAssertEqual(two.shownFrame, place)
    }

    func testAViewKeepsTheOpacityAndTheCornersOfItsPlaceUntilItIsGone() throws {
        let (one, two) = hosts()
        let source = steps("fade/0.2/linear|fade/0.2/linear", around: ".opacity(0.5)").replacingOccurrences(of: ".transition", with: ".cornerRadius(8).transition")
        let view = try screen(source) { element, _ in Clip(element.style.image == "one" ? one : two, opacity: true) }
        XCTAssertEqual(one.shownOpacity, 0.5)
        show(2, in: view)
        XCTAssertEqual(two.shownOpacity, 0)
        XCTAssertEqual(one.shownOpacity, 0.5)
        pass(0.1)
        XCTAssertEqual(two.shownOpacity, 0.25, accuracy: 0.001)
        XCTAssertEqual(one.shownOpacity, 0.25, accuracy: 0.001)
        XCTAssertEqual(one.cornerRadius, 8)
        pass(0.11)
        XCTAssertEqual(two.shownOpacity, 0.5)
        XCTAssertNil(one.superview)
        XCTAssertEqual(one.alphaValue, 1)
        XCTAssertEqual(one.cornerRadius, 0)
    }

    func testAnEntranceAndMirroredKeyframesShowTogether() throws {
        let (one, two) = hosts()
        let view = try screen(steps("slideRight/0.4/linear|")) { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
        two.applyKeyframes(LoomKeyframes(values: ["y": [30, 30], "scale": [0.5, 0.5], "opacity": [0.4, 0.4]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear")),
                           LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
        show(2, in: view)
        pass(0.2)
        XCTAssertNil(one.superview)
        XCTAssertEqual(two.shownFrame.midX, two.frame.midX + 40, accuracy: 0.01)
        XCTAssertEqual(two.shownFrame.midY, two.frame.midY + 30, accuracy: 0.01)
        XCTAssertEqual(two.shownScale.width, 0.5)
        XCTAssertEqual(two.shownOpacity, 0.4, accuracy: 0.001)
    }

    func testAViewThatComesBackWhileItLeavesStays() throws {
        let one = Watched(frame: .zero), two = LoomHostView(frame: .zero)
        let view = try screen(steps("fade/0.2/linear|fade/0.4/linear")) { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
        let windows = one.windows
        show(2, in: view)
        pass(0.1)
        XCTAssertEqual(one.shownOpacity, 0.75, accuracy: 0.001)
        XCTAssertEqual(two.shownOpacity, 0.5, accuracy: 0.001)
        show(1, in: view)
        XCTAssertEqual(one.shownOpacity, 0)
        XCTAssertNotNil(view.element(mounting: one))
        pass(0.1)
        XCTAssertEqual(one.shownOpacity, 0.5, accuracy: 0.001)
        XCTAssertEqual(two.shownOpacity, 0.375, accuracy: 0.001)
        pass(0.11)
        XCTAssertEqual(one.shownOpacity, 1)
        pass(1)
        XCTAssertTrue(one.superview === view)
        XCTAssertEqual(one.shownOpacity, 1)
        XCTAssertNil(two.superview)
        show(2, in: view)
        pass(0.1)
        view.runtime.set("step", .int(1))
        view.updateNow(quietAppears: true)
        XCTAssertEqual(one.shownOpacity, 1)
        XCTAssertNil(two.superview)
        XCTAssertEqual(one.windows, windows)
    }

    func testAViewThatAnotherElementTakesStaysInPlace() throws {
        let (view, one) = try hosted(steps("fade/0.2/linear|fade/0.2/linear"))
        show(2, in: view)
        XCTAssertTrue(one.superview === view)
        XCTAssertEqual(one.shownOpacity, 1)
        XCTAssertFalse(LoomHostMotion.isRunning)
        XCTAssertNotNil(view.element(mounting: one))
        show(0, in: view)
        XCTAssertTrue(one.superview === view)
        pass(0.21)
        XCTAssertNil(one.superview)
    }

    func testALeavingPlayerStopsAtOnce() throws {
        let (one, two) = hosts()
        let first = Clip(one), second = Clip(two)
        let source = steps("fade/0.2|fade/0.2").replacingOccurrences(of: ".transition", with: ".keyframes(duration: 1, params: [\"level\": [0, 10]]).transition")
        let view = try screen(source) { element, _ in element.style.image == "one" ? first : second }
        XCTAssertEqual(first.changes, [true])
        show(2, in: view)
        XCTAssertEqual(first.changes, [true, false])
        XCTAssertEqual(second.changes, [true])
        XCTAssertEqual(view.controlTimelines.count, 1)
        XCTAssertTrue(one.superview === view)
        pass(0.21)
        XCTAssertNil(one.superview)
        XCTAssertEqual(first.changes, [true, false])
    }

    func testAViewShowsAtOnceWhereNothingMayMove() throws {
        let moving = "slideRight/0.4/linear|fade/0.2/linear"
        func rests(_ source: String, attached: Bool = true, framed: Bool = false, change: (LoomView) -> Void) throws -> Bool {
            var made: [LoomHostView] = []
            let view = try screen(source, attached: attached) { _, _ in
                let control: LoomNativeControl = framed ? Framed() : LoomHostedControl(LoomHostView(frame: .zero))
                control.mountHost.hostView.map { made.append($0) }
                return control
            }
            defer {
                view.removeFromSuperview()
                pass(1)
            }
            change(view)
            guard let shown = made.last, made.count == 2 else { return false }
            return shown.shownFrame == shown.frame && shown.superview === view && made[0].superview == nil && !LoomHostMotion.isRunning
        }
        XCTAssertFalse(try rests(steps(moving), change: { self.show(2, in: $0) }))
        XCTAssertTrue(try rests(steps("none"), change: { self.show(2, in: $0) }))
        XCTAssertTrue(try rests(steps(moving), change: {
            $0.runtime.set("step", .int(2))
            $0.updateNow(quietAppears: true)
        }))
        XCTAssertTrue(try rests(steps(moving), change: {
            self.window.inLiveResize = true
            self.show(2, in: $0)
            self.window.inLiveResize = false
        }))
        XCTAssertTrue(try rests(steps(moving), change: { view in LoomAppearance.change { self.show(2, in: view) } }))
        XCTAssertTrue(try rests(steps(moving), attached: false, change: { self.show(2, in: $0) }))
        XCTAssertTrue(try rests(steps("none|fade/0.2"), change: {
            self.window.root.addSubview($0.subviews[0])
            self.show(2, in: $0)
        }))
        XCTAssertTrue(try rests(steps(moving), framed: true, change: { self.show(2, in: $0) }))
        let list = steps(moving).replacingOccurrences(of: "ZStack(alignment: .topLeading) {", with: "ScrollView {")
        XCTAssertTrue(try rests(list, change: { self.show(2, in: $0) }))
        XCTAssertTrue(try rests(steps(moving), change: { view in
            let media = view.media
            view.media = { media?($0, $1) }
        }))
    }

    func testOnlyTheUpdateThatAsksForItIsQuiet() throws {
        let (one, two) = hosts()
        let factory: LoomNativeControlFactory = { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
        let view = try screen(steps("slideRight/0.4/linear|"), factory)
        view.runtime.set("step", .int(2))
        view.updateNow(quietAppears: true)
        XCTAssertEqual(two.shownFrame, two.frame)
        show(1, in: view)
        XCTAssertEqual(one.shownFrame.minX, one.frame.minX + 80)
        pass(1)
        view.media = factory
        show(2, in: view)
        XCTAssertEqual(two.shownFrame.minX, two.frame.minX + 80)
    }

    func testAnAdoptedViewDoesNotEnterAgain() throws {
        let (one, two) = hosts()
        let source = steps("fade/0.2|fade/0.2").replacingOccurrences(of: ".transition", with: ".id(\"clip\").transition")
        let view = try screen(source) { _, _ in LoomHostedControl(one) }
        view.runtime.set("step", .int(0))
        view.updateNow(quietAppears: true)
        XCTAssertFalse(view.adoptNative(LoomHostedControl(two), forElementId: "clip"))
        show(2, in: view)
        XCTAssertTrue(two.superview === view)
        XCTAssertEqual(two.shownOpacity, 1)
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testAViewAndItsClipSlideWithAnAnimatedLayout() throws {
        let (view, one) = try hosted(card())
        func shows(_ left: CGFloat, _ top: CGFloat, line: UInt = #line) {
            assertEqual(one.shownFrame, 10 + left, 10 + top, 80, 40, line: line)
            assertEqual(one.shownClips.viewport, left, top, 100, 60 + top, line: line)
        }
        shows(0, 0)
        set("top", 100, in: view, Self.linear)
        XCTAssertEqual(one.frame, CGRect(x: 10, y: 110, width: 80, height: 40))
        XCTAssertEqual(one.viewport, CGRect(x: 0, y: 100, width: 100, height: 160))
        shows(0, 0)
        pass(0.1)
        shows(0, 25)
        set("top", 0, in: view, Self.linear)
        shows(0, 25)
        pass(0.2)
        shows(0, 12.5)
        pass(0.21)
        shows(0, 0)
        XCTAssertFalse(LoomHostMotion.isRunning)
        set("top", 50, in: view)
        shows(0, 50)
        XCTAssertFalse(LoomHostMotion.isRunning)
        set("left", 40, in: view, Self.linear)
        pass(0.1)
        shows(10, 50)
        set("top", 70, in: view)
        shows(10, 70)
        pass(0.31)
        shows(40, 70)
        one.slide(from: CGPoint(x: 0, y: 30), Self.linear, completion: nil)
        XCTAssertEqual(one.shownFrame, one.frame.offsetBy(dx: 0, dy: 30))
        XCTAssertEqual(one.shownClips.viewport, one.viewport?.offsetBy(dx: 0, dy: 30))
    }

    private static let growing = """
    state side = 0
    ZStack(alignment: .topLeading) { Media("one").frame(width: 80 + side, height: 40 + side).margin(leading: 10, top: 10 + side) }.frame(width: 300, height: 300)
    """

    private func assertEqual(_ shown: CGRect?, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ message: String = "", line: UInt = #line) {
        guard let shown else { return XCTFail("nothing is shown", line: line) }
        for (value, expected) in [(shown.minX, x), (shown.minY, y), (shown.width, width), (shown.height, height)] { XCTAssertEqual(value, expected, accuracy: 0.01, message, line: line) }
    }

    func testAViewGrowsAndShrinksWithAnAnimatedLayout() throws {
        let controls: [(String, (LoomHostView) -> LoomNativeControl)] = [("hosted", { LoomHostedControl($0) }), ("slot", { LoomViewSlot($0) }), ("container", { LoomNativeContainer.wrapping(LoomHostedControl($0)) })]
        for (name, control) in controls {
            let (view, one) = try hosted(Self.growing, control: control)
            let shown = try XCTUnwrap(view.subviews.first)
            set("side", 40, in: view, Self.linear)
            XCTAssertEqual(shown.frame, CGRect(x: 10, y: 50, width: 120, height: 80), name)
            XCTAssertEqual(one.bounds.size, CGSize(width: 120, height: 80), name)
            assertEqual(shown.shownFrame, 10, 10, 80, 40, name)
            pass(0.1)
            assertEqual(shown.shownFrame, 10, 20, 90, 50, name)
            XCTAssertEqual(one.shownFrame.size, shown.shownFrame.size, name)
            set("side", 0, in: view, Self.linear)
            assertEqual(shown.shownFrame, 10, 20, 90, 50, name)
            pass(0.2)
            assertEqual(shown.shownFrame, 10, 15, 85, 45, name)
            pass(0.21)
            XCTAssertEqual(shown.shownFrame, shown.frame, name)
            XCTAssertEqual(one.shownFrame.size, one.frame.size, name)
            XCTAssertFalse(LoomHostMotion.isRunning, name)
            set("side", 20, in: view)
            XCTAssertEqual(shown.shownFrame, CGRect(x: 10, y: 30, width: 100, height: 60), name)
            XCTAssertFalse(LoomHostMotion.isRunning, name)
            view.removeFromSuperview()
        }
    }

    func testAViewThatOnlyGrowsKeepsItsPlaceAndItsCardOpensWithIt() throws {
        let (view, one) = try hosted("""
        state side = 0
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) { Media("one").frame(width: 80, height: 40 + side) }.frame(width: 100, height: 40 + side).clip()
        }.frame(width: 300, height: 300)
        """)
        set("side", 40, in: view, Self.linear)
        XCTAssertEqual(one.viewport, CGRect(x: 0, y: 0, width: 100, height: 80))
        assertEqual(one.shownFrame, 0, 0, 80, 40)
        assertEqual(one.shownClips.viewport, 0, 0, 100, 40)
        pass(0.1)
        assertEqual(one.shownFrame, 0, 0, 80, 50)
        assertEqual(one.shownClips.viewport, 0, 0, 100, 50)
        XCTAssertNil(one.slid)
        pass(0.31)
        XCTAssertEqual(one.shownFrame, one.frame)
        XCTAssertEqual(one.shownClips.viewport, one.viewport)
    }

    func testThePictureOfAViewIsStretchedWhileTheViewGrows() throws {
        let (view, one) = try hosted(Self.growing)
        let layer = try XCTUnwrap(one.layer), inner = SimpleLayer(frame: CGRect(x: 5, y: 5, width: 10, height: 10))
        layer.contents = try XCTUnwrap(LoomPixelImage(width: 8, height: 4, bytesPerRow: 32, pixels: [UInt8](repeating: 0, count: 128)))
        layer.addSublayer(inner)
        set("side", 40, in: view, Self.linear)
        pass(0.1)
        assertEqual(one.paintedPicture?.frame, 0, 0, 90, 50)
        XCTAssertEqual(inner.shownFrame, CGRect(x: 5, y: 5, width: 10, height: 10))
        layer.apply(Self.linear, keyPath: "position", from: CGPoint.zero, to: CGPoint.zero, additive: true)
        assertEqual(one.shownFrame, 10, 50, 90, 50)
        layer.apply(Self.linear, keyPath: "cornerRadius", from: CGFloat(0), to: CGFloat(0))
        assertEqual(one.shownFrame, 10, 50, 90, 50)
        layer.apply(Self.linear, keyPath: "bounds", from: CGRect.zero, to: CGRect.zero, key: "own", additive: true)
        assertEqual(layer.shownFrame, 10, 50, 90, 50)
        layer.apply(Self.linear, keyPath: "bounds", to: layer.bounds)
        XCTAssertEqual(layer.shownFrame.width, 90, accuracy: 0.01)
        layer.removeAnimation(forKey: "bounds")
        XCTAssertEqual(one.shownFrame.size, one.frame.size)
        pass(0.31)
        assertEqual(one.paintedPicture?.frame, 0, 0, 120, 80)
    }

    func testAViewThatGrowsWhileItComesInKeepsItsPath() throws {
        let (view, one) = try hosted("""
        state step = 1
        state side = 0
        ZStack(alignment: .topLeading) {
            if step > 1 { Media("one").frame(width: 80 + side, height: 40 + side).transition("slideRight/0.4/linear|") }
        }.padding(20).frame(width: 300, height: 300)
        """)
        show(2, in: view)
        set("side", 40, in: view, Self.linear)
        assertEqual(one.shownFrame, 100, 20, 80, 40)
        pass(0.1)
        assertEqual(one.shownFrame, 80, 20, 90, 50)
        pass(0.31)
        XCTAssertEqual(one.shownFrame, one.frame)
    }

    func testAViewThatGoesToAnEmptyPlaceShrinksFromWhereItIs() {
        for place in [CGRect.null, CGRect(x: 0, y: 0, width: -20, height: CGFloat.infinity)] {
            let one = LoomHostView(frame: CGRect(x: 10, y: 20, width: 80, height: 40))
            LoomViewSlot(one).move(to: place, curve: Self.linear)
            XCTAssertEqual(one.frame, .zero)
            assertEqual(one.shownFrame, 10, 20, 80, 40, "\(place)")
            pass(0.1)
            assertEqual(one.shownFrame, 7.5, 15, 60, 30, "\(place)")
        }
    }

    func testAViewThatLeavesTheScreenDoesNotGoOnGrowing() throws {
        let (view, one) = try hosted(Self.growing)
        set("side", 40, in: view, Self.linear)
        pass(0.1)
        one.removeFromSuperview()
        XCTAssertEqual(one.shownFrame, one.frame)
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testTheClipOfThePageStaysWhileAViewSlides() throws {
        let (view, one) = try hosted(card(of: "", on: ".clip()"))
        let page = CGRect(x: 0, y: 0, width: 300, height: 300)
        XCTAssertEqual(one.viewport, page)
        set("top", 100, in: view, Self.linear)
        pass(0.1)
        XCTAssertEqual(one.shownFrame.minY, 35, accuracy: 0.01)
        XCTAssertEqual(one.shownClips.viewport, page)
    }

    func testAnOffscreenCardStaysClippedUntilItSlidesBack() throws {
        let (view, one) = try hosted(card(on: ".clip()"))
        set("top", 320, in: view)
        set("top", 340, in: view, Self.linear)
        XCTAssertEqual(one.shownClips.viewport, .null)
        set("top", 0, in: view, Self.linear)
        pass(0.2)
        XCTAssertTrue(try XCTUnwrap(one.shownClips.viewport).contains(one.shownFrame))
    }

    func testTheRoundedCardGoesWithTheViewItCuts() throws {
        let (view, one) = try hosted("""
        state top = 0
        state radius = 10
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) { Media("one").frame(width: 80, height: 40); Rect().frame(width: 80, height: 40 + top) }.cornerRadius(radius).clip().margin(top: top)
        }.frame(width: 300, height: 300)
        """)
        func shown() -> [CGFloat] { one.shownClips.rounded.flatMap { [$0.rect.minY.rounded(), $0.rect.height.rounded()] } }
        XCTAssertEqual(shown(), [0, 80])
        set("top", 100, in: view, Self.linear)
        XCTAssertEqual(one.roundedClips.map(\.rect), [CGRect(x: 0, y: 100, width: 80, height: 180)])
        XCTAssertEqual(shown(), [0, 80])
        pass(0.1)
        XCTAssertEqual(one.shownFrame.minY, 25, accuracy: 0.01)
        XCTAssertEqual(shown(), [25, 105])
        pass(0.31)
        XCTAssertEqual(one.shownClips.rounded, one.roundedClips)
        set("radius", 0, in: view)
        XCTAssertEqual(shown(), [])
        view.runtime.set("radius", .int(10))
        set("top", 0, in: view, Self.linear)
        XCTAssertEqual(one.roundedClips.count, 1)
        XCTAssertEqual(shown(), [])
        pass(0.41)
        XCTAssertEqual(shown(), [0, 80])
    }

    func testTheClipJumpsWithTheLayoutWhileTheAppSlidesTheView() throws {
        let (view, one) = try hosted(card())
        one.slide(from: CGPoint(x: 0, y: 30), Self.linear, completion: nil)
        set("top", 200, in: view)
        XCTAssertEqual(one.shownFrame, one.frame.offsetBy(dx: 0, dy: 30))
        XCTAssertTrue(try XCTUnwrap(one.shownClips.viewport).contains(one.shownFrame))
    }

    func testAViewSlidesWhenARowAppearsAboveIt() throws {
        let (view, one) = try hosted("""
        meta structuralAnimation = 0.2
        state rows = 0
        VStack(spacing: 0, alignment: .leading) {
            for row in range(rows) key row { Rect().frame(width: 40, height: 30) }
            Media("one").frame(width: 80, height: 40)
        }.frame(width: 300, height: 300)
        """)
        let place = one.frame
        set("rows", 2, in: view)
        XCTAssertGreaterThan(one.frame.minY, place.minY + 20)
        XCTAssertEqual(one.shownFrame, place)
        pass(0.1)
        XCTAssertGreaterThan(one.shownFrame.minY, place.minY + 5)
        XCTAssertLessThan(one.shownFrame.minY, one.frame.minY)
        pass(0.11)
        XCTAssertEqual(one.shownFrame, one.frame)
    }

    func testAViewWithATransitionSlidesWithTheAnimationOfItsElement() throws {
        let (view, one) = try hosted(card(".transition(\"fade|fade\").animation(0.4)"))
        set("top", 100, in: view)
        XCTAssertEqual(one.shownFrame.minY, 10)
        pass(0.1)
        XCTAssertLessThan(one.shownFrame.minY, 30)
        pass(0.1)
        XCTAssertEqual(one.shownFrame.minY, 60, accuracy: 0.5)
        pass(0.21)
        XCTAssertEqual(one.shownFrame.minY, 110)
        XCTAssertFalse(LoomHostMotion.isRunning)
    }

    func testAMotionControlGetsThePlaceAndTheCurve() throws {
        let (one, _) = hosts()
        let clip = Clip(one)
        let view = try screen(card(".transition(\"fade|fade\").animation(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5, duration: 0.2)")) { _, _ in clip }
        XCTAssertEqual(clip.moves.map(\.frame), [CGRect(x: 10, y: 10, width: 80, height: 40)])
        XCTAssertEqual(clip.moves.map(\.curve), [nil])
        XCTAssertEqual(clip.updates.first, false)
        set("top", 20, in: view)
        set("top", 40, in: view, Self.linear)
        XCTAssertEqual(clip.updates.last, true)
        window.inLiveResize = true
        set("top", 60, in: view, Self.linear)
        window.inLiveResize = false
        XCTAssertEqual(clip.updates.last, false)
        XCTAssertEqual(clip.moves.map(\.frame.minY), [10, 30, 50, 70])
        let spring = LoomCurve(kind: .spring(mass: 3, stiffness: 1000, damping: 500, springDuration: 0.5), duration: 0.2, delay: 0)
        XCTAssertEqual(clip.moves.map(\.curve), [nil, spring, Self.linear, nil])
    }

    func testAMoveStartsWhereAnEnteringViewIsShown() throws {
        for (transition, control) in [("slideRight/0.4/linear|", { LoomHostedControl($0) }), ("grow@0.5/0.4/linear|", { LoomViewSlot($0) })] as [(String, (LoomHostView) -> LoomNativeControl)] {
            let (view, one) = try hosted(card(".transition(\"\(transition)\")"), control: control)
            set("step", 0, in: view)
            set("step", 1, in: view)
            pass(0.1)
            let shown = one.shownFrame
            XCTAssertNotEqual(shown.origin, one.frame.origin, transition)
            set("top", 100, in: view, Self.linear)
            XCTAssertEqual(one.shownFrame.minX, shown.minX, accuracy: 0.001, transition)
            XCTAssertEqual(one.shownFrame.minY, shown.minY, accuracy: 0.001, transition)
            XCTAssertEqual(one.shownFrame.width, shown.width, accuracy: 0.001, transition)
            pass(0.41)
            XCTAssertEqual(one.shownFrame, one.frame, transition)
            view.removeFromSuperview()
        }
    }

    func testAViewIsPlacedAtOnceWhereItMayNotSlide() throws {
        func jumps(_ source: String, attached: Bool = true, _ change: (LoomView) throws -> Void) throws -> Bool {
            var shown = LoomHostView(frame: .zero)
            let view = try screen(source, attached: attached) { _, _ in
                shown = LoomHostView(frame: .zero)
                return LoomHostedControl(shown)
            }
            defer {
                view.removeFromSuperview()
                pass(1)
            }
            let place = shown.frame
            try change(view)
            return shown.frame != place && shown.shownFrame == shown.frame && !LoomHostMotion.isRunning
        }
        XCTAssertFalse(try jumps(card(), { self.set("top", 100, in: $0, Self.linear) }))
        XCTAssertTrue(try jumps(card(), attached: false, { self.set("top", 100, in: $0, Self.linear) }))
        XCTAssertTrue(try jumps(card(), { view in LoomAppearance.change { self.set("top", 100, in: view, Self.linear) } }))
        XCTAssertTrue(try jumps(card(), {
            self.window.inLiveResize = true
            self.set("top", 100, in: $0, Self.linear)
            self.window.inLiveResize = false
        }))
        XCTAssertTrue(try jumps(card(), {
            self.set("step", 0, in: $0)
            $0.runtime.set("top", .int(100))
            self.set("step", 1, in: $0, Self.linear)
        }))
        let list = "state top = 0\nScrollView { VStack(spacing: 0) { Rect().frame(width: 40, height: 60 + top); Media(\"one\").frame(width: 80, height: 40); Rect().frame(width: 40, height: 900) } }.id(\"list\").frame(width: 300, height: 300)"
        XCTAssertTrue(try jumps(list, {
            self.set("top", 30, in: $0, Self.linear)
            self.pass(1)
            try XCTUnwrap($0.element(id: "list")).scrollOffset.y = 50
            $0.followScrolling()
        }))
        XCTAssertTrue(try jumps(card(), {
            let opening = card().replacingOccurrences(of: "state top = 0", with: "state top = 100").appending(".onAppear { withAnimation(0.3) { top = 200 } }")
            $0.update(context: LoomUIContext(theme: .light, localize: { $0 }), document: try LoomCompiler.compile(opening))
        }))
        XCTAssertTrue(try jumps(card(".transition(\"fade|fade\")", of: ".id(\"card\")").replacingOccurrences(of: "state top = 0", with: "state top = 100"), {
            let host = LoomPresentationHost(frame: self.window.root.bounds)
            self.window.root.addSubview(host)
            $0.setPresentationHosts([(try XCTUnwrap($0.element(id: "card")), host)])
        }))
    }

    func testAStrangeLengthOfAMoveComesToAnEnd() throws {
        let strange = ["meta structuralAnimation = 99999999999": "", "": ".transition(\"fade|fade\").animation(\"inf\")", "state unused = 0": ".transition(\"fade|fade\").animation(delay: 99999999999, duration: 1)"]
        for (head, animation) in strange {
            for control in [{ LoomHostedControl($0) }, { LoomViewSlot($0) }] as [(LoomHostView) -> LoomNativeControl] {
                let (view, one) = try hosted("""
                \(head)
                state rows = 0
                VStack(spacing: 0, alignment: .leading) {
                    for row in range(rows) key row { Rect().frame(width: 40, height: 30) }
                    Media("one").frame(width: 80, height: 40)\(animation)
                }.frame(width: 300, height: 300)
                """, trust: .untrusted, control: control)
                let place = one.frame
                set("rows", 2, in: view)
                XCTAssertNotEqual(one.frame, place, head + animation)
                XCTAssertEqual(one.shownFrame, place, head + animation)
                pass(20.1)
                XCTAssertEqual(one.shownFrame, one.frame, head + animation)
                XCTAssertFalse(LoomHostMotion.isRunning, head + animation)
                view.removeFromSuperview()
            }
        }
    }

    func testStrangeLengthsAndScalesComeToAnEnd() throws {
        for transition in ["fade/nan|fade/nan", "fade/inf|fade/inf", "grow@nan/1e300|shrink@inf/1e300", "springGrow@-3/-1|springShrink@1e300/-1", "slideRight@inf/1|slideLeft@nan/1"] {
            let (one, two) = hosts()
            let view = try screen(steps(transition), trust: .untrusted) { element, _ in LoomHostedControl(element.style.image == "one" ? one : two) }
            show(2, in: view)
            for _ in 0 ..< 2 {
                for shown in [one, two] {
                    XCTAssertTrue([shown.shownFrame.minX, shown.shownFrame.width, CGFloat(shown.shownOpacity)].allSatisfy { $0.isFinite && abs($0) <= 200_000 }, transition)
                }
                pass(5.1)
            }
            XCTAssertNil(one.superview, transition)
            XCTAssertEqual(two.shownFrame, two.frame, transition)
            XCTAssertFalse(LoomHostMotion.isRunning, transition)
            view.removeFromSuperview()
        }
    }
}
#endif
