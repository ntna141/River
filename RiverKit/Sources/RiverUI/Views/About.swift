import RiverDesign
public import SwiftUI

public enum RiverLink: String, CaseIterable, Identifiable, Sendable {
    case star, gemmbeddings, feedback, privacy

    public var id: Self { self }

    public var title: String {
        switch self {
        case .star: "Star River on GitHub"
        case .gemmbeddings: "Built with Gemmbeddings"
        case .feedback: "Send Feedback"
        case .privacy: "Privacy"
        }
    }

    public var url: URL {
        let address = switch self {
        case .star: "https://github.com/ntna141/River"
        case .gemmbeddings: "https://github.com/ntna141/Gemmbeddings"
        case .feedback: "https://github.com/ntna141/River/issues/new"
        case .privacy: "https://abstractions.sh/river/privacy"
        }
        return URL(string: address)!
    }

    fileprivate var symbol: String {
        switch self {
        case .star: "star"
        case .gemmbeddings: "text.magnifyingglass"
        case .feedback: "bubble.left"
        case .privacy: "hand.raised"
        }
    }

    fileprivate var action: String {
        switch self {
        case .star: "Star"
        case .gemmbeddings, .privacy: "Open"
        case .feedback: "Write"
        }
    }

    fileprivate var shortTitle: String {
        switch self {
        case .star: "Star on GitHub"
        case .gemmbeddings: "Gemmbeddings"
        case .feedback: "Feedback"
        case .privacy: "Privacy"
        }
    }
}

public struct AboutGroup: View {
    private let version: String
    @Environment(\.openURL) private var openURL

    public init(version: String) {
        self.version = version
    }

    public var body: some View {
        SettingsGroup("About") {
            SettingsRow("Version", status: version, symbol: "info.circle") { EmptyView() }
            ForEach(RiverLink.allCases) { link in
                SettingsRow(link.title, symbol: link.symbol) {
                    Button(link.action) { openURL(link.url) }
                        .buttonStyle(.raised)
                        .accessibilityLabel(link.title)
                }
            }
        }
    }
}

public struct AboutLinks: View {
    @Environment(\.openURL) private var openURL

    public init() {}

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(RiverLink.allCases) { link in
                Button(link.shortTitle, systemImage: link.symbol) { openURL(link.url) }
                    .buttonStyle(.quiet)
                    .help(link.url.absoluteString)
            }
        }
        .frame(maxWidth: .infinity)
    }
}
