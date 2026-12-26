import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

struct GlyphEdges: Equatable {
    var left: Double
    var right: Double
    var start: Int
    var backwards = false
    var glyphs = 1
    var emoji = false

    mutating func join(_ other: GlyphEdges) {
        glyphs += other.glyphs
        emoji = emoji || other.emoji
        guard other.right > other.left else { return }
        (left, right) = right > left ? (min(left, other.left), max(right, other.right)) : (other.left, other.right)
    }
}

struct LineDirection {
    var starts = false
    var contains = false
}

protocol TextLines {
    var size: CGSize { get }
    var lines: Int { get }
    var cut: Range<Int>? { get }
    var truncated: Bool { get }
    var widths: [Double] { get }
    var baselines: [Double] { get }
    var height: Double { get }
    var ascent: Double { get }
    var descent: Double { get }
    func start(_ line: Int) -> Int
    func end(_ line: Int) -> Int
    func direction(_ line: Int) -> LineDirection
    func glyph(_ line: Int, _ byte: Int) -> GlyphEdges
}

extension TextBlock: TextLines {}

struct LaidText {
    let block: TextLines
    let spans: [Span]
    let base: Face
    var drawnWidth: () -> Double = { 0 }

    var text: String { spans.map(\.text).joined() }

    func face(at byte: Int) -> Face {
        var end = 0
        for span in spans {
            end += span.text.utf8.count
            if byte < end { return span.face }
        }
        return spans[spans.count - 1].face
    }
}

struct TextQueries {
    static let emojiFont = "ColorEmoji"

    private struct Piece {
        let line: Int
        let bytes: Range<Int>
        let units: Range<Int>
        let text: String
    }

    private struct Shape {
        var text: String
        let byte: Int
        let unit: Int
        var edges: GlyphEdges
    }

    let lay: (Value, Style, CGFloat, Int?) -> LaidText?

    init(lay: @escaping (Value, Style, CGFloat, Int?) -> LaidText?) { self.lay = lay }

    init(_ type: Typesetter) {
        self.init(lay: { type.shaped($0, style: $1, maxWidth: $2, lineLimit: $3) })
    }

    private static let unhosted = DispatchQueue(label: "loom.desktop.unhosted-text")
    private static let unhostedType = try? makeUnhosted()

    private static func makeUnhosted() throws -> Typesetter {
        try Typesetter(palette: Palette(file: nil, name: "light"), images: Images(icons: nil, media: nil))
    }

    static let install: Void = {
        typealias Query = (TextQueries, [Value]) -> Value
        let queries: [String: Query] = [
            "text.measure": { $0.again("text.measure", $1) }, "text.size": { $0.again("text.size", $1) }, "text.drawingSize": { $0.again("text.drawingSize", $1) },
            "text.clusters": { $0.clusters($1) }, "text.lines": { $0.lines($1) }, "text.frames": { $0.frames($1) },
            "text.font": { $0.font($1) }, "text.ink": { $0.ink($1) }, "text.containerSize": { $0.containerSize($1) },
        ]
        for (name, query) in queries {
            let known = LoomStandardLibrary.environmentQueries[name]
            LoomStandardLibrary.environmentQueries[name] = { args, environment in
                if let type = (environment as? Environment)?.type { return query(TextQueries(type), args) }
                if let answer = known?(args, environment), answer != .null { return answer }
                let args = named(args, by: environment as? LoomTextFontProvider)
                func answer(_ type: Typesetter) -> Value {
                    let measures = ["text.measure", "text.size", "text.drawingSize"].contains(name)
                    return (measures ? LoomTextMeasure.hostMeasurement(name, args, layout: type) : nil) ?? query(TextQueries(type), args)
                }
                if loom_ink_begin() {
                    defer { loom_ink_end() }
                    return (try? makeUnhosted()).map(answer) ?? .null
                }
                return unhosted.sync {
                    guard let type = unhostedType else { return .null }
                    defer { type.sweep() }
                    return answer(type)
                }
            }
        }
    }()

    private static func named(_ args: [Value], by fonts: LoomTextFontProvider?) -> [Value] {
        #if canImport(CoreText)
        return args
        #else
        let key = LoomTextMeasure.fontKey(argument(args, 1))
        guard !key.style.isEmpty, case var .record(font) = argument(args, 1),
              let named = fonts?.loomTextFont(style: key.style, weight: key.explicitWeight ? key.weight : nil, size: key.explicitSize ? key.size : nil) else { return args }
        (font["style"], font["size"], font["weight"]) = (nil, .double(Double(named.pointSize)), .string(named.face.weight.name))
        if named.face.isMonospaced { font["monospaced"] = .bool(true) }
        if named.face.hasFixedDigits { font["digits"] = .bool(true) }
        var args = args
        args[1] = .record(font)
        return args
        #endif
    }

    private static func argument(_ args: [Value], _ i: Int) -> Value { args.indices.contains(i) ? args[i] : .null }

