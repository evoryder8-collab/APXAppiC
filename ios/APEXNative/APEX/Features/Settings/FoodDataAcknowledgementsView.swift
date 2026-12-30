import SwiftUI

struct FoodDataAcknowledgementsView: View {
    static let sourceURL = URL(string: "https://doi.org/10.11583/DTU.32312844")!
    static let licenceURL = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
    static let disclaimerURL = URL(string: "https://fcdb.fooddata.dk/disclaimer")!

    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Label(language.text("Food data acknowledgements"), systemImage: "checkmark.seal.fill")
                        .font(APEXFont.display(29, cap: 30))
                        .foregroundStyle(APEXColor.ink)

                    Text(language.text("See where FITR MAX food data comes from and how it is adapted."))
                        .font(APEXFont.body(14))
                        .foregroundStyle(APEXColor.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)

                    GlassCard(radius: 25, padding: 18) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(language.text("FITR MAX uses adapted data from:"))
                                .font(APEXFont.body(16, weight: .bold))

                            Text(language.text("Marija Langwagen, Jette Jakobsen and Anders Poulsen: The Danish Food Composition Database, version 6.1, May 2026, National Food Institute, Technical University of Denmark."))
                                .font(APEXFont.body(13, cap: 32))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)

                            Divider()

                            acknowledgementLink(
                                Text(language.text("Source dataset")),
                                systemImage: "doc.text",
                                destination: Self.sourceURL,
                                identifier: "food-data-source-link"
                            )
                            acknowledgementLink(
                                Text(verbatim: "CC BY 4.0"),
                                systemImage: "person.crop.circle.badge.checkmark",
                                destination: Self.licenceURL,
                                identifier: "food-data-licence-link"
                            )
                            acknowledgementLink(
                                Text(language.text("DTU disclaimer")),
                                systemImage: "shield.lefthalf.filled",
                                destination: Self.disclaimerURL,
                                identifier: "food-data-disclaimer-link"
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GlassCard(radius: 25, padding: 18) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(language.text("FITR MAX extracted, normalized and mapped selected source records to reviewed FITR MAX food entries. These changes are by FITR MAX; DTU does not endorse FITR MAX."))
                                .font(APEXFont.body(13, weight: .medium, cap: 29))
                                .fixedSize(horizontal: false, vertical: true)

                            Text(language.text("DTU does not guarantee that the database is error-free or suitable for a particular purpose. Check the current package label when exact product values matter."))
                                .font(APEXFont.body(12))
                                .foregroundStyle(APEXColor.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(22)
            }
            .background(AuroraField(animated: false).ignoresSafeArea())
            .navigationTitle(language.text("Food data acknowledgements"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(language.text("Done"), action: dismiss.callAsFunction)
                        .font(APEXFont.body(15, weight: .bold))
                }
            }
        }
    }

    private func acknowledgementLink(
        _ title: Text,
        systemImage: String,
        destination: URL,
        identifier: String
    ) -> some View {
        Link(destination: destination) {
            Label {
                title.font(APEXFont.body(14, weight: .bold, cap: 27))
            } icon: {
                Image(systemName: systemImage)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityIdentifier(identifier)
    }
}

/// The tables behind the foods of the meal plan, in the words of the website.
struct MealPlanSourcesView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var language = LanguageState.shared

    /// The credits as their institutions ask for them, so they stay in their own language.
    static let credits: [AttributedString] = {
        struct Source: Decodable { let credit: String }
        let file = Bundle.main.url(forResource: "sources", withExtension: "json", subdirectory: "cookbook")
        let sources = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Source].self, from: $0) } ?? []
        return sources.map {
            var credit = AttributedString($0.credit)
            credit.languageIdentifier = "en"
            return credit
        }
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(language.text("Where the numbers come from"))
                        .font(APEXFont.display(29, cap: 40))
                        .foregroundStyle(APEXColor.ink)
                        .accessibilityAddTraits(.isHeader)
                    GlassCard(radius: 25, padding: 18) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(language.text("The foods of the meal plan"))
                                .font(APEXFont.body(16, weight: .bold))
                            Text(language.text("The values come from these tables. FITR MAX rounded them and took the fibre out of the carbohydrate where a table counts it in. None of these institutions endorses FITR MAX."))
                                .font(APEXFont.body(15, weight: .medium, cap: 32))
                            Divider()
                            ForEach(Self.credits, id: \.self) { credit in
                                Text(credit)
                                    .font(APEXFont.body(13, cap: 30))
                                    .foregroundStyle(APEXColor.secondaryInk)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(22)
            }
            .background(AuroraField(animated: false).ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(language.text("Done"), action: dismiss.callAsFunction)
                        .font(APEXFont.body(15, weight: .bold))
                }
            }
        }
        .accessibilityIdentifier("meal-plan-sources")
    }
}

/// The way there from the settings of the meal plan.
struct MealPlanSourcesRow: View {
    @State private var isOpen = false

    var body: some View {
        MealPlanRow(symbol: "checkmark.seal", title: LanguageState.shared.text("Where the numbers come from")) { isOpen = true }
            .accessibilityIdentifier("meal-plan-sources-row")
            .sheet(isPresented: $isOpen) { MealPlanSourcesView() }
    }
}
