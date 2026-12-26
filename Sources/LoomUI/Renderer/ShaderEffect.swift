import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

enum ShaderEffect: String {
    case grayscale, tint, shimmer, noise, wave, ripple, pixellate, mosaic, glow, identity, scatter, document

    init?(_ e: Element) {
        let spec = LoomShaderSpec(e.style.shader)
        guard Self.covers(e), !spec.fill, spec.instances == .null, !spec.name.isEmpty, let passes = Self.passes(of: spec.passes),
              spec.name != "identity" || !passes.isEmpty else { return nil }
        self = Self(rawValue: spec.name) ?? .document
    }

    static func passes(of value: Value) -> [LoomShaderPass]? {
        value == .null ? [] : LoomShaderPass.list(value, trusted: false) { _ in [] }
    }

    static func covers(_ e: Element) -> Bool {
        #if LOOM_ANDROID_DEMO
        return false
        #else
        switch e.kind {
        case .scroll, .hscroll, .textField, .searchField, .tokenField, .media: return false
        default: return true
        }
        #endif
    }

    fileprivate var code: UInt32 {
        switch self {
        case .grayscale: return 0
        case .tint: return 1
        case .shimmer: return 2
        case .noise: return 3
        case .wave: return 4
        case .ripple: return 5
        case .pixellate: return 6
        case .mosaic: return 7
        case .glow: return 8
        case .identity: return 10
        case .scatter: return 11
        case .document: return DocumentShader.firstCode
        }
    }

    fileprivate var moves: Bool {
        switch self {
        case .shimmer, .noise, .wave, .ripple, .mosaic, .scatter, .document: return true
        case .grayscale, .tint, .pixellate, .glow, .identity: return false
        }
    }

    fileprivate func reach(_ arguments: ShaderArguments, _ size: CGSize) -> Double {
        func number(_ index: Int, _ fallback: Double) -> Double {
            let value = Double(abs(arguments.values[index].x))
            return value > 0 ? value : fallback
        }
        switch self {
        case .grayscale, .tint, .shimmer, .noise, .identity, .scatter: return 0
        case .wave: return number(0, 4)
        case .ripple: return number(1, 12)
        case .pixellate: return number(0, 6)
        case .mosaic, .document: return Double(max(size.width, size.height))
        case .glow: return 24
        }
    }
}

extension LoomShaderPass {
    var blurFlags: UInt32 { (extendsEdges ? 1 : 0) | (linearLight ? 2 : 0) | (within == nil ? 0 : 4) }
}

struct EffectShade {
    private static let silhouette: UInt32 = 9

    let visible: Area
    private let code: UInt32
    private var moves = false, animated = false, transitioning = false
    private let arguments: ShaderArguments
    private let size: CGSize
    private let area: Area
    private let reach: Double
    private var starts: [Float] = [], columns = 0, start = -Double.infinity, end = Double.infinity
    private var passes: [LoomShaderPass] = [], inputs: [BoundInput] = []

    static func layers(of e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ visible: Area, in painter: Painter) -> [EffectShade] {
        guard look.isShaded, c.t.isStraight, bounds.width > 0, bounds.height > 0 else { return [] }
        let silhouette = EffectShade(silhouetteOf: e, c, bounds, visible, in: painter)
        let effect = look.effect.flatMap { EffectShade($0, e, c, bounds, silhouette?.visible ?? visible, in: painter) }
        return [silhouette, effect].compactMap { $0 }
    }

    private static func area(_ area: Area, _ visible: Area, _ reach: Double) -> Area {
        area.shared(Area(left: visible.left - reach, top: visible.top - reach, right: visible.right + reach, bottom: visible.bottom + reach))
    }

    private init?(silhouetteOf e: Element, _ c: Canvas, _ bounds: CGRect, _ visible: Area, in painter: Painter) {
        let value = e.style.alphaMorphology
        guard let plan = AlphaMorphologyPlan(value: value, limit: painter.silhouetteLimit) else { return nil }
        code = Self.silhouette
        size = bounds.size
        arguments = ShaderArguments(plan, painter.palette.ink(value.fields?["color"].flatMap(ColorRef.init), "white"))
        area = c.t.area(bounds)
        reach = Double(abs(plan.radius) + 3 * plan.blur) * max(c.t.a, c.t.d)
        self.visible = Self.area(area, visible, reach)
    }

