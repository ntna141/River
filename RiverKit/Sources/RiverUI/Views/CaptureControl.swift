import SwiftUI

public enum CaptureControl: Hashable, Sendable {
    case notes, editor, text, note
}

public struct CaptureControlKey: PreferenceKey {
    public static let defaultValue: [CaptureControl: Anchor<CGRect>] = [:]

    public static func reduce(value: inout [CaptureControl: Anchor<CGRect>], nextValue: () -> [CaptureControl: Anchor<CGRect>]) {
        value.merge(nextValue()) { _, next in next }
    }
}
