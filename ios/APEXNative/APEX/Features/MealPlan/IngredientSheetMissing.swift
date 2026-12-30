import SwiftUI

/// "I don't have this": five foods that do the same work, anything the app can find or scan, or nothing at all. The one place of the
/// plate that asks the app itself, because search and scan are the ones the food log has.
struct IngredientMissing: View {
    enum Found {
        case nothing
        case food(String)
        case label(Food, PlanPlate.OtherFood)
    }

    @Environment(AppSession.self) private var session
    @State private var language = LanguageState.shared
    @State private var query = ""
    @State private var found: [Food]?
    @State private var finder: MealPlanFoodFinder?
    @State private var isScanning = false
    /// The scanned label has too little on it.
    @State private var isIncomplete = false
    let name: String
    let standIns: [String]
    let table: PlanTable
    let say: PlateSay
    let take: (Found) -> Void

    private var asked: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let isAsked = asked.count >= 2, own = isAsked ? (finder?.search(asked) ?? []).filter { table.mayHold($0) } : []
        PlatePage(title: name, kicker: language.text("I don’t have this")) {
            field
            if isIncomplete { note("This label is not complete, so the plan cannot weigh it.") }
            if isAsked {
                VStack(spacing: 0) {
                    known(own)
                    ForEach(found ?? []) { food in
                        row([food.localizedName(language.language), food.brand].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "),
                            say.label(kcal: food.kcal100 ?? 0, protein: food.protein100 ?? 0)) { take(food) }
                    }
                }
                .padding(.top, 8)
                if own.isEmpty, found?.isEmpty != false { note(found == nil ? "Searching" : "Nothing found. Try a shorter word.") }
            } else if !standIns.isEmpty {
                PlateHeading(text: "Does the same job")
                known(standIns)
            }
        } footer: {
            Button(language.text("Leave it out")) { take(.nothing) }
                .buttonStyle(PlateButton(isMain: false, isWide: true))
                .accessibilityIdentifier("ingredients-leave-out")
        }
        .task {
            let (book, words) = (table.book, say.words)
            finder = await Task.detached { MealPlanFoodFinder(book, words) }.value
        }
        .task(id: asked) { await search() }
        .onChange(of: asked) { isIncomplete = false }
        .fullScreenCover(isPresented: $isScanning) {
            BarcodeScannerView(date: .now) { food, _, _ in
                isScanning = false
                take(food)
            }
        }
    }

    private var field: some View {
        HStack(spacing: 9) {
            TextField(language.text("Search another food"), text: $query, prompt: Text(language.text("Search another food")).foregroundStyle(PlateColor.soft))
                .font(APEXFont.body(17, weight: .medium, cap: 30))
                .submitLabel(.search)
                .autocorrectionDisabled()
                .padding(.horizontal, 18)
                .frame(minHeight: 52)
                .background(.white.opacity(0.09), in: Capsule())
                .overlay { PlateEdge(shape: Capsule(), top: 0.34) }
                .tapFocusesField()
                .accessibilityIdentifier("ingredients-search")
            Button { (isScanning, isIncomplete) = (true, false) } label: {
                Image(systemName: "barcode.viewfinder").font(.system(size: 21, weight: .semibold)).foregroundStyle(PlateColor.text).frame(width: 52, height: 52)
                    .background(.white.opacity(0.09), in: Circle())
                    .overlay { PlateEdge(shape: Circle(), top: 0.34) }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("Scan barcode"))
        }
    }

    /// Foods of the cookbook. One of these stays in the plan.
    private func known(_ keys: [String]) -> some View {
        ForEach(keys, id: \.self) { key in
            if let food = table.book.foods[key] {
                row(say.words.foods[key] ?? key, say.label(kcal: food.kcal, protein: food.protein)) { take(.food(key)) }
                    .accessibilityIdentifier("ingredients-instead-\(key)")
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(language.text(text)).font(APEXFont.body(15, weight: .medium, cap: 32)).foregroundStyle(PlateColor.soft)
            .fixedSize(horizontal: false, vertical: true).padding(.top, 16)
    }

    private func row(_ title: String, _ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(APEXFont.body(17, weight: .semibold, cap: 34)).foregroundStyle(PlateColor.text)
                Text(text).font(APEXFont.body(14, weight: .medium, cap: 30)).foregroundStyle(PlateColor.soft)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .padding(.vertical, 9)
            .overlay(alignment: .bottom) { Rectangle().fill(PlateColor.line).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The food joins the ones this phone keeps, so it can be logged by its own label, also after the app has loaded its foods again.
    private func take(_ food: Food) {
        guard let label = PlanPlate.OtherFood(food) else { return isIncomplete = true }
        session.keepPlanFood(food)
        take(.label(food, label))
    }

    private func search() async {
        found = nil
        guard asked.count >= 2, let operation = session.accountOperationLease() else { return }
        do {
            try await Task.sleep(for: .milliseconds(420))
            let rows = try await session.searchFoods(query: asked, operation: operation)
            try Task.checkCancellation()
            // Only a food with a whole label can be weighed. The cookbook's own rows stand above already, by their better names.
            found = Array(rows.filter { PlanPlate.OtherFood($0) != nil && $0.providerProductID?.hasPrefix("fitr-kitchen:") != true }.prefix(12))
        } catch {
            if !Task.isCancelled { found = [] }
        }
    }
}
