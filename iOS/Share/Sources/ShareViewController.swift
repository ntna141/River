import RiverDesign
import RiverLibrary
import RiverUI
import RiverWeb
import SwiftUI
import UIKit

final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        guard let extensionContext else { return }
        isModalInPresentation = true
        let host = UIHostingController(rootView: ShareForm(context: extensionContext))
        addChild(host)
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
    }
}

private struct ShareForm: View {
    let context: NSExtensionContext

    @State private var notes = ""
    @State private var tags: [String] = []
    @State private var availableTags: [String] = []
    @State private var isPickingTags = false
    @State private var link: SharedLink?
    @State private var files: SharedFiles?
    @State private var text: SharedText?
    @State private var duplicates = 0
    @State private var attempt = 0
    @State private var error: String?
    @State private var saving = false
    @FocusState private var editing: Bool

    private var hasContent: Bool { link != nil || files != nil || text != nil }

    private var canSave: Bool {
        hasContent && !saving && (text == nil || !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private var isUnreadable: Bool {
        !hasContent && error != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Save to River", close: cancel)
                .disabled(saving)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    source
                    if let error, hasContent {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)
                    }
                    if duplicates == 0 {
                        SettingsDivider()
                        notesField
                        SettingsDivider()
                        tagsField
                    }
                }
                .padding(EdgeInsets(top: 10, leading: 24, bottom: 24, trailing: 24))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                action
                    .buttonStyle(WideButtonStyle())
                    .padding(EdgeInsets(top: 12, leading: 24, bottom: 12, trailing: 24))
                    .background(Palette.raised)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .task(id: attempt) { await readInput() }
        .task {
            if let found = try? await ShareImports.shared.tags() { availableTags = found }
        }
        .sheet(isPresented: $isPickingTags) {
            ShareTagSheet(tags: $tags, available: $availableTags)
        }
    }

    @ViewBuilder private var action: some View {
        if duplicates > 0 {
            Button("Done", systemImage: "checkmark") { context.completeRequest(returningItems: nil) }
        } else if isUnreadable {
            Button("Retry", systemImage: "arrow.clockwise") { attempt += 1 }
        } else {
            Button(saving ? "Saving…" : "Save", systemImage: "bookmark", action: save)
                .disabled(!canSave)
        }
    }

