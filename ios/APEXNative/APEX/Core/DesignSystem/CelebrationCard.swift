import SwiftUI

/// The moment after a save: the person's own number on one lit card, and what else the save earned under it.
struct CelebrationCard: View {
    @State private var language = LanguageState.shared
    let moment: Celebration.Moment
    var style = Style.dark

    /// Light glass where the card stands among the light cards of the Simple page.
    enum Style { case dark, light }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(moment.events, id: \.id) { event in
                Text(event.id)
            }
        }
        .foregroundStyle(style == .dark ? .white : APEXColor.ink)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if style == .dark { MedalGlass(glow: APEXColor.violet, cornerRadius: 28) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("celebration")
    }
}
