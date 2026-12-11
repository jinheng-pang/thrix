import PhotosUI
import SwiftUI

/// An item's main photo, and a way to replace it if it fails the photo check.
struct MainPhotoField: View {
    let item: NewItem
    let batch: Batch

    @State private var isOpeningCamera = false
    @State private var isOpeningLibrary = false
    @State private var pick: PhotosPickerItem?

    var body: some View {
        VStack(spacing: 14) {
            photo
            if case .failed(let problem) = item.mainPhoto.check { problemCard(problem) }
        }
        .camera(isOpening: $isOpeningCamera) { batch.replacePhoto(of: item, withShot: $0) }
        .photosPicker(
            isPresented: $isOpeningLibrary, selection: $pick, matching: .images,
            // Says which photo it is, to compare with the rest of the batch. Doesn't ask for access.
            photoLibrary: .shared()
        )
        .onChange(of: pick) { _, pick in
            guard let pick else { return }
            batch.replacePhoto(of: item, with: pick)
            self.pick = nil
        }
    }

    private var photo: some View {
        Color.blank
            .overlay {
                if let loaded = item.mainPhoto.loaded {
                    Image(uiImage: loaded.preview)
                        .resizable()
                        .scaledToFill()
                        .accessibilityLabel("Main photo")
                }
            }
            .frame(height: 330)
            .clipShape(.rect(cornerRadius: 24))
            .overlay {
                RoundedRectangle(cornerRadius: 24)
                    .strokeBorder(item.mainPhoto.hasProblem ? Color.danger : .white, lineWidth: 4)
            }
            .overlay(alignment: .topLeading) { badge.padding(12) }
            .background {
                RoundedRectangle(cornerRadius: 24).fill(.white)
                    .shadow(color: .black.opacity(0.06), radius: 5, y: 2)
            }
            // Otherwise the hidden edges of the photo can be tapped.
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var badge: some View {
        if item.mainPhoto.hasProblem {
            Text("!")
                .font(.manrope(18, .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Color.danger, in: .circle)
                .accessibilityLabel("Needs fixing")
        } else if item.mainPhoto.check == .checking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking photo…").font(.manrope(12, .bold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(.white.opacity(0.92), in: .capsule)
            .accessibilityElement(children: .combine)
        }
    }

    private func problemCard(_ problem: PhotoProblem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ProblemLine(text: problem.message, font: .label)
            PhotoSourceMenu(
                isOpeningCamera: $isOpeningCamera, isOpeningLibrary: $isOpeningLibrary
            ) {
                BusyLabel("Replace photo", isBusy: item.isReplacingPhoto)
                    .font(.manrope(14, .bold))
                    .foregroundStyle(item.isReplacingPhoto ? Color.muted : .white)
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(item.isReplacingPhoto ? Color.off : .ink, in: .capsule)
            }
            .disabled(item.isReplacingPhoto)
            if let problem = item.replaceProblem { ProblemLine(text: problem.message) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.white, in: .rect(cornerRadius: 20))
    }
}
