import SwiftUI

@main
struct GeminiWebApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        GeminiWebView()
    }
}
