import AppKit
import RiverKit
import SwiftUI

@MainActor @Observable
final class EntryTags {
    private(set) var names: [String]
    private let library: Library
    private let id: Item.ID

    init(library: Library, entry: LibraryEntry) {
        self.library = library
        id = entry.id
        names = entry.topics
    }

    func add(_ name: String) {
        guard !names.contains(name) else { return }
        names.insert(name, at: 0)
        Task {
            do {
                try await library.tag(id, name)
            } catch {
                names.removeAll { $0 == name }
            }
        }
    }

    func remove(_ name: String) {
        guard let place = names.firstIndex(of: name) else { return }
        names.remove(at: place)
        Task {
            do {
                try await library.untag(id, name)
            } catch {
                names.insert(name, at: min(place, names.count))
            }
        }
    }
}

struct ItemFacts: View {
    let entry: LibraryEntry
    let picked: String?
    @Binding var isAddingTag: Bool
    let pick: (String) -> Void
    @State private var tags: EntryTags

    init(library: Library, entry: LibraryEntry, picked: String?, isAddingTag: Binding<Bool>, pick: @escaping (String) -> Void) {
        self.entry = entry
        self.picked = picked
        _isAddingTag = isAddingTag
        self.pick = pick
        _tags = State(initialValue: EntryTags(library: library, entry: entry))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let link = entry.link, let site = entry.site {
                FactRow(label: "Link") {
                    LinkValue(link: link, site: site)
                }
            }
            TagEditor(tags: tags.names, picked: picked, isAdding: $isAddingTag, pick: pick, add: tags.add, remove: tags.remove)
                .padding(.top, entry.site == nil ? 0 : 12)
        }
    }
}

struct TagStrip: View {
    let picked: String?
    @Binding var isAdding: Bool
    let pick: (String) -> Void
    @State private var tags: EntryTags

    init(library: Library, entry: LibraryEntry, picked: String?, isAdding: Binding<Bool>, pick: @escaping (String) -> Void) {
        self.picked = picked
        _isAdding = isAdding
        self.pick = pick
        _tags = State(initialValue: EntryTags(library: library, entry: entry))
    }

    var body: some View {
        HStack(spacing: 12) {
            Text("Tags")
                .font(.system(size: 13))
                .foregroundStyle(Palette.gray)
                .fixedSize()
            strip
        }
    }

    private var strip: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 5) {
                ZStack(alignment: .leading) {
                    if isAdding {
                        NewTagField(isAdding: $isAdding, add: tags.add)
                            .frame(width: 150)
                            .transition(.opacity)
                    } else {
                        Button("Add tag", systemImage: "plus") { isAdding = true }
                            .labelStyle(.iconOnly)
                            .buttonStyle(AddTagStyle())
                            .help("Add a tag")
                            .transition(.opacity)
                    }
                }
                .frame(width: isAdding ? 150 : TagPill.height, alignment: .leading)
                .clipped()
                ForEach(tags.names, id: \.self) { tag in
                    TagPill(tag: tag, isOn: tag == picked, pick: { pick(tag) }, remove: { tags.remove(tag) })
                }
            }
            .frame(height: Control.small)
        }
        .scrollIndicators(.never)
        .animation(.easeOut(duration: 0.2), value: isAdding)
        .animation(.easeOut(duration: 0.15), value: tags.names)
    }
}

private struct FactRow<Value: View>: View {
    let label: String
    @ViewBuilder let value: Value

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(label)
                .foregroundStyle(Palette.gray)
                .fixedSize()
                .frame(minHeight: 20)
            Spacer(minLength: 0)
            value
                .foregroundStyle(Palette.ink)
                .frame(minHeight: 20)
                .layoutPriority(1)
        }
        .font(.system(size: 13))
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Palette.line)
                .frame(height: 1)
        }
    }
}

struct SourceApp: View {
    let name: String
    let bundleID: String?
    let link: URL?
    @State private var appURL: URL?
    @State private var icon: NSImage?
    @State private var isHovered = false

    var body: some View {
        Group {
            if let appURL {
                Button {
                    open(in: appURL)
                } label: {
                    chip(opens: true)
                }
                .buttonStyle(.plain)
                .help(link == nil ? "Open \(name)" : "Open in \(name)")
                .onHover { isHovered = $0 }
            } else {
                chip(opens: false)
            }
        }
        .fixedSize()
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .task(id: bundleID) {
            appURL = bundleID.flatMap(AppIcons.url(for:))
            icon = bundleID.flatMap(AppIcons.icon(for:))
        }
    }

