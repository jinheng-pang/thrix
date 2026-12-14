import SwiftUI

/// Where a new haul gets its place or name, and its date. It opens over another page, and
/// hands the haul back to it: it's only saved with the batch that goes into it.
struct NewHaulPage: View {
    /// Your places, most recently used first, for place search.
    let places: [YourPlace]
    let onCreate: (_ origin: Haul.Origin, _ date: HaulDate) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The place picked. The haul takes its name, and anything typed is ignored.
    @State private var place: Place?
    /// Kept while a place is picked, so it comes back if the place is taken off.
    @State private var name = ""
    @State private var date = HaulDate(.now)
    @State private var isPickingDate = false
    @State private var search: PlaceSearch?
    @State private var isSearching = false
    @FocusState private var isTyping: Bool
    private let today = HaulDate(.now)

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        whereFields
                        dateField
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { footer }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .toolbar(.hidden)
            .navigationDestination(isPresented: $isSearching) {
                if let search {
                    PlaceSearchPage(search: search) { place = $0 }
                }
            }
        }
        .sheet(isPresented: $isPickingDate) { HaulDateSheet(date: $date, today: today) }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Close")
            Spacer()
        }
        .overlay {
            Text("New haul").font(.title20).accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: Where

    /// A place, or a name if there's no place.
    private var whereFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldHeading("Where")
            if let place {
                pickedPlace(place)
                Text("The haul takes the place's name.")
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
            .focused($isTyping)
            .submitLabel(.done)
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .background(.white, in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(isTyping ? Color.ink : .line, lineWidth: 1.5)
            }
            .contentShape(.rect)
            .onTapGesture { isTyping = true }
            // Not as they change: the box would keep showing what was cut.
            .onChange(of: name) { old, new in
                let cut = HaulName.cut(new, was: old)
                if cut != new { name = cut }
            }
        }
    }

    private func choosePlace() {
        isTyping = false
        search = PlaceSearch(places: places, location: .live, mapSearch: .live)
        isSearching = true
    }

    // MARK: When

    private var dateField: some View {
        VStack(alignment: .leading, spacing: 10) {
            FieldHeading("Haul date")
            Button {
                isTyping = false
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

    /// Where the haul is from: the place if one's picked, else the name typed.
    private var origin: Haul.Origin? {
        if let place { return .place(place) }
        return HaulName.toSave(name).map { .named($0) }
    }

    private var footer: some View {
        Button("Create haul") {
            guard let origin else { return }
            onCreate(origin, date)
            dismiss()
        }
        .buttonStyle(MainButtonStyle())
        .disabled(origin == nil)
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Color.paper)
    }
}

/// Picks the day a haul was got: today, yesterday, or any day before from the calendar.
struct HaulDateSheet: View {
    @Binding var date: HaulDate
    let today: HaulDate

    @Environment(\.dismiss) private var dismiss
    @State private var month: HaulMonth
    @State private var height: CGFloat = 560

    init(date: Binding<HaulDate>, today: HaulDate) {
        _date = date
        self.today = today
        _month = State(initialValue: HaulMonth(containing: date.wrappedValue))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                Text("Haul date").font(.title20).accessibilityAddTraits(.isHeader)
                Text("The day you got them")
                    .font(.small)
                    .foregroundStyle(Color.muted)
                    .padding(.top, 4)
                HStack(spacing: 8) {
                    chip("Today", today)
                    chip("Yesterday", today.adding(days: -1))
                    Spacer()
                }
                .padding(.top, 16)
                monthHeader.padding(.top, 12)
                calendar.padding(.top, 4)
                Button("Done") { dismiss() }
                    .buttonStyle(MainButtonStyle())
                    .padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            .padding(.bottom, 12)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .sheetStyle(height: height)
    }

    private func chip(_ title: String, _ day: HaulDate) -> some View {
        let isOn = date == day
        return Button(title) { pick(day) }
            .font(.manrope(14, .semibold))
            .padding(.horizontal, 16)
            .frame(height: 38)
            .foregroundStyle(isOn ? .white : Color.ink)
            .background(isOn ? Color.ink : .white, in: .capsule)
            .overlay(Capsule().strokeBorder(isOn ? Color.ink : .line, lineWidth: 1.5))
            .buttonStyle(.plain)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var monthHeader: some View {
        let next = month.next(today: today)
        return HStack {
            Button { month = month.previous } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(month.previous.title)
            Spacer()
            Text(month.title).font(.manrope(16, .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button { if let next { month = next } } label: { Image(systemName: "chevron.right") }
                .disabled(next == nil)
                .accessibilityLabel(next?.title ?? "Next month")
        }
        .font(.system(size: 17, weight: .semibold))
        .buttonStyle(MonthArrowStyle())
        .frame(height: 44)
    }

    private var calendar: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return LazyVGrid(columns: columns, spacing: 4) {
            ForEach(Array(["M", "T", "W", "T", "F", "S", "S"].enumerated()), id: \.offset) { _, letter in
                Text(letter)
                    .font(.manrope(12, .bold))
                    .foregroundStyle(Color.muted)
                    .accessibilityHidden(true)
            }
            ForEach(Array(month.days.enumerated()), id: \.offset) { _, day in
                if let day { dayButton(day) } else { Color.clear.frame(height: 44) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func dayButton(_ day: HaulDate) -> some View {
        let isOn = day == date
        let canPick = day.canBePicked(today: today)
        return Button { pick(day) } label: {
            Text("\(day.day)")
                .font(.manrope(16, .semibold))
                .frame(width: 44, height: 44)
                .foregroundStyle(isOn ? .white : canPick ? Color.ink : .unavailable)
                .background(isOn ? Color.ink : .clear, in: .circle)
                .overlay { if day == today, !isOn { Circle().strokeBorder(Color.ink, lineWidth: 1.5) } }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .disabled(!canPick)
        .accessibilityLabel(day.formatted(withYear: true) + (day == today ? ", today" : ""))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func pick(_ day: HaulDate) {
        guard day.canBePicked(today: today) else { return }
        date = day
        month = HaulMonth(containing: day)
    }
}

/// The arrows either side of a month's name.
private struct MonthArrowStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.ink : .unavailable)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
