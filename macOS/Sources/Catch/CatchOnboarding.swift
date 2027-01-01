import RiverDesign
import RiverHelperLink
import RiverLibrary
import RiverMacCapture
import RiverUI
import SwiftUI

enum CatchStage: String, CaseIterable {
    case download, read, capture, chrome, page, tour, sorting, search, note, resume, agents, ready, finished

    var isOpen: Bool { self != .finished }

    var isSetup: Bool {
        switch self {
        case .download, .read, .capture, .chrome: true
        case .page, .tour, .sorting, .search, .note, .resume, .agents, .ready, .finished: false
        }
    }

    var preparesSearch: Bool { self != .download }

    static let trials: [CatchStage] = [.page, .tour, .sorting, .search, .note, .resume, .agents]

    var following: CatchStage {
        Self.trials.firstIndex(of: self).flatMap { Self.trials.dropFirst($0 + 1).first } ?? .ready
    }

    var progress: String {
        "\((Self.trials.firstIndex(of: self) ?? 0) + 1)/\(Self.trials.count)"
    }

    static var saved: CatchStage {
        UserDefaults.standard.string(forKey: PreferenceKey.catchOnboarding).flatMap(CatchStage.init) ?? .download
    }
}

struct CatchOnboarding: View {
    static let size = CGSize(width: 920, height: 460)

    @Binding var stage: CatchStage
    let chrome: ChromeExtension
    let trial: CatchTrial
    let practice: PracticeCaptures
    let shortcuts: ShortcutStore
    let commandLine: CommandLineTool
    let comeBack: @MainActor () -> Void
    @AppStorage(PreferenceKey.catchPracticed) private var hasPracticed = false
    @State private var permissions = Permissions()

