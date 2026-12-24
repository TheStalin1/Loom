import Foundation
import LoomCore

public struct LoomDocumentChrome {
    public var document: Document
    public var state: [String: Value]
    public var context: LoomUIContext
    public var images: [String: LoomPixelImage]
    public var footerView: LoomInteractionNativeView?

    public init(document: Document, state: [String: Value], context: LoomUIContext, images: [String: LoomPixelImage] = [:], footerView: LoomInteractionNativeView? = nil) {
        self.document = document
        self.state = state
        self.context = context
        self.images = images
        self.footerView = footerView
    }
}

public protocol LoomDocumentPresentationHost {
    associatedtype DocumentView: AnyObject

    @discardableResult func presentModal(_ document: DocumentView) throws -> Bool
    @discardableResult func dismissModal(_ document: DocumentView) -> Bool
}

#if LOOM_PORTABLE
public enum LoomDocumentModal {
    public typealias Chrome = LoomDocumentChrome
}

public final class LoomPresentationHost: LoomInteractionAnchorHost, LoomDocumentPresentationHost {
    public var followsElementFrame = false
    public var frame: CGRect
    public var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    public var isHidden = false
    public var isAttachedToWindow: Bool { parent?.isAttachedToWindow ?? (screenOrigin != nil) }
    public var childHosts: [LoomHost] { presented.map(\.containerHost) }
    public private(set) var presented: [LoomDocumentModalView] = []
    public var capture: ((CGRect) -> LoomPixelImage?)?
    private weak var parent: LoomPresentationHost?
    private var screenOrigin: CGPoint?

    public init(frame: CGRect) { self.frame = frame }

    public func attachToWindow(screenOrigin: CGPoint) {
        removeFromSuperview()
        self.screenOrigin = screenOrigin
    }

    @discardableResult
    public func presentModal(_ document: LoomDocumentModalView) -> Bool {
        let host = document.containerHost
        guard isAttachedToWindow, host !== self, !containsAncestor(host), !presented.contains(where: { $0 === document }) else { return false }
        host.removeFromSuperview()
        host.parent = self
        presented.append(document)
        document.layout()
        return true
    }

    @discardableResult
    public func dismissModal(_ document: LoomDocumentModalView) -> Bool {
        guard let index = presented.firstIndex(where: { $0 === document }) else { return false }
        presented.remove(at: index)
        document.containerHost.parent = nil
        return true
    }

    public func removeFromSuperview() {
        if let parent, let document = parent.presented.first(where: { $0.containerHost === self }) {
            parent.dismissModal(document)
        }
        screenOrigin = nil
    }

    public func screenFrame(for rect: CGRect) -> CGRect? {
        if let parent {
            return parent.screenFrame(for: rect.offsetBy(dx: frame.minX, dy: frame.minY))
        }
        return screenOrigin.map { rect.offsetBy(dx: $0.x, dy: $0.y) }
    }

    public func localFrame(for screenRect: CGRect) -> CGRect? {
        screenFrame(for: bounds).map { screenRect.offsetBy(dx: -$0.minX, dy: -$0.minY) }
    }

    public func snapshot(in rect: CGRect) -> LoomPixelImage? {
        guard screenFrame(for: rect) != nil else { return nil }
        return capture?(rect)
    }

    private func containsAncestor(_ host: LoomPresentationHost) -> Bool {
        self === host || parent?.containsAncestor(host) == true
    }
}

public final class LoomDocumentModalView {
    public final class HostedControl {
        public let view: LoomHost

        public init(view: LoomHost) { self.view = view }
    }

    public let containerHost: LoomPresentationHost
    public let session: LoomLayoutSession
    public var isOverlay = false
    public var redirectsMouse = false
    public var isMorphing = false

    public init(frame: CGRect, chrome: LoomDocumentModal.Chrome, measurer: TextMeasurer) {
        containerHost = LoomPresentationHost(frame: frame)
        session = LoomLayoutSession(document: chrome.document, state: chrome.state, measurer: measurer,
                                    environment: chrome.context.makeEnvironment(), libraries: chrome.context.libraries, imageSizes: { chrome.images[$0]?.pixelSize })
    }

    public func layout() { _ = session.layout(in: containerHost.bounds.size) }
}
#endif
