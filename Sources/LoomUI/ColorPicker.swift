import LoomCore

extension LoomHSV {
    public init?(hex: String) {
        guard let packed = LoomHSV.packed(hex) else { return nil }
        self.init(native: packed)
    }

    fileprivate init(native packed: UInt32) {
        let color = LoomColorPickerPalette.components(packed)
        self.init(hue: color.hue, saturation: color.saturation, brightness: color.brightness)
    }

    public var cgColor: CGColor {
        let c = rgb
        return CGColor.loomSRGB(red: c.red, green: c.green, blue: c.blue, alpha: 1)
    }
}

final class ColorPickerLayer: LoomLayer {
    private var geometry: LoomColorPickerGeometry { LoomColorPickerGeometry(size: bounds.size) }

    var hsv: LoomHSV { state.color }
    private var state = LoomColorPickerState() {
        didSet {
            let before = oldValue.color
            guard hsv != before else { return }
            if hsv.brightness != before.brightness { dirty.insert(.plane) }
            if hsv.hue != before.hue || hsv.saturation != before.saturation { dirty.insert(.bar) }
            dirty.insert(.knob)
            setNeedsLayout()
        }
    }

    private struct Dirty: OptionSet {
        let rawValue: Int
        static let plane = Dirty(rawValue: 1)
        static let bar = Dirty(rawValue: 2)
        static let knob = Dirty(rawValue: 4)
        static let all: Dirty = [.plane, .bar, .knob]
    }

    private struct DrawKey: Equatable {
        var size: CGSize
        var scale: CGFloat
        var space: CGColorSpace
    }

    private let plane = LoomColorPickerPart.make()
    private let bar = LoomColorPickerPart.make()
    private let knob = LoomColorPickerPart.make()
    private let pointer = LoomColorPickerPart.make()
    private(set) lazy var parts = [plane, bar, knob, pointer]
    private var dirty: Dirty = .all
    private var drawn: DrawKey?

    override func commonInit() {
        super.commonInit()
        for l in parts { addSublayer(l) }
        pointer.contentsGravity = .center
        pointer.edgeAntialiasingMask = []
    }

    override var contentsScale: CGFloat {
        didSet { if contentsScale != oldValue { setNeedsLayout() } }
    }

    override var rasterSpace: CGColorSpace {
        didSet { if rasterSpace !== oldValue { setNeedsLayout() } }
    }

    func reset() { state = LoomColorPickerState() }

    override func configure(_ e: Element, theme: LoomTheme) {
        state.show(e.style.markers.asString) { LoomHSV(native: $0) }
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        flush()
    }

