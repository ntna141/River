#if os(macOS)
import RiverHelperKit

public enum PreferenceKey {
    public static let catchOnboarding = "catchOnboarding"
    public static let appearance = "appearance"
    public static let openShortcut = HotKey.preferenceKey

    static func permissionRequested(_ kind: Permissions.Kind) -> String {
        "permissions.requested.\(kind.rawValue)"
    }
}
#endif
