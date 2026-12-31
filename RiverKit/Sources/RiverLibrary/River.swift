public import Foundation
import Gemmbeddings
public import Observation
import os
#if os(macOS)
import Security
#endif

@MainActor @Observable
public final class River {
    public enum ModelState: Equatable, Sendable {
        case idle
        case downloading(Double)
        case loading
        case ready
        case failed(String)
    }

    public enum SyncState: Equatable, Sendable {
        case off
        case active
        case syncing
        case failed(String)
    }

    public static var defaultCloudKitContainer: String {
        (Bundle.main.object(forInfoDictionaryKey: "RiverCloudContainer") as? String)
            .flatMap { $0.isEmpty ? nil : $0 } ?? "iCloud.app.syncedvector.river"
    }

    private static let log = Logger(subsystem: "River", category: "River")

    public let library: Library
    public private(set) var model = ModelState.idle
    public private(set) var pictureModel = ModelState.idle
    public private(set) var sync = SyncState.off

    private let source: ModelSource
    private let cloudKitContainer: String?
    private var isSyncStarted = false
    private var isSyncing = false
    private var lastSync: Date?
    private var startingSync: Task<Void, Never>?
    private var pushing: Task<Bool, Error>?
    private var preparing: Task<Void, Never>?
    private var addingPictures: Task<Void, Never>?

    public init(directory: URL, model source: ModelSource, cloudKitContainer: String? = nil) throws {
        library = try Library(directory: directory)
        self.source = source
        self.cloudKitContainer = cloudKitContainer
        Task { [library] in await library.startReading() }
    }

    public convenience init(cloudKitContainer: String? = River.defaultCloudKitContainer) throws {
        let directory = URL.applicationSupportDirectory.appendingPathComponent("River")
        let local = directory.appendingPathComponent("library")
        #if os(iOS)
        let library = try SharedLibrary().prepare(migrating: local)
        #else
        let library = local
        #endif
        try self.init(
            directory: library,
            model: .gemma(in: directory.appendingPathComponent("model")),
            cloudKitContainer: cloudKitContainer
        )
    }

    public static func handleBackgroundEvents(
        forSession identifier: String, completionHandler: @escaping @Sendable () -> Void
    ) -> Bool {
        ModelStore.handleBackgroundEvents(forSession: identifier, completionHandler: completionHandler)
    }

    private func startSync() async {
        if isSyncStarted { return }
        if startingSync == nil {
            startingSync = Task {
                await openSync()
                startingSync = nil
            }
        }
        await startingSync?.value
    }

    private func openSync() async {
        guard !isSyncStarted, let container = cloudKitContainer else { return }
        guard Self.hasCloudEntitlement(for: container) else {
            Self.log.notice("iCloud sync skipped: missing entitlement for \(container, privacy: .public)")
            return
        }
        do {
            try await library.startSync(cloudKitContainer: container)
            isSyncStarted = true
            sync = .active
        } catch {
            sync = .failed(SyncFailure.reason(for: error))
            Self.log.error("could not start iCloud sync: \(String(describing: error), privacy: .public)")
        }
    }

    @discardableResult
    public func pushChanges() async -> Bool {
        do {
            try Task.checkCancellation()
            try await library.refreshSharedChanges()
            await startSync()
            guard isSyncStarted, !isSyncing, pushing == nil, !Task.isCancelled else { return false }
            let upload = Task { try await library.pushChanges() }
            pushing = upload
            defer { pushing = nil }
            return try await withTaskCancellationHandler {
                try await upload.value
            } onCancel: {
                upload.cancel()
            }
        } catch {
            Self.log.error("iCloud upload failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    public func syncNow(quietly: Bool = false) async {
        #if os(iOS)
        do {
            try await library.refreshSharedChanges()
        } catch {
            Self.log.error("could not refresh the shared library: \(error.localizedDescription, privacy: .public)")
        }
        #endif
        await startSync()
        _ = await pushing?.result
        guard isSyncStarted, !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        if !quietly {
            sync = .syncing
        }
        do {
            try await library.syncNow()
            lastSync = Date()
            if sync != .active {
                sync = .active
            }
        } catch {
            if !quietly {
                sync = .failed(SyncFailure.reason(for: error))
            }
            Self.log.error("iCloud sync failed: \(String(describing: error), privacy: .public)")
        }
    }

    public func cleanUpDaily() async {
        do {
            while true {
                try await Task.sleep(for: .seconds(60))
                await cleanUp()
                try await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        } catch {}
    }

    private func cleanUp() async {
        await syncNow(quietly: true)
        let isCurrent = sync == .off || lastSync.map { $0.timeIntervalSinceNow > -60 * 60 } == true
        do {
            if isCurrent {
                try await library.deleteExpired()
            }
            try await library.sweepUnusedImages(deleting: isCurrent)
        } catch {
            Self.log.error("could not clean up: \(String(describing: error), privacy: .public)")
        }
    }

    public func prepareModel() async {
        if model == .ready { return }
        if preparing == nil {
            preparing = Task {
                await prepare()
                preparing = nil
            }
        }
        await preparing?.value
    }

    public func enteredBackground() async {
        await library.flushEmbedding()
        if let embedder = await library.embedder {
            await embedder.unload()
        }
    }

    public func embedInBackground() async {
        if model != .ready {
            do {
                guard let embedder = try await source.loadIfInstalled() else { return }
                await library.startEmbedding(with: embedder)
                model = .ready
                if embedder.embedPictures != nil {
                    pictureModel = .ready
                }
            } catch {
                Self.log.error("could not load model in background: \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        await library.flushEmbedding()
        if let embedder = await library.embedder {
            await embedder.unload()
        }
    }

    private static func hasCloudEntitlement(for container: String) -> Bool {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString, nil),
              let containers = value as? [String]
        else { return false }
        return containers.contains(container)
        #else
        return true
        #endif
    }

    private func prepare() async {
        do {
            if !source.isSetUp() {
                try await setUp(source.setUp) { self.model = $0 }
            }
            model = .loading
            let embedder = try await source.load()
            await library.startEmbedding(with: embedder)
            model = .ready
            if source.isSetUpForPictures() {
                pictureModel = .ready
            } else {
                preparePictureModel()
            }
        } catch {
            model = .failed(error.localizedDescription)
        }
    }

    public func preparePictureModel() {
        guard model == .ready, pictureModel != .ready, addingPictures == nil else { return }
        pictureModel = .loading
        addingPictures = Task {
            defer { addingPictures = nil }
            do {
                if !source.isSetUpForPictures() {
                    try await setUp(source.setUpPictures) { self.pictureModel = $0 }
                }
                pictureModel = .loading
                let embedder = try await source.load()
                let old = await library.embedder
                await library.startEmbedding(with: embedder)
                pictureModel = .ready
                await old?.unload()
            } catch {
                pictureModel = .failed(error.localizedDescription)
                Self.log.error("could not set up pictures: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func setUp(_ setup: ModelSource.Setup, update: @escaping (ModelState) -> Void) async throws {
        update(.downloading(0))
        let (steps, step) = AsyncStream.makeStream(of: ModelStore.SetupStep.self)
        let showing = Task {
            for await step in steps {
                switch step {
                case .downloading: update(.downloading(step.fraction))
                case .preparing: update(.loading)
                }
            }
        }
        var failure: (any Error)?
        do {
            try await setup { step.yield($0) }
        } catch {
            failure = error
        }
        step.finish()
        await showing.value
        if let failure {
            throw failure
        }
    }
}
