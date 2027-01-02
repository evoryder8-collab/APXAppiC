import SwiftUI

/// The dinner itself: the photograph on its plate, its name, and what it takes.
struct PlateDish: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    let model: PlateModel
    let say: PlateSay
    let size: CGFloat
    let open: (PlateView.Sheet) -> Void
    let take: (MealPlan.Dish) -> Void
    /// "Cook once, eat for days", with the dish on the plate.
    var prep: ((String?) -> Void)?

    /// Another dish than the plan has for this one meal. The plan only takes what was weighed for the person themselves.
    private var other: MealPlan.Dish? {
        let isAsked = model.isSingle || (isSimple || model.picked?.isOwn == true) && PlanGoal.stillToCome(model.day, model.meal, model.facts)
        guard isAsked, model.eats == .myself, let shown = dinner?.serving.chosen(isTonight: model.isTonight),
              shown.dish != model.plan.days[model.day]?[model.meal]?.dish else { return nil }
        return shown
    }

    private var isSimple: Bool { dinner.map { SimplePlate.choice($0.serving.dish.id) != nil } ?? model.simple.isOn }

    private var dinner: PlateDinner? { model.shown }

    var body: some View {
        VStack(spacing: 0) {
            if model.isSingle {
                Text([MealPlanNames.day(model.day, today: model.today), language.text(MealBlocks.label(for: model.meal))].joined(separator: ", "))
                    .font(APEXFont.body(15, weight: .semibold, cap: 30))
                    .foregroundStyle(PlateColor.words)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("plate-meal")
            }
            if model.purpose != .setUp {
                PlateSwitch(kitchen: say.words.kitchens[model.plan.answers.kitchens.first ?? ""] ?? "", isSimple: model.simple.isOn) {
                    var next = model.simple
                    next.isOn = $0
                    model.choose(simple: next)
                }
                .padding(.bottom, 8)
            }
            PlateStage(photo: dinner?.serving.dish.photo, stop: model.stop, size: size, near: model.near)
                .frame(width: size, height: size)
                .overlay {
                    if let dinner, dinner.serving.dish.photo == nil {
                        PlateFoods(serving: dinner.serving, say: say).id(dinner.serving.dish.id).transition(.opacity)
                    }
                }
                .animation(APEXMotion.calm, value: dinner?.serving.dish.id)
                .toolSign(dinner?.serving.dish, on: size)
                .modifier(PlateDoor(leadsToDishes: dinner != nil && !isSimple) { if dinner != nil { open(isSimple ? .simple : .dishes) } })
                .accessibilityHidden(true) // the name stands below, and the link to all dishes too
            title.padding(.top, 14)
            // The last question before the first plan is only how simple, and which kitchens.
            if model.purpose != .setUp {
                buttons.padding(.top, 12)
                links
            }
        }
    }

    /// As high as the longest of the four names, so the slider never moves away under the finger.
    private var title: some View {
        ZStack(alignment: .top) {
            ForEach(Array(model.all.enumerated()), id: \.offset) { PlateTitle(dinner: $0.element, say: say, eats: model.eats).hidden() }
            if let dinner {
                PlateTitle(dinner: dinner, say: say, eats: model.eats, recipes: model.plan.recipes, isLast: model.isLast, askedFor: isSimple ? nil : model.askedFor, isRecommended: model.picked?.isOwn == false)
                    .id(dinner.serving.dish.id)
                    .transition(reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .opacity))
            } else {
                PlateTitleWaiting()
            }
        }
        .animation(.easeOut(duration: 0.28), value: dinner?.serving.dish.id)
    }

    private var buttons: some View {
        FlowLayout(spacing: 10, isCentred: true) {
            if let other {
                Button(language.text(!model.isTonight ? "Take this one" : isSimple ? "Eat this tonight" : "Take this one tonight")) { take(other) }
                    .buttonStyle(PlateButton())
                    .accessibilityIdentifier("plate-take")
                    .transition(.opacity)
            }
            if !isSimple || other == nil { ingredients.buttonStyle(PlateButton(isMain: other == nil)) }
            if let plate = dinner.flatMap({ SimplePlate.choice($0.serving.dish.id) }) {
                Button(say.change(plate)) { open(.simple) }
                    .buttonStyle(PlateButton(isMain: false))
                    .accessibilityIdentifier("plate-simple-parts")
            } else if !model.isSingle {
                recommend.buttonStyle(PlateButton(isMain: false))
            }
        }
        .disabled(dinner == nil)
        .animation(reduceMotion ? nil : .snappy(duration: 0.3), value: other == nil)
    }

    private var ingredients: some View {
        Button(language.text("Ingredients")) { open(.ingredients) }.accessibilityIdentifier("plate-ingredients")
    }

    private var recommend: some View {
        Button {
            if let picked = model.picked, !picked.isOwn, !model.isLast {
                Task { await model.recommend(picked.mood, seen: picked.seen) }
            } else {
                open(.moods)
            }
        } label: {
            Label(language.text(model.picked?.isOwn == false && !model.isLast ? "Another one" : "Recommend me"), systemImage: "sparkles")
        }
        .accessibilityIdentifier("plate-recommend")
    }

    private var links: some View {
        FlowLayout(spacing: 2, lineSpacing: 0, isCentred: true) {
            if isSimple, other != nil { ingredients.buttonStyle(PlateLink()) }
            if !isSimple, model.isSingle { recommend.buttonStyle(PlateLink()).disabled(dinner == nil) }
            if let prep, MealPrep.meals.contains(model.meal) {
                Button { prep(dinner?.serving.dish.id) } label: {
                    HStack(spacing: 5) {
                        Text(language.text("Cook once, eat for days"))
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(PlateLink())
                .accessibilityIdentifier("plate-prep")
            }
        }
    }
}

/// The photo leads to all the other dishes. Nobody expects that of a picture, so until it was tapped once the plate glows and says so.
private struct PlateDoor: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.plateLight) private var light
    @AppStorage("plate-photo-tapped") private var isKnown = false
    @State private var language = LanguageState.shared
    @State private var says = false
    @State private var glows = false
    let leadsToDishes: Bool
    let open: () -> Void

    func body(content: Content) -> some View {
        content
            .background { Circle().fill(light.warm).blur(radius: 24).padding(-10).opacity(glows ? 0.9 : 0) }
            .overlay(alignment: .bottom) {
                if says {
                    Text(language.text("Tap for more choices"))
                        .font(APEXFont.body(15, weight: .semibold, cap: 28))
                        .foregroundStyle(PlateColor.onLight)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 9)
                        .background(light.glow, in: Capsule())
                        .shadow(color: .black.opacity(0.45), radius: 12, y: 6)
                        .fixedSize()
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.8, anchor: .bottom).combined(with: .opacity))
                }
            }
            .contentShape(Circle())
            .onTapGesture {
                if leadsToDishes { isKnown = true }
                says = false
                open()
            }
            .task(id: leadsToDishes) {
                says = false
                guard leadsToDishes, !isKnown, (try? await Task.sleep(for: .milliseconds(700))) != nil, !isKnown else { return }
                withAnimation(.snappy(duration: 0.4)) { says = true }
                for shines in reduceMotion ? [] : [true, false, true, false] {
                    withAnimation(.easeInOut(duration: 0.75)) { glows = shines }
                    try? await Task.sleep(for: .milliseconds(750))
                }
                try? await Task.sleep(for: .seconds(reduceMotion ? 6 : 3))
                withAnimation(APEXMotion.calm) { says = false }
            }
    }
}

