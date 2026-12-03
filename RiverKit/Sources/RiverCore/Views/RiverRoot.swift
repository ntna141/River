import SwiftUI

public struct RiverRoot<Content: View>: View {
    private let river: Result<River, any Error>
    private let content: (River) -> Content
    @Environment(\.scenePhase) private var scenePhase

    public init(_ river: Result<River, any Error>, @ViewBuilder content: @escaping (River) -> Content) {
        self.river = river
        self.content = content
    }

    public var body: some View {
        switch river {
        case .success(let river):
            content(river)
                .task {
                    async let sync: Void = river.startSync()
                    async let model: Void = river.prepareModel()
                    _ = await (sync, model)
                }
                .onChange(of: scenePhase) {
                    if scenePhase == .background {
                        Task { await river.enteredBackground() }
                    }
                }
        case .failure(let error):
            ContentUnavailableView(
                "River could not open its library", systemImage: "exclamationmark.triangle",
                description: Text(error.localizedDescription)
            )
        }
    }
}
