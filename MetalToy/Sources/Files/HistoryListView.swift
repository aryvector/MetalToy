import SwiftUI

struct HistoryListView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let doc = workspace.activeDocument {
                if doc.snapshots.isEmpty {
                    VStack(spacing: 4) {
                        Text("No history yet")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.7))
                        Text("Save (\u{2318}S) to create a version.")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.5))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(10)
                } else {
                    ForEach(doc.snapshots) { snap in
                        SnapshotRow(workspace: workspace, doc: doc, snapshot: snap)
                    }
                }
            } else {
                Text("Open a file to see history.")
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.5))
                    .padding(10)
            }
        }
    }
}

private struct SnapshotRow: View {
    @ObservedObject var workspace: Workspace
    let doc: ShaderDocument
    let snapshot: Snapshot

    private var isDiffing: Bool {
        workspace.diffingAgainst?.id == snapshot.id
    }

    var body: some View {
        Button {
            if isDiffing {
                workspace.diffingAgainst = nil
            } else {
                workspace.diffingAgainst = snapshot
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.55))
                    Text(snapshot.relativeAge)
                        .font(.system(size: 11))
                        .foregroundColor(.white.opacity(0.85))
                    Spacer()
                }
                Text(timestampLine)
                    .font(.system(size: 10))
                    .foregroundColor(.white.opacity(0.45))
                    .padding(.leading, 16)
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isDiffing ? Color(red: 0.035, green: 0.278, blue: 0.443) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Compare with Current") {
                workspace.diffingAgainst = snapshot
            }
            Button("Revert to This Version") {
                doc.revert(to: snapshot)
                workspace.diffingAgainst = nil
            }
        }
    }

    private var timestampLine: String {
        let f = DateFormatter()
        f.dateStyle = .short
        f.timeStyle = .medium
        return f.string(from: snapshot.timestamp)
    }
}
