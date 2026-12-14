import Testing
import UIKit
@testable import Thrix

@MainActor
struct PhotoGridTests {
    private let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    private let grid = PhotoGridUIView(level: .three, position: PhotoGridPosition(), jumpToTopCount: 0)

    init() {
        grid.frame = window.bounds
        window.addSubview(grid)
        window.isHidden = false
        grid.items = (0..<64).map { _ in Item(id: UUID(), batch: UUID(), haul: UUID(), mainPhoto: UUID(), loggedAt: .now) }
        grid.layoutIfNeeded()
    }

    @Test(arguments: ["Zoom in", "Zoom out"])
    func voiceOverStaysOnTheSamePhotoWhenZooming(_ name: String) throws {
        grid.contentOffset.y = 900
        grid.layoutIfNeeded()
        // The top left photo on screen.
        let focused = try #require(grid.indexPathsForVisibleItems.min())
        let tile = try #require(grid.cellForItem(at: focused))
        let action = try #require(tile.accessibilityCustomActions?.first { $0.name == name })

        _ = action.actionHandler?(action)

        #expect(grid.cellForItem(at: focused) === tile)
    }
}
