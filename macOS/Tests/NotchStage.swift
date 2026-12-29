import AppKit
import RiverHelperLink
import RiverLibrary
import RiverUI

@MainActor final class NotchStage {
    let directory: URL
    let river: River
    let helper: HelperBridge
    let service: NotchService
    private(set) var bridge: NotchBridge!
    private var client: HelperClient!

    var library: Library { river.library }

    init() async throws {
        prepareApp()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8))")
        river = try River(directory: directory, model: .missing)
        helper = HelperBridge(socketURL: directory.appendingPathComponent("h.sock"))
        service = NotchService(river: river, helper: helper, imports: ImportQueue(library: river.library))
        let (connections, connected) = AsyncStream.makeStream(of: Void.self)
        let endEditing = helper.onHelperConnect
        helper.onHelperConnect = {
            endEditing()
            connected.yield()
        }
        helper.start { [weak self] in self?.answer($0) }
        let socket = directory.appendingPathComponent("h.sock")
        _ = try await eventually { FileManager.default.fileExists(atPath: socket.path) }
        let client = HelperClient(socket: socket) { [weak self] command in
            await MainActor.run { self?.bridge.handle(command) }
        }
        self.client = client
        bridge = NotchBridge { event in
            Task { await client.send(event) }
        }
        await client.connect()
        for await _ in connections { break }
    }

    private func answer(_ event: HelperEvent) {
        switch event {
        case .notchSearch(let id, let query, let tag, let origin, let limit):
            service.search(requestID: id, query: query, tag: tag, origin: origin, limit: limit)
        case .notchThumbnail(let id, let file, let maxSide):
            service.thumbnail(requestID: id, fileID: file, maxSide: maxSide)
        case .notchNote(let id, let request):
            service.note(requestID: id, request)
        case .notchChange(let id, let change):
            service.change(requestID: id, change)
        default:
            break
        }
    }

    func close() async {
        service.stop()
        await client.disconnect()
        helper.stop()
        try? FileManager.default.removeItem(at: directory)
    }
}
