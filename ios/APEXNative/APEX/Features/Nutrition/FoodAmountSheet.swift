/*
 * Configure Amount: the native twin of the web composer's amount modal
 * (src/components/food/MealComposer.tsx). Quantity, serving type, live
 * portion preview and provenance, with the portion math ported 1:1 from
 * src/lib/food.ts so a gram is the same gram on both platforms.
 */
import SwiftUI
import UIKit

enum FoodUnitKind: String, CaseIterable, Hashable, Sendable {
    case grams = "g"
    case millilitres = "ml"
    case serving
    case piece
}

struct FoodPortionResult: Equatable {
    let equivalentAmount: Double
    let kcal: Double
    let proteinG: Double
    let carbsG: Double
    let fatG: Double
    /* Food is where most people get a third of their water, and the tracker
       already counts it once the entry is logged. Showing it here means the
       number stops appearing from nowhere afterwards. */
    let waterML: Double?
}

private struct FoodPortionMetric: Identifiable {
    let id: String
    let text: String
    let color: Color
}

enum FoodPortionMath {
    /* Parity: availableFoodUnits */
    static func availableUnits(_ food: Food) -> [FoodUnitKind] {
        let basis: FoodUnitKind = food.nutritionBasis == "per_100ml" ? .millilitres : .grams
        var units: [FoodUnitKind] = [basis]
        if let serving = food.servingGramsOrML, FoodQuantity.isUsableAmount(serving) { units.append(.serving) }
        if let piece = food.pieceGramsOrML, FoodQuantity.isUsableAmount(piece) { units.append(.piece) }
        return units
    }

    /* Parity: isFoodNutritionComplete */
    static func isComplete(_ food: Food) -> Bool {
        [food.kcal100, food.protein100, food.carbs100, food.fat100]
            .allSatisfy { value in
                guard let value else { return false }
                return FoodQuantity.isRepresentableTotal(value)
            }
    }

    /* Parity: equivalentAmount */
    static func equivalentAmount(_ food: Food, quantity: Double, unit: FoodUnitKind) -> Double? {
        guard FoodQuantity.isUsableAmount(quantity) else { return nil }
        switch unit {
        case .grams:
            return food.nutritionBasis == "per_100g" ? quantity : nil
        case .millilitres:
            return food.nutritionBasis == "per_100ml" ? quantity : nil
        case .serving:
            guard let serving = food.servingGramsOrML else { return nil }
            return FoodQuantity.isUsableAmount(quantity * serving) ? quantity * serving : nil
        case .piece:
            guard let piece = food.pieceGramsOrML else { return nil }
            return FoodQuantity.isUsableAmount(quantity * piece) ? quantity * piece : nil
        }
    }

    /* Parity: calculatePortion, including the web's rounding */
    static func portion(_ food: Food, quantity: Double, unit: FoodUnitKind) -> FoodPortionResult? {
        guard isComplete(food),
              let equivalent = equivalentAmount(food, quantity: quantity, unit: unit) else { return nil }
        let factor = equivalent / 100
        guard [food.kcal100, food.protein100, food.carbs100, food.fat100, food.waterML100]
            .compactMap({ $0 }).allSatisfy({ FoodQuantity.isRepresentableTotal($0 * factor) }) else { return nil }
        func round1(_ v: Double) -> Double { ((v * 10).rounded(.toNearestOrAwayFromZero)) / 10 }
        return FoodPortionResult(
            equivalentAmount: ((equivalent * 100).rounded(.toNearestOrAwayFromZero)) / 100,
            kcal: ((food.kcal100 ?? 0) * factor).rounded(.toNearestOrAwayFromZero),
            proteinG: round1((food.protein100 ?? 0) * factor),
            carbsG: round1((food.carbs100 ?? 0) * factor),
            fatG: round1((food.fat100 ?? 0) * factor),
            waterML: FoodHydration.portionWater(food.waterML100, equivalentAmount: equivalent)
                .map { ($0).rounded(.toNearestOrAwayFromZero) }
        )
    }

