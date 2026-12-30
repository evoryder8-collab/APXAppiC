import CoreGraphics
import ImageIO
import UIKit

/// The photographs of the dinners, read away from the main actor.
actor PlatePhotos {
    static let shared = PlatePhotos()

    /// A photo takes 4 MB. The system empties this by itself when memory gets short.
    private let whole = NSCache<NSString, CGImage>()
    private let small = NSCache<NSString, UIImage>()

    private init() { whole.countLimit = 10 }

    /// Drawn once into the form the screen takes, so that no frame of the animation has to decode it. Nil for a photo the app does not have.
    func whole(_ name: String) -> CGImage? {
        if let known = whole.object(forKey: name as NSString) { return known }
        guard !Task.isCancelled, let image = Self.source(name).flatMap({ CGImageSourceCreateImageAtIndex($0, 0, nil) }),
              let brush = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        brush.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let photo = brush.makeImage() else { return nil }
        whole.setObject(photo, forKey: name as NSString)
        return photo
    }

    /// The photo at the size of a list or of the week.
    func small(_ name: String, pixels: Int) -> UIImage? {
        let key = "\(name) \(pixels)" as NSString
        if let known = small.object(forKey: key) { return known }
        guard !Task.isCancelled, let source = Self.source(name), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary) else { return nil }
        let picture = UIImage(cgImage: image)
        small.setObject(picture, forKey: key)
        return picture
    }

    private static func source(_ name: String) -> CGImageSource? {
        Bundle.main.url(forResource: name, withExtension: "avif", subdirectory: "meal-photos").flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
    }
}
