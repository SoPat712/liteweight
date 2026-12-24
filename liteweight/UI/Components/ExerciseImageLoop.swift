// Plays an exercise's drawings as an endless loop.

import SwiftUI
import UIKit

struct ExerciseImageLoop: UIViewRepresentable {
    let images: [UIImage]
    /// The length of one full round through all pictures.
    let duration: TimeInterval
    /// Names what the pictures show. A new key restarts the loop.
    let contentKey: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Everything that restarts the loop when it changes.
    fileprivate struct Content: Equatable {
        let key: String
        let sizes: [CGSize]
        let duration: TimeInterval
        let isAnimated: Bool
    }

    final class Coordinator {
        fileprivate var content: Content?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UIImageView {
        let imageView = LoopingImageView(frame: .zero)
        imageView.contentMode = .scaleAspectFit
        return imageView
    }

    func updateUIView(_ imageView: UIImageView, context: Context) {
        let content = Content(
            key: contentKey,
            sizes: images.map(\.size),
            duration: duration,
            isAnimated: images.count > 1 && duration > 0 && !reduceMotion
        )
        // SwiftUI updates often with equal content, and setting the pictures again would restart the loop.
        guard content != context.coordinator.content else { return }
        context.coordinator.content = content

        imageView.stopAnimating()
        imageView.image = images.first
        imageView.animationImages = content.isAnimated ? images : nil
        imageView.animationDuration = duration
        if content.isAnimated {
            imageView.startAnimating()
        }
    }

    /// Takes the space offered. The pictures' own size only counts where the layout offers none.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: images.first?.size ?? .zero)
    }
}

/// An image view that takes its loop up again after leaving the window or the foreground, which can end animations.
private final class LoopingImageView: UIImageView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(resumeLoop),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("This view is only made in code.")
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            resumeLoop()
        }
    }

    @objc private func resumeLoop() {
        guard animationImages != nil else { return }
        stopAnimating()
        startAnimating()
    }
}
