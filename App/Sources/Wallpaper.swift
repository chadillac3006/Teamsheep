import SwiftUI
import PhotosUI

/// The background picture (Settings, UI): kept on this phone as one JPEG no larger than a screen needs.
enum Wallpaper {
    static var file: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("background.jpg")
    }

    private static var cached: (number: Int, image: UIImage)?

    /// The picture with [number] (0: none); a new picture gets a new number, so an old one is never shown for it.
    static func image(_ number: Int, at url: URL = file) -> UIImage? {
        guard number != 0 else { cached = nil; return nil }
        if let c = cached, c.number == number { return c.image }
        guard let image = UIImage(contentsOfFile: url.path) else { return nil }
        cached = (number, image)
        return image
    }

    static func save(_ jpeg: Data, at url: URL = file) -> Bool {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try jpeg.write(to: url, options: .atomic)
            return true
        } catch { return false }
    }

    static func remove(at url: URL = file) {
        cached = nil
        try? FileManager.default.removeItem(at: url)
    }
}

/// The page behind the connect and server screens: its colour, or the background picture filling it.
struct Backdrop: View {
    let look: Look

    var body: some View {
        ZStack {
            Ts.solidPage
            if let image = Wallpaper.image(look.picture) {
                GeometryReader { g in
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height).clipped()
                }
                .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
    }
}

/// Picks one photo for the background (nil: it couldn't be read).
struct WallpaperPicker: UIViewControllerRepresentable {
    let picked: (UIImage?) -> Void
    @Environment(\.presentationMode) private var presentation

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: WallpaperPicker
        init(_ p: WallpaperPicker) { parent = p }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.presentation.wrappedValue.dismiss()
            guard let item = results.first?.itemProvider else { return }   // cancelled
            guard item.canLoadObject(ofClass: UIImage.self) else { parent.picked(nil); return }
            item.loadObject(ofClass: UIImage.self) { image, _ in
                // Once this window is gone: iOS drops a new one that opens while another is closing
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.parent.picked(image as? UIImage) }
            }
        }
    }
}