    private func chip(opens: Bool) -> some View {
        HStack(spacing: 5) {
            if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 14, height: 14)
            }
            Text(name)
                .lineLimit(1)
            if opens {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(isHovered ? 0.9 : 0.45)
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isHovered ? Palette.ink : Palette.body)
        .padding(.leading, icon == nil ? 7 : 4)
        .padding(.trailing, opens ? 6 : 7)
        .frame(height: TagPill.height)
        .background(isHovered ? Palette.hover : Palette.chip, in: TagPill.shape)
        .contentShape(.rect)
    }

    private func open(in appURL: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        if let link {
            NSWorkspace.shared.open([link], withApplicationAt: appURL, configuration: configuration)
        } else {
            NSWorkspace.shared.openApplication(at: appURL, configuration: configuration)
        }
    }
}

@MainActor
enum AppIcons {
    private static var urls: [String: URL] = [:]
    private static var icons: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    static func url(for bundleID: String) -> URL? {
        if let url = urls[bundleID] {
            return url
        }
        guard !missing.contains(bundleID), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        urls[bundleID] = url
        return url
    }

    static func icon(for bundleID: String) -> NSImage? {
        if let icon = icons[bundleID] {
            return icon
        }
        guard let url = url(for: bundleID) else {
            return nil
        }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        icons[bundleID] = icon
        return icon
    }
}

struct LinkValue: View {
    let link: URL
    let site: String

    var body: some View {
        HStack(spacing: 4) {
            Hovering { isHovered, _ in
                Button {
                    NSWorkspace.shared.open(link)
                } label: {
                    Text(site)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .underline(isHovered, color: Palette.gray.opacity(0.5))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open \(link.absoluteString) in your browser")
            }
            CopyButton(text: link.absoluteString, help: "Copy link")
                .padding(.trailing, -3)
        }
    }
}

struct CopyButton: View {
    let text: String
    let help: String
    @State private var isCopied = false

    var body: some View {
        Button(isCopied ? "Copied" : help, systemImage: isCopied ? "checkmark" : "square.on.square", action: copy)
            .buttonStyle(GlyphButtonStyle(tint: isCopied ? Palette.good : nil))
            .contentTransition(.symbolEffect(.replace))
            .help(help)
    }

    private func copy() {
        Clipboard.copy(text)
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            isCopied = false
        }
    }
}

private struct TagEditor: View {
    let tags: [String]
    let picked: String?
    @Binding var isAdding: Bool
    let pick: (String) -> Void
    let add: (String) -> Void
    let remove: (String) -> Void

    private static let spacing: CGFloat = 5
    private static let height = TagPill.height * 2 + spacing

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            ScrollView(.vertical) {
                WrappingRow(spacing: Self.spacing) {
                    ForEach(tags, id: \.self) { tag in
                        TagPill(tag: tag, isOn: tag == picked, pick: { pick(tag) }, remove: { remove(tag) })
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: Self.height)
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
            .overlay(alignment: .topLeading) {
                if tags.isEmpty {
                    Text("No tags yet")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray.opacity(0.7))
                        .frame(height: TagPill.height)
                }
            }
        }
        .animation(.easeOut(duration: 0.15), value: tags)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("Tags")
                .font(.system(size: 13))
                .foregroundStyle(Palette.gray)
                .fixedSize()
            Spacer(minLength: 0)
            ZStack(alignment: .trailing) {
                if isAdding {
                    NewTagField(isAdding: $isAdding, add: add)
                        .transition(.opacity)
                } else {
                    Button("Add tag", systemImage: "plus") { isAdding = true }
                        .labelStyle(.iconOnly)
                        .buttonStyle(AddTagStyle())
                        .help("Add a tag")
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: isAdding ? .infinity : TagPill.height, alignment: .trailing)
            .clipped()
        }
        .frame(height: Control.small)
        .clipped()
        .animation(.easeOut(duration: 0.2), value: isAdding)
    }
}

struct NewTagField: View {
    @Binding var isAdding: Bool
    var isTab = false
    var initial = ""
    let add: (String) -> Void
    @State private var draft = ""
    @FocusState private var isFocused: Bool
    @State private var clicks = ClickAway()

