import SwiftUI

/// One step: how it looks, what to do, what goes in, how hot, and one button where a clock starts.
struct CookCard: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let table: CookTable
    let at: Int
    let run: CookRun
    let start: () -> Void

    private var card: CookPage.Card { table.page.cards[at] }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            CookPhotoRow(names: table.photos[at].card)
            if run.isWaiting(table.page, at) { PlateLine(symbol: "bell", text: table.say("waits")) }
            ForEach(Array(card.parts.enumerated()), id: \.offset) { index, part in
                VStack(alignment: .leading, spacing: 4) {
                    title(part, isFirst: index == 0)
                    foods(part)
                }
            }
            let settings = table.settings(card)
            if !settings.isEmpty { FlowLayout(spacing: 18) { ForEach(settings, id: \.text) { setting($0.symbol, $0.text) } } }
            if let heat = card.start?.heat { CookHeat(text: table.say("heat", heat), heat: heat) }
            ForEach(table.lines(card.start), id: \.self) { PlateLine(text: $0) }
            if let begin = card.start, !begin.calls.isEmpty { clock(begin) }
            if let begin = card.start, table.dinner.meal.learned[begin.key] != nil {
                PlateLine(symbol: "clock.arrow.circlepath", text: table.say("learned"), topic: "stove_learns")
            }
            if let after = table.after(card.start) { PlateLine(text: after) }
            if card.wash { PlateLine(symbol: "hands.sparkles", text: table.say("wash")) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cook-card-\(at)")
    }

    private func title(_ part: CookPage.Part, isFirst: Bool) -> some View {
        let text = table.title(part)
        return HStack(alignment: .top, spacing: 12) {
            if isFirst { CookNumber(number: at - table.ahead + 1) }
            GuideTitle(text: text, size: text.count > 44 ? 19 : 23)
                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder
    private func foods(_ part: CookPage.Part) -> some View {
        let say = PlateSay(words: table.words), named = part.foods.filter { $0.grams == nil }.map { CookSign.Call.shortName(table.names.food($0.food)) }
        VStack(spacing: 0) {
            ForEach(part.foods.filter { $0.grams != nil }, id: \.food) { food, grams in
                row(table.names.food(food), table.book.foods[food].flatMap { say.measure(food, $0, grams ?? 0) }, say.grams(grams ?? 0))
            }
            if let water = part.water { row(language.text("Water"), nil, language.format("%d ml", water).unbroken) }
        }
        if !named.isEmpty {
            // What the pan gets hot for lies beside it for now.
            PlateLine(text: part.action.hasSuffix("_on") ? language.format("For: %@", say.list(named)) : say.list(named))
        }
    }

    private func row(_ name: String, _ measure: String?, _ amount: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(APEXFont.body(17, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                if let measure { Text(measure).font(APEXFont.body(14, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(amount).font(APEXFont.display(18, cap: 34)).monospacedDigit().foregroundStyle(light.tint).fixedSize()
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Rectangle().fill(PlateColor.line).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    private func setting(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol).foregroundStyle(light.glow).accessibilityHidden(true)
            Text(text).monospacedDigit()
        }
        .font(APEXFont.display(19, cap: 34))
        .foregroundStyle(PlateColor.text)
    }

    /// The only button of a step. Once it is on, the same place says what comes and when.
    @ViewBuilder
    private func clock(_ begin: CookPage.Start) -> some View {
        if run.clocks[at] == nil {
            Button(action: start) { Text(table.tap(begin)).frame(minHeight: 40) }
                .buttonStyle(PlateButton(isWide: true))
                .accessibilityIdentifier("cook-start-\(at)")
        } else {
            let next = table.calls(run).first { $0.open.card == at }
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let now = CookClock.moment
                HStack(spacing: 10) {
                    Image(systemName: next == nil ? "checkmark" : "bell").font(.system(size: 15, weight: .bold)).foregroundStyle(PlateColor.good)
                        .accessibilityHidden(true)
                    Text(next?.said.title ?? table.isOver(begin)).frame(maxWidth: .infinity, alignment: .leading)
                    if let next, next.open.at > now {
                        Text(language.format("%d min", CookRun.minutes(until: next.open.at, now)).unbroken).monospacedDigit().foregroundStyle(PlateColor.good)
                    }
                }
            }
            .font(APEXFont.body(16, weight: .semibold, cap: 30))
            .foregroundStyle(PlateColor.text)
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .background {
                let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
                shape.fill(PlateColor.good.opacity(0.12)).overlay { shape.strokeBorder(PlateColor.good.opacity(0.42)) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("cook-on-\(at)")
        }
    }
}

/// The number of a step, or a moon for what is done the day before.
struct CookNumber: View {
    @Environment(\.plateLight) private var light
    let number: Int

    var body: some View {
        Group {
            if number > 0 { Text("\(number)").font(APEXFont.display(17, cap: 22)).monospacedDigit() } else { Image(systemName: "moon.fill").font(.system(size: 15, weight: .bold)) }
        }
        .foregroundStyle(PlateColor.onLight)
        .frame(width: 34, height: 34)
        .background { Circle().fill(light.glow).overlay { PlateEdge(shape: Circle(), top: 0.7) } }
        .accessibilityHidden(true) // the row of photos says it
    }
}

/// "Heat 6 of 9", with as many bars as the knob has numbers.
private struct CookHeat: View {
    @Environment(\.plateLight) private var light
    let text: String
    let heat: Int

    var body: some View {
        StackingRow(spacing: 12) {
            Text(text).font(APEXFont.body(16, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text).fixedSize()
            HStack(spacing: 4) {
                ForEach(1..<10, id: \.self) { each in
                    Capsule().fill(each <= heat ? AnyShapeStyle(light.glow) : AnyShapeStyle(.white.opacity(0.13))).frame(height: 9)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// The photos of one step: one across, two beside each other, or a large one with two beside it.
private struct CookPhotoRow: View {
    let names: [String]

    var body: some View {
        Group {
            if names.count > 2 {
                Color.clear.aspectRatio(2.26, contentMode: .fit).overlay {
                    GeometryReader { room in
                        HStack(spacing: 6) {
                            CookPicture(name: names[0])
                            // Two of a third are exactly as high as the large one.
                            VStack(spacing: 6) { CookPicture(name: names[1], radius: 16); CookPicture(name: names[2], radius: 16) }.frame(width: (room.size.width - 15) / 3)
                        }
                    }
                }
            } else {
                HStack(spacing: 6) { ForEach(names, id: \.self) { CookPicture(name: $0) } }
            }
        }
        .accessibilityHidden(true) // the title says what it shows
    }
}

/// A photograph of the app by its name, always whole.
struct CookPicture: View {
    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?
    let name: String
    var radius: CGFloat = 22
    var ratio: CGFloat = 1.5
    var width: CGFloat = 340

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous), isPlate = name.hasPrefix("meal-photos/")
        // A round plate in a wide frame would leave both of its sides empty.
        let isBare = isPlate && ratio != 1
        Color.white.opacity(isBare ? 0 : 0.05)
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if let picture {
                    // A dish stands on its plate with nothing around it, and a plate is never cut.
                    Image(decorative: picture, scale: scale).resizable()
                        .aspectRatio(contentMode: isPlate ? .fit : .fill)
                        .transition(.opacity)
                }
            }
            .clipShape(shape)
            .overlay { if !isBare { PlateEdge(shape: shape, top: 0.3) } }
            .shadow(color: .black.opacity(isBare ? 0.55 : 0), radius: 12, y: 9)
            .task(id: name) {
                let found = await PlatePhotos.shared.photo(name, pixels: Int(width * scale))
                withAnimation(APEXMotion.calm) { picture = found }
            }
    }
}
