import Foundation
import LoomCore
import LoomGeometry

public enum LoomMenuLayout {
    public static let minWidth: CGFloat = LoomMenuRuntimePlan.minWidth
    public static let clickMaxHeight: CGFloat = LoomMenuRuntimePlan.clickMaxHeight
    public static let hoverMaxHeight: CGFloat = LoomMenuRuntimePlan.hoverMaxHeight

    public static func naturalSize(_ view: LoomView) -> CGSize {
        view.updateNow()
        return view.layoutEngine.size(view.runtime.root, CGSize(width: CGFloat.infinity, height: CGFloat.infinity))
    }

    public static func measure(_ view: LoomView, maxHeight: CGFloat, screenHeight: CGFloat, entries: [LoomMenuEntry] = []) -> CGSize {
        let natural = naturalSize(view)
        let sizing = LoomMenuSizing(natural: natural, minWidth: minWidth, maxHeight: maxHeight, screenHeight: screenHeight, entries: entries)
        if let scrolls = view.runtime.value(of: "scrolls"), LoomMenuRuntimePlan.shouldToggleScrolls(current: scrolls.isTruthy, next: sizing.scrolls) {
            view.runtime.set("scrolls", .bool(sizing.scrolls))
        }
        let size = sizing.size
        view.frame = CGRect(origin: .zero, size: size)
        view.updateNow()
        return size
    }
}

public final class LoomMenuPresenter: LoomMenuPresenting {
    public enum AppearMode {
        case click
        case hover

        public var maxHeight: CGFloat {
            LoomMenuRuntimePlan.maxHeight(isClick: self == .click)
        }
    }

    public struct Style {
        public var backdrop: LoomMenuPanel.Backdrop
        public var dark, rim, consumeOutsideClick, keyboardSubmenus: Bool
        public var fill: CGColor
        public var cornerRadius: CGFloat
        public init(backdrop: LoomMenuPanel.Backdrop, dark: Bool, fill: CGColor, cornerRadius: CGFloat = LoomMenuPanel.cornerRadius, rim: Bool = true, consumeOutsideClick: Bool = false, keyboardSubmenus: Bool = false) {
            self.backdrop = backdrop
            self.dark = dark
            self.fill = fill
            self.cornerRadius = cornerRadius
            self.rim = rim
            self.consumeOutsideClick = consumeOutsideClick
            self.keyboardSubmenus = keyboardSubmenus
        }
    }

    final class Level {
        var entries: [LoomMenuEntry]
        let window: LoomMenuWindow
        let surface: LoomMenuSurface
        let content: LoomView
        let parentRow: Int?
        var source: AnyObject?
        var loading: LoomMenuSubtree.SubmenuLoad?
        var selected: Int?
        var hovered: Int?
        var submenuTimer: Timer?
        var hoverArmed: Int?
        var hoverTimer: Timer?

        init(entries: [LoomMenuEntry], window: LoomMenuWindow, surface: LoomMenuSurface, content: LoomView, parentRow: Int?) {
            self.entries = entries
            self.window = window
            self.surface = surface
            self.content = content
            self.parentRow = parentRow
        }

        var frame: CGRect {
            get { window.convertToScreen(surface.frame) }
            set { surface.frame = window.convertFromScreen(newValue) }
        }

        func contains(_ screenPoint: CGPoint) -> Bool { surface.contains(screenPoint) }
    }

    public struct TopPanel {
        public let view: LoomHost
        public var size: CGSize
        public var extra: CGFloat
        public var alignsToOuterFrame = false
        public var appear: ((CGPoint) -> Void)?
        public var shown: ((CGFloat) -> Void)?

        public init(view: LoomHost, size: CGSize? = nil, extra: CGFloat = 0, appear: ((CGPoint) -> Void)? = nil, shown: ((CGFloat) -> Void)? = nil) {
            self.view = view
            self.size = size ?? view.frame.size
            self.extra = extra
            self.appear = appear
            self.shown = shown
        }
    }

    public static let topPanelOverlap = LoomMenuPlacement.topPanelOverlap
    public static let topPanelDrop = LoomMenuPlacement.topPanelDrop
    public static let submenuDelay: Double = LoomMenuSubtree.openDelay
    public static let submenuCancelDelay: Double = LoomMenuSubtree.closeDelay
    public static let searchReset: Double = LoomMenuRuntimePlan.searchReset
    public static let hoverDelay: Double = LoomMenuRuntimePlan.hoverDelay

