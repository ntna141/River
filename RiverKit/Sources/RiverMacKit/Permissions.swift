#if os(macOS)
import AppKit
import ApplicationServices
import Observation

@MainActor @Observable
public final class Permissions {
    public enum Kind: String, CaseIterable, Sendable {
        case accessibility
        case screenRecording
    }

    public private(set) var accessibility = AXIsProcessTrusted()
    public private(set) var screenRecording = CGPreflightScreenCaptureAccess()
    public private(set) var requested: Set<Kind>

    @ObservationIgnored private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        requested = Set(Kind.allCases.filter { defaults.bool(forKey: PreferenceKey.permissionRequested($0)) })
    }

    public func isGranted(_ kind: Kind) -> Bool {
        switch kind {
        case .accessibility: accessibility
        case .screenRecording: screenRecording
        }
    }

    public func refresh() {
        accessibility = AXIsProcessTrusted()
        screenRecording = CGPreflightScreenCaptureAccess()
    }

    public func request(_ kind: Kind) {
        guard !requested.contains(kind) else {
            openSettings(for: kind)
            return
        }
        requested.insert(kind)
        defaults.set(true, forKey: PreferenceKey.permissionRequested(kind))
        switch kind {
        case .accessibility:
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording:
            _ = CGRequestScreenCaptureAccess()
        }
        refresh()
    }

    public func openSettings(for kind: Kind) {
        if kind == .screenRecording, !screenRecording {
            _ = CGRequestScreenCaptureAccess()
            refresh()
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(300))
                self?.openSettingsPane(for: .screenRecording)
            }
            return
        }
        openSettingsPane(for: kind)
    }

    private func openSettingsPane(for kind: Kind) {
        let pane = switch kind {
        case .accessibility: "Privacy_Accessibility"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}
#endif
