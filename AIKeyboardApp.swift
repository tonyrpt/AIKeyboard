
import SwiftUI

@main
struct AIKeyboardApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "keyboard")
                .font(.system(size: 60))
                .foregroundColor(.blue)

            Text("AI Reply Keyboard")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text("Your intelligent communication assistant.")
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)

            Button("Enable Keyboard") {
                if let url = URL(
                    string: UIApplication.openSettingsURLString
                ) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .padding()
    }
}
