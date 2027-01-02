import SwiftUI

/// Which dish, for how many meals, and when to cook it. One slider, one button.
struct PrepChoose: View {
    private enum Sheet: Identifiable { case moods, dishes; var id: Self { self } }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    @State private var sheet: Sheet?
    let model: PrepModel
    let words: Cookbook.Words
    /// The dish on the plate this was opened from.
    var dish: String?
    /// The plan takes the pot. Nothing moves until it is there.
    let isSaving: Bool
    let close: () -> Void
    let cook: (MealPlan.Batch) -> Void

    private var plate: PlateSay { PlateSay(words: words) }
    private var say: PrepSay { PrepSay(meal: model.meal) }

    var body: some View {
        GeometryReader { room in
            ScrollView {
                VStack(spacing: 0) {
                    if let offer = model.offer {
                        title(offer)
                        PlateStage(photo: offer.dish.photo, stop: 1, size: size(room.size), near: [])
                            .frame(width: size(room.size), height: size(room.size))
                            .padding(.top, 10)
                            .accessibilityHidden(true)
                        meals.padding(.top, 14)
                        panel(offer).padding(.top, 14)
                        kitchens.padding(.top, 12)
                        below(offer).padding(.top, 14)
                    } else if model.isLooking {
                        MealPlanWait(text: "Looking for a dish").frame(minHeight: room.size.height * 0.7)
                    } else {
                        VStack(alignment: .leading, spacing: 18) {
                            PlateHead(title: language.text("Cook once, eat for days"),
                                      hint: language.text("Your kitchens have no dish here that fits you and keeps in boxes. Another kitchen may have one."))
                                .padding(.trailing, 50)
                            meals
                            kitchens
                            PlateLine(text: language.text("How this works"), topic: "meal_prep")
                        }
                    }
                }
                .frame(maxWidth: 560)
                .apexPageMargins()
                .padding(.top, 28)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
                .overlay(alignment: .topTrailing) { MealPlanClose(action: close).padding(.trailing, 16).padding(.top, 20) }
            }
            .scrollIndicators(.hidden)
            .plateFade(below: 12)
            .accessibilityIdentifier("prep-choose")
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if model.offer != nil { footer } }
        .background { PlateBackdrop(light: model.light, stop: 2) }
        .animation(reduceMotion ? APEXMotion.calm : .snappy(duration: 0.3), value: model.count)
        .disabled(isSaving)
        .sheet(item: $sheet) { sheet in
            Group {
                switch sheet {
                case .moods: PlateSheet { PlateMoods(moods: { await model.moods() }, choose: model.recommend) }.apexTransientSheet(.fraction(0.76))
                case .dishes: PlateSheet { PrepDishes(model: model, say: plate) }.apexTaskSheet()
                }
            }
            .modifier(PlateRoomLight(light: model.light))
        }
        .task { model.open(dish) }
    }

    /// The whole choice is in sight on a small phone too, so there the plate gives way.
    private func size(_ room: CGSize) -> CGFloat { min(room.width * 0.62, room.height * 0.3, max(78, room.height - 426)) }

    private func title(_ offer: PrepOffer) -> some View {
        let name = plate.dish(offer.dish, recipes: model.plan.recipes)
        return VStack(spacing: 4) {
            GuideTitle(text: name, size: name.count > 58 ? 20 : name.count > 30 ? 23 : 27).accessibilityAddTraits(.isHeader).accessibilityIdentifier("prep-title")
            Text(PrepSay.once(model.count)).font(APEXFont.body(16, weight: .semibold, cap: 32)).foregroundStyle(model.light.tint)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 44) // the cross stands beside it
        .frame(maxWidth: .infinity)
        .id(offer.dish.id)
        .transition(.opacity)
    }

    @ViewBuilder private var meals: some View {
        if model.meals.count > 1 {
            FlowLayout(isCentred: true) {
                ForEach(model.meals, id: \.self) { meal in
                    Button(language.text(MealBlocks.label(for: meal))) { model.choose(meal: meal) }
                        .buttonStyle(PlateChip(isChosen: meal == model.meal))
                        .accessibilityAddTraits(meal == model.meal ? .isSelected : [])
                        .accessibilityIdentifier("prep-\(meal)")
                }
            }
            .sensoryFeedback(.selection, trigger: model.meal)
        }
    }

    /// For this pot. Only a plan without a week keeps them.
    private var kitchens: some View {
        PlateKitchens(kitchens: model.book.kitchens, words: words, chosen: model.plan.answers.kitchens) { model.choose(kitchens: $0) }
    }

