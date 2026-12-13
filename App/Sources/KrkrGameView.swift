import SwiftUI

/// SwiftUI wrapper for the full-screen KiriKiri game screen.
struct KrkrGameView: UIViewControllerRepresentable {
    let folder: URL
    let exeName: String
    let onExit: () -> Void

    func makeUIViewController(context: Context) -> KrkrGameViewController {
        KrkrGameViewController(folder: folder, exeName: exeName, onExit: onExit)
    }

    func updateUIViewController(_ controller: KrkrGameViewController, context: Context) {}
}
