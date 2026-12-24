import SwiftUI

@main
struct PersonalAssistantApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(\.locale, Locale(identifier: "ko_KR"))
        }
    }
}
