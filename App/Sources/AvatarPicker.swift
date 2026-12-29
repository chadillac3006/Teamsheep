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


/// Photos for the chat: up to five, each shrunk to 1600 px on the long side as a JPEG.
struct PhotoPicker: UIViewControllerRepresentable {
    let picked: ([Data]) -> Void
    @Environment(\.presentationMode) private var presentation

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 5
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    static func chatJPEG(_ image: UIImage, longSide: CGFloat = 1600) -> Data? {
        let big = max(image.size.width, image.size.height)
        guard big > 0 else { return nil }
        let scale = min(1, longSide / big)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.8)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPicker
        init(_ p: PhotoPicker) { parent = p }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.presentation.wrappedValue.dismiss()
            let group = DispatchGroup()
            var out = [Int: Data]()
            let lock = NSLock()
            for (i, r) in results.enumerated() where r.itemProvider.canLoadObject(ofClass: UIImage.self) {
                group.enter()
                r.itemProvider.loadObject(ofClass: UIImage.self) { image, _ in
                    if let image = image as? UIImage, let data = PhotoPicker.chatJPEG(image) { lock.lock(); out[i] = data; lock.unlock() }
                    group.leave()
                }
            }
            group.notify(queue: .main) { self.parent.picked(out.keys.sorted().compactMap { out[$0] }) }
        }
    }
}


/// Takes one photo with the phone's camera for the chat.
struct PhotoTaker: UIViewControllerRepresentable {
    let taken: (Data) -> Void
    @Environment(\.presentationMode) private var presentation

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: PhotoTaker
        init(_ p: PhotoTaker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage, let jpeg = PhotoPicker.chatJPEG(image) { parent.taken(jpeg) }
            parent.presentation.wrappedValue.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.presentation.wrappedValue.dismiss() }
    }
}
