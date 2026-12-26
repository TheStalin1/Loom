public struct LoomShaderSpec {
    public var name = "", args: [Value] = [], animated = false, fill = false, still = false, animatesArgs = false
    public var passes: Value = .null, instances: Value = .null, clock: Value = .null, textures: Value = .null
    public var place: String?, fps: Double = 0

    public init(_ value: Value) {
        switch value {
        case let .string(text): name = text
        case let .record(fields):
            name = fields["value"]?.asString ?? ""
            args = fields["args"]?.asList ?? []
            animated = fields["animated"]?.isTruthy ?? false
            fill = fields["fill"]?.isTruthy ?? false
            passes = fields["passes"] ?? .null
            instances = fields["instances"] ?? .null
            place = fields["place"]?.asString
            still = fields["still"]?.isTruthy ?? false
            animatesArgs = fields["animatesArgs"]?.isTruthy ?? false
            clock = fields["clock"] ?? .null
            fps = fields["fps"]?.asDouble ?? 0
            textures = fields["textures"] ?? .null
        default: break
        }
    }

    public var clampedFps: Double { fps.isFinite ? max(0, min(240, fps)) : 0 }

    public static func seconds(from elapsed: Double, still: Bool, moving: Bool) -> Float {
        still && !moving ? 0 : Float(elapsed.truncatingRemainder(dividingBy: 3600))
    }
}

public enum LoomShaderArguments {
    public static let slotCount = 8
    public static let scalarCount = slotCount * 4
    public static let builtinLimit: Double = 1e6
    public static let unlimited = Double(Float.greatestFiniteMagnitude)

    public static func limit(trusted: Bool, unlimited: Bool = false) -> Double {
        trusted ? (unlimited ? Self.unlimited : builtinLimit) : Double(LoomShaderCode.maxUntrustedArgument)
    }

    public static func instanceLimit(trusted: Bool) -> Int {
        trusted ? LoomShaderCode.maxAppInstances : LoomShaderCode.maxInstances
    }

    public static func clampInstanceCount(_ count: Double, trusted: Bool) -> Int {
        guard count.isFinite else { return 0 }
        return Int(max(0, min(Double(instanceLimit(trusted: trusted)), count)))
    }

    public static func pack(_ values: [Value], limit: Double = builtinLimit, color: (Value) -> SIMD4<Float>) -> [SIMD4<Float>] {
        var out = [SIMD4<Float>](repeating: .zero, count: slotCount)
        let bound = limit.isFinite && limit >= 0 ? limit : Self.unlimited
        let range = -bound...bound
        for (i, value) in values.prefix(slotCount).enumerated() {
            switch value {
            case .int, .double, .bool:
                out[i].x = value.clampedFloat(in: range) ?? 0
            case let .list(items):
                for (j, item) in items.prefix(4).enumerated() {
                    out[i][j] = item.clampedFloat(in: range) ?? 0
                }
            case .string:
                out[i] = color(value)
            default:
                break
            }
        }
        return out
    }

    public static func packScalars(_ values: [Value], limit: Double = unlimited, color: (Value) -> SIMD4<Float>) -> [Float] {
        let packed = pack(values, limit: limit, color: color)
        var out = [Float]()
        out.reserveCapacity(scalarCount)
        for v in packed {
            out.append(v.x)
            out.append(v.y)
            out.append(v.z)
            out.append(v.w)
        }
        return out
    }

    public static func blend(_ from: [SIMD4<Float>], _ to: [SIMD4<Float>], _ t: Float) -> [SIMD4<Float>] {
        var shown = from
        for i in 0..<min(from.count, to.count) {
            shown[i] += (to[i] - from[i]) * t
        }
        return shown
    }

    public static func unpack(_ scalars: [Float]) -> [SIMD4<Float>] {
        guard scalars.count >= 4 else { return [] }
        return stride(from: 0, to: scalars.count - 3, by: 4).map { SIMD4(scalars[$0], scalars[$0 + 1], scalars[$0 + 2], scalars[$0 + 3]) }
    }

    @discardableResult
    public static func inject(_ argument: SIMD4<Float>, at index: Int, into packed: inout [Float]) -> Bool {
        let offset = index * 4
        guard index >= 0, offset + 3 < packed.count else { return false }
        let values = [argument.x, argument.y, argument.z, argument.w]
        var changed = false
        for i in 0..<4 where packed[offset + i] != values[i] {
            packed[offset + i] = values[i]
            changed = true
        }
        return changed
    }
}
