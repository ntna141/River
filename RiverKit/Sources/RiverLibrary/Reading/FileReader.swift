import CoreGraphics
import Foundation
import GRDB

actor FileReader {
    private weak var library: Library?
    private let recognize: @Sendable (CGImage) async throws -> String
    private var skipped = Set<FileID>()
    private var updates: Task<Void, Never>?
    private var active: Task<Void, Never>?
    private var dirty = false
    private var interrupted: UnreadFile?

    init(library: Library, recognize: @escaping @Sendable (CGImage) async throws -> String) {
        self.library = library
        self.recognize = recognize
    }

    deinit {
        updates?.cancel()
        active?.cancel()
    }

    func start(listeningTo updates: AsyncStream<Void>) {
        self.updates = Task(priority: .utility) { [weak self] in
            for await _ in updates {
                await self?.wakeUp()
            }
        }
    }

    func stop() {
        updates?.cancel()
        active?.cancel()
    }

    private func wakeUp() {
        dirty = true
        guard active == nil else { return }
        active = Task(priority: .utility) { [weak self] in
            await self?.loop()
        }
    }

    private func loop() async {
        defer { active = nil }
        while dirty, !Task.isCancelled {
            dirty = false
            while !Task.isCancelled, await readNext() {}
        }
    }

    private func readNext() async -> Bool {
        guard let library, !DatabaseAccess.shared.isSuspended else { return false }
        let skipped = skipped
        let unread: UnreadFile
        do {
            if let interrupted {
                try await library.cancelReading(interrupted)
                self.interrupted = nil
            }
            guard let next = try await library.read({ try UnreadFile.first($0, skipping: skipped) }) else { return false }
            unread = next
        } catch {
            log.error("could not look for unread files: \(error.localizedDescription, privacy: .public)")
            return false
        }
        do {
            try await library.beginReading(unread)
        } catch let error as DatabaseError where error.isInterruptionError {
            return false
        } catch {
            self.skipped.insert(unread.file)
            log.error("could not record a file read attempt: \(error.localizedDescription, privacy: .public)")
            return true
        }
        do {
            let read: ReadPages
            do {
                read = try await unread.read(at: library.location(unread.file), recognize: recognize)
                if read.isUnsupported { self.skipped.insert(unread.file) }
            } catch {
                try Task.checkCancellation()
                log.error("could not read a file: \(String(describing: error), privacy: .public)")
                self.skipped.insert(unread.file)
                read = ReadPages(next: unread.next, recognized: unread.recognized)
            }
            try Task.checkCancellation()
            try await library.save(read, of: unread)
        } catch let error as DatabaseError where error.isInterruptionError {
            interrupted = unread
            self.skipped.remove(unread.file)
            return false
        } catch is CancellationError {
            try? await library.cancelReading(unread)
            return false
        } catch {
            self.skipped.insert(unread.file)
            log.error("could not keep the text of a file: \(error.localizedDescription, privacy: .public)")
        }
        return true
    }
}
