import Foundation
import ImageIO
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor
final class NoteWire {
    let host: NoteHost
    private(set) var notes: RemoteNotes!
    private(set) var asked: [HelperNoteRequest] = []
    var intercept: (HelperNoteRequest) async -> HelperNoteReply? = { _ in nil }
    private var relay: Task<Void, Never>?

    init(_ library: Library) {
        host = NoteHost(library: library)
        notes = RemoteNotes(
            ask: { [weak self] in await self?.pass($0) },
            picture: { [weak self] in await self?.picture($0, maxSide: $1) }
        )
        relay = Task { [weak notes] in
            for await _ in await library.updates() {
                notes?.changed()
            }
        }
    }

    deinit {
        relay?.cancel()
    }

    private func pass(_ request: HelperNoteRequest) async -> HelperNoteReply? {
        asked.append(request)
        guard case .notchNote(_, let received)? = Self.sent(HelperEvent.notchNote(requestID: UUID(), request)) else { return nil }
        let reply: HelperNoteReply = if let answer = await intercept(received) { answer } else { await host.answer(received) }
        guard case .notchNoteReply(_, let delivered)? = Self.sent(HelperCommand.notchNoteReply(requestID: UUID(), reply)) else {
            return nil
        }
        return delivered
    }

    private func picture(_ file: FileID, maxSide: Int) async -> CGImage? {
        let data = await host.thumbnail(of: file, maxSide: maxSide)
        let reply = HelperCommand.notchThumbnailResult(requestID: UUID(), fileID: file.rawValue, maxSide: maxSide, data: data)
        guard case .notchThumbnailResult(_, _, _, let delivered?)? = Self.sent(reply),
              let source = CGImageSourceCreateWithData(delivered as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func sent<Message: Codable>(_ message: Message) -> Message? {
        guard var buffer = try? HelperFrame.encode(message), let payload = HelperFrame.take(from: &buffer) else { return nil }
        return try? JSONDecoder().decode(Message.self, from: payload)
    }
}

enum Route: CaseIterable, Sendable {
    case direct, notch

    @MainActor func open(_ library: Library, _ body: @MainActor (any NoteStore) async throws -> Void) async throws {
        switch self {
        case .direct:
            try await body(library)
        case .notch:
            let wire = NoteWire(library)
            try await body(wire.notes)
            withExtendedLifetime(wire) {}
        }
    }
}
