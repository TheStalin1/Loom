import CLoomHost
import Foundation
import LoomCore

final class ColorPicker {
    private var state = LoomColorPickerState()

    static func of(_ e: Element) -> ColorPicker {
        let picker = e.drawn(by: ColorPicker())
        picker.state.show(e.style.markers.asString)
        return picker
    }

    var color: LoomHSV { state.color }
    var hex: String { color.hex }

    func press(_ p: CGPoint, in size: CGSize) -> String { state.press(at: p, in: size) }

    func drag(to p: CGPoint, in size: CGSize) -> String? { state.drag(to: p, in: size) }

    func release() -> String? { state.release() }

    func cancel() { state.cancel() }

    func paint(_ c: Canvas, _ bounds: CGRect, clip: Radii?) {
        if let clip { return c.clipping(bounds, clip) { paint($0, bounds, clip: nil) } }
        let layout = LoomColorPickerGeometry(size: bounds.size), hue = Double(color.hue), saturation = Double(color.saturation), brightness = Double(color.brightness)
        let white = Ink(1, 1, 1), black = Ink(0, 0, 0), gray = Ink(brightness, brightness, brightness)
        c.fill(CGRect(x: 0, y: layout.plane.height, width: bounds.width, height: bounds.height - layout.plane.height), gray)
        if layout.plane.height > 0 {
            let hues = (0...6).map { (at: Double($0) / 6, ink: Ink(h: Double($0) / 6, s: 1, v: brightness, a: 1)) }
            c.fill(layout.plane, Radii(), nil, gradient: Gradient(stops: hues, angle: 90))
            c.fill(layout.plane, Radii(), nil, gradient: Gradient(stops: [(0, gray.opaque(0)), (1, gray)], angle: 180))
        }
        if layout.bar.width > 0 {
            let full = Ink(h: hue, s: saturation, v: 1, a: 1)
            c.fill(layout.bar, Radii(14.5).clamped(layout.bar.size), nil, gradient: Gradient(stops: [(0, full), (1, black)], angle: 90), border: 1, borderInk: white)
        }
        if layout.plane.height > 0 {
            let knob = layout.knob(color)
            c.shadow(knob.insetBy(dx: 4, dy: 4), radius: 18.5, dx: 0, dy: 0.75, blur: 1.125, black.faded(0.25))
            c.fill(knob.insetBy(dx: 3, dy: 3), Radii(19.5), Ink(h: hue, s: saturation, v: brightness, a: 1), border: 1, borderInk: white)
        }
        guard layout.bar.width > 0 else { return }
        let pointer = layout.pointer(color.brightness)
        c.clipping(pointer, Radii()) { c in
            for triangle in LoomColorPickerGeometry.pointerTriangles(in: pointer) {
                loom_path_begin()
                c.move(Double(triangle.left.x), Double(triangle.left.y))
                c.line(Double(triangle.right.x), Double(triangle.right.y))
                c.line(Double(triangle.tip.x), Double(triangle.tip.y))
                loom_path_close()
                loom_path_fill(black.faded(c.alpha).packed, false)
                loom_path_stroke(white.faded(c.alpha).packed, Float(c.t.magnitude), 0, 0)
            }
        }
    }
}
