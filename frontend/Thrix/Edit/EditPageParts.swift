import SwiftUI

// What Edit item and Edit haul have in common.

/// ✕ and the page's title.
struct EditHeader: View {
    let title: String
    let onClose: () -> Void

    var body: some View {
        HStack {
            Button(action: onClose) { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Cancel editing")
            Spacer()
        }
        .overlay {
            Text(title)
                .font(.title20)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }
}

/// The bottom of the page: what went wrong, if anything, then the save button beside a red
/// trash button.
struct EditFooter<SaveButton: View>: View {
    let problem: String?
    let thing: Deletion.Thing
    let onDelete: () -> Void
    @ViewBuilder let saveButton: SaveButton

    var body: some View {
        VStack(spacing: 12) {
            if let problem {
                ProblemLine(text: problem)
                    .multilineTextAlignment(.center)
                    // Reads it out again if it changes.
                    .id(problem)
            }
            HStack(spacing: 10) {
                saveButton
                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.danger)
                        .frame(width: 62, height: 62)
                        .background(.white, in: .circle)
                        .overlay(Circle().strokeBorder(Color.dangerOutline, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete \(thing.rawValue)")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Color.paper)
        .overlay(alignment: .top) {
            LinearGradient(colors: [.paper.opacity(0), .paper], startPoint: .top, endPoint: .bottom)
                .frame(height: 50)
                .offset(y: -50)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

/// Asks before losing unsaved changes.
struct DiscardSheet: View {
    let onDiscard: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MessageSheet(title: "Discard your changes?") {
            Button("Discard", action: onDiscard)
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, color: .danger, border: .dangerOutline))
            Button("Keep editing") { dismiss() }
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .line))
        }
    }
}

/// Asks before deleting an item or a haul for good, under a picture of it.
struct DeleteSheet<Picture: View>: View {
    let deletion: Deletion
    /// Which one it is, if the picture doesn't say.
    var caption: String?
    let title: String
    let text: String
    let onDeleted: () -> Void
    @ViewBuilder let picture: Picture

    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 400

    var body: some View {
        let isBusy = deletion.step == .deleting
        ScrollView {
            VStack(spacing: 0) {
                picture.accessibilityHidden(true)
                if let caption {
                    Text(caption)
                        .font(.manrope(13, .semibold))
                        .foregroundStyle(Color.muted)
                        .padding(.top, 14)
                }
                Text(title)
                    .font(.manrope(22, .bold))
                    .frame(maxWidth: 300)
                    .padding(.top, caption == nil ? 14 : 6)
                    .accessibilityAddTraits(.isHeader)
                Text(text)
                    .font(.body15)
                    .lineSpacing(3)
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: 300)
                    .padding(.top, 8)
                if let problem = deletion.problem {
                    ProblemLine(text: problem)
                        .padding(.top, 14)
                        .id(problem)
                }
                VStack(spacing: 10) {
                    Button(action: delete) { BusyLabel(deletion.label, isBusy: isBusy) }
                        .buttonStyle(PlainPillButtonStyle(
                            font: .button, height: 56, color: .danger, border: .dangerOutline))
                    Button("Cancel") { dismiss() }
                        .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .line))
                }
                .disabled(isBusy)
                .padding(.top, 24)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .sheetStyle(height: height)
        // Can't be swiped away while it's deleting.
        .interactiveDismissDisabled(isBusy)
    }

    private func delete() {
        Task {
            if await deletion.delete() { onDeleted() }
        }
    }
}
