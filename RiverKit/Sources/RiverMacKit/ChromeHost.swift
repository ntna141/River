#if os(macOS)
import Foundation

public enum ChromeHost {
    public static func isLaunch(_ arguments: [String]) -> Bool {
        arguments.dropFirst().contains { $0.hasPrefix("chrome-extension://") }
    }

    public static func register(executable: URL, in chrome: URL) throws {
        guard FileManager.default.fileExists(atPath: chrome.path) else { return }
        let folder = chrome.appendingPathComponent("NativeMessagingHosts")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "name": ChromeLink.host, "description": "Lets River read the page you capture in Chrome.", "path": executable.path,
            "type": "stdio", "allowed_origins": ["chrome-extension://\(ChromeLink.extensionID)/"],
        ]
        try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: folder.appendingPathComponent(ChromeLink.host + ".json"), options: .atomic)
    }

    public static func relay(input: Int32 = STDIN_FILENO, output: Int32 = STDOUT_FILENO, to socket: URL) {
        signal(SIGPIPE, SIG_IGN)
        var link: Int32 = -1
        defer { close(link) }
        var fromChrome = Data()
        var fromRiver = Data()
        while true {
            if link < 0 {
                link = connect(to: socket)
                fromRiver = Data()
            }
            var watched = [pollfd(fd: input, events: Int16(POLLIN), revents: 0), pollfd(fd: link, events: Int16(POLLIN), revents: 0)]
            guard poll(&watched, 2, 1000) >= 0 || errno == EINTR else { return }
            if watched[0].revents != 0 {
                guard receive(from: input, into: &fromChrome) else { return }
                while let frame = ChromeFrame.next(in: &fromChrome) {
                    if link >= 0, !send(frame, to: link) {
                        close(link)
                        link = -1
                    }
                }
            }
            if link >= 0, watched[1].revents != 0 {
                if receive(from: link, into: &fromRiver) {
                    while let frame = ChromeFrame.next(in: &fromRiver) {
                        guard send(frame, to: output) else { return }
                    }
                } else {
                    close(link)
                    link = -1
                }
            }
        }
    }

    private static func connect(to socket: URL) -> Int32 {
        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socket.path.utf8)
        guard descriptor >= 0, path.count < MemoryLayout.size(ofValue: address.sun_path) else {
            close(descriptor)
            return -1
        }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path) }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard connected == 0 else {
            close(descriptor)
            return -1
        }
        return descriptor
    }

    private static func receive(from descriptor: Int32, into buffer: inout Data) -> Bool {
        var bytes = [UInt8](repeating: 0, count: 1 << 16)
        let count = read(descriptor, &bytes, bytes.count)
        if count > 0 {
            buffer.append(contentsOf: bytes.prefix(count))
        }
        return count > 0 || (count < 0 && errno == EINTR)
    }

    private static func send(_ frame: Data, to descriptor: Int32) -> Bool {
        frame.withUnsafeBytes { bytes in
            var sent = 0
            while sent < bytes.count {
                let count = write(descriptor, bytes.baseAddress! + sent, bytes.count - sent)
                if count < 0, errno != EINTR { return false }
                sent += max(count, 0)
            }
            return true
        }
    }
}
#endif
