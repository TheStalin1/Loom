import Foundation
import LoomCore

struct TimeLayout {
    typealias Piece = (block: TextBlock, frame: CGRect)
    let fields: [Piece]
    let colons: [Piece]
    private let frames: LoomTimePickerLayout?

    init(_ e: Element, _ type: Typesetter) {
        let face = Face(family: Palette.system, size: 13, weight: 400), ink = Ink(0, 0, 0)
        let digits = LoomTimeValue(e.style.markers).digits.map { type.line($0, face, ink) }, colon = type.line(":", face, ink)
        frames = LoomTimePickerLayout(size: e.frame.size, fields: digits.map { CGSize(width: $0.size.width + 6, height: $0.size.height + 4) }, separator: colon.size)
        fields = zip(digits, frames?.fields ?? []).map { ($0, $1) }
        colons = zip(digits.dropFirst(), frames?.separators ?? []).map { (colon, $1) }
    }

    func field(at point: CGPoint) -> Int? { frames?.field(at: point) }
}

final class TimeEntry {
    private(set) weak var element: Element?
    let session: UInt32
    private var state = LoomTimePickerState()

    init(_ element: Element, index: Int, session: UInt32) {
        self.element = element
        self.session = session
        sync(element)
        state.begin(at: index)
    }

    var index: Int? { state.focusedField }

    func sync(_ element: Element) { _ = state.show(LoomTimeValue(element.style.markers)) }

    func select(_ next: Int) { _ = state.select(next) }

    func key(_ name: String, back: Bool, busy: Bool) -> LoomTimePickerState.Key {
        let key = LoomTimePickerState.key(name, shift: back, busy: busy, enabled: element?.style.disabled == false)
        if case let .move(right) = key { _ = state.select(state.neighbor(right: right)) }
        return key
    }

    func type(_ text: String, busy: Bool) -> Value? {
        state.typeText(text, busy: busy, enabled: element?.style.disabled == false)?.value
    }

    func adjust(_ part: Int, _ action: Access.Action, to value: Double, busy: Bool) -> Value? {
        let enabled = element?.style.disabled == false
        switch action {
        case .increment: return state.step(part, up: true, busy: busy, enabled: enabled)?.value
        case .decrement: return state.step(part, up: false, busy: busy, enabled: enabled)?.value
        case .edit: return state.setField(value, in: part, busy: busy, enabled: enabled)?.value
        default: return nil
        }
    }
}

extension Access {
    func timeFields(_ e: Element) -> [Node] {
        let s = e.style, time = LoomTimeValue(s.markers), pose = place(e), active = timeEntry?.element === e ? timeEntry?.index : nil
        let speech = LoomTimePickerSpeech(time, label: s.accessibilityLabel, localized: screen.localized)
        let picker = Node(element: e, screen: screen, role: .group, frame: pose.bounds(CGRect(origin: .zero, size: e.frame.size)), label: speech.label,
                          value: speech.value, help: s.accessibilityHelp, enabled: !s.disabled, allowed: .reveal)
        return [picker] + TimeLayout(e, type).fields.enumerated().map { index, field in
            let value = time.fields[index]
            return Node(element: e, screen: screen, part: UInt32(index + 1), role: .slider, frame: pose.bounds(field.frame), label: speech.fields[index].label, value: speech.fields[index].value, enabled: !s.disabled,
                        focused: index == active, range: (Double(value), 0, Double(LoomTimeValue.limit(index))), allowed: s.disabled ? .reveal : [.focus, .adjust, .edit, .reveal])
        }
    }
}

extension Painter {
    func timePicker(_ e: Element, _ canvas: Canvas) {
        var c = canvas
        if e.style.disabled { c.alpha *= 0.5 }
        let layout = TimeLayout(e, type), active = timeEntry?.element === e ? timeEntry?.index : nil, colors = LoomTimePickerPalette(resolve: palette.ink)
        func draw(_ piece: TimeLayout.Piece, _ ink: Ink) {
            c.text(piece.block, x: Double(piece.frame.minX), y: Double(piece.frame.midY - piece.block.size.height / 2), width: Double(piece.frame.width), align: .center, tint: ink)
        }
        for (index, field) in layout.fields.enumerated() {
            if index == active { c.fill(field.frame, Radii(4), colors.accent) }
            draw(field, index == active ? colors.selected : colors.text)
        }
        for colon in layout.colons { draw(colon, colors.separator) }
    }
}
