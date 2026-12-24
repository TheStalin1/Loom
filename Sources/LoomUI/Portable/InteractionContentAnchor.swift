import Foundation
import LoomCore

extension InteractionContentAnchor {
    static func isValid(_ rect: CGRect) -> Bool {
        !rect.isEmpty && rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite
    }
}

public protocol InteractionContentViewProtocol: AnyObject {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> LoomInteractionNativeView?
    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor?
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable)
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: LoomInteractionNativeView)
}

public extension InteractionContentViewProtocol {
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> LoomInteractionNativeView? { nil }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: LoomInteractionNativeView) {}

    func contentInteractionAnchor(for stableId: AnyHashable, animateIn: Bool) -> InteractionContentAnchor? {
        contentInteractionView(for: stableId, animateIn: animateIn).map(InteractionContentAnchor.init(view:))
    }
}

public protocol LoomInteractionAnchorHost: LoomHost {
    var isAttachedToWindow: Bool { get }
    func screenFrame(for rect: CGRect) -> CGRect?
    func localFrame(for screenRect: CGRect) -> CGRect?
    func snapshot(in rect: CGRect) -> LoomPixelImage?
}

#if LOOM_PORTABLE
public typealias LoomInteractionNativeView = LoomHost

public struct InteractionContentAnchor {
    public struct Region {
        public let view: LoomHost
        public let rect: CGRect

        public init(view: LoomHost, rect: CGRect) {
            self.view = view
            self.rect = rect
        }

        public init(host: LoomHost, rect: CGRect) { self.init(view: host, rect: rect) }
    }

    public struct Resolved {
        public let screenFrame: CGRect
        fileprivate let source: LoomInteractionAnchorHost
        fileprivate let rect: CGRect

        public func frame(in target: LoomHost) -> CGRect? {
            guard let host = target as? LoomInteractionAnchorHost, host.isAttachedToWindow,
                  let frame = host.localFrame(for: screenFrame),
                  InteractionContentAnchor.isValid(frame) else { return nil }
            return frame
        }

        public func snapshotImage() -> LoomPixelImage? { source.snapshot(in: rect) }
    }

    private let source: () -> (view: LoomHost, rect: CGRect?)?

    public init(view: LoomHost) {
        source = { [weak view] in view.map { ($0, nil) } }
    }

    public init(host: LoomHost) { self.init(view: host) }

    public func child(_ index: Int) -> InteractionContentAnchor? {
        source().flatMap { Self.child(index, in: $0.view.childHosts) }.map(Self.init(view:))
    }

    public init(region: @escaping () -> Region?) {
        source = { region().map { ($0.view, $0.rect) } }
    }

    public var isAttached: Bool { (source()?.view as? LoomInteractionAnchorHost)?.isAttachedToWindow == true }

    public func resolve() -> Resolved? {
        guard let value = source(), let host = value.view as? LoomInteractionAnchorHost, host.isAttachedToWindow else { return nil }
        let rect = value.rect ?? host.bounds
        guard Self.isValid(rect), let screenFrame = host.screenFrame(for: rect), Self.isValid(screenFrame) else { return nil }
        return Resolved(screenFrame: screenFrame, source: host, rect: rect)
    }
}
#endif
