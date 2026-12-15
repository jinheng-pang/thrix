import MapKit
import SwiftUI

/// "New place": a map with a pin fixed in the middle, which they move the map under, and
/// a name for the place. It's pushed from place search, and hands the new place back.
struct CustomPinPage: View {
    let pin: CustomPin
    let onUse: (Place) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var position = MapCameraPosition.automatic
    /// Where the pin's tip is: the middle of the map.
    @State private var spot: Spot?
    @State private var text = ""
    /// The sheet's height without the keyboard, which the map ends at.
    @State private var sheetHeight: CGFloat = 0
    /// Looking up the area, which going back cancels.
    @State private var using: Task<Void, Never>?
    @FocusState private var isTyping: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            // The keyboard doesn't move the map, so the spot under the pin stays put.
            GeometryReader { geo in
                let mapHeight = max(0, geo.safeAreaInsets.top + geo.size.height - sheetHeight)
                ZStack(alignment: .top) {
                    map.frame(height: mapHeight)
                    PinMark()
                        .position(x: geo.size.width / 2, y: mapHeight / 2 - PinMark.tip)
                    VStack(spacing: 12) {
                        header
                        if let hint = pin.hint { hintLabel(hint) }
                    }
                    .padding(.top, geo.safeAreaInsets.top + 8)
                    .animation(.easeOut(duration: 0.2), value: pin.hint)
                    if pin.showsLocate {
                        locateButton
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, 16)
                            .offset(y: mapHeight - IconButtonStyle().size - 16)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .ignoresSafeArea()
            }
            .ignoresSafeArea(.keyboard)
            sheet
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .toolbar(.hidden)
        .background(EdgeSwipeBack())
        .task { await pin.open() }
        .onDisappear { using?.cancel() }
        .onChange(of: text) {
            pin.type(text)
            if pin.name != text { text = pin.name }
        }
        // Back from Settings, location may have been turned on or off.
        .onChange(of: scenePhase) {
            if scenePhase == .active { Task { await pin.refresh() } }
        }
    }

    private var map: some View {
        Map(position: $position, interactionModes: [.pan, .zoom]) {
            UserAnnotation()
        }
        .mapStyle(.standard)
        .onMapCameraChange(frequency: .continuous) { context in
            spot = Spot(latitude: context.region.center.latitude, longitude: context.region.center.longitude)
        }
        .onChange(of: position.positionedByUser) {
            if position.positionedByUser { pin.moveMap() }
        }
        .onChange(of: pin.shown, initial: true) { old, new in
            guard let new else { return }
            // Straight there when it opens, then smoothly when it finds you.
            if old == nil {
                position = .region(new.region)
            } else {
                withAnimation { position = .region(new.region) }
            }
        }
        .accessibilityLabel("Map")
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle())
                .floating()
                .accessibilityLabel("Back to place search")
            Spacer()
        }
        .overlay {
            Text("New place")
                .font(.title20)
                .padding(.horizontal, 20)
                .padding(.vertical, 9)
                .background(.white, in: .capsule)
                .floating()
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    private func hintLabel(_ hint: String) -> some View {
        Text(hint)
            .font(.manrope(13, .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.white.opacity(0.94), in: .capsule)
            .overlay(Capsule().strokeBorder(.black.opacity(0.06)))
            .padding(.horizontal, 20)
            .transition(.opacity)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// Back to you, at street level.
    private var locateButton: some View {
        Button {
            Task {
                guard let area = await pin.locate() else { return }
                withAnimation { position = .region(area.region) }
            }
        } label: {
            Image(systemName: "location.fill")
        }
        .buttonStyle(IconButtonStyle())
        .floating()
        .accessibilityLabel("Go to my location")
    }

    // MARK: The sheet

    /// The name and **Use this place**. It can't be swiped away.
    private var sheet: some View {
        VStack(alignment: .leading, spacing: 0) {
            Capsule()
                .fill(Color.off)
                .frame(width: 40, height: 5)
                .frame(maxWidth: .infinity)
                .padding(.bottom, 18)
                .accessibilityHidden(true)
            Text("Place name").font(.label).padding(.bottom, 8).accessibilityHidden(true)
            TextField(
                "Place name", text: $text,
                prompt: Text("e.g. Brunswick St stall").foregroundStyle(Color.muted)
            )
            .font(.body15)
            .focused($isTyping)
            .submitLabel(.done)
            .onSubmit { isTyping = false }
            .padding(.horizontal, 16)
            .frame(minHeight: 56)
            .background(.white, in: .rect(cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(isTyping ? Color.ink : .line, lineWidth: 1.5)
            }
            .contentShape(.rect)
            .onTapGesture { isTyping = true }
            Text("Shows on your map and on hauls from here.")
                .font(.manrope(13, .medium))
                .foregroundStyle(Color.muted)
                .padding(.top, 8)
                .padding(.bottom, 16)
            Button(action: use) { BusyLabel("Use this place", isBusy: pin.isFindingArea) }
                .buttonStyle(MainButtonStyle())
                .tint(.white)
                // Stays black with its spinner while the area is looked up. Grey until the
                // map has said where its middle is, too, which is almost straight away.
                .disabled(!pin.isFindingArea && (!pin.canUse || spot == nil))
                .accessibilityLabel(pin.isFindingArea ? "Finding the area…" : "Use this place")
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34)
                .fill(.white)
                .shadow(color: .black.opacity(0.08), radius: 15, y: -8)
                .ignoresSafeArea(edges: .bottom)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { sheetHeight = $0 }
    }

    /// Looks up the area, then hands the place back. Going back meanwhile drops it.
    private func use() {
        guard let spot, pin.canUse else { return }
        isTyping = false
        using = Task {
            guard let place = await pin.use(at: spot), !Task.isCancelled else { return }
            onUse(place)
        }
    }
}

extension View {
    /// The soft shadow of things floating over the map.
    fileprivate func floating() -> some View {
        shadow(color: .black.opacity(0.1), radius: 15, y: 12)
    }
}

/// The black pin over the middle of the map, its tip on the spot, with a soft shadow there.
private struct PinMark: View {
    /// How far its tip is below its middle.
    static let tip: CGFloat = 26

    var body: some View {
        ZStack {
            Ellipse()
                .fill(.black.opacity(0.28))
                .frame(width: 16, height: 6)
                .blur(radius: 1)
                .offset(y: Self.tip)
            PinOutline()
                .fill(Color.ink)
                .overlay(PinOutline().stroke(.white, lineWidth: 2))
                .overlay(alignment: .top) {
                    Circle().fill(.white).frame(width: 12, height: 12).padding(.top, 15)
                }
                .frame(width: 44, height: 56)
        }
        .frame(width: 44, height: 56)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Pin: the place goes here")
    }
}

/// The pin's outline on a 44 × 56 grid: a round head narrowing to its tip at (22, 54).
private struct PinOutline: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * rect.width / 44, y: rect.minY + y * rect.height / 56)
        }
        var path = Path()
        path.move(to: point(22, 54))
        path.addCurve(to: point(4, 21), control1: point(22, 54), control2: point(4, 34))
        path.addArc(
            center: point(22, 21), radius: 18 * rect.width / 44,
            startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        path.addCurve(to: point(22, 54), control1: point(40, 34), control2: point(22, 54))
        path.closeSubpath()
        return path
    }
}
