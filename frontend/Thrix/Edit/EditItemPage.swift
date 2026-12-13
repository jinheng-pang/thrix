import SwiftUI

/// Where an item's extra photos and notes are changed, or the item is deleted. Changes are
/// a draft until Save changes is tapped.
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
    @State private var isDeleting = false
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
            item: item, loadPick: LoadedPhoto.load, checkPhoto: LoadedPhoto.check,
            save: { try await collection.edit(item, to: $0) },
            delete: { try await collection.delete(item) }))
    }

    var body: some View {
        ScrollViewReader { scroller in
            VStack(spacing: 18) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        mainPhotoRow
                        EditPhotosField(edit: edit, collection: collection).id(Part.extraPhotos)
                        NotesField(
                            notes: $edit.notes, count: edit.notesCount, limit: edit.limitNotes,
                            isTyping: $isTyping
                        ) {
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
                    footer {
                        withAnimation { scroller.scrollTo(Part.extraPhotos, anchor: .center) }
                    }
                }
            }
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .disabled(edit.nextStep == .saving)
        .task { mainPhoto = await collection.photo(of: edit.item) }
        .sheet(isPresented: $isDiscarding) { discardSheet }
        .sheet(isPresented: $isDeleting) {
            DeleteSheet(edit: edit, photo: mainPhoto) {
                isDeleting = false
                onDeleted()
            }
        }
        .alert("This item was deleted.", isPresented: $isGone) {
            Button("OK", action: onGone)
        }
    }

    private var header: some View {
        HStack {
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Cancel editing")
            Spacer()
        }
        .overlay {
            Text("Edit item")
                .font(.title20)
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    /// The main photo, which can't be changed here.
    private var mainPhotoRow: some View {
        HStack(spacing: 14) {
            Color.blank
                .overlay {
                    if let mainPhoto { Image(uiImage: mainPhoto).resizable().scaledToFill() }
                }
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

    private func footer(onFix: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            if let problem = edit.nextStep.problem {
                ProblemLine(text: problem)
                    .multilineTextAlignment(.center)
                    // Reads it out again if it changes.
                    .id(problem)
            }
            HStack(spacing: 10) {
                nextButton(onFix: onFix)
                Button { isDeleting = true } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color.danger)
                        .frame(width: 62, height: 62)
                        .background(.white, in: .circle)
                        .overlay(Circle().strokeBorder(Color.dangerOutline, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete item")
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

    private var discardSheet: some View {
        MessageSheet(title: "Discard your changes?") {
            Button("Discard") {
                isDiscarding = false
                dismiss()
            }
            .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, color: .danger, border: .dangerOutline))
            Button("Keep editing") { isDiscarding = false }
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .line))
        }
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

/// Asks before deleting the item for good.
private struct DeleteSheet: View {
    let edit: ItemEdit
    let photo: UIImage?
    let onDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var height: CGFloat = 400

    var body: some View {
        let step = edit.deleteStep
        ScrollView {
            VStack(spacing: 0) {
                Color.blank
                    .overlay {
                        if let photo { Image(uiImage: photo).resizable().scaledToFill() }
                    }
                    .frame(width: 72, height: 72)
                    .clipShape(.rect(cornerRadius: 20))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
                    .accessibilityHidden(true)
                Text("Delete this item?")
                    .font(.manrope(22, .bold))
                    .padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)
                Text("Its photos and notes will be gone for good. You can't undo this.")
                    .font(.body15)
                    .lineSpacing(3)
                    .foregroundStyle(Color.muted)
                    .frame(maxWidth: 300)
                    .padding(.top, 8)
                if let problem = step.problem {
                    ProblemLine(text: problem)
                        .padding(.top, 14)
                        .id(problem)
                }
                VStack(spacing: 10) {
                    Button(action: delete) { BusyLabel(step.label, isBusy: step == .deleting) }
                        .buttonStyle(PlainPillButtonStyle(
                            font: .button, height: 56, color: .danger, border: .dangerOutline))
                    Button("Cancel") { dismiss() }
                        .buttonStyle(PlainPillButtonStyle(font: .button, height: 56, border: .line))
                }
                .disabled(step == .deleting)
                .padding(.top, 24)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 34)
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.ink)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(34)
        .presentationBackground(.white)
        // Can't be swiped away while it's deleting.
        .interactiveDismissDisabled(step == .deleting)
    }

    private func delete() {
        Task {
            if await edit.delete() { onDeleted() }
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
