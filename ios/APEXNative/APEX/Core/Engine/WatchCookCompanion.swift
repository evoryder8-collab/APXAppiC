import ImageIO
import UIKit
import UniformTypeIdentifiers

/// The iPhone half of Cook along on the Watch.
enum WatchCookCompanion {
    /// Whether an alarm of the phone will ring, which iOS passes on to the Watch. Two taps for one call would be one too many, and only
    /// the Watch can stay quiet. No while the page is open on the phone: there a bell stands in for the alarm, and the wrist would hear
    /// nothing. Read under observation, so a change reaches the Watch.
    @MainActor static var isRungByPhone: () -> Bool = { false }

    /// What is on at the stove, with its words. Nil when that cannot be said, which is not the same as nothing being on.
    @MainActor
    static func sign(_ meal: CookStove.Meal, ownerID: UUID, in language: AppLanguage) async -> CookSign? {
        // Read here, away from the main actor.
        guard let (book, words) = await Cookbook.open(in: language),
              let table = await Task.detached(operation: { Cooking.shared == nil ? nil : CookPhotos.shared }).value,
              let recipe = book.dishes.first(where: { $0.id == meal.pot.dish }), let page = CookStove.page(meal, book) else { return nil }
        let photos = table.of(page, PlanTools.inKitchen(recipe, meal.appliances, book), book)
        return CookSign(owner: ownerID, dish: words.dishes[meal.pot.dish] ?? "", calls: meal.run.openCalls(page).map {
            CookSign.Call($0, page, photos, meal.pot, book, words)
        })
    }

    /// A photo of the app as large as the largest Watch, for the Watch, which has none: about 24 KB each, and a dish needs a few. All
    /// of them in the Watch app would be 6.6 MB, without the photos of the dishes.
    nonisolated static func picture(_ name: String) -> URL? {
        let file = FileManager.default.temporaryDirectory.appending(path: "watch-\(UUID().uuidString).jpg")
        guard let url = Bundle.main.url(forResource: name, withExtension: "avif"), let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 422,
              ] as CFDictionary),
              let out = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary)
        return CGImageDestinationFinalize(out) ? file : nil
    }
}

extension CookStove {
    /// An answer from the Watch. One that came before, or for a call somebody answered here, changes nothing.
    func take(_ answer: WatchCookAnswer, _ book: Cookbook, now: Date = .now) {
        guard owner == answer.ownerID, let cooking, let page = Self.page(cooking, book), cooking.run.openCalls(page).contains(where: {
            answer.isMeant(card: $0.card, call: $0.call, at: Date(timeIntervalSince1970: Double($0.at) / 1000))
        }) else { return }
        self.answer(page, card: answer.card, call: answer.call, isDone: answer.isDone, now: min(answer.at, now))
    }
}
