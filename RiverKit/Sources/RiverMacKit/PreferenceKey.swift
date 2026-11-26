#if os(macOS)
public enum PreferenceKey {
    public static let catchOnboarding = "catchOnboarding"

    static func permissionRequested(_ kind: Permissions.Kind) -> String {
        "permissions.requested.\(kind.rawValue)"
    }
}
#endif
