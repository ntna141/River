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
                LibraryView(
                    river: river, progress: appDelegate.progress, settings: appDelegate.settings, request: appDelegate.request,
                    isCovered: catchStage.isOpen
                )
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
        .onChange(of: appDelegate.tip(at: catchStage), initial: true) { _, tip in
            appDelegate.helper.showTip(tip)
        }
        .onDisappear {
            appDelegate.helper.showTip(nil)
        }
        .overlay {
            ZStack {
                if catchStage == .tour {
                    TourCover(
                        stage: $catchStage, tour: appDelegate.tour, trial: appDelegate.trial, chrome: appDelegate.chrome,
                        front: appDelegate.front, shortcuts: appDelegate.shortcuts, request: appDelegate.request, comeBack: appDelegate.showWindow
                    )
                    .transition(.opacity)
                } else if catchStage.isOpen {
                    OnboardingCover(size: CatchOnboarding.size) {
                        CatchOnboarding(
                            stage: $catchStage, chrome: appDelegate.chrome, trial: appDelegate.trial, practice: appDelegate.practice,
                            shortcuts: appDelegate.shortcuts, commandLine: appDelegate.commandLine,
                            comeBack: appDelegate.showWindow
                        )
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: catchStage.isOpen)
        }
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
            .environment(appDelegate.tour)
            .environment(\.importQueue, appDelegate.imports)
    }
}
