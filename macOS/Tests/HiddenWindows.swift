import AppKit
import Foundation
import ObjectiveC
@testable import RiverEditor

@MainActor enum HiddenWindows {
    private typealias Object = Unmanaged<AnyObject>
    private typealias Make = @convention(c) (Object, Selector, NSRect, UInt, UInt, Bool) -> Object?
    private typealias Fade = @convention(c) (Object, Selector, CGFloat) -> Void

    static let install: Void = {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let fade = #selector(setter: NSWindow.alphaValue)
        let make = #selector(NSWindow.init(contentRect:styleMask:backing:defer:))
        guard let fading = class_getInstanceMethod(NSWindow.self, fade), let making = class_getInstanceMethod(NSWindow.self, make) else {
            fatalError("windows cannot be hidden")
        }
        let setAlpha = unsafeBitCast(method_getImplementation(fading), to: Fade.self)
        let create = unsafeBitCast(method_getImplementation(making), to: Make.self)
        let hide: @convention(block) (Object, CGFloat) -> Void = { window, _ in setAlpha(window, fade, 0) }
        let createHidden: @convention(block) (Object, NSRect, UInt, UInt, Bool) -> Object? = { window, frame, style, backing, isDeferred in
            let made = create(window, make, frame, style, backing, isDeferred)
            if let made { setAlpha(made, fade, 0) }
            return made
        }
        method_setImplementation(fading, imp_implementationWithBlock(hide))
        method_setImplementation(making, imp_implementationWithBlock(createHidden))
    }()
}

@MainActor func prepareApp() {
    HiddenWindows.install
    ScreenControl.enable()
    EditorFiles.folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().appendingPathComponent("../../Shared/Editor").standardizedFileURL
}
