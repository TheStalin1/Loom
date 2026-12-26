import Foundation

public struct LoomStepOption: Equatable {
    public let title: String
    public let image: String
    public let label: String

    public static func read(_ steps: Value) -> [LoomStepOption] {
        (steps.asList ?? []).map { step in
            guard case let .record(fields) = step else { return LoomStepOption(title: step.text, image: "", label: step.text) }
            let title = fields["title"]?.text ?? ""
            return LoomStepOption(title: title, image: fields["image"]?.text ?? "", label: fields["label"]?.text ?? title)
        }
    }

    public static func markers(_ value: Value) -> [CGFloat] {
        guard let list = value.asList, list.count == 2, let low = list[0].asDouble, let high = list[1].asDouble else { return [] }
        return [CGFloat(low), CGFloat(high)]
    }
}

public struct LoomStepSliderPalette<Color: Equatable>: Equatable {
    public let accent, gray, text, secondary, card, border: Color

    public init(_ style: ElementStyle, resolve: (ColorRef?, String) -> Color) {
        accent = resolve(style.tint, "accent")
        gray = resolve(style.offTint, "secondary")
        text = resolve(.token("text"), "text")
        secondary = resolve(.token("secondary"), "secondary")
        card = resolve(.token("card"), "card")
        border = resolve(.token("separator"), "separator")
    }
}

public struct LoomStepSliderGeometry: Equatable {
    public static let thumbSize = CGSize(width: 32, height: 20)
    public static let liftedThumbSize = CGSize(width: 46, height: 28)
    package static let square: CGFloat = 10
    public static let dot: CGFloat = 4
    package static let markerGap: CGFloat = 12

    public let size: CGSize
    public let count: Int
    private let leading: CGFloat
    private let trailing: CGFloat
    private let top: CGFloat
    private let shift: CGFloat
    package let markerWidths: [CGFloat]
    private let contentStart: CGFloat
    private let contentEnd: CGFloat
    public let minX: CGFloat
    package let lineWidth: CGFloat
    public let per: CGFloat

    public init(size: CGSize, count: Int, insets: Insets, titled: Bool, markerWidths: [CGFloat], scale: CGFloat) {
        self.size = size
        self.count = count
        leading = insets.leading
        trailing = insets.trailing
        top = insets.top
        shift = titled ? 24 - insets.bottom : 0
        self.markerWidths = markerWidths
        let minWidth = markerWidths.first ?? 0
        let maxWidth = markerWidths.count > 1 ? markerWidths[1] : 0
        let gap: CGFloat = markerWidths.isEmpty ? 0 : Self.markerGap
        contentStart = insets.leading + minWidth + gap
        contentEnd = size.width - insets.trailing - maxWidth - gap
        let thumbHalf = Self.thumbSize.width / 2
        let trackStart = contentStart + thumbHalf
        let available = max(0, contentEnd - contentStart - thumbHalf * 2)
        let s = max(1, scale)
        let even = available / CGFloat(max(1, count - 1))
        per = even < Self.dot ? even : (even * s).rounded(.down) / s
        if count > 1, even >= Self.dot {
            lineWidth = per * CGFloat(count - 1)
            minX = trackStart + ((max(0, available - lineWidth) / 2) * s).rounded(.down) / s
        } else {
            lineWidth = available
            minX = available > 0 ? trackStart : (contentStart + contentEnd) / 2
        }
    }

    private func focusX(_ width: CGFloat) -> CGFloat { ((size.width - width) / 2).rounded() }
    private func focusY(_ height: CGFloat) -> CGFloat { ((size.height - height) / 2).rounded() + shift }

    package var lineY: CGFloat { focusY(2) }
    package var lineEnd: CGFloat { minX + lineWidth }
    private var squareY: CGFloat { focusY(Self.square) }
    package var thumbCenterY: CGFloat { focusY(Self.thumbSize.height) + Self.thumbSize.height / 2 }

