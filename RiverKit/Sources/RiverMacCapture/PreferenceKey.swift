#if os(macOS)
import RiverHelperLink

public enum PreferenceKey {
    public static let catchOnboarding = "catchOnboarding"
    public static let catchPracticed = "catchPracticed"
    public static let practiceCaptures = "practiceCaptures"
    public static let commandLine = "commandLine"
    public static let besideNotes = "besideNotes"
    public static let besideDocuments = "besideDocuments"
    public static let besideWidths = "besideWidths"
    public static let librarySide = "librarySide"
    public static let openShortcut = HotKey.preferenceKey
    public static let newNoteShortcut = HotKey.newNotePreferenceKey

    static func permissionRequested(_ kind: Permissions.Kind) -> String {
        "permissions.requested.\(kind.rawValue)"
    }
}
#endif
