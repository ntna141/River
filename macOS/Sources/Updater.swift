import AppKit
import Foundation
import Sparkle

@MainActor @Observable
final class Updater: NSObject {
    private static let pollInterval: Duration = .seconds(600)
    private static let activeCooldown: TimeInterval = 120

    private(set) var availableVersion: String?
    private(set) var canCheck = false

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var lastProbe: Date = .distantPast
    @ObservationIgnored private var immediateInstall: (() -> Void)?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    var isConfigured: Bool {
        let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        return !(feed ?? "").isEmpty && !(key ?? "").isEmpty
    }

    override init() {
        super.init()
        guard isConfigured else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        self.controller = controller
        canCheck = controller.updater.canCheckForUpdates
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.canCheck = value
            }
        }
        if controller.updater.automaticallyChecksForUpdates {
            lastProbe = Date()
            controller.updater.checkForUpdatesInBackground()
        }
        startPolling()
    }

    deinit {
        pollTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    func check() {
        lastProbe = Date()
        controller?.checkForUpdates(nil)
    }

    func install() {
        if let immediateInstall {
            immediateInstall()
            return
        }
        controller?.checkForUpdates(nil)
    }

    private func startPolling() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(didBecomeActive),
            name: NSApplication.didBecomeActiveNotification,
            object: nil
        )
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.pollInterval)
                guard !Task.isCancelled else { break }
                self?.probe()
            }
        }
    }

    @objc private func didBecomeActive(_ notification: Notification) {
        probeIfStale()
    }

    private func probeIfStale() {
        guard Date().timeIntervalSince(lastProbe) >= Self.activeCooldown else { return }
        probe()
    }

    private func probe() {
        guard let updater = controller?.updater,
              updater.automaticallyChecksForUpdates,
              !updater.sessionInProgress,
              immediateInstall == nil
        else { return }
        lastProbe = Date()
        updater.checkForUpdateInformation()
    }
}

extension Updater: SPUUpdaterDelegate {
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        availableVersion = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        availableVersion = nil
        immediateInstall = nil
    }

    func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        availableVersion = item.displayVersionString
        immediateInstall = immediateInstallHandler
        return true
    }

    func updater(
        _ updater: SPUUpdater,
        userDidMake choice: SPUUserUpdateChoice,
        forUpdate updateItem: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        if choice == .skip {
            availableVersion = nil
            immediateInstall = nil
        }
    }
}

extension Updater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool {
        true
    }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool,
        forUpdate update: SUAppcastItem,
        state: SPUUserUpdateState
    ) {
        let version = update.displayVersionString
        MainActor.assumeIsolated {
            availableVersion = version
        }
    }
}
