import Foundation

public enum LoomThemeFonts {
    public enum Source: Equatable {
        case digits, monospaced, host, family
    }

    public static let styles: [String: (CGFloat, String)] = [
        "largeTitle": (26, "bold"), "title": (20, "semibold"), "title2": (17, "semibold"), "headline": (15, "semibold"),
        "body": (13, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"), "caption": (11, "regular"), "footnote": (10, "regular"),
    ]

    public static func style(for spec: FontSpec, in styles: [String: (CGFloat, String)]) -> (size: CGFloat, weight: String) {
        let base = styles[spec.style ?? "body"] ?? styles["body"] ?? (13, "regular")
        return (max(1, min(200, spec.size ?? base.0)), spec.weight ?? base.1)
    }

    public static func source(of spec: FontSpec) -> Source {
        if spec.digits == true { return .digits }
        if spec.monospaced == true { return .monospaced }
        return spec.designName == "app" ? .host : .family
    }

    public static func design(of spec: FontSpec) -> String? {
        spec.designName.flatMap { $0 == "app" ? nil : $0 }
    }

    public static func native<Font>(for spec: FontSpec, in fonts: [String: Font], size: (Font) -> CGFloat) -> Font? {
        guard let style = spec.style, spec.digits != true, spec.monospaced != true, spec.designName == nil, spec.featureSet == 0 else { return nil }
        if let weight = spec.weight, let variant = fonts["\(style).\(weight)"], spec.size.map({ $0 == size(variant) }) ?? true { return variant }
        guard let font = fonts[style], spec.size.map({ $0 == size(font) }) ?? true else { return nil }
        return font
    }

    public static func isFixedPitch(_ name: String) -> Bool { ["mono", "menlo", "courier"].contains(where: name.lowercased().contains) }

    public static func faceName<Weight: Comparable>(_ family: String, styles: [(Weight, String)], weight: Weight, italic: Bool) -> String {
        let face = styles.last(where: { $0.0 <= weight })?.1 ?? "Regular"
        let suffix = italic ? (face == "Regular" ? "" : face) + "Italic" : face
        return suffix.isEmpty ? family : family + "-" + suffix
    }
}

public enum LoomThemeIdentity {
    public typealias FontSizes = [String: (CGFloat, String)]

    public static func hash<Color, Font: Hashable, Filter: Hashable, Family: Hashable>(
        colors: [String: Color], fontSizes: FontSizes, nativeFonts: [String: Font], isDark: Bool, filter: Filter?,
        family: Family?, components: (Color) -> (count: Int, values: [CGFloat])
    ) -> Int {
        var hasher = Hasher()
        hasher.combine(unordered(colors) { color, hasher in
            let (count, values) = components(color)
            hasher.combine(count)
            for value in values { hasher.combine(value) }
        })
        hasher.combine(unordered(fontSizes) { font, hasher in
            hasher.combine(font.0)
            hasher.combine(font.1)
        })
        hasher.combine(nativeFonts)
        hasher.combine(isDark)
        hasher.combine(filter)
        hasher.combine(family)
        return hasher.finalize()
    }

    public static func sameSizes(_ a: FontSizes, _ b: FontSizes) -> Bool {
        a.count == b.count && a.allSatisfy { key, value in b[key].map { $0 == value } ?? false }
    }

    private static func unordered<Item>(_ values: [String: Item], _ combine: (Item, inout Hasher) -> Void) -> Int {
        values.reduce(0) { sum, entry in
            var hasher = Hasher()
            hasher.combine(entry.key)
            combine(entry.value, &hasher)
            return sum &+ hasher.finalize()
        }
    }
}
