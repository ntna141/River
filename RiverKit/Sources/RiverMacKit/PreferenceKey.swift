#if os(macOS)
public enum PreferenceKey {
    public static let catchOnboarding = "catchOnboarding"
    public static let appearance = "appearance"

    static func permissionRequested(_ kind: Permissions.Kind) -> String {
        "permissions.requested.\(kind.rawValue)"
    }
}
#endif
