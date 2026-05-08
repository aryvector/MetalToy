import SwiftUI

/// Left column. Two stacked sections, mimicking VS Code's sidebar pattern:
/// EXPLORER (file tree) and HISTORY (snapshots for the active file). Each
/// section has a sticky header.
struct SidebarView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            sectionHeader("Explorer", trailing: {
                Button {
                    workspace.newShader()
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundColor(.white.opacity(0.65))
                .help("New shader")
            })

            ScrollView {
                FileTreeView(workspace: workspace)
                    .frame(maxWidth: .infinity)
            }

            Divider().background(Color.black)

            sectionHeader("History", trailing: { EmptyView() })

            ScrollView {
                HistoryListView(workspace: workspace)
            }
            .frame(minHeight: 120, maxHeight: 220)
            .background(Color(white: 0.145))
        }
        .frame(minWidth: 180)
        .background(Color(white: 0.145))
    }

    private func sectionHeader<Trailing: View>(_ title: String,
                                                @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.5)
                .foregroundColor(.white.opacity(0.55))
            Spacer()
            trailing()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(white: 0.176))
    }
}
