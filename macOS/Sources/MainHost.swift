import AppKit
import RiverUI
import SwiftUI

struct MainHost: View {
    let appDelegate: AppDelegate
    @Binding var catchStage: CatchStage
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            switch appDelegate.river {
            case .success(let river):
                LibraryView(river: river, progress: appDelegate.progress, settings: appDelegate.settings, request: appDelegate.request)
            case .failure(let error):
                ContentUnavailableView(
                    "River could not open its library", systemImage: "exclamationmark.triangle",
                    description: Text(error.localizedDescription)
                )
            }
        }
        .services(of: appDelegate)
        .background(WindowBinder { window in
            appDelegate.registerMainWindow(window)
        })
        .onAppear {
            appDelegate.openMainWindow = { openWindow(id: "main") }
            appDelegate.setOnboarding(catchStage)
        }
        .onChange(of: catchStage) { _, stage in
            appDelegate.setOnboarding(stage)
        }
        .sheet(isPresented: showsCatchOnboarding) {
            CatchOnboarding(
                stage: $catchStage, chrome: appDelegate.chrome, trial: appDelegate.trial, shortcuts: appDelegate.shortcuts,
                comeBack: appDelegate.showWindow
            )
        }
    }

    private var showsCatchOnboarding: Binding<Bool> {
        Binding(
            get: { catchStage.isOpen },
            set: { if !$0, catchStage == .ready { catchStage = .finished } }
        )
    }
}

private struct WindowBinder: NSViewRepresentable {
    let onWindow: (NSWindow) -> Void

    final class Probe: NSView {
        var onWindow: (NSWindow) -> Void = { _ in }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window {
                onWindow(window)
            }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.onWindow = onWindow
        return probe
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Probe, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    func updateNSView(_ probe: Probe, context: Context) {
        probe.onWindow = onWindow
        if let window = probe.window {
            onWindow(window)
        }
    }
}

extension View {
    func services(of appDelegate: AppDelegate) -> some View {
        environment(appDelegate.shortcuts)
            .environment(appDelegate.chrome)
            .environment(appDelegate.commandLine)
            .environment(appDelegate.updates)
            .environment(\.importQueue, appDelegate.imports)
    }
}
