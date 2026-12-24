final class DocumentModalReadiness {
    private enum State {
        case idle
        case waiting(() -> Void)
        case presented
        case cancelled
    }

    private var state = State.idle
    private var cancelSubscription: (() -> Void)?
    var canStart: Bool { if case .idle = state { return true }; return false }

    func start(_ subscribe: (@escaping () -> Void) -> () -> Void, present: @escaping () -> Void) {
        guard case .idle = state else { return }
        state = .waiting(present)
        let cancel = subscribe { [weak self] in
            guard let self, case let .waiting(present) = self.state else { return }
            self.state = .presented
            present()
        }
        if case .cancelled = state {
            cancel()
        } else {
            cancelSubscription = cancel
        }
    }

    func cancel() {
        state = .cancelled
        let cancel = cancelSubscription
        cancelSubscription = nil
        cancel?()
    }
}
