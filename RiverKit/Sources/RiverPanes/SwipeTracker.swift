#if os(macOS)
import AppKit

public enum SwipeDirection: Sendable {
    case back, forward
}

struct SwipeTracker {
    struct Step {
        var phase: NSEvent.Phase = []
        var momentum: NSEvent.Phase = []
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var isInverted = true

        fileprivate func signed(_ value: CGFloat) -> CGFloat {
            isInverted ? value : -value
        }
    }

    struct Surroundings {
        var canGoBack: Bool
        var canGoForward: Bool
        var isInside: Bool
        var isOnStrip: Bool
        var isTrackingOn: Bool
        var isPageSwipe: (SwipeDirection) -> Bool
        var scrollsSideways: (SwipeDirection) -> Bool

        fileprivate func canGo(_ direction: SwipeDirection) -> Bool {
            direction == .back ? canGoBack : canGoForward
        }
    }

    enum Outcome: Equatable {
        case ignored
        case consumed
        case moved(CGFloat)
        case ended(SwipeDirection, isPage: Bool, isCommitted: Bool, isConsumed: Bool)
    }

    private struct Gesture {
        let direction: SwipeDirection
        let isPage: Bool
        let isOnStrip: Bool
        var dx: CGFloat
        var peakTravel: CGFloat
        var lastStep: CGFloat

        func progress(_ travel: CGFloat) -> CGFloat {
            let full = isPage ? SwipeTracker.pageFullTravel : isOnStrip ? SwipeTracker.stripFullTravel : SwipeTracker.fullTravel
            return along(max(0, min(1, travel / full)))
        }

        func along(_ value: CGFloat) -> CGFloat {
            direction == .back ? value : -value
        }
    }

    private static let start: CGFloat = 3
    private static let ratio: CGFloat = 1.25
    private static let commit: CGFloat = 14
    private static let flickTravel: CGFloat = 8
    private static let flickStep: CGFloat = 3
    private static let fullTravel: CGFloat = 48
    private static let pageFullTravel: CGFloat = 320
    private static let stripStart: CGFloat = 18
    private static let stripRatio: CGFloat = 2
    private static let stripCommit: CGFloat = 64
    private static let stripFullTravel: CGFloat = 96

    private(set) var isSettling = false
    private var pending: CGSize?
    private var active: Gesture?
    private var consumesMomentum = false

    var isHolding: Bool {
        active != nil || consumesMomentum
    }

    mutating func settled() {
        isSettling = false
    }

    mutating func scroll(_ step: Step, in surroundings: Surroundings) -> Outcome {
        guard isHolding || surroundings.isInside else { return .ignored }
        if !step.momentum.isEmpty {
            guard consumesMomentum else { return .ignored }
            if step.momentum == .ended || step.momentum == .cancelled {
                consumesMomentum = false
            }
            return .consumed
        }
        if step.phase == .began || step.phase == .mayBegin {
            consumesMomentum = false
        }
        if let active {
            return follow(active, step)
        }
        guard surroundings.canGoBack || surroundings.canGoForward, !isSettling else { return .ignored }
        return recognize(step, in: surroundings)
    }

    func canPress(_ direction: SwipeDirection, in surroundings: Surroundings) -> Bool {
        (isHolding || surroundings.isInside) && !isSettling && surroundings.canGo(direction)
    }

    private mutating func follow(_ gesture: Gesture, _ step: Step) -> Outcome {
        var gesture = gesture
        switch step.phase {
        case .changed, .began:
            gesture.dx += step.dx
            let travel = gesture.along(step.signed(gesture.dx))
            gesture.lastStep = gesture.along(step.signed(step.dx))
            gesture.peakTravel = max(gesture.peakTravel, travel)
            active = gesture
            return .moved(gesture.progress(travel))
        case .ended:
            return end(gesture, isCommitted: commits(gesture, travel: gesture.along(step.signed(gesture.dx))), isConsumed: true)
        case .cancelled:
            return end(gesture, isCommitted: false, isConsumed: true)
        default:
            return end(gesture, isCommitted: false, isConsumed: false)
        }
    }

    private func commits(_ gesture: Gesture, travel: CGFloat) -> Bool {
        if gesture.isOnStrip {
            return travel >= Self.stripCommit || (gesture.peakTravel >= Self.stripCommit && travel >= gesture.peakTravel * 0.6)
        }
        return travel >= Self.commit
            || (gesture.peakTravel >= Self.commit && travel >= gesture.peakTravel * 0.4)
            || (travel >= Self.flickTravel && gesture.lastStep >= Self.flickStep)
    }

    private mutating func end(_ gesture: Gesture, isCommitted: Bool, isConsumed: Bool) -> Outcome {
        active = nil
        if isConsumed {
            consumesMomentum = true
        }
        isSettling = gesture.isPage
        return .ended(gesture.direction, isPage: gesture.isPage, isCommitted: isCommitted, isConsumed: isConsumed)
    }

    private mutating func recognize(_ step: Step, in surroundings: Surroundings) -> Outcome {
        guard surroundings.isTrackingOn else { return .ignored }
        if step.phase == .mayBegin || (step.phase == .began && pending == nil) {
            pending = .zero
        }
        guard var moved = pending, step.phase == .began || step.phase == .changed || step.phase == .mayBegin else {
            pending = nil
            return .ignored
        }
        moved.width += step.dx
        moved.height += step.dy
        pending = moved
        if abs(moved.height) >= 8, abs(moved.height) >= abs(moved.width) {
            pending = nil
            return .ignored
        }
        let signed = step.signed(moved.width)
        let direction: SwipeDirection = signed > 0 ? .back : .forward
        if abs(moved.width) >= Self.start, surroundings.scrollsSideways(direction) {
            pending = nil
            return .ignored
        }
        let start = surroundings.isOnStrip ? Self.stripStart : Self.start
        let ratio = surroundings.isOnStrip ? Self.stripRatio : Self.ratio
        guard abs(moved.width) >= start, abs(moved.width) > abs(moved.height) * ratio else { return .ignored }
        pending = nil
        guard surroundings.canGo(direction) else { return .ignored }
        var gesture = Gesture(
            direction: direction, isPage: surroundings.isPageSwipe(direction), isOnStrip: surroundings.isOnStrip,
            dx: moved.width, peakTravel: 0, lastStep: 0
        )
        let travel = gesture.along(signed)
        gesture.peakTravel = max(0, travel)
        gesture.lastStep = gesture.along(step.signed(step.dx))
        active = gesture
        return .moved(gesture.progress(travel))
    }
}
#endif
