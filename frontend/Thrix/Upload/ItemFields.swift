import SwiftUI

/// Everything about one item: its main photo, extra photos and notes.
struct ItemFields: View {
    /// The places the page can scroll to.
    enum Part: Hashable {
        case mainPhoto, extraPhotos, notes
    }

    let item: NewItem
    let batch: Batch
    let scroller: ScrollViewProxy
    let isTyping: FocusState<Bool>.Binding
    let onRemove: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    if batch.items.count > 1 { numberAndRemove }
                    MainPhotoField(item: item, batch: batch)
                }
                .id(Part.mainPhoto)
                ExtraPhotosField(item: item).id(Part.extraPhotos)
                NotesField(
                    notes: Bindable(item).notes, count: item.notesCount, limit: item.limitNotes,
                    isTyping: isTyping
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

    private var numberAndRemove: some View {
        HStack {
            Text("Item \(number) of \(batch.items.count)").font(.body15)
            Spacer()
            Button(action: onRemove) {
                Label("Remove", systemImage: "trash")
                    .font(.manrope(14, .semibold))
                    .foregroundStyle(Color.muted)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove item \(number)")
        }
    }

    private var number: Int {
        (batch.items.firstIndex { $0 === item } ?? 0) + 1
    }
}

/// The name above a field.
struct FieldHeading: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.label)
            .accessibilityAddTraits(.isHeader)
    }
}
