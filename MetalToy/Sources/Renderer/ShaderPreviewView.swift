import SwiftUI
import MetalKit

/// Hosts an MTKView in SwiftUI and wires up a ShaderRenderer. Mouse drags
/// inside the view are translated to Shadertoy's iMouse convention.
struct ShaderPreviewView: NSViewRepresentable {
    let passSources: [PassType: String]
    let enabledPasses: Set<PassType>
    let channels: [PassType: [ChannelInput]]
    let isPaused: Bool
    let resetToken: Int
    let stepToken: Int
    var onCompileResult: (Result<Double, Error>) -> Void
    var onFPS: (Double) -> Void

    final class Coordinator {
        var renderer: ShaderRenderer?
        var lastSources: [PassType: String] = [:]
        var lastEnabledPasses: Set<PassType> = []
        var lastChannels: [PassType: [ChannelInput]] = [:]
        var lastResetToken: Int = 0
        var lastStepToken: Int = 0
        var compileWorkItem: DispatchWorkItem?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> ShaderMTKView {
        let view = ShaderMTKView(frame: .zero)
        guard let renderer = ShaderRenderer(mtkView: view) else { return view }
        renderer.onCompileResult = onCompileResult
        renderer.onFPS = onFPS
        view.renderer = renderer
        context.coordinator.renderer = renderer
        scheduleCompile(coordinator: context.coordinator, immediate: true)
        return view
    }

    func updateNSView(_ view: ShaderMTKView, context: Context) {
        guard let renderer = context.coordinator.renderer else { return }

        renderer.onCompileResult = onCompileResult
        renderer.onFPS = onFPS
        renderer.isPaused = isPaused

        if resetToken != context.coordinator.lastResetToken {
            context.coordinator.lastResetToken = resetToken
            renderer.reset()
        }
        if stepToken != context.coordinator.lastStepToken {
            context.coordinator.lastStepToken = stepToken
            renderer.stepOneFrame()
        }

        let sourcesChanged = passSources != context.coordinator.lastSources
        let passesChanged = enabledPasses != context.coordinator.lastEnabledPasses
        let channelsChanged = channels != context.coordinator.lastChannels

        if sourcesChanged || passesChanged || channelsChanged {
            context.coordinator.lastSources = passSources
            context.coordinator.lastEnabledPasses = enabledPasses
            context.coordinator.lastChannels = channels
            scheduleCompile(coordinator: context.coordinator, immediate: false)
        }
    }

    private func scheduleCompile(coordinator: Coordinator, immediate: Bool) {
        coordinator.compileWorkItem?.cancel()
        let sources = passSources
        let enabled = enabledPasses
        let ch = channels
        let item = DispatchWorkItem {
            coordinator.renderer?.configureMultiPass(
                sources: sources,
                enabledPasses: enabled,
                channels: ch
            )
        }
        coordinator.compileWorkItem = item
        let delay: DispatchTimeInterval = immediate ? .milliseconds(0) : .milliseconds(400)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }
}

/// MTKView subclass that owns a ShaderRenderer and forwards mouse events to it.
final class ShaderMTKView: MTKView {
    var renderer: ShaderRenderer?

    private var clickStart: CGPoint = .zero
    private var dragging: Bool = false

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let p = pixelPoint(for: event)
        clickStart = p
        dragging = true
        updateMouse(point: p, click: p, held: true)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = pixelPoint(for: event)
        updateMouse(point: p, click: clickStart, held: true)
    }

    override func mouseUp(with event: NSEvent) {
        dragging = false
        let p = pixelPoint(for: event)
        updateMouse(point: p, click: CGPoint(x: -clickStart.x, y: -clickStart.y), held: false)
    }

    private func pixelPoint(for event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        let scale = drawableSize.width / max(bounds.width, 1)
        return CGPoint(x: local.x * scale, y: local.y * scale)
    }

    private func updateMouse(point: CGPoint, click: CGPoint, held: Bool) {
        renderer?.mouse = SIMD4<Float>(
            Float(point.x), Float(point.y),
            Float(click.x), Float(click.y)
        )
    }
}
