import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// 系统文件选择器（asCopy: true）。
/// 关键点：asCopy 让系统把用户选的文件直接复制进 App 沙盒再去读，
/// 不需要 security-scoped 权限，也不会因为 iCloud / 第三方文件提供者读不到。
struct SystemFilePicker: UIViewControllerRepresentable {
    let types: [UTType]
    var allowsMultiple: Bool = true
    let onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        controller.allowsMultipleSelection = allowsMultiple
        controller.shouldShowFileExtensions = true
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: ([URL]) -> Void

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            let fm = FileManager.default
            let stable = urls.compactMap { url -> URL? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }

                let dest = fm.temporaryDirectory
                    .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
                if (try? fm.copyItem(at: url, to: dest)) != nil {
                    return dest
                }
                if let data = try? Data(contentsOf: url), !data.isEmpty {
                    if (try? data.write(to: dest, options: .atomic)) != nil {
                        return dest
                    }
                }
                return nil
            }
            onPick(stable)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            onPick([])
        }
    }
}
