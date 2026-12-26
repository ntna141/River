#if os(macOS)
import Foundation
import RiverHelperLink

public enum CLIRelay {
    private static let flag = "--cli"
    private static let launchTime = 20.0

    public static func isLaunch(_ arguments: [String]) -> Bool {
        arguments.dropFirst().first == flag
    }

    public static func run(_ arguments: [String], isOn: Bool, app: URL, socket: URL = CLIServer.socket) -> Never {
        let reply = answer(Array(arguments.dropFirst(2)), isOn: isOn, socket: socket, input: .standardInput) { open(app) }
        try? FileHandle.standardError.write(contentsOf: Data(reply.error.utf8))
        try? FileHandle.standardOutput.write(contentsOf: Data(reply.output.utf8))
        exit(reply.status)
    }

    static func answer(_ arguments: [String], isOn: Bool, socket: URL, input: FileHandle, launch: () -> Void) -> CLIReply {
        if CLICommand.isHelp(arguments) { return CLIReply(output: CLICommand.help) }
        guard isOn else {
            return CLIReply(error: "Turn on Command Line in River's settings first.\n", status: 1)
        }
        var typed: String?
        if CLICommand.readsInput(arguments) {
            typed = (try? input.readToEnd() ?? Data()).flatMap { String(data: $0, encoding: .utf8) }
            guard typed != nil else { return CLIReply(error: "River could not read standard input as text.\n", status: 1) }
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("river-add-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        var files: [CLIFile]?
        do {
            let paths = CLICommand.paths(arguments)
            if !paths.isEmpty { files = try CLIFile.copies(of: paths, in: folder) }
        } catch CLIFailure.failed(let reason) {
            return CLIReply(error: "\(reason)\n", status: 1)
        } catch {
            return CLIReply(error: "River could not copy the files: \(error.localizedDescription)\n", status: 1)
        }
        guard let request = try? JSONEncoder().encode(CLIRequest(arguments: arguments, input: typed, files: files)),
              request.count <= CLIServer.maxRequestBytes
        else { return CLIReply(error: "That is too much text for one command.\n", status: 1) }
        var link = UnixSocket.connect(to: socket)
        if link < 0 {
            launch()
            let deadline = Date().addingTimeInterval(launchTime)
            while link < 0, Date() < deadline {
                usleep(200_000)
                link = UnixSocket.connect(to: socket)
            }
        }
        guard link >= 0 else { return CLIReply(error: "River did not start.\n", status: 1) }
        do {
            return try ask(request, over: link)
        } catch {
            return CLIReply(error: "River stopped before it answered. If this was a change, check whether it was made.\n", status: 1)
        }
    }

    private static func ask(_ request: Data, over link: Int32) throws -> CLIReply {
        let handle = FileHandle(fileDescriptor: link, closeOnDealloc: true)
        var on: Int32 = 1
        setsockopt(link, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        try handle.write(contentsOf: request)
        shutdown(link, SHUT_WR)
        return try JSONDecoder().decode(CLIReply.self, from: handle.readToEnd() ?? Data())
    }

    private static func open(_ app: URL) {
        let opener = Process()
        opener.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        opener.arguments = ["-g", "-j", app.path]
        try? opener.run()
        opener.waitUntilExit()
    }
}
#endif
