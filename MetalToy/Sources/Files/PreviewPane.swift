import SwiftUI

/// Right column: playback controls + the live Metal preview.
struct PreviewPane: View {
    @ObservedObject var workspace: Workspace
    @State private var isPaused: Bool = false
    @State private var resetToken: Int = 0
    @State private var stepToken: Int = 0
    @State private var fps: Double = 0

    var body: some View {
        VStack(spacing: 0) {
            controlsBar
            Divider().background(Color.black)
            if let doc = workspace.activeDocument {
                ShaderPreviewView(
                    passSources: doc.allPassSources,
                    enabledPasses: doc.enabledPasses,
                    channels: doc.channels,
                    isPaused: isPaused,
                    resetToken: resetToken,
                    stepToken: stepToken,
                    onCompileResult: { result in
                        switch result {
                        case .success(let ms):
                            doc.compileError = nil
                            doc.compileMillis = ms
                        case .failure(let err):
                            doc.compileError = (err as NSError).localizedDescription
                        }
                    },
                    onFPS: { fps = $0 }
                )
            } else {
                Color(white: 0.094)
            }
        }
        .background(Color(white: 0.094))
    }

    private var controlsBar: some View {
        HStack(spacing: 8) {
            Button { isPaused.toggle() } label: {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .frame(width: 16)
            }
            .help(isPaused ? "Play" : "Pause")

            Button { resetToken &+= 1 } label: {
                Image(systemName: "arrow.counterclockwise")
            }
            .help("Restart from t = 0")

            Button { stepToken &+= 1 } label: {
                Image(systemName: "forward.frame")
            }
            .disabled(!isPaused)
            .help("Step one frame (paused only)")

            Divider().frame(height: 14)

            if let doc = workspace.activeDocument {
                Text(timeReadout(for: doc))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))
            }

            Spacer()

            HStack(spacing: 4) {
                Circle()
                    .fill(fps >= 55 ? Color.green : (fps >= 30 ? Color.yellow : Color.red))
                    .frame(width: 6, height: 6)
                Text("\(Int(fps.rounded())) fps")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.176))
    }

    private func timeReadout(for doc: ShaderDocument) -> String {
        return doc.compileError == nil ? "ready" : "shader error"
    }
}
