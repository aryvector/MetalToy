<table>
  <tr>
    <td><img src="docs/icon.png" width="80" alt="MetalToy icon" /></td>
    <td><h1>MetalToy</h1></td>
  </tr>
</table>

A native macOS app for writing and previewing fragment shaders — [Shadertoy](https://www.shadertoy.com) as a real Mac app. Built with SwiftUI and Metal, with a VS Code-inspired editor.

Write `void mainImage(out vec4 fragColor, in vec2 fragCoord)` exactly as you would on shadertoy.com. The same uniforms (`iTime`, `iResolution`, `iMouse`, `iFrame`, …) are wired up and the preview recompiles live as you type.

<p align="center">
  <img src="docs/screenshot.png" width="90%" alt="MetalToy — editor with live shader preview" />
</p>

<p align="center">
  <img src="docs/gameoflife.png" width="45%" alt="Game of Life multi-buffer demo" />
</p>

---

## Features

- **Shadertoy-compatible API** — `iTime`, `iResolution`, `iMouse`, `iFrame`, `iTimeDelta`, `iDate`, `iFrameRate`, `iSampleRate`, `iChannelResolution`.
- **Multi-buffer rendering** — Buffer A/B/C/D passes with double-buffered feedback textures (ping-pong). Each buffer can read from any other buffer or itself, matching Shadertoy's multi-pass architecture.
- **Texture inputs** — bind image files to `iChannel0..3` for any pass. Supports common formats (PNG, JPEG, etc.).
- **GLSL → MSL transpiler** — vendored glslang + SPIRV-Cross (`vendor/`, built with `make libs`); broad GLSL compatibility for Shadertoy-style shaders.
- **Live recompile** — debounced 400 ms after the last keystroke, on a background queue. The previous good shader keeps rendering while a new one compiles.
- **Triple-buffered uniforms**, pipeline state cache, fullscreen-triangle draw — 60 fps, one draw call per pass.
- **VS Code Dark+ editor** — GLSL syntax highlighting, line numbers, multi-cursor (⌘-click), native undo/redo, find bar (⌘F), auto-indent, 4-space tabs.
- **Tabs + file tree** — open a folder, switch between shaders. Per-pass tabs for multi-buffer shaders.
- **History & diff** — every ⌘S snapshots the previous version next to the file. Click any snapshot for side-by-side diff, right-click to revert.
- **Mouse input** — drag drives `iMouse.xy`; click point goes to `iMouse.zw` with sign indicating button state.
- **Play / pause / restart / step-one-frame** controls.

---

## Install

Download the latest `MetalToy.dmg` from [Releases](../../releases), open it, and drag MetalToy to Applications.

## Building from source

Requires Xcode 15+ and macOS 13+. Uses [XcodeGen](https://github.com/yonaskolb/XcodeGen) to generate the Xcode project from `project.yml`.

Transpiler libraries live under `vendor/` (git submodules) and install to `build/install`:

```bash
brew install xcodegen cmake   # one-time setup
cd MetalToy
git submodule update --init --recursive
make libs                     # builds glslang + SPIRV-Cross (first run takes a few minutes)
xcodegen generate             # optional, if you use XcodeGen
open MetalToy.xcodeproj
```

Then ⌘R in Xcode.

---

## Usage

| Shortcut | Action |
| --- | --- |
| ⇧⌘O | Open a folder |
| ⌘N | New shader |
| ⌘S | Save (snapshots previous version) |
| ⌘W | Close active tab |
| ⌘F | Find in editor |
| ⌘-click | Add cursor |

Click any history snapshot to enter side-by-side diff mode. Right-click → **Revert to This Version**.

### Sample shaders

Five samples are bundled in `MetalToy/Resources/SampleShaders/`:

| Sample | Description |
| --- | --- |
| `plasma.glsl` | Classic plasma effect |
| `raymarch.glsl` | Raymarched SDF scene |
| `noise.glsl` | Procedural noise |
| `gameoflife.glsl` | Conway's Game of Life (multi-buffer demo) |
| `feedback.glsl` | Color feedback trails (multi-buffer demo) |

Open the SampleShaders folder with ⇧⌘O to try them.

---

## Project layout

```
MetalToy/
├── README.md
├── LICENSE
├── project.yml                  # XcodeGen spec
├── Makefile                     # vendor transpiler build (make libs)
├── .gitmodules                  # vendor/glslang, vendor/SPIRV-Cross
├── MetalToy/
│   ├── Info.plist
│   ├── MetalToy.entitlements
│   ├── Sources/
│   │   ├── App/                 # MetalToyApp, ContentView, SidebarView
│   │   ├── Models/              # Workspace, ShaderDocument, PassType
│   │   ├── Renderer/            # ShaderRenderer, ShaderShim, ShaderPreviewView, Uniforms
│   │   ├── Editor/              # CodeEditor, GLSLSyntaxHighlighter, LineNumberRuler
│   │   ├── Files/               # FileTreeView, HistoryListView, TabBarView, EditorPane, PreviewPane
│   │   └── Diff/                # LineDiff, DiffView
│   └── Resources/
│       ├── AppIcon.icns
│       ├── Assets.xcassets/
│       └── SampleShaders/       # plasma, raymarch, noise, gameoflife, feedback
```

---

## Limitations

- No audio / VR / cubemap inputs.
- First build requires transpiler libs (`make libs` in this repo).
- Compile time per pass is higher than the old text-shim path (full GLSL → SPIR-V → MSL).

---

## License

MetalToy is released under the [MIT License](LICENSE). You're free to use, modify, and distribute it — including for commercial projects — as long as the copyright notice is preserved.
