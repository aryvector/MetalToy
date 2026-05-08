import Foundation
import SwiftUI
import Combine

/// Top-level state. Owns the open folder, the list of open tabs, and tracks
/// which document is active. Pretty much the equivalent of VS Code's
/// "workspace + editor groups" but flattened to a single editor group since
/// we don't need split-pane code editing.
@MainActor
final class Workspace: ObservableObject {
    @Published var rootURL: URL? = nil
    @Published var openDocuments: [ShaderDocument] = []
    @Published var activeDocumentID: UUID? = nil

    /// Tracks which folders in the file tree are expanded. Persists across launches
    /// so reopening a project doesn't collapse everything.
    @Published var expandedFolders: Set<URL> = []

    /// Diff viewer state. When non-nil, the right-hand pane swaps out the live
    /// preview for a diff against this snapshot's text.
    @Published var diffingAgainst: Snapshot? = nil

    /// Bumped to force the file tree to reload its children.
    @Published var fileTreeRefreshToken: Int = 0

    /// The URL currently being renamed inline in the file tree.
    @Published var renamingURL: URL? = nil

    /// True when the user's last interaction was in the file tree (clicking a row).
    /// Cleared on mouse clicks elsewhere or when the user starts typing.
    var fileTreeFocused: Bool = false

    /// Multi-selection state for the file tree.
    @Published var selectedURLs: Set<URL> = []
    var lastClickedURL: URL?

    private var keyMonitor: Any?
    private var mouseMonitor: Any?

    func refreshFileTree() {
        fileTreeRefreshToken &+= 1
    }

    var activeDocument: ShaderDocument? {
        guard let id = activeDocumentID else { return nil }
        return openDocuments.first { $0.id == id }
    }

    // MARK: - Session restore

    private static let kFolderBookmark = "lastFolderBookmark"
    private static let kOpenFiles      = "lastOpenFiles"
    private static let kActiveFile     = "lastActiveFile"

    init() {
        restoreSession()
        installRenameMonitors()
    }

