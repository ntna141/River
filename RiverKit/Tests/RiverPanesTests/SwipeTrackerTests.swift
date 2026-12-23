#if os(macOS)
import AppKit
import Testing
@testable import RiverPanes

@Suite struct SwipeTrackerTests {
    private static func surroundings(
        back: Bool = true, forward: Bool = true, isPage: Bool = false, isOnStrip: Bool = false, isInside: Bool = true, scrolls: Bool = false
    ) -> SwipeTracker.Surroundings {
        SwipeTracker.Surroundings(
            canGoBack: back, canGoForward: forward, isInside: isInside, isOnStrip: isOnStrip, isTrackingOn: true,
            isPageSwipe: { _ in isPage }, scrollsSideways: { _ in scrolls }
        )
    }

    private func swipe(
        _ steps: [(CGFloat, CGFloat)], in surroundings: SwipeTracker.Surroundings = surroundings(), isInverted: Bool = true
    ) -> SwipeTracker.Outcome {
        var tracker = SwipeTracker()
        for (index, (dx, dy)) in steps.enumerated() {
            _ = tracker.scroll(SwipeTracker.Step(phase: index == 0 ? .began : .changed, dx: dx, dy: dy, isInverted: isInverted), in: surroundings)
        }
        return tracker.scroll(SwipeTracker.Step(phase: .ended, isInverted: isInverted), in: surroundings)
    }

    private func ended(_ direction: SwipeDirection, isPage: Bool = false, isCommitted: Bool) -> SwipeTracker.Outcome {
        .ended(direction, isPage: isPage, isCommitted: isCommitted, isConsumed: true)
    }

    @Test func aSwipeCommitsAfterEnoughTravel() {
        #expect(swipe([(4, 0), (5, 0), (6, 0)]) == ended(.back, isCommitted: true))
        #expect(swipe([(-4, 0), (-5, 0), (-6, 0)]) == ended(.forward, isCommitted: true))
        #expect(swipe([(4, 0), (5, 0), (6, 0)], isInverted: false) == ended(.forward, isCommitted: true))
        #expect(swipe([(4, 0), (6, 0), (4, 0), (1, 0)]) == ended(.back, isCommitted: true))
        #expect(swipe([(4, 0), (6, 0), (2, 0), (1, 0)]) == ended(.back, isCommitted: false))
        #expect(swipe([(4, 0), (1, 0)]) == ended(.back, isCommitted: false))
        #expect(swipe([(4, 0), (4, 0)]) == ended(.back, isCommitted: true))
        #expect(swipe([(4, 0), (36, 0), (-20, 0)]) == ended(.back, isCommitted: true))
        #expect(swipe([(4, 0), (36, 0), (-35, 0)]) == ended(.back, isCommitted: false))
        #expect(swipe([(4, 0), (30, 0)], in: Self.surroundings(isPage: true)) == ended(.back, isPage: true, isCommitted: true))
    }

    @Test func otherScrollingIsLeftAlone() {
        #expect(swipe([(3, 12), (30, 0)]) == .ignored)
        #expect(swipe([(4, 3.5), (0, 0)]) == .ignored)
        #expect(swipe([(4, 0), (30, 0)], in: Self.surroundings(scrolls: true)) == .ignored)
        #expect(swipe([(4, 0), (30, 0)], in: Self.surroundings(back: false)) == .ignored)
        #expect(swipe([(4, 0), (30, 0)], in: Self.surroundings(isInside: false)) == .ignored)
    }

    @Test func theStripNeedsALongerSwipe() {
        let strip = Self.surroundings(isOnStrip: true)
        #expect(swipe([(4, 0), (12, 0)], in: strip) == .ignored)
        #expect(swipe([(10, 0), (40, 0)], in: strip) == ended(.back, isCommitted: false))
        #expect(swipe([(10, 0), (60, 0)], in: strip) == ended(.back, isCommitted: true))
    }

    @Test func everyGestureEndsOnceAndNothingLeaksThrough() {
        var kinds = (moved: 0, ended: 0, ignored: 0)
        for seed in 1...2000 as ClosedRange<UInt64> {
            var dice = Dice(state: seed)
            var tracker = SwipeTracker()
            var direction: SwipeDirection?
            for _ in 0..<40 {
                func chance(_ sides: Int) -> Bool { Int.random(in: 0..<sides, using: &dice) == 0 }
                let around = Self.surroundings(
                    back: !chance(4), forward: !chance(4), isPage: chance(2), isOnStrip: chance(3), isInside: !chance(6), scrolls: chance(6)
                )
                let phases: [NSEvent.Phase] = [.mayBegin, .began, .changed, .changed, .changed, .changed, .ended, .cancelled, .stationary, []]
                let momenta: [NSEvent.Phase] = [.began, .changed, .ended]
                let step = SwipeTracker.Step(
                    phase: phases.randomElement(using: &dice)!, momentum: chance(6) ? momenta.randomElement(using: &dice)! : [],
                    dx: CGFloat.random(in: -20...20, using: &dice), dy: CGFloat.random(in: -6...6, using: &dice), isInverted: true
                )
                let wasSettling = tracker.isSettling
                let wasHolding = tracker.isHolding
                switch tracker.scroll(step, in: around) {
                case .moved(let amount):
                    kinds.moved += 1
                    #expect(abs(amount) <= 1 && step.momentum.isEmpty)
                    if direction == nil {
                        direction = amount > 0 ? .back : .forward
                        #expect(!wasSettling && (wasHolding || around.isInside) && (amount > 0 ? around.canGoBack : around.canGoForward))
                    }
                    #expect(amount == 0 || (amount > 0) == (direction == .back))
                case .ended(let way, let isPage, let isCommitted, let isConsumed):
                    kinds.ended += 1
                    #expect(way == direction && tracker.isSettling == isPage && tracker.isHolding == isConsumed)
                    #expect(!isCommitted || step.phase == .ended)
                    direction = nil
                case .ignored:
                    kinds.ignored += 1
                    #expect(direction == nil || !step.momentum.isEmpty)
                case .consumed:
                    #expect(!step.momentum.isEmpty)
                }
                if tracker.isSettling, chance(3) {
                    tracker.settled()
                }
            }
        }
        #expect(kinds.moved > 5000 && kinds.ended > 1000 && kinds.ignored > 5000)
    }
}
#endif
