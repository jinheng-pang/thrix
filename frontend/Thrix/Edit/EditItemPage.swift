import SwiftUI

/// Where an item's extra photos and notes are changed, it's moved to another haul, or it's
/// deleted. Changes are a draft until Save changes is tapped.
struct EditItemPage: View {
    let collection: ItemCollection
    /// Called once the item is deleted from here.
    let onDeleted: () -> Void
    /// Called once they've been told it was deleted on another phone.
    let onGone: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var edit: ItemEdit
    @State private var mainPhoto: UIImage?
    @State private var isDiscarding = false
    @State private var isDiscarded = false
    @State private var isDeleting = false
    @State private var isDeleted = false
    @State private var isGone = false
    @FocusState private var isTyping: Bool

    /// The places the page can scroll to.
    private enum Part: Hashable {
        case extraPhotos, notes
    }

    init(collection: ItemCollection, item: Item, onDeleted: @escaping () -> Void, onGone: @escaping () -> Void) {
        self.collection = collection
        self.onDeleted = onDeleted
        self.onGone = onGone
        _edit = State(initialValue: ItemEdit(
            item: item, findHaul: collection.haul, loadPick: LoadedPhoto.load, checkPhoto: LoadedPhoto.check,
            save: { try await collection.edit(item, to: $0) },
            delete: { try await collection.delete(item) }))
    }

    var body: some View {
        ScrollViewReader { scroller in
            VStack(spacing: 18) {
                EditHeader(title: "Edit item", onClose: close)
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        mainPhotoRow
                        MoveHaulField(edit: edit, collection: collection, isTyping: $isTyping)
                        EditPhotosField(edit: edit, collection: collection).id(Part.extraPhotos)
                        NotesField(notes: $edit.notes, isTyping: $isTyping) {
                            scroller.scrollTo(Part.notes, anchor: .bottom)
                        }
                        .id(Part.notes)
                    }
                    .padding(.horizontal, 20)
                    // Clear of the fade at the bottom of the page.
                    .padding(.bottom, 50)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isTyping {
                    doneBar
                } else {
                    EditFooter(problem: edit.nextStep.problem, thing: .item, onDelete: { isDeleting = true }) {
                        nextButton {
                            withAnimation { scroller.scrollTo(Part.extraPhotos, anchor: .center) }
                        }
                    }
                }
            }
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .disabled(edit.nextStep == .saving)
        .task { mainPhoto = await collection.photo(of: edit.item) }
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
                deletion: edit.deletion, title: "Delete this item?",
                text: "Its photos and notes will be gone for good. You can't undo this.",
                onDeleted: {
                    isDeleted = true
                    isDeleting = false
                }
            ) {
                PhotoOrBlank(image: mainPhoto)
                    .frame(width: 72, height: 72)
                    .clipShape(.rect(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
                    .padding(.bottom, 2)
            }
        }
        .alert("This item was deleted.", isPresented: $isGone) {
            Button("OK", action: onGone)
        }
    }

    /// The main photo, which can't be changed here.
    private var mainPhotoRow: some View {
        HStack(spacing: 14) {
            PhotoOrBlank(image: mainPhoto)
                .frame(width: 92, height: 112)
                .clipShape(.rect(cornerRadius: 20))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Main photo").font(.label)
                Text(LoggedLine.text(for: edit.item.loggedAt))
                    .font(.small)
                    .foregroundStyle(Color.muted)
                    .padding(.top, 3)
                Label {
                    Text("The main photo can't be changed. To use a different one, log a new item.")
                } icon: {
                    Image(systemName: "lock").font(.system(size: 12, weight: .medium))
                }
                .font(.small)
                .foregroundStyle(Color.muted)
                .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 16))
        .card()
        .accessibilityElement(children: .combine)
    }

    // MARK: The bottom of the page

    @ViewBuilder
    private func nextButton(onFix: @escaping () -> Void) -> some View {
        let step = edit.nextStep
        switch step {
        case .fix:
            Button(step.label, action: onFix)
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 62, border: .line))
        case .checkAgain:
            Button(step.label, action: edit.checkAgain)
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 62, border: .line))
        case .unchanged, .saving, .checking, .saveAgain, .save:
            Button(action: save) { BusyLabel(step.label, isBusy: step == .saving) }
                .buttonStyle(MainButtonStyle())
                .disabled(!step.isEnabled)
        }
    }

    private var doneBar: some View {
        Button("Done") { isTyping = false }
            .font(.label)
            .buttonStyle(.plain)
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .contentShape(.rect)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.horizontal, 10)
            .background(Color.paper)
            .overlay(alignment: .top) { Color.outline.frame(height: 1) }
    }

    // MARK: Actions

    /// With no changes there's nothing to lose, so it just closes.
    private func close() {
        isTyping = false
        if edit.hasChanges { isDiscarding = true } else { dismiss() }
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

#if DEBUG
#Preview("Edit item") {
    let collection = ItemCollection.preview { SampleItems.all }
    EditItemPage(collection: collection, item: Item(SampleItems.all[0]), onDeleted: {}, onGone: {})
        .task { await collection.load() }
}
#endif
