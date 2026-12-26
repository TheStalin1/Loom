import CLoomHost
import Foundation
import LoomCore

enum KeyboardFocus {
    static func stops(at e: Element) -> Bool {
        !e.style.disabled && (Field.takes(e) || e.kind == .timePicker || e.isInteractive)
    }
}

extension Screen {
    func tabStops(keeping current: Element?, fieldsOnly: Bool = false) -> [Element] {
        LoomFocusTraversal.order(in: runtime, keeping: current) { !fieldsOnly && KeyboardFocus.stops(at: $0) }.filter { $0 === current || KeyboardFocus.stops(at: $0) }
    }

    var focusRing: (frame: CGRect, radius: CGFloat)? {
        focused.flatMap { LoomFocusTraversal.ring(around: $0, in: runtime) { self.stableWindow($0).bounds(CGRect(origin: .zero, size: $0.frame.size)) } }
    }

    public func wantFirstField() {
        guard wantedFocus == nil, !holdsKeyboard else { return }
        if runtime.hasPendingChanges || !focusFirstField() { wantedFocus = (nil, false) }
        loom_host_redraw()
    }

    func focusFirstField() -> Bool {
        guard !holdsKeyboard else { return false }
        return meta("typeFocus")?.asString.map { focusField($0, selectAll: false, reveals: false) } == true || focusField(nil, selectAll: false, reveals: false)
    }

    public func cancelDrag() -> Bool { cancelTextDrag() || cancelReorder() || cancelToggle() }

    public func endsOwnStep() -> Bool {
        cancelDrag() || closeSwipes() || operate("escape")
    }

    func operate(_ name: String) -> Bool {
        guard let e = focused, hostHasFocus else { return nestedScreens.contains { $0.operate(name) } }
        let taken = LoomFocusedControlKey.handle(name, on: e, isBusy: isBusy(e), clear: unfocus, activate: {
            let center = CGPoint(x: e.frame.width / 2, y: e.frame.height / 2)
            activate(e, center, window(e).apply(center), 0, flipping: e.kind == .toggle ? e : nil)
        }, adjust: { step(e, by: $0) })
        if taken { hideTooltips(); loom_host_redraw() }
        return taken
    }
}
