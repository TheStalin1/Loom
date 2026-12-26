import Foundation
import LoomCore
import LoomCoreAnimationCA

enum LoomScatterDraw {
    static func grid(_ name: String, size: CGSize, args: [Float], trusted: Bool) -> LoomScatterGrid? {
        guard args.count > 2 else { return nil }
        return LoomScatterGrid(name: name, width: Double(size.width), height: Double(size.height), block: Double(args[0]), requestedLimit: args[2], trusted: trusted)
    }

    static func draw(_ encoder: MTLRenderCommandEncoder, grid: LoomScatterGrid?, uniforms: [Float], content: MTLTexture?) {
        guard let grid else {
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            return
        }
        var values = uniforms, slot = grid.slot
        encoder.setVertexBytes(&values, length: values.count * MemoryLayout<Float>.size, index: 0)
        encoder.setVertexBytes(&slot, length: slot.count * MemoryLayout<Float>.size, index: 1)
        encoder.setVertexTexture(content ?? LoomShaders.shared.placeholder, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: grid.count * 6)
    }
}

extension Element {
    public var shownShaderFrames: Int { (renderObject as? LoomLayer)?.shader?.shown ?? 0 }
}

extension LoomLayerHost {
    public func shownShaderFrames(id: String) -> Int { element(id: id)?.shownShaderFrames ?? 0 }
}