    var body: some View {
        HStack(spacing: 1) {
            Text("#")
                .foregroundStyle(Palette.gray)
            field
        }
            .font(isTab ? Control.strong : .system(size: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, isTab ? 11 : 2)
            .frame(height: isTab ? Control.height : Control.small)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Palette.faint)
                    .frame(height: 1)
                    .padding(.horizontal, isTab ? 11 : 0)
                    .padding(.bottom, isTab ? 3 : 1)
            }
            .contentShape(.rect)
            .onAppear {
                draft = initial
                Task { isFocused = true }
                clicks.start {
                    commit()
                    finish()
                }
            }
            .onDisappear(perform: clicks.stop)
            .onChange(of: isFocused) { _, focused in
                if !focused {
                    commit()
                    finish()
                }
            }
    }

    private var field: some View {
        TextField("", text: $draft)
            .textFieldStyle(.plain)
            .focusEffectDisabled()
            .foregroundStyle(Palette.ink)
            .focused($isFocused)
            .accessibilityLabel("New tag")
            .onSubmit {
                commit()
                if isTab {
                    finish()
                }
            }
            .onExitCommand(perform: finish)
    }

    private func commit() {
        let name = draft.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: "-")
        draft = ""
        guard !name.isEmpty else { return }
        add(name)
        isFocused = !isTab
    }

    private func finish() {
        draft = ""
        isAdding = false
    }
}

@MainActor
final class ClickAway {
    private var monitor: Any?

    func start(_ action: @escaping @MainActor () -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { event in
            MainActor.assumeIsolated {
                if !Self.isInEditedField(event) {
                    action()
                }
            }
            return event
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
    }

    private static func isInEditedField(_ event: NSEvent) -> Bool {
        guard let window = event.window, let editor = window.firstResponder as? NSTextView,
              let hit = window.contentView?.hitTest(event.locationInWindow) else { return false }
        if hit === editor {
            return true
        }
        guard let field = editor.delegate as? NSView else { return false }
        return hit.isDescendant(of: field)
    }
}

private struct TagPill: View {
    static let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
    static let height: CGFloat = 20

    let tag: String
    let isOn: Bool
    let pick: () -> Void
    let remove: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Button(action: pick) {
                Text("#\(tag)")
                    .lineLimit(1)
                    .padding(.leading, 7)
                    .padding(.trailing, 3)
                    .frame(height: Self.height)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Show everything tagged \(tag)")
            Button("Remove \(tag)", systemImage: "xmark", action: remove)
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .font(.system(size: 8, weight: .bold))
                .frame(width: 16, height: Self.height)
                .contentShape(.rect)
                .opacity(isOn ? 0.7 : isHovered ? 0.9 : 0.45)
                .padding(.trailing, 2)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(isOn ? Palette.page : isHovered ? Palette.ink : Palette.body)
        .background(isOn ? Palette.ink : isHovered ? Palette.hover : Palette.chip, in: Self.shape)
        .fixedSize()
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

private struct AddTagStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(isHovered ? Palette.ink : Palette.gray)
                .frame(width: TagPill.height, height: TagPill.height)
                .background(isHovered ? Palette.chip : .clear, in: TagPill.shape)
                .overlay(TagPill.shape.strokeBorder(Palette.faint, style: StrokeStyle(lineWidth: 1, dash: [2.5, 2])))
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
        }
    }
}

private struct GlyphButtonStyle: ButtonStyle {
    var tint: Color?

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered, _ in
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(tint ?? (isHovered ? Palette.ink : Palette.gray))
                .frame(width: 20, height: 20)
                .background(isHovered ? Palette.chip : .clear, in: Control.chip)
                .opacity(configuration.isPressed ? 0.6 : 1)
                .contentShape(.rect)
        }
    }
}

struct WrappingRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(of: subviews, within: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width.map { min($0, width) } ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(of: subviews, within: bounds.width) {
            var x = bounds.minX
            for place in row.members {
                let size = subviews[place].sizeThatFits(.unspecified)
                let fitted = CGSize(width: min(size.width, bounds.width), height: size.height)
                subviews[place].place(at: CGPoint(x: x, y: y + (row.height - fitted.height) / 2), proposal: ProposedViewSize(fitted))
                x += fitted.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(of subviews: Subviews, within limit: CGFloat) -> [(members: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(members: [Int], width: CGFloat, height: CGFloat)] = []
        for (place, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let width = min(size.width, limit)
            if let last = rows.last, last.width + spacing + width <= limit {
                rows[rows.count - 1] = (last.members + [place], last.width + spacing + width, max(last.height, size.height))
            } else {
                rows.append(([place], width, size.height))
            }
        }
        return rows
    }
}
