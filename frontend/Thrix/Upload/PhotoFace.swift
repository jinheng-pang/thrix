import SwiftUI

/// A small photo that fills its space, showing how loading and checking it went.
struct PhotoFace: View {
    let photo: NewPhoto
    let hasProblem: Bool
    var isSelected = false

    var body: some View {
        Color.blank
            // Filling a plain colour stops a wide photo stretching the space.
            .overlay {
                if let loaded = photo.loaded {
                    Image(uiImage: loaded.preview).resizable().scaledToFill()
                }
            }
            .overlay(.white.opacity(isSelected ? 0.5 : 0))
            .overlay {
                if hasProblem {
                    Text("!")
                        .font(.manrope(22, .bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.danger.opacity(0.55))
                } else if photo.state == .loading || photo.check == .checking {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.white.opacity(0.65))
                }
            }
            .clipped()
    }
}
