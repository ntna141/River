import CoreGraphics
import Foundation
import ImageIO
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor
final class SocketLink {
    private var server: HelperServer?
    private var client: HelperClient?
    private var replies: [UUID: CheckedContinuation<HelperNoteReply?, Never>] = [:]
    private var pictures: [UUID: CheckedContinuation<Data?, Never>] = [:]
    private(set) lazy var notes = RemoteNotes(
        ask: { [weak self] in await self?.ask($0) },
        picture: { [weak self] in await self?.picture($0, maxSide: $1) }
    )

    init(_ library: Library) async throws {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-notes-\(UUID().uuidString.prefix(8)).sock")
        let host = NoteHost(library: library)
        let (connections, connected) = AsyncStream.makeStream(of: Void.self)
        let server = HelperServer(socket: socket, onConnect: { connected.yield() }) { [weak self] event in
            switch event {
            case .notchNote(let id, let request):
                await self?.server?.send(.notchNoteReply(requestID: id, await host.answer(request)))
            case .notchThumbnail(let id, let file, let maxSide):
                let data = await host.thumbnail(of: FileID(rawValue: file), maxSide: maxSide)
                await self?.server?.send(.notchThumbnailResult(requestID: id, fileID: file, maxSide: maxSide, data: data))
            default:
                break
            }
        }
        let client = HelperClient(socket: socket) { [weak self] in await self?.receive($0) }
        self.server = server
        self.client = client
        try await server.start()
        await client.connect()
        for await _ in connections { break }
    }

    func stop() async {
        await client?.disconnect()
        await server?.stop()
    }

    private func ask(_ request: HelperNoteRequest) async -> HelperNoteReply? {
        let id = UUID()
        return await withCheckedContinuation { continuation in
            replies[id] = continuation
            Task { await client?.send(.notchNote(requestID: id, request)) }
        }
    }

    private func picture(_ file: FileID, maxSide: Int) async -> CGImage? {
        let id = UUID()
        let data = await withCheckedContinuation { continuation in
            pictures[id] = continuation
            Task { await client?.send(.notchThumbnail(requestID: id, fileID: file.rawValue, maxSide: maxSide)) }
        }
        guard let data, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private func receive(_ command: HelperCommand) {
        switch command {
        case .notchNoteReply(let id, let reply): replies.removeValue(forKey: id)?.resume(returning: reply)
        case .notchThumbnailResult(let id, _, _, let data): pictures.removeValue(forKey: id)?.resume(returning: data)
        default: break
        }
    }
}
