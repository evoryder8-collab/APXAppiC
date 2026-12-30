import SwiftUI

/// The photograph of a dish on its plate. A dish without one takes no place, because a drawn dinner would be a promise nobody keeps.
struct DishPhoto: View {
    @Environment(\.displayScale) private var scale
    @State private var picture: CGImage?
    /// The id of a dish of the cookbook.
    let dish: String
    let book: Cookbook
    let size: CGFloat

    var body: some View {
        if let name = book.dishes.first(where: { $0.id == dish })?.photo {
            ZStack {
                if let picture { Image(decorative: picture, scale: scale).resizable().transition(.opacity) }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true) // the name of the dish stands next to it
            .task(id: name) {
                let found = await PlatePhotos.shared.photo(name, pixels: Int(size * scale))
                withAnimation(APEXMotion.calm) { picture = found }
            }
        }
    }
}

#if DEBUG
#Preview {
    if let book = Cookbook.shared {
        HStack { ForEach(book.dishes.filter { $0.photo != nil }.prefix(3)) { DishPhoto(dish: $0.id, book: book, size: 110) } }
    }
}
#endif
