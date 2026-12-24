#if os(macOS)
import Foundation
import Testing
@testable import RiverCLI

@Suite(.timeLimit(.minutes(1))) struct CLIRelayTests {
    private static func socket() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
    }

    private static func ask(
        _ arguments: [String], at socket: URL, isOn: Bool = true, input: FileHandle = .nullDevice,
        launch: @escaping @Sendable () -> Void = {}
    ) async -> CLIReply {
        await withCheckedContinuation { next in
            Thread.detachNewThread {
                next.resume(returning: CLIRelay.answer(arguments, isOn: isOn, socket: socket, input: input, launch: launch))
            }
        }
    }

    private static func started(at socket: URL, answer: @escaping @Sendable (CLIRequest) async -> CLIReply) async throws -> CLIServer {
        let server = CLIServer(socket: socket, answer: answer)
        try await server.start()
        return server
    }

    @Test func argumentsArriveAndLargeRepliesComeBackWhole() async throws {
        let socket = Self.socket()
        let large = String(repeating: "é line\n", count: 2_000_000)
        let server = try await Self.started(at: socket) { request in
            CLIReply(output: large, error: request.arguments.joined(separator: "|"), status: 3)
        }
        let words = ["search", "two words", "", "$HOME 'quoted' \"x\"", "日本", String(repeating: "y", count: 200_000)]
        let reply = await Self.ask(words, at: socket)
        #expect(reply.status == 3)
        #expect(reply.error == words.joined(separator: "|"))
        #expect(reply.output == large)
        await server.stop()
        #expect(!FileManager.default.fileExists(atPath: socket.path))
    }

    @Test func manyCommandsAtOnceEachGetTheirOwnAnswer() async throws {
        let socket = Self.socket()
        let server = try await Self.started(at: socket) { request in
            try? await Task.sleep(for: .milliseconds(20))
            return CLIReply(output: request.arguments[1])
        }
        await withTaskGroup(of: (String, String).self) { group in
            for number in 0..<40 {
                group.addTask { ("\(number)", await Self.ask(["show", "\(number)"], at: socket).output) }
            }
            for await (asked, answered) in group {
                #expect(asked == answered)
            }
        }
        await server.stop()
    }

    @Test func aLeftoverSocketStillLaunchesRiver() async throws {
        let socket = Self.socket()
        try Data().write(to: socket)
        let server = CLIServer(socket: socket) { _ in CLIReply(output: "ready") }
        let reply = await Self.ask(["tags"], at: socket) {
            Task {
                do { try await server.start() } catch { Issue.record(error) }
            }
        }
        #expect(reply.output == "ready")
        await server.stop()
    }

    @Test func theServerStartsAgainAfterStopping() async throws {
        let socket = Self.socket()
        let server = try await Self.started(at: socket) { _ in CLIReply(output: "ok") }
        for _ in 0..<20 {
            await server.stop()
            try await server.start()
            #expect(await Self.ask(["tags"], at: socket).output == "ok")
        }
        try await server.start()
        #expect(await Self.ask(["tags"], at: socket).output == "ok")
        await server.stop()
    }

    @Test func nothingRunsWhileTheSettingIsOff() async throws {
        let socket = Self.socket()
        let server = try await Self.started(at: socket) { _ in CLIReply(output: "secret") }
        let reply = await Self.ask(["list"], at: socket, isOn: false) { Issue.record("River was launched") }
        #expect(reply.status == 1 && reply.output.isEmpty && reply.error.contains("Command Line"))
        #expect(await Self.ask(["help"], at: socket, isOn: false).output == CLICommand.help)
        await server.stop()
    }

    @Test func standardInputIsSentOnlyWhenAskedFor() async throws {
        let socket = Self.socket()
        let server = try await Self.started(at: socket) { CLIReply(output: $0.input ?? "none") }
        func ask(_ bytes: Data, _ arguments: String...) async throws -> CLIReply {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("river-input-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: file) }
            try bytes.write(to: file)
            return await Self.ask(arguments, at: socket, input: try FileHandle(forReadingFrom: file))
        }
        let text = Data("é\n'two'\n".utf8)
        #expect(try await ask(text, "new", "-", "--tag", "a").output == "é\n'two'\n")
        #expect(try await ask(text, "append", "1f", "-").output == "é\n'two'\n")
        #expect(try await ask(text, "edit", "1f", "--old", "a", "--new", "-").output == "é\n'two'\n")
        #expect(try await ask(text, "new", "eggs", "-", "milk").output == "none")
        #expect(try await ask(text, "search", "-").output == "none")
        #expect(try await ask(text, "edit", "1f", "--old", "-", "--new", "b").output == "none")
        #expect(try await ask(Data([0xFF, 0xFE]), "new", "-").status == 1)
        #expect(try await ask(Data(repeating: 0x61, count: 17 << 20), "new", "-").error.contains("too much text"))
        await server.stop()
    }

    @Test func onlyTheFlagStartsTheRelay() {
        #expect(CLIRelay.isLaunch(["River", "--cli", "list"]))
        #expect(!CLIRelay.isLaunch(["River"]))
        #expect(!CLIRelay.isLaunch(["River", "list", "--cli"]))
    }
}

@Suite struct CLIScriptTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-script-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try body(folder)
    }

    @Test func theScriptPassesArgumentsUnchanged() throws {
        try withFolder { folder in
            let app = folder.appendingPathComponent("It's $HOME \"River\"")
            try Data("#!/bin/sh\nfor each in \"$@\"; do printf '[%s]' \"$each\"; done\n".utf8).write(to: app)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
            let script = folder.appendingPathComponent("bin/river")
            try CLIScript.install(app, at: script)
            try CLIScript.install(app, at: script)

            let process = Process()
            let output = Pipe()
            process.executableURL = script
            process.arguments = ["search", "two words", "", "*"]
            process.standardOutput = output
            try process.run()
            let printed = try output.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            #expect(String(decoding: printed, as: UTF8.self) == "[--cli][search][two words][][*]")

            try CLIScript.remove(at: script)
            #expect(!FileManager.default.fileExists(atPath: script.path))
            try CLIScript.remove(at: script)
        }
    }

    @Test func anotherToolIsNeverTouched() throws {
        try withFolder { folder in
            let script = folder.appendingPathComponent("river")
            let app = URL(fileURLWithPath: "/Applications/River.app/Contents/MacOS/River")
            for contents in [Data("#!/bin/sh\nexec other \"$@\"\n".utf8), Data(repeating: 0xFF, count: 9000), Data()] {
                try contents.write(to: script)
                #expect(throws: OwnedFile.Failure.taken) { try CLIScript.install(app, at: script) }
                try CLIScript.remove(at: script)
                #expect(try Data(contentsOf: script) == contents)
            }
            try FileManager.default.removeItem(at: script)
            try FileManager.default.createSymbolicLink(at: script, withDestinationURL: folder.appendingPathComponent("missing"))
            #expect(throws: (any Error).self) { try CLIScript.install(app, at: script) }
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: script.path).hasSuffix("missing"))
        }
    }
}
#endif
