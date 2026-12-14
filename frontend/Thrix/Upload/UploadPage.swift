import SwiftUI

/// Where a batch's photos are checked, its items are filled in, and they're all saved.
struct UploadPage: View {
    let batch: Batch
    /// Where its hauls come from.
    let collection: ItemCollection
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTyping: Bool
    @State private var isChoosingHaul = false
    @State private var isMakingHaul = false
    /// New haul was tapped in the haul sheet, so it opens once the sheet has gone.
    @State private var wantsNewHaul = false

    var body: some View {
        ScrollViewReader { scroller in
            VStack(spacing: 14) {
                header
                haulRow
                if let selected = batch.selectedItem {
                    if batch.items.count > 1 {
                        ItemRow(items: batch.items, selected: selected) { item in
                            isTyping = false
                            batch.select(item)
                            // In case it was selected already.
                            withAnimation {
                                scroller.scrollTo(ItemFields.Part.mainPhoto, anchor: .top)
                            }
                        }
                    }
                    ItemFields(
                        item: selected, batch: batch, scroller: scroller, isTyping: $isTyping,
                        onRemove: {
                            isTyping = false
                            batch.removeItem(selected)
                        }
                    )
                    // Each item starts at the top.
                    .id(selected.id)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .overlay(alignment: .bottom) { removedToast }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isTyping {
                    doneBar
                } else {
                    footer { goToProblem(scroller) }
                }
            }
        }
        .background(Color.paper)
        .foregroundStyle(Color.ink)
        .toolbar(.hidden)
        .disabled(batch.nextStep.isSaving)
        .onAppear {
            startHaul()
            batch.checkPhotos()
        }
        // The collection may still be loading when the page first opens.
        .onChange(of: collection.isLoaded) { startHaul() }
        .sheet(isPresented: $isChoosingHaul, onDismiss: openNewHaul) { haulSheet }
        .fullScreenCover(isPresented: $isMakingHaul) {
            NewHaulPage(places: collection.places) { origin, date in
                switch origin {
                case .place(let place): batch.makeHaul(at: place, on: date)
                case .named(let name): batch.makeHaul(named: name, on: date)
                }
            }
        }
        .onDisappear { batch.forgetRemovedItem() }
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle())
                .accessibilityLabel("Back")
            Spacer()
            #if DEBUG
            Menu { StandInsMenu() } label: {
                Image(systemName: "ladybug")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 46, height: 46)
                    .background(.white, in: .circle)
            }
            .accessibilityLabel("Test settings")
            #endif
        }
        .overlay { title }
        .padding(.horizontal, 16)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
    }

    // MARK: The haul

    private var haulRow: some View {
        let today = HaulDate(.now)
        return Button(action: chooseHaul) {
            PickCard(systemImage: "mappin", isDashed: batch.haul == nil) {
                if let haul = batch.haul {
                    HaulLines(name: haul.haul.name, detail: haul.summary(today: today))
                } else {
                    HaulLines(name: "Choose a haul", detail: "Where did you get these?")
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .accessibilityLabel(
            batch.haul.map { "Haul: \($0.haul.name), \($0.summary(today: today))" } ?? "Choose a haul")
        .accessibilityHint(batch.haul == nil ? "Where did you get these?" : "Changes the haul")
    }

    private var haulSheet: some View {
        HaulSheet(
            title: "Add to a haul", hauls: collection.recentHauls, newHaul: batch.newHaul,
            chosen: batch.haul?.haul.id, photo: collection.photo(of:),
            onNew: {
                wantsNewHaul = true
                isChoosingHaul = false
            },
            onPick: { haul in
                if haul.id != batch.newHaul?.id { batch.choose(haul) }
                isChoosingHaul = false
            })
    }

    /// Starts on today's latest haul, once the collection is there to say which that is.
    private func startHaul() {
        if collection.isLoaded { batch.start(on: collection.startingHaul) }
    }

    private func chooseHaul() {
        isTyping = false
        isChoosingHaul = true
    }

    private func openNewHaul() {
        guard wantsNewHaul else { return }
        wantsNewHaul = false
        isMakingHaul = true
    }

    private var title: some View {
        Text(batch.items.count > 1 ? "New items" : "New item")
            .font(.title20)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: The bottom of the page

    private func footer(onFix: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            if let problem = batch.nextStep.problem {
                ProblemLine(text: problem)
                    .multilineTextAlignment(.center)
                    // Reads it out again if it changes.
                    .id(problem)
            }
            nextButton(onFix: onFix)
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
        let step = batch.nextStep
        switch step {
        case .fix:
            Button(step.label, action: onFix)
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56))
        case .chooseHaul:
            Button(step.label, action: chooseHaul)
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56))
        case .checkAgain:
            Button(step.label, action: batch.checkAgain)
                .buttonStyle(PlainPillButtonStyle(font: .button, height: 56))
        case .saving, .checking, .saveAgain, .save:
            Button(action: save) { BusyLabel(step.label, isBusy: step.isSaving, keepsWords: true) }
                .buttonStyle(MainButtonStyle(height: 56))
                .disabled(step == .checking)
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

    @ViewBuilder
    private var removedToast: some View {
        if let removed = batch.removedItem {
            HStack {
                Text("Item removed")
                Spacer()
                Button(action: batch.undoRemove) {
                    Text("Undo")
                        .font(.label)
                        .underline()
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .font(.manrope(15, .semibold))
            .foregroundStyle(.white)
            .padding(.leading, 20)
            .padding(.trailing, 8)
            .frame(minHeight: 52)
            .background(Color.ink, in: .capsule)
            .shadow(color: .black.opacity(0.18), radius: 10, y: 8)
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .onAppear { AccessibilityNotification.Announcement("Item removed").post() }
            .task {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled { batch.forgetRemovedItem() }
            }
            // Starts the four seconds again for another item.
            .id(removed.id)
        }
    }

    // MARK: Actions

    private func goToProblem(_ scroller: ScrollViewProxy) {
        guard let item = batch.firstItemWithProblem else { return }
        let part: ItemFields.Part = item.mainPhoto.hasProblem ? .mainPhoto : .extraPhotos
        batch.select(item)
        Task {
            // Gives that item time to appear.
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation { scroller.scrollTo(part, anchor: part == .mainPhoto ? .top : .center) }
        }
    }

    private func save() {
        let saving = Task {
            if await batch.save() { onSaved() }
        }
        // If that's not enough, the save stops and fails, ready to try again.
        let extraTime = ExtraTime { saving.cancel() }
        Task {
            await saving.value
            extraTime.end()
        }
    }
}

/// Keeps the app going for as long as iOS allows after they leave it, about 30 seconds.
@MainActor
private final class ExtraTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(onRunningOut: @escaping @MainActor () -> Void) {
        id = UIApplication.shared.beginBackgroundTask(withName: "Save items") { [weak self] in
            MainActor.assumeIsolated {
                onRunningOut()
                self?.end()
            }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
