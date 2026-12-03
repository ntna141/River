import AppKit

@main
struct SmokeTestApp {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.run()
    }
}
