import AppKit

@main
struct CloudKitLiveTestApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.run()
    }
}
