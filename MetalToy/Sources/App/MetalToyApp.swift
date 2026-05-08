import SwiftUI

@main
struct MetalToyApp: App {
    @StateObject private var workspace = Workspace()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(workspace)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.titleBar)
        .commands {
            // File menu wiring. The Save command lives in ContentView so it
            // can target the active document directly via the workspace.
            CommandGroup(replacing: .newItem) {
                Button("New Shader") { workspace.newShader() }
                    .keyboardShortcut("n", modifiers: .command)
                Button("Open Folder…") { openFolder() }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Divider()
                Button("Save") { workspace.saveActive() }
                    .keyboardShortcut("s", modifiers: .command)
                Button("Close Tab") {
                    if let d = workspace.activeDocument { workspace.closeTab(d) }
                }
                .keyboardShortcut("w", modifiers: .command)
            }
        }
    }

    private func openFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            workspace.openFolder(url)
        }
    }
}
