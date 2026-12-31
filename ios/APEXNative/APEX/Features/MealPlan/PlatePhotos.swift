import CoreGraphics
import ImageIO
import UIKit

/// Reads the photographs of the dishes away from the main actor, one at a time. It keeps none: the app holds more than a thousand,
/// and one takes up to 4 MB, so whoever shows a photo holds it.
actor PlatePhotos {
    static let shared = PlatePhotos()

    /// No larger than it is shown, and drawn once into the form the screen takes, so that no frame of an animation has to decode it.
    /// The photos of the steps come with their folder. Nil for a photo the app does not have.
    func photo(_ name: String, pixels: Int) -> CGImage? {
        guard !Task.isCancelled, let url = Bundle.main.url(forResource: name.contains("/") ? name : "meal-photos/" + name, withExtension: "avif"),
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
              ] as CFDictionary),
              let brush = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        brush.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return brush.makeImage()
    }
}
