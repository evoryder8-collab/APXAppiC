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
    @State private var isScanning = false
    let name: String
    let standIns: [String]
    let book: Cookbook
    let say: PlateSay
    let take: (Found) -> Void

    private var asked: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        PlatePage(title: name, kicker: language.text("I don’t have this")) {
            finder
            if asked.count >= 2 {
                if let found, !found.isEmpty {
                    results(found)
                } else {
                    Text(language.text(found == nil ? "Searching" : "Nothing found. Try a shorter word."))
                        .font(APEXFont.body(15, weight: .medium, cap: 32)).foregroundStyle(PlateColor.soft).padding(.top, 16)
                }
            } else if !standIns.isEmpty {
                PlateHeading(text: "Does the same job")
                ForEach(standIns, id: \.self) { key in
                    if let food = book.foods[key] {
                        row(say.words.foods[key] ?? key, say.label(kcal: food.kcal, protein: food.protein)) { take(.food(key)) }
                            .accessibilityIdentifier("ingredients-instead-\(key)")
                    }
                }
            }
        } footer: {
            Button(language.text("Leave it out")) { take(.nothing) }
                .buttonStyle(PlateButton(isMain: false, isWide: true))
                .accessibilityIdentifier("ingredients-leave-out")
        }
        .task(id: asked) { await search() }
        .fullScreenCover(isPresented: $isScanning) {
            BarcodeScannerView(date: .now) { food, _, _ in
                isScanning = false
                take(food)
            }
        }
    }

    private var finder: some View {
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
            Button { isScanning = true } label: {
                Image(systemName: "barcode.viewfinder").font(.system(size: 21, weight: .semibold)).foregroundStyle(PlateColor.text).frame(width: 52, height: 52)
                    .background(.white.opacity(0.09), in: Circle())
                    .overlay { PlateEdge(shape: Circle(), top: 0.34) }
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(language.text("Scan barcode"))
        }
    }

    private func results(_ foods: [Food]) -> some View {
        VStack(spacing: 0) {
            ForEach(foods) { food in
                row([food.localizedName(language.language), food.brand].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: ", "),
                    say.label(kcal: food.kcal100 ?? 0, protein: food.protein100 ?? 0)) { take(food) }
            }
        }
        .padding(.top, 8)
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

    /// The food joins the ones this device knows, as a starred one does, so it can be logged by its own label.
    private func take(_ food: Food) {
        guard let label = PlanPlate.OtherFood(food) else { return }
        if !session.data.foods.contains(where: { $0.id.lowercased() == food.id.lowercased() }) { session.data.foods.append(food) }
        take(.label(food, label))
    }

    private func search() async {
        found = nil
        guard asked.count >= 2, let operation = session.accountOperationLease() else { return }
        do {
            try await Task.sleep(for: .milliseconds(420))
            let rows = try await session.searchFoods(query: asked, operation: operation)
            try Task.checkCancellation()
            // Only a food with a whole label can be weighed.
            found = Array(rows.filter { PlanPlate.OtherFood($0) != nil }.prefix(12))
        } catch {
            if !Task.isCancelled { found = [] }
        }
    }
}
