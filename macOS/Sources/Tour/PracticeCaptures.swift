import Foundation
import Observation
import OSLog
import RiverLibrary
import RiverMacCapture

@MainActor @Observable
final class PracticeCaptures {
    private(set) var ids = (UserDefaults.standard.stringArray(forKey: PreferenceKey.practiceCaptures) ?? []).map(Item.ID.init(rawValue:))
    @ObservationIgnored private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "River", category: "Onboarding")

    func add(_ id: Item.ID) {
        guard !ids.contains(id) else { return }
        ids.append(id)
        save()
    }

    func delete(from library: Library) async {
        let made = ids
        guard !made.isEmpty else { return }
        do {
            var left: [Item.ID] = []
            for id in made where (try? await library.item(id)) != nil {
                left.append(id)
            }
            try await library.delete(left)
            ids.removeAll(where: made.contains)
            save()
        } catch {
            logger.error("Could not delete the practice captures: \(String(describing: error), privacy: .public)")
        }
    }

    private func save() {
        UserDefaults.standard.set(ids.map(\.rawValue), forKey: PreferenceKey.practiceCaptures)
    }
}
