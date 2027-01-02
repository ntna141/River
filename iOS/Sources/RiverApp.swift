import AppIntents
import BackgroundTasks
import RiverDesign
import RiverEditor
import RiverGrid
import RiverImages
import RiverLibrary
import RiverUI
import RiverWeb
import SwiftUI
import UIKit

@main
struct RiverApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(SharingTips.seenKey) private var hasSeenTips = false
    @AppStorage(SharingTips.downloadKey) private var hasStartedDownload = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let mode = Self.fuzzEditorMode {
                FuzzEditorRoot(mode: mode)
                    .preferredColorScheme(appearance.colorScheme)
            } else {
                mainRoot
            }
            #else
            mainRoot
            #endif
        }
    }

    private var mainRoot: some View {
        RiverRoot(appDelegate.river, preparesSearch: scenePhase == .active && (hasSeenTips || hasStartedDownload)) { river in
            LibraryView(river: river, importer: appDelegate.photos)
                .environment(\.importQueue, appDelegate.imports)
                .environment(\.iconLibrary, river.library)
                .task(id: scenePhase) {
                    if scenePhase == .active {
                        await appDelegate.imports?.resume()
                    } else {
                        await appDelegate.imports?.enteredBackground()
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                    ImageCache.clear()
                    PhoneGridController.releaseMemory()
                    MarkdownEditor.releaseMemory()
                    river.library.releaseMemory()
                }
        }
        .preferredColorScheme(appearance.colorScheme)
    }

    #if DEBUG
    private static var fuzzEditorMode: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "--fuzz-editor"), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }
    #endif
}

#if DEBUG
private struct FuzzEditorRoot: View {
    let mode: String
    @State private var library: Library?
    @State private var entries: [LibraryEntry] = []
    @State private var path: [Int] = []
    @State private var toast = Toast()

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(Array(entries.enumerated()), id: \.offset) { idx, entry in
                    Button(entry.title) {
                        path.append(idx)
                    }
                }
            }
            .navigationDestination(for: Int.self) { idx in
                if let library, entries.indices.contains(idx) {
                    ArticleView(library: library, entry: entries[idx], activeTag: nil, pick: { _ in }, delete: { _ in false })
                        .environment(toast)
                }
            }
        }
        .task {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("river-fuzz-\(UUID().uuidString)")
            guard let lib = try? Library(directory: dir) else { return }
            let primaryText: String
            if mode == "short" {
                primaryText = "# Short Fuzz Note\n\nFirst line of text.\nSecond line of text.\nThird line of text."
            } else if mode == "blocks" {
                primaryText = "Block Note\n\nFirst line of text.\n## Second heading\n### Third heading\nLast line of text."
            } else if mode == "lists" {
                primaryText = "List Note\n\nOpening words.\n- Apples\n- Pears\n    - Conference\n- [ ] Buy bread\n1. Wash\n2. Peel\n3. Slice\n\nLast line of text."
            } else {
                var lines = ["# Editor Fuzz Audit", ""]
                lines.append("Intro paragraph with **bold text**, *italic text*, `inline code`, and [a sample link](https://example.com) plus math $E = mc^2$.")
                lines.append("")
                for i in 1...40 {
                    if i % 8 == 1 {
                        lines.append("## Section \(i / 8 + 1): Heading Example")
                    } else if i % 8 == 3 {
                        lines.append("- Bullet item number \(i) with **emphasis** and some wrapping words so lines fill the viewport nicely.")
                    } else if i % 8 == 5 {
                        lines.append("> Quoted thought \(i) about smooth keyboard animations and zero layout jumps on iOS.")
                    } else if i == 14 {
                        lines.append("| Feature | Status | Notes |")
                        lines.append("| :--- | :---: | ---: |")
                        lines.append("| Keyboard | Smooth | Check it |")
                        lines.append("| Taps | Reliable | Measure it |")
                    } else {
                        lines.append("Line \(i): The quick brown fox jumps over the lazy dog while testing iOS WKWebView keyboard smoothness and tap reliability.")
                    }
                    lines.append("")
                }
                lines.append("Final bottom line of the long document for bottom tap testing.")
                primaryText = lines.joined(separator: "\n")
            }
            var secondaryLines = ["# Second Pool Note", ""]
            for i in 1...25 {
                switch i % 4 {
                case 1:
                    secondaryLines.append("## Pool Heading \(i)")
                case 2:
                    secondaryLines.append("> Recycled quote \(i) checking observer retention and keyboard curve.")
                case 3:
                    secondaryLines.append("- Pool bullet \(i) with **bold** text and `code` span.")
                default:
                    secondaryLines.append("Pool paragraph \(i): Verifying recycled WKWebView observers and keyboard smoothness across varied line heights.")
                }
                secondaryLines.append("")
            }
            _ = try? await lib.add(secondaryLines.joined(separator: "\n"), tags: ["pool"])
            _ = try? await lib.add(primaryText, tags: ["fuzz", "ios"])
            if let items = try? await lib.items(limit: 4), !items.isEmpty {
                let loaded = items.map { LibraryEntry(item: $0, snippet: "", picture: nil) }
                library = lib
                entries = loaded
                path = [0]
            }
        }
    }
}
#endif

