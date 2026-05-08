import Foundation

/// One row in a side-by-side diff. Either side may be nil if the line was
/// added (left nil) or deleted (right nil). For unchanged lines both sides
/// hold the same text.
struct DiffRow: Identifiable {
    enum Kind { case unchanged, added, removed, modified }
    let id = UUID()
    let oldLine: (number: Int, text: String)?
    let newLine: (number: Int, text: String)?
    let kind: Kind
}

enum LineDiff {

    /// Compute a side-by-side diff between two texts. Uses LCS on lines. For
    /// shader files (typically a few hundred lines) this is plenty fast — O(n*m)
    /// memory and time. We pad sides with nil so the rows align visually.
    static func compute(old: String, new: String) -> [DiffRow] {
        let oldLines = old.components(separatedBy: "\n")
        let newLines = new.components(separatedBy: "\n")
        let table = lcsTable(oldLines, newLines)
        var rows: [DiffRow] = []

        // Walk back through the LCS table, emitting unchanged / added / removed
        // rows. Reverse at the end since we're building bottom-up.
        var i = oldLines.count, j = newLines.count
        while i > 0 && j > 0 {
            if oldLines[i - 1] == newLines[j - 1] {
                rows.append(DiffRow(
                    oldLine: (i, oldLines[i - 1]),
                    newLine: (j, newLines[j - 1]),
                    kind: .unchanged
                ))
                i -= 1; j -= 1
            } else if table[i - 1][j] >= table[i][j - 1] {
                rows.append(DiffRow(
                    oldLine: (i, oldLines[i - 1]),
                    newLine: nil,
                    kind: .removed
                ))
                i -= 1
            } else {
                rows.append(DiffRow(
                    oldLine: nil,
                    newLine: (j, newLines[j - 1]),
                    kind: .added
                ))
                j -= 1
            }
        }
        while i > 0 {
            rows.append(DiffRow(oldLine: (i, oldLines[i - 1]), newLine: nil, kind: .removed))
            i -= 1
        }
        while j > 0 {
            rows.append(DiffRow(oldLine: nil, newLine: (j, newLines[j - 1]), kind: .added))
            j -= 1
        }
        rows.reverse()

        // Coalesce adjacent removed/added pairs into "modified" rows. This
        // lets the UI line them up on the same row instead of stacking
        // remove-then-add — exactly how VS Code presents single-line edits.
        return coalesce(rows)
    }

    /// Standard LCS DP. Returns an (n+1) x (m+1) table where table[i][j] is the
    /// LCS length of oldLines[0..<i] and newLines[0..<j].
    private static func lcsTable(_ a: [String], _ b: [String]) -> [[Int]] {
        let n = a.count, m = b.count
        var t = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in 1...max(n, 1) where i <= n {
            for j in 1...max(m, 1) where j <= m {
                if a[i - 1] == b[j - 1] { t[i][j] = t[i - 1][j - 1] + 1 }
                else { t[i][j] = max(t[i - 1][j], t[i][j - 1]) }
            }
        }
        return t
    }

    /// Pair adjacent removed/added runs so each row shows a left-side deletion
    /// next to its right-side replacement. Cleaner than two stacked rows.
    private static func coalesce(_ rows: [DiffRow]) -> [DiffRow] {
        var out: [DiffRow] = []
        var i = 0
        while i < rows.count {
            if rows[i].kind == .removed {
                var removed: [DiffRow] = []
                var added: [DiffRow] = []
                var j = i
                while j < rows.count && rows[j].kind == .removed {
                    removed.append(rows[j]); j += 1
                }
                while j < rows.count && rows[j].kind == .added {
                    added.append(rows[j]); j += 1
                }
                let pairs = max(removed.count, added.count)
                for k in 0..<pairs {
                    let l = k < removed.count ? removed[k].oldLine : nil
                    let r = k < added.count ? added[k].newLine : nil
                    let kind: DiffRow.Kind
                    if l != nil && r != nil { kind = .modified }
                    else if l == nil { kind = .added }
                    else { kind = .removed }
                    out.append(DiffRow(oldLine: l, newLine: r, kind: kind))
                }
                i = j
            } else {
                out.append(rows[i]); i += 1
            }
        }
        return out
    }
}
