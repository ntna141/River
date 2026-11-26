#if os(macOS)
import AppKit
import ApplicationServices
import Observation

@MainActor @Observable
public final class Permissions {
    public enum Kind: CaseIterable, Sendable {
        case accessibility
        case screenRecording
    }

    public private(set) var accessibility = AXIsProcessTrusted()
    public private(set) var screenRecording = CGPreflightScreenCaptureAccess()

    public init() {}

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
        let granted = switch kind {
        case .accessibility: AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        case .screenRecording: CGRequestScreenCaptureAccess()
        }
        if !granted {
            openSettings(for: kind)
        }
        refresh()
    }

    public func openSettings(for kind: Kind) {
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
