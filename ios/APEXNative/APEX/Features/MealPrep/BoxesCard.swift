import SwiftUI

/// The boxes of one meal, from the first cooked pot on.
struct BoxCount: Identifiable {
    struct Mark: Identifiable {
        let at: MealPrep.BoxAt
        let look: PrepBox.Look
        /// The day it is for, or the day it was eaten or thrown away.
        let day: String?
        var id: MealPlan.BoxRef { at.ref }
        fileprivate var order: String { (at.box.gone != nil ? "0" : look == .old ? "2" : "1") + (day ?? "9") }
    }

    let meal: String
    let marks: [Mark]
    /// The boxes that can still be eaten.
    let fridge: Int
    let freezer: Int
    /// The last day that has one.
    let until: String?
    let next: MealPrep.BoxAt?
    /// What the person leaves out by now and boxes here hold.
    let notFor: [String]
    var id: String { meal }
    var left: Int { fridge + freezer }
    var old: [MealPrep.BoxAt] { marks.filter { $0.look == .old }.map(\.at) }

    /// A meal whose last box is gone stays for that day, for whoever wants to undo it.
    static func all(_ plan: MealPlan, today: String, _ facts: PlanFacts, _ book: Cookbook) -> [BoxCount] {
        let coming = MealPrep.prepDays(plan, from: today, facts, book)
        return MealPrep.meals.compactMap { meal in
            let pots = (plan.batches ?? []).filter { batch in batch.meal == meal && !batch.isWaiting && batch.mine.contains { $0.gone == nil || $0.gone?.day == today } }
            guard !pots.isEmpty else { return nil }
            var good: [Mark] = [], marks: [Mark] = [], notFor: [String] = []
            for batch in pots {
                let mine = batch.mine.map { box in
                    let at = MealPrep.BoxAt(batch: batch, box: box), isOld = MealPrep.state(box, batch, today, book) == .old
                    return Mark(at: at, look: box.gone.map { $0.how == "eaten" ? .eaten : .away } ?? (isOld ? .old : box.place == "freezer" ? .freezer : .fridge),
                                day: box.gone?.day ?? coming.first { $0.at.ref == at.ref }?.day)
                }
                let not = mine.contains { $0.at.box.gone == nil } ? MealPrep.notFor(batch, plan, book) : []
                marks += mine
                notFor += not.filter { !notFor.contains($0) }
                if not.isEmpty { good += mine.filter { $0.look == .fridge || $0.look == .freezer } }
            }
            return BoxCount(meal: meal, marks: marks.sorted { $0.order < $1.order }, fridge: good.count { $0.look == .fridge }, freezer: good.count { $0.look == .freezer },
                            until: good.compactMap(\.day).max(), next: MealPrep.next(plan, today, book, meal: meal), notFor: notFor)
        }
    }
}

