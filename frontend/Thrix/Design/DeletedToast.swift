import SwiftUI

/// Says an item was deleted, for four seconds, and VoiceOver reads it out.
struct DeletedToast: View {
    @State private var isShown = true

    var body: some View {
        if isShown {
            Label("Item deleted", systemImage: "checkmark")
                .font(.manrope(14, .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color.ink, in: .capsule)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 10)
                .transition(.opacity)
                .task {
                    // VoiceOver drops what's said while the screen is still changing.
                    try? await Task.sleep(for: .milliseconds(600))
                    AccessibilityNotification.Announcement("Item deleted").post()
                    try? await Task.sleep(for: .seconds(3.4))
                    withAnimation { isShown = false }
                }
        }
    }
}
