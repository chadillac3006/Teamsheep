import SwiftUI

/// A chat picture over the whole screen: pinch or double-tap to zoom, and share (which also saves it to Photos).
struct PictureViewer: View {
    let file: ServerFile
    let close: () -> Void
    @State private var image: UIImage?
    @State private var copy: URL?

    var body: some View {
        ShownPicture(image: image, copy: copy, close: close)
        .onAppear {
            ServerImages.shared.load(file) { found in
                image = found
                if found != nil { ServerImages.shared.copyToShare(file) { copy = $0 } }
            }
        }
        .onDisappear { if let url = copy { try? FileManager.default.removeItem(at: url) } }
    }
}

/// A picture with its two buttons; nil: it is still on its way.
struct ShownPicture: View {
    let image: UIImage?
    let copy: URL?
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = image { ZoomableImage(image: image).ignoresSafeArea() } else { ProgressView().tint(.white) }
            VStack {
                HStack {
                    if let url = copy { ShareButton(url: url) }
                    Spacer()
                    Button(action: close) {
                        Image(systemName: "xmark").font(.ts(20, weight: .semibold)).foregroundColor(.white).padding(12)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                    }
                    .accessibilityLabel(tr("Close"))
                }
                Spacer()
            }
            .padding(16)
        }
    }
}

struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomScroll {
        let v = UIImageView(image: image)
        v.contentMode = .scaleAspectFit
        return ZoomScroll(v)
    }

    func updateUIView(_ view: ZoomScroll, context: Context) { (view.content as? UIImageView)?.image = image }
}

/// What a picture file is called when it is shared, from its first bytes: apps go by the ending.
enum PictureFile {
    static func ending(_ d: Data) -> String {
        let b = [UInt8](d.prefix(12))
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "png" }
        if b.starts(with: [0x47, 0x49, 0x46]) { return "gif" }
        if b.count >= 12, Array(b[0..<4]) == Array("RIFF".utf8), Array(b[8..<12]) == Array("WEBP".utf8) { return "webp" }
        return "jpg"
    }
}
