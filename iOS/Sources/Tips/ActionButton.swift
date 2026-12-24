import Foundation

enum ActionButton {
    private static let modelsWithout: Set = ["iPhone19,4"]

    static let isAvailable = isAvailable(on: model)

    static func isAvailable(on model: String) -> Bool {
        guard model.hasPrefix("iPhone"), !modelsWithout.contains(model),
              let generation = model.dropFirst("iPhone".count).split(separator: ",").first.flatMap({ Int($0) })
        else { return false }
        return generation >= 16
    }

    private static var model: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }
}