    public let style: Style
    public let appearMode: AppearMode
    public var name: String?
    public var maxHeight: CGFloat
    public var betterInside = false
    public var bottomAnchor = false
    public var anchorRect: CGRect?
    public var blocksParentInput = false
    public var usesWindowKeyboardRouting = false
    public var onPick: (([Int]) -> Void)?
    public var onHover: (([Int], LoomMenuEntry) -> Void)?
    public var onClose: (() -> Void)?
    public var onShow: (() -> Void)?
    public var onLevel: ((LoomView, AnyObject?) -> Void)?
    public var onLoadMore: ((AnyObject?) -> Void)?
    public var onEvent: ((String, [Value]) -> Bool)?
    public var shouldPick: (([Int], LoomMenuEntry) -> Bool)?
    public var rootSource: AnyObject?
    public var announceAccessibility: ((LoomView) -> Void)?
    public weak var morphOwner: LoomHost?
    public var topPanel: TopPanel?
    public var topPanelWindow: LoomMenuWindow? { topPanelShown ? host : nil }
    public weak var sidePanelWindow: LoomHostWindow?

    private let entries: [LoomMenuEntry]
    private let makeContent: (Value) -> LoomView
    private(set) var levels: [Level] = []
    private var host: LoomMenuWindow?
    private var topPanelShown = false
    private weak var parentWindow: LoomHostWindow?
    private weak var parentView: LoomHost?
    private var monitor: LoomEventMonitor?
    private var openingPress: LoomOpeningPress?
    private var tick: Timer?
    private var interacted = false
    private var keyboardRevision = 0
    private var keyboard: LoomMenuKeyboard
    private var queryTimer: Timer?
    private var entriesRevision = 0
    private var hoverCloseTimer: Timer?
    public private(set) var isClosed = false
    public private(set) var pickedRow: (entry: LoomMenuEntry, content: LoomView, rect: CGRect)?

    private static var shown: [Weak] = []

    private struct Weak {
        weak var presenter: LoomMenuPresenter?
    }

    public init(entries: [LoomMenuEntry], style: Style, appearMode: AppearMode = .click, maxHeight: CGFloat? = nil, makeContent: @escaping (Value) -> LoomView) {
        self.entries = LoomMenuEntry.purify(entries)
        self.style = style
        self.keyboard = LoomMenuKeyboard(submenus: style.keyboardSubmenus)
        self.appearMode = appearMode
        self.maxHeight = maxHeight ?? appearMode.maxHeight
        self.makeContent = makeContent
    }

    deinit {
        teardown()
    }

    public static var isShown: Bool {
        isShown(excluding: [])
    }

    public static func isShown(excluding names: [String]) -> Bool {
        LoomMenuVisibilityPolicy.isShown(shown, excluding: names) { item in
            item.presenter.map { ($0.isClosed, $0.name) }
        }
    }

    public static func closeAll() {
        for item in shown { item.presenter?.close() }
        shown.removeAll { $0.presenter == nil || $0.presenter?.isClosed == true }
    }

    #if DEBUG
    public var liveDocument: AnyObject?

    public func reloadDocument(_ document: Document, context: LoomUIContext) {
        for (index, level) in levels.enumerated() {
            level.content.reload(context: context, document: document)
            guard let screen = level.window.menuScreen ?? parentWindow?.menuScreen else { continue }
            let size = LoomMenuLayout.measure(level.content, maxHeight: maxHeight, screenHeight: screen.visibleFrame.height, entries: level.entries)
            let frame = LoomMenuPlacement.resizedFrame(level.frame, content: size)
            level.frame = adjust(frame, parent: index == 0 ? nil : levels[index - 1])
            level.content.postLayoutChange()
        }
        if let topPanel, let frame = levels.first?.frame {
            layoutTopPanel(topPanel, menu: frame)
        }
        fitHost()
    }
    #endif

    public var menuFrame: CGRect? { levels.first?.frame }

    public var windows: [LoomMenuWindow] { host.map { [$0] } ?? [] }

    private static var keepOpen = LoomMenuKeepOpenToken<LoomMenuPresenter>()

    public static func keepOpenOnNextMouseUp(for view: LoomHost? = nil) {
        keepOpen.arm(from: shown.compactMap(\.presenter)) { presenter in
            guard !presenter.isClosed else { return false }
            guard let view else { return true }
            return presenter.topPanel.map { view.isInside($0.view) } ?? false
        }
    }

