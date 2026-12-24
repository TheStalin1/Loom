import Foundation
import LoomCore

extension LoomModalMorph: LoomDocumentModalMorphing {}

public final class LoomDocumentModal: NSObject {
    public static var host = Host()
    public static let stackDidChange = Notification.Name("ModalStackDidChange")

    private static var stack = ModalStack<LoomDocumentModal>()

    public static var presented: [LoomDocumentModal] { stack.presented }

    public private(set) var content: LoomDocumentModalContent?
    public let rootView: LoomDocumentModalView
    let stage: LoomModalStage
    public let animated: Bool
    public let isOverlay: Bool
    public let blocksContentInteraction: Bool
    public private(set) var isClosing = false
    public var attachment: AnyObject?
    public var hostState: AnyObject?

    private let appear: LoomModalView.Appear
    private let morphSnapshot: (image: CGImage, screenRect: CGRect)?
    private var morph: LoomDocumentModalMorphing?
    private var releaseHold: (() -> Void)?
    private var heldRegionLands = false
    private var morphOrigin = ModalMorphOrigin<CGImage, CACornerMask, ModalLiveControl>()
    private var contentSize: CGSize
    private var layerMotion: Double?
    private let readiness = DocumentModalReadiness()

    public var size: CGSize { contentSize }
    var canShow: Bool { content != nil && !isClosing && readiness.canStart }

    init(content: LoomDocumentModalContent, stage: LoomModalStage, animated: Bool, isOverlay: Bool, appear: LoomModalView.Appear, morphSnapshot: (image: CGImage, screenRect: CGRect)?, hostState: AnyObject?) {
        self.stage = stage
        self.hostState = hostState
        self.appear = appear
        self.morphSnapshot = morphSnapshot
        self.content = content
        self.animated = animated
        self.isOverlay = isOverlay
        let traits = content.modalTraits
        let bindings = Self.bindings(traits, overlay: isOverlay)
        blocksContentInteraction = bindings["blocks"] == .bool(true)
        let root = Self.root(stage.bounds ?? content.modalFrame, stage, content)
        content.modalFrame = root.frame("initial")
        let rootFrame = root.frame("rect")
        let chrome = content.modalChrome(bounds: rootFrame.size)
        rootView = LoomDocumentModalView(frame: rootFrame, chrome: chrome)
        rootView.isPassivePreview = bindings["preview"] == .bool(true)
        contentSize = content.modalSize
        super.init()
        content.modalAttach(self, window: stage.window)
        rootView.isOverlay = isOverlay
        rootView.redirectsMouse = traits.redirectsMouse
        rootView.layer?.cornerRadius = root.dimension("corner")
        rootView.onEvent = { [weak self] event, args in
            _ = self?.route(event, args)
        }
        if !traits.contentBelow {
            rootView.contentView.addHost(content.view)
            rootView.refreshContent()
        } else {
            content.modalLoad()
        }
        let bindingConfig = LoomDocumentModalBindingConfig(bindings)
        func handler(_ event: String) -> (() -> KeyResult)? {
            guard bindingConfig.enabled(event) else { return nil }
            return { [weak self] in self?.route(event) ?? bindingConfig.fallback(for: event) }
        }
        var keys = Bindings(any: handler("any"), escape: handler("escape"), enter: handler("enter"), pointer: handler("pointer"))
        if bindingConfig.responder {
            keys.respond(with: content)
        }
        Self.host.bind(stage.window, self, keys, content)
        Self.stack.push(self)
        NotificationCenter.default.post(name: Self.stackDidChange, object: stage.window)
    }

    deinit {
        releaseSource()
        readiness.cancel()
        if !isClosing { unregister(animated: false) }
    }

    public func route(_ event: String, _ args: [Value] = []) -> KeyResult {
        guard let content else { return .invokeNext }
        return Self.route(event, traits: content.modalTraits, isClosing: isClosing, footer: rootView.value("footer")) {
            content.modalPerform($0, args, in: self)
        }
    }

    private static func root(_ bounds: CGRect, _ stage: LoomModalStage, _ content: LoomDocumentModalContent) -> LoomRecord {
        root(bounds, inset: host.inset(stage.window), fullScreen: content.modalTraits.fullScreen, initial: content.modalFrame)
    }

    private func detach() {
        Self.host.unbind(stage.window, self)
        content?.view.removeFromSuperview()
        content?.modalDidDisappear()
        content?.modalAttach(nil, window: stage.window)
        content = nil
        stage.presents = nil
        attachment = nil
    }