    static func plain(_ font: Value) -> Value {
        guard case let .record(record) = font else { return font == .null ? .int(13) : font }
        guard let name = record["name"]?.asString else { return font }
        var fields = font.fields ?? [:]
        fields["name"] = nil
        if LoomThemeFonts.isFixedPitch(name) { (fields["monospaced"], fields["design"]) = (.bool(true), nil) }
        return .record(fields)
    }

    static func fonts(_ source: Value, base: Value) -> Value {
        guard case let .list(items) = source else { return source }
        let base = base == .null ? .int(13) : base
        return .list(items.prefix(LoomSpans.maxSpans).map { item in
            var span = LoomRecord()
            if case let .record(record) = item { span = record }
            var fields = plain(LoomTextMeasure.spanFontValue(span, base: base)).fields ?? [:]
            fields["text"] = .string(LoomSpans.plainText(.list([item])))
            return .record(fields)
        })
    }

    func again(_ name: String, _ args: [Value]) -> Value {
        let font = Self.argument(args, 1), known = Self.plain(font)
        guard known != font else { return .null }
        let source = Self.argument(args, 0)
        if (source.asString ?? LoomSpans.plainText(source)).isEmpty { return .list([.double(0), .double(0)] + (name == "text.drawingSize" ? [] : [.int(0)])) }
        guard let laid = laid(args, width: Self.argument(args, 2), lineLimit: Self.argument(args, 3)) else { return .null }
        let width = laid.block.widths.max() ?? 0, height = Double(laid.block.lines) * laid.block.height
        if name == "text.drawingSize" { return .list([.double(laid.drawnWidth()), .double(height)]) }
        return .list([.double(name == "text.measure" ? width.rounded(.up) : width), .double(height), .int(laid.block.lines)])
    }

    func laid(_ args: [Value], width: Value, lineLimit: Value? = nil) -> LaidText? {
        let font = Self.argument(args, 1)
        guard var style = LoomTextMeasure.rendererStyle(Self.plain(font)) else { return nil }
        if lineLimit == nil { style.truncation = 0 }
        return lay(Self.fonts(Self.argument(args, 0), base: font), style, LoomTextMeasure.width(width), LoomTextMeasure.lineLimit(lineLimit))
    }

    private func pieces(_ laid: LaidText) -> [Piece] {
        let block = laid.block, bytes = Array(laid.text.utf8)
        var found: [Piece] = [], unit = 0
        for line in 0..<block.lines {
            let from = min(block.start(line), bytes.count)
            var next = line + 1 < block.lines ? block.start(line + 1) : block.truncated ? block.end(line) : bytes.count
            if let cut = block.cut, cut.upperBound == next { next = cut.lowerBound }
            let end = max(from, min(next, bytes.count)), text = String(decoding: bytes[from..<end], as: UTF8.self), units = text.utf16.count
            found.append(Piece(line: line, bytes: from..<end, units: unit..<unit + units, text: text))
            unit += units
        }
        return found
    }

    private func shapes(_ piece: Piece, _ block: TextLines) -> [Shape] {
        var found: [Shape] = [], byte = piece.bytes.lowerBound, unit = piece.units.lowerBound
        for character in piece.text {
            if block.cut?.contains(byte) == true {
                byte += character.utf8.count
                unit += character.utf16.count
                continue
            }
            var edges = block.glyph(piece.line, byte), next = byte
            if edges.start < byte { edges.glyphs = 0 }
            for scalar in character.unicodeScalars {
                if next > byte {
                    let part = block.glyph(piece.line, next)
                    if part.start == next { edges.join(part) }
                }
                next += UTF8.width(scalar)
            }
            let text = String(character)
            if !found.isEmpty, edges.start < byte {
                found[found.count - 1].text += text
                found[found.count - 1].edges.join(edges)
            } else {
                found.append(Shape(text: text, byte: byte, unit: unit, edges: edges))
            }
            (byte, unit) = (next, unit + text.utf16.count)
        }
        return found
    }

    private func visual(_ shapes: [Shape]) -> [Shape] {
        shapes.sorted { ($0.edges.left, $0.edges.backwards ? -$0.byte : $0.byte) < ($1.edges.left, $1.edges.backwards ? -$1.byte : $1.byte) }
    }

