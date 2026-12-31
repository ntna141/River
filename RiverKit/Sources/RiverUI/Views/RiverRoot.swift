import RiverLibrary
import SwiftUI
#if os(iOS)
import UIKit
#endif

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
                .task { await river.syncNow() }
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
                .onChange(of: scenePhase) {
                    if scenePhase == .background {
                        Self.runBackgroundFlush(river)
                    } else if scenePhase == .active {
                        Task { await river.syncNow() }
                    }
                }
        case .failure(let error):
            ContentUnavailableView(
                "River could not open its library", systemImage: "exclamationmark.triangle",
                description: Text(error.localizedDescription)
            )
        }
    }

    @MainActor private static func runBackgroundFlush(_ river: River) {
        #if os(iOS)
        UIApplication.shared.finishInBackground("River.enteredBackground") { await river.enteredBackground() }
        #else
        Task { await river.enteredBackground() }
        #endif
    }
}
