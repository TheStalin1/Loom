import Foundation
import LoomCore

typealias VerticalSlider = LoomVerticalSlider

extension Painter {
    func slider(_ e: Element, _ canvas: Canvas, _ rect: CGRect) {
        let c = canvas.moved(Double(rect.minX), Double(rect.minY), opacity: 1), size = rect.size
        let s = e.style, device = CGFloat(max(1, scale))
        let fraction = scrub.flatMap { $0.element === e ? CGFloat($0.fraction) : nil } ?? LoomSliderLayout.fraction(of: s)
        let colors = LoomSliderLayout.Colors(s, fraction: fraction, resolve: palette.ink)
        if s.vertical, let knob = colors.knob {
            let bar = VerticalSlider(size: size, padding: s.padding).layout(fraction: fraction, lineWidth: s.lineWidth, scale: device)
            let radii = Radii(Double(bar.track.width) / 2), radius = Double(bar.knob.width) / 2
            c.fill(bar.track, radii, colors.track)
            c.fill(bar.fill, radii, colors.fill)
            c.shadow(bar.knob, radius: radius, dx: 0, dy: 2, blur: 5, Ink(0, 0, 0, 0.3))
            c.fill(bar.knob, Radii(radius), knob.disc, border: 2, borderInk: knob.ring)
            return
        }
        track(s, c, size, fraction: fraction, colors: colors, device)
    }

    private func track(_ s: ElementStyle, _ c: Canvas, _ size: CGSize, fraction: CGFloat, colors: LoomSliderLayout.Colors<Ink>, _ device: CGFloat) {
        let isFlat = s.lineWidth != nil, isSmall = !isFlat && s.knob != nil
        let layout = LoomSliderLayout(LoomSliderLayout.Form(s), in: size, fraction: fraction, origin: LoomSliderLayout.originFraction(of: s), scale: device)
        let radii = isSmall ? Radii() : Radii(Double(layout.track.height) / 2)
        c.fill(layout.track, radii, colors.track)
        if isFlat {
            c.clipping(layout.track, radii) { $0.fill(layout.fill, radii, colors.fill) }
        } else {
            c.fill(layout.fill, radii.clamped(layout.fill.size), colors.fill)
        }
        if let tick = layout.tick { c.fill(tick, colors.fill) }
        guard let knob = layout.knob else { return }
        let radius = Double(knob.width) / 2
        if let colors = colors.knob {
            c.fill(knob, Radii(radius), colors.ring)
            c.fill(knob.insetBy(dx: 1, dy: 1), Radii(radius - 1), colors.disc)
        } else {
            c.shadow(knob, radius: radius, dx: 0, dy: isSmall ? 0.5 : 1, blur: isSmall ? 0.75 : 2, Ink(0, 0, 0, isSmall ? 0.5 : 0.25))
            c.fill(knob, Radii(radius), Ink(1, 1, 1))
        }
    }
}
