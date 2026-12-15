import SwiftUI

/// Where a haul is from and its date, as New haul and Edit haul have them. It opens place
/// search, so it has to be in a navigation stack.
struct HaulFields<PlaceNote: View>: View {
    /// The place picked. The haul takes its name, and anything typed is ignored.
    @Binding var place: Place?
    /// Kept while a place is picked, so it comes back if the place is taken off.
    @Binding var name: String
    @Binding var date: HaulDate
    /// Your places, most recently used first, for place search.
    let places: [YourPlace]
    let today: HaulDate
    let isTyping: FocusState<Bool>.Binding
    /// Under the name field, if it needs saying.
    var nameNote: String?
    /// Under the place picked.
    @ViewBuilder let placeNote: PlaceNote

    @State private var isPickingDate = false
    @State private var search: PlaceSearch?
    @State private var isSearching = false

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            whereFields
            dateField
        }
        .navigationDestination(isPresented: $isSearching) {
            if let search {
                PlaceSearchPage(search: search) { place = $0 }
            }
        }
        .sheet(isPresented: $isPickingDate) { HaulDateSheet(date: $date, today: today) }
    }

    // MARK: Where

    /// A place, or a name if there's no place.
    private var whereFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldHeading("Where")
            if let place {
                pickedPlace(place)
                placeNote
                    .font(.manrope(13, .regular))
                    .foregroundStyle(Color.muted)
            } else {
                Button(action: choosePlace) {
                    PickCard(systemImage: "mappin", isDashed: true) {
                        HaulLines(name: "Choose a place", detail: "A shop, market or op shop")
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Choose a place")
                .accessibilityHint("A shop, market or op shop")
                orLine.padding(.vertical, 4)
                nameField
                if let nameNote {
                    Text(nameNote)
                        .font(.manrope(13, .regular))
                        .foregroundStyle(Color.muted)
                }
            }
        }
    }

    /// The place picked, which opens place search again to pick another, and ✕ to take it off.
    private func pickedPlace(_ place: Place) -> some View {
        HStack(spacing: 12) {
            Button(action: choosePlace) {
                HStack(spacing: 12) {
                    Circle()
                        .fill(Color.well)
                        .frame(width: 34, height: 34)
                        .overlay { Image(systemName: "mappin").font(.system(size: 15, weight: .semibold)) }
                    HaulLines(name: place.name, detail: place.area)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Place: \(place.name)")
            .accessibilityHint("Changes the place")
            Button {
                self.place = nil
            } label: {
                Circle()
                    .fill(Color.well)
                    .frame(width: 28, height: 28)
                    .overlay { Image(systemName: "xmark").font(.system(size: 11, weight: .heavy)) }
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .padding(.vertical, -8)
            .accessibilityLabel("Remove place")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 10)
        .frame(minHeight: 58)
        .background(.white, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.black.opacity(0.05)) }
    }

    private var orLine: some View {
        HStack(spacing: 12) {
            Color.off.frame(height: 1)
            Text("or").font(.manrope(13, .semibold)).foregroundStyle(Color.muted)
            Color.off.frame(height: 1)
        }
        .accessibilityHidden(true)
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                FieldHeading("Name")
                Spacer()
                Text("If there's no place").font(.manrope(12, .medium)).foregroundStyle(Color.muted)
            }
            TextField(
                "Name", text: $name,
                prompt: Text("e.g. Vinted, Gift from Mum").foregroundStyle(Color.muted)
            )
            .font(.body15)
            .focused(isTyping)
            .submitLabel(.done)
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .background(.white, in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(isTyping.wrappedValue ? Color.ink : .line, lineWidth: 1.5)
            }
            .contentShape(.rect)
            .onTapGesture { isTyping.wrappedValue = true }
            // Not as they change: the box would keep showing what was cut.
            .onChange(of: name) { old, new in
                let cut = HaulName.cut(new, was: old)
                if cut != new { name = cut }
            }
        }
    }

    private func choosePlace() {
        isTyping.wrappedValue = false
        search = PlaceSearch(places: places, location: .live, mapSearch: .live)
        isSearching = true
    }

    // MARK: When

    private var dateField: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldHeading("Haul date")
            Button {
                isTyping.wrappedValue = false
                isPickingDate = true
            } label: {
                PickCard(systemImage: "calendar") {
                    HaulLines(name: date.label(today: today), detail: date.detail(today: today))
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Haul date: \(date.label(today: today))")
            .accessibilityHint("Changes the date")
        }
    }
}
