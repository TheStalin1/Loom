import Foundation

open class GlassSegmentedInput {
    public let model: MetalGlassSegmentedLens
    public private(set) var labels: [String]
    public private(set) var size: MetalGlassSegmentSize
    public var origin = CGPoint.zero
    private var selection: GlassSegmentedSelection

    public init(layout: MetalGlassSegmentedLayout, selected: Int?) {
        model = MetalGlassSegmentedLens(layout: layout, selected: selected ?? 0)
        labels = layout.labels
        size = layout.size
        selection = GlassSegmentedSelection(selected)
    }

    open func receiptTime() -> Double { LoomHostClock.now }

    open func move(to index: Int, animated: Bool) {
        model.setSelected(index, animated: animated, time: receiptTime())
    }

    @discardableResult public func configure(labels: [String], size: MetalGlassSegmentSize, selected: Int?, layout: () -> MetalGlassSegmentedLayout) -> Bool {
        if labels != self.labels || size != self.size {
            self.labels = labels
            self.size = size
            model.setLayout(layout(), selected: selected ?? model.selected)
            selection = GlassSegmentedSelection(selected)
        }
        guard let selected, let next = selection.follow(selected, isPressed: model.pressing) else { return false }
        move(to: next.index, animated: next.animated)
        return true
    }

    public func press(at p: CGPoint) {
        model.mouseDown(x: Double(p.x - origin.x), y: Double(p.y - origin.y), time: receiptTime())
    }

    public func drag(to p: CGPoint) {
        model.mouseDragged(x: Double(p.x - origin.x), y: Double(p.y - origin.y), time: receiptTime())
    }

    public func release(at p: CGPoint?) -> Int? {
        guard let p else { cancel(); return nil }
        guard model.pressing else { return nil }
        model.mouseUp(x: Double(p.x - origin.x), y: Double(p.y - origin.y), time: receiptTime())
        let index = model.releasedSelection ?? model.selected
        selection.release(index)
        return index
    }

    public func hover(at p: CGPoint?) -> Bool {
        let time = receiptTime()
        return p.map { model.pointerMoved(x: Double($0.x - origin.x), time: time) } ?? model.pointerExited(time: time)
    }

    public func select(_ index: Int, animated: Bool) {
        move(to: index, animated: animated)
        selection.forgetRelease()
    }

    public func cancel() { model.cancel(time: receiptTime()) }

    public func origin(in area: CGRect) -> CGPoint { model.layout.origin(in: area) }

    public func localPoint(_ p: CGPoint, hostSize: CGSize) -> CGPoint {
        let at = origin(in: CGRect(origin: .zero, size: hostSize))
        return CGPoint(x: p.x - at.x, y: p.y - at.y)
    }

    public func index(at p: CGPoint) -> Int? { model.layout.pill(at: p.x - origin.x) }

    public func frame(at time: Double, dark: Bool, key: Bool, origin: CGPoint) -> GlassProgramSegmented {
        GlassProgramSegmented(layout: model.layout, state: model.state(at: time), dark: dark, key: key, origin: origin)
    }

    public func pillFrames() -> [CGRect] {
        model.layout.pillFrames.map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }
}
