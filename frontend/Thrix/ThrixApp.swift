import SwiftUI

@main
struct ThrixApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var session = Session(
        cognito: .live,
        keychain: PhoneKeychain(),
        settings: .standard,
        folders: [
            .documentsDirectory, .applicationSupportDirectory, .cachesDirectory, .temporaryDirectory,
        ])

    init() {
        Font.registerManrope()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let account = session.account {
                    MainView(account: account, collection: .live(session: session))
                } else {
                    SignInView()
                }
            }
            .environment(session)
            .tint(.ink)
        }
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active {
                Task { await session.resume() }
            }
        }
    }
}
