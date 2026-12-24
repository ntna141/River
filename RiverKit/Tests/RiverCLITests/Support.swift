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
    let command = CLICommand(library: library, pictures: directory.appendingPathComponent("pictures"))
    try await body(Desk(library: library, directory: directory, command: command))
}
#endif