    private func consumeKeepOpen() -> Bool {
        LoomMenuPresenter.keepOpen.consume(for: self)
    }

    public static func topPanelFrame(menu rect: CGRect, size: CGSize, extra: CGFloat, alignsToOuterFrame: Bool = false) -> CGRect {
        LoomMenuPlacement.topPanelFrame(menu: rect, size: size, extra: extra, alignsToOuterFrame: alignsToOuterFrame)
    }

    public func show(event: LoomInputEvent, from view: LoomHost) {
        LoomView.releaseActivePointerLock()
        guard !entries.isEmpty, let window = event.eventWindow ?? view.owningWindow, let screen = window.menuScreen ?? .main else { return }
        LoomMenuWindow.finishDismissals(over: window)
        if appearMode == .click, let press = LoomOpeningPress.current(in: window, event: event) {
            openingPress = press
            press.onRelease = { [weak self] point, dragged in
                self?.releaseOpeningPress(at: point, dragged: dragged)
            }
            press.protect()
        }
        LoomMenuPresenter.shown.removeAll { $0.presenter == nil || $0.presenter?.isClosed == true }
        LoomMenuPresenter.shown.append(Weak(presenter: self))
        parentWindow = window
        parentView = view
        if let morphOwner { LoomModalMorphContext.registerOwner(morphOwner) }
        let level = makeLevel(entries, screen: screen, parentRow: nil, source: rootSource)
        let size = level.surface.frame.size
        let trigger = window.convertPoint(toScreen: event.locationInWindow)
        let cursor: CGPoint
        switch event.eventKind {
        case .primaryDown, .primaryUp, .secondaryDown, .secondaryUp, .otherDown, .otherUp:
            cursor = event.eventNumber == 0 ? trigger : LoomMenuScreen.pointer
        default:
            cursor = trigger
        }
        let buttonFrame = appearMode == .hover ? view.screenFrame : nil
        let proposed = LoomMenuPlacement.rootFrame(trigger: trigger, button: buttonFrame, size: size,
                                                   bottomAnchor: bottomAnchor, rtl: LoomView.interfaceRightToLeft)
        let rect = adjust(proposed, parent: nil)
        levels.append(level)
        level.frame = rect
        fitHost()
        level.window.show(asMain: level.surface.panel.backdrop == .glass)
        let anchor = LoomMenuPlacement.anchor(rect: rect, cursor: cursor, button: anchorRect ?? buttonFrame)
        switch appearMode {
        case .click:
            level.surface.panel.animateShow(anchor: anchor)
        case .hover where LoomMenuPanel.motion?.show != nil:
            level.surface.panel.animateShow(anchor: anchor)
        case .hover:
            level.surface.fadeIn()
        }
        if let announceAccessibility {
            announceAccessibility(level.content)
        } else {
            level.content.postLayoutChange()
        }
        if let topPanel { presentTopPanel(topPanel, menu: rect, over: level, cursor: cursor) }
        install()
        onShow?()
    }

    private func presentTopPanel(_ panel: TopPanel, menu rect: CGRect, over level: Level, cursor: CGPoint) {
        let frame = placedTopPanelFrame(menu: rect, panel: panel)
        let window = level.window
        window.addTopPanel(panel.view, frame: frame, inset: panel.extra, below: level.surface)
        topPanelShown = true
        fitHost()
        panel.shown?(level.surface.panel.bounds.height)
        if let appear = panel.appear {
            appear(panel.view.point(fromScreen: cursor))
        } else {
            window.showTopPanel(menu: rect, frame: frame, cursor: cursor)
        }
    }

    private func layoutTopPanel(_ panel: TopPanel, menu: CGRect) {
        if topPanelShown { host?.moveTopPanel(to: placedTopPanelFrame(menu: menu, panel: panel)) }
    }

    private func fitHost() { host?.fit() }

    private func makeHost() -> LoomMenuWindow {
        let window = LoomMenuWindow(over: parentWindow, dark: style.dark)
        host = window
        return window
    }

