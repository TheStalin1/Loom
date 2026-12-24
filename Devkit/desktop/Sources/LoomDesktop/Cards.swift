import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
import LoomLayoutPlans
#if os(Linux) || os(Windows)
import protocol LoomUI.LoomDocumentPresentationHost
#endif

final class Card {
    static let header: CGFloat = 56
    static let inset: CGFloat = 46
    static let footer: CGFloat = 60
    static let gap: CGFloat = 4
    static let margin: CGFloat = 12
    static let reach: CGFloat = 20
    static let patience = 0.2

    private static let floating = LoomLayoutPlan(document: LoomPlans.floating, reusesResults: true)
    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = #"""
    meta background = "clear"
    state modal = false
    state covers = false
    state focuses = false
    state card = nil

    ZStack(alignment: .topLeading) {
        if covers { Media("below").fillWidth().fillHeight().accessibility(role: modal ? "none" : "") }
        if modal { Rect().fill(card.dims ? "#00000099" : "clear").fillWidth().fillHeight().pressOpacity(1).accessibility(role: "none").onTap { emit("close") } }
        ZStack(alignment: .topLeading) {
            Rect().fill("clear").fillWidth().fillHeight().accessibility(role: "none").onTap {}
            if card.header {
                ZStack(alignment: .topLeading) {
                    Rect().fill("clear").fillWidth().fillHeight().accessibility(role: "none").onTap {}
                    if card.edge { Rect().gradient(colors: [card.surface, card.fade], stops: [0.82, 1], angle: 90).fillWidth().fillHeight() }
                    VStack(spacing: 0, alignment: .center) {
                        Text(card.title).font(size: 14, weight: .medium).color(.text).lineLimit(2).textAlign(.center)
                    }.justify(.center).padding(h: 56).fillWidth().fillHeight()
                    if card.closes {
                        ZStack(alignment: .center) {
                            Path("M0 0L11 11M11 0L0 11").frame(width: 11, height: 11).border(.grayIcon, width: 1.6).lineCap("round")
                        }.frame(width: 36, height: 36).cornerRadius(18).hoverColor(.highlight).accessibility("Close").onTap { emit("close") }.margin(leading: 10, top: 10)
                    }
                }.fillWidth().frame(height: 56).zIndex(1)
            }
            Media("content").fillWidth().frame(height: card.room).margin(top: card.top).takesFocus(focuses)
            if card.button != nil {
                Button(card.button) { emit("primary") }.fontSize(14).frame(width: card.width - 40, height: 40).cornerRadius(20)
                    .background(card.destructive ? "red" : "accent").disabled(!card.enabled).margin(leading: 20, top: card.height - 60)
            }
        }.frame(width: card.width, height: card.height).background(card.surface).cornerRadius(card.radius).clip()
            .shadow(color: .black, radius: card.blur, y: 0, opacity: card.shadow).margin(leading: card.x, top: card.y)
    }.fillWidth().fillHeight()
    """#

    let content: Screen
    let window: Screen
    let isModal: Bool
    let hasKeys: Bool

    struct Anchor {
        private weak var screen: Screen?
        private weak var element: Element?
        private let id: String

        init(screen: Screen, element: Element) {
            self.screen = screen
            self.element = element
            id = element.style.id
        }

        mutating func visibleFrame() -> CGRect? {
            guard let screen, Desktop.containsAnchorScreen(screen) else { return nil }
            if let element {
                if let frame = screen.popoverAnchorFrame(for: element) { return frame }
                if LoomLazyAnchor.isAttached(element, in: screen.runtime) { return nil }
            }
            guard !id.isEmpty, let replacement = screen.visiblePopoverAnchor(id: id) else { return nil }
            element = replacement.element
            return replacement.frame
        }
    }

    struct Pointer {
        let point: CGPoint?
        let held: Bool
    }

    private(set) var frame = CGRect.zero
    private var control: CGRect?
    private var anchor: Anchor?
    private var size: CGSize?
    private var look: [String: Value] = [:]
    private var pointer: Pointer?
    private var leftAt: Double?

    init?(_ content: Screen, over below: Screen?, at control: CGRect?, anchor: Anchor? = nil) throws {
        guard let presentation = content.meta("presentation")?.asString, presentation == "modal" || presentation == "popover" else { return nil }
        (self.content, self.control, self.anchor, isModal) = (content, control, anchor, presentation == "modal")
        let takesFocus = content.meta("acceptsFocus")?.isTruthy ?? isModal
        hasKeys = isModal || takesFocus
        content.paintsBackground = false
        window = try Screen(document: Self.chrome.get(), title: content.title, size: below?.viewport ?? Self.windowSize(for: content),
                            state: ["modal": .bool(isModal), "covers": .bool(below != nil), "focuses": .bool(takesFocus)], rightToLeft: content.rightToLeft)
        window.takeTheme(of: content)
        window.embedded = { [weak self] in $0 == "content" ? content : self.flatMap(Desktop.screen(under:)) }
        window.keyScreen = { [weak self, weak content] in self.flatMap { $0.hasKeys ? nil : Desktop.screen(under: $0) } ?? content }
        window.emitted = { [weak content] name, _ in
            guard let content else { return false }
            return name == "primary" ? content.send(name) : Desktop.close(content)
        }
    }

    var closesItself: Bool { !isModal && content.meta("autoclose")?.isTruthy != false }
    var followsAnchor: Bool { anchor != nil }

    func track(_ pointer: Pointer) {
        guard closesItself else { return }
        self.pointer = pointer
        trackLeave(in: frame)
    }

    private func trackLeave(in frame: CGRect) {
        guard let pointer else { return }
        let stays = pointer.held || window.showsMenu || pointer.point.map {
            frame.insetBy(dx: -Self.reach, dy: -Self.reach).contains($0) || control?.contains($0) == true
        } == true
        if !stays, leftAt == nil { loom_host_redraw() }
        leftAt = stays ? nil : leftAt ?? .infinity
    }

    func hasResized(to size: CGSize) -> Bool { !isModal && self.size.map { $0 != size } == true }

    func pointerLeft(at time: Double) -> Bool {
        guard let left = leftAt.map({ min($0, time) }) else { return false }
        leftAt = left
        let rest = Self.patience - (time - left)
        if rest > 0 { loom_host_wake(rest) }
        return rest <= 0
    }

    func followAnchor(in size: CGSize, tracksPointer: Bool) -> Bool {
        guard let visible = anchor?.visibleFrame() else { return false }
        var placement = frame
        if visible != control {
            control = visible
            placement = popoverFrame(in: size)
            if placement != frame { loom_host_redraw() }
        }
        if tracksPointer { trackLeave(in: placement) }
        return true
    }

    func takesEscape(_ modifiers: UInt32) -> Bool {
        !isModal && !window.keepsShortcuts && (content.takes("escape", modifiers: modifiers) || Desktop.close(content))
    }

    func fit(in size: CGSize, dims: Bool, scale: Double, time: Double) {
        self.size = self.size ?? size
        var look = isModal ? modal(in: size, scale: scale, time: time) : popover(in: size)
        look["x"] = .double(Double(window.rightToLeft ? size.width - frame.maxX : frame.minX))
        look["y"] = .double(Double(frame.minY))
        look["width"] = .double(Double(frame.width))
        look["height"] = .double(Double(frame.height))
        look["dims"] = .bool(dims)
        guard look != self.look else { return }
        self.look = look
        window.show(["card": .record(look)])
    }

    private static func length(_ key: String, _ content: Screen) -> CGFloat? { content.meta(key)?.asFiniteDouble.flatMap { $0 > 0 ? CGFloat($0) : nil } }

    private static func width(_ content: Screen) -> CGFloat { max(280, length("width", content) ?? 340) }

    private static func windowSize(for content: Screen) -> CGSize {
        let usual = content.initialSize
        return content.options?.size ?? CGSize(width: max(usual.width, width(content) + 80), height: max(usual.height, 700))
    }

    private static func hex(_ ink: Ink) -> Value { .string("#" + String(UInt64(ink.packed) + 0x1_0000_0000, radix: 16).dropFirst()) }

    private func modal(in size: CGSize, scale: Double, time: Double) -> [String: Value] {
        let title = content.document.title, closes = content.meta("closeButton")?.isTruthy == true, button = content.meta("button")?.asString
        let hasHeader = content.meta("header")?.isTruthy ?? (!title.isEmpty || closes), edged = content.meta("headerEdge")?.isTruthy != false
        let footer = button == nil ? 0 : Self.footer, width = max(1, min(Self.width(content), size.width - 2 * Self.margin))
        let limit = min(900, max(100, size.height - 130 - footer))
        let natural = content.measure(width: width, limit: limit, inset: hasHeader ? Self.inset : 0, scale: scale, time: time)
        let top = hasHeader && natural.list == nil ? Self.header : 0
        let height = min(limit, natural.list == nil ? Self.length("height", content) ?? natural.height + top : natural.height) + footer
        frame = ModalContainerLayout.centered(CGSize(width: width, height: min(height.rounded(.up), size.height)), in: size)
        let isScrolled = natural.list.map { $0.scrollOffset.y > 0 } == true
        let edge = edged && (isScrolled || content.meta("headerActive")?.isTruthy == true)
        var look: [String: Value] = [
            "header": .bool(hasHeader && (!title.isEmpty || closes || edge)), "title": .string(content.localized(title)), "closes": .bool(closes),
            "edge": .bool(edge), "top": .double(Double(top)), "room": .double(Double(max(0, frame.height - top - footer))),
            "surface": Self.hex(content.background), "fade": Self.hex(content.background.opaque(0)), "radius": .int(20), "blur": .int(14), "shadow": .double(0.24),
        ]
        if let button {
            func slot(_ name: String) -> Value? { content.meta(name)?.asString.flatMap { content.runtime.value(of: $0) } }
            let state = slot("buttonState")?.fields ?? [:]
            look["button"] = .string(content.localized(state["title"]?.asString ?? button))
            look["enabled"] = .bool((slot("buttonEnabled") ?? state["enabled"])?.isTruthy ?? true)
            look["destructive"] = .bool(state["destructive"]?.isTruthy ?? (content.meta("buttonStyle")?.asString == "destructive"))
        }
        return look
    }

    private func popoverFrame(in size: CGSize) -> CGRect {
        let width = Self.length("width", content) ?? 300, height = Self.length("height", content) ?? 300, margin = Self.margin
        let room = CGSize(width: size.width - 2 * margin, height: size.height - 2 * margin)
        if let control {
            let body = Self.floating.evaluate("popover", [
                .double(room.width), .double(room.height), .double(width), .double(height),
                .double(control.minX - margin), .double(control.minY - margin), .double(control.width), .double(control.height),
                .string("below"), .double(Self.gap), .int(0),
            ]).frame("body")
            if body.width >= 2, body.height >= 2 { return body.offsetBy(dx: margin, dy: margin) }
        }
        return ModalContainerLayout.centered(CGSize(width: max(1, min(width, room.width)), height: max(1, min(height, room.height))), in: size)
    }

    private func popover(in size: CGSize) -> [String: Value] {
        frame = popoverFrame(in: size)
        let token = content.meta("popoverBackground")?.asString.flatMap { ColorRef(string: $0) }, isClear = content.meta("background")?.asString == "clear"
        let surface = token.map { content.type.palette.ink($0, "background") } ?? (isClear ? .clear : content.background)
        return ["room": .double(Double(frame.height)), "surface": Self.hex(surface), "radius": .double(Double(min(18, min(frame.width, frame.height) / 2))),
                "blur": .int(4), "shadow": .double(surface.a > 0 ? 0.3 : 0)]
    }
}

extension Screen {
    var showsMenu: Bool { painter.hostMenu != nil || openMenu != nil || nestedScreens.contains(where: \.showsMenu) }

    fileprivate var popoverOrigin: (frame: CGRect?, anchor: Card.Anchor?) {
        if let element = hit(menuPoint, Self.interactive)?.element {
            return (popoverAnchorFrame(for: element), Card.Anchor(screen: self, element: element))
        }
        return (menuPoint == .zero ? nil : CGRect(origin: placement.apply(menuPoint), size: .zero), nil)
    }
}

struct DesktopDocumentPresentationHost {
    let opener: Screen

    static func supports(_ document: Screen) -> Bool {
        document.meta("presentation")?.asString == "modal" || document.meta("presentation")?.asString == "popover"
    }

    func presentModal(_ document: Screen) throws -> Bool {
        guard Self.supports(document), !Desktop.layers.contains(where: { $0.document === document }) else { return false }
        try Desktop.show(document, from: opener)
        return Desktop.layers.contains { $0.document === document }
    }

    func dismissModal(_ document: Screen) -> Bool { Desktop.close(document) }
}

#if os(Linux) || os(Windows)
extension DesktopDocumentPresentationHost: LoomDocumentPresentationHost {}
#endif

extension Desktop {
    struct Layer {
        let document: Screen
        let card: Card?

        var screen: Screen { card?.window ?? document }
    }

    static var layers: [Layer] = []
    private static var popoverPointer: Card.Pointer?

    static var card: Card? { layers.last?.card }
    static var reader: Screen? { (layers.last { $0.card?.hasKeys != false } ?? layers.first)?.document }

    static func screen(under card: Card) -> Screen? {
        layers.firstIndex { $0.card === card }.flatMap { $0 > 0 ? layers[$0 - 1].screen : nil }
    }

    fileprivate static func containsAnchorScreen(_ screen: Screen) -> Bool {
        sequence(first: screen) { $0.enclosing }.contains { source in layers.contains { $0.document === source } }
    }

    static func start(with document: Screen) throws -> Screen {
        guard document.options?.isFixture != true else { return document }
        serve(document)
        let layer = Layer(document: document, card: try Card(document, over: nil, at: nil))
        begin(with: layer)
        return layer.screen
    }

    static func begin(with layer: Layer) {
        back = { close() }
        layers = []
        popoverPointer = nil
        push(layer)
    }

    private static func push(_ layer: Layer) {
        layer.document.hasKeyboard = { [weak document = layer.document] in reader === document }
        layers.append(layer)
        screen = layer.screen
    }

    static func show(_ next: Screen, from opener: Screen) throws {
        let origin = next.meta("presentation")?.asString == "popover" ? opener.popoverOrigin : (frame: nil, anchor: nil)
        guard origin.anchor == nil || origin.frame != nil else { return }
        if card?.closesItself == true { close() }
        guard let below = screen else { return }
        let layer = Layer(document: next, card: try Card(next, over: below, at: origin.frame, anchor: origin.anchor))
        serve(next)
        push(layer)
        if let pointer = popoverPointer, let point = pointer.point, origin.frame?.contains(point) == true { layer.card?.track(pointer) }
        below.makeWay()
        below.exit()
        if layer.card?.hasKeys != false { below.release(except: next) }
        loom_host_redraw()
    }

    @discardableResult
    static func close() -> Bool { layers.last.map { close($0.document) } == true }

    @discardableResult
    static func close(_ document: Screen, includingPopovers: Bool = true) -> Bool {
        guard let first = layers.firstIndex(where: { $0.document === document }), first > 0 else { return false }
        let previous = card, next = first + 1
        let end = includingPopovers ? layers[next...].firstIndex { $0.card?.isModal != false } ?? layers.endIndex : next
        let closed = layers[first..<end]
        layers.removeSubrange(first..<end)
        screen = layers.last?.screen
        if card !== previous, let pointer = popoverPointer { card?.track(pointer) }
        for layer in closed.reversed() {
            layer.screen.makeWay()
            layer.document.unfocus()
            layer.document.reportSteps()
        }
        loom_host_redraw()
        return true
    }

    static func leavePopovers(at p: CGPoint) {
        while let card, !card.isModal, !card.window.showsMenu, !card.frame.contains(p), close() {}
    }

    static func trackPopovers(at point: CGPoint?, held: Bool) {
        let pointer = Card.Pointer(point: point, held: held)
        popoverPointer = pointer
        card?.track(pointer)
    }

    static func arrange(in size: CGSize, scale: Double, time: Double) {
        while layers.count > 1, let card, card.hasResized(to: size) || (!card.followsAnchor && card.pointerLeft(at: time)), close() {}
        let front = layers.last { $0.card?.isModal == true }?.card
        for card in layers.reversed().prefix(while: { $0.card != nil }).compactMap(\.card) { card.fit(in: size, dims: card === front, scale: scale, time: time) }
    }

    static func followPopoverAnchors(in size: CGSize, at time: Double) {
        let visible = layers.reversed().prefix { $0.card != nil }
        for anchored in visible.reversed().compactMap(\.card) where anchored.followsAnchor {
            guard layers.contains(where: { $0.card === anchored }) else { continue }
            if !anchored.followAnchor(in: size, tracksPointer: anchored === card) {
                close(anchored.content, includingPopovers: false)
            }
        }
        while let card, card.followsAnchor, card.pointerLeft(at: time), close() {}
    }

    static func takesReturn() -> Bool { reader.map(accept) == true }

    static func holder(of id: String) -> Screen? {
        for layer in layers.reversed() where layer.card?.isModal != false || layer.document.hasElement(id) { return layer.document }
        return screen
    }

    private static func accept(_ document: Screen) -> Bool { document.meta("returnKey")?.asString.map { document.send($0) } == true }

    private static func serve(_ document: Screen) {
        document.returned = { [weak document] in _ = document.map(accept) }
        document.emitted = { [weak document] name, args in
            guard let document else { return false }
            switch name {
            case "open": return open(args, from: document)
            case "close": return DesktopDocumentPresentationHost(opener: document).dismissModal(document)
            default: return false
            }
        }
    }

    private static func open(_ args: [Value], from opener: Screen) -> Bool {
        guard let name = args.first?.asString else { return false }
        do {
            guard let options = try opener.options?.sibling(name) else { throw Failure("cannot open \(name): its folder has no such document") }
            let next = try Screen(options, state: args.count > 1 ? args[1].fields ?? [:] : [:]), needs = next.unmetNeeds
            guard needs.isEmpty else { throw Failure("\(name) needs \(needs.joined(separator: ", "))") }
            next.takeTheme(of: opener)
            if DesktopDocumentPresentationHost.supports(next) {
                try DesktopDocumentPresentationHost(opener: opener).presentModal(next)
            } else {
                try show(next, from: opener)
            }
        } catch {
            Log.warn("\(error)")
        }
        return true
    }
}
