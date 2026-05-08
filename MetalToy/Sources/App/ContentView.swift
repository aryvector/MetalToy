import SwiftUI

/// The three-column layout: sidebar | editor | preview. NavigationSplitView
/// would give us collapsible sidebars for free, but it imposes a styling we
/// don't want — so we hand-roll with HStack + Divider.
struct ContentView: View {
    @EnvironmentObject var workspace: Workspace
    @State private var shortcutInstalled = false

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(workspace: workspace)
                .frame(width: 220)
            Divider().background(Color.black)
            EditorPane(workspace: workspace)
                .frame(minWidth: 320)
                .layoutPriority(1)
            Divider().background(Color.black)
            PreviewPane(workspace: workspace)
                .frame(minWidth: 320)
                .layoutPriority(1)
        }
        .frame(minWidth: 1000, minHeight: 600)
        .background(Color(white: 0.118))
        .onAppear {
            guard !shortcutInstalled else { return }
            shortcutInstalled = true
            installSaveShortcut()
        }
        .focusable()
    }

    private func installSaveShortcut() {
        // We use NSEvent.addLocalMonitorForEvents to intercept ⌘S regardless
        // of which subview has focus. SwiftUI's .keyboardShortcut requires a
        // visible button, which we don't want cluttering the UI. Note: ⌘S is
        // also bound through the File menu in MetalToyApp; this monitor is a
        // belt-and-suspenders for cases where the menu loses focus context.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "s" {
                workspace.saveActive()
                return nil
            }
            return event
        }
    }
}

#Preview {
    ContentView()
}