    private func makeLevel(_ entries: [LoomMenuEntry], screen: LoomMenuScreen, parentRow: Int?, source: AnyObject?) -> Level {
        let content = makeContent(.list(entries.map { $0.data }))
        content.backgroundToken = "clear"
        let size = LoomMenuLayout.measure(content, maxHeight: maxHeight, screenHeight: screen.visibleFrame.height, entries: entries)
        let surface = LoomMenuSurface(content: content, style: (style.backdrop, style.dark, style.fill, style.cornerRadius, style.rim), size: size, scale: screen.scale)
        let panel = surface.panel
        let window = host ?? makeHost()
        window.add(surface)
        let level = Level(entries: entries, window: window, surface: surface, content: content, parentRow: parentRow)
        level.source = source
        panel.moved = { [weak self, weak level] event in
            guard let self, let level, self.levels.last(where: { $0.contains(LoomMenuScreen.pointer) }) === level else { return }
            level.content.mouseMoved(with: event)
            self.pointerMoved(in: level)
        }
        panel.exited = { [weak self, weak level] event in
            guard let self, let level else { return }
            level.content.mouseExited(with: event)
            self.pointerExited(level)
        }
        content.onEmit = { [weak self, weak level] name, args in
            guard let self, let level else { return }
            if name == "menuLoadMore" {
                self.onLoadMore?(level.source)
                return
            }
            if name != "menuPick" {
                if self.onEvent?(name, args) == true { self.closeAll() }
                return
            }
            guard let index = args.first?.asInt else { return }
            self.activate(level, row: index, byMouse: true)
        }
        onLevel?(content, source)
        return level
    }

    public func update(source: AnyObject, entries: [LoomMenuEntry]) {
        guard !isClosed else { return }
        let entries = LoomMenuEntry.purify(entries)
        for (index, level) in levels.enumerated() where level.source === source {
            let plan = LoomMenuSubtree.update(entries: entries, previous: level.entries, index: index,
                childRow: levels.dropFirst(index + 1).first?.parentRow, selected: level.selected, hovered: level.hovered)
            if let start = plan.dismissFrom {
                dismiss(from: start)
                if start == index { return }
            }
            entriesRevision &+= 1
            for affected in levels.dropFirst(index) where affected.hoverTimer != nil { arm(affected, nil) }
            level.entries = entries
            if plan.clearSelection { select(level, nil) }
            if plan.clearHover { hover(level, nil) }
            level.content.runtime.set("items", .list(entries.map { $0.data }))
            resize(level, at: index)
            if let row = plan.gainedSelected, level.selected == row {
                presentSubmenu(from: level, row: row)
            } else if let row = plan.gainedHovered, level.submenuTimer == nil {
                level.submenuTimer = Timer.scheduledTimer(withTimeInterval: LoomMenuPresenter.submenuDelay, repeats: false) { [weak self, weak level] _ in
                    guard let self, let level, !self.isClosed, self.row(in: level, at: LoomMenuScreen.pointer) == row else { return }
                    self.presentSubmenu(from: level, row: row)
                }
            }
        }
    }

    @discardableResult
    public func updateSubmenu(source: AnyObject, entries: [LoomMenuEntry]) -> Bool {
        guard !isClosed else { return false }
        let entries = LoomMenuEntry.purify(entries)
        guard !entries.isEmpty else { return false }
        var found = false
        for level in levels where LoomMenuSubtree.replaceSubmenu(&level.entries, source: source, with: entries) {
            found = true
        }
        return found
    }

    private func resize(_ level: Level, at index: Int) {
        guard let screen = level.window.menuScreen ?? parentWindow?.menuScreen else { return }
        let size = LoomMenuLayout.measure(level.content, maxHeight: maxHeight, screenHeight: screen.visibleFrame.height, entries: level.entries)
        let old = level.frame
        var frame = LoomMenuPlacement.resizedFrame(old, content: size)
        frame = index == 0 ? keepInside(frame) : adjust(frame, parent: levels[index - 1])
        guard frame != old else { return }
        level.frame = frame
        if index == 0, let topPanel, topPanelShown {
            layoutTopPanel(topPanel, menu: frame)
        }
        fitHost()
        if index == 0 { topPanel?.shown?(level.surface.panel.bounds.height) }
    }

    private var visibleBounds: CGRect? {
        guard let owner = parentWindow, let screen = owner.menuScreen else { return nil }
        return LoomMenuVisibilityPolicy.visibleBounds(betterInside: betterInside, isFullScreen: owner.fillsScreen,
                                                      ownerFrame: owner.frame, screenVisibleFrame: screen.visibleFrame)
    }

    private func keepInside(_ rect: CGRect) -> CGRect {
        guard let visible = visibleBounds else { return rect }
        return LoomMenuPlacement.constrained(rect, to: visible, topPanel: false)
    }

