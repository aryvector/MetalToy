import SwiftUI

struct FileTreeView: View {
    @ObservedObject var workspace: Workspace

    static let shaderExtensions: Set<String> = ["glsl", "frag", "fs", "shader", "metal", "msl"]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let root = workspace.rootURL {
                FolderRow(workspace: workspace, url: root, depth: 0)
                    .id(root)
            } else {
                Button("Open Folder\u{2026}") { pickFolder() }
                    .buttonStyle(.borderless)
                    .foregroundColor(.white.opacity(0.7))
                    .font(.system(size: 12))
                    .padding(10)
            }
        }
        .padding(.vertical, 4)
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            workspace.openFolder(url)
        }
    }

    static func isShaderFile(_ url: URL) -> Bool {
        shaderExtensions.contains(url.pathExtension.lowercased())
    }
}

private struct FolderRow: View {
    @ObservedObject var workspace: Workspace
    let url: URL
    let depth: Int

    @State private var children: [URL] = []

    private var isExpanded: Bool { workspace.expandedFolders.contains(url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if isExpanded {
                    workspace.expandedFolders.remove(url)
                } else {
                    workspace.expandedFolders.insert(url)
                    loadChildren()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9))
                        .foregroundColor(.white.opacity(0.5))
                        .frame(width: 10)
                    Image(systemName: "folder.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Color(red: 0.55, green: 0.78, blue: 0.97))
                    Text(url.lastPathComponent)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.85))
                    Spacer()
                }
                .padding(.leading, CGFloat(8 + depth * 12))
                .padding(.vertical, 3)
                .padding(.trailing, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("New File") {
                    workspace.newShader()
                }
                Divider()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: url.path)
                }
            }

            if isExpanded {
                ForEach(children, id: \.self) { child in
                    if isDirectory(child) {
                        FolderRow(workspace: workspace, url: child, depth: depth + 1)
                    } else {
                        FileRow(workspace: workspace, url: child, depth: depth + 1)
                    }
                }
            }
        }
        .onAppear {
            if isExpanded { loadChildren() }
        }
        .onChange(of: workspace.fileTreeRefreshToken) { _ in
            if isExpanded { loadChildren() }
        }
    }

    private func loadChildren() {
        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
            )
        } catch {
            NSLog("MetalToy: contentsOfDirectory failed for %@: %@", url.path, "\(error)")
            return
        }
        let sorted = entries.sorted { a, b in
            let aDir = isDirectory(a), bDir = isDirectory(b)
            if aDir != bDir { return aDir }
            return a.lastPathComponent.localizedCaseInsensitiveCompare(b.lastPathComponent) == .orderedAscending
        }
        children = sorted.filter { url in
            isDirectory(url) || FileTreeView.isShaderFile(url)
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }
}

private struct FileRow: View {
    @ObservedObject var workspace: Workspace
    let url: URL
    let depth: Int

    private var isActive: Bool {
        workspace.activeDocument?.url == url
    }

    private var isSelected: Bool {
        workspace.selectedURLs.contains(url)
    }

    private var isRenaming: Bool {
        workspace.renamingURL == url
    }

    private var rowBackground: Color {
        if isActive { return Color(red: 0.035, green: 0.278, blue: 0.443) }
        if isSelected { return Color(white: 0.25) }
        return Color.clear
    }

    private var selectedCount: Int {
        workspace.selectedURLs.count
    }

    var body: some View {
        HStack(spacing: 4) {
            Spacer().frame(width: 10)
            Image(systemName: "doc.text")
                .font(.system(size: 11))
                .foregroundColor(Color(red: 0.31, green: 0.76, blue: 1.0))

            if isRenaming {
                RenameField(
                    initialName: url.lastPathComponent,
                    onCommit: { newName in
                        workspace.renamingURL = nil
                        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty, trimmed != url.lastPathComponent else { return }
                        workspace.renameFile(url, to: trimmed)
                    },
                    onCancel: {
                        workspace.renamingURL = nil
                    }
                )
                .frame(height: 16)
            } else {
                Text(url.lastPathComponent)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(isActive || isSelected ? 1.0 : 0.85))
            }

            Spacer()
        }
        .padding(.leading, CGFloat(8 + depth * 12))
        .padding(.vertical, 3)
        .padding(.trailing, 8)
        .background(rowBackground)
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.handleFileClick(url)
        }
        .contextMenu {
            if selectedCount > 1 && isSelected {
                Button("Open \(selectedCount) Files") {
                    for u in workspace.selectedURLs { workspace.openFile(u) }
                }
                Divider()
                Button("Delete \(selectedCount) Files") {
                    let alert = NSAlert()
                    alert.messageText = "Delete \(selectedCount) files?"
                    alert.informativeText = "This will move the files to the Trash."
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "Delete")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn {
                        workspace.deleteSelectedFiles()
                    }
                }
                Divider()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(Array(workspace.selectedURLs))
                }
            } else {
                Button("Open") {
                    workspace.openFile(url)
                }
                Divider()
                Button("Rename") {
                    workspace.renamingURL = url
                }
                .keyboardShortcut(.return, modifiers: [])
                Button("Delete") {
                    let alert = NSAlert()
                    alert.messageText = "Delete \"\(url.lastPathComponent)\"?"
                    alert.informativeText = "This will move the file to the Trash."
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "Delete")
                    alert.addButton(withTitle: "Cancel")
                    if alert.runModal() == .alertFirstButtonReturn {
                        workspace.deleteFile(url)
                    }
                }
                Divider()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            }
        }
    }
}

// MARK: - Rename text field (AppKit-backed for text selection control)

private struct RenameField: NSViewRepresentable {
    let initialName: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.font = NSFont.systemFont(ofSize: 12)
        field.isBezeled = false
        field.drawsBackground = false
        field.textColor = .white
        field.focusRingType = .none
        field.stringValue = initialName
        field.delegate = context.coordinator
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel

        DispatchQueue.main.async {
            field.window?.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                let name = initialName as NSString
                let ext = name.pathExtension
                if !ext.isEmpty {
                    let nameLen = name.length - ext.count - 1
                    editor.selectedRange = NSRange(location: 0, length: nameLen)
                } else {
                    editor.selectAll(nil)
                }
            }
        }
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.onCommit = onCommit
        context.coordinator.onCancel = onCancel
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onCommit: ((String) -> Void)?
        var onCancel: (() -> Void)?

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onCommit?(control.stringValue)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                onCancel?()
                return true
            }
            return false
        }
    }
}