    /* Parity: beginFoodSelection defaults */
    /* Parity: beginFoodSelection. The amount confirmed in history wins over the
       preference row, so a food reopens at the grams it was last logged at even
       when preferences never reached this device. */
    static func defaultSelection(
        _ food: Food,
        preference: FoodPreference?,
        remembered: MealMemory.Selection? = nil
    ) -> (quantity: Double, unit: FoodUnitKind) {
        let units = availableUnits(food)
        if let remembered, FoodQuantity.isUsableAmount(remembered.quantity),
           let unit = FoodUnitKind(rawValue: remembered.unit), units.contains(unit) {
            return (remembered.quantity, unit)
        }
        if let amount = preference?.usualAmount, FoodQuantity.isUsableAmount(amount),
           let rawUnit = preference?.usualUnit,
           let unit = FoodUnitKind(rawValue: rawUnit), units.contains(unit) {
            return (amount, unit)
        }
        let providerID = food.providerProductID?.lowercased() ?? ""
        let wholeItemRestaurantReference = providerID == "fsvo-v5.3:10675"
            || providerID.hasPrefix("mcdonalds-ch:")
            || providerID.hasPrefix("burger-king-ch:")
            || providerID.hasPrefix("kfc-ch:")
            || providerID.hasPrefix("popeyes-ch:")
        // A label that was typed in per serving is eaten in servings.
        if wholeItemRestaurantReference || food.source == "private", food.servingUnit == "serving", units.contains(.serving) {
            return (food.servingAmount ?? 1, .serving)
        }
        return (100, units.first ?? .grams)
    }

    /// What + may log without asking: nil when the food's nutrition or its amount is not known, so the amount is opened.
    static func quickAddSelection(
        _ food: Food,
        preference: FoodPreference?,
        remembered: MealMemory.Selection?
    ) -> (quantity: Double, unit: FoodUnitKind)? {
        let start = defaultSelection(food, preference: preference, remembered: remembered)
        return portion(food, quantity: start.quantity, unit: start.unit) == nil ? nil : start
    }

    /// Why this amount cannot be logged.
    static func problem(_ food: Food) -> String {
        isComplete(food)
            ? "Enter a valid amount for this food."
            : "Nutrition is incomplete. Review it manually before logging."
    }

    static func unitLabel(
        _ food: Food,
        unit: FoodUnitKind,
        localizedName: String
    ) -> String {
        let equivalent: Double? = unit == .serving
            ? food.servingGramsOrML
            : unit == .piece ? food.pieceGramsOrML : nil
        guard let equivalent, FoodQuantity.isUsableAmount(equivalent) else { return localizedName }
        let amount = equivalent.rounded() == equivalent
            ? String(Int(equivalent))
            : String(format: "%.1f", equivalent)
        let basis = food.nutritionBasis == "per_100ml" ? "ml" : "g"
        return "\(localizedName) (\(amount) \(basis))"
    }

    static func provenanceLabel(_ food: Food) -> String {
        if let note = food.referenceNote { return note }
        if food.source == "private" { return "Your private food" }
        if food.source == "open_food_facts" {
            return "Check the package label."
        }
        if food.confidence == "provider_verified" {
            return "Verified label or nutrition-provider reference"
        }
        return "Curated reference profile. Product labels can vary."
    }
}

