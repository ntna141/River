#if os(iOS)
import UIKit

final class PhoneBench: UIResponder, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = PhoneBenchScene.self
        return configuration
    }
}

final class PhoneBenchScene: UIResponder, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        UIApplication.shared.isIdleTimerDisabled = true
        Task {
            do {
                let found = try await Self.scores(Array(CommandLine.arguments.dropFirst()), in: scene)
                let data = try JSONSerialization.data(withJSONObject: found, options: [.sortedKeys])
                print(String(decoding: data, as: UTF8.self))
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("\(error)\n".utf8))
                exit(1)
            }
        }
    }

    private static func scores(_ arguments: [String], in scene: UIWindowScene) async throws -> [String: Double] {
        switch arguments.first {
        case "ios-grid":
            return try await PhoneGridBench.run(in: scene)
        case "ios-grid-looks" where arguments.count == 2:
            try await PhoneGridLooks.draw(into: URL(fileURLWithPath: arguments[1], isDirectory: true), in: scene)
            return [:]
        default:
            throw Wrong(reason: "usage: RiverBench ios-grid | ios-grid-looks <output folder>")
        }
    }
}
#endif
