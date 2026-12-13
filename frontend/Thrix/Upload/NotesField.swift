import SwiftUI

/// An item's notes, in a box that grows with them.
struct NotesField: View {
    @Binding var notes: String
    /// How many characters there are, near the limit.
    let count: String?
    /// Cuts short what was just typed or pasted, if it went over the limit.
    let limit: (_ old: String) -> Void
    let isTyping: FocusState<Bool>.Binding
    /// Called as they add to the end, when the box may grow behind the keyboard.
    let onAdd: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                FieldHeading("Notes")
                Spacer()
                if let count {
                    Text(count).font(.small).foregroundStyle(Color.muted)
                }
            }
            TextField(
                "Notes", text: $notes,
                prompt: Text("Where you found it, price, size…").foregroundStyle(Color.muted),
                axis: .vertical
            )
            .font(.body15)
            .lineLimit(3...)
            .focused(isTyping)
            .padding(14)
            .background(.white, in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(isTyping.wrappedValue ? Color.ink : .line)
            }
            // The space around the words is part of the box too.
            .contentShape(.rect)
            .onTapGesture { isTyping.wrappedValue = true }
        }
        // Not as they change: the box would keep showing what was cut.
        .onChange(of: notes) { old, new in
            limit(old)
            if isTyping.wrappedValue, new.hasPrefix(old) { onAdd() }
        }
    }
}