    private var source: some View {
        HStack(spacing: 12) {
            IconTile(symbol: sourceSymbol, tint: isUnreadable ? .orange : .blue)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(!hasContent && !isUnreadable ? Palette.gray : Palette.ink)
                    .lineLimit(2)
                if let detail {
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.gray)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if saving || (!hasContent && error == nil) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(saving ? "Saving" : "Reading shared content")
            }
        }
    }

    private var sourceSymbol: String {
        if isUnreadable { return "exclamationmark.triangle" }
        if let files { return files.areImages ? "photo" : "doc" }
        if text != nil { return "doc.text" }
        return "link"
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text != nil ? "Note" : "Notes")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.gray)
            TextField(
                text != nil ? "Note" : "Notes", text: $notes,
                prompt: Text(text != nil ? "Write a note" : "Add a note").foregroundStyle(Palette.gray.opacity(0.6)),
                axis: .vertical
            )
            .plainTextInput(autocorrection: true)
            .font(.system(size: 14))
            .lineSpacing(5)
            .foregroundStyle(Palette.body)
            .lineLimit(4...)
            .focused($editing)
            .disabled(saving)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onTapGesture { editing = true }
    }

    private var tagsField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tags")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.gray)
            TagChipRow(
                tags: tags,
                title: "Add tag",
                collapsesTitle: true,
                add: {
                    editing = false
                    isPickingTags = true
                },
                remove: { tag in tags.removeAll { $0 == tag } }
            )
        }
        .disabled(saving)
    }

    private var title: String {
        if let files {
            let noun = files.areImages ? "image" : "file"
            return files.count == 1 ? (files.areImages ? nil : files.name) ?? "1 \(noun)" : "\(files.count) \(noun)s"
        }
        if text != nil { return "New note" }
        guard let link else { return isUnreadable ? "Cannot read shared content" : "Reading shared content…" }
        let title = link.page?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? host : title
    }

    private var detail: String? {
        if let files {
            if duplicates > 0 { return "\(duplicates) already in River or queued." }
            return files.count == 1 ? "River will import this \(files.areImages ? "image" : "file")." : "Notes apply to each new \(files.areImages ? "image" : "file")."
        }
        if text != nil { return "Saves as a note in your library." }
        guard let link else { return error }
        let address = link.url.absoluteString.replacing(/^https?:\/\/(www\.)?/, with: "").replacing(/\/$/, with: "")
        if link.page?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { return host }
        return address == host ? nil : address
    }

    private var host: String {
        guard let link else { return "" }
        return link.url.host()?.replacing(/^www\./, with: "") ?? link.url.absoluteString
    }

    private func readInput() async {
        error = nil
        let items = context.inputItems as? [NSExtensionItem] ?? []
        let found = SharedFiles(items)
        if let shared = await SharedLink.read(items, includeText: found == nil) {
            link = shared
            if notes.isEmpty, !shared.notes.isEmpty { notes = shared.notes }
        } else if let found {
            files = found
        } else if let shared = await SharedText.read(items) {
            text = shared
            if notes.isEmpty { notes = shared.text }
        } else {
            error = "Share a web link, text, an image or a file with River."
        }
    }

    private func cancel() {
        context.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func save() {
        guard canSave else { return }
        editing = false
        saving = true
        error = nil
        Task {
            do {
                if let link {
                    let queue = try await ShareImports.shared.open()
                    let id = try await queue.enqueue(link, notes: notes, tags: tags)
                    keepRunning { try await queue.waitForLink(id) }
                } else if let files {
                    let queue = try await ShareImports.shared.open()
                    let added = try await files.enqueue(in: queue, notes: notes, tags: tags)
                    if added > 0 {
                        await ShareSync.scheduleImports()
                        await ShareSync.schedule()
                        keepRunning { try await queue.saveThenRead() }
                    }
                    if added < files.count {
                        duplicates = files.count - added
                        saving = false
                        return
                    }
                } else if text != nil {
                    let body = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                    try await ShareImports.shared.saveNote(body, tags: Set(tags))
                    await ShareSync.schedule()
                }
                context.completeRequest(returningItems: nil)
            } catch {
                saving = false
                self.error = error.localizedDescription
            }
        }
    }
}

private struct ShareTagSheet: View {
    @Binding var tags: [String]
    @Binding var available: [String]

    var body: some View {
        TagPickerSheet(
            names: tags,
            available: available,
            add: { tag in if !tags.contains(tag) { tags.append(tag) } },
            remove: { tag in tags.removeAll { $0 == tag } }
        )
        .task {
            if let found = try? await ShareImports.shared.tags() { available = found }
        }
    }
}

private func keepRunning(_ work: @escaping @Sendable () async throws -> Void) {
    let running = DispatchGroup()
    running.enter()
    let task = Task {
        defer { running.leave() }
        try await work()
    }
    ProcessInfo.processInfo.performExpiringActivity(withReason: "Saving shared items") { isExpired in
        if isExpired { task.cancel() }
        running.wait()
    }
}

private actor ShareImports {
    static let shared = ShareImports()
    private var library: Library?
    private var queue: ImportQueue?

    func tags() async throws -> [String] {
        try await openLibrary().createdTags()
    }

    func saveNote(_ text: String, tags: Set<String>) async throws {
        try await openLibrary().add(text, tags: tags, kind: .note)
    }

    func open() throws -> ImportQueue {
        if let queue { return queue }
        let opened = ImportQueue(library: try openLibrary()) {
            await ShareSync.schedule()
        }
        queue = opened
        return opened
    }

    private func openLibrary() throws -> Library {
        if let library { return library }
        let opened = try SharedLibrary().openForExtension()
        library = opened
        return opened
    }
}
