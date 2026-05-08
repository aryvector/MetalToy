import SwiftUI
import AppKit

struct TabBarView: View {
    @ObservedObject var workspace: Workspace

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(workspace.openDocuments) { doc in
                    TabItem(workspace: workspace, doc: doc)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 30)
        .background(Color(white: 0.176))
    }
}

private struct TabItem: View {
    @ObservedObject var workspace: Workspace
    @ObservedObject var doc: ShaderDocument

    private var isActive: Bool { workspace.activeDocument?.id == doc.id }

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 10))
                    .foregroundColor(Color(red: 0.31, green: 0.76, blue: 1.0))
                Text(doc.displayName)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(isActive ? 1.0 : 0.7))
                if doc.isDirty {
                    Circle()
                        .fill(Color.white.opacity(0.85))
                        .frame(width: 8, height: 8)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { workspace.activate(doc) }

            Button {
                workspace.closeTab(doc)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(.white.opacity(0.6))
                    .frame(width: 14, height: 14)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(isActive ? Color(white: 0.118) : Color.clear)
        .overlay(
            Rectangle()
                .fill(Color.black.opacity(0.4))
                .frame(width: 0.5),
            alignment: .trailing
        )
        .overlay(
            Rectangle()
                .fill(isActive ? Color(red: 0.31, green: 0.76, blue: 1.0) : Color.clear)
                .frame(height: 1.5),
            alignment: .top
        )
        .overlay(
            MiddleClickView {
                workspace.closeTab(doc)
            }
        )
    }
}

// MARK: - Middle-click support via NSViewRepresentable

/// An invisible NSView overlay that intercepts `otherMouseDown` (mouse
/// button 3, i.e. middle-click) and fires a closure. SwiftUI has no
/// built-in gesture for non-primary/secondary mouse buttons, so we drop
/// down to AppKit for this.
private struct MiddleClickView: NSViewRepresentable {
    var onMiddleClick: () -> Void

    func makeNSView(context: Context) -> MiddleClickNSView {
        let view = MiddleClickNSView()
        view.onMiddleClick = onMiddleClick
        return view
    }

    func updateNSView(_ nsView: MiddleClickNSView, context: Context) {
        nsView.onMiddleClick = onMiddleClick
    }
}

private final class MiddleClickNSView: NSView {
    var onMiddleClick: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let event = NSApp.currentEvent, event.type == .otherMouseDown {
            return super.hitTest(point)
        }
        return nil
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 {
            onMiddleClick?()
        } else {
            super.otherMouseDown(with: event)
        }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}
