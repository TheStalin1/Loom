@testable import LoomCore
import XCTest

final class ShaderArgumentsRulesTests: XCTestCase {
    func testLimitsAndInstanceClamping() {
        XCTAssertEqual(LoomShaderArguments.limit(trusted: false), Double(LoomShaderCode.maxUntrustedArgument))
        XCTAssertEqual(LoomShaderArguments.limit(trusted: false, unlimited: true), Double(LoomShaderCode.maxUntrustedArgument))
        XCTAssertEqual(LoomShaderArguments.limit(trusted: true), 1e6)
        XCTAssertEqual(LoomShaderArguments.limit(trusted: true, unlimited: true), Double(Float.greatestFiniteMagnitude))
        XCTAssertEqual(LoomShaderArguments.instanceLimit(trusted: false), LoomShaderCode.maxInstances)
        XCTAssertEqual(LoomShaderArguments.instanceLimit(trusted: true), LoomShaderCode.maxAppInstances)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(.nan, trusted: true), 0)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(-5, trusted: false), 0)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(100_000, trusted: false), LoomShaderCode.maxInstances)
        XCTAssertEqual(LoomShaderArguments.clampInstanceCount(100_000, trusted: true), LoomShaderCode.maxAppInstances)
    }

    func testPackClampsInDoublePrecisionBeforeFloat() {
        let untrusted = LoomShaderArguments.limit(trusted: false)
        let values: [Value] = [
            .double(1e300),
            .double(-1e300),
            .double(.nan),
            .double(.infinity),
            .bool(true),
            .list([.double(1e300), .double(.nan), .int(3), .double(-99), .int(999)]),
            .string("accent"),
            .int(7),
            .int(8),
        ]
        let packed = LoomShaderArguments.pack(values, limit: untrusted) { _ in SIMD4(0.1, 0.2, 0.3, 1.0) }
        XCTAssertEqual(packed.count, 8)
        XCTAssertEqual(packed[0], SIMD4(64, 0, 0, 0))
        XCTAssertEqual(packed[1], SIMD4(-64, 0, 0, 0))
        XCTAssertEqual(packed[2], .zero)
        XCTAssertEqual(packed[3], .zero)
        XCTAssertEqual(packed[4], SIMD4(1, 0, 0, 0))
        XCTAssertEqual(packed[5], SIMD4(64, 0, 3, -64))
        XCTAssertEqual(packed[6], SIMD4(0.1, 0.2, 0.3, 1.0))
        XCTAssertEqual(packed[7], SIMD4(7, 0, 0, 0))

        let scalars = LoomShaderArguments.packScalars(values, limit: LoomShaderArguments.builtinLimit) { _ in SIMD4(1, 0, 0, 1) }
        XCTAssertEqual(scalars.count, 32)
        XCTAssertEqual(scalars[0], 1e6)
        XCTAssertEqual(scalars[4], -1e6)
        XCTAssertEqual(scalars[8], 0)
        XCTAssertEqual(scalars[12], 0)
    }

    func testBlendAndInject() {
        let from = [SIMD4<Float>(0, 10, 20, 30)]
        let to = [SIMD4<Float>(10, 20, 30, 40)]
        XCTAssertEqual(LoomShaderArguments.blend(from, to, 0.5), [SIMD4<Float>(5, 15, 25, 35)])
        var scalars = [Float](repeating: 0, count: 32)
        XCTAssertTrue(LoomShaderArguments.inject(SIMD4(1, 2, 3, 4), at: 1, into: &scalars))
        XCTAssertFalse(LoomShaderArguments.inject(SIMD4(1, 2, 3, 4), at: 1, into: &scalars))
        XCTAssertEqual(Array(scalars[4..<8]), [1, 2, 3, 4])
        XCTAssertEqual(LoomShaderArguments.unpack(scalars)[1], SIMD4(1, 2, 3, 4))
        XCTAssertEqual(LoomShaderArguments.unpack([]), [])
        XCTAssertFalse(LoomShaderArguments.inject(SIMD4(9, 9, 9, 9), at: -1, into: &scalars))
        XCTAssertFalse(LoomShaderArguments.inject(SIMD4(9, 9, 9, 9), at: 8, into: &scalars))
        XCTAssertEqual(Array(scalars[4..<8]), [1, 2, 3, 4])
    }

    func testSpecScatterPassAndMosaicRules() {
        let spec = LoomShaderSpec(.record(["value": .string("wave"), "fill": .bool(true), "still": .bool(true), "animatesArgs": .bool(true), "fps": .double(300)]))
        XCTAssertEqual(spec.name, "wave")
        XCTAssertTrue(spec.fill && spec.still && spec.animatesArgs)
        XCTAssertEqual(spec.clampedFps, 240)
        XCTAssertEqual(LoomShaderSpec(.string("tint")).name, "tint")
        XCTAssertEqual(LoomShaderSpec.seconds(from: 12.5, still: true, moving: false), 0)
        XCTAssertEqual(LoomShaderSpec.seconds(from: 3602.5, still: true, moving: true), 2.5)
        XCTAssertNil(LoomScatterGrid(name: "wave", width: 100, height: 100, block: 2, requestedLimit: 100, trusted: true))
        XCTAssertEqual(LoomScatterGrid(name: "scatter", width: 100, height: 100, block: 2, requestedLimit: 100, trusted: false)?.count, 100)
        let blur = LoomShaderPass(name: nil, radius: 0.005, args: [], scale: 1), shader = LoomShaderPass(name: "swap", radius: 0, args: Array(repeating: 0, count: 32), scale: 1)
        XCTAssertFalse(blur.isVisibleBlur(scale: 1))
        XCTAssertTrue(shader.isVisibleBlur(scale: 1))
        XCTAssertTrue(LoomShaderPass.sameShape([blur, shader], [LoomShaderPass(name: nil, radius: 4, args: [], scale: 1), shader]))
        let wide = Value.list([.record(["values": .list(Array(repeating: .double(0.5), count: 300)), "width": .int(300), "height": .int(1)])])
        XCTAssertEqual(LoomShaderTextureSpec.mosaicValues(in: wide, trusted: true)?.columns, 300)
        XCTAssertNil(LoomShaderTextureSpec.mosaicValues(in: wide, trusted: false))
        XCTAssertNil(LoomShaderTextureSpec.mosaicValues(in: .list([.record(["values": .list([.string("bad")]), "width": .int(1), "height": .int(1)])]), trusted: true))
    }
}
