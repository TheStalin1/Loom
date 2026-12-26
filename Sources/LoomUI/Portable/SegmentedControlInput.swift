import Foundation
import LoomCore

struct LoomGlassReplayClock {
    let time: Double
    let frameGrid: MetalGlassSegmentedLens.FrameGrid?
}

final class LoomGlassSegmentedInput: GlassSegmentedInput {
    var dark = false
    var key = true
    private let measure: ([String], MetalGlassSegmentSize) -> MetalGlassSegmentedLayout
    private let frames: LoomScreenFrames
    private let replay: () -> LoomGlassReplayClock?

    init(labels: [String], size: MetalGlassSegmentSize, selected: Int, frames: LoomScreenFrames = .shared,
         measure: @escaping ([String], MetalGlassSegmentSize) -> MetalGlassSegmentedLayout, replay: @escaping () -> LoomGlassReplayClock? = { nil }) {
        self.frames = frames
        self.measure = measure
        self.replay = replay
        super.init(layout: measure(labels, size), selected: selected)
    }

    var isAnimating: Bool { model.state(at: modelTime()).animating }

    func configure(labels: [String], size: MetalGlassSegmentSize, selected: Int?, dark: Bool, key: Bool) -> Bool {
        self.dark = dark
        self.key = key
        return configure(labels: labels, size: size, selected: selected) { measure(labels, size) }
    }

    func modelTime() -> Double {
        if let replay = replay() { return replay.time }
        model.frameGrid = frames.frameGrid
        return frames.modelTime
    }

    override func receiptTime() -> Double {
        guard let replay = replay() else {
            model.frameGrid = frames.frameGrid
            return frames.hostTime()
        }
        model.frameGrid = replay.frameGrid
        if replay.frameGrid != nil { model.latency.releaseStallFrames = 0 }
        return replay.time
    }

    override func move(to index: Int, animated: Bool) {
        model.setSelected(index, animated: animated, time: receiptTime(), frames: replay() == nil ? model.latency.animatedSelectionFrames : nil)
    }

    func frame(at time: Double, in area: CGRect) -> GlassProgramSegmented {
        frame(at: time, dark: dark, key: key, origin: origin(in: area))
    }
}

struct LoomGlassSegmentedPacing {
    enum Step {
        case reuse
        case wait
        case draw
    }

    static let maximumInFlight = 2

    var isDirty = true
    private(set) var inFlight = 0
    private(set) var draws = 0
    private var signature: Int?

    func step(signature: Int, isStill: Bool, isActive: Bool, hasOutput: Bool) -> Step {
        if isStill { return .draw }
        if !isActive, !isDirty, hasOutput, signature == self.signature { return .reuse }
        return inFlight >= Self.maximumInFlight ? .wait : .draw
    }

    func isFinished(isAnimating: Bool) -> Bool { !isAnimating && inFlight == 0 }

    mutating func begin(signature: Int) {
        self.signature = signature
        isDirty = false
    }

    mutating func submit() { inFlight += 1 }
    mutating func complete() { inFlight -= 1 }
    mutating func finish() { draws += 1 }
}
