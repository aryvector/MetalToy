import Foundation

/// One open shader file. Tracks current text, dirty state, a per-file
/// snapshot list (each save = one snapshot, kept on disk under .metaltoy/history),
/// and multi-pass state (Buffer A/B/C/D + Image).
final class ShaderDocument: ObservableObject, Identifiable, Hashable {
    let id = UUID()
    private(set) var url: URL

    @Published var text: String {
        didSet { updateDirty() }
    }

    @Published private(set) var savedText: String
    @Published private(set) var isDirty: Bool = false
    @Published private(set) var snapshots: [Snapshot] = []

    @Published var compileError: String? = nil
    @Published var compileMillis: Double = 0

    // MARK: - Multi-pass

    @Published var activePass: PassType = .image
    @Published var enabledPasses: Set<PassType> = [.image]
    @Published var channels: [PassType: [ChannelInput]] = [.image: [.none, .none, .none, .none]]

    /// Source code for each pass. The active pass is always synced with `text`.
    private var passSources: [PassType: String] = [:]
    private var passSavedSources: [PassType: String] = [:]

    init(url: URL, text: String) {
        self.url = url
        self.text = text
        self.savedText = text
        self.passSources[.image] = text
        self.passSavedSources[.image] = text
        loadSnapshots()
        loadMultiPassData()
    }

    var displayName: String { url.lastPathComponent }

    func updateURL(_ newURL: URL) {
        url = newURL
        objectWillChange.send()
    }

    // MARK: - Multi-pass editing

    /// All pass sources with the active pass reflecting current editor text.
    var allPassSources: [PassType: String] {
        var sources = passSources
        sources[activePass] = text
        return sources
    }

    func switchToPass(_ pass: PassType) {
        guard pass != activePass else { return }
        passSources[activePass] = text
        activePass = pass
        let newText = passSources[pass] ?? Self.defaultBufferSource
        text = newText
        savedText = passSavedSources[pass] ?? newText
    }

    func addPass(_ pass: PassType) {
        guard !enabledPasses.contains(pass) else { return }
        enabledPasses.insert(pass)
        passSources[pass] = Self.defaultBufferSource
        passSavedSources[pass] = ""
        if channels[pass] == nil {
            channels[pass] = [.none, .none, .none, .none]
        }
    }

    func removePass(_ pass: PassType) {
        guard pass != .image else { return }
        if activePass == pass {
            switchToPass(.image)
        }
        enabledPasses.remove(pass)
        passSources.removeValue(forKey: pass)
        passSavedSources.removeValue(forKey: pass)
        channels.removeValue(forKey: pass)

        for other in enabledPasses {
            guard var ch = channels[other] else { continue }
            var changed = false
            for i in ch.indices {
                if case .buffer(let ref) = ch[i], ref == pass {
                    ch[i] = .none
                    changed = true
                }
            }
            if changed { channels[other] = ch }
        }

        let passURL = passFileURL(for: pass)
        try? FileManager.default.removeItem(at: passURL)
        try? saveManifest()
    }

    func setChannel(_ channelIndex: Int, for pass: PassType, to input: ChannelInput) {
        if channels[pass] == nil {
            channels[pass] = [.none, .none, .none, .none]
        }
        channels[pass]?[channelIndex] = input
    }

    static let defaultBufferSource = """
    void mainImage(out vec4 fragColor, in vec2 fragCoord) {
        vec2 uv = fragCoord / iResolution.xy;
        fragColor = vec4(uv, 0.5 + 0.5 * sin(iTime), 1.0);
    }
    """

    // MARK: - Save / snapshot

    func save() throws {
        guard isDirty else { return }

        passSources[activePass] = text

        // Save image pass (the main file)
        let imageSource = passSources[.image] ?? text
        let previousImage = passSavedSources[.image] ?? savedText
        try imageSource.write(to: url, atomically: true, encoding: .utf8)
        if !previousImage.isEmpty && previousImage != imageSource {
            let snap = Snapshot(timestamp: Date(), text: previousImage)
            try writeSnapshotToDisk(snap)
            snapshots.insert(snap, at: 0)
            trimSnapshots(keep: 50)
        }
        passSavedSources[.image] = imageSource

        // Save buffer passes
        for pass in PassType.bufferPasses where enabledPasses.contains(pass) {
            let source = passSources[pass] ?? ""
            let passURL = passFileURL(for: pass)
            try FileManager.default.createDirectory(at: passURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try source.write(to: passURL, atomically: true, encoding: .utf8)
            passSavedSources[pass] = source
        }

        // Save manifest (enabled passes + channel bindings)
        try saveManifest()

        savedText = passSources[activePass] ?? text
        isDirty = false
    }

    func revert(to snapshot: Snapshot) {
        text = snapshot.text
    }

    private func updateDirty() {
        passSources[activePass] = text
        var dirty = false
        for pass in enabledPasses {
            let current = passSources[pass] ?? ""
            let saved = passSavedSources[pass] ?? ""
            if current != saved { dirty = true; break }
        }
        isDirty = dirty
    }

    // MARK: - Multi-pass file paths

    private var passesDir: URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(".metaltoy", isDirectory: true)
            .appendingPathComponent("buffers", isDirectory: true)
            .appendingPathComponent(url.lastPathComponent, isDirectory: true)
    }