    private func placedTopPanelFrame(menu rect: CGRect, panel: TopPanel) -> CGRect {
        let frame = LoomMenuPresenter.topPanelFrame(menu: rect, size: panel.size, extra: panel.extra, alignsToOuterFrame: panel.alignsToOuterFrame)
        guard let visible = visibleBounds else { return frame }
        return LoomMenuPlacement.constrained(frame, to: visible, topPanel: true)
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = LoomMenuMonitor(over: parentWindow, crossings: blocksParentInput, owns: { [weak self] window in
            self?.windows.contains { $0 === window } == true
        }, handle: { [weak self] event in
            guard let self, !self.isClosed else { return event }
            return self.handle(event)
        }, closeAll: { [weak self] in self?.closeAll() }, close: { [weak self] in self?.close() })
        let tick = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            guard let self else { return }
            if self.parentView?.owningWindow == nil { self.close() }
        }
        RunLoop.main.add(tick, forMode: .common)
        self.tick = tick
    }

    func handle(_ event: LoomInputEvent) -> LoomInputEvent? {
        if openingPress?.consume(event) == true { return nil }
        let routedEvent = host.map { $0.route(event) } ?? event
        let eventWindow = routedEvent?.eventWindow
        let inMenu = eventWindow != nil && eventWindow === host
        let isSidePanel = sidePanelWindow != nil && eventWindow === sidePanelWindow
        let isParentEvent = parentWindow != nil && eventWindow === parentWindow
        let expandedWindow = topPanelWindow != nil ? topPanel?.view.owningWindow : nil
        let hasExpandedTopPanel = expandedWindow != nil && expandedWindow !== topPanelWindow
        let kind = LoomMenuEventPolicy.EventKind(routedEvent ?? event)
        let context = LoomMenuEventPolicy.Context(
            appearMode: appearMode == .click ? .click : .hover,
            consumeOutsideClick: style.consumeOutsideClick,
            blocksParentInput: blocksParentInput,
            usesWindowKeyboardRouting: usesWindowKeyboardRouting,
            inMenu: inMenu,
            isSidePanel: isSidePanel,
            isParentEvent: isParentEvent,
            hasRoutedEvent: routedEvent != nil,
            hasExpandedTopPanel: hasExpandedTopPanel,
            inExpandedTopPanel: hasExpandedTopPanel && eventWindow === expandedWindow,
            isTopPanel: kind == .leftMouseUp && routedEvent.map { host?.isTopPanel($0, view: topPanel?.view) == true } == true
        )
        switch LoomMenuEventPolicy.route(kind, context: context, interacted: &interacted, consumeKeepOpen: consumeKeepOpen) {
        case .passThrough:
            return routedEvent
        case .swallow:
            return nil
        case let .handleKeyDown(swallowIfUnhandled):
            return handleKeyDown(event) || swallowIfUnhandled ? nil : event
        case .consumeOutsideDrag:
            LoomMenuMonitor.followPress(event) { sameButton, drag, up in
                let decision = LoomMenuEventPolicy.outsideClickMonitor(sameButton: sameButton, isDrag: drag, isUp: up)
                return (decision.swallows, decision.removesMonitor)
            }
            closeAll()
            return nil
        case let .closeAll(swallow):
            closeAll()
            return swallow ? nil : routedEvent
        case .closeAllAsync:
            DispatchQueue.main.async { [weak self] in self?.closeAll() }
            return routedEvent
        case let .closeUnanimated(swallow):
            close(animated: false)
            return swallow ? nil : routedEvent
        case let .checkHover(swallow):
            checkHover()
            return swallow ? nil : routedEvent
        }
    }

    private var active: Level? { levels.last }

    private func releaseOpeningPress(at point: CGPoint, dragged: Bool) {
        openingPress = nil
        guard !isClosed else { return }
        interacted = true
        guard let (level, row) = LoomMenuPointer.openingPressTarget(dragged: dragged, levels: levels, contains: {
            $0.content.bounds.contains($0.content.point(fromScreen: point))
        }, row: { self.row(in: $0, at: point) }) else { return }
        activate(level, row: row, byMouse: true)
    }

    @discardableResult
    public func handleKeyDown(_ event: LoomInputEvent) -> Bool {
        guard let level = active else { return false }
        if style.keyboardSubmenus {
            keyboardRevision &+= 1
            for open in levels {
                open.submenuTimer?.invalidate()
                arm(open, nil)
            }
        }
        switch keyboard.press(LoomMenuKeyPress(event), entries: level.entries, selected: level.selected, hovered: level.hovered,
                              parentRow: levels.count > 1 ? level.parentRow : nil, rtl: LoomView.interfaceRightToLeft) {
        case .pass:
            return false
        case .consume:
            break
        case .close:
            closeAll()
        case let .back(row):
            dismiss(from: levels.count - 1)
            if let parent = active, parent.entries.indices.contains(row) { select(parent, row) }
        case let .activate(row):
            select(level, row)
            activate(level, row: row, byMouse: false)
        case let .shortcut(key):
            invokeKeyEquivalent(key)
        case let .search(row):
            queryTimer?.invalidate()
            queryTimer = Timer.scheduledTimer(withTimeInterval: LoomMenuPresenter.searchReset, repeats: false) { [weak self] _ in self?.keyboard.endSearch() }
            if let row { select(level, row) }
        case let .select(row):
            select(level, row)
        }
        return true
    }

    public func invokeKeyEquivalent(_ key: String) {
        guard let level = active, let row = LoomMenuNavigation.keyEquivalent(level.entries, key: key) else { return }
        let revision = entriesRevision
        select(level, row)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self, weak level] in
            guard let self, let level, self.active === level, self.entriesRevision == revision else { return }
            self.activate(level, row: row, byMouse: false)
        }
    }

    func select(_ level: Level, _ row: Int?) {
        guard level.selected != row else { return }
        level.selected = row
        level.content.runtime.set("selected", .int(row ?? -1))
        if let row { level.content.reveal(id: "menu.\(row)", animated: true, flash: false) }
    }

    func activate(_ level: Level, row: Int, byMouse: Bool) {
        guard !isClosed, row >= 0, row < level.entries.count else { return }
        let entry = level.entries[row]
        switch LoomMenuSubtree.activation(entry, byMouse: byMouse) {
        case .ignore: return
        case let .submenu(focus):
            presentSubmenu(from: level, row: row, focus: focus)
            return
        case .pick: break
        }
        let path = self.path(level, row: row)
        if let shouldPick, !shouldPick(path, entry) { return }
        arm(level, nil)
        registerMorphSnapshot(level, row: row)
        pickedRow = (entry, level.content, level.content.element(id: "menu.\(row)").map { level.content.rect(of: $0) } ?? .zero)
        onPick?(path)
        pickedRow = nil
        closeAll()
    }

    private func path(_ level: Level, row: Int) -> [Int] {
        guard let index = levels.firstIndex(where: { $0 === level }) else { return [row] }
        return LoomMenuSubtree.path(levels: levels[...index].lazy.map(\.parentRow), row: row)
    }

    func arm(_ level: Level, _ row: Int?) {
        guard let action = LoomMenuSubtree.arm(row, current: level.hoverArmed, entries: level.entries, handlesHover: onHover != nil) else { return }
        level.hoverArmed = row
        level.hoverTimer?.invalidate()
        level.hoverTimer = nil
        guard case let .schedule(row) = action else { return }
        level.hoverTimer = Timer.scheduledTimer(withTimeInterval: LoomMenuPresenter.hoverDelay, repeats: false) { [weak self, weak level] _ in
            guard let self, let level, !self.isClosed, level.hoverArmed == row, self.levels.contains(where: { $0 === level }) else { return }
            level.hoverTimer = nil
            self.onHover?(self.path(level, row: row), level.entries[row])
        }
    }

    private func registerMorphSnapshot(_ level: Level, row: Int) {
        guard let element = level.content.element(id: "menu.\(row)") else { return }
        let rect = level.content.rect(of: element)
        guard rect.width >= 1, rect.height >= 1, let image = LoomModalMorph.controlImage(level.content, rect: rect) else { return }
        LoomModalMorphContext.register(image: image, screenRect: level.content.screenRect(rect))
    }

    static func pointerRows(in content: LoomView, entries: [LoomMenuEntry], at point: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
        LoomMenuPointer.rows(in: content.runtime.root, entries: entries, at: point, includingHighlight: includingHighlight,
                             rect: { content.rect(of: $0) })
    }

    private func pointerRows(in level: Level, at screenPoint: CGPoint, includingHighlight: Bool) -> (hovered: Int?, highlighted: Int?) {
        let point = level.content.point(fromScreen: screenPoint)
        return Self.pointerRows(in: level.content, entries: level.entries, at: point, includingHighlight: includingHighlight)
    }

    private func row(in level: Level, at screenPoint: CGPoint) -> Int? {
        pointerRows(in: level, at: screenPoint, includingHighlight: false).hovered
    }

    private func pointerMoved(in level: Level) {
        hoverCloseTimer?.invalidate()
        hoverCloseTimer = nil
        let mouse = LoomMenuScreen.pointer
        guard let index = levels.firstIndex(where: { $0 === level }) else { return }
        let child = levels.dropFirst(index + 1).first
        let move = LoomMenuSubtree.pointerMove(over: pointerRows(in: level, at: mouse, includingHighlight: true), entries: level.entries,
                                               selected: level.selected, childRow: child?.parentRow)
        hover(level, move.highlighted)
        arm(level, move.highlighted)
        if move.clearsSelection { select(level, nil) }
        if move.leavesSubmenu, let child { scheduleCancel(child) }
        level.submenuTimer?.invalidate()
        level.submenuTimer = nil
        guard let hovered = move.opening else { return }
        level.submenuTimer = Timer.scheduledTimer(withTimeInterval: LoomMenuPresenter.submenuDelay, repeats: false) { [weak self, weak level] _ in
            guard let self, let level, !self.isClosed, self.row(in: level, at: LoomMenuScreen.pointer) == hovered else { return }
            self.presentSubmenu(from: level, row: hovered)
        }
    }

    func hover(_ level: Level, _ row: Int?) {
        guard level.hovered != row else { return }
        level.hovered = row
        level.content.runtime.set("hovered", .int(row ?? -1))
    }

    private func pointerExited(_ level: Level) {
        hover(level, nil)
        arm(level, nil)
        level.submenuTimer?.invalidate()
        level.submenuTimer = nil
        if appearMode == .hover { checkHover() }
    }

    private func scheduleCancel(_ child: Level) {
        let revision = keyboardRevision
        DispatchQueue.main.asyncAfter(deadline: .now() + LoomMenuPresenter.submenuCancelDelay) { [weak self, weak child] in
            guard let self, self.keyboardRevision == revision, let child, let at = self.levels.firstIndex(where: { $0 === child }), at > 0 else { return }
            let mouse = LoomMenuScreen.pointer
            if child.contains(mouse) { return }
            if let parentRow = child.parentRow, self.row(in: self.levels[at - 1], at: mouse) == parentRow { return }
            self.dismiss(from: at)
        }
    }

    private func dismiss(from index: Int) {
        guard let clearSelection = LoomMenuSubtree.dismiss(from: index, count: levels.count,
            parentSelection: levels[index - 1].selected, parentRow: levels[index].parentRow) else { return }
        let removed = levels[index...]
        levels.removeSubrange(index...)
        if clearSelection, let parent = levels.last { select(parent, nil) }
        for level in removed {
            release(level)
            level.surface.dismiss { [weak self] in self?.fitHost() }
        }
    }

    private func release(_ level: Level) {
        level.submenuTimer?.invalidate()
        level.hoverTimer?.invalidate()
        level.hoverTimer = nil
        level.content.onEmit = nil
    }

    private func presentSubmenu(from level: Level, row: Int, focus: LoomMenuSubtree.SubmenuFocus) {
        presentSubmenu(from: level, row: row)
        if focus == .keyboard, let child = levels.last, child.parentRow == row {
            select(child, LoomMenuNavigation.step(child.entries, from: nil, forward: true, wrap: style.keyboardSubmenus))
        }
    }

    func presentSubmenu(from level: Level, row: Int) {
        guard !isClosed, let index = levels.firstIndex(where: { $0 === level }) else { return }
        if index + 1 < levels.count {
            if levels[index + 1].parentRow == row { return }
            dismiss(from: index + 1)
        }
        guard let screen = level.window.menuScreen ?? .main, let element = level.content.element(id: "menu.\(row)") else { return }
        let entry = level.entries[row]
        if entry.submenu.isEmpty {
            guard let load = entry.loadSubmenu, level.loading?.row != row else { return }
            let pending = LoomMenuSubtree.SubmenuLoad(row: row, entry: entry, keyboardRevision: keyboardRevision)
            level.loading = pending
            load { [weak self, weak level] entries in
                let entries = LoomMenuEntry.purify(entries)
                guard let self, let level, !self.isClosed, self.levels.contains(where: { $0 === level }),
                      pending.accept(entries, in: level.entries, loading: &level.loading) else { return }
                level.entries[row].submenu = entries
                level.entries[row].loadSubmenu = nil
                guard let focus = pending.focus(keyboardRevision: self.keyboardRevision,
                                                hovered: self.row(in: level, at: LoomMenuScreen.pointer), selected: level.selected) else { return }
                self.presentSubmenu(from: level, row: row, focus: focus)
            }
            return
        }
        let child = makeLevel(entry.submenu, screen: screen, parentRow: row, source: entry.source)
        select(level, row)
        let itemRect = level.content.rect(of: element)
        let itemScreen = level.content.screenRect(itemRect)
        let itemSize = CGSize(width: itemRect.width, height: itemRect.height)
        let proposed = LoomMenuPlacement.submenuFrame(item: itemScreen, itemSize: itemSize,
                                                      size: child.surface.frame.size, rtl: LoomView.interfaceRightToLeft)
        let rect = adjust(proposed, parent: level)
        levels.append(child)
        child.frame = rect
        fitHost()
        let anchor = LoomMenuPlacement.submenuAnchor(rect: rect, item: itemScreen, panel: child.surface.panel.frame)
        child.surface.panel.animateShow(anchor: anchor, fromScale: LoomMenuPanel.submenuAppearScale)
        child.content.postLayoutChange()
    }

    private func adjust(_ rect: CGRect, parent: Level?) -> CGRect {
        guard let owner = parentWindow, let screen = owner.menuScreen else { return rect }
        let fullScreen = owner.fillsScreen
        let visible = (parent != nil || !betterInside) && !fullScreen ? screen.visibleFrame : owner.frame
        return LoomMenuPlacement.adjusted(rect, visible: visible, fullScreen: fullScreen, parent: parent?.frame, rtl: LoomView.interfaceRightToLeft)
    }

    private func checkHover() {
        guard appearMode == .hover, let frame = parentView?.screenFrame else { return }
        let mouse = LoomMenuScreen.pointer
        let inside = frame.contains(mouse) || levels.contains { $0.contains(mouse) }
        if inside {
            hoverCloseTimer?.invalidate()
            hoverCloseTimer = nil
        } else if hoverCloseTimer == nil {
            hoverCloseTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in self?.closeAll() }
        }
    }

    public func closeAll() {
        LoomMenuPresenter.closeAll()
        close()
    }

    public func close() {
        close(animated: true)
    }

    private func close(animated: Bool) {
        guard !isClosed else { return }
        isClosed = true
        let closing = levels
        levels.removeAll()
        teardown()
        for level in closing { release(level) }
        host?.dismiss(over: parentWindow, animated: animated)
        host = nil
        topPanelShown = false
        onClose?()
        if let owner = morphOwner {
            DispatchQueue.main.async { [weak owner] in
                if let owner { LoomModalMorphContext.clearOwner(owner) }
            }
        }
    }

    private func teardown() {
        openingPress = nil
        monitor?.cancel()
        monitor = nil
        tick?.invalidate()
        tick = nil
        queryTimer?.invalidate()
        queryTimer = nil
        hoverCloseTimer?.invalidate()
        hoverCloseTimer = nil
    }
}

public typealias LoomContextMenuImage = LoomImage

protocol LoomNativeMenuIconSource: LoomMenuIconSource {
    var menuIconNativeImage: LoomImage { get }
}

extension LoomImage: LoomNativeMenuIconSource {
    var menuIconNativeImage: LoomImage { self }
    var menuIconSize: CGSize { size }
    var menuIconPixels: LoomPixelImage? { cgImage }
}

private struct LoomNativeMenuPixelIcon: LoomNativeMenuIconSource {
    let menuIconNativeImage: LoomImage
    let menuIconPixels: LoomPixelImage?
    var menuIconSize: CGSize { menuIconNativeImage.size }

    init(_ pixels: LoomPixelImage, size: CGSize) {
        menuIconNativeImage = LoomImage(pixels, size: size)
        menuIconPixels = pixels
    }
}

extension LoomMenuIcon {
    static func pixelSource(_ pixels: LoomPixelImage, size: CGSize) -> any LoomMenuIconSource {
        LoomNativeMenuPixelIcon(pixels, size: size)
    }

    init(legacy image: LoomImage) {
        self.init(host: image)
    }

    var legacyImage: LoomImage? {
        (source as? any LoomNativeMenuIconSource)?.menuIconNativeImage
    }
}