final class AppDelegate: NSObject, UIApplicationDelegate {
    let river = Result { try River() }
    lazy var photos = imports.map { PhotoImporter(queue: $0) }
    lazy var imports = try? river.map { river in
        ImportQueue(library: river.library) {
            await AppDelegate.saved(in: river)
        }
    }.get()

    func application(
        _ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        DatabaseAccess.shared.start(application)
        for identifier in [ShareSync.identifier, ShareSync.imports].compactMap({ $0 }) {
            BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
                self.refresh(task)
            }
        }
        AppDependencyManager.shared.add(dependency: self)
        application.registerForRemoteNotifications()
        return true
    }

    func importImage(_ image: Data) async throws {
        let end = DatabaseAccess.shared.begin()
        defer { end() }
        _ = try river.get()
        guard let imports, try await imports.enqueueImage(image) else { return }
        await ShareSync.scheduleImports()
        await ShareSync.schedule()
        DatabaseAccess.shared.run("River.importImage") { try? await imports.saveThenRead() }
    }

    private func refresh(_ task: BGTask) {
        guard case .success(let river) = river else {
            task.setTaskCompleted(success: false)
            return
        }
        let end = DatabaseAccess.shared.begin()
        let work = Task {
            let processing = task is BGProcessingTask
            var success = false
            do {
                _ = try await imports?.processFiles(limit: processing ? .max : 1)
                try Task.checkCancellation()
                await river.embedInBackground()
                try Task.checkCancellation()
                let pushed = await Self.push(river)
                if processing && !pushed { await ShareSync.schedule() }
                success = processing || pushed
            } catch {
                await ShareSync.scheduleImports()
            }
            task.expirationHandler = nil
            end()
            task.setTaskCompleted(success: success && !Task.isCancelled)
        }
        task.expirationHandler = { @Sendable in
            work.cancel()
            end()
        }
    }

    private static func saved(in river: River) async {
        if UIApplication.shared.applicationState == .background {
            await ShareSync.schedule()
            await river.embedInBackground()
            if !Task.isCancelled { _ = await push(river) }
        } else if !(await push(river)) {
            await ShareSync.schedule()
        }
    }

    private static func push(_ river: River) async -> Bool {
        let (results, sender) = AsyncStream.makeStream(of: Bool.self, bufferingPolicy: .bufferingOldest(1))
        let upload = Task { sender.yield(await river.pushChanges()) }
        let timeout = Task {
            try await Task.sleep(for: .seconds(10))
            sender.yield(false)
        }
        defer {
            upload.cancel()
            timeout.cancel()
            sender.finish()
        }
        var iterator = results.makeAsyncIterator()
        return await iterator.next() ?? false
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        let end = DatabaseAccess.shared.begin()
        nonisolated(unsafe) let complete = completionHandler
        let finish: @Sendable () -> Void = {
            end()
            DispatchQueue.main.async { complete() }
        }
        if River.handleBackgroundEvents(forSession: identifier, completionHandler: finish) { return }
        Task {
            if await imports?.handleBackgroundEvents(forSession: identifier, completionHandler: finish) != true { finish() }
        }
    }
}