    private func panel(_ offer: PrepOffer) -> some View {
        VStack(spacing: 12) {
            if let potful = model.potful { PrepNumbers(pot: potful.pot, count: model.count, each: say.each, say: plate) }
            Rectangle().fill(PlateColor.line).frame(height: 1)
            PrepSlider(question: say.howMany, count: model.count, most: offer.most) { model.choose(count: $0) }
            // Said as soon as the finger is where it ends, so nobody wonders.
            if let why = offer.why, model.count == offer.most {
                Text(PrepSay.stops(why, at: offer.most))
                    .font(APEXFont.body(14.5, weight: .medium, cap: 30))
                    .foregroundStyle(PlateColor.words)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.opacity)
                    .accessibilityIdentifier("prep-stops")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .modifier(PlateGlass())
    }

    @ViewBuilder private func below(_ offer: PrepOffer) -> some View {
        VStack(spacing: 6) {
            if let potful = model.potful {
                PlateLine(text: PrepSay.places(fridge: potful.fridge, freezer: potful.freezer), topic: "fridge_or_freezer")
                    .accessibilityIdentifier("prep-places")
            }
            if model.meal == "dinner", !model.plan.answers.guests.eatAlong.isEmpty {
                PlateLine(text: language.text("Dinner is counted for both of you."), topic: "both_of_us")
            }
            PlateCautions(texts: model.book.cautions(of: offer.dish.foods.map(\.food)).compactMap { words.cautions?[$0] })
            FlowLayout(spacing: 14, lineSpacing: 0, isCentred: true) {
                Button {
                    if model.picked != nil, !model.isLast { model.next() } else { sheet = .moods }
                } label: {
                    Label(language.text(model.picked != nil && !model.isLast ? "Another one" : "Recommend me"), systemImage: "sparkles")
                }
                .buttonStyle(PlateButton(isMain: false))
                .disabled(model.isLooking)
                .accessibilityIdentifier("prep-recommend")
            }
            .padding(.top, 6)
            if model.isLast {
                Text(language.text("That was the last one that fits. Another kitchen has more."))
                    .font(APEXFont.body(14, weight: .semibold, cap: 30))
                    .foregroundStyle(PlateColor.soft)
                    .multilineTextAlignment(.center)
            }
            PlateLine(text: language.text("How this works"), topic: "meal_prep")
        }
        .frame(maxWidth: .infinity)
    }

    private var footer: some View {
        let others = model.potful?.others ?? [], freezes = others.allSatisfy { MealPrep.keeps($0.id, $0.foods, model.book).freezes }
        return PlateFooter {
            HStack(spacing: 10) {
                Button(PrepSay.cook(on: model.day, today: model.today)) { if let batch = model.batch() { cook(batch) } }
                    .buttonStyle(PlateButton(isWide: true))
                    .disabled(model.potful == nil || model.isLooking)
                    .accessibilityIdentifier("prep-cook")
                Menu {
                    ForEach(model.days, id: \.self) { day in
                        Button { model.choose(day: day) } label: {
                            if day == model.day { Label(MealPlanNames.day(day, today: model.today), systemImage: "checkmark") } else { Text(MealPlanNames.day(day, today: model.today)) }
                        }
                    }
                } label: {
                    Image(systemName: "calendar").font(APEXFont.body(19, weight: .semibold, cap: 26)).foregroundStyle(PlateColor.text)
                        .frame(width: 52, height: 52)
                        .background(.white.opacity(0.1), in: Circle())
                        .overlay { PlateEdge(shape: Circle(), top: 0.42) }
                }
                .buttonStyle(.plain) // the footer makes every button a wide main one, a menu too
                .accessibilityLabel(language.text("Cook it on another day"))
                .accessibilityIdentifier("prep-day")
            }
            if !others.isEmpty {
                Button { sheet = .dishes } label: {
                    HStack(spacing: 5) {
                        Text(language.format(freezes ? "%d more that freeze well" : "%d more for boxes", others.count))
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(PlateLink())
                .accessibilityIdentifier("prep-more")
            }
        }
    }
}

/// "4 min of work for each dinner" and "24 min once, ready in 1 h 25 min"
struct PrepNumbers: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared
    let pot: MealPrep.Pot
    let count: Int
    let each: String
    let say: PlateSay

    var body: some View {
        let one = max(1, Int((Double(pot.dish.work) / Double(count)).rounded(.up))), isLarge = textSize.isAccessibilitySize
        let layout = isLarge ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        layout {
            figure(say.time(one), one, each)
            if !isLarge { Rectangle().fill(PlateColor.line).frame(width: 1).padding(.vertical, 3) }
            figure(say.time(pot.dish.work), pot.dish.work,
                   pot.dish.wait > pot.dish.work + 10 ? language.format("once, ready in %@", say.time(pot.dish.wait)) : language.text("once"))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func figure(_ number: String, _ value: Int, _ words: String) -> some View {
        VStack(spacing: 1) {
            PlateNumber(text: number, value: value)
            Text(words)
                .font(APEXFont.body(13.5, weight: .medium, cap: 28))
                .foregroundStyle(PlateColor.soft)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// "11 more that freeze well"
private struct PrepDishes: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let model: PrepModel
    let say: PlateSay

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                PlateHead(title: say.list(model.plan.answers.kitchens.map { say.words.kitchens[$0] ?? $0 }), kicker: PrepSay(meal: model.meal).number(model.count))
                    .padding(.bottom, 14)
                ForEach(model.potful?.others ?? []) { dish in
                    Button {
                        model.choose(dish)
                        dismiss()
                    } label: { PlateDishRow(dish: dish, totals: nil, book: model.book, say: say) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("prep-dish-\(dish.id)")
                }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
        .plateFade(below: PlateFade.bar)
        .navigationBarTitleDisplayMode(.inline)
        .background { PlateBackdrop(light: light, stop: 0) }
    }
}
