import Foundation
import LoomCore

final class LinearBar {
    private var run = LoomLinearPlayback()
    private var glide: LoomLinearGlide?
    private var end: LoomLinearParts?
    private var link: ElementLink?
    private var turn = 0
    private var stamp: UInt32?
    private(set) var geometry = LoomLinearGeometry()
    private var playback: LoomLinearOptions.Playback?
    private(set) var shown: LoomLinearParts?
    private(set) var wait: Double?

    func show(_ e: Element, scrubbed: Double?, in bounds: CGRect, scale: CGFloat, visible: Bool, curve: LoomCurve?, turn: Int, at time: Double, media: Double, size: (String) -> CGSize?) -> LoomLinearParts {
        if stamp != e.styleStamp {
            stamp = e.styleStamp
            geometry = LoomSeekBar.geometry(e)
            playback = LoomLinearOptions.playback(e.style.playback)
        }
        let value = scrubbed.map { CGFloat($0) } ?? LoomSliderLayout.fraction(of: e.style), picture = geometry.options.scrubber, knob = picture.isEmpty ? nil : size(picture)
        func layout(_ size: CGSize) -> LoomLinearParts { geometry.parts(at: value, in: CGRect(origin: .zero, size: size), scale: scale, scrubber: knob) }
        if scrubbed != nil || link !== e.link || turn > self.turn + 1 { (glide, shown) = (nil, nil) }
        (link, self.turn, wait) = (scrubbed == nil ? e.link : nil, turn, nil)
        var parts = layout(bounds.size)
        if let playback, scrubbed == nil {
            _ = run.apply(playback, at: media, width: 0, scrubber: .zero, attached: run.isRunning(at: media))
            parts = parts.played(CGFloat(run.fraction(at: media)))
            parts.progress.size.width = LoomLinearGeometry.floor(parts.progress.width, scale)
            if visible { wait = run.wait(at: media, steps: Double(parts.container.width * scale)) }
            (glide, end) = (nil, nil)
        } else {
            run = LoomLinearPlayback()
            let next = bounds.size == e.layerFrame.size ? parts : layout(e.layerFrame.size)
            if end != next {
                glide = LoomLinearGlide(from: shown.map { glide?.place($0, at: time) ?? $0 }, to: next, curve: curve, at: time)
                end = next
            }
            if glide?.isOver(at: time) == true { glide = nil }
            if let glide {
                parts = glide.place(parts, at: time)
                parts.progress.size.width = LoomLinearGeometry.floor(parts.progress.width, scale)
                if visible { wait = 1.0 / 60 }
            }
        }
        shown = parts
        return parts
    }
}

extension Painter {
    func linear(_ e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ visible: Area) {
        let bar = look.linear ?? LinearBar(), s = e.style
        look.linear = bar
        let shown = bar.show(e, scrubbed: scrub.flatMap { $0.element === e ? $0.fraction : nil }, in: bounds, scale: scale,
                             visible: !c.t.area(bounds).shared(visible).isEmpty, curve: reducesMotion || isFixture ? nil : animations.curves(s).move,
                             turn: turn, at: time, media: media, size: images.size)
        let options = bar.geometry.options, track = shown.container, radius = bar.geometry.radius
        let loaded = palette.ink(ColorRef(options.fetchingColor), "disabledTrack"), corners = Radii(Double(radius)).clamped(track.size)
        c.clipping(track, corners) { inner in
            func fill(_ rect: CGRect, _ radius: CGFloat, _ ink: Ink?) {
                inner.fill(rect.offsetBy(dx: track.minX, dy: track.minY), Radii(Double(radius)).clamped(rect.size), ink)
            }
            inner.fill(track, corners, palette.ink(s.background))
            fill(shown.fetching, radius, loaded)
            for range in shown.ranges { fill(range, radius, loaded) }
            if let preview = shown.preview { fill(preview, 0, palette.ink(ColorRef(options.previewColor))) }
            fill(shown.progress, bar.geometry.progressRadius, palette.ink(s.tint, "accent"))
        }
        if let rect = shown.scrubber { draw(options.scrubber, c, rect, Radii(), mode: "stretch", current: palette.ink(e.effectiveForeground, "text"), tint: nil) }
        if let wait = bar.wait { again(wait) }
    }
}
