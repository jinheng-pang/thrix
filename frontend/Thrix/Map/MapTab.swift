import MapKit
import SwiftUI

/// The Map tab: a black pin for each of your places, with the card over the map. Tapping a
/// pin opens its sheet, which `MainView` shows over the nav bar.
struct MapTab: View {
    let map: ThriftMap
    /// Whether it's the tab showing.
    let isShown: Bool
    /// How much of the screen's bottom the pin's sheet covers, home indicator and all. 0
    /// with none.
    let sheetHeight: CGFloat

    @State private var position = MapCameraPosition.automatic
    /// Where the map is looking, once it has settled.
    @State private var camera: MapCamera?
    /// Where the card's bottom is, from the top of the screen.
    @State private var cardBottom: CGFloat = 0

    var body: some View {
        GeometryReader { screen in
            MapReader { proxy in
                Map(position: $position, interactionModes: [.pan, .zoom], selection: selection) {
                    ForEach(pinsOpenLast) { pin in
                        Annotation(pin.place.name, coordinate: pin.place.spot.coordinate, anchor: .bottom) {
                            pinMark(pin)
                        }
                        .annotationTitles(.hidden)
                        .tag(pin.id)
                    }
                }
                // Only your places are shown.
                .mapStyle(.standard(pointsOfInterest: .excludingAll))
                .mapControls {}
                .onMapCameraChange(frequency: .onEnd) { camera = $0.camera }
                .onChange(of: map.fitCount) { fit(in: screen, animated: true) }
                .task(id: OpenSheet(pin: map.openPin?.id, height: sheetHeight)) {
                    // Switching pins, the new sheet's height follows a moment later.
                    try? await Task.sleep(for: .milliseconds(80))
                    if !Task.isCancelled { slideUp(in: screen, with: proxy) }
                }
            }
            .ignoresSafeArea()
            .overlay(alignment: .topLeading) { card }
            .overlay(alignment: .top) {
                if map.showsNoPlaces { NoPlacesCard().padding(.top, cardBottom + 60) }
            }
            .overlay(alignment: .bottom) {
                if map.showsOfflineChip { OfflineChip().padding(.bottom, 14) }
            }
            .onAppear { fitIfFirst(in: screen) }
            .onChange(of: isShown) { fitIfFirst(in: screen) }
            .onChange(of: map.pins.isEmpty) { fitIfFirst(in: screen) }
        }
        .animation(.easeOut(duration: 0.2), value: map.showsOfflineChip)
    }

    /// The open pin last, so it sits on top of any it overlaps.
    private var pinsOpenLast: [MapPin] {
        let open = map.openPin?.id
        return map.pins.filter { $0.id != open } + map.pins.filter { $0.id == open }
    }

    private var selection: Binding<UUID?> {
        Binding(
            get: { map.openPin?.id },
            set: { tapped in
                guard tapped != map.openPin?.id else { return }
                if let tapped { map.tap(tapped) } else { map.close() }
            })
    }

    private func pinMark(_ pin: MapPin) -> some View {
        let isSelected = pin.id == map.openPin?.id
        return PlacePin(pin: pin)
            .scaleEffect(isSelected ? 1.25 : 1, anchor: .bottom)
            .opacity(map.openPin == nil || isSelected ? 1 : 0.5)
            .animation(.snappy(duration: 0.2), value: map.openPin?.id)
            // Tapping the open pin again closes its sheet. The map only says when another is
            // tapped.
            .gesture(TapGesture().onEnded { map.close() }, including: isSelected ? .all : .subviews)
            .accessibilityElement()
            .accessibilityLabel(pin.spokenLabel)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { map.tap(pin.id) }
    }

