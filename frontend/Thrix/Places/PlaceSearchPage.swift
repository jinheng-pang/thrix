import SwiftUI

/// "Choose a place": a map, then your places and shops and markets near you, or for what's
/// typed. It's pushed from New haul or Edit haul, and hands the place it picks back.
struct PlaceSearchPage: View {
    let search: PlaceSearch
    let onPick: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var text = ""
    /// The search for what's typed, which typing again cancels.
    @State private var typing: Task<Void, Never>?
    /// "Not on the map?": a new one each time, so it starts fresh.
    @State private var customPin: CustomPin?
    @State private var isDroppingPin = false
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(spacing: 14) {
            header
            searchField
            // Until there's somewhere to show: you, one of your places or a search's results.
            if search.area != nil { PlaceMapStrip(search: search, onPick: pick) }
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        yourPlaces
                        if search.showsLocationOff { locationOff }
                        if let section = search.mapSection { mapSection(section) }
                        notOnTheMap
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 20)
                }
                .scrollDismissesKeyboard(.immediately)
                // A pin tapped on the map: its row comes into view.
                .onChange(of: search.selected) {
                    guard let selected = search.selected else { return }
                    withAnimation { scroller.scrollTo(selected, anchor: .center) }
                }
            }
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .toolbar(.hidden)
        .background(EdgeSwipeBack())
        .navigationDestination(isPresented: $isDroppingPin) {
            if let customPin { CustomPinPage(pin: customPin, onUse: pick) }
        }
        .task { await search.open() }
        .onDisappear { typing?.cancel() }
        .onChange(of: text) {
            typing?.cancel()
            typing = Task { await search.type(text) }
        }
        // Back from Settings, location may have been turned on or off.
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await search.refresh() } }
        }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Back")
            Spacer()
        }
        .overlay {
            Text("Choose a place").font(.title20).accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.muted)
                .accessibilityHidden(true)
            TextField(
                "Search places", text: $text,
                prompt: Text("Search shops and markets").foregroundStyle(Color.muted)
            )
            .font(.manrope(16, .medium))
            .focused($isTyping)
            .submitLabel(.search)
            .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Circle()
                        .fill(Color.line)
                        .frame(width: 22, height: 22)
                        .overlay {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 50)
        .background(.white, in: .capsule)
        .overlay { Capsule().strokeBorder(isTyping ? Color.ink : .line, lineWidth: 1.5) }
        .contentShape(.capsule)
        .onTapGesture { isTyping = true }
        .padding(.horizontal, 20)
    }

    // MARK: Sections

    @ViewBuilder
    private var yourPlaces: some View {
        let rows = search.yourRows
        if !rows.isEmpty {
            PlaceSectionView(title: "Your places") {
                PlaceRows(rows: rows, icon: .yours, selected: search.selected, onPick: pick)
            }
        }
    }

    private func mapSection(_ section: MapSection) -> some View {
        PlaceSectionView(title: section.title) {
            switch section.content {
            case .searching:
                HStack(spacing: 12) {
                    Circle().fill(Color.well).frame(width: 38, height: 38).overlay { ProgressView() }
                    Text("Searching…").font(.manrope(14, .medium)).foregroundStyle(Color.muted)
                    Spacer()
                }
                .frame(minHeight: 64)
                .accessibilityElement(children: .combine)
            case .message(let message):
                Text(message)
                    .font(.manrope(14, .medium))
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 20)
            case .rows(let rows):
                PlaceRows(rows: rows, icon: .map, selected: search.selected, onPick: pick)
            }
        }
    }

    private var locationOff: some View {
        HStack(spacing: 12) {
            Circle()
                .fill(Color.well)
                .frame(width: 38, height: 38)
                .overlay { Image(systemName: "location.slash").font(.system(size: 16, weight: .semibold)) }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Location is off").font(.label)
                Text("Turn it on to see places near you")
                    .font(.manrope(13, .medium))
                    .foregroundStyle(Color.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button("Settings") {
                if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            }
            .font(.manrope(14, .bold))
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(.white, in: .capsule)
            .overlay(Capsule().strokeBorder(Color.outline))
            .buttonStyle(.plain)
            .accessibilityHint("Opens Thrix's settings")
        }
        .padding(14)
        .background(.white, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.black.opacity(0.05)))
    }

    /// Always last. Opens New place, to drop a pin and name it.
    private var notOnTheMap: some View {
        Button {
            isTyping = false
            customPin = search.customPin()
            isDroppingPin = true
        } label: {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.line, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(width: 38, height: 38)
                    .overlay {
                        Image(systemName: "mappin")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(Color.pin)
                    }
                HaulLines(name: "Not on the map?", detail: "Drop a pin and name it")
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.muted)
            }
            .frame(minHeight: 64)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .placeCard()
    }

    private func pick(_ row: PlaceRow) {
        pick(search.pick(row))
    }

    /// Goes back to whatever opened place search, with the place picked.
    private func pick(_ place: Place) {
        typing?.cancel()
        onPick(place)
        dismiss()
    }
}

/// A section of place search: its title over a white card.
private struct PlaceSectionView<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.manrope(12, .bold))
                .kerning(0.96)
                .textCase(.uppercase)
                .foregroundStyle(Color.muted)
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            content
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .placeCard()
        }
    }
}

/// Places in a card, with a line between each. The one whose pin is tapped lights up.
private struct PlaceRows: View {
    enum Icon {
        /// A white pin on black, for your places.
        case yours
        /// A shop, for places on the map.
        case map
    }

    let rows: [PlaceRow]
    let icon: Icon
    let selected: PlaceRow.Target?
    let onPick: (PlaceRow) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                if index > 0 { Color.hairline.frame(height: 1) }
                let isSelected = row.id == selected
                Button { onPick(row) } label: {
                    HStack(spacing: 12) {
                        Circle()
                            .fill(iconFill(isSelected: isSelected))
                            .frame(width: 38, height: 38)
                            .overlay {
                                Image(systemName: icon == .yours ? "mappin" : "storefront")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(isSelected || icon == .yours ? .white : Color.ink)
                            }
                            .accessibilityHidden(true)
                        HaulLines(name: row.name, detail: row.detail)
                    }
                    .padding(.vertical, 8)
                    .frame(minHeight: 64)
                    // Lit edge to edge of the card.
                    .padding(.horizontal, 14)
                    .background(isSelected ? Color.paper : .clear)
                    .padding(.horizontal, -14)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .id(row.id)
            }
        }
    }

    /// Red when its pin is tapped, else black for your places and grey for the map's.
    private func iconFill(isSelected: Bool) -> Color {
        if isSelected { return .pin }
        return icon == .yours ? .ink : .well
    }
}

extension View {
    /// The white card place search and New haul put things in.
    fileprivate func placeCard() -> some View {
        background(.white)
            .clipShape(.rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.black.opacity(0.05)))
    }
}