    func clusters(_ args: [Value]) -> Value {
        guard (args.first?.asList?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        guard let laid = laid(args, width: Self.argument(args, 2), lineLimit: Self.argument(args, 3)) else { return .list([]) }
        let block = laid.block
        var list: [Value] = []
        for piece in pieces(laid) {
            var index = 0
            var row = shapes(piece, block)
            if piece.line == block.lines - 1, let at = block.cut?.lowerBound {
                row.append(Shape(text: "…", byte: at, unit: -1, edges: block.glyph(piece.line, at)))
            }
            guard row.count <= LoomTextMeasure.glyphCountLimit - list.count else { return .null }
            for shape in visual(row) {
                let text = shape.text, unit = shape.unit, edges = shape.edges, token = unit < 0
                let face = token ? laid.base : laid.face(at: shape.byte)
                list.append(LoomTextMeasure.clusterValue(LoomTextMeasure.Cluster(
                    text: text, location: unit, length: token ? 0 : text.utf16.count, line: piece.line,
                    x: CGFloat(edges.left), caret: CGFloat(edges.backwards ? edges.right : edges.left),
                    caretEnd: CGFloat(edges.backwards ? edges.left : edges.right), advance: CGFloat(edges.right - edges.left),
                    top: CGFloat(Double(piece.line) * block.height), baseline: CGFloat(block.baselines[piece.line]),
                    token: token, fontName: edges.emoji ? Self.emojiFont : face.family, fontSize: CGFloat(face.size),
                    glyphs: edges.glyphs, glyphIndex: index, lineAscent: CGFloat(block.ascent), lineDescent: CGFloat(block.descent)
                )))
                index += edges.glyphs
            }
        }
        return .list(list)
    }

    func lines(_ args: [Value]) -> Value {
        guard (args.first?.asList?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        guard let laid = laid(args, width: Self.argument(args, 2)) else { return .list([]) }
        guard laid.text.utf16.count <= LoomTextMeasure.linesLimit else { return .null }
        return .list(pieces(laid).map { piece in
            LoomTextMeasure.lineValue(text: piece.text, index: piece.units.lowerBound, length: piece.units.count,
                                      width: laid.block.widths[piece.line], baseline: laid.block.baselines[0],
                                      ink: ink(piece, laid).map(LoomRect.init))
        })
    }

    func frames(_ args: [Value]) -> Value {
        guard (args.first?.asList?.count ?? 0) <= LoomSpans.maxSpans else { return .null }
        guard let laid = laid(args, width: Self.argument(args, 2), lineLimit: Self.argument(args, 3)) else { return .list([]) }
        guard laid.text.utf16.count <= LoomTextMeasure.linesLimit else { return .null }
        let block = laid.block, height = (block.ascent + block.descent).rounded(.down), limit = LoomTextMeasure.lineLimit(Self.argument(args, 3))
        return .list((0..<block.lines).map { line in
            let direction = block.direction(line)
            return LoomTextMeasure.frameValue(y: block.baselines[line], width: block.widths[line], height: height, line: line,
                                              lineLimit: limit, startsRightToLeft: direction.starts, containsRightToLeft: direction.contains)
        })
    }

    func font(_ args: [Value]) -> Value {
        guard let laid = laid([.string("x"), Self.argument(args, 0)], width: .null) else { return .null }
        let face = laid.face(at: 0), metrics = loom_text_face(face.family, Float(face.size), Float(face.weight), face.flags)
        return LoomTextMeasure.fontMetricsValue(ascender: laid.block.ascent, descender: -laid.block.descent, leading: 0,
                                                capHeight: Double(metrics.cap_height), xHeight: Double(metrics.x_height))
    }

    func ink(_ args: [Value]) -> Value {
        guard case let .string(text) = Self.argument(args, 0), !text.isEmpty, text.utf16.count <= LoomTextMeasure.inkLimit else { return .null }
        let scale = Self.argument(args, 2)
        var font = Self.argument(args, 1)
        if scale != .null, var fields = font.fields {
            fields["kern"] = nil
            font = .record(fields)
        }
        guard let laid = laid([.string(text), font], width: .null), let piece = pieces(laid).first, let rect = ink(piece, laid) else { return .null }
        guard scale != .null else { return LoomTextMeasure.rectValue(LoomRect(rect)) }
        guard let scale = LoomTextMeasure.inkScale(scale) else { return .null }
        let bounds = LoomRect(x: rect.minX - CGFloat(laid.block.widths[0] / 2), y: rect.minY, width: rect.width, height: rect.height)
        return LoomTextMeasure.rectValue(LoomTextMeasure.outlineRect(bounds, scale: CGFloat(scale)))
    }

    func containerSize(_ args: [Value]) -> Value {
        guard case let .string(text) = Self.argument(args, 0), text.utf16.count <= LoomTextMeasure.linesLimit else { return .null }
        let room = LoomTextMeasure.containerRoom(Self.argument(args, 2))
        guard let laid = laid([.string(text.isEmpty ? "x" : text), Self.argument(args, 1)], width: room) else { return .null }
        let widest = text.isEmpty ? 0 : laid.block.widths.max() ?? 0
        return LoomTextMeasure.sizeValue(widest + LoomTextMeasure.containerPadding * 2, Double(laid.block.lines) * (laid.block.ascent + laid.block.descent).rounded(.up))
    }

    private func ink(_ piece: Piece, _ laid: LaidText) -> CGRect? {
        guard let block = laid.block as? TextBlock else { return nil }
        let rect = loom_text_ink(block.id, UInt32(piece.line))
        guard rect.width > 0, rect.height > 0 else { return nil }
        return CGRect(x: CGFloat(rect.x), y: CGFloat(rect.y), width: CGFloat(rect.width), height: CGFloat(rect.height))
    }
}
