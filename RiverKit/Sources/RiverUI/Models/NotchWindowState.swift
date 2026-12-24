public protocol NotchContent {
    static var search: Self { get }
    var isSearch: Bool { get }
    var isNewNote: Bool { get }
}

@MainActor
public struct NotchWindowState<Content: NotchContent> {
    public enum Phase: Equatable, Sendable {
        case hidden
        case preparing(isExpanded: Bool)
        case opening(isExpanded: Bool)
        case open
        case saving(isExpanded: Bool)
        case collapsing
    }

    public enum Shortcut: CaseIterable, Sendable {
        case search, newNote, last
    }

    public enum Answer: Sendable {
        case open, replace, dismiss
    }

    public enum FocusLoss: Sendable {
        case toRiver
        case toAnotherApp
        case toNothing(isPointerInside: Bool)
    }

    public private(set) var phase = Phase.hidden
    public private(set) var content = Content.search
    private var loading: Task<Void, Never>?
    private var motion: Task<Void, Never>?

    public init() {}

    public var isExpanded: Bool {
        switch phase {
        case .hidden, .collapsing: false
        case .preparing(let isExpanded), .opening(let isExpanded), .saving(let isExpanded): isExpanded
        case .open: true
        }
    }

    public var isActive: Bool {
        isPreparing || isShowing
    }

    public var isPreparing: Bool {
        if case .preparing = phase { true } else { false }
    }

    public var isShowing: Bool {
        switch phase {
        case .opening, .open: true
        case .hidden, .preparing, .saving, .collapsing: false
        }
    }

    public func answer(to shortcut: Shortcut) -> Answer {
        guard isActive else { return .open }
        switch shortcut {
        case .last: return .dismiss
        case .search where isPreparing: return .open
        case .newNote where isPreparing: return .dismiss
        case .search: return content.isSearch ? .dismiss : .replace
        case .newNote: return content.isNewNote ? .dismiss : .replace
        }
    }

    public func closes(after loss: FocusLoss) -> Bool {
        guard isActive else { return false }
        return switch loss {
        case .toRiver: true
        case .toAnotherApp: phase == .open
        case .toNothing(let isPointerInside): phase == .open && !isPointerInside
        }
    }

    public mutating func open() {
        stopLoading()
        stopMoving()
        phase = .preparing(isExpanded: isExpanded)
    }

    public mutating func load(_ work: @escaping @MainActor () async -> Void) {
        guard isActive else { return }
        stopLoading()
        loading = Task { await work() }
    }

    public mutating func show(_ content: Content) {
        guard isActive else { return }
        stopLoading()
        self.content = content
        if case .preparing(let isExpanded) = phase {
            phase = .opening(isExpanded: isExpanded)
        }
    }

    public mutating func move(_ work: @escaping @MainActor () async -> Void) {
        stopMoving()
        motion = Task { await work() }
    }

    public mutating func expand() {
        if case .opening = phase {
            phase = .opening(isExpanded: true)
        }
    }

    public mutating func settle() {
        if phase == .opening(isExpanded: true) {
            phase = .open
        }
    }

    public mutating func startClosing() {
        guard isActive else { return }
        stopLoading()
        stopMoving()
        phase = .saving(isExpanded: isExpanded)
    }

    public mutating func collapse() {
        if case .saving = phase {
            phase = .collapsing
        }
    }

    public mutating func hide() {
        if phase == .collapsing {
            phase = .hidden
            content = .search
        }
    }

    private mutating func stopLoading() {
        loading?.cancel()
        loading = nil
    }

    private mutating func stopMoving() {
        motion?.cancel()
        motion = nil
    }
}
