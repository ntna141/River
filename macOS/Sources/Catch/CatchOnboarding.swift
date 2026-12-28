import RiverDesign
import RiverHelperLink
import RiverMacCapture
import RiverUI
import SwiftUI

enum CatchStage: String, CaseIterable {
    case intro, read, capture, chrome, press, page, search, note, ready, finished

    var isOpen: Bool { self != .finished }

    var isSetup: Bool {
        switch self {
        case .intro, .read, .capture, .chrome: true
        case .press, .page, .search, .note, .ready, .finished: false
        }
    }

    static var saved: CatchStage {
        UserDefaults.standard.string(forKey: PreferenceKey.catchOnboarding).flatMap(CatchStage.init) ?? .intro
    }
}

struct CatchOnboarding: View {
    @Binding var stage: CatchStage
    let chrome: ChromeExtension
    let trial: CatchTrial
    let shortcuts: ShortcutStore
    let comeBack: @MainActor () -> Void
    @AppStorage(PreferenceKey.catchPracticed) private var hasPracticed = false
    @State private var permissions = Permissions()
    @State private var drill = ChordDrill()

    var body: some View {
        HStack(spacing: 0) {
            CatchVisual(stage: stage, chrome: chrome, trial: trial, drill: drill, shortcuts: shortcuts)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.primary.opacity(0.04))
                .clipped()
            card
                .padding(EdgeInsets(top: 32, leading: 32, bottom: 24, trailing: 32))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .id(stage)
                .transition(.opacity)
        }
        .frame(width: 620, height: 360)
        .interactiveDismissDisabled(true)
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
            if stage == .press {
                drill.start(shortcuts[.capture])
            } else {
                drill.stop()
            }
            if stage == .ready {
                hasPracticed = true
            }
        }
        .onDisappear(perform: drill.stop)
        .onChange(of: chrome.isConnected) { _, isConnected in
            if isConnected, stage == .chrome, chrome.isAsked {
                comeBack()
            }
        }
        .onChange(of: trial.caught) { _, caught in
            guard caught != nil, stage == .page else { return }
            Task {
                try? await Task.sleep(for: .seconds(1.4))
                comeBack()
            }
        }
    }

    @ViewBuilder private var card: some View {
        switch stage {
        case .intro:
            Card(title: "Capture") {
                Text("Press \(key) in any app to capture \(bold("the window and its text")) in River.")
            } footer: {
                Spacer()
                Button("Set up") { stage = .read }.buttonStyle(.raised).keyboardShortcut(.defaultAction)
            }
        case .read:
            Card(title: "Read", step: "1/\(setupSteps)") {
                Text("River needs \(bold("Accessibility")) to read the text in the window.")
            } status: {
                status(for: .accessibility)
            } footer: {
                Spacer()
                next("Continue", to: .capture, when: permissions.accessibility)
            }
        case .capture:
            Card(title: "Capture", step: "2/\(setupSteps)") {
                Text("River needs \(bold("Screen Recording")) to take the picture.")
            } status: {
                status(for: .screenRecording)
            } footer: {
                Spacer()
                next("Continue", to: chrome.hasBrowser ? .chrome : practice, when: permissions.screenRecording)
            }
        case .chrome:
            Card(title: "Chrome", step: "3/3") {
                Text("River needs \(bold("its extension")) to read the pages you capture in Chrome.")
            } status: {
                Steps(rows: [
                    Step(Text("Open the \(bold("Chrome Web Store"))"), isDone: chrome.isAsked || chrome.isConnected),
                    Step(Text("Choose \(bold("Add to Chrome")), then \(bold("Add extension"))"), isDone: chrome.isConnected),
                    Step(Text("Come back. River connects by itself"), isDone: chrome.isConnected),
                ])
            } footer: {
                if chrome.isConnected {
                    Chip(text: "Connected", symbol: "checkmark")
                } else if chrome.isAsked {
                    Button("Open again", systemImage: "arrow.up.right", action: chrome.add).buttonStyle(.quiet)
                } else {
                    Button("Add to Chrome", systemImage: "puzzlepiece.extension", action: chrome.add).buttonStyle(.raised)
                }
                Spacer()
                next("Continue", to: practice, when: chrome.isConnected)
            }
        case .press:
            Card(title: "Press", step: step(.press)) {
                Text("Hold \(key), then let go. Other shortcuts with \(key) keep working.")
            } status: {
                Steps(rows: [
                    Step(Text("Hold \(key) and \(bold("let go"))"), isDone: drill.hasCaptured),
                    Step(Text("Hold \(key), \(bold("tap a letter")), let go"), isDone: drill.hasCancelled),
                ])
            } footer: {
                skip(to: .page)
                Spacer()
                next("Continue", to: .page, when: drill.hasCaptured && drill.hasCancelled)
            }
        case .page:
            Card(title: chrome.hasBrowser ? "Page" : "Window", step: step(.page)) {
                if chrome.hasBrowser {
                    Text("Open \(bold("a page in Chrome")) and press \(key) on it.")
                } else {
                    Text("Switch to \(bold("another app")) and press \(key) on it.")
                }
            } status: {
                caught
            } footer: {
                skip(to: .search)
                Spacer()
                next("Continue", to: .search, when: trial.caught != nil)
            }
        case .search:
            Card(title: "Search", step: step(.search)) {
                Text("Press \(bold(shortcuts[.search].label)) in any app, then type \(bold("what you remember")).")
            } status: {
                Steps(rows: [
                    Step(Text("Open search with \(bold(shortcuts[.search].label))"), isDone: trial.isSearchOpen),
                    Step(Text("Type \(bold("a few words"))"), isDone: trial.hasSearched),
                ])
            } footer: {
                skip(to: .note)
                Spacer()
                next("Continue", to: .note, when: trial.hasSearched)
            }
        case .note:
            Card(title: "Note", step: step(.note)) {
                Text("Press \(bold(shortcuts[.note].label)) in any app and write. \(bold("It saves itself."))")
            } status: {
                Steps(rows: [
                    Step(Text("Open a note with \(bold(shortcuts[.note].label))"), isDone: trial.isNoteOpen),
                    Step(Text("Write \(bold("a thought"))"), isDone: trial.isNoteWritten),
                ])
            } footer: {
                skip(to: .ready)
                Spacer()
                next("Continue", to: .ready, when: trial.isNoteWritten)
            }
        case .ready, .finished:
            Card(title: "Ready") {
                Text("River waits in the \(bold("menu bar")). These work in any app.")
            } status: {
                VStack(alignment: .leading, spacing: 8) {
                    Shortcut(keys: shortcuts[.capture].label, name: "Capture the window")
                    Shortcut(keys: shortcuts[.search].label, name: "Search")
                    Shortcut(keys: shortcuts[.note].label, name: "New note")
                    Shortcut(keys: shortcuts[.notch].label, name: "Continue where you left off")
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
                Chip(text: "Captured from \(caught.app)", symbol: "checkmark")
                Text(caught.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if chrome.hasBrowser {
                    Button("Open an example", systemImage: "arrow.up.right") { chrome.open(ChromeExtension.example) }
                        .buttonStyle(.raised)
                }
                if let miss = trial.miss {
                    Text(miss == .pageNotRead ? "Page not read. Stay on the window until the frame fades." : "River is still getting ready. Try again in a moment.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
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
            Button("Allow") { permissions.request(kind) }.buttonStyle(.raised)
        }
    }

    private func next(_ title: String, to next: CatchStage, when isAllowed: Bool) -> some View {
        Button(title) { stage = next }
            .buttonStyle(.raised)
            .keyboardShortcut(.defaultAction)
            .disabled(!isAllowed)
    }

    private func skip(to next: CatchStage) -> some View {
        Button("Skip") { stage = next }.buttonStyle(.quiet)
    }

    private var setupSteps: Int { chrome.hasBrowser ? 3 : 2 }

    private var trials: [CatchStage] {
        (shortcuts[.capture].isChord && shortcuts[.capture].doubled == nil ? [.press] : []) + [.page, .search, .note]
    }

    private var practice: CatchStage { hasPracticed ? .ready : trials[0] }

    private var key: Text { bold(shortcuts[.capture].label) }

    private func step(_ stage: CatchStage) -> String {
        "\((trials.firstIndex(of: stage) ?? 0) + 1)/\(trials.count)"
    }

    private func bold(_ text: String) -> Text {
        Text(text).foregroundStyle(.primary)
    }
}

private struct Card<Message: View, Status: View, Footer: View>: View {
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
                    .font(.system(size: 32, weight: .bold))
                    .kerning(-1.1)
                Spacer()
                if let step {
                    Text(step)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            message
                .font(.system(size: 15, weight: .semibold))
                .kerning(-0.2)
                .foregroundStyle(.secondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            status
                .padding(.top, 18)
            Spacer(minLength: 0)
            HStack { footer }
        }
    }
}

private struct Step {
    let text: Text
    let isDone: Bool

    init(_ text: Text, isDone: Bool) {
        self.text = text
        self.isDone = isDone
    }
}

private struct Steps: View {
    let rows: [Step]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .top, spacing: 9) {
                    mark(index + 1, isDone: rows[index].isDone)
                    rows[index].text
                        .font(.system(size: 13, weight: .medium))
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
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Palette.good)
                    .transition(.scale.combined(with: .opacity))
            } else {
                Text("\(number)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.gray)
                    .transition(.opacity)
            }
        }
        .frame(width: 18, height: 18)
        .background(Palette.chip, in: Circle())
    }
}

private struct Shortcut: View {
    let keys: String
    let name: String

    var body: some View {
        HStack(spacing: 10) {
            Text(keys)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.body)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 9)
                .frame(minWidth: 46)
                .frame(height: Control.small)
                .background(Palette.chip, in: Control.chip)
            Text(name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }
}