    private init?(_ effect: ShaderEffect, _ e: Element, _ c: Canvas, _ bounds: CGRect, _ visible: Area, in painter: Painter) {
        let spec = LoomShaderSpec(e.style.shader)
        let program = painter.portableFills.shaders[spec.name], effect = program == nil ? effect : .document
        if effect == .document {
            guard let program, program.isEffect else {
                Log.note("no drawing for shader \(spec.name)")
                return nil
            }
        }
        let moves = effect.moves && spec.animated
        guard !(effect == .mosaic && moves && painter.reducesMotion) else { return nil }
        code = effect.code + (program?.id ?? 0)
        self.moves = effect.moves
        size = bounds.size
        animated = moves && !painter.reducesMotion
        var aimed = ShaderArguments(spec.args, painter.palette, limit: LoomShaderArguments.limit(trusted: painter.trusted, unlimited: program != nil))
        var passes = ShaderEffect.passes(of: spec.passes) ?? []
        let clock = painter.effectClock(e, starts: spec.animatesArgs || !passes.isEmpty)
        transitioning = clock?.time.motion(spec.name, e, painter, tween: spec.animatesArgs, scale: c.scale, args: &aimed, passes: &passes) ?? false
        painter.tilts.aim(&aimed, of: e)
        arguments = aimed
        self.passes = passes
        inputs = program == nil ? [] : painter.portableFills.textures.bind(spec.textures, for: e, size: size, magnitude: Double(c.t.magnitude * c.scale), scale: c.scale, in: painter)
        if effect == .grayscale, passes.isEmpty, !transitioning, arguments.values[0].x <= 0 { return nil }
        area = c.t.area(bounds)
        let spread = passes.contains { $0.within != nil } ? Double(max(size.width, size.height)) : passes.reduce(0) { $0 + 3 * Double(max($1.radius, $1.radiusY)) }
        reach = ((program?.kind == .color ? 0 : effect.reach(arguments, size)) + spread) * max(c.t.a, c.t.d)
        self.visible = Self.area(area, visible, reach)
        let a = arguments.values
        let mosaic = effect == .mosaic ? LoomShaderTextureSpec.mosaicValues(in: spec.textures, trusted: painter.trusted) : nil
        let scatter = effect == .scatter ? LoomScatterGrid(name: spec.name, width: Double(size.width), height: Double(size.height), block: Double(a[0].x), requestedLimit: a[0].z, trusted: painter.trusted)?.slot : nil
        starts = mosaic?.starts ?? scatter ?? []
        columns = mosaic?.columns ?? 0
        let step = Double(a[1].x), life = Double(max(a[5].y, a[5].x > 0 ? a[5].x : 0.5)), speck = Double(max(a[7].y, 0)) * 1.3
        start = effect == .mosaic ? Double(starts.min() ?? 0) : -.infinity
        switch effect {
        case .mosaic: end = Double(starts.max() ?? 0) + 2 * (step == 0 ? 0.08 : step)
        case .scatter: end = Double(max(a[1].x, 0) + max(a[5].w, 0)) + max(life, speck)
        default: end = .infinity
        }
    }

    func begin() {
        loom_effect_begin(Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(reach))
    }

    func finish(_ e: Element, in painter: Painter) -> Bool {
        let clock = moves ? painter.effectTime(e, running: animated, start: start, end: end) : nil
        let seconds = clock?.seconds ?? 0, moving = clock?.moving ?? false
        for v in arguments.values { loom_shader_argument(v.x, v.y, v.z, v.w) }
        BoundInput.give(inputs)
        for pass in passes {
            let band = pass.within ?? .zero
            loom_effect_pass(pass.radius, pass.radiusY, pass.blurFlags, band.x, band.y, band.z, band.w)
        }
        _ = loom_effect_finish(
            code, Float(min(seconds, end).truncatingRemainder(dividingBy: 3600)),
            Float(area.left), Float(area.top), Float(area.width), Float(area.height), Float(size.width), Float(size.height),
            starts, starts.count, UInt32(columns)
        )
        return moving || transitioning
    }
}

final class EffectClock {
    fileprivate weak var owner: Element?
    fileprivate let time = ShaderTime()
    fileprivate var frames = 0

    var isNeeded: Bool { owner.map { ShaderEffect($0) != nil } ?? false }

    fileprivate init(_ owner: Element) { self.owner = owner }
}

extension Painter {
    func shownEffectFrames(_ e: Element) -> Int { effectClock(e, starts: false)?.frames ?? 0 }

    fileprivate func effectClock(_ e: Element, starts: Bool) -> EffectClock? {
        let id = ObjectIdentifier(e)
        if let known = effectClocks[id], known.owner === e { return known }
        guard starts else { return nil }
        let clock = EffectClock(e)
        effectClocks[id] = clock
        return clock
    }

    fileprivate func effectTime(_ e: Element, running: Bool, start: Double, end: Double) -> (seconds: Double, moving: Bool)? {
        guard let clock = effectClock(e, starts: running) else { return nil }
        clock.frames += 1
        let moving = clock.time.sample(LoomShaderSpec(e.style.shader).clock, running: running, in: self, start: start, end: end)
        return (clock.time.seconds, moving)
    }
}
