import CoreTransferable
import SwiftUI

/// The picture of a big moment to share, drawn when somebody asks for it: object, number, words, day and the app's mark.
/// Nothing on it says who the person is or what they weigh.
struct MomentPoster: Transferable {
    let moment: Celebration.Moment
    /// The day of the save, `yyyy-MM-dd`.
    let day: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .png) { try await $0.png() }
            .suggestedFileName("fitr-max.png")
    }

    @MainActor func png() async throws -> Data {
        let picture = await moment.trophy?.picture(side: 1080)
        let renderer = ImageRenderer(content: MomentPosterArtwork(moment: moment, day: day, picture: picture)
            .frame(width: 360, height: 640))
        renderer.scale = 3
        guard let data = renderer.uiImage?.pngData() else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}

/// 1080 x 1920 at three pixels a point. Its type has fixed sizes: the picture is the same on every phone.
struct MomentPosterArtwork: View {
    let moment: Celebration.Moment
    let day: String
    let picture: UIImage?

    private static func font(_ size: CGFloat) -> Font { .system(size: size, weight: .bold, design: .rounded) }

    var body: some View {
        let language = LanguageState.shared
        let main = CelebrationWords(moment: moment, language: language).main
        VStack(spacing: 0) {
            object
                .frame(width: 300, height: 300)
                .background { MomentLamp(tint: moment.trophy?.tint ?? .clear) }
                .padding(.top, 56)
            VStack(spacing: 6) {
                if let figure = main.figure { CelebrationWords.number(figure, size: 66, font: Self.font) }
                Text(main.title).font(Self.font(main.figure == nil ? 38 : 28))
                if let detail = main.detail {
                    Text(detail).font(.system(size: 17, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.74))
                }
                Text(language.dateKey(day)).font(.system(size: 15, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.6))
                    .padding(.top, 6)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 16)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                APEXMark(size: 26)
                Text(AppBrand.name).font(Self.font(17)).tracking(1.5)
            }
            // Where other apps lay their own controls over a story, nothing stands.
            .padding(.bottom, 74)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MomentLamp.stage)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    /// The flat drawings of the app where the object could not be drawn.
    @ViewBuilder private var object: some View {
        if let picture {
            Image(uiImage: picture).resizable().scaledToFit()
        } else {
            switch moment.trophy {
            case .firstWorkout: APEXMark(size: 200)
            case .rank(_, let tier): RankBadge(tier: tier, size: 200)
            case .chapter: MedalDisc(level: .gold, size: 220)
            case .week(let trained):
                HStack(spacing: 7) {
                    ForEach(Array(trained.enumerated()), id: \.offset) { _, isOn in DrawnTick(isOn: isOn, tint: APEXColor.teal, size: 36) }
                }
            case nil: EmptyView()
            }
        }
    }
}
