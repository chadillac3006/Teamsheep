import SwiftUI

/// Which part of a photo becomes the background: it fills a frame shaped like the screen, to be pinched and dragged
/// until the right part is inside.
struct PlacePictureView: View {
    let image: UIImage
    let done: (UIImage?) -> Void
    @State private var scroll = CropScroll()

    var body: some View {
        ZStack {
            Ts.solidPage.ignoresSafeArea()
            VStack(spacing: 14) {
                Text(tr("Place the picture")).font(.ts(20, weight: .bold)).foregroundColor(Ts.title)
                Text(tr("Pinch and drag: the part inside the frame is what every screen shows."))
                    .font(.ts(13)).foregroundColor(Ts.muted).multilineTextAlignment(.center)
                CropFrame(image: image, scroll: scroll)
                    .aspectRatio(Self.shape, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Ts.accent, lineWidth: 2))
                HStack {
                    Button(tr("Cancel")) { done(nil) }.foregroundColor(Ts.muted)
                    Spacer()
                    Button(action: { done(Self.cut(image, scroll.part)) }) {
                        Text(tr("Use this part")).font(.ts(16, weight: .bold)).foregroundColor(.white)
                            .padding(.horizontal, 22).padding(.vertical, 12).background(Capsule().fill(Ts.accentFill))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(20)
        }
        .tsScheme()
    }

    /// The screen held upright, whichever way the phone is now.
    static var shape: CGFloat {
        let s = UIScreen.main.bounds.size
        return min(s.width, s.height) / max(s.width, s.height)
    }

    /// [part] of the picture (0 - 1 each way), at most 2600 pixels high.
    static func cut(_ image: UIImage, _ part: CGRect) -> UIImage {
        let full = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let r = CGRect(x: part.minX * full.width, y: part.minY * full.height, width: part.width * full.width, height: part.height * full.height)
        guard r.width >= 1, r.height >= 1 else { return image }
        let k = min(1, 2600 / max(r.width, r.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // Drawn, not cut from the pixels: photos are often stored lying on their side
        return UIGraphicsImageRenderer(size: CGSize(width: (r.width * k).rounded(), height: (r.height * k).rounded()), format: format).image { _ in
            image.draw(in: CGRect(x: -r.minX * k, y: -r.minY * k, width: full.width * k, height: full.height * k))
        }
    }
}

struct CropFrame: UIViewRepresentable {
    let image: UIImage
    let scroll: CropScroll
    func makeUIView(context: Context) -> CropScroll { scroll.show(image); return scroll }
    func updateUIView(_ view: CropScroll, context: Context) {}
}

/// A picture that always covers its frame.
final class CropScroll: UIScrollView, UIScrollViewDelegate {
    private let picture = UIImageView()
    private var laidOut = CGSize.zero

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        bouncesZoom = false
        addSubview(picture)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func show(_ image: UIImage) { picture.image = image; laidOut = .zero; setNeedsLayout() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOut, bounds.width > 0, bounds.height > 0, let size = picture.image?.size, size.width > 0, size.height > 0 else { return }
        laidOut = bounds.size
        zoomScale = 1
        let k = max(laidOut.width / size.width, laidOut.height / size.height)
        picture.frame = CGRect(x: 0, y: 0, width: size.width * k, height: size.height * k)
        contentSize = picture.frame.size
        contentOffset = CGPoint(x: (contentSize.width - laidOut.width) / 2, y: (contentSize.height - laidOut.height) / 2)   // its middle first
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }

    /// What is inside the frame, as parts of the picture (0 - 1 each way).
    var part: CGRect {
        guard contentSize.width > 0, contentSize.height > 0 else { return CGRect(x: 0, y: 0, width: 1, height: 1) }
        let w = min(1, bounds.width / contentSize.width), h = min(1, bounds.height / contentSize.height)
        let x = min(max(0, contentOffset.x / contentSize.width), 1 - w), y = min(max(0, contentOffset.y / contentSize.height), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
