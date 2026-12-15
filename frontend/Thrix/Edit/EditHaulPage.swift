import SwiftUI

/// Where a haul's place, name or date is changed, or the haul is deleted. Changes are a
/// draft until Save changes is tapped.
struct EditHaulPage: View {
    let collection: ItemCollection
    /// Called once the haul is deleted from here.
    let onDeleted: () -> Void
    /// Called once they've been told it was deleted some other way.
    let onGone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var edit: HaulEdit
    /// The haul and its first items as last seen, for the delete sheet: a delete cut off
    /// partway leaves fewer.
    @State private var lastSeen: RecentHaul
    @State private var isDiscarding = false
    @State private var isDiscarded = false
    @State private var isDeleting = false
    @State private var isDeleted = false
    @State private var isGone = false
    @FocusState private var isTyping: Bool
    private let today: HaulDate

    init(collection: ItemCollection, haul: Haul, onDeleted: @escaping () -> Void, onGone: @escaping () -> Void) {
        self.collection = collection
        self.onDeleted = onDeleted
        self.onGone = onGone
        today = collection.today
        _edit = State(initialValue: HaulEdit(
            haul: haul,
            save: { try await collection.editHaul(haul, to: $0) },
            delete: { try await collection.deleteHaul(haul) }))
        _lastSeen = State(initialValue: collection.recentHaul(haul.id) ?? RecentHaul(haul: haul, firstItems: []))
    }

    var body: some View {
        let step = edit.nextStep
        NavigationStack {
            VStack(spacing: 14) {
                EditHeader(title: "Edit haul", onClose: close)
                ScrollView {
                    HaulFields(
                        place: $edit.place, name: $edit.name, date: $edit.date,
                        places: collection.places, today: today, isTyping: $isTyping,
                        nameNote: step == .addWhere ? "Add a place or a name to save." : nil
                    ) {
                        Label {
                            Text("Wrong place? Tap it to pick or add another. Places themselves can't be edited.")
                        } icon: {
                            Image(systemName: "info.circle").font(.system(size: 12, weight: .medium))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
                    // Clear of the fade at the bottom of the page.
                    .padding(.bottom, 50)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                EditFooter(problem: step.problem, thing: .haul, onDelete: askToDelete) {
                    Button(action: save) { BusyLabel(step.label, isBusy: step == .saving) }
                        .buttonStyle(MainButtonStyle())
                        .disabled(!step.isEnabled)
                }
            }
            .background(Color.paper)
            .foregroundStyle(Color.ink)
            .toolbar(.hidden)
        }
        .disabled(step == .saving)
        .onChange(of: collection.recentHaul(edit.haul.id)) { _, now in
            if let now { lastSeen = now }
        }
        // Each sheet closes before the page does, rather than both at once.
        .sheet(isPresented: $isDiscarding, onDismiss: { if isDiscarded { dismiss() } }) {
            DiscardSheet {
                isDiscarded = true
                isDiscarding = false
            }
        }
        .sheet(
            isPresented: $isDeleting,
            onDismiss: {
                if isDeleted { onDeleted() } else { edit.deletion.forgetProblem() }
            }
        ) {
            DeleteSheet(
                deletion: edit.deletion, caption: lastSeen.haul.deleteCaption(today: today),
                title: lastSeen.haul.deleteQuestion, text: "This can't be undone.",
                onDeleted: {
                    isDeleted = true
                    isDeleting = false
                }
            ) {
                PhotoFan(items: lastSeen.firstItems, photo: collection.photo(of:))
            }
        }
        .alert("This haul was deleted.", isPresented: $isGone) {
            Button("OK", action: onGone)
        }
    }

    // MARK: Actions

    /// With no changes there's nothing to lose, so it just closes.
    private func close() {
        isTyping = false
        if edit.hasChanges { isDiscarding = true } else { dismiss() }
    }

    private func askToDelete() {
        isTyping = false
        isDeleting = true
    }

    private func save() {
        isTyping = false
        Task {
            switch await edit.save() {
            case .saved: dismiss()
            case .deleted: isGone = true
            case .failed: break
            }
        }
    }
}

/// Up to three main photos, fanned out like cards with the middle one on top.
private struct PhotoFan: View {
    let items: [Item]
    let photo: (Item) async -> UIImage?

    var body: some View {
        HStack(spacing: -10) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                // How far from the middle: -1, 0 and 1 for three, or -0.5 and 0.5 for two.
                let offset = Double(index) - Double(items.count - 1) / 2
                ItemPhoto(item: item, photo: photo)
                    .frame(width: 60, height: 72)
                    .clipShape(.rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
                    .rotationEffect(.degrees(offset * 9))
                    .offset(y: abs(offset) * 6)
                    .zIndex(-abs(offset))
            }
        }
        .frame(height: 76)
    }
}

#if DEBUG
#Preview("Edit haul") {
    let collection = ItemCollection.preview { SampleItems.all }
    EditHaulPage(collection: collection, haul: SampleItems.hauls[0], onDeleted: {}, onGone: {})
        .task { await collection.load() }
}
#endif