    /// "Thrift map", and how many places and hauls are on it.
    private var card: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Thrift map")
                .font(.manrope(22, .semibold))
                .kerning(-0.2)
                .accessibilityAddTraits(.isHeader)
            if let line = map.cardLine {
                Text(line)
                    .font(.manrope(13, .medium))
                    .foregroundStyle(Color.muted)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.white, in: .rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.1), radius: 15, y: 12)
        .accessibilityElement(children: .combine)
        .padding(.leading, 20)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { cardBottom = $0 }
    }

    // MARK: Moving the map

    private func fitIfFirst(in screen: GeometryProxy) {
        guard isShown else { return }
        let before = map.fitCount
        map.fitIfFirst()
        // The first time, it's there as the tab shows, without moving.
        if map.fitCount != before { fit(in: screen, animated: false) }
    }

    /// Zooms to fit every pin, clear of the card and the nav bar.
    private func fit(in screen: GeometryProxy, animated: Bool) {
        let safe = screen.safeAreaInsets
        let covered = EdgeInsets(
            top: max(cardBottom, safe.top) + PlacePin.height * 1.25 + 8, leading: 24,
            bottom: safe.bottom + 16, trailing: 24 + PlacePin.nameWidth)
        let spots = map.pins.map(\.place.spot)
        guard let area = MapArea.fittingPins(spots, in: Self.fullSize(of: screen), clearOf: covered) else { return }
        if animated {
            withAnimation { position = .region(area.region) }
        } else {
            position = .region(area.region)
        }
    }

    /// If the open pin would sit under its sheet, slides the map up so it sits just above
    /// it. Closing the sheet leaves the map where it is.
    private func slideUp(in screen: GeometryProxy, with proxy: MapProxy) {
        guard let pin = map.openPin, sheetHeight > 0, let camera,
            let point = proxy.convert(pin.place.spot.coordinate, to: .local)
        else { return }
        let full = Self.fullSize(of: screen)
        let slide = PlaceSheet.slide(pinAt: point.y, sheetTop: full.height - sheetHeight)
        guard slide > 0,
            let centre = proxy.convert(CGPoint(x: full.width / 2, y: full.height / 2 + slide), from: .local)
        else { return }
        withAnimation(.easeOut(duration: 0.35)) {
            position = .camera(
                MapCamera(centerCoordinate: centre, distance: camera.distance, heading: camera.heading, pitch: camera.pitch))
        }
    }

    /// The whole screen, which the map fills, safe areas and all.
    private static func fullSize(of screen: GeometryProxy) -> CGSize {
        let safe = screen.safeAreaInsets
        return CGSize(
            width: screen.size.width + safe.leading + safe.trailing,
            height: screen.size.height + safe.top + safe.bottom)
    }
}

/// Which pin's sheet is open, and how tall it is: the map slides up when either changes.
private struct OpenSheet: Equatable {
    let pin: UUID?
    let height: CGFloat
}

/// A black pin with its haul count, its point at the bottom, and the place's name to its right.
struct PlacePin: View {
    let pin: MapPin

    /// How tall it is, so one at the top isn't under the card.
    static let height: CGFloat = 54
    /// Room for the place's name to its right.
    static let nameWidth: CGFloat = 130

    var body: some View {
        PinShape()
            .fill(Color.ink)
            .overlay(PinShape().stroke(.white, lineWidth: 2))
            .overlay(alignment: .top) {
                Text(pin.countLabel)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
                    .frame(width: 26, height: 30)
                    .padding(.top, 3)
            }
            .frame(width: 34, height: 45)
            .frame(width: 44, height: Self.height, alignment: .bottom)
            .overlay(alignment: .topLeading) {
                Text(pin.place.name)
                    .font(.manrope(11, .bold))
                    .foregroundStyle(Color(white: 0.17))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .shadow(color: .white, radius: 1.5)
                    .shadow(color: .white, radius: 1.5)
                    .shadow(color: .white, radius: 1.5)
                    .frame(width: Self.nameWidth, alignment: .leading)
                    .offset(x: 44, y: 12)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
            .dynamicTypeSize(...DynamicTypeSize.large)
    }
}

/// A pin's outline: a round head that narrows to a point at the bottom centre.
private struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Drawn on a 34 × 45 grid, then scaled to fit.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 34, y: rect.minY + y * rect.height / 45)
        }
        // How far a curve's handles reach to make a quarter circle.
        let k = 17 * 0.5523
        var path = Path()
        path.move(to: point(17, 45))
        path.addCurve(to: point(0, 17), control1: point(17, 45), control2: point(0, 29))
        path.addCurve(to: point(17, 0), control1: point(0, 17 - k), control2: point(17 - k, 0))
        path.addCurve(to: point(34, 17), control1: point(17 + k, 0), control2: point(34, 17 - k))
        path.addCurve(to: point(17, 45), control1: point(34, 29), control2: point(17, 45))
        path.closeSubpath()
        return path
    }
}

/// Says why there are no pins, once the collection has loaded with none.
private struct NoPlacesCard: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "mappin")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(Color.ink, in: .circle)
                .accessibilityHidden(true)
            Text("No places yet")
                .font(.title20)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
            Text("Pick a place when you start a haul and it shows up here as a pin. Hauls with only a name, like Vinted, stay off the map.")
                .font(.manrope(15, .medium))
                .foregroundStyle(Color.muted)
                .lineSpacing(3)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 22)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity)
        .background(.white, in: .rect(cornerRadius: 28))
        .shadow(color: .black.opacity(0.1), radius: 15, y: 12)
        .padding(.horizontal, 24)
    }
}

/// Above the nav bar while the phone is offline.
private struct OfflineChip: View {
    var body: some View {
        Label("Offline · the map can't load, pins still open", systemImage: "wifi.slash")
            .font(.manrope(13, .semibold))
            .foregroundStyle(Color.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(.white, in: .capsule)
            .overlay(Capsule().strokeBorder(.black.opacity(0.06)))
            .shadow(color: .black.opacity(0.08), radius: 10, y: 8)
            .padding(.horizontal, 20)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .transition(.opacity)
    }
}