struct FoodAmountSheet: View {
    @Environment(AppSession.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var tileWidth: CGFloat = 82
    @State private var language = LanguageState.shared

    let food: Food
    let preference: FoodPreference?
    /// Last amount this food was confirmed at, read from logged history.
    var remembered: MealMemory.Selection?
    var onClose: () -> Void = {}
    /// One of the person's own foods after it was corrected here, or nil once it was deleted.
    var onEdited: (Food?) -> Void = { _ in }
    let onConfirm: (Double, String) -> Void

    @State private var quantity: Double = 100
    @State private var unit: FoodUnitKind = .grams
    @State private var quantityText = "100"
    @State private var showNutrientDetail = false
    @State private var editing: OwnFood?
    @FocusState private var quantityFocused: Bool

    private var region: FoodRegion { FoodRegion.resolved(session.data.settings) }
    private var units: [FoodUnitKind] { FoodPortionMath.availableUnits(food) }
    private var portion: FoodPortionResult? {
        FoodPortionMath.portion(food, quantity: quantity, unit: unit)
    }
    private var waterDisclosure: FoodHydration.Disclosure {
        FoodHydration.disclosure(for: food.waterBasis)
    }
    private var basisLabel: String { food.nutritionBasis == "per_100ml" ? "ml" : "g" }

    var body: some View {
        /* Card content: choosing an amount is a glance, not a screen. */
        VStack(alignment: .leading, spacing: 13) {
            header
            nutritionPanel
            amountControls
            portionPreview
            actions
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: begin)
        .onChange(of: units) { _, units in
            if !units.contains(unit) { begin() } // the corrected label no longer has this unit
        }
        .sheet(item: $editing) { draft in
            OwnFoodSheet(draft, onDone: onEdited)
                .environment(session)
                .apexTaskSheet()
        }
        .sheet(isPresented: $showNutrientDetail) {
            FoodNutrientDetailSheet(food: food)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func begin() {
        let start = FoodPortionMath.defaultSelection(food, preference: preference, remembered: remembered)
        quantity = start.quantity
        unit = start.unit
        quantityText = shownQuantity(start.quantity)
    }

    /// The accessibility sizes, where two things no longer fit beside each other.
    private var stacks: Bool { dynamicTypeSize.isAccessibilitySize }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: 8) {
                Text(language.text("CONFIGURE AMOUNT"))
                    .font(APEXFont.mono(stacks ? 9 : 10))
                    .tracking(1.8)
                    .foregroundStyle(APEXColor.amberDeep)
                Spacer(minLength: 0)
                Button { onClose() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .frame(width: 36, height: 36)
                        .background(.white.opacity(0.75), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Close"))
            }
            StackingRow(alignment: .top, spacing: 8) {
                Text(food.localizedName(language.language))
                    .font(APEXFont.display(20, cap: 30))
                    .foregroundStyle(APEXColor.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Button { showNutrientDetail = true } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(APEXColor.cyan)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(language.text("Detailed nutrition"))
                .accessibilityHint(language.text("Shows reported vitamins, minerals and nutrient details"))
                .accessibilityIdentifier("food-nutrient-info")
                if food.isOwn(of: session.profile?.userID) {
                    Button {
                        quantityFocused = false
                        editing = OwnFood(correcting: food, locale: language.language.locale)
                    } label: {
                        Label(language.text("Edit"), systemImage: "pencil")
                            .font(APEXFont.body(14, weight: .bold))
                            .foregroundStyle(APEXColor.amberDeep)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("own-food-edit")
                }
            }
                if let brand = food.brand, !brand.isEmpty {
                    Text(brand)
                        .font(APEXFont.body(13, weight: .semibold))
                        .foregroundStyle(APEXColor.secondaryInk)
                }
        }
    }

    private var nutritionPanel: some View {
        VStack(spacing: 12) {
            StackingRow(spacing: 8) {
                Text(language.format("NUTRITION PER 100 %@", basisLabel.uppercased()))
                    .font(APEXFont.mono(10))
                    .tracking(1.2)
                    .foregroundStyle(APEXColor.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(language.text(food.preparationState.replacingOccurrences(of: "_", with: " ")))
                    .font(APEXFont.mono(9))
                    .foregroundStyle(APEXColor.amberDeep)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(APEXColor.amber.opacity(0.12), in: Capsule())
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileWidth), spacing: 9)], spacing: 9) {
                macroTile(value: food.kcal100, label: "KCAL", suffix: "", identifier: "kcal")
                macroTile(value: food.protein100, label: "PROTEIN", suffix: "g", identifier: "protein")
                macroTile(value: food.carbs100, label: "CARBS", suffix: "g", identifier: "carbs")
                macroTile(value: food.fat100, label: "FAT", suffix: "g", identifier: "fat")
                if food.waterML100 != nil {
                    macroTile(
                        value: food.waterML100,
                        label: waterDisclosure.isEstimated ? "EST. WATER" : "WATER",
                        suffix: "ml",
                        prefix: waterDisclosure.prefix,
                        identifier: "water"
                    )
                }
            }
        }
        .padding(15)
        .background(.white.opacity(0.72), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func macroTile(
        value: Double?,
        label: String,
        suffix: String,
        prefix: String = "",
        identifier: String
    ) -> some View {
        let displayValue = value.map { "\(prefix)\(formatted($0))\(suffix)" } ?? language.text("N/A")
        return VStack(spacing: 3) {
            Text(displayValue)
                .font(APEXFont.mono(15, weight: .bold, cap: value == nil ? 18 : nil))
                .foregroundStyle(APEXColor.ink)
                .frame(maxWidth: .infinity)
            Text(language.text(label))
                .font(APEXFont.mono(8))
                .foregroundStyle(APEXColor.secondaryInk)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(.white.opacity(0.7), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.text(label))
        .accessibilityValue(displayValue)
        .accessibilityIdentifier("food-amount-macro-\(identifier)-value")
    }

    private var amountControls: some View {
        StackingRow(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                Text(language.text("QUANTITY"))
                    .font(APEXFont.mono(10))
                    .tracking(1.1)
                    .foregroundStyle(APEXColor.secondaryInk)
                HStack(spacing: 6) {
                    TextField(language.text("QUANTITY"), text: $quantityText, prompt: Text(verbatim: ""))
                        .keyboardType(.decimalPad)
                        .focused($quantityFocused)
                        .font(APEXFont.mono(18, weight: .bold))
                        .foregroundStyle(APEXColor.ink)
                        .onChange(of: quantityText) { _, value in
                            // The text is rounded for reading; only what is typed changes the amount.
                            guard value != shownQuantity(quantity) else { return }
                            quantity = max(0, Double(typed: value) ?? 0)
                        }
                        .accessibilityIdentifier("food-amount-quantity")
                        .padding(.leading, 14)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle()).onTapGesture { quantityFocused = true }
                    if quantityFocused {
                        HideKeyboardButton { quantityFocused = false }
                            .accessibilityIdentifier("food-amount-keyboard-done")
                    }
                }
                .padding(.trailing, quantityFocused ? 6 : 14)
                .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 7) {
                Text(language.text("SERVING TYPE"))
                    .font(APEXFont.mono(10))
                    .tracking(1.1)
                    .foregroundStyle(APEXColor.secondaryInk)
                Menu {
                    ForEach(units, id: \.self) { option in
                        Button {
                            unit = option
                            let next: Double = (option == .grams || option == .millilitres) ? 100 : 1
                            quantity = next
                            quantityText = shownQuantity(next)
                        } label: {
                            Text(unitLabel(option))
                        }
                    }
                } label: {
                    HStack {
                        Text(unitLabel(unit))
                            .font(APEXFont.body(16, weight: .bold))
                            .foregroundStyle(APEXColor.ink)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(APEXColor.secondaryInk)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .frame(minHeight: 46)
                    .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .accessibilityIdentifier("food-amount-unit")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func unitLabel(_ option: FoodUnitKind) -> String {
        language.decimal(FoodPortionMath.unitLabel(
            food,
            unit: option,
            localizedName: language.text(option.rawValue)
        ))
        .replacingOccurrences(of: #"(\d) "#, with: "$1\u{00A0}", options: .regularExpression)
    }

    private var portionPreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            let metrics = portionMetrics
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    ForEach(metrics) { metric in
                        portionMetric(metric)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                    ForEach(Array(stride(from: 0, to: metrics.count, by: 3)), id: \.self) { start in
                        GridRow {
                            ForEach(start ..< min(start + 3, metrics.count), id: \.self) { index in
                                portionMetric(metrics[index])
                            }
                        }
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(metrics) { metric in
                        portionMetric(metric)
                    }
                }
            }
            .font(APEXFont.mono(12, weight: .bold))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("food-amount-preview-metrics")

            if portion == nil && !quantityText.isEmpty {
                Text(language.text(FoodPortionMath.problem(food)))
                    .font(APEXFont.body(12, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(language.text(FoodPortionMath.provenanceLabel(food)))
                .font(APEXFont.body(11, weight: .medium))
                .foregroundStyle(APEXColor.secondaryInk)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(APEXColor.amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("food-amount-preview")
    }

    private func metricText(_ value: Double?, unit: String) -> String {
        value.map { formatted($0) + unit } ?? language.text("N/A")
    }

    private var portionMetrics: [FoodPortionMetric] {
        var metrics = [
            FoodPortionMetric(
                id: "kcal",
                text: metricText(portion?.kcal, unit: " kcal"),
                color: APEXColor.ink
            )
        ]
        /* EU labelling leads with kilojoules, so European users see the
           figure their packets show alongside the one they track. */
        if region.presentation.showsKilojoules, let portion {
            metrics.append(FoodPortionMetric(
                id: "kilojoules",
                text: "\(FoodRegion.kilojoules(portion.kcal)) kJ",
                color: APEXColor.secondaryInk
            ))
        }
        metrics.append(contentsOf: [
            FoodPortionMetric(
                id: "protein",
                text: language.format("P %@", metricText(portion?.proteinG, unit: "g")),
                color: APEXColor.ink
            ),
            FoodPortionMetric(
                id: "carbs",
                text: language.format("C %@", metricText(portion?.carbsG, unit: "g")),
                color: APEXColor.ink
            ),
            FoodPortionMetric(
                id: "fat",
                text: language.format("F %@", metricText(portion?.fatG, unit: "g")),
                color: APEXColor.ink
            )
        ])
        if let water = portion?.waterML, water > 0 {
            metrics.append(FoodPortionMetric(
                id: "water",
                text: "\(language.text("Water")) \(waterDisclosure.prefix)\(formatted(water))ml",
                color: APEXColor.cyan
            ))
        }
        return metrics
    }

    private func portionMetric(_ metric: FoodPortionMetric) -> some View {
        Text(metric.text)
            .foregroundStyle(metric.color)
    }

    private var actions: some View {
        let add = portion.map { language.format("Add food · %d kcal", Int($0.kcal)) } ?? language.text("Add food")
        return StackingRow(spacing: 10) {
            Button(language.text("Cancel")) { onClose() }
                .font(APEXFont.body(13, weight: .bold))
                .foregroundStyle(APEXColor.secondaryInk)
                .padding(.horizontal, 22)
                .frame(maxWidth: stacks ? .infinity : nil, minHeight: 46)
                .background(.white.opacity(0.85), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .buttonStyle(.plain)

            Button {
                guard let portion else { return }
                onConfirm(quantity, unit.rawValue)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                _ = portion
                onClose()
            } label: {
                Text(add.replacingOccurrences(of: " kcal", with: "\u{00A0}kcal"))
                    .font(APEXFont.body(17, weight: .bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .frame(minHeight: 46)
                    .background(APEXColor.amber.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(portion == nil)
            .opacity(portion == nil ? 0.45 : 1)
            .accessibilityLabel(add)
            .accessibilityIdentifier("food-amount-confirm")
        }
    }

    private func shownQuantity(_ value: Double) -> String {
        language.decimal(FoodQuantity.formatQuantity(value))
    }

    private func formatted(_ value: Double) -> String {
        language.decimal(FoodQuantity.formatAmount(value))
    }
}

struct FoodNutrientDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var language = LanguageState.shared

    let food: Food

    private var observations: [NutrientEvidenceObservation] {
        FoodNutrientEvidence.observations(for: food)
    }

    private var factSections: [NutritionFactDisplaySection] {
        FoodNutrientEvidence.nutritionFactSections(observations)
    }

    private var basisLabel: String {
        let unit = food.nutritionBasis == "per_100ml" ? "ml" : "g"
        let basis = language.format("Per 100 %@", unit)
        let rawPreparation = food.preparationState.lowercased()
        let preparation = rawPreparation.replacingOccurrences(of: "_", with: " ")
        guard !preparation.isEmpty,
              !["unknown", "unspecified", "not_specified"].contains(rawPreparation)
        else { return basis }
        return "\(basis) · \(language.text(preparation))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(food.localizedName(language.language))
                            .font(APEXFont.display(27, cap: 32))
                            .foregroundStyle(APEXColor.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(basisLabel)
                            .font(APEXFont.body(13, weight: .semibold))
                            .foregroundStyle(APEXColor.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if factSections.isEmpty {
                        detailNotice(
                            icon: "doc.text.magnifyingglass",
                            title: language.text("No detailed nutrient evidence"),
                            body: language.text("The available label does not report vitamins, minerals or additional nutrient values.")
                        )
                    } else {
                        ForEach(factSections, id: \.kind) { section in
                            VStack(alignment: .leading, spacing: 10) {
                                Label(language.text(sectionTitle(section.kind)), systemImage: sectionIcon(section.kind))
                                    .font(APEXFont.body(16, weight: .bold, cap: 42))
                                    .foregroundStyle(sectionColor(section.kind))
                                VStack(spacing: 0) {
                                    ForEach(section.rows, id: \.self) { row in
                                        nutrientRow(row)
                                        if row != section.rows.last { Divider().opacity(0.45) }
                                    }
                                }
                                .padding(.horizontal, 15)
                                .background(.white.opacity(0.76), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            }
                        }
                    }
                }
                .padding(20)
                .padding(.bottom, 12)
            }
            .background(APEXColor.canvas.ignoresSafeArea())
            .navigationTitle(language.text("Detailed nutrition"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(language.text("Done")) { dismiss() }
                        .font(APEXFont.body(15, weight: .bold))
                }
            }
        }
    }

    private func nutrientRow(_ row: NutritionFactDisplayRow) -> some View {
        StackingRow(alignment: .firstTextBaseline, spacing: 14, from: .xxxLarge) {
            Text(language.text(row.label))
                .font(APEXFont.body(14, weight: row.depth == 0 ? .bold : .semibold, cap: 29))
                .foregroundStyle(row.depth == 0 ? APEXColor.ink : APEXColor.secondaryInk)
                .padding(.leading, row.depth == 0 ? 0 : 20)
                .fixedSize(horizontal: false, vertical: true)
            if textSize < .xxxLarge { Spacer(minLength: 8) }
            Text(valueLabel(row.observation))
                .font(APEXFont.mono(13, cap: 35))
                .foregroundStyle(APEXColor.ink)
                .multilineTextAlignment(.trailing)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    private func valueLabel(_ row: NutrientEvidenceObservation) -> String {
        guard let value = row.valuePer100 else {
            return language.text(statusLabel(row.observationStatus))
        }
        let formatted: String
        if value == value.rounded() || value >= 100 {
            formatted = String(format: "%.0f", value)
        } else if value >= 10 {
            formatted = String(format: "%.1f", value)
        } else {
            formatted = String(format: "%.2f", value)
                .replacingOccurrences(of: #"0+$"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\.$"#, with: "", options: .regularExpression)
        }
        return "\(language.decimal(formatted)) \(row.unit)"
    }

    private func statusLabel(_ status: NutrientObservationStatus) -> String {
        switch status {
        case .measured: "Measured"
        case .calculated: "Calculated by source"
        case .estimated: "Estimated"
        case .reported: "Reported on source label"
        case .trace: "Trace"
        case .belowDetection: "Below detection"
        case .notMeasured: "Not measured"
        case .missing: "Not available"
        }
    }

    private func sectionTitle(_ section: NutritionFactSectionKind) -> String {
        switch section {
        case .facts: "Nutrition facts"
        case .vitamins: "Vitamins"
        case .minerals: "Minerals"
        }
    }

    private func sectionIcon(_ section: NutritionFactSectionKind) -> String {
        switch section {
        case .facts: "chart.bar.doc.horizontal"
        case .vitamins: "sparkles"
        case .minerals: "hexagon.fill"
        }
    }

    private func sectionColor(_ section: NutritionFactSectionKind) -> Color {
        switch section {
        case .facts: APEXColor.amberDeep
        case .vitamins: APEXColor.violet
        case .minerals: APEXColor.cyan
        }
    }

    private func detailNotice(icon: String, title: String, body: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(APEXColor.cyan)
                .frame(width: 34, height: 34)
                .background(APEXColor.cyan.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(APEXFont.body(14, weight: .bold, cap: 36))
                Text(body)
                    .font(APEXFont.body(12, weight: .medium))
                    .foregroundStyle(APEXColor.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(15)
        .background(.white.opacity(0.64), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}
