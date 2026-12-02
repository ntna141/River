#if os(macOS)
import CoreGraphics
import Foundation

public struct HelperRect: Codable, Equatable, Sendable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(_ rect: CGRect) {
        x = rect.origin.x
        y = rect.origin.y
        width = rect.size.width
        height = rect.size.height
    }

    public var cgRect: CGRect {
        CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum HelperPopupMessage: String, Codable, Equatable, Sendable {
    case caught
    case pageNotRead
    case modelNotReady
}

public enum HelperCommand: Codable, Equatable, Sendable {
    case showFrame(HelperRect)
    case finishFrame
    case showPopup(HelperRect, HelperPopupMessage)
    case setOpenHotKey(HotKey)
    case setShortcutPaused(Bool)
    case setAppearance(String)
}

public enum HelperEvent: Codable, Equatable, Sendable {
    case toggleRiver
    case openRiver
    case catchWindow
    case openSettings
    case quitRiver
}

public enum HelperFrame {
    public static let maxBytes = 4 << 20

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        let payload = try JSONEncoder().encode(value)
        var length = UInt32(payload.count).bigEndian
        var framed = Data(bytes: &length, count: 4)
        framed.append(payload)
        return framed
    }

    public static func take(from buffer: inout Data) -> Data? {
        guard buffer.count >= 4 else { return nil }
        let length = Int(
            UInt32(buffer[buffer.startIndex]) << 24
                | UInt32(buffer[buffer.startIndex + 1]) << 16
                | UInt32(buffer[buffer.startIndex + 2]) << 8
                | UInt32(buffer[buffer.startIndex + 3])
        )
        guard length >= 0, length <= maxBytes else {
            buffer.removeAll()
            return nil
        }
        guard buffer.count >= 4 + length else { return nil }
        let start = buffer.startIndex + 4
        let payload = Data(buffer[start..<(start + length)])
        buffer.removeSubrange(buffer.startIndex..<(start + length))
        return payload
    }
}
#endif