    public var marks: Range<Int> { 0..<(per < Self.dot ? 0 : max(0, count)) }

    public var titleStride: Int { per < Self.dot ? Int(min(CGFloat(max(1, count)), (Self.dot / per).rounded(.up))) : 1 }

    public func center(_ index: Int) -> CGFloat { minX + per * CGFloat(index) }

    public static func index(of value: Double, count: Int) -> Int {
        guard value.isFinite, count > 0 else { return 0 }
        return Int(min(max(value.rounded(), 0), Double(count - 1)))
    }

    package func centerX(at position: CGFloat) -> CGFloat {
        guard count > 0 else { return minX }
        let clamped = min(max(position, 0), CGFloat(count - 1))
        let lower = Int(clamped.rounded(.down))
        let upper = min(lower + 1, count - 1)
        return center(lower) + (center(upper) - center(lower)) * (clamped - CGFloat(lower))
    }

    public static func isPassed(_ index: Int, at position: CGFloat) -> Bool { CGFloat(index) <= position + 0.001 }

    package func remainder(after position: CGFloat) -> CGFloat { max(0, lineEnd - (minX + per * position)) }

    public func position(atX x: CGFloat) -> CGFloat {
        guard count > 1, per > 0 else { return 0 }
        return max(0, min((x - minX) / per, CGFloat(count - 1)))
    }

    public var lineRect: CGRect { CGRect(x: minX, y: lineY, width: lineWidth, height: 2) }

    public func squareRect(_ index: Int) -> CGRect {
        CGRect(x: center(index) - Self.square / 2, y: squareY, width: Self.square, height: Self.square)
    }

    public func dotRect(_ index: Int) -> CGRect {
        let inset = (Self.square - Self.dot) / 2
        return squareRect(index).insetBy(dx: inset, dy: inset)
    }

    public func markerRect(_ index: Int, size marker: CGSize) -> CGRect {
        CGRect(x: index == 0 ? leading : size.width - trailing - marker.width, y: focusY(marker.height), width: marker.width, height: marker.height)
    }

    public func captionRect(size caption: CGSize) -> CGRect {
        CGRect(x: focusX(caption.width), y: top, width: caption.width, height: caption.height)
    }

    public func titleRects(_ index: Int, title: CGSize, image: CGSize?) -> (title: CGRect, image: CGRect?) {
        let square = squareRect(index)
        let y = square.minY - 15 - title.height
        let minTitleX = min(contentStart, contentEnd)
        let maxTitleX = max(contentStart, contentEnd)
        if let image {
            let total = image.width + 2 + title.width
            let x = min(max(center(index) - total / 2, minTitleX), max(minTitleX, maxTitleX - total))
            let icon = CGRect(x: x, y: y, width: image.width, height: image.height)
            return (CGRect(x: icon.maxX + 2, y: y, width: title.width, height: title.height), icon)
        }
        let x = min(max(center(index) - title.width / 2, minTitleX), max(minTitleX, maxTitleX - title.width))
        return (CGRect(x: x, y: y, width: title.width, height: title.height), nil)
    }

    public func thumbRect(at position: CGFloat) -> CGRect {
        let s = Self.thumbSize
        return CGRect(x: centerX(at: position) - s.width / 2, y: thumbCenterY - s.height / 2, width: s.width, height: s.height)
    }

    package func liftedRect(around rest: CGRect) -> CGRect {
        let s = Self.liftedThumbSize
        return CGRect(x: rest.midX - s.width / 2, y: rest.midY - s.height / 2, width: s.width, height: s.height)
    }

    public var pressArea: CGRect {
        guard count > 0 else { return .null }
        let first = center(0), last = center(count - 1)
        return CGRect(x: first - 20, y: thumbCenterY - 16, width: last - first + 40, height: 32)
    }

    public var stepRects: [CGRect] {
        let y = focusY(20)
        return (0..<count).map { CGRect(x: center($0) - 10, y: y, width: 20, height: 20) }
    }
}
