import SwiftUI

/// Middle column: tab bar on top, pass bar + channel config below that,
/// editor in the middle, status bar on the bottom.
struct EditorPane: View {
    @ObservedObject var workspace: Workspace
    @State private var cursorLine: Int = 1
    @State private var cursorColumn: Int = 1
    @State private var externalReplaceToken: Int = 0
    @State private var lastDocID: UUID? = nil
    @State private var showChannelConfig: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            TabBarView(workspace: workspace)
            Divider().background(Color.black)
            if let doc = workspace.activeDocument {
                if let snap = workspace.diffingAgainst {
                    DiffView(
                        oldText: snap.text,
                        newText: doc.text,
                        oldLabel: "\(doc.displayName) · \(snap.relativeAge)",
                        newLabel: "\(doc.displayName) · current",
                        onRestore: {
                            doc.revert(to: snap)
                            workspace.diffingAgainst = nil
                        },
                        onClose: { workspace.diffingAgainst = nil }
                    )
                } else {
                    passBar(for: doc)
                    Divider().background(Color.black)
                    if showChannelConfig {
                        channelConfigPanel(for: doc)
                        Divider().background(Color.black)
                    }
                    editor(for: doc)
                    if doc.compileError != nil {
                        Divider().background(Color.black)
                        errorPanel(for: doc)
                    }
                }
                Divider().background(Color.black)
                statusBar(for: doc)
            } else {
                emptyState
            }
        }
        .background(Color(white: 0.118))
    }

    // MARK: - Pass bar

    @ViewBuilder
    private func passBar(for doc: ShaderDocument) -> some View {
        HStack(spacing: 0) {
            ForEach(PassType.renderOrder, id: \.self) { pass in
                if doc.enabledPasses.contains(pass) {
                    passTab(pass, doc: doc)
                }
            }

            // Add buffer pass menu
            if doc.enabledPasses.count < PassType.allCases.count {
                Menu {
                    ForEach(PassType.bufferPasses, id: \.self) { pass in
                        if !doc.enabledPasses.contains(pass) {
                            Button("Add \(pass.rawValue)") {
                                doc.addPass(pass)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(.white.opacity(0.5))
                        .frame(width: 24, height: 24)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 28)
                .help("Add buffer pass")
            }

            Spacer(minLength: 0)

            // Channel config toggle
            Button {
                showChannelConfig.toggle()
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 10))
                    .foregroundColor(showChannelConfig ? Color(red: 0.31, green: 0.76, blue: 1.0) : .white.opacity(0.5))
            }
            .buttonStyle(.plain)
            .padding(.trailing, 8)
            .help("Toggle channel configuration")
        }
        .frame(height: 26)
        .background(Color(white: 0.15))
    }

    @ViewBuilder
    private func passTab(_ pass: PassType, doc: ShaderDocument) -> some View {
        let isActive = doc.activePass == pass

        HStack(spacing: 4) {
            Text(pass == .image ? "Image" : pass.shortName)
                .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                .foregroundColor(isActive ? .white : .white.opacity(0.6))

            if pass != .image {
                Button {
                    doc.removePass(pass)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.white.opacity(0.4))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(isActive ? Color(white: 0.118) : Color.clear)
        .overlay(
            Rectangle()
                .fill(isActive ? Color(red: 0.31, green: 0.76, blue: 1.0) : Color.clear)
                .frame(height: 1.5),
            alignment: .bottom
        )
        .contentShape(Rectangle())
        .onTapGesture {
            doc.switchToPass(pass)
            externalReplaceToken &+= 1
        }
    }

    // MARK: - Channel config

    @ViewBuilder
    private func channelConfigPanel(for doc: ShaderDocument) -> some View {
        let pass = doc.activePass
        let channelBindings = doc.channels[pass] ?? [.none, .none, .none, .none]

        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Text("Channels for \(pass.rawValue)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.7))
                Spacer()
            }
            .padding(.horizontal, 10)

            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { idx in
                    channelPicker(doc: doc, pass: pass, index: idx, current: channelBindings[idx])
                }
                Spacer()
            }
            .padding(.horizontal, 10)
        }
        .padding(.vertical, 6)
        .background(Color(white: 0.13))
    }

    @ViewBuilder
    private func channelPicker(doc: ShaderDocument, pass: PassType, index: Int, current: ChannelInput) -> some View {
        Menu {
            Button("None") { doc.setChannel(index, for: pass, to: .none) }
            Divider()
            ForEach(PassType.bufferPasses, id: \.self) { bufferPass in
                if doc.enabledPasses.contains(bufferPass) {
                    Button(bufferPass.rawValue) {
                        doc.setChannel(index, for: pass, to: .buffer(bufferPass))
                    }
                }
            }
            Divider()
            Button("Load Texture\u{2026}") {
                loadTextureFile(doc: doc, pass: pass, index: index)
            }
        } label: {
            HStack(spacing: 4) {
                Text("ch\(index)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.white.opacity(0.5))
                Text(current.displayName)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.8))
                    .lineLimit(1)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(white: 0.18))
            .cornerRadius(4)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private func loadTextureFile(doc: ShaderDocument, pass: PassType, index: Int) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .bmp]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        doc.setChannel(index, for: pass, to: .texture(url))
    }

    // MARK: - Editor

    @ViewBuilder
    private func editor(for doc: ShaderDocument) -> some View {
        CodeEditor(
            text: Binding(
                get: { doc.text },
                set: { doc.text = $0 }
            ),
            externalReplaceToken: externalReplaceToken,
            onCursorChange: { line, col in
                cursorLine = line
                cursorColumn = col
            }
        )
        .onChange(of: workspace.activeDocumentID) { _ in
            externalReplaceToken &+= 1
            lastDocID = workspace.activeDocumentID
        }
    }

    // MARK: - Status bar

    private func statusBar(for doc: ShaderDocument) -> some View {
        HStack(spacing: 12) {
            if let err = doc.compileError {
                Label("Compile error", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.white)
                    .help(err)
            } else {
                Label("Compiled \(Int(doc.compileMillis))ms", systemImage: "checkmark.seal.fill")
                    .font(.system(size: 11))
                    .foregroundColor(.white)
            }
            Spacer()

            if doc.enabledPasses.count > 1 {
                Text("\(doc.enabledPasses.count) passes")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.85))
            }

            Text("GLSL · UTF-8 · LF")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.85))
            Text("Ln \(cursorLine), Col \(cursorColumn)")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.85))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(doc.compileError == nil
                    ? Color(red: 0.0, green: 0.48, blue: 0.8)
                    : Color(red: 0.7, green: 0.18, blue: 0.18))
    }

    // MARK: - Error panel

    private func errorPanel(for doc: ShaderDocument) -> some View {
        let cleaned = Self.cleanMetalError(doc.compileError ?? "")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(Color(red: 1.0, green: 0.35, blue: 0.35))
                Text("Problems")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color(white: 0.15))

            ScrollView {
                Text(cleaned)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color(red: 1.0, green: 0.55, blue: 0.55))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
            }
            .frame(maxHeight: 120)
        }
        .background(Color(white: 0.1))
    }

    /// SPIRV-Cross MSL wrapper line count (vertex + uniforms + helpers); approximate for Metal `program_source` remap.
    private static let generatedMSLHeaderLines = 80

    static func cleanMetalError(_ raw: String) -> String {
        if raw.contains("GLSL compilation failed") || raw.contains("SPIRV-Cross") {
            return raw
        }
        let lines = raw.components(separatedBy: "\n")
        let mapped = lines.map { line -> String in
            guard let match = line.range(of: #"program_source:(\d+):(\d+)"#, options: .regularExpression) else {
                return line
            }
            let fragment = String(line[match])
            let parts = fragment.split(separator: ":")
            guard parts.count >= 3, let metalLine = Int(parts[1]) else { return line }
            let userLine = max(metalLine - generatedMSLHeaderLines, 1)
            return line.replacingCharacters(
                in: match,
                with: "line \(userLine):\(parts[2])"
            )
        }
        return mapped.joined(separator: "\n")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 32))
                .foregroundColor(.white.opacity(0.25))
            Text("No file open")
                .font(.system(size: 13))
                .foregroundColor(.white.opacity(0.5))
            Text("Open a folder, or press \u{2318}N to create a shader.")
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.35))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
