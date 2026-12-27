import SwiftUI
import PhotosUI
import UIKit

/// Picks a photo (no photo-library permission needed) and hands back a few smaller versions, biggest first:
/// a server that finds the first too big gets the next one.
struct AvatarPicker: UIViewControllerRepresentable {
    let picked: ([Data]) -> Void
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
        let parent: AvatarPicker
        init(_ p: AvatarPicker) { parent = p }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.presentation.wrappedValue.dismiss()
            guard let item = results.first?.itemProvider, item.canLoadObject(ofClass: UIImage.self) else { return }
            item.loadObject(ofClass: UIImage.self) { image, _ in
                guard let image = image as? UIImage else { return }
                let versions = AvatarPicker.versions(of: image)
                DispatchQueue.main.async { self.parent.picked(versions) }
            }
        }
    }

    /// Square-cropped JPEGs: 320 px at two qualities, then 200 px and 128 px.
    static func versions(of image: UIImage) -> [Data] {
        let steps: [(CGFloat, CGFloat)] = [(320, 0.85), (320, 0.6), (200, 0.6), (128, 0.5)]
        return steps.compactMap { side, quality in
            square(image, side: side).jpegData(compressionQuality: quality)
        }
    }

    static func square(_ image: UIImage, side: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        let crop = min(w, h)
        let scale = side / crop
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: -(w - crop) / 2 * scale, y: -(h - crop) / 2 * scale, width: w * scale, height: h * scale))
        }
    }
}
