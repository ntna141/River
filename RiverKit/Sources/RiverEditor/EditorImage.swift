import CoreGraphics
import Foundation

public struct EditorImage: Equatable, Sendable {
    public let id: String
    public let size: CGSize?
    public let revision: Int

    public init(id: String, size: CGSize?, revision: Int = 0) {
        self.id = id
        self.size = size
        self.revision = revision
    }
}

public typealias EditorImageAdder = @MainActor (Data) async -> String?

public typealias EditorImageCopier = @MainActor (_ id: String) async -> String?

public typealias EditorImageLoader = @Sendable (_ name: String, _ maxSide: Int) async -> (data: Data, type: String)?
