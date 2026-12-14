import MapKit
import SwiftUI

/// The map under place search's field: you, and a red pin for every place in the list.
/// Tapping a pin selects its place, and a button with its name picks it.
struct PlaceMapStrip: View {
    let search: PlaceSearch
    let onPick: (PlaceRow) -> Void

    @State private var position = MapCameraPosition.automatic

    var body: some View {
        Map(position: $position, interactionModes: [.pan, .zoom], selection: selection) {
            if let here = search.here {
                Annotation("You", coordinate: here.coordinate, anchor: .center) { YouDot() }
                    .annotationTitles(.hidden)
            }
            ForEach(search.pins) { pin in
                Annotation(pin.name, coordinate: pin.spot.coordinate, anchor: .bottom) {
                    pinMark(pin)
                }
                .annotationTitles(.hidden)
                .tag(pin.id)
            }
        }
        // Apple's own places can't be picked here, so they aren't shown.
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .overlay(alignment: .bottom) { buttons }
        .frame(height: 200)
        .clipShape(.rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.black.opacity(0.05)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(search.mapLabel)
        .padding(.horizontal, 20)
        .onChange(of: search.area, initial: true) {
            guard let area = search.area else { return }
            withAnimation { position = .region(area.region) }
        }
    }

    private var selection: Binding<PlaceRow.Target?> {
        Binding(get: { search.selected }, set: { search.select($0) })
    }

    private func pinMark(_ pin: PlaceRow) -> some View {
        let isSelected = pin.id == search.selected
        return PinMark()
            .scaleEffect(isSelected ? 1.4 : 1, anchor: .bottom)
            .opacity(search.selected == nil || isSelected ? 1 : 0.55)
            .animation(.snappy(duration: 0.2), value: search.selected)
            .frame(width: 44, height: 44, alignment: .bottom)
            .contentShape(.rect)
            .accessibilityElement()
            .accessibilityLabel(pin.name)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { search.select(pin.id) }
    }

    /// The picked place's button at the bottom left, and the way back to you at the right.
    private var buttons: some View {
        HStack(alignment: .bottom) {
            if let row = search.selectedRow {
                Button { onPick(row) } label: {
                    HStack(spacing: 6) {
                        Text(row.name).lineLimit(1)
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .heavy))
                    }
                    .font(.manrope(13, .bold))
                    .foregroundStyle(.white)
                    .padding(.leading, 14)
                    .padding(.trailing, 10)
                    .frame(height: 36)
                    .background(Color.ink, in: .capsule)
                    .shadow(color: .black.opacity(0.18), radius: 10, y: 8)
                    .frame(height: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Use \(row.name)")
            }
            Spacer(minLength: 8)
            // Hidden when location is off, as there's no you to go back to.
            if let here = search.here {
                Button {
                    if let area = MapArea.fitting([here]) { withAnimation { position = .region(area.region) } }
                } label: {
                    Image(systemName: "location.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.ink)
                        .frame(width: 44, height: 44)
                        .background(.white, in: .circle)
                        .overlay(Circle().strokeBorder(.black.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to my location")
            }
        }
        .padding(10)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// You on the map: a black dot with a soft ring.
private struct YouDot: View {
    var body: some View {
        Circle()
            .fill(Color.ink.opacity(0.12))
            .frame(width: 28, height: 28)
            .overlay {
                Circle()
                    .fill(Color.ink)
                    .frame(width: 12, height: 12)
                    .overlay(Circle().stroke(.white, lineWidth: 2.5))
            }
            // The map's own label says you're on it.
            .accessibilityHidden(true)
    }
}

/// A red map pin with a white dot, its point at the bottom.
private struct PinMark: View {
    var body: some View {
        PinShape()
            .fill(Color.pin)
            .overlay(PinShape().stroke(.white, lineWidth: 1.5))
            .overlay(alignment: .top) {
                Circle().fill(.white).frame(width: 9, height: 9).padding(.top, 9.5)
            }
            .frame(width: 30, height: 37)
    }
}

/// A pin's outline: a round head that narrows to a point at the bottom centre.
private struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        // Drawn on a 30 × 37 grid, then scaled to fit.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 30, y: rect.minY + y * rect.height / 37)
        }
        // How far a curve's handles reach to make a quarter circle.
        let k = 13 * 0.5523
        var path = Path()
        path.move(to: point(15, 37))
        path.addCurve(to: point(2, 14), control1: point(15, 37), control2: point(2, 23))
        path.addCurve(to: point(15, 1), control1: point(2, 14 - k), control2: point(15 - k, 1))
        path.addCurve(to: point(28, 14), control1: point(15 + k, 1), control2: point(28, 14 - k))
        path.addCurve(to: point(15, 37), control1: point(28, 23), control2: point(15, 37))
        path.closeSubpath()
        return path
    }
}

extension Spot {
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
