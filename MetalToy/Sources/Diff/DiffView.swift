import SwiftUI

struct DiffView: View {
    let oldText: String
    let newText: String
    let oldLabel: String
    let newLabel: String
    var onRestore: (() -> Void)? = nil
    var onClose: (() -> Void)? = nil

    private var rows: [DiffRow] { LineDiff.compute(old: oldText, new: newText) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(oldLabel)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Divider().frame(height: 20)
                Text(newLabel)
                    .font(.system(size: 11))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if onRestore != nil || onClose != nil {
                    HStack(spacing: 6) {
                        if let onRestore {
                            Button("Restore", action: onRestore)
                                .controlSize(.small)
                        }
                        if let onClose {
                            Button("Close", action: onClose)
                                .controlSize(.small)
                        }
                    }
                    .font(.system(size: 11))
                    .padding(.trailing, 10)
                }
            }
            .background(Color(white: 0.18))

            Divider().background(Color.black)

            ScrollView([.vertical]) {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        HStack(spacing: 0) {
                            DiffSideRow(side: .left, row: row)
                            Divider().background(Color.black)
                            DiffSideRow(side: .right, row: row)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(white: 0.118))
        }
    }
}

private struct DiffSideRow: View {
    enum Side { case left, right }
    let side: Side
    let row: DiffRow

    private var lineInfo: (number: Int, text: String)? {
        side == .left ? row.oldLine : row.newLine
    }

    private var background: Color {
        switch (side, row.kind) {
        case (.left, .removed), (.left, .modified):
            return Color(red: 0.36, green: 0.13, blue: 0.13).opacity(0.45)
        case (.right, .added), (.right, .modified):
            return Color(red: 0.10, green: 0.30, blue: 0.13).opacity(0.45)
        case (_, .unchanged):
            return Color.clear
        default:
            return Color(white: 0.118)
        }
    }

    private var marker: String {
        guard lineInfo != nil else { return " " }
        switch (side, row.kind) {
        case (.left, .removed), (.left, .modified): return "\u{2212}"
        case (.right, .added), (.right, .modified): return "+"
        default: return " "
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            Text(lineInfo.map { "\($0.number)" } ?? "")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.4))
                .frame(width: 38, alignment: .trailing)
                .padding(.trailing, 6)

            Text(marker)
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.white.opacity(0.7))
                .frame(width: 14)

            Text(lineInfo?.text ?? " ")
                .font(.system(size: 12, design: .monospaced))
                .foregroundColor(.white.opacity(0.85))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
                .padding(.vertical, 1)
                .lineLimit(1)
        }
        .background(background)
    }
}
