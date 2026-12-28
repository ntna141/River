#if os(macOS)
import AppKit
import RiverDesign
import SwiftUI

@MainActor
final class GridCardItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("GridCardItem")

    private let cardView = GridCardView()

    override func loadView() {
        view = cardView
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        cardView.prepareForReuse()
    }

    func configure(
        entry: GridCard, style: CardStyle, pictures: CardPictures, query: String, tag: String?, isLoading: Bool,
        isSelected: Bool, hasSelection: Bool, actions: GridCardView.Actions
    ) {
        cardView.configure(
            entry: entry, style: style, pictures: pictures, query: query, tag: tag, isLoading: isLoading,
            isSelected: isSelected, hasSelection: hasSelection, actions: actions
        )
    }

    func setLifted(_ isLifted: Bool) {
        cardView.setLifted(isLifted)
    }

    func restyle(_ style: CardStyle) {
        cardView.restyle(style)
    }

    func hover(at localPoint: NSPoint?) {
        cardView.hover(at: localPoint)
    }

    func willDisplay() {
        cardView.willDisplay()
    }

    func didEndDisplaying() {
        cardView.didEndDisplaying()
    }

    func cacheImage() {
        cardView.cacheImage()
    }
}

@MainActor
final class NewNoteGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("NewNoteGridItem")

    private(set) var hosting: NSHostingView<NewNoteCard>?
    private var action: () -> Void = {}

    override func loadView() {
        view = StillView()
    }

    func configure(action: @escaping () -> Void) {
        self.action = action
        if hosting != nil {
            return
        }
        let hosting = NSHostingView(rootView: NewNoteCard { [weak self] in self?.action() })
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

@MainActor
final class MoreGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("MoreGridItem")

    private(set) var hosting: NSHostingView<MoreCard>?

    override func loadView() {
        view = StillView()
    }

    func configure(_ card: MoreCard) {
        if let hosting {
            hosting.rootView = card
            return
        }
        let hosting = NSHostingView(rootView: card)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

@MainActor
final class NoMatchesGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("NoMatchesGridItem")

    private(set) var hosting: NSHostingView<NoMatchesNotice>?

    override func loadView() {
        view = StillView()
    }

    func configure(query: String) {
        let notice = NoMatchesNotice(query: query.trimmingCharacters(in: .whitespaces))
        if let hosting {
            hosting.rootView = notice
            return
        }
        let hosting = NSHostingView(rootView: notice)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

public struct NoMatchesNotice: View {
    public let query: String

    public init(query: String) {
        self.query = query
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("No exact matches")
                .font(.system(size: 32, weight: .bold))
                .kerning(-1.1)
            Text("Nothing directly mentions \(Text(query).foregroundStyle(.primary)).")
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 46)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

struct SimilarHeader: View {
    let count: Int
    let isLoading: Bool
    let action: (title: String, expanded: Bool, perform: () -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let action {
                Button(action: action.perform) {
                    HStack(spacing: 4) {
                        Text(action.title)
                        Image(systemName: action.expanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.quiet)
                .font(.system(size: 12, weight: .medium))
                .frame(maxWidth: .infinity)
                .padding(.bottom, 16)
            }
            SectionTitle("Similar", count: count, isLoading: isLoading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }
}

@MainActor
final class SimilarHeaderGridItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("SimilarHeaderGridItem")

    private(set) var hosting: NSHostingView<SimilarHeader>?

    override func loadView() {
        view = StillView()
    }

    func configure(_ header: SimilarHeader) {
        if let hosting {
            hosting.rootView = header
            return
        }
        let hosting = NSHostingView(rootView: header)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        hosting.frame = view.bounds
        hosting.autoresizingMask = [.width, .height]
        view.addSubview(hosting)
        self.hosting = hosting
    }
}

private final class StillView: NSView {
    override func animation(forKey key: NSAnimatablePropertyKey) -> Any? {
        nil
    }
}
#endif
