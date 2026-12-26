#if os(macOS)
import CoreGraphics
import Foundation
import ImageIO
import RiverLibrary
import Testing
import UniformTypeIdentifiers
@testable import RiverCLI

struct Desk {
    let library: Library
    let directory: URL
    let command: CLICommand

    func run(_ arguments: String...) async -> CLIReply {
        await command.reply(to: CLIRequest(arguments: arguments))
    }

    func type(_ input: String, _ arguments: String...) async -> CLIReply {
        await command.reply(to: CLIRequest(arguments: arguments, input: input))
    }

    func relay(_ arguments: [String], input: String = "", isOn: Bool = true) async throws -> CLIReply {
        let socket = FileManager.default.temporaryDirectory.appendingPathComponent("river-\(UUID().uuidString.prefix(8)).sock")
        let typed = directory.appendingPathComponent("input-\(UUID().uuidString)")
        try Data(input.utf8).write(to: typed)
        let server = CLIServer(socket: socket) { await command.reply(to: $0) }
        try await server.start()
        let handle = try FileHandle(forReadingFrom: typed)
        let reply = await withCheckedContinuation { next in
            Thread.detachNewThread {
                next.resume(returning: CLIRelay.answer(arguments, isOn: isOn, socket: socket, input: handle) {})
            }
        }
        await server.stop()
        return reply
    }

    func text(_ id: Item.ID) async throws -> String {
        try await library.item(id).text
    }

    func image(width: Int = 40, height: Int = 20) throws -> URL {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let url = directory.appendingPathComponent("\(UUID().uuidString).png")
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(destination))
        return url
    }
}

func withDesk(_ body: (Desk) async throws -> Void) async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("river-cli-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }
    let library = try Library(directory: directory)
    let command = CLICommand(library: library, saved: directory.appendingPathComponent("pictures"))
    try await body(Desk(library: library, directory: directory, command: command))
}
#endif
