#if LOOM_CAPTURE
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
@testable import LoomNavigation
import LoomUI
import XCTest

final class ModalShotTests: XCTestCase {
    private let size = CGSize(width: 240, height: 160)
    private var wasDrawing = false, wasReduced = LoomModalView.reduceMotion
    private var time = 0.0
    private lazy var window = LoomPresentedWindow(size: size)

    override func setUp() {
        super.setUp()
        time = max(LoomHostClock.now, LoomHostMotion.latest) + 100
        (wasDrawing, wasReduced) = (Desktop.drawsFrames, LoomModalView.reduceMotion)
        LoomModalView.reduceMotion = { false }
        DesktopStage.install()
        LoomHostMotion.now = { [unowned self] in time }
    }

    override func tearDown() {
        LoomModalView.closeAll()
        Desktop.leaveStage()
        Desktop.drawsFrames = wasDrawing
        LoomModalView.reduceMotion = wasReduced
        super.tearDown()
    }

    private func capture() throws -> TestPNG.Picture { try XCTUnwrap(TestPNG.decode(captureData(size, 2))) }

    private func page(_ source: String, _ frame: CGRect) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), theme: .light, frame: frame, trust: .app)
    }

    private func width(of picture: TestPNG.Picture, _ matches: ((r: Int, g: Int, b: Int)) -> Bool) -> Int {
        (0 ..< picture.width).filter { matches(picture.rgb($0, picture.height / 2)) }.count
    }

    func testAModalGrowsRoundOverADarkWindow() throws {
        try DesktopStage(window, title: "Modal").show()
        let behind = try page("Rect().fill(\"#C8DCF0\").fillWidth().fillHeight()", window.root.bounds)
        window.root.addSubview(behind)
        let light = try capture()
        XCTAssertTrue(light.rgb(20, 20) == (200, 220, 240))
        let content = try page("ZStack { Rect().fill(\"#F04020\").fillWidth().fillHeight(); Rect().fill(\"#FFFFFF\").frame(width: 60, height: 10) }", .zero)
        let modal = LoomModalView.present(content, size: CGSize(width: 120, height: 80), in: window.root, style: .init(shadow: false), appear: .scaleCenter)
        time += 0.06
        let growing = try capture()
        time += 1
        let shown = try capture()
        XCTAssertTrue(shown.rgb(20, 20) == (80, 88, 96), "\(shown.rgb(20, 20))")
        XCTAssertTrue(shown.rgb(140, 100) == (240, 64, 32), "\(shown.rgb(140, 100))")
        XCTAssertTrue(shown.rgb(122, 82) == (80, 88, 96), "\(shown.rgb(122, 82))")
        XCTAssertTrue(shown.rgb(240, 160) == (255, 255, 255))
        let bar = width(of: shown) { $0.g > 200 }, small = width(of: growing) { $0.g > 160 && $0.b > 130 }
        XCTAssertEqual(bar, 120, accuracy: 2)
        XCTAssertGreaterThan(small, 60)
        XCTAssertLessThan(small, 116)
        modal.close()
        time += 1
        XCTAssertTrue(try capture().rgb(240, 160) == (200, 220, 240))
    }

    func testTheShadowOfANoticeStandsOutsideItsView() throws {
        let stage = try DesktopStage(window, title: "Notice"), behind = try page("Rect().fill(\"#FFFFFF\").fillWidth().fillHeight()", window.root.bounds)
        stage.show()
        window.root.addSubview(behind)
        let notice = try page("Rect().fill(\"#FFFFFF\").fillWidth().fillHeight().cornerRadius(20).shadow(color: \"#000000\", radius: 8, x: 0, y: 0, opacity: 1)", .zero)
        _ = LoomModalView.present(notice, size: CGSize(width: 40, height: 40), in: window.root, style: .init(dim: nil, shadow: false), appear: .none, options: .contentBelowBackground)
        for masks in [true, false] {
            notice.masksToBounds = masks
            time += 1
            let shown = try capture(), sides = [(120, 57), (120, 103), (97, 80), (143, 80)].map { shown.rgb($0 * 2, $1 * 2).r }
            XCTAssertTrue(sides.allSatisfy { ($0 == 255) == masks }, "\(sides)")
            let still = try XCTUnwrap(stage.screen.picture(of: stage.screen.runtime.root, scale: 1))
            XCTAssertEqual(still.pixels[57 * still.bytesPerRow + 120 * 4] == 255, masks)
            XCTAssertTrue(shown.rgb(20, 20) == (255, 255, 255) && shown.rgb(240, 160) == (255, 255, 255))
            XCTAssertTrue(stage.screen.child(CGPoint(x: 120, y: 103)) === behind.surface && stage.screen.child(CGPoint(x: 120, y: 80)) === notice.surface)
        }
    }
}
#endif