    public func resize(to size: CGSize, animated: Bool = true, values extra: [String: Value] = [:]) {
        guard let content else { return }
        let resize = Resize(to: size, animated: animated, morphOpening: morph?.isOpening == true)
        contentSize = resize.size
        apply(Self.resizeValues(extra, size: contentSize), animate: resize.animates, resizing: true)
        content.modalDidResize(contentSize, animated: resize.animates)
    }

    public func apply(_ values: [String: Value], animate: Bool = false, resizing: Bool = false) {
        guard let content else { return }
        let style = Self.metrics
        let duration = Double(style.dimension("resize"))
        let curveName = style.layoutName("resizeCurve")
        let curve = LoomCurve(kind: .timing(curveName), duration: duration, delay: 0)
        let before = rootView.pageFrame.size
        rootView.set(values, animation: animate ? (duration, curve) : nil)
        guard let relayout = Relayout(from: before, to: rootView.pageFrame.size, contentSize: content.view.frame.size, resizing: resizing,
                                      duration: animate ? duration : nil, morphOpening: morph?.isOpening == true) else { return }
        if relayout.retargetsMorph { morph?.retarget(to: rootView.containerFrame, contentSize: rootView.clipFrame.size) }
        content.modalLayout(relayout.frame, duration: relayout.duration, curve: curveName)
        rootView.refreshContent()
    }

    public func show() {
        guard let content else { return }
        readiness.start(content.modalWhenReady) { [weak self] in
            guard let self, let content = self.content else { return }
            if !self.rootView.isPassivePreview { Self.host.arrowCursor() }
            self.present(content)
        }
    }

