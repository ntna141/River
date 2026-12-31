import RiverDesign
import RiverLibrary
import RiverUI
import SwiftUI

struct SettingsView: View {
    let river: River
    let importer: PhotoImporter?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.importQueue) private var queue
    @State private var imports = ImportList()
    @State private var isShowingTips = false
    @State private var isShowingActionButton = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @AppStorage(LibraryLayout.storageKey) private var layout = LibraryLayout.grid

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: "Settings", close: { dismiss() })
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if let queue, !imports.jobs.isEmpty {
                        ImportRows(imports, queue: queue)
                    }
                    SettingsGroup {
                        SettingsRow("Appearance", symbol: "circle.lefthalf.filled") {
                            Segments(options: Appearance.allCases.map { ($0, $0.title) }, selection: $appearance)
                                .frame(width: 186)
                        }
                        SettingsRow("Layout", symbol: "rectangle.grid.1x2") {
                            Segments(options: LibraryLayout.allCases.map { ($0, $0.title) }, selection: $layout)
                                .frame(width: 124)
                        }
                    }
                    SettingsGroup("Library", note: river.settingsNote) {
                        SettingsRow("iCloud Sync", symbol: "icloud") {
                            SyncControl(river: river)
                        }
                        SearchModelsRow(river: river)
                        if let importer, case .running(let done, let total) = importer.state {
                            SettingsRow("Photos", status: "\(done) of \(total)", symbol: "photo.on.rectangle") {
                                Button("Stop", systemImage: "stop.fill") { importer.cancel() }
                                    .buttonStyle(.raised)
                            }
                        }
                        RecentlyDeletedRow(library: river.library)
                        ExportRow(library: river.library)
                    }
                    SettingsGroup {
                        SettingsRow("Tips", symbol: "lightbulb") {
                            Button("Open") { isShowingTips = true }
                                .buttonStyle(.raised)
                        }
                        if ActionButton.isAvailable {
                            SettingsRow("Action Button", symbol: "button.vertical.left.press") {
                                Button("Set up") { isShowingActionButton = true }
                                    .buttonStyle(.raised)
                            }
                        }
                    }
                    AboutGroup(version: Self.version)
                }
                .padding(EdgeInsets(top: 10, leading: 16, bottom: 24, trailing: 16))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.raised.ignoresSafeArea())
        .task { await imports.watch(queue) }
        .sheet(isPresented: $isShowingTips) { SharingTips() }
        .sheet(isPresented: $isShowingActionButton) { ActionButtonSetup() }
    }
}
