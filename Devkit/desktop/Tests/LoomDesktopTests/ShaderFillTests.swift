@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ShaderFillTests: XCTestCase {
    private final class Stage: PaintStage {
        init(_ source: String, media: URL? = nil, trust: LoomTrust = .app) throws {
            try super.init(source, CGSize(width: 200, height: 200), paper: .clear, media: media, trust: trust)
        }

        func reduceMotion() { painter.reducesMotion = true }

        func nextFrame(at time: Double, media: Double = 0) -> Double? {
            painter.time = time
            painter.media = media
            return frame(time)
        }

        func seconds(_ id: String) throws -> Double { ShaderTime.of(try XCTUnwrap(find(id))).seconds }
    }

    private func shot(_ body: String) throws -> Data {
        return try pictureData(body, CGSize(width: 100, height: 100))
    }

    private func reach(_ points: [CGPoint], _ side: Double) -> [Double] { points.map { hypot(Double($0.x) - side / 2, Double($0.y) - side / 2) } }

    private func blob(_ list: [Value]) throws -> ShaderBlob { ShaderBlob(ShaderArguments(list, try Palette(file: nil, name: "Day"))) }

    func testOnlyBuiltInMetalViewsAreFills() {
        func fill(_ fields: [String: Value]) -> ShaderFill? { ShaderFill(.record(LoomRecord(fields))) }
        XCTAssertEqual(fill(["value": .string("blob"), "fill": .bool(true)]), .blob)
        XCTAssertEqual(fill(["value": .string("aurora"), "fill": .bool(true)]), .aurora)
        XCTAssertNil(fill(["value": .string("blob")]))
        XCTAssertNil(fill(["value": .string("glowPulse"), "fill": .bool(true)]))
        XCTAssertNil(fill(["value": .string("blob"), "fill": .bool(true), "instances": .list([])]))
        XCTAssertNil(ShaderFill(.null))
    }

    func testOnlyAMovingGridAsksForFrames() throws {
        for (name, moves) in [("gradient", false), ("aurora", true), ("meshGradient", true)] {
            func view(_ animated: Bool) throws -> Stage {
                try Stage("MetalView(\"\(name)\", \"red\", \"blue\", animated: \(animated)).frame(width: 60, height: 60)")
            }
            XCTAssertNil(try view(false).nextFrame(at: 0), name)
            XCTAssertEqual(try view(true).nextFrame(at: 0) != nil, moves, name)
        }
    }

    func testAnimatedFillsStandStillWhenMotionIsReduced() throws {
        for name in ["aurora", "meshGradient", "blob"] {
            let stage = try Stage("MetalView(\"\(name)\", animated: true).frame(width: 60, height: 60).id(\"fill\")")
            XCTAssertNotNil(stage.nextFrame(at: 0), name)
            XCTAssertNotNil(stage.nextFrame(at: 0.5), name)
            stage.reduceMotion()
            XCTAssertNil(stage.nextFrame(at: 2), name)
            XCTAssertEqual(try stage.seconds("fill"), 0.5, accuracy: 1e-9, name)
        }
    }

    func testArgumentsArePackedLikeUniforms() throws {
        let palette = try Palette(file: nil, name: "Day"), accent = try XCTUnwrap(palette.colors["accent"])
        let packed = ShaderArguments([.double(0.5), .list([.int(1), .int(2)]), .string("accent"), .string("#FF000080"), .double(.nan), .double(1e300)], palette).values
        XCTAssertEqual(packed[0], [0.5, 0, 0, 0])
        XCTAssertEqual(packed[1], [1, 2, 0, 0])
        XCTAssertEqual(packed[2], [Float(accent.r), Float(accent.g), Float(accent.b), 1])
        XCTAssertEqual(packed[3], [1, 0, 0, Float(128.0 / 255)])
        XCTAssertEqual(packed[4], .zero)
        XCTAssertEqual(packed[5], [1e6, 0, 0, 0])
        XCTAssertEqual(ShaderArguments(Array(repeating: .int(1), count: 20), palette).values.count, 8)
    }

    func testOnlyAnAnimatedFillAsksForFrames() throws {
        let stage = try Stage("""
        state moving = true
        MetalView("blob", "red", [7], animated: moving).frame(width: 60, height: 60).id("fill")
        """)
        XCTAssertNotNil(stage.nextFrame(at: 5))
        XCTAssertEqual(try stage.seconds("fill"), 0)
        XCTAssertNotNil(stage.nextFrame(at: 5.5))
        XCTAssertEqual(try stage.seconds("fill"), 0.5, accuracy: 1e-9)
        stage.set("moving", .bool(false))
        XCTAssertNil(stage.nextFrame(at: 9))
        XCTAssertEqual(try stage.seconds("fill"), 0.5, accuracy: 1e-9)
        stage.set("moving", .bool(true))
        XCTAssertNotNil(stage.nextFrame(at: 20))
        XCTAssertNotNil(stage.nextFrame(at: 20.25))
        XCTAssertEqual(try stage.seconds("fill"), 0.75, accuracy: 1e-9)
    }

    func testShaderFillClockFreezesAndResumesAtItsCurrentPhase() throws {
        let stage = try Stage("""
        state moving = true
        state speed = 0.0
        MetalView("blob", "red", [7], animated: moving, clock: ["speed": speed])
            .frame(width: 60, height: 60).id("fill")
        """)

        func frame(_ time: Double, _ phase: Double, moving: Bool, line: UInt = #line) throws {
            XCTAssertEqual(stage.nextFrame(at: time) != nil, moving, line: line)
            XCTAssertEqual(try stage.seconds("fill"), phase, accuracy: 1e-9, line: line)
        }

        try frame(10, 0, moving: false)
        try frame(12, 0, moving: false)
        stage.set("speed", .double(2))
        try frame(20, 0, moving: true)
        try frame(20.0625, 0.125, moving: true)
        stage.set("speed", .double(0.5))
        try frame(20.125, 0.25, moving: true)
        try frame(20.1875, 0.28125, moving: true)
        stage.set("moving", .bool(false))
        try frame(21, 0.28125, moving: false)
        stage.set("moving", .bool(true))
        try frame(30, 0.28125, moving: true)
        try frame(30.0625, 0.3125, moving: true)
        stage.set("speed", .double(0))
        try frame(30.125, 0.34375, moving: false)
        try frame(40, 0.34375, moving: false)
    }

    func testShaderFillAnchorsToMediaTime() throws {
        let stage = try Stage("""
        MetalView("blob", animated: true, clock: ["since": 100, "from": 3, "speed": 0])
            .frame(width: 60, height: 60).id("fill")
        """)
        XCTAssertNotNil(stage.nextFrame(at: 1, media: 99))
        XCTAssertEqual(try stage.seconds("fill"), 3, accuracy: 1e-9)
        XCTAssertNotNil(stage.nextFrame(at: 2, media: 101.5))
        XCTAssertEqual(try stage.seconds("fill"), 4.5, accuracy: 1e-9)
    }

    func testAShaderWithoutADrawingStaysIdle() throws {
        XCTAssertNil(try Stage("MetalView(\"packaged\", animated: true).frame(width: 60, height: 60)").nextFrame(at: 0))
    }

    func testAFillNobodySeesAsksForNoFrames() throws {
        func frame(_ modifiers: String) throws -> Double? {
            try Stage("ZStack { MetalView(\"blob\", \"red\", [7], animated: true).frame(width: 60, height: 60)\(modifiers) }.frame(width: 200, height: 200)").nextFrame(at: 0)
        }
        XCTAssertNotNil(try frame(""))
        XCTAssertNotNil(try frame(".offset(x: 120)"))
        XCTAssertNil(try frame(".offset(x: 135)"))
        XCTAssertNil(try frame(".scale(0)"))
    }

    func testAFillBehindAnImageMaskMoves() throws {
        let media = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        try "{\"star\": \"star.png\"}".write(to: media, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: media) }
        for background in ["", ".background(\"red\")"] {
            let source = "MetalView(\"blob\", \"red\", [7], animated: true).frame(width: 60, height: 60)\(background)"
            XCTAssertNotNil(try Stage(source, media: media).nextFrame(at: 0))
            XCTAssertNotNil(try Stage(source + ".mask(image: \"star\")", media: media).nextFrame(at: 0))
        }
    }

    func testABlobIsDrawnInPlaceOfAGradient() throws {
        let source = "MetalView(\"blob\", \"red\", [7]).frame(width: 100, height: 100)", blob = try shot(source)
        XCTAssertNotEqual(blob, try shot("Rect().frame(width: 100, height: 100)"))
        XCTAssertEqual(blob, try shot(source + ".gradient(colors: [\"blue\", \"blue\"])"))
    }

    func testABlobStaysInsideRoundedCorners() throws {
        let source = "MetalView(\"blob\", \"red\", [7, 12, 0.7, 0.05]).frame(width: 100, height: 100)"
        XCTAssertNotEqual(try shot(source), try shot(source + ".cornerRadius(50)"))
        let blob = try blob([.null, .list([.int(7), .int(12), .double(0.7), .double(0.05)]), .list([.int(1)])]), size = CGSize(width: 100, height: 100)
        for length in reach(try XCTUnwrap(blob.outlines(in: size, Radii(50), at: 0).first), 100) { XCTAssertEqual(length, 50, accuracy: 1e-6) }
        for (corner, right, down) in [(\.tl, false, false), (\.tr, true, false), (\.br, true, true), (\.bl, false, true)] as [(WritableKeyPath<Radii, Double>, Bool, Bool)] {
            var radii = Radii()
            radii[keyPath: corner] = 20
            let points = try XCTUnwrap(blob.outlines(in: size, radii, at: 0).first).map { (x: right ? Double($0.x) : 100 - Double($0.x), y: down ? Double($0.y) : 100 - Double($0.y)) }
            let cut = points.filter { $0.x > 80 && $0.y > 80 }
            XCTAssertGreaterThan(cut.count, 8)
            for point in cut { XCTAssertEqual(hypot(point.x - 80, point.y - 80), 20, accuracy: 1e-6) }
            XCTAssertLessThan(try XCTUnwrap(points.filter { $0.x < 50 && $0.y < 50 }.map { $0.x + $0.y }.min()), 5)
        }
    }

    func testAWaveOutsideTheFirstLayerIsCovered() throws {
        let shape = Value.list([.int(0), .int(12), .double(0.25), .double(0.8)]), size = CGSize(width: 200, height: 200)
        func outlines(_ layers: Int) throws -> [[Double]] {
            try blob([.null, shape, .list([.int(layers), .double(0.01), .int(1)])]).outlines(in: size, at: 0.35).map { reach($0, 200) }
        }
        let first = try XCTUnwrap(try outlines(1).first), both = try outlines(2)
        XCTAssertEqual(both.count, 2)
        XCTAssertGreaterThan(try XCTUnwrap(zip(both[0], first).map { $0 - $1 }.max()), 9)
        XCTAssertTrue(zip(both[0], first).allSatisfy { $0 >= $1 - 1e-6 })
        XCTAssertTrue(zip(both[0], both[1]).allSatisfy { $0 >= $1 })
    }

    func testANegativeRadiusCoversNothing() throws {
        let blob = try blob([.null, .list([.int(0), .int(3), .double(0.01), .int(2)]), .list([.int(1)])]), size = CGSize(width: 200, height: 200)
        XCTAssertTrue(blob.outlines(in: size, at: 0.8).isEmpty)
        XCTAssertEqual(try XCTUnwrap(blob.outlines(in: size, at: 0.7).first).filter { $0 == CGPoint(x: 100, y: 100) }.isEmpty, false)
    }

    func testABlobPassesThroughItsKnots() throws {
        let points = try blob([.null, .list([.int(7), .int(3), .double(0.4), .double(1e-9)])]).outlines(in: CGSize(width: 200, height: 100), at: 0)[0]
        XCTAssertEqual(points.count % 3, 0)
        for knot in 0..<3 {
            let point = points[points.count / 3 * knot], angle = 2 * Double.pi * Double(knot) / 3
            XCTAssertEqual(Double(point.x), 100 + 80 * cos(angle), accuracy: 0.001)
            XCTAssertEqual(Double(point.y), 50 - 40 * sin(angle), accuracy: 0.001)
        }
    }

    func testABlobWavesWithinItsReach() throws {
        let blob = try blob([.null, .list([.int(7)])]), size = CGSize(width: 100, height: 100)
        let radii = reach(blob.outlines(in: size, at: 1.3)[0], 100)
        XCTAssertGreaterThan(try XCTUnwrap(radii.max()) - (try XCTUnwrap(radii.min())), 0.1)
        XCTAssertTrue(radii.allSatisfy { abs($0 - 45) < 1.5 })
        XCTAssertEqual(blob.outlines(in: size, at: 1.3), blob.outlines(in: size, at: 1.3))
        XCTAssertNotEqual(blob.outlines(in: size, at: 1.3), blob.outlines(in: size, at: 2.6))
    }

    func testBlobLayersAddUpToTheShadersCoverage() throws {
        let blob = try blob([.string("#FF000080"), .null, .list([.int(3), .double(0.1), .double(0.5)])])
        let whole = 0.8 * 128.0 / 255
        var shown = 0.0, uncovered = 1.0
        for layer in 0..<blob.layers {
            shown += blob.opacity(layer, 0.8) * (1 - shown)
            uncovered /= 2
            XCTAssertEqual(shown, whole * (1 - uncovered), accuracy: 1e-6)
        }
    }

    func testBlobLimits() throws {
        let hostile = try blob([.null, .list([.double(1e300), .double(1e9), .double(1e300), .double(1e300)]), .list([.double(1e9), .double(0.4), .double(1e9)])])
        XCTAssertEqual(hostile.layers, 4)
        XCTAssertEqual(hostile.outlines(in: CGSize(width: 1e9, height: 1e9), Radii(50), at: 0).map(\.count), [512, 512, 512])
        XCTAssertTrue(hostile.outlines(in: CGSize(width: 100, height: 100), at: .infinity).isEmpty)
        XCTAssertEqual(hostile.opacity(1, 1), 0)
        XCTAssertEqual(try blob([.null, .list([.int(0), .int(-5)])]).outlines(in: .zero, at: 0)[0].count, 48)
    }

    private func render(_ source: String, width: Int, height: Int) throws -> TestPNG.Picture {
        let folder = try temporaryFolder()
        let page = folder.appendingPathComponent("shader.loom"), picture = folder.appendingPathComponent("shader.png")
        try Data(source.utf8).write(to: page)
        let options = try Options([page.path, "--size", "\(width)x\(height)", "--scale", "1", "--wait", "0", "--shot", picture.path])
        XCTAssertTrue(try Desktop.run(Screen(options), options))
        return try XCTUnwrap(TestPNG.decode(try Data(contentsOf: picture)))
    }

    func testStillViewRunsItsPasses() throws {
        func gradient(_ passes: String) throws -> TestPNG.Picture {
            try render("""
            MetalView("gradient", "#FF0000", "#0000FF", 90, still: true, passes: \(passes))
                .frame(width: 32, height: 8).background("#00FF00")
            """, width: 32, height: 8)
        }
        let sharp = try gradient("[]"), soft = try gradient(#"[["blur": 6, "edge": "extend"]]"#)
        XCTAssertGreaterThan(soft.rgb(0, 4).b, sharp.rgb(0, 4).b + 10)
        XCTAssertEqual(soft.rgb(0, 0).g, 0)
    }

    func testBlurWithinClipsToTheFillAndDropsAnEmptyIntersection() throws {
        func gradient(_ within: String? = nil, scale: String = "1") throws -> [UInt8] {
            let region = within.map { "\"within\": [\($0)]" } ?? "\"edge\": \"extend\""
            return try render("""
            MetalView("gradient", "#FF0000", "#0000FF", 90, passes: [["blur": 6, "scale": \(scale), \(region)]])
                .frame(width: 100, height: 60)
            """, width: 100, height: 60).rgba
        }
        let full = try gradient()
        for rect in ["120, 0, 10, 10", "-10, 0, 10, 10", "20, 60, 10, 20", "20, -20, 10, 10"] {
            XCTAssertTrue(try gradient(rect) == full, rect)
        }
        let scale = "[0.375, 0.625]"
        XCTAssertTrue(try gradient("99, -10, 20, 10", scale: scale) == gradient(scale: scale))
        let partial = try gradient("-4.5, -12, 30, 100", scale: scale)
        XCTAssertTrue(try partial == gradient("0, 0, 25.5, 60", scale: scale))
        XCTAssertTrue(try partial != gradient(scale: scale))
    }

    func testExtendedFillDoesNotSampleAFringeAtFractionalSizes() throws {
        let image = try render("""
        ZStack {
            MetalView("gradient", "#FF0000", "#FF0000", 90, passes: [["blur": 4, "edge": "extend"]])
                .frame(width: 64.25, height: 40.25)
        }.frame(width: 84, height: 60).background("#FFFFFF")
        """, width: 84, height: 60)
        XCTAssertEqual(image.rgb(71, 30).g, 0)
        XCTAssertEqual(image.rgb(42, 47).g, 0)
    }

    func testBlurResolutionIsPerAxis() throws {
        func edge(_ scale: String) throws -> Int {
            let image = try render("""
            MetalView("gradient", "#FF0000", "#0000FF", 90, passes: [["blur": 1, "edge": "extend", "scale": \(scale)]])
                .frame(width: 32, height: 8)
            """, width: 32, height: 8)
            return image.rgb(0, 4).b
        }
        let sharp = try edge("1")
        XCTAssertEqual(try edge("[1, 0.125]"), sharp, accuracy: 1)
        XCTAssertGreaterThan(try edge("[0.125, 1]"), sharp + 10)
    }

    private func capture(_ stage: Stage, at time: Double) throws -> Data {
        try paintedData(CGSize(width: 200, height: 200)) { _ in _ = stage.nextFrame(at: time) }
    }

    func testCallBackgroundTweensColorsAndPhaseFromTheShownValue() throws {
        func call(_ color: String, _ phase: Double) throws -> Stage {
            try Stage("""
            state first = "\(color)"
            state phase = \(phase)
            MetalView("meshGradient", first, "#626ED5", "#A667D5", "#7664DA", phase, [1, 1, 0], [-0.1, -0.1, 1.2, 1.2],
                      animated: true, animatesArgs: true, clock: ["speed": 0])
                .frame(width: 200, height: 200).animation(duration: 1, curve: "linear")
            """)
        }
        let stage = try call("#FC0000", 0)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("first", "#0000FC")
        stage.set("phase", 2)
        XCTAssertNotNil(stage.nextFrame(at: 1))
        XCTAssertEqual(try capture(stage, at: 1.5), try capture(call("#7E007E", 1), at: 0))
        stage.set("first", "#00FC00")
        stage.set("phase", 3)
        XCTAssertNotNil(stage.nextFrame(at: 1.5))
        XCTAssertEqual(try capture(stage, at: 2), try capture(call("#3F7E3F", 2), at: 0))
        XCTAssertNil(stage.nextFrame(at: 2.5))
        XCTAssertEqual(try capture(stage, at: 3), try capture(call("#00FC00", 3), at: 0))
    }

    func testPassesRetargetWithoutOptingIntoArgumentMotion() throws {
        func gradient(_ radius: Double, _ left: Double) throws -> Stage {
            try Stage("""
            state radius = \(radius)
            state left = \(left)
            state scale = 1.0
            MetalView("gradient", "#FF0000", "#0000FF", 90, still: true,
                      passes: [["blur": [radius, 0], "within": [left, 0, 80, 200], "scale": scale]])
                .frame(width: 200, height: 200).animation(duration: 1, curve: "linear")
            """)
        }
        let stage = try gradient(2, 10)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("radius", 10)
        stage.set("left", 50)
        XCTAssertNotNil(stage.nextFrame(at: 1))
        XCTAssertEqual(try capture(stage, at: 1.5), try capture(gradient(6, 30), at: 0))
        stage.set("radius", 2)
        XCTAssertNotNil(stage.nextFrame(at: 1.5))
        XCTAssertEqual(try capture(stage, at: 2), try capture(gradient(4, 40), at: 0))
        stage.set("scale", .double(0.5))
        XCTAssertNil(stage.nextFrame(at: 2.1))
        stage.set("radius", 10)
        XCTAssertNotNil(stage.nextFrame(at: 3))
        stage.reduceMotion()
        XCTAssertNil(stage.nextFrame(at: 3.1))
    }

    func testPassesReadPriorOutputAndMixInLinearLight() throws {
        func gradient(_ passes: String) throws -> TestPNG.Picture {
            try render("""
            ZStack {
                MetalView("gradient", "#FF0000", "#0000FF", 90, passes: [\(passes)]).frame(width: 64, height: 40)
            }.frame(width: 64, height: 40).background("#FFFFFF")
            """, width: 64, height: 40)
        }
        let horizontal = #"["blur": [10, 0]]"#, vertical = #"["blur": [0, 6]]"#
        let plain = try gradient("")
        XCTAssertEqual(plain.rgba, try gradient(#"["blur": 0, "scale": 0.125]"#).rgba)
        let first = try gradient(horizontal), both = try gradient(horizontal + ", " + vertical)
        XCTAssertGreaterThan(first.rgb(0, 20).g, 90)
        XCTAssertEqual(first.rgb(32, 0).g, 0)
        XCTAssertGreaterThan(both.rgb(32, 0).g, 90)
        XCTAssertGreaterThan(both.rgb(0, 0).g, both.rgb(32, 0).g + 30)
        let gamma = try gradient(#"["blur": 12, "edge": "extend"]"#)
        let linear = try gradient(#"["blur": 12, "linear": true, "edge": "extend"]"#)
        XCTAssertGreaterThan(linear.rgb(0, 20).b, gamma.rgb(0, 20).b + 5)
        let within = try gradient(#"["blur": 4, "within": [0, 0, 8, 40]]"#)
        XCTAssertGreaterThan(within.rgb(63, 20).r, 210)
        XCTAssertEqual(within.rgb(63, 20).g, 0)
    }

    func testBlurredBlobKeepsTransparencyAndRotatesWithItsView() throws {
        func blob(_ radius: Int) throws -> TestPNG.Picture {
            try render("""
            ZStack {
                MetalView("blob", "#FF0000", [7, 12, 0.3], [1, 0, 1], passes: [["blur": [\(radius), 0]]])
                    .frame(width: 100, height: 100).opacity(0.5).rotation(90)
            }.frame(width: 140, height: 140).background("#FFFFFF")
            """, width: 140, height: 140)
        }
        let sharp = try blob(0), soft = try blob(10)
        XCTAssertEqual(soft.rgb(70, 70).g, 128, accuracy: 3)
        XCTAssertLessThan(soft.rgb(70, 105).g, sharp.rgb(70, 105).g - 10)
        XCTAssertEqual(soft.rgb(105, 70).g, 255)
        XCTAssertEqual(soft.rgb(70, 121).g, 255)
    }

    func testFillMotionRequiresOptInAndFollowsViewSpeed() throws {
        func view(_ tween: Bool, _ speed: Double) throws -> Stage {
            try Stage("""
            state angle = 90
            MetalView("gradient", "red", "blue", angle, animatesArgs: \(tween))
                .frame(width: 100, height: 100).animation(duration: 1, curve: "linear").speed(\(speed))
            """)
        }
        for (tween, speed) in [(false, 1.0), (true, 0.0), (true, 2.0)] {
            let stage = try view(tween, speed)
            XCTAssertNil(stage.nextFrame(at: 0))
            stage.set("angle", 180)
            XCTAssertEqual(stage.nextFrame(at: 1) != nil, tween && speed > 0)
            XCTAssertNil(stage.nextFrame(at: 1.6))
        }
    }

    func testDelayedFillCopiesKeepTheirOwnArgumentsAndBlurUntilTheLastCopySettles() throws {
        let stage = try Stage("""
        state color = "#FC0000"
        state radius = 2
        ZStack {
            MetalView("gradient", color, color, 90, animatesArgs: true, passes: [["blur": radius]])
                .frame(width: 100, height: 20).animation(duration: 1, curve: "linear")
        }.frame(width: 100, height: 20).replicate(count: 2, y: 30, delay: 0.25)
        """)
        let halfway = try Stage("""
        ZStack {
            MetalView("gradient", "#7E007E", "#7E007E", 90, passes: [["blur": 6]]).frame(width: 100, height: 20)
            MetalView("gradient", "#BD003F", "#BD003F", 90, passes: [["blur": 4]]).frame(width: 100, height: 20).offset(y: 30)
        }.frame(width: 100, height: 20)
        """)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("color", "#0000FC")
        stage.set("radius", 10)
        XCTAssertNotNil(stage.nextFrame(at: 1))
        XCTAssertEqual(try capture(stage, at: 1.5), try capture(halfway, at: 0))
        XCTAssertNotNil(stage.nextFrame(at: 2.1))
        XCTAssertNil(stage.nextFrame(at: 2.3))
    }

    func testHiddenFillDropsItsMotionAndReappearsAtTheTarget() throws {
        let stage = try Stage("""
        state gone = false
        state angle = 90
        MetalView("gradient", "red", "blue", angle, animatesArgs: true, passes: [["blur": 4]])
            .frame(width: 100, height: 100).hidden(gone).animation(duration: 1, curve: "linear")
        """)
        XCTAssertNil(stage.nextFrame(at: 0))
        stage.set("angle", 180)
        XCTAssertNotNil(stage.nextFrame(at: 1))
        stage.set("gone", true)
        XCTAssertNil(stage.nextFrame(at: 1.1))
        stage.set("angle", 270)
        stage.set("gone", false)
        XCTAssertNil(stage.nextFrame(at: 1.2))
    }

    func testUntrustedFillsAdmitOnlyACompleteBoundedChain() throws {
        let stage = try Stage("""
        state chain = []
        MetalView("gradient", "#FF0000", "#0000FF", 90, passes: chain).frame(width: 200, height: 200)
        """, trust: .untrusted)
        let plain = try capture(stage, at: 0)
        let pass: Value = ["blur": 100, "scale": 0.125, "edge": "extend"]
        stage.set("chain", .list(Array(repeating: pass, count: 8)))
        let soft = try capture(stage, at: 1)
        XCTAssertNotEqual(plain, soft)
        stage.set("chain", .list(Array(repeating: ["blur": 10000, "scale": 0.01, "edge": "extend"], count: 8)))
        XCTAssertEqual(try capture(stage, at: 2), soft)
        stage.set("chain", .list(Array(repeating: pass, count: 9)))
        XCTAssertEqual(try capture(stage, at: 3), plain)
        stage.set("chain", .list([pass, ["shader": "external"]]))
        XCTAssertEqual(try capture(stage, at: 4), plain)
    }

    func testGradientRotatesAndMirrorsWithItsView() throws {
        let rotated = try render("""
        ZStack {
            MetalView("gradient", "#ff3b30", "#007aff", 90).frame(width: 100, height: 100).rotation(45)
        }.frame(width: 150, height: 150).background("#FFFFFF")
        """, width: 150, height: 150)
        let outer = rotated.rgb(20, 20), topTip = rotated.rgb(75, 15)
        XCTAssertEqual(outer.r, 255)
        XCTAssertEqual(outer.g, 255)
        XCTAssertEqual(outer.b, 255)
        XCTAssertGreaterThan(topTip.r, 180)
        XCTAssertLessThan(topTip.g, 120)

        let mirrored = try render("""
        ZStack {
            MetalView("gradient", "#ff3b30", "#007aff", 90).frame(width: 130, height: 90).cornerRadius(topLeading: 40).scaleX(-1)
        }.frame(width: 150, height: 150).background("#FFFFFF")
        """, width: 150, height: 150)
        let left = mirrored.rgb(20, 75), right = mirrored.rgb(130, 75), topRight = mirrored.rgb(135, 35)
        XCTAssertGreaterThan(left.b, left.r + 100)
        XCTAssertGreaterThan(right.r, right.b + 100)
        XCTAssertEqual(topRight.r, 255)
        XCTAssertEqual(topRight.g, 255)
        XCTAssertEqual(topRight.b, 255)
    }

    func testShaderFillsClipToARoundedParent() throws {
        let reference = try render("""
        ZStack {
            ZStack {
                Rect().fill("#000000").frame(width: 150, height: 90)
            }.frame(width: 150, height: 110).background("#d8dce3").cornerRadius(40).clip()
        }.frame(width: 200, height: 200).background("#FFFFFF")
        """, width: 200, height: 200)
        for fill in [
            ##"MetalView("gradient", "#ff3b30", "#007aff", 90).frame(width: 150, height: 90).cornerRadius(10)"##,
            ##"MetalView("aurora", passes: [["blur": 4, "edge": "extend"]]).frame(width: 150, height: 90).cornerRadius(10)"##,
            ##"MetalView("aurora").frame(width: 150, height: 90).cornerRadius(10)"##,
            ##"MetalView("meshGradient").frame(width: 150, height: 90).cornerRadius(10)"##,
        ] {
            let rendered = try render("""
            ZStack {
                ZStack {
                    \(fill)
                }.frame(width: 150, height: 110).background("#d8dce3").cornerRadius(40).clip()
            }.frame(width: 200, height: 200).background("#FFFFFF")
            """, width: 200, height: 200)
            var leaked = 0
            for y in 0..<200 {
                for x in 0..<200 {
                    let ref = reference.rgb(x, y), got = rendered.rgb(x, y)
                    if ref == (255, 255, 255), got != (255, 255, 255) { leaked += 1 }
                }
            }
            XCTAssertEqual(leaked, 0, fill)
            XCTAssertFalse(rendered.rgb(40, 58) == (216, 220, 227), fill)
        }
    }

    func testCustomFillTweensArgsAndFreezesStillTime() throws {
        let code = "shader custom \"\"\"\nLOOM_FILL(custom) { return half4(half(clamp(u.args[0].x, 0.0, 1.0)), half(clamp(u.time, 0.0, 1.0)), 0.0h, 1.0h); }\n\"\"\"\nshader keep \"\"\"\nLOOM_COLOR_EFFECT(keep) { return color; }\n\"\"\""
        for passes in ["[]", "[[\"shader\": \"keep\"]]"] {
            func view(_ k: Double) throws -> Stage {
                try Stage("\(code)\nstate k = \(k)\nstate moving = false\nstate frozen = false\nMetalView(\"custom\", k, animated: moving, still: frozen, animatesArgs: true, passes: \(passes)).frame(width: 40, height: 40).animation(duration: 1, curve: \"linear\")")
            }
            let stage = try view(0)
            XCTAssertNil(stage.nextFrame(at: 0))
            stage.set("k", 1)
            XCTAssertNotNil(stage.nextFrame(at: 1), passes)
            XCTAssertEqual(try capture(stage, at: 1.5), try capture(view(0.5), at: 0), passes)
            XCTAssertNil(stage.nextFrame(at: 2.1), passes)
            stage.set("moving", true)
            XCTAssertTrue(stage.nextFrame(at: 3) != nil && stage.nextFrame(at: 3.5) != nil, passes)
            let moved = try capture(stage, at: 3.5)
            stage.set("moving", false); stage.set("frozen", true)
            XCTAssertNil(stage.nextFrame(at: 4), passes)
            let frozen = try capture(stage, at: 4)
            XCTAssertEqual(frozen, try capture(view(1), at: 0), passes)
            XCTAssertNotEqual(moved, frozen, passes)
        }
    }
}
