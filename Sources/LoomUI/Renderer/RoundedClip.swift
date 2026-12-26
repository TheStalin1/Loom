import Foundation

struct RoundedClip {
    private static let maximumRows: CGFloat = 16_384

    let rect: CGRect
    let radii: Radii

    var core: Area {
        let r = max(radii.tl, radii.tr, radii.br, radii.bl), area = Area(rect)
        return Area(left: area.left + r, top: area.top + r, right: area.right - r, bottom: area.bottom - r)
    }

    func reaches(_ view: CGRect) -> Bool {
        let r = CGFloat(max(radii.tl, radii.tr, radii.br, radii.bl))
        return (view.minX < rect.minX + r || view.maxX > rect.maxX - r) && (view.minY < rect.minY + r || view.maxY > rect.maxY - r)
    }

    func quad(_ view: CGRect, _ own: Radii) -> (rect: CGRect, radii: Radii, isExact: Bool) {
        let shared = view.intersection(rect)
        guard !shared.isNull, shared.width > 0, shared.height > 0 else { return (.zero, own, true) }
        guard reaches(shared) else { return (view, own, true) }
        var meets = false, crosses = false, cutsOwn = false
        func radius(_ right: Bool, _ low: Bool, _ own: Double, _ outer: Double) -> Double {
            func corner(_ r: CGRect) -> CGPoint { CGPoint(x: right ? r.maxX : r.minX, y: low ? r.maxY : r.minY) }
            func isKept(_ r: CGRect) -> Bool { abs(corner(r).x - corner(shared).x) < 0.5 && abs(corner(r).y - corner(shared).y) < 0.5 }
            func bends(_ r: CGRect, _ radius: Double) -> Bool {
                let at = corner(r), side = CGFloat(radius)
                let arc = CGRect(x: right ? at.x - side : at.x, y: low ? at.y - side : at.y, width: side, height: side).intersection(shared)
                return arc.width > 0 && arc.height > 0
            }
            let ends = isKept(view), rounds = outer > 0 && isKept(rect)
            if rounds { meets = true } else if bends(rect, outer) { crosses = true }
            if !ends, bends(view, own) { cutsOwn = true }
            return max(ends ? own : 0, rounds ? outer : 0)
        }
        var out = Radii()
        out.isSmooth = own.isSmooth || radii.isSmooth
        out.tl = radius(false, false, own.tl, radii.tl)
        out.tr = radius(true, false, own.tr, radii.tr)
        out.br = radius(true, true, own.br, radii.br)
        out.bl = radius(false, true, own.bl, radii.bl)
        guard meets else { return (view, own, !crosses) }
        return (shared, out, !crosses && !cutsOwn && out == out.clamped(shared.size))
    }

    func pieces(_ view: CGRect, _ own: Radii) -> [(area: CGRect, isOwn: Bool)] {
        let r = radii.map { $0.rounded(.up) }
        let top = rect.minY + CGFloat(max(r.tl, r.tr)), bottom = max(top, rect.maxY - CGFloat(max(r.bl, r.br)))
        var out: [(area: CGRect, isOwn: Bool)] = []
        out.reserveCapacity(4)
        func add(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat, _ isOwn: Bool) {
            let left = max(x0, view.minX), top = max(y0, view.minY), right = min(x1, view.maxX), bottom = min(y1, view.maxY)
            if left < right, top < bottom { out.append((CGRect(x: left, y: top, width: right - left, height: bottom - top), isOwn)) }
        }
        func corner(_ x0: CGFloat, _ x1: CGFloat, _ right: Bool, _ y0: CGFloat, _ y1: CGFloat) {
            let side: CGFloat = right ? -1 : 1, start = min(x0 * side, x1 * side), limit = max(x0 * side, x1 * side)
            let bend = CGFloat(right ? max(own.tl, own.bl) : max(own.tr, own.br)), bends = bend > 0 && side * (right ? view.minX : view.maxX) - bend < limit
            var from = max(y0, view.minY), low = limit, high = limit
            let end = min(y1, view.maxY), step = max(1, ((end - from) / Self.maximumRows).rounded(.up))
            guard from < end else { return }
            func close(_ y: CGFloat) {
                let x = side * min(max(high.rounded(), start), limit)
                add(x0, from, x, y, right)
                add(x, from, x1, y, !right)
            }
            for y in stride(from: from, to: end, by: step) {
                let near = side * Self.edge(rect, radii, right, y + 0.5), isOwn = side * Self.edge(view, own, right, y + 0.5) >= near
                guard bends || isOwn != (high == start) else { continue }
                let far = bends ? side * Self.edge(view, own, !right, y + 0.5) : limit
                let least = isOwn ? start : min(near, far), most = isOwn ? start : max(near, far)
                if least > high || most < low {
                    close(y)
                    (from, low, high) = (y, least, most)
                }
                (low, high) = (max(low, least), min(high, most))
            }
            close(y1)
        }
        func band(_ left: Double, _ right: Double, _ y0: CGFloat, _ y1: CGFloat) {
            let x0 = rect.minX + CGFloat(left), x1 = max(x0, rect.maxX - CGFloat(right))
            corner(rect.minX, x0, false, y0, y1)
            add(x0, y0, x1, y1, true)
            corner(x1, rect.maxX, true, y0, y1)
        }
        band(r.tl, r.tr, rect.minY, top)
        add(rect.minX, top, rect.maxX, bottom, true)
        band(r.bl, r.br, bottom, rect.maxY)
        return out
    }

    private static func edge(_ r: CGRect, _ radii: Radii, _ right: Bool, _ y: CGFloat) -> CGFloat {
        func arc(_ radius: Double, _ distance: CGFloat) -> CGFloat {
            let left = radius - max(0, Double(distance))
            return left <= 0 ? 0 : CGFloat(radius - (radius * radius - left * left).squareRoot())
        }
        let inset = max(arc(right ? radii.tr : radii.tl, y - r.minY), arc(right ? radii.br : radii.bl, r.maxY - y))
        return right ? r.maxX - inset : r.minX + inset
    }
}
