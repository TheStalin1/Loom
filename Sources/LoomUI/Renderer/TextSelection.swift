import Foundation
import LoomCore

struct TextSelection {
    typealias Unit = LoomTextPress.Unit

    public weak var element: Element?
    let text: String
    let unit: Unit
    let anchor: Range<Int>
    private(set) var range: Range<Int>
    private(set) var hasDragged = false

    init(_ element: Element, _ text: String, at offset: Int, by unit: Unit) {
        self.init(element, text, Self.span(text, offset, unit), by: unit)
    }

    init(_ element: Element, _ text: String, _ range: Range<Int>, by unit: Unit = .character) {
        (self.element, self.text, self.unit, anchor, self.range) = (element, text, unit, range, range)
    }

    mutating func extend(to offset: Int) {
        hasDragged = true
        let reached = Self.span(text, offset, unit)
        range = min(anchor.lowerBound, reached.lowerBound)..<max(anchor.upperBound, reached.upperBound)
    }

    mutating func grow(to offset: Int) {
        range = LoomTextPress.extended(range, to: Self.span(text, offset, .character).lowerBound)
    }

    var selected: String { Self.part(text, range) }

    static func part(_ text: String, _ range: Range<Int>) -> String { LoomShownTextSelection.copy(in: text, utf8: range) ?? "" }

    static func span(_ text: String, _ offset: Int, _ unit: Unit) -> Range<Int> {
        let bytes = text.utf8, limit = bytes.count
        let at = max(0, min(limit, offset))
        if unit == .whole { return 0..<limit }
        if unit == .word { return LoomShownTextSelection.word(in: text, atUTF8: at) }
        if unit == .paragraph { return LoomShownTextSelection.paragraph(in: text, atUTF8: at) }
        var index = text.startIndex
        while index < text.endIndex, bytes.distance(from: bytes.startIndex, to: text.index(after: index)) <= at { index = text.index(after: index) }
        let caret = bytes.distance(from: bytes.startIndex, to: index)
        return caret..<caret
    }
}

protocol ScreenTextHost: AnyObject {
    var holdsHostedTextSelection: Bool { get }
    func takesCopy(_ text: String, ofSelection: Bool) -> Bool
    func keepsTextSelection(in selected: Element, pressing element: Element) -> Bool
    func pressed(onText: Bool, extending: Bool)
    func takePointerFocus()
    func opensTextMenu(_ element: Element, at local: CGPoint, anywhere: Bool) -> Bool?
}

protocol SelectableText {
    var text: String { get }
    var area: CGRect { get }
    var cut: CGRect? { get }
    func covers(_ p: CGPoint) -> Bool
    func extends(to p: CGPoint) -> Bool
    func offset(_ p: CGPoint, under: Bool) -> Int
    func selectionRects(_ range: Range<Int>) -> [CGRect]
    func span(of link: Mark) -> Range<Int>
}

extension String {
    func bytes(_ range: NSRange) -> Range<Int>? {
        guard range.location >= 0, let range = Range(range, in: self) else { return nil }
        let start = utf8.distance(from: utf8.startIndex, to: range.lowerBound)
        return start..<start + utf8.distance(from: range.lowerBound, to: range.upperBound)
    }

    func units(_ bytes: Range<Int>) -> NSRange {
        let start = utf8.index(utf8.startIndex, offsetBy: bytes.lowerBound)
        return NSRange(start..<utf8.index(start, offsetBy: bytes.count), in: self)
    }
}

extension Typesetter {
    func selectable(_ e: Element) -> SelectableText { hosted(e).map { HostedText.Placed(hosted: $0, origin: $0.origin(in: e), view: e.frame.size) } ?? placed(e) }

    public struct Placed: SelectableText {
        let content: Content
        let block: TextBlock
        let align: Align
        let width: Double
        let origin: CGPoint
        var view: CGSize?

        var text: String { content.spans.map(\.text).joined() }
        var area: CGRect { CGRect(x: origin.x, y: origin.y, width: width, height: block.size.height) }

        func covers(_ p: CGPoint) -> Bool {
            guard block.lines > 0, p.y >= origin.y, p.y <= origin.y + block.size.height, !isHeader(p) else { return false }
            let line = line(p), lead = Double(origin.x) + block.lead(line, width: width, align: align)
            return Double(p.x) >= lead && Double(p.x) <= lead + block.widths[line]
        }

        func extends(to p: CGPoint) -> Bool {
            guard block.lines > 0 else { return false }
            let line = line(p)
            return Double(p.x - origin.x) < block.lead(line, width: width, align: align) + block.widths[line]
        }

        func span(of link: Mark) -> Range<Int> {
            let parts = link.start < link.end ? content.marks.filter { $0.link == link.link } : []
            let end = parts.reduce(link.end) { $1.start == $0 ? $1.end : $0 }
            return parts.reversed().reduce(link.start) { $1.end == $0 ? $1.start : $0 }..<end
        }

        private func line(_ p: CGPoint) -> Int { block.line(at: Double(p.y - origin.y)) }

        func offset(_ p: CGPoint, under: Bool = false) -> Int {
            guard block.lines > 0 else { return 0 }
            let line = line(p), x = Double(p.x - origin.x) - block.lead(line, width: width, align: align)
            let nearest = max(block.start(line), min(block.end(line), block.byte(line, x)))
            guard under, nearest > block.start(line) else { return nearest }
            let bytes = text.utf8, before = bytes.distance(from: bytes.startIndex, to: text.index(before: bytes.index(bytes.startIndex, offsetBy: nearest)))
            return nearest == block.end(line) || block.covers(line, before..<nearest, x) ? before : nearest
        }

        private var lineHeight: CGFloat { CGFloat(content.lineHeight ?? (block.ascent + block.descent).rounded(.down)) }

        var backgrounds: [(figure: LoomBackgroundFigure, color: Ink)] {
            guard !content.backgrounds.isEmpty else { return [] }
            let lines = (0..<block.lines).map { line in
                (NSRange(location: block.start(line), length: block.end(line) - block.start(line)), CGPoint(x: block.lead(line, width: width, align: align), y: block.baselines[line]))
            }
            return LoomSpanBackground.figures(content.backgrounds, lines: lines, lineHeight: lineHeight, metrics: { block.lineMetrics[$0] }) { line, range, _ in
                let extent = block.extent(line, range.location..<NSMaxRange(range))
                return (CGFloat(extent.left), CGFloat(extent.right), CGFloat(extent.gap))
            }
        }

        func selectionRects(_ range: Range<Int>) -> [CGRect] {
            block.selectionRects(range, lineHeight: lineHeight) { CGPoint(x: Double(origin.x) + block.lead($0, width: width, align: align), y: Double(origin.y)) }
        }

        func rects(_ range: Range<Int>, for region: TextBlock.Region = .text) -> [CGRect] {
            block.rects(range.lowerBound, range.upperBound, for: region) { CGPoint(x: Double(origin.x) + block.lead($0, width: width, align: align), y: Double(origin.y)) }
        }
    }

    func placed(_ e: Element) -> Placed { placed(e, text(e)) }

    func placed(_ e: Element, _ text: ElementText) -> Placed {
        let s = e.style
        let width = e.frame.width - s.padding.horizontal, height = e.frame.height - s.padding.top - s.padding.bottom
        let block = block(e, text, width: width)
        return Placed(content: text.content, block: block, align: s.textAlign, width: Double(width),
                      origin: CGPoint(x: s.padding.leading, y: s.padding.top + max(0, ((height - block.size.height) / 2).rounded())), view: s.counter.isEmpty ? e.frame.size : nil)
    }
}
