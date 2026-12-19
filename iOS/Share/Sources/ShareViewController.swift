import RiverKit
import RiverUI
import RiverWebKit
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
    @State private var link: SharedLink?
    @State private var attempt = 0
    @State private var error: String?
    @State private var saving = false
    @FocusState private var editing: Bool

    private var isUnreadable: Bool {
        link == nil && error != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Save to River", close: cancel)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    source
                    if let error, link != nil {
                        Text(error)
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.danger)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)
                    }
                    SettingsDivider()
                    notesField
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
        .task(id: attempt) { await readLink() }
    }

    @ViewBuilder private var action: some View {
        if isUnreadable {
            Button("Retry", systemImage: "arrow.clockwise") { attempt += 1 }
        } else {
            Button(saving ? "Saving…" : "Save", systemImage: "checkmark", action: save)
                .disabled(link == nil || saving)
        }
    }

    private var source: some View {
        HStack(spacing: 12) {
            IconTile(symbol: isUnreadable ? "exclamationmark.triangle" : "link", tint: isUnreadable ? .orange : .blue)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(link == nil && !isUnreadable ? Palette.gray : Palette.ink)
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
            if saving || (link == nil && error == nil) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(saving ? "Saving" : "Reading link")
            }
        }
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Notes")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Palette.gray)
            TextField(
                "Notes", text: $notes, prompt: Text("Add a note").foregroundStyle(Palette.gray.opacity(0.6)), axis: .vertical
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

    private var title: String {
        guard let link else { return isUnreadable ? "No link found" : "Reading link…" }
        let title = link.page?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? host : title
    }

    private var detail: String? {
        guard let link else { return error }
        let address = link.url.absoluteString.replacing(/^https?:\/\/(www\.)?/, with: "").replacing(/\/$/, with: "")
        if link.page?.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false { return host }
        return address == host ? nil : address
    }

    private var host: String {
        guard let link else { return "" }
        return link.url.host()?.replacing(/^www\./, with: "") ?? link.url.absoluteString
    }

    private func readLink() async {
        error = nil
        guard let items = context.inputItems as? [NSExtensionItem],
              let shared = await SharedLink.read(items) else {
            error = "Share a web link with River."
            return
        }
        link = shared
    }

    private func cancel() {
        context.cancelRequest(withError: CocoaError(.userCancelled))
    }

    private func save() {
        guard let link, !saving else { return }
        editing = false
        saving = true
        error = nil
        Task {
            do {
                let queue = try await ShareDownloads.shared.open()
                try await queue.enqueue(link, notes: notes)
                context.completeRequest(returningItems: nil)
            } catch {
                saving = false
                self.error = error.localizedDescription
            }
        }
    }
}

private struct WideButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hovering { _, isEnabled in
            configuration.label
                .labelStyle(ActionLabelStyle())
                .font(Toolbar.strong)
                .lineLimit(1)
                .foregroundStyle(isEnabled ? Palette.ink : Palette.gray)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background {
                    if isEnabled {
                        Toolbar.shape
                            .fill(Palette.raised)
                            .shadow(color: Palette.lift, radius: 3, y: 1)
                        Toolbar.shape
                            .strokeBorder(Palette.edge)
                    } else {
                        Toolbar.shape
                            .fill(Palette.chip)
                    }
                }
                .opacity(configuration.isPressed ? 0.7 : 1)
                .contentShape(Toolbar.shape)
        }
    }
}

private actor ShareDownloads {
    static let shared = ShareDownloads()
    private var queue: DownloadQueue?

    func open() throws -> DownloadQueue {
        if let queue { return queue }
        let opened = DownloadQueue(library: try SharedLibrary().openForExtension()) {
            await ShareSync.schedule()
        }
        queue = opened
        return opened
    }
}
