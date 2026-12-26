import Foundation
import LoomGeometry

public struct TabGroupPill: Equatable {
    public let frame: CGRect
    public let isLifted: Bool
    public let lens: CGFloat
    public let pill: CGFloat
    public let plate: CGFloat

    public static func pillAlpha(dark: Bool) -> CGFloat { dark ? 0.12 : 0.08 }

    public static func dropped(_ frame: CGRect) -> CGRect { frame.insetBy(dx: 10, dy: 8) }
}

public struct TabGroupRefresh: Equatable {
    public enum Selection: Equatable {
        case jumps
        case slides
        case follows(reordering: Bool)
    }

    public let placesItems: Bool
    public let selection: Selection
}

public struct TabGroupPoses {
    public struct Pose: Equatable {
        public var offset: CGFloat = 0
        public var scale: CGFloat = 1

        public init(offset: CGFloat = 0, scale: CGFloat = 1) { (self.offset, self.scale) = (offset, scale) }

        public var transform: LoomTransform3D { LoomTransform3D.identity.translatedBy(x: offset, y: 0, z: 0).scaledBy(x: scale, y: scale, z: 1) }
    }

    private var poses: [ObjectIdentifier: Pose] = [:]
    private var centers: [ObjectIdentifier: CGFloat] = [:]
    private var pixelScale: CGFloat = 0

    public subscript(_ item: ObjectIdentifier) -> Pose { poses[item] ?? Pose() }

    public mutating func set(_ item: ObjectIdentifier, offset: CGFloat?, scale: CGFloat?) -> Bool {
        let shown = self[item], next = Pose(offset: offset ?? shown.offset, scale: scale ?? shown.scale)
        poses[item] = next == Pose() ? nil : next
        return next != shown
    }

    public mutating func keep(_ items: [ObjectIdentifier]) {
        let items = Set(items)
        poses = poses.filter { items.contains($0.key) }
        centers = centers.filter { items.contains($0.key) }
    }

    public mutating func reset() { poses.removeAll() }

    public mutating func place(_ items: [(item: ObjectIdentifier, center: CGFloat)], pixelScale: CGFloat) {
        for (item, center) in items { centers[item] = center }
        self.pixelScale = pixelScale
    }

    public func isPlaced(_ items: [(item: ObjectIdentifier, center: CGFloat)], pixelScale: CGFloat) -> Bool {
        pixelScale == self.pixelScale && items.allSatisfy { centers[$0.item] == $0.center }
    }
}

extension LoomTabGroupState {
    public func refresh(after change: Change, lensChanged: Bool, pickedUp: Bool, moved: () -> Bool) -> TabGroupRefresh {
        if lensChanged || change.rebuilds { return TabGroupRefresh(placesItems: true, selection: .jumps) }
        let places = gesture == nil && !pickedUp && moved()
        if change.selects && gesture == nil { return TabGroupRefresh(placesItems: places, selection: .slides) }
        return TabGroupRefresh(placesItems: places, selection: .follows(reordering: reorderGesture != nil || pickedUp))
    }

    public func isLifted(reduceMotion: Bool) -> Bool { selectionGesture != nil && !reduceMotion }

    public func pill(in layout: LoomTabGroupLayout, nativeLens: Bool, reduceMotion: Bool, origin: CGPoint, press: LoomGlassStretch?, item: (Int) -> (rest: CGRect, offset: CGFloat)) -> TabGroupPill {
        let lifted = isLifted(reduceMotion: reduceMotion), shows: CGFloat = reorderGesture != nil && !reduceMotion ? 0 : 1
        var frame: CGRect
        if reorderGesture != nil, layout.itemFrames.indices.contains(selectedIndex) {
            let (rest, offset) = item(selectedIndex)
            frame = layout.selectionFrame(over: rest, at: selectedIndex, offset: offset)
        } else {
            frame = layout.selectionFrame(at: shownPosition, lifted: lifted, nativeLens: nativeLens && !hasGlassLens).offsetBy(dx: -origin.x, dy: -origin.y)
        }
        if stretches, lifted {
            if hasGlassLens { frame.origin.x += selectionGesture?.overshoot ?? 0 } else if let press { frame = LoomTabGroupLayout.stretched(frame, by: press) }
        }
        return TabGroupPill(frame: frame, isLifted: lifted, lens: nativeLens ? shows : 0, pill: nativeLens ? 0 : shows, plate: !nativeLens && lifted ? 1 : 0)
    }

    public func item(at point: CGPoint, in layout: LoomTabGroupLayout, shownCenter: (Int) -> CGFloat) -> Int? {
        guard count > 0 else { return nil }
        guard allowsReordering else { return layout.index(at: point) }
        return (0 ..< count).min { abs(shownCenter($0) - point.x) < abs(shownCenter($1) - point.x) }
    }

    public func followed(_ touch: CGPoint) -> CGPoint {
        guard hasGlassLens, stretches, let start = gesture?.start else { return touch }
        return CGPoint(x: start.x + (touch.x - start.x).rounded(), y: touch.y)
    }

    public func barStretch(to point: CGPoint) -> LoomGlassStretch? {
        guard stretches, let start = gesture?.start else { return nil }
        if hasGlassLens { return LoomGlassTouchPlan.barStretch(size: contents.size, start: start, point: point) }
        return LoomGlassTouchPlan.stretch(size: contents.size, tracking: true, delta: CGPoint(x: point.x - start.x, y: point.y - start.y))
    }

    public func barFollows(at timestamp: TimeInterval) -> Bool {
        !hasGlassLens || gesture.map { timestamp >= $0.pressedAt + LoomGlassTouchPlan.barLiftDuration } == true
    }

    public var barLift: LoomGlassPressSpringParameters { hasGlassLens ? .barLiftOn : .liftOn }
    public var barPull: LoomGlassPressSpringParameters? { hasGlassLens ? .barLiftOn : nil }
    public var barDrop: LoomGlassPressSpringParameters { hasGlassLens ? .barLiftOff : .liftOff }
}