    private func installRenameMonitors() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 36 {
                if self.fileTreeFocused,
                   self.renamingURL == nil,
                   let activeURL = self.activeDocument?.url {
                    self.fileTreeFocused = false
                    self.renamingURL = activeURL
                    return nil
                }
            } else if self.fileTreeFocused {
                self.fileTreeFocused = false
            }
            return event
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.fileTreeFocused = false
            return event
        }
    }

    private func restoreSession() {
        let defaults = UserDefaults.standard

        if let bookmark = defaults.data(forKey: Self.kFolderBookmark) {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                openFolder(url)
                if isStale {
                    saveSession()
                }
            }
        }

        if let paths = defaults.stringArray(forKey: Self.kOpenFiles) {
            for path in paths {
                let url = URL(fileURLWithPath: path)
                if FileManager.default.fileExists(atPath: path) {
                    openFile(url)
                }
            }
        }

        if let activePath = defaults.string(forKey: Self.kActiveFile) {
            if let doc = openDocuments.first(where: { $0.url.path == activePath }) {
                activeDocumentID = doc.id
            }
        }
    }

    func saveSession() {
        let defaults = UserDefaults.standard

        if let bookmark = rootBookmark {
            defaults.set(bookmark, forKey: Self.kFolderBookmark)
        } else {
            defaults.removeObject(forKey: Self.kFolderBookmark)
        }

        let paths = openDocuments.map { $0.url.path }
        defaults.set(paths, forKey: Self.kOpenFiles)

        if let active = activeDocument {
            defaults.set(active.url.path, forKey: Self.kActiveFile)
        } else {
            defaults.removeObject(forKey: Self.kActiveFile)
        }
    }

    // MARK: - Folder

    /// Bookmark data for the currently-open folder. Stored so that on
    /// subsequent reads of files inside the folder we can re-establish
    /// security-scoped access if the app is sandboxed.
    private var rootBookmark: Data? = nil
    private var rootSecurityScopeStarted = false

    func openFolder(_ url: URL) {
        // Stop any previous security scope before swapping roots.
        if rootSecurityScopeStarted, let old = rootURL {
            old.stopAccessingSecurityScopedResource()
            rootSecurityScopeStarted = false
        }

        // Begin security-scoped access. This is a no-op when sandboxing is
        // off, but required when it's on. Without it, contentsOfDirectory()
        // and reading files inside the folder all fail silently.
        let started = url.startAccessingSecurityScopedResource()
        rootSecurityScopeStarted = started

        // Stash a bookmark so later reads keep working across launches.
        rootBookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        rootURL = url
        expandedFolders = [url]
        refreshFileTree()
        saveSession()
    }

    // MARK: - Tabs

    /// Open a file as a tab. If it's already open, just activate it.
    /// Reads from disk lazily so opening a folder with 200 files is cheap.
    func openFile(_ url: URL) {
        if let existing = openDocuments.first(where: { $0.url == url }) {
            activeDocumentID = existing.id
            diffingAgainst = nil
            return
        }
        let text: String
        do {
            text = try String(contentsOf: url, encoding: .utf8)
        } catch {
            // Surface so the user can see what's happening in Console.app —
            // silent failures are the worst kind of UX.
            NSLog("MetalToy: openFile failed for %@: %@", url.path, "\(error)")
            return
        }
        let doc = ShaderDocument(url: url, text: text)
        openDocuments.append(doc)
        activeDocumentID = doc.id
        diffingAgainst = nil
        saveSession()
    }

    func closeTab(_ doc: ShaderDocument) {
        guard let idx = openDocuments.firstIndex(where: { $0.id == doc.id }) else { return }
        openDocuments.remove(at: idx)
        if activeDocumentID == doc.id {
            // Activate the neighbour, mimicking VS Code's tab-close behaviour.
            if idx < openDocuments.count {
                activeDocumentID = openDocuments[idx].id
            } else if let last = openDocuments.last {
                activeDocumentID = last.id
            } else {
                activeDocumentID = nil
            }
            diffingAgainst = nil
        }
        saveSession()
    }

    func activate(_ doc: ShaderDocument) {
        activeDocumentID = doc.id
        diffingAgainst = nil
        saveSession()
    }

    // MARK: - Save

    func saveActive() {
        guard let doc = activeDocument else { return }
        do {
            try doc.save()
            objectWillChange.send()
        }
        catch { NSLog("save failed: \(error)") }
    }

    // MARK: - New file

    func newShader() {
        let dir = rootURL ?? FileManager.default.temporaryDirectory

        let alert = NSAlert()
        alert.messageText = "New Shader"
        alert.informativeText = "Enter a name and choose a template:"
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")

        let accessory = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 56))

        let field = NSTextField(frame: NSRect(x: 0, y: 32, width: 280, height: 24))
        field.placeholderString = "shader.glsl"
        field.stringValue = nextUntitledName(in: dir)

        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 280, height: 26), pullsDown: false)
        for t in ShaderTemplate.allCases { popup.addItem(withTitle: t.displayName) }
        popup.selectItem(at: 0)

        accessory.addSubview(field)
        accessory.addSubview(popup)
        alert.accessoryView = accessory
        alert.window.initialFirstResponder = field

        guard alert.runModal() == .alertFirstButtonReturn else { return }

        var name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = nextUntitledName(in: dir) }
        if !name.hasSuffix(".glsl") { name += ".glsl" }

        let templateIndex = popup.indexOfSelectedItem
        let template = ShaderTemplate.allCases[templateIndex]

        let url = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            openFile(url)
            return
        }

        do {
            try template.source.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            NSLog("MetalToy: new shader write failed for %@: %@", url.path, "\(error)")
            return
        }
        openFile(url)
        refreshFileTree()
    }

    // MARK: - File tree selection

    func handleFileClick(_ url: URL) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selectedURLs.contains(url) {
                selectedURLs.remove(url)
            } else {
                selectedURLs.insert(url)
            }
            lastClickedURL = url
        } else if flags.contains(.shift), let anchor = lastClickedURL {
            let visible = visibleFiles()
            guard let anchorIdx = visible.firstIndex(of: anchor),
                  let targetIdx = visible.firstIndex(of: url) else {
                selectedURLs = [url]
                lastClickedURL = url
                openFile(url)
                return
            }
            let lo = min(anchorIdx, targetIdx)
            let hi = max(anchorIdx, targetIdx)
            selectedURLs = Set(visible[lo...hi])
        } else {
            selectedURLs = [url]
            lastClickedURL = url
            openFile(url)
        }
        fileTreeFocused = true
    }

    func visibleFiles() -> [URL] {
        guard let root = rootURL else { return [] }
        var result: [URL] = []
        collectVisibleFiles(in: root, into: &result)
        return result
    }

    private func collectVisibleFiles(in dir: URL, into result: inout [URL]) {
        guard expandedFolders.contains(dir) else { return }
        let entries = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )) ?? []
        let sorted = entries.sorted { a, b in
            let aDir = isDirectory(a)
            let bDir = isDirectory(b)
            if aDir != bDir { return aDir }
            return a.lastPathComponent.localizedCaseInsensitiveCompare(b.lastPathComponent) == .orderedAscending
        }
        for url in sorted {
            if isDirectory(url) {
                collectVisibleFiles(in: url, into: &result)
            } else if FileTreeView.isShaderFile(url) {
                result.append(url)
            }
        }
    }

    private func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    func deleteSelectedFiles() {
        for url in selectedURLs {
            deleteFile(url)
        }
        selectedURLs.removeAll()
    }

    // MARK: - File operations

    func renameFile(_ url: URL, to newName: String) {
        let newURL = url.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: url, to: newURL)
        } catch {
            NSLog("MetalToy: rename failed: %@", "\(error)")
            return
        }
        if let doc = openDocuments.first(where: { $0.url == url }) {
            doc.updateURL(newURL)
        }
        refreshFileTree()
        saveSession()
    }

    func deleteFile(_ url: URL) {
        if let doc = openDocuments.first(where: { $0.url == url }) {
            closeTab(doc)
        }
        try? FileManager.default.removeItem(at: url)
        refreshFileTree()
    }

    private func nextUntitledName(in dir: URL) -> String {
        var name = "untitled.glsl"
        var n = 1
        while FileManager.default.fileExists(atPath: dir.appendingPathComponent(name).path) {
            n += 1
            name = "untitled-\(n).glsl"
        }
        return name
    }
}

