import Foundation

extension LoomFontWeight {
    private typealias Step = (name: String, weight: LoomFontWeight, number: Double)
    private static let steps: [Step] = [
        ("ultraLight", .ultraLight, 100), ("thin", .thin, 200), ("light", .light, 300), ("regular", .regular, 400), ("medium", .medium, 500),
        ("semibold", .semibold, 600), ("bold", .bold, 700), ("heavy", .heavy, 800), ("black", .black, 900),
    ]
    private var step: Step { Self.steps.last { $0.weight <= self } ?? Self.steps[0] }

    public static let names = steps.map { $0.name }

    public init(named name: String) { self = Self.steps.first { $0.name == name }?.weight ?? .regular }
    public init(number: Double) { self = (Self.steps.last { $0.number <= number } ?? Self.steps[0]).weight }

    public var name: String { step.name }
    public var number: Double { step.number }
}

final class LoomSlantedFaces {
    static let shared = LoomSlantedFaces()
    static let limit = 64

    private let lock = NSLock()
    private var faces: [ObjectIdentifier: (upright: LoomFont, slanted: LoomFont)] = [:]

    func slanted(_ font: LoomFont, make: () -> LoomFont) -> LoomFont {
        let key = ObjectIdentifier(font)
        lock.lock()
        let known = faces[key]?.slanted
        lock.unlock()
        if let known { return known }
        let made = make()
        lock.lock()
        defer { lock.unlock() }
        if faces.count >= Self.limit { faces.removeAll() }
        faces[key] = (font, made)
        return made
    }
}

final class LoomKeptFaces {
    static let monospaced = LoomKeptFaces()
    static let designed = LoomKeptFaces()
    static let limit = 64
    static let attempts = 10

    private let lock = NSLock()
    private var fonts: [String: LoomFont] = [:]

    func resolve(_ make: () -> LoomFont?) -> LoomFont? {
        for attempt in 0..<Self.attempts {
            guard let font = make() else { continue }
            let face = font.fontName
            guard !face.isEmpty else { continue }
            lock.lock()
            defer { lock.unlock() }
            if attempt > 0 || fonts[face] == nil {
                if fonts.count >= Self.limit { fonts.removeAll() }
                fonts[face] = font
            }
            return font
        }
        return nil
    }
}

#if !canImport(AppKit)
extension LoomSymbolAvailability {
    static let system: LoomSymbolCache? = nil
}
#endif
