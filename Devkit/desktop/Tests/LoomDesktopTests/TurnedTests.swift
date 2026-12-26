@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class TurnedTests: XCTestCase {
    private func shot(_ body: String, _ steps: [String] = []) throws -> Data {
        return try pictureData("ZStack { \(body) }.fillWidth().fillHeight()", CGSize(width: 160, height: 120), steps)
    }

    func testTextTurnsAndMirrors() throws {
        for view in ["Text(\"Turned\").font(24)", "Text(\"Hi 👋\").font(24)", "HStack { Text(\"A\") Rect().fill(\"red\").frame(width: 30, height: 20) }", "Text(\"Turned\").mask(\"gradient\")"] {
            let straight = try shot(view), shots = try [".rotation(180)", ".rotation(90)", ".rotation(20)", ".scale(x: -1, y: 1)", ".scale(x: 1, y: -1)", ".transform(matrix: [1, 0.3, -0.4, 1, 0, 0])", ".transform(matrix: [1.5, 0, 0, 0.8, 0, 0])"].map { try shot(view + $0) }
            XCTAssertEqual(Set(shots + [straight]).count, 8, view)
            XCTAssertEqual(straight, try shot(view + ".rotation(0)"), view)
        }
    }

    func testAnUnevenScaleStretchesTheWholeView() throws {
        let views = [
            "Rect().fill(\"red\").cornerRadius(16).frame(width: 50, height: 32)",
            "Circle().fill(\"red\").frame(width: 40, height: 40)",
            "Rect().fill(\"red\").border(\"blue\", 6).cornerRadius(12).frame(width: 50, height: 32)",
            "Rect().border(\"blue\", width: 3, dash: [6, 4]).cornerRadius(12).frame(width: 50, height: 32)",
            "Rect().gradient(type: \"conic\", colors: [\"red\", \"blue\"]).cornerRadius(12).frame(width: 50, height: 32)",
            "Text(\"Wide\").font(20)",
            "Text(\"Hi 👋\").font(20)",
            "Text(\"Wide\").font(20).padding(6).background(\"yellow\").cornerRadius(14)",
            "ZStack { Rect().fill(\"red\") Circle().fill(\"blue\") }.frame(width: 50, height: 32).cornerRadius(16).clip()",
            "ZStack { Text(\"Wide\").font(30) }.frame(width: 50, height: 32).background(\"yellow\").cornerRadius(16).clip()",
            "Rect().fill(\"red\").frame(width: 50, height: 32).mask(path: \"M0 32 L25 0 L50 32\", stroke: 6)",
        ]
        for view in views {
            for (across, down) in [(2.0, 1.0), (0.5, 1.5)] {
                let stretched = try shot(view + ".transform(matrix: [\(across), 0, 0, \(down), 0, 0])")
                XCTAssertNotEqual(stretched, try shot(view), view)
                XCTAssertEqual(try shot(view + ".scale(x: \(across), y: \(down))"), stretched, view)
                XCTAssertEqual(try shot("ZStack { \(view) }.scale(x: \(across), y: \(down))"), stretched, view)
                XCTAssertEqual(try shot(view + ".keyframes(scaleX: [\(across), \(across)], scaleY: [\(down), \(down)], duration: 9)"), stretched, view)
            }
            XCTAssertEqual(try shot(view + ".rotation3D(60, axis: \"x\", perspective: 0)"), try shot(view + ".transform(matrix: [1, 0, 0, 0.5, 0, 0])"), view)
        }
    }

    func testCornersAndLettersAreStretchedWithTheirView() throws {
        func halfTurned(_ view: String) -> String { "ZStack { \(view).scale(x: -2, y: -1) }.frame(width: 120, height: 60).rotation(180)" }
        for view in ["Circle().fill(\"red\").frame(width: 40, height: 40)", "Rect().fill(\"red\").border(\"blue\", 6).cornerRadius(12).frame(width: 50, height: 32)", "Text(\"Wide\").font(20).frame(width: 60, height: 40)"] {
            let (stretched, turned) = (try pixels(of: shot(view + ".scale(x: 2, y: 1)"), count: 320 * 240), try pixels(of: shot(halfTurned(view)), count: 320 * 240))
            XCTAssertTrue(stretched.contains { $0 < 100 })
            XCTAssertLessThanOrEqual(zip(stretched, turned).map { abs(Int($0) - Int($1)) }.max() ?? 255, 32, view)
        }
    }

    func testAChildOfAViewThatCannotBeStretchedIsStretchedOnItsOwn() throws {
        try XCTSkipUnless(loom_glass_supported())
        let circle = "Circle().fill(\"red\").frame(width: 40, height: 40)", clear = "Rect().fill(\"white\").frame(width: 10, height: 10).blend(\"multiply\")", scale = ".scale(x: 2, y: 1)"
        XCTAssertEqual(try shot("ZStack { \(circle) \(clear) }\(scale)"), try shot("ZStack { \(circle).transform(matrix: [2, 0, 0, 1, 0, 0]) \(clear)\(scale) }"))
    }

    func testAStretchedViewKeepsTheBlendsAndBackdropsInIt() throws {
        guard loom_glass_supported() else { return }
        let sheet = "Rect().fill(\"yellow\").cornerRadius(12).frame(width: 60, height: 60)", dot = "Circle().fill(\"blue\").frame(width: 30, height: 30)"
        let multiply = ".blend(\"multiply\")", scale = ".scale(x: 2, y: 1)"
        XCTAssertEqual(try shot("ZStack { \(sheet) \(dot)\(multiply) }\(scale)"), try shot("ZStack { \(sheet)\(scale) \(dot)\(multiply)\(scale) }"))
        let mixed = try shot("ZStack { \(sheet)\(scale) ZStack { \(dot)\(scale) }\(multiply) }")
        XCTAssertNotEqual(mixed, try shot("ZStack { \(sheet)\(scale) ZStack { \(dot)\(scale) } }"))
        XCTAssertEqual(try shot("ZStack { \(sheet)\(scale) ZStack { \(dot) }\(multiply)\(scale) }"), mixed)
        XCTAssertEqual(try shot("ZStack { \(sheet) ZStack { \(dot) }\(multiply) }\(scale)"), mixed)
        func panel(_ modifier: String) -> String {
            "ZStack { Rect().fill(\"red\").frame(width: 140, height: 80) Rect().fill(\"blue\").frame(width: 40, height: 80) ZStack { Rect().backdrop(\"popover\").cornerRadius(10).frame(width: 50, height: 40) }\(modifier) }"
        }
        let live = try shot(panel(scale)), flat = try shot(panel(".scale(x: -2, y: 1)"))
        XCTAssertEqual(try shot(panel(".transform(matrix: [2, 0, 0, 1, 0, 0])")), live)
        XCTAssertGreaterThan(try zip(pixels(of: live, count: 320 * 240), pixels(of: flat, count: 320 * 240)).map { abs(Int($0) - Int($1)) }.max() ?? 0, 100)
    }

    func testAGradientTurnsWithItsView() throws {
        let box = "Rect().gradient(colors: [\"#ff0000\", \"#ff0000\", \"#0000ff\", \"#0000ff\"], stops: [0, 0.5, 0.5, 1], angle: 0).frame(width: 80, height: 40)"
        func halves(_ stack: String, _ colors: [String], _ size: String) throws -> Data {
            try shot("\(stack)(spacing: 0) { \(colors.map { "Rect().fill(\"\($0)\").frame(\(size))" }.joined(separator: " ")) }")
        }
        let reversed = try halves("HStack", ["#0000ff", "#ff0000"], "width: 40, height: 40")
        for half in [".rotation(180)", ".scale(x: -1, y: 1)", ".transform(matrix: [-1, 0, 0, -1, 0, 0])"] { XCTAssertEqual(try shot(box + half), reversed, half) }
        XCTAssertEqual(try shot(box + ".rotation(90)"), try halves("VStack", ["#ff0000", "#0000ff"], "width: 40, height: 40"))
    }

    func testAViewWithDepthIsATrapezoid() throws {
        for (axis, blend) in [("x", ""), ("y", ""), ("y", ".blend(\"multiply\")")] {
            var spin = LoomRotation3D()
            spin.degrees = axis == "x" ? [45, 0, 0] : [0, 45, 0]
            spin.depth = -1.0 / 120
            let whole = Homography(spin.transform)
            let picture = try XCTUnwrap(TestPNG.decode(shot("Rect().fill(\"#ffffff\") Rect().fill(\"#ff0000\").frame(width: 80, height: 60)\(blend).rotation3D(45, axis: \"\(axis)\", perspective: 120)")))
            for (x, y) in [(-40.0, -30.0), (40, -30), (40, 30), (-40, 30)] {
                for (inside, reach) in [(true, 0.94), (false, 1.06)] {
                    let place = try XCTUnwrap(whole.apply(x * reach, y * reach)), scale = Double(picture.width) / 160
                    let color = picture.rgb(Int((place.x + 80) * scale), Int((place.y + 60) * scale))
                    XCTAssertEqual(color.r > 200 && color.g < 60, inside, "\(axis)\(blend) \(x) \(y) \(inside) \(color)")
                }
            }
        }
    }

    private func color(_ body: String, _ x: Double, _ y: Double) throws -> [Int] {
        let picture = try XCTUnwrap(TestPNG.decode(shot(body))), scale = Double(picture.width) / 160
        let color = picture.rgb(Int(x * scale), Int(y * scale))
        return [color.r, color.g, color.b]
    }

    func testADeepViewIsDrawnWhereItReachesTheWindow() throws {
        XCTAssertEqual(try color("Rect().fill(\"#ff0000\").frame(width: 200, height: 100).offset(x: 230).rotation3D(60, axis: \"y\", perspective: 120)", 156, 60), [255, 0, 0])
    }

    func testAViewBehindTheEyeIsNotDrawn() throws {
        for slope in ["0.0000001", "0"] {
            let behind = "[1, 0, 0, \(slope), 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, -1]"
            XCTAssertEqual(try shot("Rect().fill(\"#ff0000\").frame(width: 80, height: 60).transform(matrix: \(behind))"), try shot("Rect().frame(width: 80, height: 60)"), slope)
        }
    }

    func testABlendStaysInAViewWithDepth() throws {
        let views = "ZStack { Rect().fill(\"#0000ff\").frame(width: 120, height: 100) Rect().fill(\"#ff0000\").frame(width: 80, height: 60).blend(\"multiply\").rotation3D(30, axis: \"y\") }"
        XCTAssertEqual(try color(views, 80, 60), [0, 0, 0])
        let child = "ZStack { Rect().fill(\"#0000ff\").frame(width: 120, height: 100) ZStack { Rect().fill(\"#ff0000\").frame(width: 80, height: 60).blend(\"multiply\") }.rotation3D(30, axis: \"y\") }"
        XCTAssertEqual(try color(child, 80, 60), [0, 0, 0])
        let nested = child.replacingOccurrences(of: " ZStack { Rect()", with: " ZStack { ZStack { Rect()").replacingOccurrences(of: ".rotation3D(30, axis: \"y\")", with: ".rotation3D(20, axis: \"y\") }.rotation3D(10, axis: \"y\")")
        XCTAssertEqual(try color(nested, 80, 60), [0, 0, 0])
        let stretched = child.replacingOccurrences(of: ".rotation3D(30, axis: \"y\")", with: ".transform(matrix: [0.8, 0, 0, 0.002, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])")
        XCTAssertEqual(try color(stretched, 80, 60), [0, 0, 0])
    }

    func testGlassInAViewWithDepthStillBlursTheWindow() throws {
        let stripes = (0..<16).map { "Rect().fill(\"\($0 % 2 == 0 ? "#000000" : "#ffffff")\").frame(width: 10, height: 120)" }.joined(separator: " ")
        let views = "ZStack { HStack(spacing: 0) { \(stripes) } ZStack { Rect().frame(width: 80, height: 60).backdrop(blur: 20) }.rotation3D(30, axis: \"y\") }"
        let dark = try color(views, 75, 60)[0], light = try color(views, 85, 60)[0]
        XCTAssertLessThan(abs(dark - light), 40)
        let bare = "ZStack { HStack(spacing: 0) { \(stripes) } BLUR }", blur = "Rect().frame(width: 80, height: 60).backdrop(material: \"variableBlur\", blur: 6, fade: \"top\", edgeSize: 40)"
        XCTAssertNotEqual(try shot(bare.replacingOccurrences(of: "BLUR", with: blur + ".rotation3D(30, axis: \"y\")")), try shot(bare.replacingOccurrences(of: "BLUR", with: "")))
    }

    func testTheMapOfADisplacedBackdropIsNeverSeen() throws {
        let views = "ZStack { Rect().fill(\"#ff0000\").frame(width: 160, height: 120) ZStack { Rect().fill(\"#00ff00\").frame(width: 80, height: 60) }.backdrop(material: \"displacement\", displacement: 20) }"
        XCTAssertEqual(try color(views, 80, 60), [255, 0, 0])
        let map = "Rect().fill(\"#00ff00\").frame(width: 80, height: 60)"
        for part in ["for n in [1, 2] key n { \(map) }", "for n in [1, 2] key n { if n > 1 { \(map) } }"] {
            XCTAssertEqual(try color(views.replacingOccurrences(of: map, with: part), 80, 60), [255, 0, 0], part)
        }
    }

    func testAGlassPanelInAViewWithDepthShowsTheWindow() throws {
        func panel(_ window: String) throws -> [Int] {
            try color("ZStack { Rect().fill(\"\(window)\").frame(width: 160, height: 120) ZStack { ZStack { }.frame(width: 80, height: 60).glass() }.transform(matrix: [1, 0, 0, 0.004, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]) }", 80, 60)
        }
        let red = try panel("#ff0000"), blue = try panel("#0000ff")
        XCTAssertGreaterThan(red[0] - blue[0], 60)
        XCTAssertGreaterThan(blue[2] - red[2], 60)
    }

    func testAConstantDepthIsAFlatTurn() throws {
        let view = "Text(\"Turned\").font(24)"
        XCTAssertEqual(try shot(view + ".transform(matrix: [1, 0.5, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])"), try shot(view + ".transform(matrix: [2, 1, 0, 0, 0, 2, 0, 0, 0, 0, 1, 0, 0, 0, 0, 2])"))
    }

    private func sides(_ body: String, _ steps: [String] = []) throws -> (left: Int, right: Int) {
        let picture = try XCTUnwrap(TestPNG.decode(shot(body, steps)))
        let heights = (0..<picture.width).map { x in
            (0..<picture.height).filter { y in
                let color = picture.rgb(x, y)
                return color.r > color.g + 40 && color.r > color.b + 40
            }.count
        }.filter { $0 > 0 }
        guard heights.count > 10 else { throw NSError(domain: "nothing red: \(heights)", code: 1) }
        return (heights[2], heights[heights.count - 3])
    }

    func testACubeFaceIsATrapezoid() throws {
        let faces = ["#ff0000", "#0000ff"].map { "Rect().fill(\"\($0)\").frame(width: 130, height: 90)" }.joined(separator: " ")
        let heights = try sides("ZStack { \(faces) }.frame(width: 130, height: 90).cube(progress: 0.5, direction: \"right\", settle: false)", ["--scale", "4"])
        XCTAssertGreaterThan(abs(heights.left - heights.right), 6)
    }

    func testTheColorOfATiltIsPartOfTheTrapezoid() throws {
        let heights = try sides("Rect().frame(width: 80, height: 60).pointerTransform(yaw: 45, perspective: 120, raw: true, colors: [\"#ff0000\", \"#ff0000\"])", ["--hover", "115,60", "--wait", "0.2"])
        XCTAssertGreaterThan(abs(heights.left - heights.right), 4)
    }

    func testTheColorOfATiltMixesAtRestAndWhenItTilts() throws {
        let views = "ZStack { Rect().fill(\"#0000ff\").frame(width: 120, height: 100) Rect().frame(width: 80, height: 60).pointerTransform(yaw: 45, perspective: 120, raw: true, colors: [\"#ff0000\", \"#ff0000\"]).blend(\"multiply\") }"
        for steps in [[], ["--hover", "115,60", "--wait", "0.2"]] {
            let picture = try XCTUnwrap(TestPNG.decode(shot(views, steps))), color = picture.rgb(picture.width / 2, picture.height / 2)
            XCTAssertEqual([color.r, color.g, color.b], [0, 0, 0], "\(steps)")
        }
    }

    func testTheColorOfATiltDoesNotShowThroughFadedText() throws {
        let views = "ZStack { Rect().fill(\"#ffffff\") Text(\"\u{2588}\u{2588}\u{2588}\").font(40).color(\"#000000\").pointerTransform(yaw: 6.5, perspective: 800, colors: [\"#ff0000\", \"#ff0000\"]).opacity(0.5) }"
        let ink = try color(views, 80, 60)
        XCTAssertLessThan(abs(ink[0] - ink[1]), 4, "\(ink)")
        XCTAssertLessThan(abs(ink[0] - 128), 4, "\(ink)")
    }

    func testABackdropThatCannotBeDrawnLeavesItsParentATrapezoid() throws {
        let heights = try sides("ZStack { Rect().fill(\"#ff0000\").frame(width: 80, height: 60) Rect().frame(width: 20, height: 20).backdrop(blur: 10).rotation(30) }.rotation3D(45, axis: \"y\", perspective: 120)")
        XCTAssertGreaterThan(abs(heights.left - heights.right), 4)
    }

    func testAViewWithoutWidthOrHeightShowsItsChildrenAsATrapezoid() throws {
        for size in ["width: 80, height: 60", "width: 0, height: 60", "width: 80, height: 0", "width: 0, height: 0"] {
            let heights = try sides("ZStack { Rect().fill(\"#ff0000\").frame(width: 80, height: 60) }.frame(\(size)).rotation3D(45, axis: \"y\", perspective: 120)")
            XCTAssertGreaterThan(abs(heights.left - heights.right), 4, size)
        }
    }

    func testAPictureThatComesNearIsDrawnLarger() {
        var bend = Homography(), size = 0.0
        bend.p = -0.006
        _ = Canvas().tilted(Area(left: 0, top: 0, right: 600, bottom: 400), CGRect(x: 0, y: 0, width: 100, height: 60), bend) { canvas, _ in
            size = canvas.t.a
            return true
        }
        XCTAssertGreaterThan(size, 5)
    }

    func testAChildNearTheEyeLeavesItsParentATrapezoid() throws {
        let child = "Rect().fill(\"#0000ff\").frame(width: 80, height: 10).rotation3D(80, axis: \"y\", perspective: 30)"
        let parent = "ZStack { Rect().fill(\"#ff0000\").frame(width: 80, height: 60) \(child) }.frame(width: 80, height: 60).rotation3D(45, axis: \"y\", perspective: 120)"
        XCTAssertEqual(try color(parent, 100, 60), [255, 0, 0])
        XCTAssertGreaterThan(try color(parent, 106, 60)[1], 200)
    }

    func testAFarPartOfALongViewIsDrawn() {
        var canvas = Canvas(), seen = Area.nowhere, bend = Homography()
        canvas.t = .translation(0, -120_000)
        bend.q = 1e-7
        _ = canvas.tilted(Area(left: 0, top: 0, right: 160, bottom: 120), CGRect(x: 0, y: 0, width: 100, height: 150_000), bend) { canvas, visible in
            seen = canvas.t.inverse!.area(visible.rect)
            return true
        }
        XCTAssertGreaterThan(seen.bottom, 119_000)
    }

    func testAWideViewKeepsItsDepth() throws {
        let views = "Rect().fill(\"#ff0000\").frame(width: 3400, height: 60).rotation3D(1, axis: \"y\", perspective: 1000)"
        let flat = "Rect().fill(\"#ff0000\").frame(width: 3400, height: 60)"
        XCTAssertNotEqual(try shot(views), try shot(flat))
        var canvas = Canvas(), side = 0.0
        canvas.t = .translation(-1620, 30)
        let spin = Homography(Affine.translation(-1700, -30)).then(Homography(Affine.translation(1700, 30)))
        var deep = spin
        deep.p = 1e-5
        XCTAssertFalse(canvas.tilted(Area(left: 0, top: 0, right: 160, bottom: 120), CGRect(x: 0, y: 0, width: 5000, height: 60), Homography(Affine(a: .nan, b: 0, c: 0, d: 1, tx: 0, ty: 0))) { _, _ in true })
        _ = canvas.tilted(Area(left: 0, top: 0, right: 160, bottom: 120), CGRect(x: 0, y: 0, width: 5000, height: 60), deep) { canvas, _ in
            side = canvas.t.a * 5000 * canvas.scale
            return true
        }
        XCTAssertGreaterThan(side, 0)
        XCTAssertLessThanOrEqual(side, 4096)
    }

    func testAShadowTurnsWithItsView() throws {
        let plate = "Rect().fill(\"red\").frame(width: 80, height: 20).shadow(radius: 6, y: 8)"
        XCTAssertNotEqual(try shot(plate + ".rotation(180)"), try shot(plate))
        XCTAssertNotEqual(try shot("ZStack { \(plate) }.rotation(30)"), try shot("Rect().fill(\"red\").frame(width: 80, height: 20).rotation(30)"))
    }

    func testATextWithAnEmojiIsBlurredRecoloredAndCastsItsOwnShadow() throws {
        let text = "Text(\"Hi 👋\").font(24).color(\"white\")"
        let shots = try [".blur(3)", ".colorEffect(\"tint\", \"#0000FF\")", ".shadow(color: \"black\", radius: 3, opacity: 0.8, path: false)", ""].map { try shot(text + $0) }
        XCTAssertEqual(Set(shots).count, 4)
    }

    func testAScaledViewKeepsTheSizeOfItsContentWhileItMoves() throws {
        func steady(_ scale: Double) throws -> (size: Double, move: Affine) {
            var c = Canvas()
            c.t = Affine.scale(scale, scale).then(.translation(40 * scale, -7))
            let (size, move) = try XCTUnwrap(c.steady), place = Affine.scale(size, size).then(move)
            XCTAssertEqual(place.a, c.t.a, accuracy: 1e-12)
            XCTAssertEqual([place.tx, place.ty], [c.t.tx, c.t.ty])
            XCTAssertTrue((0.7...1.04).contains(move.a), "\(scale)")
            return (size, move)
        }
        XCTAssertEqual(try [1, 1.03, 0.97, 0.9, 0.8].map { try steady($0).size }, [1, 1, 1, 1, 1])
        XCTAssertEqual(try [2, 1.9, 1.5].map { try steady($0).size }, [2, 2, 2])
        _ = try [0.1, 0.33, 0.7, 1.2, 3, 17].map(steady)
        for t in [Affine.scale(1, 1.2), .rotation(0.1), .scale(-1, 1), .scale(0, 0)] {
            var c = Canvas()
            c.t = t
            XCTAssertNil(c.steady)
        }
    }

    func testAnAreaWidensToWholeSteps() {
        let area = Area(left: -1, top: 64, right: 65, bottom: 127.5).widened(to: 64)
        XCTAssertEqual([area.left, area.top, area.right, area.bottom], [-64, 64, 128, 128])
    }

    private func capture(_ drawing: @escaping () -> Void) throws -> Data {
        try paintedData(CGSize(width: 100, height: 100)) { _ in
            Canvas().fill(CGRect(x: 0, y: 0, width: 100, height: 100), Ink(1, 1, 1))
            drawing()
        }
    }

    func testAShadowDrawnWithoutABitmapTurnsWithItsShape() throws {
        let box = CGRect(x: 0, y: 0, width: 30, height: 20), black = Ink(0, 0, 0)
        for turn in [Affine.scale(-1, 1).then(.translation(60, 30)), Affine.rotation(.pi / 4).then(.translation(50, 20)), Affine.rotation(.pi).then(.translation(70, 70))] {
            var c = Canvas()
            c.t = turn
            let hard = try capture { c.shadow(box, Radii(4), dx: 12, dy: 6, blur: 0, black) }
            XCTAssertEqual(hard, try capture { c.moved(12, 6, opacity: 1).fill(box, Radii(4), black) })
            let soft = try capture { c.shadow(box, Radii(4), dx: 12, dy: 6, blur: 3, black) }
            XCTAssertNotEqual(soft, hard)
            XCTAssertNotEqual(soft, try capture {})
        }
    }

    private func pixels(_ drawing: @escaping () -> Void) throws -> [UInt8] { try pixels(of: capture(drawing), count: 100 * 100) }

    private func pixels(of picture: Data, count: Int) throws -> [UInt8] {
        let file = temporaryFile(".png")
        try picture.write(to: file)
        let id = loom_image_open(file.path)
        defer { loom_image_close(id) }
        var bytes = [UInt8](repeating: 0, count: count * 4), read = false
        _ = try capture { if !read { read = loom_image_copy(id, &bytes, bytes.count) } }
        XCTAssertTrue(read)
        return bytes
    }

    func testATurnedShadowIsAsSoftAsAnUprightOne() throws {
        let box = CGRect(x: 0, y: 0, width: 30, height: 20)
        func shadow(_ turn: Affine, dx: Double, dy: Double) throws -> [UInt8] {
            var c = Canvas()
            c.t = turn
            return try pixels { c.shadow(box, Radii(4), dx: dx, dy: dy, blur: 3, Ink(0, 0, 0)) }
        }
        let pairs = [(try shadow(Affine.rotation(.pi).then(.translation(70, 70)), dx: 12, dy: 6), try shadow(.translation(40, 50), dx: -12, dy: -6)),
                     (try shadow(Affine.scale(-2, 2).then(.translation(80, 10)), dx: 0, dy: 6), try shadow(Affine.scale(2, 2).then(.translation(20, 10)), dx: 0, dy: 6))]
        for (turned, upright) in pairs {
            XCTAssertTrue(upright.contains { $0 > 20 && $0 < 235 })
            XCTAssertLessThanOrEqual(zip(turned, upright).map { abs(Int($0) - Int($1)) }.max() ?? 255, 32)
        }
    }

    func testARoundedClipTurnsWithItsChildren() throws {
        let clipped = "ZStack { Rect().fill(\"red\").frame(width: 80, height: 80) }.cornerRadius(20).clip().rotation(45)"
        let square = "ZStack { Rect().fill(\"red\").frame(width: 80, height: 80) }.clip().rotation(45)"
        XCTAssertNotEqual(try shot(clipped), try shot(square))
        func framed(_ modifier: String) -> String { "ZStack { Text(\"MMMMMM\").font(60).background(\"red\").rotation(180) }.frame(width: 80, height: 60)\(modifier).clip()" }
        XCTAssertNotEqual(try shot(framed(".cornerRadius(24)")), try shot(framed("")))
    }

    func testAViewThatCannotBeTurnedAsAWholeTurnsItsChildren() throws {
        let label = "Text(\"Turned\").font(24)", mixed = "Rect().fill(\"red\").frame(width: 20, height: 20).blend(\"multiply\").opacity(0.01)"
        XCTAssertNotEqual(try shot("VStack { \(label) \(mixed) }.rotation(180)"), try shot("VStack { \(mixed) \(label) }"))
    }

    func testASqueezedViewKeepsItsDetailInFewSizes() {
        func size(_ t: Affine) -> Double {
            var canvas = Canvas(), size = 0.0
            canvas.t = t
            _ = canvas.turned(Area(left: 0, top: 0, right: 100, bottom: 100)) { inner, _ in size = inner.t.a }
            return size
        }
        for (across, down, expected) in [(1.0, 0.3, 1.0), (1.02, 0.2, 1), (0.1, 0.5, 0.5), (0.3, 0.7, 11 / 16), (4, 1, 2), (1e-3, 2e-3, 1 / 16)] {
            XCTAssertEqual(size(.scale(across, down)), expected)
            XCTAssertEqual(size(Affine.scale(across, down).then(.rotation(1))), expected)
        }
        XCTAssertEqual(size(Affine.scale(0.3, 0.3).then(.rotation(1))), 0.3, accuracy: 1 / 4096)
    }

    func testAPartAboveHostViewsStaysInItsTurnedView() throws {
        for turn in ["", ".rotation3D(40, axis: \"y\")", ".rotation3D(40, axis: \"x\")"] {
            let view = "ZStack(alignment: .bottomTrailing) { Rect().fill(\"#0000ff\") Rect().fill(\"#00ff00\").frame(width: 24, height: 20).aboveNatives() }.frame(width: 80, height: 60)\(turn)"
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            let session = LoomLayoutSession(document: try LoomCompiler.compile("ZStack { \(view) }.fillWidth().fillHeight()", trust: .app), measurer: type), size = CGSize(width: 100, height: 100)
            let painter = Painter(type: type, images: images, document: session.runtime.document), root = session.layout(in: size)
            painter.holdsRaised = true
            painter.flightsPaint = { [unowned painter] in painter.paintRaised(on: $0) }
            let shown = try pixels { painter.paint(root, size: size, background: .clear) }
            let green = (0..<100 * 100).filter { shown[$0 * 4 + 1] > 200 && shown[$0 * 4] < 100 && shown[$0 * 4 + 2] < 100 }
            XCTAssertGreaterThan(green.count, 200, turn)
            XCTAssertTrue(green.allSatisfy { $0 % 100 > 50 && $0 / 100 > 50 }, turn)
        }
    }

    func testAFoldedViewThatBlendsIsNotDrawnTwiceAgain() throws {
        let shader = "shader plain \"\"\"\nLOOM_FILL(plain) { return half4(0, 0, 1, 1); }\n\"\"\"\n"
        func painter(_ blend: String, shown: Double) throws -> (paint: () throws -> [UInt8], show: (Double) -> Void, fills: () -> Int) {
            let view = "ZStack { MetalView(\"plain\").fillWidth().fillHeight() ZStack { Rect().fill(\"#00ff00\")\(blend) }.frame(width: 24, height: 20).opacity(shown) }.frame(width: 80, height: 60).rotation3D(40, axis: \"y\").rotation(20)"
            let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
            let session = LoomLayoutSession(document: try LoomCompiler.compile(shader + "state shown = \(shown)\nZStack { \(view) }.fillWidth().fillHeight()", trust: .app), measurer: type), size = CGSize(width: 100, height: 100)
            let painter = Painter(type: type, images: images, document: session.runtime.document)
            painter.trusted = true
            return ({ try self.pixels { painter.paint(session.layout(in: size), size: size, background: .clear) } }, { session.runtime.set("shown", .double($0)) }, { painter.portableFills.computed })
        }
        let folded = try painter(".blend(\"plusL\")", shown: 1), plain = try painter("", shown: 0)
        _ = try folded.paint()
        let fills = folded.fills(), flat = try folded.paint()
        XCTAssertEqual(folded.fills(), fills)
        for _ in 0..<70 { _ = try folded.paint() }
        XCTAssertEqual(folded.fills(), fills)
        folded.show(0)
        _ = try folded.paint()
        let deep = try plain.paint()
        XCTAssertEqual(try folded.paint(), deep)
        folded.show(1)
        _ = try folded.paint()
        XCTAssertEqual(try folded.paint(), flat)
        XCTAssertNotEqual(flat, deep)
    }

    func testAFoldedViewWithABlendComesToRest() throws {
        let blend = "Rect().fill(\"#00ff00\").frame(width: 10, height: 20).blend(\"plusL\")"
        let parts = stride(from: 0, through: 400, by: 50).map { "\(blend).offset(x: \($0))" }
        let rows = "ScrollView { for n in [1, 2, 3, 4, 5, 6] key n { VStack { \(blend) Rect().frame(width: 30, height: 4) }.frame(width: 80, height: 30) } }"
        for part in parts + [rows, "ZStack { \(blend) }.rotation3D(30, axis: \"x\")", "ZStack { \(blend) }.blur(2)", "ZStack { \(blend) Rect().fill(\"#ff0000\").offset(x: 300) }"] {
            for turn in [".rotation3D(40, axis: \"y\")", ".rotation3D(40, axis: \"y\").rotation(20)"] {
                let view = "ZStack { Rect().fill(\"#0000ff\") \(part) }.frame(width: 80, height: 60)\(turn)"
                let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
                let session = LoomLayoutSession(document: try LoomCompiler.compile("ZStack { \(view) }.fillWidth().fillHeight()", trust: .app), measurer: type), size = CGSize(width: 100, height: 100)
                let painter = Painter(type: type, images: images, document: session.runtime.document), root = session.layout(in: size)
                for _ in 0..<4 { _ = try pixels { painter.paint(root, size: size, background: .clear) } }
                XCTAssertNil(painter.wake, view)
            }
        }
    }

    func testAPlaceIsKeptInTheWindowThroughTurns() {
        var canvas = Canvas()
        canvas.t = Affine.rotation(.pi / 2).then(.translation(50, 10))
        let window = canvas.t.apply(7, 3)
        var seen: [(x: Double, y: Double)] = []
        _ = canvas.turned(Area(left: 0, top: 0, right: 100, bottom: 100)) { inner, visible in
            XCTAssertTrue(inner.t.isStraight)
            XCTAssertEqual(visible.left, -10, accuracy: 1e-6)
            XCTAssertEqual(visible.top, -50, accuracy: 1e-6)
            seen.append(inner.place.apply(7, 3))
            var nested = inner
            nested.t = Affine.scale(-1, 1).then(inner.t)
            _ = nested.turned(visible) { deepest, _ in seen.append(deepest.place.apply(-7, 3)) }
            seen.append(inner.unturned.t.apply(7, 3))
        }
        XCTAssertNil(canvas.unturned.frame)
        for point in seen {
            XCTAssertEqual(point.x, window.x, accuracy: 1e-6)
            XCTAssertEqual(point.y, window.y, accuracy: 1e-6)
        }
        XCTAssertEqual(seen.count, 3)
        XCTAssertFalse(Canvas().turned(Area(left: 0, top: 0, right: 1, bottom: 1)) { _, _ in XCTFail() })
    }
}
