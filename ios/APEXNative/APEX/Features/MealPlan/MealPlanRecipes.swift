import SwiftUI

/// The person's own recipes. The plan fits them like every other dish, and a tap puts one on the table.
struct MealPlanRecipes: View {
    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var editing: MealPlan.Recipe?
    @State private var leaving: MealPlan.Recipe?
    /// What happened after "Put it on the table".
    @State private var said: [String: String] = [:]
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let plan: MealPlan

    var body: some View {
        MealPlanPage(title: language.text("Your own recipes"), hint: language.text("The plan fits the amounts to you and offers them when you swap.")) {
            ForEach(plan.recipes) { recipe in
                VStack(alignment: .leading, spacing: 10) {
                    MealPlanRow(symbol: "book.closed", title: recipe.name, detail: detail(recipe)) { editing = recipe }
                    if let said = said[recipe.id] {
                        Text(said).font(APEXFont.body(15, cap: 30)).foregroundStyle(PlateColor.words).fixedSize(horizontal: false, vertical: true)
                    }
                    FlowLayout(spacing: 10) {
                        Button(language.text("Put it on the table")) { serve(recipe) }.buttonStyle(PlateButton(isMain: false))
                        Button(language.text("Delete"), role: .destructive) { leaving = recipe }.buttonStyle(PlateLink())
                    }
                }
                .mealPlanGlass()
            }
        } footer: {
            MealPlanFooter {
                Button(language.text("Add a recipe")) {
                    editing = .init(id: UUID().uuidString.lowercased(), name: "", serves: 2, meal: "dinner", foods: [])
                }
                .buttonStyle(PlateButton(isWide: true))
                .accessibilityIdentifier("meal-plan-add-recipe")
            }
        }
        .sheet(item: $editing) { recipe in
            MealPlanRecipeEditor(desk: desk, table: table, answers: plan.answers, recipe: recipe, isNew: !plan.recipes.contains { $0.id == recipe.id })
                .modifier(MealPlanMessage())
        }
        .confirmationDialog(language.text("Delete this recipe?"), isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { recipe in
            Button(language.text("Delete"), role: .destructive) {
                Task { await desk.change(session) { MealPlanFlow.withoutRecipe($0, recipe.id) } }
            }
            Button(language.text("Keep it"), role: .cancel) {}
        } message: { _ in Text(language.text("Another dish takes its place in your week.")) }
    }

    private func detail(_ recipe: MealPlan.Recipe) -> String {
        [language.text(MealBlocks.label(for: recipe.meal)), language.count(recipe.foods.count, one: "One food", many: "%d foods")].joined(separator: ", ")
    }

    static func nobodyKnows(_ line: String, _ language: LanguageState) -> String {
        language.format("We do not know what is in “%@”. Find the food, or leave the line out if it is fine for you.", line)
    }

    /// On the next meal of its kind. The engine only offers what this person eats, so a recipe it does not offer holds something
    /// they leave out.
    private func serve(_ recipe: MealPlan.Recipe) {
        let (plan, today, facts, book) = (plan, session.data.accountDay(), table.facts, table.book)
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> (MealPlanFlow.Spot, PlanDay.Offer)? in
                guard let spot = MealPlanFlow.placeFor(recipe, in: plan, today: today, facts),
                      let offer = PlanDay.alternatives(plan, spot.day, spot.meal, facts, book).first(where: { $0.planned.dish == "own:\(recipe.id)" })
                else { return nil }
                return (spot, offer)
            }.value
            guard let (spot, offer) = found else {
                said[recipe.id] = MealPlanFlow.lineInTheWay(recipe, plan.answers, book).map { Self.nobodyKnows($0, language) }
                    ?? language.text("This does not fit into the plan now. It holds something you leave out, a food nobody has checked for allergens, or no meal of its kind is left this week.")
                return
            }
            if await desk.change(session, { MealPlanFlow.placed($0, spot, offer.planned) }) {
                said[recipe.id] = language.format("On the table: %1$@, %2$@.", MealPlanNames.day(spot.day, today: today), language.text(MealBlocks.label(for: spot.meal)))
            }
        }
    }
}

/// A name, for how many, and the foods: searched, scanned, or read out of a recipe someone pastes.
struct MealPlanRecipeEditor: View {
    private struct Row: Identifiable {
        let id = UUID()
        var food: String
        var grams: Double
        /// The pasted line, when the app guessed the amount or is not sure of the food.
        var guess: String?
        var unsure: String?
    }

    /// The server takes a plan of 256 KB, and someone may paste a whole page. The recipe counts as unknown while one line stands.
    private static let most = (lines: 60, letters: 200)

