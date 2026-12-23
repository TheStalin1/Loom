import Foundation
import LoomCore
@_exported import struct LoomCore.LoomMenuEntry
@_exported import struct LoomCore.LoomMenuMotion
@_exported import enum LoomCore.LoomMenuNavigation

public protocol LoomMenuPresenting: AnyObject {
    var menuFrame: CGRect? { get }
    func update(source: AnyObject, entries: [LoomMenuEntry])
    func invokeKeyEquivalent(_ key: String)
    func close()
}

#if LOOM_PORTABLE
public typealias LoomMenuPresenter = LoomMenuPresenting
public typealias LoomContextMenuImage = LoomMenuIcon
#endif

protocol LoomMenuIconSource {
    var menuIconSize: CGSize { get }
    var menuIconPixels: LoomPixelImage? { get }
}

#if LOOM_PORTABLE
private struct LoomMenuPixelIcon: LoomMenuIconSource {
    let menuIconPixels: LoomPixelImage?
    let menuIconSize: CGSize
}
#endif

public struct LoomMenuIcon {
    let source: any LoomMenuIconSource

    public var size: CGSize { source.menuIconSize }
    public var pixels: LoomPixelImage? { source.menuIconPixels }

    public init(_ pixels: LoomPixelImage, size: CGSize) {
        source = Self.pixelSource(pixels, size: size)
    }

    init(host: any LoomMenuIconSource) {
        source = host
    }

    #if LOOM_PORTABLE
    static func pixelSource(_ pixels: LoomPixelImage, size: CGSize) -> any LoomMenuIconSource {
        LoomMenuPixelIcon(menuIconPixels: pixels, menuIconSize: size)
    }

    init(legacy image: LoomMenuIcon) { self = image }
    var legacyImage: LoomMenuIcon? { self }
    #endif
}


public protocol ContextMenuSource: AnyObject {
    var presentationPalette: AnyObject { get }
    var items: [ContextMenuItem] { get set }
    var parentItem: ContextMenuItem? { get }
    func refresh()
}

open class ContextMenuItem: NSObject {
    public static var disposeContextObject: ((Any) -> Void)?

    public enum State { case on, off }

    public private(set) var entry: LoomMenuEntry
    public var title: String {
        get { entry.title }
        set { entry.title = newValue; redraw() }
    }
    public var isEnabled: Bool {
        get { entry.enabled }
        set { entry.enabled = newValue; redraw() }
    }
    public var isSeparatorItem: Bool { entry.separator }
    public static func separator() -> ContextMenuItem {
        let item = ContextMenuItem("")
        item.entry.separator = true
        item.entry.data = .record(["separator": .bool(true)])
        return item
    }
    public var isHidden = false { didSet { redraw() } }
    public var menuItemIcon: LoomMenuIcon? { didSet { redraw() } }
    public var image: LoomContextMenuImage? {
        get { menuItemIcon?.legacyImage }
        set { menuItemIcon = newValue.map { LoomMenuIcon(legacy: $0) } }
    }
    public var state: State { didSet { redraw() } }
    public var keyEquivalent = "" { didSet { redraw() } }
    public var keyEquivalentModifierMask: LoomModifierFlags = .command { didSet { redraw() } }
    public var childMenu: ContextMenuSource?

    public weak var owningMenu: ContextMenuSource? {
        didSet { if owningMenu !== oldValue, owningMenu != nil { didAttachToMenu() } }
    }

    open func didAttachToMenu() {}

    open override func isEqual(_ object: Any?) -> Bool {
        guard let item = object as? ContextMenuItem else { return false }
        return LoomMenuVisibilityPolicy.equal(item.title, item.state, to: title, state)
    }

    public typealias KeyEquiavalent = LoomContextMenuKeyEquivalent

    open var rowFields: [String: Any] { [:] }

    open func rowEvent(_ name: String, value: Any?) -> Bool { false }

    public var handler: (() -> Void)?
    public var hover: (() -> Void)?
    public var contextObject: Any?

    #if !LOOM_PORTABLE
    public var customImage: LoomViewSlot?
    #endif
    public var itemImage: String? { didSet { redraw() } }
    public var menuItemTemplateIcon: LoomMenuIcon? { didSet { redraw() } }
    public var templateImage: LoomContextMenuImage? {
        get { menuItemTemplateIcon?.legacyImage }
        set { menuItemTemplateIcon = newValue.map { LoomMenuIcon(legacy: $0) } }
    }

    public var destructive: Bool { didSet { redraw() } }

    public func redraw() { owningMenu?.refresh() }

    public var menuItemStateOnIcon: LoomMenuIcon? { didSet { redraw() } }
    public var stateOnImage: LoomContextMenuImage? {
        get { menuItemStateOnIcon?.legacyImage }
        set { menuItemStateOnIcon = newValue.map { LoomMenuIcon(legacy: $0) } }
    }

    public var menuItemLockIcon: LoomMenuIcon? { didSet { redraw() } }
    public var lockImage: LoomContextMenuImage? {
        get { menuItemLockIcon?.legacyImage }
        set { menuItemLockIcon = newValue.map { LoomMenuIcon(legacy: $0) } }
    }

    public let keyEquivalentValue: KeyEquiavalent
    public let titleSpans: Value?
    public let overrideWidth: CGFloat?
    public let removeTail: Bool
    public let locked: Bool

    public init(_ title: String, handler: (() -> Void)? = nil, hover: (() -> Void)? = nil, image: LoomContextMenuImage? = nil, state: State? = nil, destructive: Bool = false, itemImage: String? = nil, keyEquivalent: KeyEquiavalent = .none, removeTail: Bool = true, overrideWidth: CGFloat? = nil, titleSpans: Value? = nil, locked: Bool = false) {
        self.handler = handler
        self.hover = hover
        self.destructive = destructive
        self.itemImage = itemImage
        self.removeTail = removeTail
        self.overrideWidth = overrideWidth
        self.keyEquivalentValue = keyEquivalent
        self.titleSpans = titleSpans
        self.locked = locked
        let truncated = LoomMenuVisibilityPolicy.title(title, removeTail: removeTail)
        self.entry = LoomMenuEntry(title: truncated)
        self.menuItemIcon = image.map { LoomMenuIcon(legacy: $0) }
        self.state = state ?? .off
        super.init()
    }

    deinit {
        if let contextObject { Self.disposeContextObject?(contextObject) }
    }
}