enum ShaderTemplate: CaseIterable {
    case colorGradient
    case sdf
    case fractal
    case raymarching

    var displayName: String {
        switch self {
        case .colorGradient: return "Color Gradient"
        case .sdf:           return "2D SDF Shapes"
        case .fractal:       return "Fractal"
        case .raymarching:   return "Raymarching"
        }
    }

    var source: String {
        switch self {
        case .colorGradient:
            return """
            // Animated color gradient — a good starting point.

            void mainImage(out vec4 fragColor, in vec2 fragCoord) {
                vec2 uv = fragCoord / iResolution.xy;
                vec3 col = 0.5 + 0.5 * cos(iTime + uv.xyx + vec3(0.0, 2.0, 4.0));
                fragColor = vec4(col, 1.0);
            }
            """

        case .sdf:
            return """
            // 2D signed-distance-field shapes with smooth blending.

            float sdCircle(vec2 p, float r) { return length(p) - r; }
            float sdBox(vec2 p, vec2 b) {
                vec2 d = abs(p) - b;
                return length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
            }
            float opSmoothUnion(float d1, float d2, float k) {
                float h = clamp(0.5 + 0.5 * (d2 - d1) / k, 0.0, 1.0);
                return mix(d2, d1, h) - k * h * (1.0 - h);
            }

            void mainImage(out vec4 fragColor, in vec2 fragCoord) {
                vec2 uv = (fragCoord - 0.5 * iResolution.xy) / iResolution.y;

                float d1 = sdCircle(uv - vec2(0.2 * sin(iTime), 0.0), 0.25);
                float d2 = sdBox(uv + vec2(0.2 * cos(iTime), 0.0), vec2(0.2));
                float d  = opSmoothUnion(d1, d2, 0.15);

                vec3 col = mix(vec3(0.1, 0.4, 0.8), vec3(1.0), smoothstep(0.0, 0.005, d));
                fragColor = vec4(col, 1.0);
            }
            """

        case .fractal:
            return """
            // Mandelbrot fractal with smooth coloring.

            void mainImage(out vec4 fragColor, in vec2 fragCoord) {
                vec2 uv = (fragCoord - 0.5 * iResolution.xy) / iResolution.y;
                vec2 c = uv * 2.5 - vec2(0.5, 0.0);
                vec2 z = vec2(0.0);
                float iter = 0.0;
                const float maxIter = 128.0;

                for (float i = 0.0; i < maxIter; i++) {
                    z = vec2(z.x * z.x - z.y * z.y, 2.0 * z.x * z.y) + c;
                    if (dot(z, z) > 4.0) { iter = i; break; }
                    iter = i;
                }

                float t = iter / maxIter;
                vec3 col = 0.5 + 0.5 * cos(3.0 + t * 6.28 + vec3(0.0, 0.6, 1.0));
                if (iter >= maxIter - 1.0) col = vec3(0.0);
                fragColor = vec4(col, 1.0);
            }
            """

        case .raymarching:
            return """
            // Basic raymarching with a sphere and infinite plane.

            float sdSphere(vec3 p, float r) { return length(p) - r; }
            float sdPlane(vec3 p) { return p.y; }

            float map(vec3 p) {
                float d = sdPlane(p);
                d = min(d, sdSphere(p - vec3(0.0, 1.0, 0.0), 1.0));
                return d;
            }

            vec3 calcNormal(vec3 p) {
                vec2 e = vec2(0.001, 0.0);
                return normalize(vec3(
                    map(p + e.xyy) - map(p - e.xyy),
                    map(p + e.yxy) - map(p - e.yxy),
                    map(p + e.yyx) - map(p - e.yyx)));
            }

            void mainImage(out vec4 fragColor, in vec2 fragCoord) {
                vec2 uv = (fragCoord - 0.5 * iResolution.xy) / iResolution.y;
                vec3 ro = vec3(3.0 * sin(iTime * 0.5), 2.0, 3.0 * cos(iTime * 0.5));
                vec3 ta = vec3(0.0, 0.8, 0.0);
                vec3 ww = normalize(ta - ro);
                vec3 uu = normalize(cross(ww, vec3(0.0, 1.0, 0.0)));
                vec3 vv = cross(uu, ww);
                vec3 rd = normalize(uv.x * uu + uv.y * vv + 1.5 * ww);

                float t = 0.0;
                for (int i = 0; i < 80; i++) {
                    float d = map(ro + rd * t);
                    if (d < 0.001 || t > 20.0) break;
                    t += d;
                }

                vec3 col = vec3(0.05, 0.05, 0.1);
                if (t < 20.0) {
                    vec3 p = ro + rd * t;
                    vec3 n = calcNormal(p);
                    vec3 light = normalize(vec3(1.0, 2.0, 3.0));
                    float diff = clamp(dot(n, light), 0.0, 1.0);
                    float amb  = 0.5 + 0.5 * n.y;
                    col = vec3(0.2, 0.3, 0.5) * amb + vec3(1.0, 0.9, 0.7) * diff;
                }
                col = pow(col, vec3(0.4545));
                fragColor = vec4(col, 1.0);
            }
            """
        }
    }
}
