// Draws exercise diagrams, which are PDF files, as images.

import UIKit

enum DiagramImage {
    /// The first page of the PDF, as large as fits. May run on any thread; colours that depend on dark mode should
    /// then be resolved by the caller.
    static func render(
        _ url: URL,
        fitting: CGSize,
        tint: UIColor? = nil,
        background: UIColor? = nil,
        scale: CGFloat? = nil
    ) -> UIImage? {
        guard let document = CGPDFDocument(url as CFURL), let page = document.page(at: 1) else { return nil }
        // Nothing promises that a page keeps its document alive.
        defer { withExtendedLifetime(document) {} }

        // This format knows the screen's scale without asking UIScreen, which belongs to the main thread.
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        if let scale {
            format.scale = scale
        }

        let pageSize = displayedSize(of: page)
        guard isDrawable(fitting), isDrawable(pageSize), format.scale.isFinite, format.scale > 0 else { return nil }

        let factor = min(fitting.width / pageSize.width, fitting.height / pageSize.height)
        let size = CGSize(
            width: wholePixels(pageSize.width * factor, scale: format.scale),
            height: wholePixels(pageSize.height * factor, scale: format.scale)
        )
        let bounds = CGRect(origin: .zero, size: size)

        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            context.saveGState()
            // PDF pages count upwards from the bottom, and the transform below never enlarges a page.
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: size.width / pageSize.width, y: -size.height / pageSize.height)
            context.concatenate(page.getDrawingTransform(
                .cropBox,
                rect: CGRect(origin: .zero, size: pageSize),
                rotate: 0,
                preserveAspectRatio: true
            ))
            context.drawPDFPage(page)
            context.restoreGState()

            // Blending onto the finished drawing: first only where something is, then only behind it.
            if let tint {
                tint.setFill()
                renderer.fill(bounds, blendMode: .sourceIn)
            }
            if let background {
                background.setFill()
                renderer.fill(bounds, blendMode: .destinationOver)
            }
        }
    }

    /// The size of the visible part of the page, turned the way the page asks to be shown.
    private static func displayedSize(of page: CGPDFPage) -> CGSize {
        let box = page.getBoxRect(.cropBox).size
        let isSideways = page.rotationAngle % 180 != 0
        return isSideways ? CGSize(width: box.height, height: box.width) : box
    }

    private static func isDrawable(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    /// Cut down to whole pixels, because the renderer would round up and exceed the size that has to fit. The small
    /// addition keeps a length that is whole except for floating-point error from losing a pixel.
    private static func wholePixels(_ length: CGFloat, scale: CGFloat) -> CGFloat {
        max(1, (length * scale + 0.001).rounded(.down)) / scale
    }
}
