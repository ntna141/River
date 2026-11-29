import RiverKit
import SwiftUI

struct NotesList: View {
    private struct Row: Identifiable {
        let item: Item
        let snippet: String

        var id: Item.ID { item.id }
    }

    private struct Request: Equatable {
        static let page = 100

        var query = ""
        var limit = Request.page
    }

    let library: Library
    @Binding var selection: Item.ID?
    @State private var request = Request()
    @State private var rows: [Row] = []
    @State private var failure: String?

    var body: some View {
        List(rows, selection: $selection) { row in
            VStack(alignment: .leading, spacing: 3) {
                Text(row.item.title)
                    .font(.headline)
                    .lineLimit(1)
                let shown = row.snippet.isEmpty ? String(row.item.text.prefix(300)) : row.snippet
                let preview = (try? AttributedString(markdown: shown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                    .map { String($0.characters) } ?? shown
                if !preview.isEmpty {
                    Text(preview)
                        .lineLimit(2)
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    if let origin = row.item.origin {
                        Text(origin)
                            .lineLimit(1)
                    }
                    Spacer()
                    Text(row.item.createdAt, format: Calendar.current.isDateInToday(row.item.createdAt) ? .dateTime.hour().minute() : .dateTime.day().month())
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 2)
            .onAppear {
                if row.id == rows.last?.id, rows.count == request.limit {
                    request.limit += Request.page
                }
            }
        }
        .overlay {
            if let failure {
                ContentUnavailableView("Could not read the library", systemImage: "exclamationmark.triangle", description: Text(failure))
            } else if rows.isEmpty, request.query.isEmpty {
                ContentUnavailableView("No notes yet", systemImage: "tray", description: Text("Windows you catch appear here."))
            } else if rows.isEmpty {
                ContentUnavailableView.search(text: request.query)
            }
        }
        .searchable(text: $request.query, placement: .sidebar)
        .onChange(of: request.query) {
            request.limit = Request.page
        }
        .task(id: request) {
            for await _ in await library.updates() {
                await load(request)
            }
        }
    }

    private func load(_ request: Request) async {
        do {
            let found = request.query.allSatisfy(\.isWhitespace)
                ? try await library.items(limit: request.limit).map { Row(item: $0, snippet: "") }
                : try await library.search(request.query, limit: request.limit).map { Row(item: $0.item, snippet: $0.snippet) }
            if !Task.isCancelled {
                rows = found
                failure = nil
            }
        } catch {
            failure = error.localizedDescription
        }
    }
}
