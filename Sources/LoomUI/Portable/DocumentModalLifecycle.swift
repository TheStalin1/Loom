import Foundation
import LoomCore

extension LoomDocumentModal {
    struct Presentation {
        let plan: LoomRecord
        let appear: LoomModalAppear
        let traits: Traits
        let animated: Bool

        init(_ appear: LoomModalAppear, traits: Traits, animated: Bool, reduced: Bool, overlay: Bool,
             layerDuration: Double?, hasSource: Bool, hasRegion: Bool) {
            self.appear = appear
            self.traits = traits
            self.animated = animated
            plan = LoomDocumentModal.evaluate("modalPresentation", [.string(appear.planKind), .bool(animated), .bool(reduced),
                .bool(traits.fullScreen), .bool(traits.contentBelow), .bool(overlay), layerDuration.map(Value.double) ?? .null,
                .bool(hasSource), .bool(hasRegion), .bool(traits.dynamicSize), .bool(traits.placed)])
        }

        func prepare(standalone: () -> Void, root: @autoclosure () -> LoomRecord, willAppear: () -> Void,
                     applyRoot: (LoomRecord) -> Void, measure: () -> Void) {
            if plan["standalone"] == .string("below") { standalone() }
            let layout = root()
            willAppear()
            applyRoot(layout)
            if plan["measure"] == .bool(true) { measure() }
        }

        func reveal(standalone: () -> Void, passive: @autoclosure () -> Bool, focusController: (Bool) -> Void,
                    didAppear: (Bool) -> Void, background: () -> Void, morphs: @autoclosure () -> Bool,
                    frame: @autoclosure () -> CGRect, animate: (Value) -> Void) {
            if plan["standalone"] == .string("above") { standalone() }
            let focus = LoomDocumentModal.evaluate("modalFocus", [passive() ? .null : traits.focus.map(Value.bool) ?? .null])
            switch focus.layoutName("focus") {
            case "controller": focusController(true)
            case "clear": focusController(false)
            default: break
            }
            if !animated { didAppear(false) }
            background()
            if animated {
                let motion = LoomDocumentModal.styled("enterSheet", [.string(appear.planKind), .bool(traits.fullScreen),
                    .bool(!morphs() && plan["ordinary"] == .bool(true)), .bool(traits.visualEffect), appear.planSource,
                    LoomDocumentModal.rectValue(frame())])
                animate(motion["body"] ?? .null)
            }
        }
    }

    struct Closing {
        let kind: LoomDocumentModalDismissKind

        init?(_ kind: LoomDocumentModalDismissKind, isClosing: inout Bool) {
            guard !isClosing else { return nil }
            isClosing = true
            self.kind = kind
        }

        func begin(readiness: DocumentModalReadiness, unbind: () -> Void, passive: @autoclosure () -> Bool,
                   bindClosingPress: () -> Void, willDisappear: () -> Void, unregister: (Bool) -> Void, before: (() -> Void)?) {
            readiness.cancel()
            unbind()
            if !passive() { bindClosingPress() }
            willDisappear()
            if case .noneDelayed = kind {
                unregister(false)
            } else {
                unregister(true)
            }
            before?()
        }

        func landing(traits: Traits?, animated: Bool, reduced: Bool, layerMotion: Double?, hasSource: Bool, hasRegion: Bool) -> LoomRecord {
            LoomDocumentModal.evaluate("modalLanding", [.bool(kind == .common), .bool(animated), .bool(reduced),
                .bool(traits?.fullScreen == true), .bool(traits?.contentBelow == true), layerMotion.map(Value.double) ?? .null,
                .bool(hasSource), .bool(hasRegion)])
        }
    }

    static func shouldRelayoutContent(before: CGSize, page: CGSize, contentSize: @autoclosure () -> CGSize, resizing: Bool) -> Bool {
        before != page || (resizing && contentSize() != page)
    }

    static func resizeValues(_ extra: [String: Value], size: CGSize) -> [String: Value] {
        extra.merging(["requested": requested(size)]) { $1 }
    }

    static func morphBorder(borderWidth: CGFloat, alpha: CGFloat) -> CGFloat? {
        alpha > 0 && borderWidth > 0 ? borderWidth : nil
    }
}
