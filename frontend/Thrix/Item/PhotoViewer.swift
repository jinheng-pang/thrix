import SwiftUI
import UIKit

/// An item's photos full screen on black, to see labels and flaws up close. Pinch or
/// double-tap to zoom, swipe between photos, and swipe down or tap ✕ to close.
struct PhotoViewer: View {
    let photos: ItemPagePhotos
    @Binding var index: Int
    let onTryAgain: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    /// How far it has been pulled down, to close it.
    @State private var pulled: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black
                .opacity(1 - min(0.7, pulled / 400))
                .ignoresSafeArea()

            TabView(selection: $index) {
                ForEach(photos.all) { photo in
                    Group {
                        switch photo.showing {
                        case .photo(let image):
                            ZoomablePhoto(image: image, onPull: { pulled = max(0, $0) }, onLetGo: letGo)
                        case .loading:
                            ProgressView().tint(.white).pullsDown(onPull: { pulled = $0 }, onLetGo: letGo)
                        case .failed:
                            CouldntLoad(color: .white) { onTryAgain(photo.photoID) }
                                .pullsDown(onPull: { pulled = $0 }, onLetGo: letGo)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
                    .tag(photo.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .offset(y: pulled)
            .photoSwitching(photos, index: $index, onTryAgain: onTryAgain)
            // VoiceOver's two-finger scrub closes it, as well as ✕.
            .accessibilityAction(.escape) { dismiss() }

            VStack {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle())
                        .accessibilityLabel("Close")
                    Spacer()
                }
                Spacer()
                if photos.hasDots {
                    PageDots(count: photos.all.count, current: index, on: .white, off: .white.opacity(0.4))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .opacity(pulled > 0 ? 0 : 1)
        }
        .statusBarHidden()
        // Pulling down shows the item page through the black.
        .presentationBackground(.clear)
    }

    /// Closes once pulled far or fast enough, or springs back.
    private func letGo(distance: CGFloat, speed: CGFloat) {
        if distance > 120 || speed > 900 {
            dismiss()
        } else {
            withAnimation(.snappy) { pulled = 0 }
        }
    }
}

extension View {
    /// Pulls down to close, as a photo does, for a page with no photo to show yet.
    fileprivate func pullsDown(
        onPull: @escaping (CGFloat) -> Void,
        onLetGo: @escaping (_ distance: CGFloat, _ speed: CGFloat) -> Void
    ) -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            // Alongside the swipe between photos, and only for a mostly downward drag.
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { drag in
                        guard drag.translation.height > abs(drag.translation.width) else { return }
                        onPull(drag.translation.height)
                    }
                    .onEnded { drag in
                        let isDown = drag.translation.height > abs(drag.translation.width)
                        onLetGo(isDown ? drag.translation.height : 0, isDown ? drag.velocity.height : 0)
                    })
    }
}

/// One photo that can be pinched or double-tapped to zoom, and pulled down when it isn't zoomed.
private struct ZoomablePhoto: UIViewRepresentable {
    let image: UIImage
    let onPull: (CGFloat) -> Void
    let onLetGo: (_ distance: CGFloat, _ speed: CGFloat) -> Void

    func makeUIView(context: Context) -> ZoomingView { ZoomingView() }

    func updateUIView(_ view: ZoomingView, context: Context) {
        view.show(image)
        view.onPull = onPull
        view.onLetGo = onLetGo
    }
}

private final class ZoomingView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    var onPull: (CGFloat) -> Void = { _ in }
    var onLetGo: (CGFloat, CGFloat) -> Void = { _, _ in }

    private let photo = UIImageView()
    private let pull = UIPanGestureRecognizer()
    /// The size the photo was last fitted to.
    private var fittedTo = CGSize.zero

    init() {
        super.init(frame: .zero)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 5
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        addSubview(photo)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        pull.addTarget(self, action: #selector(pulled))
        pull.delegate = self
        addGestureRecognizer(pull)
        // Pulling down only happens when not zoomed, so panning a zoomed photo isn't held up.
        panGestureRecognizer.require(toFail: pull)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func show(_ image: UIImage) {
        guard photo.image !== image else { return }
        let before = photo.image?.size
        photo.image = image
        // The full-size photo arriving for the small copy that's showing sharpens it where
        // it is, zoomed or not.
        if let before, abs(before.width / before.height - image.size.width / image.size.height) < 0.01 {
            return
        }
        fittedTo = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != fittedTo, let size = photo.image?.size, size.width > 0, size.height > 0 {
            fittedTo = bounds.size
            zoomScale = minimumZoomScale
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            photo.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
            contentSize = photo.frame.size
        }
        centre()
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    /// Keeps a photo smaller than the screen in the middle of it.
    private func centre() {
        let x = max(0, (bounds.width - contentSize.width) / 2)
        let y = max(0, (bounds.height - contentSize.height) / 2)
        let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != inset { contentInset = inset }
    }

    @objc private func doubleTapped(_ tap: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
        } else {
            let point = tap.location(in: photo)
            let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            let area = CGRect(
                x: point.x - size.width / 2, y: point.y - size.height / 2,
                width: size.width, height: size.height)
            zoom(to: area, animated: true)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === pull else { return super.gestureRecognizerShouldBegin(gestureRecognizer) }
        let velocity = pull.velocity(in: self)
        return zoomScale <= minimumZoomScale && velocity.y > abs(velocity.x)
    }

    @objc private func pulled(_ pan: UIPanGestureRecognizer) {
        // In the window's space, as this view moves with the pull.
        let distance = pan.translation(in: nil).y
        switch pan.state {
        case .changed: onPull(distance)
        case .ended, .cancelled: onLetGo(distance, pan.velocity(in: nil).y)
        default: break
        }
    }
}
