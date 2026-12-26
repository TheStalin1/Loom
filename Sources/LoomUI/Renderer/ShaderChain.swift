import Foundation
import LoomCore

struct ShaderStep {
    private static let blurWork = 16.0

    let shader: DocumentShader?
    let arguments: [SIMD4<Float>]
    let blur: LoomShaderPass?
    let scale: (x: Float, y: Float)
    let work: Double

    var cost: Double { work * Double(scale.x * scale.y) }

    init(shader: DocumentShader, arguments: [SIMD4<Float>]) {
        self.shader = shader
        self.arguments = arguments
        blur = nil
        scale = (1, 1)
        work = shader.cost
    }

    init(_ pass: LoomShaderPass, _ shaders: DocumentShaders) {
        shader = pass.name.flatMap { shaders[$0] }
        arguments = LoomShaderArguments.unpack(pass.args)
        blur = pass.name == nil ? pass : nil
        scale = (pass.scale, pass.scaleY)
        work = shader?.cost ?? Self.blurWork
    }
}

final class ShaderChain {
    private let steps: [ShaderStep]
    private let width: Int
    private let height: Int
    private let size: CGSize
    private let time: Float
    private let inputs: [BoundInput]
    private var index = 0
    private var before: ShaderPicture?
    private var rows: [UInt8] = []
    private(set) var failed = false
    private(set) var workDone = 0.0

    init(steps: [ShaderStep], width: Int, height: Int, size: CGSize, time: Float, inputs: [BoundInput] = [], over before: ShaderPicture? = nil) {
        self.steps = steps
        self.width = width
        self.height = height
        self.size = size
        self.time = time
        self.inputs = inputs
        self.before = before
    }

    func advance(_ work: inout Double) -> ShaderPicture? {
        while index < steps.count, work > 0, !failed {
            let step = steps[index]
            func side(_ whole: Int, _ scale: Float) -> Int { max(1, Int((Double(whole) * Double(scale)).rounded())) }
            let across = side(width, step.scale.x), down = side(height, step.scale.y)
            if let blur = step.blur {
                before = before?.blurred(blur, width: across, height: down, size: size)
                work -= step.work * Double(across * down)
                workDone += step.work * Double(across * down)
                failed = before == nil
                index += 1
                continue
            }
            let done = rows.count / 4 / across, row = max(1, step.work * Double(across))
            let most = min(work, Self.bandWork) / row, count = min(down - done, max(2, Int(most) / 2 * 2))
            guard let band = step.shader?.picture(width: across, height: down, size: size, arguments: step.arguments, time: time, inputs: inputs, over: before, rows: done..<done + count, covers: index == steps.count - 1) else {
                failed = true
                break
            }
            work -= row * Double(count)
            workDone += step.shader?.workDone ?? 0
            if count == down {
                before = band
            } else {
                rows += band.bgra
                if done + count < down { continue }
                before = ShaderPicture(bgra: rows, width: across)
                rows = []
            }
            index += 1
        }
        return index == steps.count && !failed ? before : nil
    }

    private static let bandWork = 2e7
}