    func flush() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let key = DrawKey(size: bounds.size, scale: max(1, contentsScale), space: rasterSpace)
        LoomLayerTransaction.still {
            updateDrawing(key)
        }
    }

    private func updateDrawing(_ key: DrawKey) {
        if key != drawn {
            drawn = key
            dirty = .all
            plane.frame = geometry.plane
            bar.frame = geometry.bar
            for l in parts where l.contentsScale != key.scale { l.contentsScale = key.scale }
            pointer.contents = geometry.bar.width <= 0 ? nil : ColorPickerLayer.pointerImage(scale: key.scale, space: ColorPickerLayer.deviceSpace)
        }
        let background = LoomColorPickerPalette.background(hsv.brightness)
        if backgroundColor != background { backgroundColor = background }
        if dirty.contains(.plane) { drawPlane(key) }
        if dirty.contains(.bar) { drawBar(key) }
        if dirty.contains(.knob) { drawKnob(key) }
        dirty = []
        placeKnobs(key.scale)
    }

    private func snappedKnob(_ s: CGFloat) -> (frame: CGRect, phase: CGPoint) {
        let o = geometry.knob(hsv).origin, side = LoomColorPickerGeometry.knobSide
        let snapped = CGPoint(x: (o.x * s).rounded(.down) / s, y: (o.y * s).rounded(.down) / s)
        return (CGRect(origin: snapped, size: CGSize(width: side + 1, height: side + 1)), CGPoint(x: o.x - snapped.x, y: o.y - snapped.y))
    }

    private func placeKnobs(_ s: CGFloat) {
        let knobFrame = snappedKnob(s).frame
        if knob.frame != knobFrame { knob.frame = knobFrame }
        let pointerFrame = geometry.pointer(hsv.brightness)
        if pointer.frame != pointerFrame { pointer.frame = pointerFrame }
    }

    private func drawPlane(_ key: DrawKey) {
        guard let gradient = ColorPickerLayer.gradient(plane.bounds.size, scale: key.scale, space: key.space) else { plane.contents = nil; return }
        plane.contents = gradient.dimmed(1 - hsv.brightness, space: key.space)
    }

    private func drawBar(_ key: DrawKey) {
        let frame = geometry.bar
        guard frame.width > 0, frame.height > 0 else { bar.contents = nil; return }
        let hsv = self.hsv
        bar.contents = ColorPickerLayer.render(frame.size, scale: key.scale, space: key.space) { ctx, size in
            let bounds = CGRect(origin: .zero, size: size), rect = bounds.insetBy(dx: 1, dy: 1)
            ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: bounds.height / 2, cornerHeight: bounds.height / 2, transform: nil))
            ctx.setFillColor(LoomColorPickerPalette.white)
            ctx.fillPath()
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height / 2, cornerHeight: rect.height / 2, transform: nil))
            ctx.clip()
            ColorPickerLayer.drawLinear(ctx, colors: [LoomHSV(hue: hsv.hue, saturation: hsv.saturation, brightness: 1).cgColor, LoomColorPickerPalette.black],
                                        locations: [0, 1], to: CGPoint(x: bounds.width, y: 0))
        }
    }

    private func drawKnob(_ key: DrawKey) {
        let side = LoomColorPickerGeometry.knobSide
        let s = key.scale
        let shadow = ColorPickerLayer.shadowImage(scale: s, space: ColorPickerLayer.deviceSpace)
        let color = hsv.cgColor
        let snapped = snappedKnob(s)
        knob.contents = ColorPickerLayer.render(snapped.frame.size, scale: s, space: key.space) { ctx, _ in
            ctx.translateBy(x: snapped.phase.x, y: snapped.phase.y)
            let bounds = CGRect(x: 0, y: 0, width: side, height: side)
            ctx.setBlendMode(.copy)
            ctx.setFillColor(LoomColorPickerPalette.clear)
            ctx.fill(bounds)
            if let shadow { ctx.draw(shadow, in: bounds) }
            ctx.setBlendMode(.normal)
            ctx.setFillColor(LoomColorPickerPalette.white)
            ctx.fillEllipse(in: bounds.insetBy(dx: 3, dy: 3))
            ctx.setFillColor(color)
            ctx.fillEllipse(in: bounds.insetBy(dx: 4, dy: 4))
        }
    }

    func press(at location: CGPoint) -> String { state.press(at: location, in: bounds.size, shownPointer: pointer.frame) }

    func cancelTracking() { state.cancel() }

    func drag(to location: CGPoint) -> String? { state.drag(to: location, in: bounds.size) }

    func release() -> String? { state.release() }

    static let deviceSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    static func render(_ size: CGSize, scale: CGFloat, space: CGColorSpace, _ draw: (CGContext, CGSize) -> Void) -> CGImage? {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0, w <= 8192, h <= 8192, let ctx = LoomRasterSpace.context(width: w, height: h, space: space) else { return nil }
        ctx.clear(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        draw(ctx, size)
        return ctx.makeImage()
    }

    private static func drawLinear(_ ctx: CGContext, colors: [CGColor], locations: [CGFloat], to end: CGPoint) {
        var locations = locations
        if let gradient = CGGradient(colorsSpace: deviceSpace, colors: colors as CFArray, locations: &locations) {
            ctx.drawLinearGradient(gradient, start: .zero, end: end, options: [])
        }
    }

    static func drawGradient(_ ctx: CGContext, _ size: CGSize) {
        drawLinear(ctx, colors: [0xff0000, 0xffff00, 0x00ff00, 0x00ffff, 0x0000ff, 0xff00ff, 0xff0000].map { LoomColorPickerPalette.rgb($0, alpha: 1) },
                   locations: [0.0, 0.16667, 0.33333, 0.5, 0.66667, 0.83334, 1.0], to: CGPoint(x: size.width, y: 0))
        drawLinear(ctx, colors: [LoomColorPickerPalette.rgb(0xffffff, alpha: 0), LoomColorPickerPalette.rgb(0xffffff, alpha: 1)],
                   locations: [0, 1], to: CGPoint(x: 0, y: size.height))
    }

    private struct GradientKey: Hashable {
        var width: CGFloat
        var height: CGFloat
        var scale: CGFloat
        var space: ObjectIdentifier
    }

    private static var gradients: [(GradientKey, PlaneBitmap)] = []

    static func gradient(_ size: CGSize, scale: CGFloat, space: CGColorSpace) -> PlaneBitmap? {
        let key = GradientKey(width: size.width, height: size.height, scale: scale, space: ObjectIdentifier(space))
        if let hit = gradients.first(where: { $0.0 == key }) { return hit.1 }
        guard let bitmap = PlaneBitmap(size, scale: scale, space: space) else { return nil }
        if gradients.count >= 4 { gradients.removeFirst() }
        gradients.append((key, bitmap))
        return bitmap
    }

    private static var shadows: [CGFloat: CGImage] = [:]
    private static var pointers: [CGFloat: CGImage] = [:]

    static func shadowImage(scale: CGFloat, space: CGColorSpace) -> CGImage? {
        if let hit = shadows[scale] { return hit }
        let side = LoomColorPickerGeometry.knobSide
        let image = render(CGSize(width: side, height: side), scale: scale, space: space) { ctx, size in
            let shade = LoomColorPickerPalette.rgb(0x000000, alpha: 0.5)
            ctx.setShadow(offset: CGSize(width: 0, height: 1.5), blur: 4.5, color: shade)
            ctx.setFillColor(shade)
            ctx.fillEllipse(in: CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 4))
        }
        shadows[scale] = image
        return image
    }

    static func pointerImage(scale: CGFloat, space: CGColorSpace) -> CGImage? {
        if let hit = pointers[scale] { return hit }
        let image = render(LoomColorPickerGeometry.pointerSize, scale: scale, space: space) { ctx, size in
            ctx.setFillColor(LoomColorPickerPalette.black)
            ctx.setStrokeColor(LoomColorPickerPalette.white)
            ctx.setLineWidth(1)
            ctx.setLineCap(.round)
            for triangle in LoomColorPickerGeometry.pointerTriangles(in: CGRect(origin: .zero, size: size)) {
                ctx.move(to: triangle.left)
                ctx.addLine(to: triangle.right)
                ctx.addLine(to: triangle.tip)
                ctx.closePath()
                ctx.drawPath(using: .fillStroke)
            }
        }
        pointers[scale] = image
        return image
    }
}

final class PlaneBitmap {
    let width: Int
    let height: Int
    let image: CGImage

    init?(_ size: CGSize, scale: CGFloat, space: CGColorSpace) {
        guard let image = ColorPickerLayer.render(size, scale: scale, space: space, ColorPickerLayer.drawGradient) else { return nil }
        width = image.width
        height = image.height
        self.image = image
    }

    func dimmed(_ alpha: CGFloat, space: CGColorSpace) -> CGImage? {
        let k = LoomColorPickerDimming.factor(Double(alpha))
        if k == 255 { return image }
        guard let data = image.dataProvider?.data as Data? else { return nil }
        var pixels = [UInt8](data)
        LoomColorPickerDimming.apply(to: &pixels, width: width, height: height, bytesPerRow: image.bytesPerRow, factor: k)
        return LoomBitmap.image(pixels, width: width, height: height, bytesPerRow: image.bytesPerRow, space: space)
    }
}
