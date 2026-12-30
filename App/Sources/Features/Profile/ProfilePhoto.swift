import ImageIO
import UIKit
import AppCore

/// The player's own photo: made small and square once, then read from memory.
enum ProfilePhoto {
    private static let side = 360

    /// The middle of the photo as a small JPEG. Drawn anew, so nothing else in the file (such as the
    /// place it was taken) is kept. Nil if it is no photo.
    nonisolated static func shrink(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let size = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = size[kCGImagePropertyPixelWidth] as? Double, let height = size[kCGImagePropertyPixelHeight] as? Double,
              width > 0, height > 0 else { return nil }
        // The shorter side has to fill the square. A panorama is not opened at any size, though.
        let longer = min(4000, Double(side) * max(width, height) / min(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(longer.rounded(.up)),
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let square = CGSize(width: side, height: side)
        let scale = CGFloat(side) / CGFloat(min(small.width, small.height))
        let drawn = CGSize(width: CGFloat(small.width) * scale, height: CGFloat(small.height) * scale)
        let image = UIGraphicsImageRenderer(size: square, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: square))
            UIImage(cgImage: small).draw(in: CGRect(x: (square.width - drawn.width) / 2, y: (square.height - drawn.height) / 2,
                                                    width: drawn.width, height: drawn.height))
        }
        return [0.8, 0.5, 0.25].lazy.compactMap { image.jpegData(compressionQuality: $0) }
            .first { $0.count <= PlayerProfile.photoByteLimit }
    }

    @MainActor private static var last: (data: Data, image: UIImage)?

    /// It is drawn many times during a match and there is only one, so the last one is kept.
    @MainActor static func image(_ data: Data) -> UIImage? {
        if let last, last.data == data { return last.image }
        guard let image = UIImage(data: data) else { return nil }
        last = (data, image)
        return image
    }

    /// A wide sample photo for UI tests.
    static var sample: Data? {
        UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 800)).image { context in
            UIColor(red: 0.45, green: 0.68, blue: 0.86, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
            UIColor(red: 0.98, green: 0.82, blue: 0.38, alpha: 1).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 400, y: 200, width: 400, height: 400))
        }.jpegData(compressionQuality: 0.9)
    }
}