/// How many boxes are left, the one thing to do tonight, and when to cook again. It comes with the first pot and goes with the last box.
struct BoxesCard: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var language = LanguageState.shared
    @State private var start: PrepHome.Start?
    @State private var notAgain: [String] = []
    @State private var failure: String?
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    /// As it is saved.
    let plan: MealPlan
    let light: PlateLight

    var body: some View {
        let today = session.data.accountDay()
        if plan.batches?.isEmpty == false, session.data.settings?.showsBoxes != false, let facts = PlanFacts(boxesOf: session.data) {
            let counts = BoxCount.all(plan, today: today, facts, table.book), tonight = MealPrep.evening(plan, today: today, facts, table.book)
            let low = session.mealPlan?.allowed == true ? MealPrep.runsLow(plan, today: today, facts, table.book).first { !notAgain.contains($0.batch.id) } : nil
            VStack(spacing: 15) {
                if let pot = plan.batches?.first(where: { $0.isWaiting && $0.day <= today }) { window { waiting(pot) } }
                ForEach(counts) { count in window { BoxesLeft(count: count, plan: plan, table: table, facts: facts, change: change) } }
                // One question at a time.
                if !tonight.thaw.isEmpty {
                    let day = MealPlanNames.weekday(PlanNumbers.addDays(today, 1)), boxes = tonight.thaw
                    window {
                        move(boxes, to: "fridge", today, language.format(boxes.count == 1 ? "%@'s box is still frozen" : "%@'s boxes are still frozen", day),
                             language.text(boxes.count == 1 ? "Put it in the fridge tonight." : "Put them in the fridge tonight."))
                    }
                } else if !tonight.freeze.isEmpty {
                    let late = PrepSay.late(tonight.freeze.count)
                    window { move(tonight.freeze, to: "freezer", today, late.title, late.text) }
                } else if let low {
                    window { again(low, until: counts.first { $0.meal == low.meal }?.until, today) }
                }
                if let failure { Text(failure).font(APEXFont.body(15, weight: .semibold, cap: 30)).foregroundStyle(APEXColor.ink).fixedSize(horizontal: false, vertical: true) }
            }
            .onAppear { notAgain = session.potsNotAgain }
            .sheet(item: $start) { PrepHome(desk: desk, table: table, start: $0).modifier(MealPlanMessage()) }
        }
    }

    private func window(_ content: () -> some View) -> some View {
        content().frame(maxWidth: .infinity, alignment: .leading).modifier(MealPlanWindow(light: light, dish: nil, book: table.book))
    }

    private func change(_ edit: @escaping @MainActor @Sendable (MealPlan) -> MealPlan) {
        failure = nil
        Task {
            do { try await session.changeBoxes(edit) } catch { failure = language.text("That could not be saved. Please try again.") }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(APEXFont.display(23, weight: .bold, cap: 32)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
    }

    private func words(_ text: String) -> some View {
        Text(text).font(APEXFont.body(15.5, weight: .medium, cap: 30)).foregroundStyle(PlateColor.words).fixedSize(horizontal: false, vertical: true)
    }

    private func waiting(_ pot: MealPlan.Batch) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                title(language.text("Cook this today"))
                words([MealPlanNames(plan, table.words).dish(pot.dish), PrepSay(meal: pot.meal).number(pot.mine.count)].joined(separator: ", "))
            }
            Button(language.text("Open the pot")) { start = .pot(pot.id) }.buttonStyle(PlateButton()).accessibilityIdentifier("boxes-pot")
        }
    }

    private func move(_ boxes: [MealPrep.BoxAt], to place: String, _ today: String, _ name: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    title(name)
                    words(text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let dish = boxes.first?.batch.dish { PrepBox(dish: dish, book: table.book, look: place == "fridge" ? .freezer : .fridge, size: 64) }
            }
            FlowLayout(spacing: 10) {
                Button(language.text("Done")) { change { MealPrep.moved($0, boxes, to: place, today: today) } }
                    .buttonStyle(PlateButton())
                    .accessibilityIdentifier("boxes-moved")
                if let owner = session.data.profile?.userID, NudgeCenter.shared.canAskForPermission {
                    Button(language.text("Remind me in the evening")) {
                        Task {
                            await NudgeCenter.shared.enableEveningDelivery(ownerID: owner)
                            session.refreshNudges()
                        }
                    }
                    .buttonStyle(PlateLink())
                    .accessibilityIdentifier("boxes-remind")
                }
            }
        }
    }

    private func again(_ low: MealPrep.RunsLow, until: String?, _ today: String) -> some View {
        // With something in it that the person leaves out by now it is not cooked again, and its boxes are not eaten up.
        let fits = MealPrep.notFor(low.batch, plan, table.book).isEmpty
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                title(PrepSay.again(on: low.cook, today: today)).frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    session.neverAgain(low.batch.id)
                    withAnimation(reduceMotion ? nil : .snappy) { notAgain = session.potsNotAgain }
                } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(PlateColor.soft).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, -10)
                .padding(.trailing, -12)
                .accessibilityLabel(language.text("Put this card away"))
                .accessibilityIdentifier("boxes-not-again")
            }
            if fits {
                words([PrepSay(meal: low.meal).number(low.batch.mine.count), MealPlanNames(plan, table.words).dish(low.batch.dish)].joined(separator: ", ")
                    + "\n" + PrepSay.runsOut(until))
            }
            StackingRow(spacing: 10) {
                if fits { Button(language.text("Same again")) { start = .again(low.batch.id) }.buttonStyle(PlateButton(isWide: true)).accessibilityIdentifier("boxes-same") }
                Button(language.text("Something new")) { start = .choose(meal: low.meal, dish: nil) }.buttonStyle(PlateButton(isMain: !fits, isWide: true)).accessibilityIdentifier("boxes-new")
            }
            PlateLine(text: language.text("How this works"), topic: "cook_again")
        }
    }
}

/// "3 left in the freezer", a mark for every box, and one button.
private struct BoxesLeft: View {
    @Environment(AppSession.self) private var session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var isBusy = false
    @State private var logged: UUID?
    @State private var failure: String?
    let count: BoxCount
    let plan: MealPlan
    let table: MealPlanDesk.Table
    let facts: PlanFacts
    let change: (@escaping @MainActor @Sendable (MealPlan) -> MealPlan) -> Void

