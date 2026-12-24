import Foundation
import Observation
import OSLog
import RiverCLI
import RiverLibrary
import RiverMacCapture

@MainActor @Observable
final class CommandLineTool {
    private(set) var isOn = UserDefaults.standard.bool(forKey: PreferenceKey.commandLine)
    private(set) var failure: String?

    @ObservationIgnored private var server: CLIServer?
    @ObservationIgnored private var changing: Task<Void, Never>?
    @ObservationIgnored private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "CommandLine")

    func start(_ library: Library) {
        let command = CLICommand(library: library)
        server = CLIServer { await command.reply(to: $0) }
        if isOn { turn(on: true) }
    }

    func turn(on: Bool) {
        failure = nil
        do {
            if on, let executable = Bundle.main.executableURL {
                try CLIScript.install(executable)
            } else {
                try CLIScript.remove()
            }
        } catch {
            logger.error("Could not change the river command: \(String(describing: error), privacy: .public)")
            failure = switch error {
            case OwnedFile.Failure.taken: "Name already in use"
            default: on ? "Could not add" : "Could not remove"
            }
            if on, !isOn { return }
        }
        do {
            if on { try CLISkill.install() } else { try CLISkill.remove() }
        } catch {
            logger.error("Could not change the agent skill: \(String(describing: error), privacy: .public)")
        }
        isOn = on
        UserDefaults.standard.set(on, forKey: PreferenceKey.commandLine)
        guard let server else { return }
        let last = changing
        changing = Task {
            await last?.value
            do {
                if on { try await server.start() } else { await server.stop() }
            } catch {
                logger.error("Could not listen for commands: \(String(describing: error), privacy: .public)")
                failure = "Could not start"
            }
        }
    }
}
