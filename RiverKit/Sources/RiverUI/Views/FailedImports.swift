import RiverDesign
import RiverLibrary
import SwiftUI

public struct FailedImports: View {
    private let insets: EdgeInsets
    private let review: () -> Void
    @Environment(\.importQueue) private var queue
    @State private var list = ImportList()

    public init(insets: EdgeInsets = EdgeInsets(), review: @escaping () -> Void) {
        self.insets = insets
        self.review = review
    }

    public var body: some View {
        let failed = list.jobs.filter(\.failed)
        ZStack {
            if !failed.isEmpty {
                HStack(spacing: 10) {
                    Label(Self.message(for: failed), systemImage: "exclamationmark.triangle")
                        .font(Toolbar.strong)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Review", action: review)
                        .buttonStyle(.quiet)
                }
                .padding(EdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 8))
                .floating()
                .accessibilityElement(children: .contain)
                .padding(insets)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.16), value: failed.isEmpty)
        .task { await list.watch(queue) }
    }

    static func message(for failed: [ImportQueue.Job]) -> String {
        if failed.count == 1 {
            "Could not save \(failed[0].label)"
        } else {
            "Could not save \(failed.count) items"
        }
    }
}

extension ImportQueue.Job {
    var label: String {
        url?.host() ?? url?.absoluteString ?? name ?? "an image"
    }
}
