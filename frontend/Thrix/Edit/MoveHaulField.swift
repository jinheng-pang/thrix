import SwiftUI

/// The haul on Edit item. Tapping it opens the haul sheet, where another can be picked or
/// made: the item only moves when the edit is saved.
struct MoveHaulField: View {
    let edit: ItemEdit
    let collection: ItemCollection
    let isTyping: FocusState<Bool>.Binding

    @State private var isChoosing = false
    @State private var isMakingHaul = false
    /// New haul was tapped in the sheet, so it opens once the sheet has gone.
    @State private var wantsNewHaul = false

    /// The haul it's in now. Nil if the phone doesn't have it.
    private var own: Haul? { collection.haul(edit.item.haul) }

    /// The haul it would be in once saved, as the collection has it now: its count is
    /// without the move.
    private var shown: ChosenHaul? {
        guard let move = edit.move else { return own.map { ChosenHaul(haul: $0, isNew: false) } }
        return ChosenHaul(haul: collection.haul(move.haul.id) ?? move.haul, isNew: move.isNew)
    }

    var body: some View {
        let today = collection.today
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                FieldHeading("Haul")
                Spacer()
                Text("Tap to move it").font(.manrope(12, .medium)).foregroundStyle(Color.muted)
            }
            VStack(alignment: .leading, spacing: 8) {
                row(today: today)
                if let note = edit.haulNote(from: own, today: today) {
                    // Reads it out again if it changes.
                    HaulNoteView(note: note).id(note)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $isChoosing, onDismiss: openNewHaul) { sheet }
        .fullScreenCover(isPresented: $isMakingHaul) {
            NewHaulPage(places: collection.places) { origin, date in edit.makeHaul(origin, on: date) }
        }
    }

    private func row(today: HaulDate) -> some View {
        Button {
            isTyping.wrappedValue = false
            isChoosing = true
        } label: {
            PickCard(systemImage: shown?.haul.icon ?? "mappin", isDashed: shown == nil) {
                if let shown {
                    HaulLines(name: shown.haul.name, detail: shown.summary(today: today, soFar: false))
                } else {
                    HaulLines(name: "Choose a haul", detail: "Where did you get this?")
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            shown.map { "Haul: \($0.haul.name), \($0.summary(today: today, soFar: false))" } ?? "Choose a haul")
        .accessibilityHint("Moves it to another haul")
    }

    private var sheet: some View {
        HaulSheet(
            title: "Move to a haul", hauls: collection.recentHauls, newHaul: edit.newHaul,
            chosen: edit.chosenHaul, nowIn: edit.item.haul, photo: collection.photo(of:),
            onNew: {
                wantsNewHaul = true
                isChoosing = false
            },
            onPick: { haul in
                edit.choose(haul)
                isChoosing = false
            })
    }

    private func openNewHaul() {
        guard wantsNewHaul else { return }
        wantsNewHaul = false
        isMakingHaul = true
    }
}

/// The line under the haul, or the box that warns its old haul will go. VoiceOver reads it
/// out when it appears.
private struct HaulNoteView: View {
    let note: HaulNote

    var body: some View {
        switch note {
        case .removed:
            ProblemLine(text: note.text)
        case .movingFrom:
            Text(note.text)
                .font(.small)
                .foregroundStyle(Color.muted)
                .onAppear(perform: announce)
        case .removes(let name):
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.danger)
                    .accessibilityHidden(true)
                (Text(verbatim: name).font(.manrope(13, .bold)) + Text(verbatim: HaulNote.willBeRemoved))
                    .font(.small)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(.white, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.dangerOutline, lineWidth: 1.5))
            .onAppear(perform: announce)
        }
    }

    private func announce() { AccessibilityNotification.Announcement(note.text).post() }
}