    var body: some View {
        let today = session.data.accountDay(), receipt = logged.flatMap { id in session.data.loggedMeals.first { $0.id == id } }
        VStack(alignment: .leading, spacing: 14) {
            StackingRow(alignment: .firstTextBaseline, spacing: 10) {
                Text(PrepSay(meal: count.meal).yours).font(APEXFont.display(23, weight: .bold, cap: 32)).accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                PlateLine(text: language.text("How this works"), topic: "boxes_left")
            }
            if count.left > 0 { number(today) }
            marks(today)
            if !count.notFor.isEmpty { note(notFor).accessibilityIdentifier("boxes-not-for") }
            if !count.old.isEmpty { old(today) }
            StackingRow(spacing: 10) {
                if let next = count.next {
                    Button(language.text("I ate one")) { eat(next) }.buttonStyle(PlateButton(isWide: true)).disabled(isBusy).accessibilityIdentifier("boxes-eat")
                }
                Menu(language.text("Change")) {
                    ForEach(count.marks) { mark in Menu(name(mark, today)) { choices(mark, today) } }
                }
                .buttonStyle(PlateButton(isMain: false, isWide: true))
                .accessibilityIdentifier("boxes-change")
            }
            if let receipt { undo(receipt) } else if let next = count.next { note(says(next, today)).accessibilityIdentifier("boxes-says") }
            if let failure { note(failure) }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: count.left)
        .sensoryFeedback(.success, trigger: logged) { $1 != nil }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("boxes-\(count.meal)")
    }

