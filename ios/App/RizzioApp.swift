import SwiftUI

@main
struct RizzioApp: App {
    /// "system", "light" or "dark", chosen in Setup.
    @AppStorage("appearance") private var appearance = "system"

    init() {
        // Standard iOS navigation titles: custom bar styling hid the large titles.
        // Automated UI tests point the app at a local test server with a fixed user.
        let env = ProcessInfo.processInfo.environment
        if let server = env["RIZZIO_UITEST_SERVER"], let token = env["RIZZIO_UITEST_TOKEN"] {
            let store = SharedStore.shared
            store.serverURL = server
            store.appToken = token
            store.persona = .default
            store.latestBatch = nil
            store.engine = .premium
            store.lastError = nil
            store.lastErrorAt = nil
            UserDefaults.standard.set(env["RIZZIO_UITEST_APPEARANCE"] ?? "light", forKey: "appearance")
            if env["RIZZIO_UITEST_ONBOARDING"] == "1" { UserDefaults.standard.set(false, forKey: "onboarded") }
            // A set of replies as if from a Back Tap, so Home and the Replies screen have something to show.
            if let json = env["RIZZIO_UITEST_BATCH"], let data = json.data(using: .utf8) {
                store.latestBatch = try? JSONDecoder().decode(SuggestionBatch.self, from: data)
            }
        }
        Theme.applySerifTitles()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .tint(Theme.accent)
                .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        }
    }
}
