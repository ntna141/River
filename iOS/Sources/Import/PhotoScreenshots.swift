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
    }

    static let reader = ScreenshotReader(list: candidates, load: data)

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

    static func data(of id: String) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            loading.async { continuation.resume(with: Result { try read(id) }) }
        }
    }

    private static func screenshots(taken: DateInterval?) -> PHFetchOptions {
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
