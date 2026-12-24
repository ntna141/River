import AppIntents
import UniformTypeIdentifiers

struct SaveScreenshotIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Screenshot"
    static let description = IntentDescription("Imports a screenshot into your River library.")

    @Parameter(
        title: "Screenshot", supportedContentTypes: [.image],
        inputConnectionBehavior: .connectToPreviousIntentResult
    )
    var screenshot: IntentFile

    @Dependency private var app: AppDelegate

    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$screenshot) to River")
    }

    func perform() async throws -> some IntentResult {
        try await app.importImage(screenshot.data)
        return .result()
    }
}
