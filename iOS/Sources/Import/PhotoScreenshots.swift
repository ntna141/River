import Foundation
import Photos
import RiverCore

enum PhotoAccess: Equatable {
    case full, limited, denied, undetermined
}

enum PhotoScreenshots {
    enum Failure: Error {
        case missing
        case unreadable
        case unavailable
    }

    static let reader = ScreenshotReader(list: candidates, changes: changes, load: data)

    private static let listing = DispatchQueue(label: "River.PhotoScreenshots.listing", qos: .userInitiated)
    private static let loading = DispatchQueue(
        label: "River.PhotoScreenshots.loading", qos: .utility, attributes: .concurrent
    )
    private static let batch = 2000

    static var access: PhotoAccess {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .undetermined
        default: .denied
        }
    }

    static func requestAccess() async -> PhotoAccess {
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return access
    }

    static func candidates(taken: DateInterval?) async throws -> [ScreenshotCandidate] {
        await withCheckedContinuation { continuation in
            listing.async { continuation.resume(returning: list(taken: taken)) }
        }
    }

    static func changes(mark: Data?, since: Date) async throws -> ScreenshotChanges {
        try await withCheckedThrowingContinuation { continuation in
            listing.async { continuation.resume(with: Result { try changed(mark: mark, since: since) }) }
        }
    }

    static func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        Watcher(changed)
    }

    static func data(of id: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            loading.async { continuation.resume(with: Result { try read(id) }) }
        }
    }

    private final class Watcher: NSObject, PHPhotoLibraryChangeObserver {
        private let changed: @Sendable () -> Void

        init(_ changed: @escaping @Sendable () -> Void) {
            self.changed = changed
            super.init()
            PHPhotoLibrary.shared().register(self)
        }

        deinit {
            PHPhotoLibrary.shared().unregisterChangeObserver(self)
        }

        func photoLibraryDidChange(_ change: PHChange) {
            changed()
        }
    }

    private static func screenshots(taken: DateInterval? = nil) -> PHFetchOptions {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        var filters = [
            NSPredicate(format: "(mediaSubtypes & %ld) != 0", Int(PHAssetMediaSubtype.photoScreenshot.rawValue)),
        ]
        if let taken {
            filters.append(NSPredicate(
                format: "creationDate >= %@ AND creationDate <= %@", taken.start as NSDate, taken.end as NSDate
            ))
        }
        options.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: filters)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        return options
    }

    private static func list(taken: DateInterval?) -> [ScreenshotCandidate] {
        candidates(in: PHAsset.fetchAssets(with: .image, options: screenshots(taken: taken)))
    }

    private static func changed(mark: Data?, since: Date) throws -> ScreenshotChanges {
        guard [.full, .limited].contains(access), PHPhotoLibrary.shared().unavailabilityReason == nil else {
            throw Failure.unavailable
        }
        let current = try? NSKeyedArchiver.archivedData(
            withRootObject: PHPhotoLibrary.shared().currentChangeToken, requiringSecureCoding: true
        )
        if let mark,
           let token = try? NSKeyedUnarchiver.unarchivedObject(ofClass: PHPersistentChangeToken.self, from: mark),
           let added = try added(since: token)
        {
            let found = added.isEmpty
                ? []
                : candidates(in: PHAsset.fetchAssets(withLocalIdentifiers: added, options: screenshots()))
            return ScreenshotChanges(candidates: found, mark: current)
        }
        return ScreenshotChanges(candidates: list(taken: DateInterval(start: since, end: .distantFuture)), mark: current)
    }

    private static func added(since token: PHPersistentChangeToken) throws -> [String]? {
        do {
            var added: Set<String> = []
            for change in try PHPhotoLibrary.shared().fetchPersistentChanges(since: token) {
                let details = try change.changeDetails(for: .asset)
                added.formUnion(details.insertedLocalIdentifiers)
                added.subtract(details.deletedLocalIdentifiers)
            }
            return Array(added)
        } catch let error as PHPhotosError
            where [.persistentChangeTokenExpired, .persistentChangeDetailsUnavailable].contains(error.code)
        {
            return nil
        }
    }

    private static func candidates(in assets: PHFetchResult<PHAsset>) -> [ScreenshotCandidate] {
        var found: [(id: String, taken: Date)] = []
        assets.enumerateObjects { asset, _, _ in
            guard asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            found.append((asset.localIdentifier, asset.creationDate ?? asset.modificationDate ?? .now))
        }

        var cloud: [String: String] = [:]
        for start in stride(from: 0, to: found.count, by: batch) {
            let ids = found[start..<min(start + batch, found.count)].map(\.id)
            for (id, mapping) in PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: ids) {
                if case .success(let identifier) = mapping, !identifier.stringValue.hasSuffix(":") {
                    cloud[id] = identifier.stringValue
                }
            }
        }
        return found.map { ScreenshotCandidate(id: $0.id, taken: $0.taken, cloudAsset: cloud[$0.id]) }
    }

    private static func read(_ id: String) throws -> Data {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw Failure.missing
        }
        let options = PHImageRequestOptions()
        options.isSynchronous = true
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat
        var found: Data?
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
            found = data
        }
        guard let found else { throw Failure.unreadable }
        return found
    }
}
