import SwiftUI

/// A small photo of every step: done, now, on the stove, next. A tap goes there.
struct CookStrip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    let table: CookTable
    let run: CookRun
    let place: Int
    let go: (Int) -> Void

    var body: some View {
        ScrollViewReader { row in
            ScrollView(.horizontal) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    HStack(spacing: 7) {
                        ForEach(table.page.cards.indices, id: \.self) { tile($0, CookClock.moment) }
                        end
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
            // The photos thin out before the button beside them. As wide as the space behind the last photo, so that one stays whole.
            .mask { HStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 18) } }
            .onChange(of: place, initial: true) { _, now in
                withAnimation(reduceMotion ? nil : .snappy) { row.scrollTo(now, anchor: .center) }
            }
        }
    }

    private func tile(_ card: Int, _ now: Int) -> some View {
        let stand = run.stand(table.page, card, at: place, now), number = card - table.ahead + 1
        return Button { go(card) } label: {
            CookTile(photo: table.photos[card].card.first, isNow: card == place, stand: stand) {
                switch stand {
                case .open: if number > 0 { Text("\(number)") } else { Image(systemName: "moon.fill").font(.system(size: 15, weight: .bold)) }
                case .done: Image(systemName: "checkmark").font(.system(size: 16, weight: .heavy))
                case .on(let minutes, _): Text(language.format("%d min", minutes)).font(APEXFont.display(13, cap: 14))
                case .calls: Image(systemName: "bell.fill").font(.system(size: 17, weight: .bold))
                }
            }
        }
        .buttonStyle(.plain)
        .id(card)
        .accessibilityLabel([number > 0 ? "\(number)" : table.say("ahead"), table.title(table.page.cards[card].parts[0])].joined(separator: ", "))
        .accessibilityValue(value(stand))
        .accessibilityAddTraits(card == place ? .isSelected : [])
        .accessibilityIdentifier("cook-tile-\(card)")
    }

    private func value(_ stand: CookRun.Stand) -> String {
        switch stand {
        case .open: ""
        case .done: language.text("Done")
        case .on(let minutes, _): language.format("%d min", minutes)
        case .calls: table.say("call_next")
        }
    }

    private var end: some View {
        let card = table.page.cards.count
        return Button { go(card) } label: {
            CookTile(photo: table.dish.photo.map { "meal-photos/" + $0 }, isNow: card == place, stand: .open, isDim: false) {
                if table.dish.photo == nil { Image(systemName: "fork.knife").font(.system(size: 16, weight: .bold)) }
            }
        }
        .buttonStyle(.plain)
        .id(card)
        .accessibilityLabel(language.text("Enjoy your meal"))
        .accessibilityAddTraits(card == place ? .isSelected : [])
        .accessibilityIdentifier("cook-tile-end")
    }
}

private struct CookTile<Sign: View>: View {
    @Environment(\.plateLight) private var light
    let photo: String?
    let isNow: Bool
    let stand: CookRun.Stand
    /// So that a number can be read on the photo.
    var isDim = true
    @ViewBuilder let sign: Sign

    private static var side: CGFloat { 50 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        ZStack {
            if let photo { CookPicture(name: photo, radius: 15, ratio: 1, width: Self.side * 1.5) } else { shape.fill(.white.opacity(0.08)) }
            switch stand {
            case .open: shape.fill(PlateColor.night.opacity(isDim ? 0.42 : 0))
            case .done: shape.fill(Color(red: 0.04, green: 0.24, blue: 0.17).opacity(0.86))
            case .on(_, let part):
                shape.fill(PlateColor.night.opacity(0.62))
                // It fills up like a pot until the call.
                light.glow.opacity(0.9).frame(height: Self.side * part).frame(maxHeight: .infinity, alignment: .bottom)
            case .calls: shape.fill(light.glow)
            }
            sign
                .font(APEXFont.display(18, cap: 20))
                .accessibilityHidden(true) // the button says it, and a checkmark would call every finished step "Selected"
                .monospacedDigit()
                .foregroundStyle(stand == .calls ? PlateColor.onLight : stand == .done ? PlateColor.good : PlateColor.text)
                .shadow(color: .black.opacity(stand == .calls ? 0 : 0.7), radius: 3)
        }
        .frame(width: Self.side, height: Self.side)
        .clipShape(shape)
        .overlay {
            if isNow { shape.strokeBorder(light.tint, lineWidth: 2.5) } else { PlateEdge(shape: shape, top: 0.3) }
        }
        .contentShape(Rectangle())
    }
}
