import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// A picked photo at the size it is needed, read straight from its file. An iPhone's photos have 24 or 48 megapixels: several
/// of them unpacked whole would take more memory than iOS lets an app have.
enum SmallPhoto {
    static func load(_ item: NSItemProvider, longSide: CGFloat, _ done: @escaping (UIImage?) -> Void) {
        func whole() {
            guard item.canLoadObject(ofClass: UIImage.self) else { return done(nil) }
            item.loadObject(ofClass: UIImage.self) { image, _ in done(image as? UIImage) }
        }
        guard item.hasItemConformingToTypeIdentifier(UTType.image.identifier) else { return whole() }
        item.loadFileRepresentation(forTypeIdentifier: UTType.image.identifier) { url, _ in
            if let url = url, let image = autoreleasepool(invoking: { read(url, longSide: longSide) }) { done(image) } else { whole() }
        }
    }

    /// The picture at [url], upright, at most [longSide] points long.
    static func read(_ url: URL, longSide: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                    kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longSide]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, how as CFDictionary).map { UIImage(cgImage: $0) }
    }
}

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
            guard let item = results.first?.itemProvider else { return }
            SmallPhoto.load(item, longSide: 1600) { image in
                guard let image = image else { return }
                let versions = AvatarPicker.versions(of: image)
                DispatchQueue.main.async { self.parent.picked(versions) }
            }
        }
    }

    /// Square-cropped JPEGs: 320 px at two qualities, then 200 px and 128 px.
    static func versions(of image: UIImage) -> [Data] {
        let steps: [(CGFloat, CGFloat)] = [(320, 0.85), (320, 0.6), (200, 0.6), (128, 0.5)]
        return steps.compactMap { side, quality in
            PlainJPEG.data(square(image, side: side), quality: quality)
        }
    }

    static func square(_ image: UIImage, side: CGFloat) -> UIImage {
        let w = image.size.width, h = image.size.height
        let crop = min(w, h)
        let scale = side / crop
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true; format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            image.draw(in: CGRect(x: -(w - crop) / 2 * scale, y: -(h - crop) / 2 * scale, width: w * scale, height: h * scale))
        }
    }
}


/// Photos for the chat: up to ten, each shrunk to 1600 px on the long side as a JPEG.
struct PhotoPicker: UIViewControllerRepresentable {
    let picked: ([Data]) -> Void
    @Environment(\.presentationMode) private var presentation

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 10
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// One after the other, so that only one is unpacked at a time; [done] on the main thread, in the order they were picked.
    static func shrink(_ items: [NSItemProvider], so far: [Data] = [], _ done: @escaping ([Data]) -> Void) {
        guard let item = items.first else { DispatchQueue.main.async { done(far) }; return }
        SmallPhoto.load(item, longSide: 1600) { image in
            let jpeg = image.flatMap { i in autoreleasepool { chatJPEG(i) } }
            shrink(Array(items.dropFirst()), so: far + (jpeg.map { [$0] } ?? []), done)
        }
    }

    static func chatJPEG(_ image: UIImage, longSide: CGFloat = 1600) -> Data? {
        let big = max(image.size.width, image.size.height)
        guard big > 0 else { return nil }
        let scale = min(1, longSide / big)
        let size = CGSize(width: (image.size.width * scale).rounded(), height: (image.size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        format.preferredRange = .standard
        return PlainJPEG.data(UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }, quality: 0.8)
    }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let parent: PhotoPicker
        init(_ p: PhotoPicker) { parent = p }
        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            parent.presentation.wrappedValue.dismiss()
            PhotoPicker.shrink(results.map { $0.itemProvider }) { self.parent.picked($0) }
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


/// JPEGs in plain sRGB colours without an embedded colour profile: the TeamSpeak 6 app doesn't show a profile picture that
/// has one, and iPhone photos do (Display P3).
enum PlainJPEG {
    static func data(_ image: UIImage, quality: CGFloat) -> Data? { image.jpegData(compressionQuality: quality).map(withoutProfile) }

    /// The same JPEG without its colour profile pieces (APP2 "ICC_PROFILE").
    static func withoutProfile(_ jpeg: Data) -> Data {
        let b = [UInt8](jpeg)
        guard b.count > 4, b[0] == 0xff, b[1] == 0xd8 else { return jpeg }
        let name = Array("ICC_PROFILE".utf8)
        var out = Data(b[0..<2]), i = 2
        while i + 4 <= b.count, b[i] == 0xff, b[i + 1] != 0xda {
            let end = i + 2 + (Int(b[i + 2]) << 8 | Int(b[i + 3]))
            guard end > i + 3, end <= b.count else { return jpeg }
            let profile = b[i + 1] == 0xe2 && end - i - 4 >= name.count && Array(b[(i + 4)..<(i + 4 + name.count)]) == name
            if !profile { out.append(contentsOf: b[i..<end]) }
            i = end
        }
        out.append(contentsOf: b[i...])
        return out
    }
}
