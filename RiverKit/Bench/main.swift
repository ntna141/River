#if os(macOS)
import AppKit
import Foundation

struct Usage: Error {}

@MainActor func scores(_ arguments: [String]) async throws -> [String: Double] {
    switch arguments.first {
    case "images":
        return try await ImageBench.run()
    case "editor":
        guard arguments.count == 2 else { throw Usage() }
        return try await EditorBench.run(assets: URL(fileURLWithPath: arguments[1], isDirectory: true))
    case "grid":
        return try await GridBench.run()
    case "grid-looks":
        guard arguments.count == 2 else { throw Usage() }
        try await GridLooks.draw(into: URL(fileURLWithPath: arguments[1], isDirectory: true))
        return [:]
    case "panes":
        return try await PaneBench.run()
    case "panes-looks":
        guard arguments.count == 2 else { throw Usage() }
        try await PaneLooks.draw(into: URL(fileURLWithPath: arguments[1], isDirectory: true))
        return [:]
    default:
        throw Usage()
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in
    do {
        let found = try await scores(Array(CommandLine.arguments.dropFirst()))
        let data = try JSONSerialization.data(withJSONObject: found, options: [.sortedKeys])
        print(String(decoding: data, as: UTF8.self))
        exit(0)
    } catch is Usage {
        let commands = "images | editor <assets folder> | grid | grid-looks <output folder> | panes | panes-looks <output folder>"
        FileHandle.standardError.write(Data("usage: RiverBench \(commands)\n".utf8))
        exit(2)
    } catch {
        FileHandle.standardError.write(Data("\(error)\n".utf8))
        exit(1)
    }
}
app.run()
#else
import UIKit

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(PhoneBench.self))
#endif
