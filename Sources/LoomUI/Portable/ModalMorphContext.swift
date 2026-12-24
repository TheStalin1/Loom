import Foundation
import LoomCore

public enum LoomModalMorphContext {
    public struct Snapshot {
        public let image: LoomPixelImage
        public let screenRect: CGRect

        public init(image: LoomPixelImage, screenRect: CGRect) {
            self.image = image
            self.screenRect = screenRect
        }
    }

    public static let snapshotMaxAge: TimeInterval = ModalMorphSource.snapshotMaxAge
    public static let ownerMaxAge: TimeInterval = ModalMorphSource.ownerMaxAge

    public static var acceptsOwner: (LoomHost) -> Bool = defaultAcceptsOwner

    public static var current: (() -> LoomInteractionNativeView?)? {
        sources.current.map { source in { source() as? LoomInteractionNativeView } }
    }

    public static func consumeOwner() -> LoomInteractionNativeView? { takeOwner() as? LoomInteractionNativeView }

    static let sources = ModalContextPolicy<AnyObject>()
    private static let regions = ModalContextPolicy<InteractionContentAnchor.Region>()

    public static var currentRegion: (() -> InteractionContentAnchor.Region?)? { regions.current }

    public static func withRegion<Result>(_ region: (() -> InteractionContentAnchor.Region?)?, perform action: () throws -> Result) rethrows -> Result {
        try regions.withSource(region, perform: action)
    }

    private static let handoff = ModalMorphHandoff<LoomPixelImage, AnyObject>()

    public static func withSource<Result>(_ source: (() -> AnyObject?)?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(source, perform: action)
    }

    public static func withSource<Result>(host: AnyObject?, perform action: () throws -> Result) rethrows -> Result {
        try sources.withSource(host: host as? LoomHost, perform: action)
    }

    public static func register(image: LoomPixelImage, screenRect: CGRect) {
        let registration = handoff.register(image: image, screenRect: screenRect, at: Date.timeIntervalSinceReferenceDate)
        DispatchQueue.main.asyncAfter(deadline: .now() + ModalMorphSource.snapshotExpiry) {
            handoff.expire(registration)
        }
    }

    public static func clear() {
        handoff.clear()
    }

    public static var hasSnapshot: Bool { handoff.hasSnapshot }

    public static func consumeSnapshot() -> Snapshot? {
        handoff.consumeSnapshot(at: Date.timeIntervalSinceReferenceDate).map { Snapshot(image: $0.image, screenRect: $0.screenRect) }
    }

    public static func registerOwner(_ host: LoomHost) {
        handoff.registerOwner(acceptsOwner(host) ? host : nil, at: Date.timeIntervalSinceReferenceDate)
    }

    public static func clearOwner(_ host: LoomHost) {
        handoff.clearOwner(host)
    }

    static func takeOwner() -> AnyObject? {
        handoff.consumeOwner(at: Date.timeIntervalSinceReferenceDate) { ($0 as? LoomHost).flatMap(ownerBounds) }
    }
}

#if LOOM_PORTABLE
extension LoomModalMorphContext {
    static func defaultAcceptsOwner(_ host: LoomHost) -> Bool {
        host is LoomInteractionAnchorHost
    }

    static func ownerBounds(_ host: LoomHost) -> CGRect? {
        guard let source = host as? LoomInteractionAnchorHost, source.isAttachedToWindow,
              let frame = source.screenFrame(for: host.bounds), InteractionContentAnchor.isValid(frame) else { return nil }
        return host.bounds
    }
}
#endif