    var body: some View {
        HStack(spacing: 0) {
            CatchVisual(stage: stage, chrome: chrome, trial: trial, shortcuts: shortcuts, hasAgents: commandLine.isOn)
                .frame(width: 592)
                .frame(maxHeight: .infinity)
                .background(Color.primary.opacity(0.04))
                .clipped()
            card
                .padding(EdgeInsets(top: 36, leading: 32, bottom: 28, trailing: 32))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(stage)
                .transition(.opacity)
                .overlay(alignment: .bottomLeading) {
                    if let previous {
                        Button("Back") {
                            trial.passed.insert(previous)
                            stage = previous
                        }
                            .buttonStyle(.quiet)
                            .keyboardShortcut("[", modifiers: .command)
                            .help("Back (⌘[)")
                            .padding(EdgeInsets(top: 0, leading: 24, bottom: 28, trailing: 0))
                            .transition(.opacity)
                    }
                }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .animation(.easeOut(duration: 0.3), value: stage)
        .task {
            while !Task.isCancelled {
                permissions.refresh()
                await chrome.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: stage, initial: true) { _, stage in
            trial.reset()
            if stage == .ready {
                hasPracticed = true
            }
        }
        .onChange(of: chrome.isConnected) { _, isConnected in
            if isConnected, stage == .chrome, chrome.isAsked {
                comeBack()
            }
        }
        .onChange(of: trial.caught) { _, caught in
            guard let caught, stage == .page else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                if !caught.isPage {
                    comeBack()
                } else if stage == .page {
                    stage = stage.following
                }
            }
        }
    }

    @ViewBuilder private var card: some View {
        switch stage {
        case .download:
            Card(title: "Download") {
                Text("On device embedding model powers smart semantic search")
            } footer: {
                Spacer()
                next(trial.passed.contains(.download) ? "Continue" : "Download", to: .read, when: true)
            }
        case .read:
            Card(title: "Read", step: "1/\(setupSteps)") {
                Text("Lets River read text.")
            } status: {
                status(for: .accessibility)
            } footer: {
                Spacer()
                next("Continue", to: .capture, when: permissions.accessibility)
            }
        case .capture:
            Card(title: "Capture", step: "2/\(setupSteps)") {
                Text("Lets River take screenshots.")
            } status: {
                status(for: .screenRecording)
            } footer: {
                Spacer()
                next("Continue", to: chrome.hasBrowser ? .chrome : firstTrial, when: permissions.screenRecording)
            }
        case .chrome:
            Card(title: "Chrome", step: "3/3") {
                Text("Lets River read pages.")
            } status: {
                VStack(alignment: .leading, spacing: 16) {
                    Steps(rows: [
                        Step(Text("Open Chrome Web Store"), isDone: chrome.isAsked || chrome.isConnected),
                        Step(Text("Choose \(bold("Add to Chrome"))"), isDone: chrome.isConnected),
                        Step(Text("Choose \(bold("Add extension"))"), isDone: chrome.isConnected),
                    ])
                    if chrome.isConnected {
                        Chip(text: "Connected", symbol: "checkmark")
                    } else if chrome.isAsked {
                        Button("Open again", systemImage: "arrow.up.right", action: chrome.add).buttonStyle(.raised)
                    } else {
                        Button("Add to Chrome", systemImage: "puzzlepiece.extension", action: chrome.add).buttonStyle(.raised)
                    }
                }
            } footer: {
                Spacer()
                next("Continue", to: firstTrial, when: chrome.isConnected)
            }
        case .page:
            Card(title: chrome.hasBrowser ? "Page" : "Window", step: stage.progress) {
                if chrome.hasBrowser {
                    Text("Press \(key) in Chrome.")
                } else {
                    Text("Press \(key) outside River.")
                }
            } status: {
                caught
            } footer: {
                if chrome.hasBrowser, trial.caught == nil, !trial.passed.contains(.page) {
                    Spacer()
                    Button("Open Chrome") { chrome.open(ChromeExtension.example) }
                        .buttonStyle(.raised)
                        .keyboardShortcut(.defaultAction)
                } else {
                    goOn(when: trial.caught != nil)
                }
            }
        case .sorting:
            Card(title: "Sorting", step: stage.progress) {
                EmptyView()
            } status: {
                VStack(alignment: .leading, spacing: 20) {
                    Fact(symbol: "photo", title: "Screens", detail: "Pages that fit in the window stay pictures.")
                    Fact(symbol: "doc.text", title: "Docs", detail: "Pages that run past the window become text.")
                }
            } footer: {
                Spacer()
                next("Continue", to: stage.following, when: true)
            }
        case .search:
            Card(title: "Search", step: stage.progress) {
                EmptyView()
            } status: {
                Steps(rows: [
                    Step(Text("Press \(bold(shortcuts[.search].label))"), isDone: trial.isSearchOpen),
                    Step(Text("Type a few words"), isDone: trial.hasSearched),
                ])
            } footer: {
                goOn(when: trial.hasSearched)
            }
        case .note:
            Card(title: "Note", step: stage.progress) {
                EmptyView()
            } status: {
                Steps(rows: [
                    Step(Text("Press \(bold(shortcuts[.note].label))"), isDone: trial.isNoteOpen),
                    Step(Text("Write something"), isDone: trial.isNoteWritten),
                ])
            } footer: {
                goOn(when: trial.isNoteWritten)
            }
        case .resume:
            Card(title: "Continue", step: stage.progress) {
                Text("Reopen what you left.")
            } status: {
                Steps(rows: [Step(Text("Press \(bold(shortcuts[.notch].label))"), isDone: trial.hasResumed)])
            } footer: {
                goOn(when: trial.hasResumed)
            }
        case .agents:
            Card(title: "Agents", step: stage.progress) {
                Text("Let Claude Code and Codex search, read and edit your library.")
            } status: {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: Binding(get: { commandLine.isOn }, set: { commandLine.turn(on: $0) })) {
                        Label("Command Line", systemImage: "terminal")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .padding(.horizontal, 14)
                    .frame(height: 48)
                    .background(Palette.chip, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(commandLine.failure ?? "You can change this in Settings.")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } footer: {
                goOn(when: true)
            }
        case .tour, .ready, .finished:
            Card(title: "Ready") {
                Text("Check the \(bold("menu bar")).")
            } status: {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Shortcut(keys: shortcuts[.capture].label, name: "Capture window")
                        Shortcut(keys: shortcuts[.region].label, name: "Capture selection")
                        Shortcut(keys: shortcuts[.search].label, name: "Search")
                        Shortcut(keys: shortcuts[.note].label, name: "New note")
                        Shortcut(keys: shortcuts[.notch].label, name: "Continue")
                    }
                    if !practice.ids.isEmpty {
                        Text("Your practice captures and notes will be deleted.")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } footer: {
                Spacer()
                Button("Done") { stage = .finished }.buttonStyle(.raised).keyboardShortcut(.defaultAction)
            }
        }
    }

    @ViewBuilder private var caught: some View {
        if let caught = trial.caught {
            VStack(alignment: .leading, spacing: 10) {
                Chip(text: saved ?? "Captured from \(caught.app)", symbol: "checkmark")
                Text(caught.title)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } else if let miss = trial.miss {
            Text(miss == .pageNotRead ? "Couldn't read it. Try again." : "Still getting ready.")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var saved: String? {
        switch trial.kind {
        case .doc: "Saved as a doc"
        case .picture: "Saved as a screenshot"
        case .file: "Saved as a PDF"
        case .note, .link, nil: nil
        }
    }

    @ViewBuilder private func status(for kind: Permissions.Kind) -> some View {
        if permissions.isGranted(kind) {
            Chip(text: "Allowed", symbol: "checkmark")
        } else if kind == .screenRecording, permissions.requested.contains(kind) {
            HStack(spacing: 8) {
                Button("Reopen River", systemImage: "arrow.clockwise", action: relaunch).buttonStyle(.raised)
                Button("Open Settings") { permissions.openSettings(for: kind) }.buttonStyle(.quiet)
            }
        } else {
            Button(kind == .accessibility ? "Allow Accessibility" : "Allow Screen Recording") { permissions.request(kind) }.buttonStyle(.raised)
        }
    }

    private func next(_ title: String, to next: CatchStage, when isAllowed: Bool) -> some View {
        Button(title) { stage = next }
            .buttonStyle(.raised)
            .keyboardShortcut(.defaultAction)
            .disabled(!isAllowed)
    }

    @ViewBuilder private func goOn(when isDone: Bool) -> some View {
        Spacer()
        next("Continue", to: stage.following, when: isDone || trial.passed.contains(stage))
    }

    private var setupSteps: Int { chrome.hasBrowser ? 3 : 2 }

    private var order: [CatchStage] {
        [.download, .read, .capture] + (chrome.hasBrowser ? [.chrome] : []) + CatchStage.trials + [.ready]
    }

    private var previous: CatchStage? {
        guard let index = order.firstIndex(of: stage), index > 0 else { return nil }
        return order[index - 1]
    }

    private var firstTrial: CatchStage { hasPracticed ? .ready : CatchStage.trials[0] }

    private var key: Text { bold(shortcuts[.capture].label) }

    private func bold(_ text: String) -> Text {
        Text(text).foregroundStyle(.primary)
    }
}

struct Card<Message: View, Status: View, Footer: View>: View {
    let title: String
    var step: String?
    @ViewBuilder let message: Message
    @ViewBuilder let status: Status
    @ViewBuilder let footer: Footer

    init(
        title: String, step: String? = nil,
        @ViewBuilder message: () -> Message,
        @ViewBuilder status: () -> Status = { EmptyView() },
        @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.step = step
        self.message = message()
        self.status = status()
        self.footer = footer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 40, weight: .bold))
                    .kerning(-1.1)
                Spacer()
                if let step {
                    Text(step)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            message
                .font(.system(size: 18, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 14)
            status
                .padding(.top, 24)
            Spacer(minLength: 0)
            HStack { footer }
        }
    }
}

struct Step {
    let text: Text
    let isDone: Bool

    init(_ text: Text, isDone: Bool) {
        self.text = text
        self.isDone = isDone
    }
}

struct Steps: View {
    let rows: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: 12) {
                    mark(index + 1, isDone: rows[index].isDone)
                    rows[index].text
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 1)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: rows.map(\.isDone))
    }

    private func mark(_ number: Int, isDone: Bool) -> some View {
        ZStack {
            if isDone {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Palette.good)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Text("\(number)")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Palette.gray)
                    .transition(.opacity)
            }
        }
        .frame(width: 22, height: 22)
        .background(Palette.chip, in: Circle())
    }
}

private struct Fact: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 22, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(detail)
                    .font(.system(size: 14, weight: .medium))
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct Shortcut: View {
    let keys: String
    let name: String

    var body: some View {
        HStack(spacing: 10) {
            Text(keys)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.body)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(minWidth: 60)
                .frame(height: Control.small)
                .background(Palette.chip, in: Control.chip)
            Text(name)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
