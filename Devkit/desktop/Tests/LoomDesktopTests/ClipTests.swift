@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class ClipTests: XCTestCase {
    func testARoundedClipCutsAChildOnlyWhereItReachesACorner() {
        let clip = RoundedClip(rect: CGRect(x: 0, y: 0, width: 200, height: 100), radii: Radii(12))
        let inset = CGRect(x: 16, y: -20, width: 168, height: 40)
        XCTAssertEqual(clip.quad(inset, Radii(8)).rect, inset)
        XCTAssertEqual(clip.quad(inset, Radii(8)).radii, Radii(8))
        let row = CGRect(x: 0, y: -20, width: 200, height: 40)
        var top = Radii()
        top.tl = 12
        top.tr = 12
        XCTAssertEqual(clip.quad(row, Radii()).rect, CGRect(x: 0, y: 0, width: 200, height: 20))
        XCTAssertEqual(clip.quad(row, Radii()).radii, top)
        XCTAssertFalse(clip.quad(row, Radii()).isExact)
        XCTAssertTrue(clip.quad(CGRect(x: 0, y: -20, width: 200, height: 44), Radii()).isExact)
    }

    private func shot(_ rows: String, at place: Double = 0, scale: Double = 1) throws -> Data {
        let list = "ZStack { ZStack(alignment: .top) { \(rows) }.frame(width: 80, height: 100).cornerRadius(20).clip().offset(x: \(place), y: \(place)) }"
        return try pictureData(list, CGSize(width: 120, height: 140), ["--scale", "\(scale)"])
    }

    func testShiftedRowsKeepTheRoundCornersOfTheirContainer() throws {
        for scale in [1, 1.5, 2] {
            for place in [0, 0.3, 0.5] {
                let whole = try shot("Rect().fill(\"#cc222280\").fillWidth().fillHeight()", at: place, scale: scale)
                for y in [0, 8, 17, 20.5, 25.3, 28, 32] {
                    let rows = "VStack(spacing: 0) { for i in range(5) { Rect().fill(\"#cc222280\").frame(height: 33) } }.offset(y: \(-y))"
                    XCTAssertEqual(try shot(rows, at: place, scale: scale), whole, "\(y) in a list at \(place), scale \(scale)")
                    let card = "ZStack { Rect().fill(\"#cc222280\").fillWidth().frame(height: 220) }.cornerRadius(8).clip().offset(y: \(-y - 40))"
                    XCTAssertEqual(try shot(card, at: place, scale: scale), whole, "card at \(y) in a list at \(place), scale \(scale)")
                }
            }
        }
    }

    private func inked(_ view: String, where isCounted: (CGPoint) -> Bool) throws -> [CGPoint] {
        let picture = try XCTUnwrap(TestPNG.decode(try PaintStage("state level = 0.5\nZStack { \(view) }.frame(width: 100, height: 100)", CGSize(width: 100, height: 100)).shot()))
        let empty = picture.rgb(0, 0)
        var found: [CGPoint] = []
        for y in 0..<100 {
            for x in 0..<100 where picture.rgb(x, y) != empty {
                let place = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                if isCounted(place) { found.append(place) }
            }
        }
        return found
    }

    func testAViewWithoutChildrenIsCutByItsOwnRoundClip() throws {
        let drawing = "Svg(\"\"\"<svg viewBox=\"0 0 10 10\"><rect width='10' height='10' fill='#ff0000'/></svg>\"\"\")"
        let plain = drawing + ".frame(width: 60, height: 60)", padded = drawing + ".padding(20).frame(width: 100, height: 100)"
        let text = "Text(\"M\").font(size: 100).foreground(\"#ff0000\").frame(width: 60, height: 60)"
        let views: [(String, String)] = [("drawing", plain), ("padded drawing", padded), ("text", text)]
        for (name, view) in views {
            func outside(_ p: CGPoint) -> Bool { hypot(p.x - 50, p.y - 50) > 31 }
            func inside(_ p: CGPoint) -> Bool { hypot(p.x - 50, p.y - 50) < 29 }
            let round = view + ".cornerRadius(30).clip()"
            XCTAssertFalse(try inked(view, where: outside).isEmpty, name)
            XCTAssertTrue(try inked(round, where: outside).isEmpty, name)
            XCTAssertFalse(try inked(round, where: inside).isEmpty, name)
            XCTAssertEqual(try inked(round, where: inside), try inked(view, where: inside), name)
        }
    }

    func testACornerRadiusRoundsOnlyWhatLoomUIRounds() throws {
        func ink(_ view: String) throws -> [CGPoint] { try inked(view) { _ in true } }
        let slider = "Slider(value: $level, lineWidth: 30).linear(\"accent\").frame(width: 80, height: 30)", divider = "Divider().frame(width: 80, height: 40)"
        let picker = "ColorPicker(color: \"#2481cc\").frame(width: 80, height: 80)"
        let views: [(String, String)] = [("slider", slider), ("divider", divider), ("color picker", picker)]
        for (name, view) in views {
            let whole = try ink(view)
            XCTAssertFalse(whole.isEmpty, name)
            XCTAssertEqual(try ink(view + ".cornerRadius(15).clip()"), whole, name)
        }
        XCTAssertLessThan(try ink(divider + ".cornerRadius(topLeading: 15).clip()").count, try ink(divider).count)
    }

    func testAShadowKeepsTheCornersOfAClippedDrawing() throws {
        let drawing = "Svg(\"\"\"<svg viewBox=\"0 0 10 10\"><rect width='10' height='10' fill='#ff0000'/></svg>\"\"\").frame(width: 60, height: 60).cornerRadius(30)"
        func red(_ view: String) throws -> (r: Int, g: Int, b: Int) {
            try XCTUnwrap(TestPNG.decode(try PaintStage("ZStack { \(view) }.frame(width: 100, height: 100)", CGSize(width: 100, height: 100)).shot())).rgb(22, 22)
        }
        let whole = try red(drawing)
        XCTAssertTrue(try red(drawing + ".shadow(radius: 6).clip()") == whole)
        XCTAssertFalse(try red(drawing + ".clip()") == whole)
    }

    func testClipOnGlassLeavesItsChildrenWhole() throws {
        let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: "Day"), images: images)
        for (modifiers, clips) in [(".clip()", true), (".glass(radius: 14)", false), (".glass(radius: 14).clip()", false), (".glass(radius: 14, look: \"baked\").clip()", false)] {
            let document = try LoomCompiler.compile("ZStack { ZStack { Circle().frame(width: 24, height: 24).offset(x: 45, y: -30) }.frame(width: 100, height: 60)\(modifiers).id(\"card\") }")
            let session = LoomLayoutSession(document: document, measurer: type), painter = Painter(type: type, images: images, document: document)
            func find(_ e: Element) -> Element? { e.style.id == "card" ? e : e.children.lazy.compactMap(find).first }
            let card = try XCTUnwrap(find(session.layout(in: CGSize(width: 200, height: 160))))
            XCTAssertEqual(painter.look(card).clips, clips, modifiers)
        }
    }

    func testAGradientKeepsItsPlaceWhenItsViewIsCut() {
        let g = Gradient(stops: [(0, Ink(1, 0, 0)), (1, Ink(0, 0, 1))], angle: 180)
        let cut = g.moved(from: CGRect(x: 0, y: 0, width: 30, height: 200), to: CGRect(x: 10, y: 50, width: 20, height: 100))
        XCTAssertEqual(cut.stops.map(\.at), [-0.5, 1.5])
        XCTAssertEqual(cut.angle, 180)
    }

    func testThePiecesOfAViewMeetWithoutOverlapping() {
        for (size, radius) in [(CGSize(width: 21, height: 21), 10.5), (CGSize(width: 40, height: 33), 7.3), (CGSize(width: 15, height: 60), 7.5)] {
            let rect = CGRect(origin: CGPoint(x: 3, y: 5), size: size), view = CGRect(x: 0, y: 0, width: 60, height: 17)
            let areas = RoundedClip(rect: rect, radii: Radii(radius)).pieces(view, Radii()).map(\.area)
            for area in areas { XCTAssertEqual(area, area.integral) }
            let shown = view.intersection(rect)
            XCTAssertEqual(areas.reduce(0) { $0 + $1.width * $1.height }, shown.width * shown.height)
        }
    }

    func testACornerLargerThanAnyScreenIsCutInFewSteps() {
        let rect = CGRect(x: 0, y: 0, width: 1e12, height: 1e12)
        let areas = RoundedClip(rect: rect, radii: Radii(4e11)).pieces(rect, Radii()).map(\.area)
        XCTAssertEqual(areas.reduce(0) { $0 + $1.width * $1.height } / 1e24, 1, accuracy: 1e-9)
    }

    func testTheShownPartOfAViewIsItsShapeInsideTheRoundedClip() {
        func contains(_ p: CGPoint, _ r: CGRect, _ radii: Radii, _ margin: Double) -> Bool {
            let x = min(Double(p.x - r.minX), Double(r.maxX - p.x)), y = min(Double(p.y - r.minY), Double(r.maxY - p.y))
            guard x >= margin, y >= margin else { return false }
            let left = p.x < r.midX, high = p.y < r.midY, radius = high ? (left ? radii.tl : radii.tr) : (left ? radii.bl : radii.br)
            return x >= radius || y >= radius || hypot(radius - x, radius - y) <= radius - margin
        }
        var seed = UInt64(7)
        func random(_ low: Double, _ high: Double) -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return low + (high - low) * Double(seed >> 33) / Double(1 << 31)
        }
        let clip = RoundedClip(rect: CGRect(x: 10, y: 10, width: 120, height: 100), radii: Radii(20))
        for _ in 0..<300 {
            let view = CGRect(x: random(0, 1) < 0.5 ? 10 : random(-20, 120).rounded(), y: random(-70, 100).rounded(), width: random(0, 1) < 0.5 ? 120 : random(8, 160).rounded(), height: random(8, 90).rounded())
            let own = Radii(random(0, 1) < 0.5 ? 0 : random(2, 40)).clamped(view.size), shape = clip.quad(view, own)
            let pieces = shape.isExact ? [] : clip.pieces(view, own)
            for _ in 0..<60 {
                let p = CGPoint(x: random(10, 129).rounded(.down) + 0.5, y: random(10, 109).rounded(.down) + 0.5)
                XCTAssertLessThanOrEqual(pieces.count { $0.area.contains(p) }, 1, "\(view) at \(p)")
                let isShown = shape.isExact ? contains(p, shape.rect, shape.radii, 0)
                    : pieces.contains { $0.area.contains(p) && ($0.isOwn ? contains(p, view, own, 0) : contains(p, clip.rect, clip.radii, 0)) }
                if contains(p, view, own, 0.5), contains(p, clip.rect, clip.radii, 0.5) { XCTAssertTrue(isShown, "\(view) \(own.tl) at \(p)") }
                if !contains(p, view, own, -0.5) || !contains(p, clip.rect, clip.radii, -0.5) { XCTAssertFalse(isShown, "\(view) \(own.tl) at \(p)") }
            }
        }
    }
}
