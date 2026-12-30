import CoreGraphics
import ImageIO
import UIKit

/// The photographs of the dinners, read and cut into their foods away from the main actor.
actor PlatePhotos {
    static let shared = PlatePhotos()

    /// One food of a dinner: the photo itself, seen through its own small stencil.
    struct Food: Sendable {
        let image: CGImage
        /// Its place on the plate, from 0 to 1.
        let box: CGRect
    }

    final class Dinner: Sendable {
        let photo: CGImage
        let foods: [Food]

        init(photo: CGImage, foods: [Food]) { (self.photo, self.foods) = (photo, foods) }
    }

    private struct Layer: Decodable { let box: [CGFloat] }

    /// A dinner takes about 6 MB. The system empties this by itself when memory gets short.
    private let dinners = NSCache<NSString, Dinner>()
    private let small = NSCache<NSString, UIImage>()
    private lazy var layers: [String: [Layer]] = Self.url("layers", "json").flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode([String: [Layer]].self, from: $0) } ?? [:]

    private init() { dinners.countLimit = 10 }

    /// Nil for a photo the app does not have. Without its stencils a dinner still changes, it only fades.
    func dinner(_ name: String) -> Dinner? {
        if let known = dinners.object(forKey: name as NSString) { return known }
        guard !Task.isCancelled, let photo = Self.read(name).flatMap({ Self.drawn($0) }) else { return nil }
        let foods = (layers[name] ?? []).enumerated().compactMap { index, layer in
            Self.read("\(name)-\(index)", "webp").flatMap { Self.cut(photo, $0, layer.box) }
        }
        let dinner = Dinner(photo: photo, foods: foods.count == layers[name]?.count ? foods : [])
        dinners.setObject(dinner, forKey: name as NSString)
        return dinner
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

    /// The plate without food.
    static func emptyPlate() -> CGImage? { read("plate", "webp").flatMap { drawn($0) } }

    // MARK: - Files

    private static func url(_ file: String, _ type: String) -> URL? { Bundle.main.url(forResource: file, withExtension: type, subdirectory: "meal-photos") }

    private static func source(_ file: String, _ type: String = "avif") -> CGImageSource? { url(file, type).flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) } }

    private static func read(_ file: String, _ type: String = "avif") -> CGImage? { source(file, type).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) } }

    /// Drawn once into the form the screen takes, so that no frame of the animation has to decode it.
    private static func drawn(_ image: CGImage) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        guard let brush = brush(size) else { return nil }
        brush.draw(image, in: CGRect(origin: .zero, size: size))
        return brush.makeImage()
    }

    private static func cut(_ photo: CGImage, _ stencil: CGImage, _ box: [CGFloat]) -> Food? {
        guard box.count == 4 else { return nil }
        let width = CGFloat(photo.width), height = CGFloat(photo.height)
        let place = CGRect(x: box[0] / 100, y: box[1] / 100, width: (box[2] - box[0]) / 100, height: (box[3] - box[1]) / 100)
        let size = CGSize(width: (place.width * width).rounded(), height: (place.height * height).rounded())
        guard let brush = brush(size) else { return nil }
        brush.interpolationQuality = .high
        brush.draw(stencil, in: CGRect(origin: .zero, size: size))
        brush.setBlendMode(.sourceIn)
        // A context counts from the bottom, a box from the top.
        brush.draw(photo, in: CGRect(x: -place.minX * width, y: size.height + place.minY * height - height, width: width, height: height))
        return brush.makeImage().map { Food(image: $0, box: place) }
    }

    private static func brush(_ size: CGSize) -> CGContext? {
        CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }
}