private struct PlateTitle: View {
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    let dinner: PlateDinner
    let say: PlateSay
    let eats: PlateEats
    var recipes: [MealPlan.Recipe] = []
    var isLast = false
    /// The stop on the slider, when nothing fits there.
    var askedFor: Int?
    var isRecommended = false

    var body: some View {
        let dish = dinner.serving.dish, simple = SimplePlate.simpleTitle(dish.id, say.words), cautions = say.cautions(dinner.serving)
        let name = simple?.name ?? say.dish(dish, recipes: recipes)
        VStack(spacing: 5) {
            GuideTitle(text: name, size: name.count > 58 ? 21 : name.count > 30 ? 25 : 30)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("plate-title")
            if let native = say.native(dish) {
                Text(native).font(APEXFont.body(14, weight: .medium, cap: 28)).foregroundStyle(PlateColor.soft)
            }
            if let simple { Text(simple.style).font(APEXFont.body(16, weight: .semibold, cap: 32)).foregroundStyle(light.tint) }
            let totals = simple == nil ? dinner.serving.totals : nil // a simple plate has them larger, below
            ViewThatFits(in: .horizontal) {
                Text(say.facts(dish, totals)).lineLimit(1)
                VStack(spacing: 2) { ForEach(ready: say.factLines(dish, totals)) { Text($0) } }
            }
            .font(APEXFont.body(14.5, weight: .medium, cap: 30))
            .foregroundStyle(PlateColor.words)
            if simple != nil { PlateWorth(serving: dinner.serving, eats: eats).padding(.top, 6) }
            if !dinner.without.isEmpty {
                PlateLine(text: language.format("You leave this out: %@. So here it is only salt, pepper and lemon.", say.list(dinner.without.map { say.words.foods[$0] ?? $0 })),
                          topic: "simple_plate")
            }
            ToolLine(dish: dish, isSigned: dish.photo == nil, opens: true)
            PlateCautions(texts: cautions).padding(.top, 4)
            ForEach(dinner.reasons, id: \.self) { reason in
                // The line fills its row. Under a centred name it only gets the row it needs.
                ViewThatFits(in: .horizontal) {
                    PlanReasonLine(reason: reason, names: say.words).fixedSize()
                    PlanReasonLine(reason: reason, names: say.words)
                }
            }
            if let askedFor {
                PlateLine(text: language.format(
                    "Nothing else fits at “%1$@”, so this one is from “%2$@”.", language.text(PlateSlider.names[askedFor]), language.text(PlateSlider.names[dish.stop])
                ), topic: isRecommended ? "recommend_me" : "slider")
            }
            if isLast {
                Text(language.text("That was the last one that fits. Another kitchen has more."))
                    .font(APEXFont.body(14, weight: .semibold, cap: 30))
                    .foregroundStyle(PlateColor.soft)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }
}

/// Holds the place of the name while the first dinner is worked out.
private struct PlateTitleWaiting: View {
    var body: some View {
        VStack(spacing: 10) {
            Capsule().frame(width: 230, height: 24)
            Capsule().frame(width: 180, height: 12)
        }
        .foregroundStyle(.white.opacity(0.08))
        .padding(.vertical, 8)
        .accessibilityHidden(true)
    }
}

/// A dish without a photograph shows what is in it, large.
private struct PlateFoods: View {
    @Environment(\.plateLight) private var light
    let serving: PlateServing
    let say: PlateSay

    var body: some View {
        let foods = serving.mine.filter { serving.book.foods[$0.food]?.kind != .taste }.prefix(7)
        VStack(spacing: 9) {
            ForEach(foods, id: \.food) { each in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(say.words.foods[each.food] ?? each.food)
                        .font(APEXFont.body(17, weight: .semibold, cap: 20))
                        .foregroundStyle(PlateColor.text)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(say.grams(each.grams))
                        .font(APEXFont.display(20, cap: 24))
                        .monospacedDigit()
                        .foregroundStyle(light.glow)
                }
            }
        }
        .padding(.horizontal, 6)
        .fixedSize(horizontal: false, vertical: true)
    }
}
