import RiverLibrary
import SwiftUI

public struct RiverRoot<Content: View>: View {
    private let river: Result<River, any Error>
    private let preparesSearch: Bool
    private let content: (River) -> Content
    @Environment(\.scenePhase) private var scenePhase

    public init(
        _ river: Result<River, any Error>, preparesSearch: Bool = true, @ViewBuilder content: @escaping (River) -> Content
    ) {
        self.river = river
        self.preparesSearch = preparesSearch
        self.content = content
    }

    public var body: some View {
        switch river {
        case .success(let river):
            content(river)
                #if os(iOS)
                .onChange(of: scenePhase, initial: true) { previous, phase in
                    if phase == .active {
                        DatabaseAccess.shared.setForeground(true)
                        Task {
                            await river.library.announce()
                            await river.syncNow()
                        }
                    } else if phase == .background {
                        if previous != .background {
                            DatabaseAccess.shared.run("River.enteredBackground") { await river.enteredBackground() }
                        }
                        DatabaseAccess.shared.setForeground(false)
                    }
                }
                #else
                .task { await river.syncNow() }
                .onChange(of: scenePhase) {
                    if scenePhase == .background {
                        Task { await river.enteredBackground() }
                    } else if scenePhase == .active {
                        Task { await river.syncNow() }
                    }
                }
                #endif
                .task(id: preparesSearch) {
                    if preparesSearch {
                        await river.prepareModel()
                    }
                }
                .task(priority: .background) {
                    await river.cleanUpDaily()
                }
                #if targetEnvironment(simulator)
                .task(id: scenePhase) {
                    while scenePhase == .active, !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(3))
                        await river.syncNow(quietly: true)
                    }
                }
                #endif
        case .failure(let error):
            ContentUnavailableView(
                "River could not open its library", systemImage: "exclamationmark.triangle",
                description: Text(error.localizedDescription)
            )
        }
    }
}
