import SwiftUI
import AppKit

@main
struct TrackPoolApp: App {
    @State private var library = Library()
    @State private var player = PreviewPlayer()

    init() {
        // Needed when launched as a bare executable (e.g. `swift run`); harmless inside the .app bundle.
        NSApplication.shared.setActivationPolicy(.regular)
        DispatchQueue.main.async { NSApplication.shared.activate(ignoringOtherApps: true) }
    }

    var body: some Scene {
        Window("TrackPool", id: "main") {
            ContentView()
                .environment(library)
                .environment(player)
                .frame(minWidth: 820, minHeight: 560)
        }
        // Make the window itself refuse to shrink below the content's minimum, instead of clipping it.
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Rescan Library") { library.scan() }
                    .keyboardShortcut("r", modifiers: [.command])
                    .disabled(library.isScanning || library.roots.isEmpty)
            }
        }

        Settings {
            SettingsView()
                .environment(library)
        }
    }
}