    private func note(_ text: String) -> some View {
        Text(text).font(APEXFont.body(14.5, weight: .medium, cap: 30)).foregroundStyle(PlateColor.words).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - How many, and where

    private func number(_ today: String) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Text(count.left, format: .number.locale(language.language.locale))
                .font(APEXFont.display(58, weight: .heavy, cap: 76))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(count.left)))
                .foregroundStyle(light.glow)
                .shadow(color: light.warm.opacity(0.6), radius: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(PrepSay.left(fridge: count.fridge, freezer: count.freezer)).font(APEXFont.body(17, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
                if let until = count.until {
                    Text(until == today ? language.text("Enough for today") : language.format("Enough until %@", MealPlanNames.weekday(until)))
                        .font(APEXFont.body(15, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("boxes-left")
    }

    /// Seven beside each other, as on a calendar. With the largest letters each one takes a line and says where it is.
    @ViewBuilder private func marks(_ today: String) -> some View {
        if textSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(count.marks) { mark in
                    menu(mark, today) {
                        HStack(spacing: 12) {
                            box(mark, 52)
                            Text(name(mark, today)).font(APEXFont.body(16, weight: .semibold, cap: 32)).foregroundStyle(PlateColor.text)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        } else {
            let row = 7
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(stride(from: 0, to: count.marks.count, by: row)), id: \.self) { from in
                    HStack(spacing: 5) {
                        ForEach(count.marks[from..<min(from + row, count.marks.count)]) { mark in
                            menu(mark, today) {
                                VStack(spacing: 4) {
                                    Color.clear.aspectRatio(1, contentMode: .fit).overlay { GeometryReader { box(mark, $0.size.width) } }
                                    Text(mark.day.map { MealPlanNames.short($0, today: "") } ?? "\u{a0}")
                                        .font(APEXFont.body(13, weight: .semibold, cap: 20)).foregroundStyle(PlateColor.soft).fixedSize()
                                }
                                .frame(maxWidth: 52)
                            }
                        }
                    }
                }
            }
        }
    }

    private func box(_ mark: BoxCount.Mark, _ size: CGFloat) -> some View {
        PrepBox(dish: mark.at.batch.dish, book: table.book, look: mark.look, size: size).id(mark.look).transition(.opacity)
    }

    /// "Thursday, in the freezer"
    private func name(_ mark: BoxCount.Mark, _ today: String) -> String {
        let place = switch mark.look {
        case .fridge: "in the fridge"
        case .freezer: "in the freezer"
        case .eaten: "already eaten"
        case .away: "thrown away"
        case .old: "too old"
        }
        return [mark.day.map { MealPlanNames.day($0, today: today) } ?? language.text("Later"), language.text(place)].joined(separator: ", ")
    }

    private func menu(_ mark: BoxCount.Mark, _ today: String, @ViewBuilder label: () -> some View) -> some View {
        Menu { choices(mark, today) } label: { label().frame(minHeight: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .accessibilityLabel(name(mark, today))
            .accessibilityIdentifier("box-mark-\(mark.at.box.id)")
    }

    @ViewBuilder private func choices(_ mark: BoxCount.Mark, _ today: String) -> some View {
        let ref = mark.at.ref, meal = mark.at.batch.meal
        Section(language.text("This only changes the count. What you logged stays.")) {
            choice("Already eaten", isNow: mark.look == .eaten) { MealPrep.ate(MealPrep.putBack($0, ref), ref, on: MealPrep.eatenOn(mark.at.batch, today: today, facts), as: meal) }
            choice("Still there", isNow: mark.at.box.gone == nil) { MealPrep.putBack($0, ref) }
            choice("Thrown away", isNow: mark.look == .away) { plan in
                let back = MealPrep.putBack(plan, ref)
                return MealPrep.find(ref, in: back).map { MealPrep.putAway(back, MealPrep.along($0), today: today) } ?? plan
            }
        }
    }

    private func choice(_ text: String, isNow: Bool, _ edit: @escaping @MainActor @Sendable (MealPlan) -> MealPlan) -> some View {
        Button { if !isNow { change(edit) } } label: { if isNow { Label(language.text(text), systemImage: "checkmark") } else { Text(language.text(text)) } }
    }

    private var notFor: String {
        let foods = MealPlanDietQuestion.allergens.filter { count.notFor.contains($0.id) }.map { language.text($0.name) }
        return foods.isEmpty ? language.text("These boxes do not fit what you eat now, so I do not offer them.")
            : language.format("These boxes hold something you leave out now: %@. So I do not offer them.", language.list(foods))
    }

    private func old(_ today: String) -> some View {
        let boxes = count.old
        return VStack(alignment: .leading, spacing: 10) {
            note(language.count(boxes.count, one: "One box is too old by now", many: "%d boxes are too old by now"))
            Button(language.text(boxes.count == 1 ? "Throw this one away" : "Throw them away")) { change { MealPrep.putAway($0, boxes.flatMap(MealPrep.along), today: today) } }
                .buttonStyle(PlateButton(isMain: false))
                .accessibilityIdentifier("boxes-throw")
        }
    }

    // MARK: - I ate one

    private func figures(_ kcal: Double, _ protein: Double) -> [String] {
        [language.format("%d kcal", Int(kcal.rounded())).unbroken, language.format("%d g protein", Int(protein.rounded())).unbroken]
    }

    private func says(_ next: MealPrep.BoxAt, _ today: String) -> String {
        let sum = PlanPlate.totals(next.batch.portions["me"] ?? [], table.book), figures = figures(sum.kcal, sum.protein)
        let meal = MealPrep.eatenAs(next, plan, today: today, facts, table.book)
        return [
            language.format("One tap also logs %1$@ and %2$@.", figures[0], figures[1]),
            meal == count.meal ? nil : language.text(meal == "lunch" ? "It counts as your lunch today." : "It counts as your dinner today."),
            count.fridge == 0 ? language.text("Heat it from frozen, it only takes twice as long.") : nil,
        ].compactMap(\.self).joined(separator: language.language == .japanese ? "" : " ")
    }

    private func eat(_ next: MealPrep.BoxAt) {
        guard !isBusy else { return }
        (isBusy, failure) = (true, nil)
        Task {
            do {
                logged = try await session.eatBox(next, table.book, table.words)
                UIAccessibility.post(notification: .announcement, argument: language.text("Logged"))
            } catch { failure = language.text("That could not be saved. Please try again.") }
            isBusy = false
        }
    }

    private func undo(_ meal: LoggedMeal) -> some View {
        StackingRow(spacing: 10) {
            HStack(spacing: 10) {
                DrawnTick(isOn: true, tint: PlateColor.good, size: 24)
                note(language.format("Logged: %@", language.list(figures(meal.totalKcal, meal.totalProteinG))))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("boxes-logged")
            Button(language.text("Undo")) {
                guard !isBusy, let operation = session.accountOperationLease() else { return }
                (isBusy, failure) = (true, nil)
                Task {
                    do {
                        try await session.deleteLoggedMeal(meal, operation: operation)
                        logged = nil
                    } catch { failure = language.text("That could not be undone. Please try again.") }
                    isBusy = false
                }
            }
            .buttonStyle(PlateLink())
            .disabled(isBusy)
            .accessibilityIdentifier("boxes-undo")
        }
    }
}
