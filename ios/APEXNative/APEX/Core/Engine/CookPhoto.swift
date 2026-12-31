import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A photo of the app for places that cannot read its bundle by themselves: "cook-photos/check-pork".
enum CookPhoto {
    /// The widgets have no photos of their own. They lie inside the app, two folders below it.
    private static let app: URL = {
        let here = Bundle.main.bundleURL
        return here.pathExtension == "appex" ? here.deletingLastPathComponent().deletingLastPathComponent() : here
    }()

    /// No larger than it is shown: iOS throws a lock screen away whose pictures are larger than that. `isSquare` keeps the middle, and
    /// then `pixels` is the short side.
    static func image(_ name: String, pixels: Int, isSquare: Bool = false) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(app.appending(path: name + ".avif") as CFURL, nil),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = facts[kCGImagePropertyPixelWidth] as? Int, let height = facts[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: isSquare ? pixels * max(width, height) / min(width, height) : pixels,
              ] as CFDictionary) else { return nil }
        guard isSquare else { return image }
        // Drawn, because `cropping(to:)` counts in the pixels of the large photo on an iPhone and gives its empty corner.
        let side = min(image.width, image.height)
        guard let square = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        square.draw(image, in: CGRect(x: (side - image.width) / 2, y: (side - image.height) / 2, width: image.width, height: image.height))
        return square.makeImage()
    }

    /// A notification takes no AVIF. It moves the file away, so each one gets its own.
    static func jpeg(_ name: String, for id: UUID, pixels: Int = 600) -> URL? {
        let file = URL.temporaryDirectory.appending(path: "\(id.uuidString).jpg")
        guard let image = image(name, pixels: pixels),
              let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out) ? file : nil
    }
}