    public func dismiss(_ dismissal: Dismissal = .common, before: (() -> Void)? = nil) {
        let dismissKind: LoomDocumentModalDismissKind
        switch dismissal {
        case .common: dismissKind = .common
        case .noMorph: dismissKind = .noMorph
        case let .noneDelayed(duration): dismissKind = .noneDelayed(duration)
        case .animateBackground: dismissKind = .animateBackground
        case .scaleToRect: dismissKind = .scaleToRect
        case .scaleLayerToRect: dismissKind = .scaleLayerToRect
        }
        guard let closing = Closing(dismissKind, isClosing: &isClosing) else { return }
        closing.begin(readiness: readiness, unbind: { Self.host.unbind(stage.window, self) },
                      passive: rootView.isPassivePreview, bindClosingPress: {
            guard let content else { return }
            Self.host.bind(stage.window, self, Bindings(closingPress: { [weak self] in self?.finishClosing() }), content)
        }, willDisappear: { content?.modalWillDisappear() }, unregister: unregister, before: before)
        let background = rootView
        let plan = closing.landing(traits: content?.modalTraits, animated: animated, reduced: Self.host.reduceMotion(),
                                   layerMotion: layerMotion, hasSource: stage.hasSource, hasRegion: stage.hasRegion)
        if plan["stored"] == .bool(true), let landing = morphOrigin.landing(on: landingControl(plan), container: rootView.containerHost.frame) {
            let liveControl = landing.live
            if liveControl == nil {
                rootView.play("dismiss", [.string("morph"), .null])
            }
            let border = morphBorder
            let startingFrame = liveControl != nil ? morph?.presentedOpeningFrame : nil
            morph?.cancel()
            rootView.isMorphing = true
            rootView.set(["morphing": .bool(true)])
            let request = MorphRequest(opening: false, host: rootView.loomView, liveContent: rootView.containerHost, restore: { [weak self] view in self?.restoreContainer(view) },
                image: landing.image, background: content?.modalBackgroundColor, borderWidth: border.width, borderColor: border.color,
                cornerRadius: content?.modalCornerRadius ?? Self.metrics.dimension("morphCorner"), controlCornerRadius: landing.shape.radius, controlCorners: landing.shape.corners,
                control: landing.shape.rect, modal: rootView.containerFrame, liveControl: liveControl.map { ($0.layer, $0.host) }, startingFrame: startingFrame, completion: { [weak self, weak background] in
                    guard let self else {
                        background?.view.removeFromSuperview()
                        return
                    }
                    self.morph = nil
                    if liveControl != nil {
                        self.finishClosing()
                        return
                    }
                    self.releaseSource()
                    background?.play("dismiss", [.string("morphEnd"), .null], moving: [.chrome], holdsLastFrame: true) { [weak background] in
                        background?.view.removeFromSuperview()
                    }
                    self.detach()
                })
            morph = Self.host.morph(request)
            if morph == nil {
                rootView.isMorphing = false
            }
            return
        }
        let action = LoomDocumentModalDismissAction.decide(isLiveLandingSource: stage.held is LoomMorphLiveLandingSource, heldRegionLands: heldRegionLands, dismissal: closing.kind, layerMotion: layerMotion)
        let backgroundAction: LoomDocumentModalDismissAction.Background
        let flight: LoomDocumentModalDismissAction.Flight
        switch action {
        case let .cancelLiveMorph(background, selectedFlight):
            morph?.cancel()
            morph = nil
            backgroundAction = background
            flight = selectedFlight
        case let .animate(background, selectedFlight):
            backgroundAction = background
            flight = selectedFlight
        }
        releaseSource()
        switch backgroundAction {
        case let .delayed(duration):
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(duration)) { [weak self, weak background] in
                background?.view.removeFromSuperview()
                self?.detach()
            }
        case let .common(motion):
            background.play("dismiss", [.string("common"), motion.map(Value.double) ?? .null], moving: [.chrome, .box], holdsLastFrame: true) { [weak self, weak background] in
                background?.view.removeFromSuperview()
                self?.detach()
            }
        }
        switch flight {
        case .none: break
        case .scaleView:
            guard case let .scaleToRect(newRect, contentView) = dismissal else { break }
            let oldRect = background.takeOver(contentView)
            background.play("fly", Self.flight(background.layerRect(oldRect), background.layerRect(newRect)), moving: [.flight], flight: contentView.layer, holdsLastFrame: true)
        case .scaleLayer:
            guard case let .scaleLayerToRect(destination, layer, source, sourceRect) = dismissal, let backgroundLayer = background.layer else { break }
            let oldRect = background.layerRect(sourceRect, of: source)
            let newRect = background.layerRect(destination)
            guard LoomDocumentModalDismissAction.shouldFlyLayer(oldRect: oldRect) else { break }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            layer.removeFromSuperlayer()
            layer.anchorPoint = .zero
            layer.frame = oldRect
            backgroundLayer.addSublayer(layer)
            background.play("fly", Self.flight(oldRect, newRect), moving: [.flight], flight: layer, holdsLastFrame: true)
            CATransaction.commit()
        }
    }

    private var morphBorder: (width: CGFloat, color: CGColor?) {
        guard let style = rootView.loomView.element(id: "modal.container")?.style, let ref = style.borderColor else { return (0, nil) }
        let color = rootView.loomView.theme.color(ref, default: "clear")
        guard let width = Self.morphBorder(borderWidth: style.borderWidth, alpha: color.alpha) else { return (0, nil) }
        return (width, color)
    }

    private func restoreContainer(_ view: LoomHost) {
        rootView.isMorphing = false
        rootView.reattachContainer(view)
        rootView.set(["morphing": .bool(false)])
    }

    private func finishClosing() {
        morph?.cancel()
        morph = nil
        releaseSource()
        rootView.view.removeFromSuperview()
        detach()
    }

    private func releaseSource() {
        let release = releaseHold
        releaseHold = nil
        heldRegionLands = false
        stage.letGo()
        release?()
    }

    private func unregister(animated: Bool) {
        Self.syncBackdrops(among: Self.presented, in: stage.window, changing: self, closing: true, animated: animated)
        Self.stack.remove(self)
        NotificationCenter.default.post(name: Self.stackDidChange, object: stage.window)
    }

    private func landingControl(_ plan: LoomRecord) -> ModalMorphOrigin<CGImage, CACornerMask, ModalLiveControl>.Control? {
        morphOrigin.control(usesSource: plan["source"] == .bool(true), usesRegion: plan["region"] == .bool(true)) {
            stage.morphCandidate().map { .init(view: $0, isHeld: $0 === stage.held, in: rootView.loomView, shape: Self.host.controlShape) }
        } region: {
            stage.morphRegionCandidate().map { .init(region: $0, isHeld: heldRegionLands, in: rootView.loomView) }
        }
    }

    private func startMorph(from rect: CGRect, image: CGImage?, cornerRadius: CGFloat, corners: CACornerMask) {
        guard let content else { return }
        let border = morphBorder
        rootView.isMorphing = true
        rootView.set(["morphing": .bool(true)])
        let request = MorphRequest(opening: true, host: rootView.loomView, liveContent: rootView.containerHost, restore: { [weak self] view in self?.restoreContainer(view) },
            image: image, background: content.modalBackgroundColor, borderWidth: border.width, borderColor: border.color,
            cornerRadius: content.modalCornerRadius, controlCornerRadius: cornerRadius, controlCorners: corners,
            control: rect, modal: rootView.containerFrame, liveControl: nil, startingFrame: nil, completion: { [weak self] in
                self?.morph = nil
            })
        morph = Self.host.morph(request)
        if LoomDocumentModalCandidatePolicy.shouldRestoreLiveContainer(morphStarted: morph != nil) {
            restoreContainer(rootView.containerHost)
        }
    }

    private func applySize(_ mode: String, _ size: CGSize) {
        switch LoomDocumentModalSizeMode(mode) {
        case .measure: content?.modalMeasure(size)
        case .window: resize(to: size, animated: false)
        case .clip: resize(to: rootView.clipFrame.size, animated: false)
        case .none: break
        }
    }

    public static var layerDuration: Double?

    private func present(_ content: LoomDocumentModalContent) {
        guard let view = stage.root else { return }
        let window = stage.window
        let presentation = Presentation(appear, traits: content.modalTraits, animated: animated, reduced: Self.host.reduceMotion(),
                                        overlay: isOverlay, layerDuration: Self.layerDuration, hasSource: stage.hasSource, hasRegion: stage.hasRegion)
        let plan = presentation.plan
        let contentView = content.view
        func revealStandaloneContent() {
            let revealContent = Self.host.prepare([contentView]) {
                view.addHost(contentView)
                let placement = Self.evaluate("modalStandalone", [Self.rectValue(view.frame), Self.rectValue(contentView.frame)])
                contentView.place(at: placement.frame("rect").origin)
            }
            revealContent()
            if animated {
                rootView.play("reveal", [], moving: [.content], content: contentView)
            }
        }
        presentation.prepare(standalone: revealStandaloneContent, root: Self.root(view.bounds, stage, content),
                             willAppear: content.modalWillAppear) { root in
            rootView.frame = root.frame("rect")
            rootView.layer?.cornerRadius = root.dimension("corner")
        } measure: {
            content.modalMeasure(rootView.bounds.size)
        }
        if rootView.loomView.hasPendingUpdate {
            LoomDocumentModalView.joinRunLoopCommit()
            rootView.loomView.updateNow()
        }
        rootView.containerHost.frame = rootView.containerFrame
        applySize(plan.layoutName("initial"), rootView.bounds.size)
        layerMotion = plan["layer"]?.asDouble
        let morphSourceView = plan["source"] == .bool(true) ? stage.morphCandidate() : nil
        let sourceRegion = LoomDocumentModalCandidatePolicy.shouldSelectRegion(hasSourceView: morphSourceView != nil, regionPlanEnabled: plan["region"] == .bool(true)) ? stage.morphRegionCandidate() : nil
        let morphStaticSource = plan["snapshot"] == .bool(true) ? morphSnapshot ?? Self.host.snapshot() : nil
        rootView.onParentResize = { [weak self] size in self?.applySize(plan.layoutName("resize"), size) }

        let belowView = stage.insertionAnchor(in: view, isOverlay: isOverlay)

        let background = rootView
        let presentedContainer = containerView
        let revealBackground = Self.host.prepare([background.view]) {
            view.addHost(background.view, below: belowView)
            Self.syncBackdrops(among: Self.presented, in: window, changing: self, closing: false, animated: animated)
        }
        if let morphSourceView {
            let sourceRect = rootView.loomView.convert(morphSourceView.bounds, from: morphSourceView)
            let displayedRect = rootView.loomView.convert(Self.host.displayedBounds(morphSourceView), from: morphSourceView)
            let sourceImage = Self.host.controlImage(morphSourceView, nil)
            let shape = Self.host.controlShape(morphSourceView)
            morphOrigin.opened(from: .init(rect: sourceRect, radius: shape.radius, corners: shape.corners), image: sourceImage, landsLive: morphSourceView is LoomMorphLiveLandingSource)
            startMorph(from: displayedRect, image: sourceImage, cornerRadius: shape.radius, corners: shape.corners)
        } else if let sourceRegion {
            let sourceRect = rootView.loomView.convert(sourceRegion.rect, from: sourceRegion.view)
            let sourceImage = Self.host.controlImage(sourceRegion.view, sourceRegion.rect)
            morphOrigin.opened(from: .init(rect: sourceRect, radius: sourceRegion.cornerRadius, corners: LoomModalMorph.allCorners), image: sourceImage, landsLive: sourceRegion.landingLayer != nil)
            startMorph(from: sourceRect, image: sourceImage, cornerRadius: sourceRegion.cornerRadius, corners: LoomModalMorph.allCorners)
        } else if let morphStaticSource {
            let sourceRect = stage.rect(fromScreen: morphStaticSource.screenRect, in: rootView.loomView)
            startMorph(from: sourceRect, image: morphStaticSource.image, cornerRadius: 0, corners: LoomModalMorph.allCorners)
        }
        presentation.reveal(standalone: revealStandaloneContent, passive: rootView.isPassivePreview, focusController: { controller in
            stage.focus(controller ? content.modalFirstResponder() : nil)
        }, didAppear: content.modalDidAppear, background: revealBackground,
            morphs: LoomDocumentModalCandidatePolicy.shouldMorph(hasSource: morphSourceView != nil, hasSnapshot: morphStaticSource != nil, hasRegion: sourceRegion != nil),
            frame: presentedContainer.frame) { body in
            background.play("present", [body, layerMotion.map(Value.double) ?? .null], moving: [.chrome, .box]) { [weak self] in
                guard let self, LoomDocumentModalCandidatePolicy.shouldDeliverDidAppear(isClosing: self.isClosing) else { return }
                self.content?.modalDidAppear(true)
            }
        }
        switch LoomDocumentModalCandidatePolicy.postMorphHold(morphStarted: morph != nil, hasSourceView: morphSourceView != nil, hasRegionHold: sourceRegion?.onHold != nil) {
        case .sourceView:
            if let morphSourceView { releaseHold = stage.hold(morphSourceView) }
        case .region:
            if let onHold = sourceRegion?.onHold {
                releaseHold = { onHold(false) }
                heldRegionLands = sourceRegion?.landingLayer != nil
                onHold(true)
            }
        case .none:
            break
        }
    }

    static func engineMorph(_ request: MorphRequest) -> LoomDocumentModalMorphing? {
        if request.opening {
            return LoomModalMorph.open(host: request.host, realView: nil, liveContent: request.liveContent, restoreLiveContent: request.restore, controlImage: request.image, modalImage: nil, backgroundColor: request.background, borderWidth: request.borderWidth, borderColor: request.borderColor, cornerRadius: request.cornerRadius, controlCornerRadius: request.controlCornerRadius, controlCorners: request.controlCorners, from: request.control, to: request.modal, completion: request.completion)
        }
        return LoomModalMorph.close(host: request.host, realView: nil, liveContent: request.liveContent, restoreLiveContent: request.restore, controlImage: request.image, modalImage: nil, backgroundColor: request.background, borderWidth: request.borderWidth, borderColor: request.borderColor, cornerRadius: request.cornerRadius, controlCornerRadius: request.controlCornerRadius, controlCorners: request.controlCorners, to: request.control, from: request.modal, liveControl: request.liveControl, startingFrame: request.startingFrame, completion: request.completion)
    }

    static func hideSource<Source: ModalHeldSource>(_ view: Source) -> () -> Void {
        let hold = ModalSourceHold<Source>()
        hold.hold(view)
        return hold.release
    }

    private static var monitors = ModalInputMonitors()

    static func monitorKeys(_ window: LoomHostWindow, _ owner: NSObject, _ bindings: Bindings, _ content: LoomDocumentModalContent) {
        monitors.replace(for: owner) {
            LoomView.input.monitor([.keyDown, .primaryDown, .secondaryDown]) { [weak window, weak owner] event in
                guard let window, let owner = owner as? LoomDocumentModal, let input = Input(event, in: window),
                      stack.receives(input, owner, in: window) else { return false }
                return bindings.consumes(input, composing: window.isComposing)
            }
        }
    }

    static func removeMonitor(_ window: LoomHostWindow, _ owner: NSObject) {
        monitors.remove(for: owner)
    }
}

extension LoomDocumentModal: DocumentModalMember {
    var hostWindow: LoomHostWindow { stage.window }
    var isPassive: Bool { rootView.isPassivePreview }
    var isAttached: Bool { rootView.view.isPlaced }
    func state(_ key: String) -> Value? { rootView.value(key) }
    func showBlur(_ shown: Value) { rootView.set(["blurShown": shown]) }
    func handOver(_ arguments: [Value]) { rootView.play("handOver", arguments) }
}


public struct LoomNativeDocumentPresentationHost: LoomDocumentPresentationHost {
    public init() {}

    @discardableResult
    public func presentModal(_ document: LoomDocumentModal) -> Bool {
        guard document.canShow else { return false }
        document.show()
        return true
    }

    @discardableResult
    public func dismissModal(_ document: LoomDocumentModal) -> Bool {
        guard document.content != nil, !document.isClosing else { return false }
        document.dismiss()
        return true
    }
}
