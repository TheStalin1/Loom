import Foundation

public struct LoomHSV: Equatable {
    public var hue: CGFloat
    public var saturation: CGFloat
    public var brightness: CGFloat

    public init(hue: CGFloat, saturation: CGFloat, brightness: CGFloat) {
        self.hue = hue
        self.saturation = saturation
        self.brightness = brightness
    }

    public init(packed: UInt32) {
        func part(_ shift: UInt32) -> Double { Double(packed >> shift & 0xff) / 255 }
        let color = LoomHSBColor(red: part(16), green: part(8), blue: part(0))
        self.init(hue: CGFloat(color.hue), saturation: CGFloat(color.saturation), brightness: CGFloat(color.brightness))
    }

    public var rgb: (red: CGFloat, green: CGFloat, blue: CGFloat) {
        let color = LoomHSBColor(hue: Double(hue), saturation: Double(saturation), brightness: Double(brightness)).rgb
        return (CGFloat(color.red), CGFloat(color.green), CGFloat(color.blue))
    }

    public var packed: UInt32 {
        let color = rgb
        func byte(_ part: CGFloat) -> UInt32 { UInt32((max(0, min(1, part)) * 255).rounded()) }
        return byte(color.red) << 16 | byte(color.green) << 8 | byte(color.blue)
    }

    public var hex: String {
        let digits = String(packed, radix: 16)
        return "#" + String(repeating: "0", count: 6 - digits.count) + digits
    }

    public static func packed(_ text: String) -> UInt32? {
        let digits = (text.hasPrefix("#") ? text.dropFirst() : text[...]).prefix(6)
        guard digits.utf8.count == 6, digits.allSatisfy(\.isHexDigit) else { return nil }
        return UInt32(digits, radix: 16)
    }
}

public struct LoomColorPickerGeometry {
    public enum Part { case color, brightness }

    public static let knobSide: CGFloat = 45
    public static let pointerSize = CGSize(width: 12, height: 42)
    private static let inset: CGFloat = 42

    public let plane: CGRect
    public let bar: CGRect

    public init(size: CGSize) {
        plane = CGRect(x: 0, y: 0, width: size.width, height: max(0, size.height - 40))
        bar = CGRect(x: Self.inset, y: size.height - 40, width: max(0, size.width - Self.inset * 2), height: 29)
    }

    public func knob(_ color: LoomHSV) -> CGRect {
        let side = Self.knobSide
        let x = plane.width * color.hue - side / 2, y = plane.height * (1 - color.saturation) - side / 2
        return CGRect(x: max(0, min(x, plane.width - side)), y: max(0, min(y, plane.height - side)), width: side, height: side)
    }

    public func pointer(_ brightness: CGFloat) -> CGRect {
        let size = Self.pointerSize
        return CGRect(x: bar.minX - size.width / 2 + bar.width * (1 - brightness), y: bar.minY - 6, width: size.width, height: size.height)
    }

    public static func pointerTriangles(in rect: CGRect) -> [(left: CGPoint, right: CGPoint, tip: CGPoint)] {
        let inset: CGFloat = 0.5, left = rect.minX + inset, right = rect.maxX - inset, mid = (left + right) / 2
        let top = rect.minY + inset, bottom = rect.maxY - inset
        return [(CGPoint(x: left, y: top), CGPoint(x: right, y: top), CGPoint(x: mid, y: top + 6)),
                (CGPoint(x: left, y: bottom), CGPoint(x: right, y: bottom), CGPoint(x: mid, y: bottom - 6))]
    }

    public func part(at point: CGPoint, pointer: CGRect) -> Part {
        bar.width > 0 && (bar.contains(point) || pointer.contains(point)) ? .brightness : .color
    }

    public func pick(_ part: Part, at point: CGPoint, from color: LoomHSV) -> LoomHSV {
        func unit(_ value: CGFloat) -> CGFloat { value > 0 ? min(1, value) : 0 }
        var next = color
        switch part {
        case .color:
            guard plane.width > 0, plane.height > 0 else { return color }
            next.hue = unit(point.x / plane.width)
            next.saturation = unit(1 - point.y / plane.height)
        case .brightness:
            guard bar.width > 0 else { return color }
            next.brightness = unit(1 - (point.x - bar.minX) / bar.width)
        }
        return next
    }
}

public struct LoomColorPickerState {
    public private(set) var color = LoomHSV(hue: 0, saturation: 1, brightness: 1)
    private var shown: UInt32?
    private var part: LoomColorPickerGeometry.Part?

    public init() {}

    public mutating func show(_ text: String?, reading components: (UInt32) -> LoomHSV = { LoomHSV(packed: $0) }) {
        guard let next = text.flatMap(LoomHSV.packed), next != shown else { return }
        if shown == nil || next != color.packed { color = components(next) }
        shown = next
    }

    public mutating func press(at point: CGPoint, in size: CGSize, shownPointer: CGRect? = nil) -> String {
        let geometry = LoomColorPickerGeometry(size: size)
        let part = geometry.part(at: point, pointer: shownPointer ?? geometry.pointer(color.brightness))
        self.part = part
        color = geometry.pick(part, at: point, from: color)
        return color.hex
    }

    public mutating func drag(to point: CGPoint, in size: CGSize) -> String? {
        guard let part else { return nil }
        let before = color.packed
        color = LoomColorPickerGeometry(size: size).pick(part, at: CGPoint(x: part == .color ? max(1, point.x) : point.x, y: point.y), from: color)
        return color.packed == before ? nil : color.hex
    }

    public mutating func release() -> String? {
        guard part != nil else { return nil }
        part = nil
        return color.hex
    }

    public mutating func cancel() { part = nil }
}