    private enum Way: String, Identifiable { case scan, paste; var id: Self { self } }

    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plateLight) private var light
    @State private var language = LanguageState.shared
    @State private var name: String
    @State private var serves: Int
    @State private var meal: String
    @State private var rows: [Row]
    /// Lines of a pasted recipe the app found no food for.
    @State private var unknown: [String]
    @State private var query = ""
    /// The line someone looks for a food for, and the row whose food it is not.
    @State private var looking = (line: "", row: UUID?.none)
    @State private var found: [Food] = []
    @State private var finder: MealPlanFoodFinder?
    @State private var added: [Food] = []
    @State private var way: Way?
    @State private var isSaving = false
    @FocusState private var isWeighing: Bool
    let desk: MealPlanDesk
    let table: MealPlanDesk.Table
    let answers: MealPlan.Answers
    let recipe: MealPlan.Recipe
    let isNew: Bool

    init(desk: MealPlanDesk, table: MealPlanDesk.Table, answers: MealPlan.Answers, recipe: MealPlan.Recipe, isNew: Bool) {
        (self.desk, self.table, self.answers, self.recipe, self.isNew) = (desk, table, answers, recipe, isNew)
        _name = State(initialValue: recipe.name)
        _serves = State(initialValue: max(1, Int(recipe.serves)))
        _meal = State(initialValue: recipe.meal)
        _rows = State(initialValue: recipe.foods.map { Row(food: $0.food, grams: $0.grams) })
        _unknown = State(initialValue: recipe.unknown ?? [])
    }

    private var isComplete: Bool { !name.trimmingCharacters(in: .whitespaces).isEmpty && rows.contains { $0.grams > 0 } }
    private var isChanged: Bool {
        name != recipe.name || serves != max(1, Int(recipe.serves)) || meal != recipe.meal || PlanPlate.joined(rows.map { .init($0.food, $0.grams) }) != recipe.foods
            || Set(Self.unclear(rows.compactMap(\.unsure) + unknown) ?? []) != Set(recipe.unknown ?? [])
    }

    var body: some View {
        MealPlanPage(title: language.text(isNew ? "Add a recipe" : "Your recipe"), isUnsaved: isChanged) {
            VStack(alignment: .leading, spacing: 16) {
                TextField(language.text("What is it called?"), text: Binding(get: { name }, set: { name = String($0.prefix(80)) }), prompt: .mealPlanHint("What is it called?"))
                    .font(APEXFont.body(18, weight: .semibold, cap: 34))
                    .submitLabel(.done)
                    .mealPlanField()
                    .accessibilityIdentifier("meal-plan-recipe-name")
                Stepper(value: $serves, in: 1...12) {
                    Text(language.count(serves, one: "For one person", many: "For %d people")).font(APEXFont.body(17, weight: .semibold, cap: 32))
                }
                FlowLayout(spacing: 10) {
                    ForEach(["breakfast", "lunch", "dinner", "snack"], id: \.self) { each in
                        Button(language.text(MealBlocks.label(for: each))) { meal = each }
                            .buttonStyle(PlateChip(isChosen: meal == each))
                            .accessibilityAddTraits(meal == each ? .isSelected : [])
                    }
                }
            }
            .mealPlanGlass()

            VStack(alignment: .leading, spacing: 14) {
                Text(language.text("What goes in")).font(APEXFont.display(20, cap: 32)).accessibilityAddTraits(.isHeader)
                Text(language.text("The amounts for the whole recipe, weighed raw.")).font(APEXFont.body(14, cap: 30)).foregroundStyle(PlateColor.soft)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach($rows) { row($0) }
                ForEach(unknown, id: \.self) { line in
                    VStack(alignment: .leading, spacing: 0) {
                        Text(says(line))
                            .font(APEXFont.body(15, cap: 30)).foregroundStyle(PlateColor.words)
                            .fixedSize(horizontal: false, vertical: true)
                        FlowLayout(spacing: 8) {
                            Button(language.text("Search")) { look(for: line) }
                            Button(language.text("Leave it out")) { unknown.removeAll { $0 == line } }
                        }
                        .buttonStyle(PlateLink())
                        .padding(.leading, -10) // the link brings ten points of its own
                    }
                }
                search
                FlowLayout(spacing: 10) {
                    Button { way = .paste } label: { Label(language.text("Paste a recipe"), systemImage: "doc.on.clipboard") }
                        .accessibilityIdentifier("meal-plan-paste")
                    Button { way = .scan } label: { Label(language.text("Scan a pack"), systemImage: "barcode.viewfinder") }
                }
                .buttonStyle(PlateButton(isMain: false))
            }
            .mealPlanGlass()
        } footer: {
            MealPlanFooter {
                Button(language.text("Save"), action: save)
                    .buttonStyle(PlateButton(isWide: true))
                    .disabled(!isComplete || isSaving)
                    .accessibilityIdentifier("meal-plan-save-recipe")
            }
        }
        .sheet(item: $way) { way in
            switch way {
            case .scan:
                BarcodeScannerView(date: session.browsingDate, onAdd: { food, amount, unit in
                    take(food, MealComposerItem(food: food, quantity: amount, unit: unit).equivalentAmount)
                    self.way = nil
                })
            case .paste:
                MealPlanPasteSheet { text in
                    self.way = nil
                    read(text)
                }
                .modifier(PlateRoomLight(light: light))
            }
        }
        .task {
            let (book, words) = (table.book, table.words)
            let finder = await Task.detached { MealPlanFoodFinder(book, words) }.value
            self.finder = finder
            // A line that was saved with the recipe stands at its food again.
            guard let lines = recipe.unknown, unknown == lines, rows.map({ .init($0.food, $0.grams) }) == recipe.foods else { return }
            let saved = finder.reopen(recipe)
            (rows, unknown) = (saved.rows.map { Row(food: $0.food, grams: $0.grams, unsure: $0.unsure) }, saved.unknown)
        }
        .task(id: query) { await searchOnline() }
        .onChange(of: query) { if query.isEmpty { looking = ("", nil) } }
    }

    // MARK: - Foods

    /// A line that was saved with the recipe may stand for a food in the list that nobody looked at yet.
    private func says(_ line: String) -> String {
        guard answers.diet == .everything, answers.leaveOut.isEmpty else { return MealPlanRecipes.nobodyKnows(line, language) }
        return language.format(recipe.unknown?.contains(line) == true ? "You wrote “%@”. Check the food and the amount." : "Not found: %@", line)
    }

    private func label(_ key: String) -> String { MealPlanNames(nil, table.words, foods: added + session.planFoods).food(key) }

    private func row(_ row: Binding<Row>) -> some View {
        let each = row.wrappedValue
        return VStack(alignment: .leading, spacing: 4) {
            StackingRow(spacing: 10) {
                Text(label(each.food)).font(APEXFont.body(17, weight: .medium, cap: 34)).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        TypedNumberField(title: language.format("Grams of %@", label(each.food)), value: Binding(
                            get: { row.wrappedValue.grams },
                            set: { row.wrappedValue.grams = min(20_000, max(0, $0)); row.wrappedValue.guess = nil }
                        ), fraction: 0...1)
                            .font(APEXFont.body(17, weight: .semibold, cap: 32))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .focused($isWeighing)
                            .frame(minWidth: 48)
                        Text("g").font(APEXFont.body(17, cap: 34)).foregroundStyle(PlateColor.soft)
                    }
                    .mealPlanField()
                    .frame(maxWidth: 130)
                    Button { rows.removeAll { $0.id == each.id } } label: {
                        Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(PlateColor.soft).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(language.format("Take out %@", label(each.food)))
                }
            }
            if let sign = each.unsure.map({ language.format("You wrote “%@”. Check the food and the amount.", $0) })
                ?? each.guess.map({ language.format("We guessed the amount for \"%@\". Change it if you know better.", $0) }) {
                Text(sign)
                    .font(APEXFont.body(14, cap: 30))
                    .foregroundStyle(light.tint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let line = each.unsure {
                FlowLayout(spacing: 8) {
                    Button(language.text("That's right")) {
                        row.wrappedValue.unsure = nil
                        if looking.row == each.id { (query, looking) = ("", ("", nil)) }
                    }
                    .accessibilityLabel("\(language.text("That's right")): \(label(each.food))")
                    Button(language.text("Search")) { look(for: line, instead: each.id) }
                        .accessibilityLabel("\(language.text("Search")): \(line)")
                }
                .buttonStyle(PlateLink())
                .padding(.leading, -10)
            }
        }
    }

    private var search: some View {
        let own = finder?.search(query, limit: 6) ?? []
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(APEXFont.body(17, cap: 24)).foregroundStyle(PlateColor.soft).accessibilityHidden(true)
                TextField(language.text("Add a food"), text: $query, prompt: .mealPlanHint("Add a food"))
                    .font(APEXFont.body(17, cap: 34))
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .accessibilityIdentifier("meal-plan-food-search")
                if isWeighing { HideKeyboardButton { isWeighing = false } }
            }
            .mealPlanField()
            ForEach(own, id: \.self) { key in
                result(label(key)) { add(key) }
            }
            ForEach(found.prefix(6)) { food in
                result([food.name, food.brand].compactMap(\.self).joined(separator: ", ")) { take(food) }
            }
        }
    }

    private func result(_ name: String, _ take: @escaping () -> Void) -> some View {
        Button(action: take) {
            HStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").foregroundStyle(light.glow).accessibilityHidden(true)
                Text(name).font(APEXFont.body(16, cap: 32)).foregroundStyle(PlateColor.text).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("meal-plan-found")
    }

    /// A food without a salt value cannot be in a plan, because nobody could keep the salt of its day.
    private func canWeigh(_ food: Food) -> Bool { food.salt100 != nil && PlanPlate.OtherFood(food) != nil }

    private func take(_ food: Food, _ grams: Double? = nil) {
        guard canWeigh(food) else {
            desk.failure = language.text("This label is not complete, so the plan cannot weigh it.")
            return
        }
        added.append(food)
        add(food.id.lowercased(), grams)
    }

    private func look(for line: String, instead row: UUID? = nil) { (looking, query) = ((line, row), finder?.word(of: line) ?? line) }

    /// A food found for a line takes its place, with its amount or the one a person typed.
    private func add(_ key: String, _ grams: Double? = nil) {
        let (line, instead) = looking, amount = finder?.amount(in: line) ?? .init(), said = finder?.weigh(key, amount, serves: Double(serves))
        var row = Row(food: key, grams: grams ?? said?.grams ?? 100 * Double(serves), guess: grams == nil && said?.isGuess == true && !line.isEmpty ? line : nil)
        if let at = rows.firstIndex(where: { $0.id == instead }) {
            let old = rows[at]
            if grams == nil, old.grams != finder?.weigh(old.food, amount, serves: Double(serves)).grams { (row.grams, row.guess) = (old.grams, nil) }
            rows[at] = row
        } else {
            rows.append(row)
        }
        unknown.removeAll { $0 == line }
        (query, looking) = ("", ("", nil))
    }

    /// The app's own search comes after the cookbook, so typing never waits for a connection.
    private func searchOnline() async {
        found = []
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard typed.count >= 3 else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled, let operation = session.accountOperationLease(),
              let foods = try? await session.searchFoods(query: typed, operation: operation), !Task.isCancelled else { return }
        found = foods.filter { $0.providerProductID?.hasPrefix("fitr-kitchen:") != true && canWeigh($0) }
    }

    private func read(_ text: String) {
        guard let reading = finder?.read(text, serves: Double(serves)) else { return }
        if name.isEmpty, let title = reading.title { name = String(title.prefix(80)) }
        rows += reading.lines.compactMap { line in
            line.food.map { Row(food: $0, grams: line.grams, guess: line.isGuess ? line.text : nil, unsure: line.isUnsure ? line.text : nil) }
        }
        for line in reading.lines where line.food == nil && unknown.count < Self.most.lines {
            let text = String(line.text.prefix(Self.most.letters))
            if !unknown.contains(text) { unknown.append(text) }
        }
    }

    /// The lines somebody still has to look at. "Rice with furikake" was read as rice, so until a person says that this is right it may
    /// hold anything, like a line nobody found a food for.
    static func unclear(_ lines: [String]) -> [String]? {
        var seen: Set<String> = []
        let all = lines.map { String($0.prefix(most.letters)) }.filter { seen.insert($0).inserted }.prefix(most.lines)
        return all.isEmpty ? nil : Array(all)
    }

    private func save() {
        isSaving = true
        let next = MealPlan.Recipe(id: recipe.id, name: name.trimmingCharacters(in: .whitespaces), serves: Double(serves), meal: meal,
                                   foods: PlanPlate.joined(rows.filter { $0.grams > 0 }.map { .init($0.food, $0.grams) }),
                                   unknown: Self.unclear(rows.compactMap(\.unsure) + unknown))
        for food in added where next.foods.contains(where: { $0.food == food.id.lowercased() }) { session.keepPlanFood(food) }
        let (today, facts, book) = (session.data.accountDay(), table.facts, added.reduce(table.book) { $0.adding($1) })
        Task {
            if await desk.change(session, { MealPlanFlow.withRecipe($0, next, today: today, facts, book) }) { dismiss() }
            isSaving = false
        }
    }
}

/// Room for a recipe from a message, a book or a website.
private struct MealPlanPasteSheet: View {
    @State private var language = LanguageState.shared
    @State private var text = ""
    @FocusState private var isTyping: Bool
    let read: (String) -> Void

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        MealPlanPage(title: language.text("Paste a recipe"), hint: language.text("One food on each line, like \"200 g rice\". It is read on this phone."),
                     isUnsaved: !isEmpty) {
            TextEditor(text: $text)
                .font(APEXFont.body(17, cap: 34))
                .scrollContentBackground(.hidden)
                .focused($isTyping)
                .frame(minHeight: 220)
                .mealPlanGlass(padding: 12)
                .accessibilityLabel(language.text("Recipe"))
                .accessibilityIdentifier("meal-plan-recipe-text")
        } footer: {
            MealPlanFooter {
                Button(language.text("Read it")) { read(text) }
                    .buttonStyle(PlateButton(isWide: true))
                    .disabled(isEmpty)
            }
        }
        .onAppear { isTyping = true }
    }
}
