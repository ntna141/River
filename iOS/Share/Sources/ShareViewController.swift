import RiverKit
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
    @State private var source = ""
    @State private var link: SharedLink?
    @State private var attempt = 0
    @State private var error: String?
    @State private var saving = false
    @FocusState private var editing: Bool

    var body: some View {
        ZStack {
            Color.black.opacity(0.25).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text("Save to River")
                            .font(.headline)
                        Spacer()
                        if saving || (link == nil && error == nil) {
                            ProgressView().accessibilityLabel(saving ? "Saving" : "Reading link")
                        }
                    }
                    if !source.isEmpty {
                        Text(source)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    TextField("Add notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                        .focused($editing)
                        .disabled(saving)
                        .padding(12)
                        .background(.background, in: .rect(cornerRadius: 12))
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    HStack {
                        Button("Cancel", role: .cancel) { cancel() }
                        Spacer()
                        if error != nil && link == nil {
                            Button("Retry") { attempt += 1 }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button(saving ? "Saving…" : "Save") { save() }
                                .buttonStyle(.borderedProminent)
                                .disabled(link == nil)
                        }
                    }
                    .disabled(saving)
                }
                .padding(20)
                .frame(maxWidth: 380)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 24))
                .padding(16)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.center, for: .alignment)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .task(id: attempt) { await readLink() }
    }

    private func readLink() async {
        error = nil
        guard let items = context.inputItems as? [NSExtensionItem],
              let shared = await SharedLink.read(items) else {
            error = "Share a web link with River."
            return
        }
        link = shared
        let title = shared.page?.title ?? ""
        source = title.isEmpty ? shared.url.host() ?? shared.url.absoluteString : title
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