    private func passFileURL(for pass: PassType) -> URL {
        passesDir.appendingPathComponent("\(pass.shortName.lowercased()).glsl")
    }

    private var manifestURL: URL {
        passesDir.appendingPathComponent("manifest.json")
    }

    private func saveManifest() throws {
        let manifest = MultiPassManifest(
            enabledPasses: enabledPasses.sorted(),
            passConfigs: channels.reduce(into: [:]) { result, entry in
                result[entry.key] = PassConfig(channels: entry.value)
            }
        )
        let data = try JSONEncoder().encode(manifest)
        try FileManager.default.createDirectory(at: passesDir, withIntermediateDirectories: true)
        try data.write(to: manifestURL, options: .atomic)
    }

    private func loadMultiPassData() {
        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONDecoder().decode(MultiPassManifest.self, from: data) else {
            return
        }

        enabledPasses = Set(manifest.enabledPasses)
        enabledPasses.insert(.image)

        for (pass, config) in manifest.passConfigs {
            channels[pass] = config.channels
        }
        if channels[.image] == nil {
            channels[.image] = [.none, .none, .none, .none]
        }

        for pass in PassType.bufferPasses where enabledPasses.contains(pass) {
            let passURL = passFileURL(for: pass)
            if let source = try? String(contentsOf: passURL, encoding: .utf8) {
                passSources[pass] = source
                passSavedSources[pass] = source
            }
        }
    }

    // MARK: - Snapshot persistence

    private var historyDir: URL {
        url.deletingLastPathComponent()
            .appendingPathComponent(".metaltoy", isDirectory: true)
            .appendingPathComponent("history", isDirectory: true)
    }

    private func snapshotFilename(for date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let stamp = f.string(from: date).replacingOccurrences(of: ":", with: "-")
        return "\(url.lastPathComponent).\(stamp).snap"
    }

    private func writeSnapshotToDisk(_ snap: Snapshot) throws {
        try FileManager.default.createDirectory(at: historyDir, withIntermediateDirectories: true)
        let dest = historyDir.appendingPathComponent(snapshotFilename(for: snap.timestamp))
        try snap.text.write(to: dest, atomically: true, encoding: .utf8)
    }

    private func loadSnapshots() {
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: historyDir, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }
        let prefix = "\(url.lastPathComponent)."
        let mine = entries.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "snap" }
        let loaded: [Snapshot] = mine.compactMap { u in
            let attrs = try? FileManager.default.attributesOfItem(atPath: u.path)
            let date = (attrs?[.modificationDate] as? Date) ?? Date()
            let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            return Snapshot(timestamp: date, text: text, fileURL: u)
        }
        snapshots = loaded.sorted { $0.timestamp > $1.timestamp }
    }

    private func trimSnapshots(keep: Int) {
        guard snapshots.count > keep else { return }
        let drop = snapshots.suffix(snapshots.count - keep)
        for snap in drop {
            if let u = snap.fileURL { try? FileManager.default.removeItem(at: u) }
        }
        snapshots = Array(snapshots.prefix(keep))
    }

    // MARK: - Hashable

    static func == (lhs: ShaderDocument, rhs: ShaderDocument) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - PassConfig initializer with proper channel count

extension PassConfig {
    init(channels: [ChannelInput]) {
        var ch = channels
        while ch.count < 4 { ch.append(.none) }
        self.channels = Array(ch.prefix(4))
    }
}

struct Snapshot: Identifiable, Hashable {
    let id = UUID()
    let timestamp: Date
    let text: String
    var fileURL: URL? = nil

    var relativeAge: String {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: timestamp, relativeTo: Date())
    }
}
