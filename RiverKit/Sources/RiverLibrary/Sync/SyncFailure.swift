import CloudKit
import Foundation

enum SyncFailure {
    static func reason(for error: any Error) -> String {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .notAuthenticated:
            return "Sign in to iCloud in your device settings to keep your library in sync."
        case .accountTemporarilyUnavailable:
            return "Check your iCloud account in your device settings. It may need your password again."
        case .quotaExceeded:
            return "Your iCloud storage is full."
        case .networkUnavailable, .networkFailure:
            return "Check your internet connection."
        case .partialFailure:
            let parts = (error.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
            guard let part = parts.first(where: { $0.code == .quotaExceeded }) ?? parts.first, part.code != .partialFailure else {
                return error.localizedDescription
            }
            return reason(for: part)
        default:
            return error.localizedDescription
        }
    }
}
