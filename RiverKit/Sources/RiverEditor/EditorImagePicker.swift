#if os(macOS)
import AppKit
#else
import PhotosUI
import UIKit
#endif
import UniformTypeIdentifiers

@MainActor
enum EditorImagePicker {
    #if os(macOS)
    static func pick(from view: EditorWebView, completion: @escaping @MainActor ([Data]) -> Void) {
        guard let window = view.window, window.attachedSheet == nil else {
            completion([])
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        panel.beginSheetModal(for: window) { response in
            let files = response == .OK ? panel.urls : []
            Task {
                completion(await read(files))
            }
        }
    }

    private nonisolated static func read(_ files: [URL]) async -> [Data] {
        files.compactMap { try? Data(contentsOf: $0) }
    }
    #else
    private static let limit = 10
    private static var delegate: Delegate?

    static func pick(from view: EditorWebView, completion: @escaping @MainActor ([Data]) -> Void) {
        guard delegate == nil, var top = view.window?.rootViewController else {
            completion([])
            return
        }
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        var configuration = PHPickerConfiguration()
        configuration.filter = .images
        configuration.selectionLimit = limit
        configuration.selection = .ordered
        configuration.preferredAssetRepresentationMode = .current
        let picker = PHPickerViewController(configuration: configuration)
        let waiting = Delegate { images in
            delegate = nil
            completion(images)
        }
        delegate = waiting
        picker.delegate = waiting
        picker.presentationController?.delegate = waiting
        top.present(picker, animated: true)
    }

    private final class Delegate: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
        private var finish: (([Data]) -> Void)?

        init(finish: @escaping ([Data]) -> Void) {
            self.finish = finish
        }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            Task {
                var images: [Data] = []
                for result in results {
                    if let image = await Self.data(of: result.itemProvider) {
                        images.append(image)
                    }
                }
                end(images)
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            end([])
        }

        private func end(_ images: [Data]) {
            finish?(images)
            finish = nil
        }

        private static func data(of provider: NSItemProvider) async -> Data? {
            await withCheckedContinuation { continuation in
                _ = provider.loadDataRepresentation(for: .image) { data, _ in
                    continuation.resume(returning: data)
                }
            }
        }
    }
    #endif
}
