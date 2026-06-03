import Foundation
import Metal
import MetalKit
import simd

/// Drives the Metal preview. One renderer per MTKView. Owns the device,
/// command queue, per-pass pipelines, buffer textures, uniform ring buffer,
/// and async compile machinery.
///
/// Multi-pass rendering: Buffer A/B/C/D render to offscreen textures each
/// frame (double-buffered for feedback), then the Image pass renders to screen.
/// Each pass can bind any combination of buffer outputs or loaded textures
/// to its iChannel0..3 inputs.
///
/// Shadertoy semantics: ALL buffer channel reads return the PREVIOUS frame's
/// output. Ping-pong swap happens once after all passes finish, not per-pass.
final class ShaderRenderer: NSObject, MTKViewDelegate {

    // MARK: - Public state surfaced to SwiftUI

    var onCompileResult: ((Result<Double, Error>) -> Void)? = nil
    var onFPS: ((Double) -> Void)? = nil

    var isPaused: Bool = false {
        didSet { mtkView?.isPaused = isPaused }
    }

    private(set) var elapsed: Double = 0
    private(set) var frameIndex: Int32 = 0

    var mouse: SIMD4<Float> = .zero

    // MARK: - Metal core

    let device: MTLDevice
    private let queue: MTLCommandQueue
    private weak var mtkView: MTKView?

    // MARK: - Uniform ring buffer

    private static let maxInFlight = 3
    private let inFlightSemaphore = DispatchSemaphore(value: maxInFlight)
    private var uniformBuffers: [MTLBuffer] = []
    private var uniformIndex = 0

    // MARK: - Per-pass pipelines

    private var passPipelines: [PassType: MTLRenderPipelineState] = [:]
    private var pipelineCache: [Int: MTLRenderPipelineState] = [:]

    private let compileQueue = DispatchQueue(label: "metaltoy.compile", qos: .userInitiated)

    // MARK: - Buffer pass textures (double-buffered for feedback)
    //
    // Index 0 = render target for this frame ("write")
    // Index 1 = output from previous frame ("read")
    // All channel reads use index 1. Swap happens once after all passes finish.

    private var bufferTextures: [PassType: [MTLTexture]] = [:]
    private var bufferTextureIndex: [PassType: Int] = [:]
    private var lastBufferSize: CGSize = .zero

    // MARK: - Loaded textures (for file-based channel inputs)

    private var loadedTextures: [URL: MTLTexture] = [:]
    private let textureLoader: MTKTextureLoader

    // MARK: - Dummy texture for unbound channels

    private let dummyTexture: MTLTexture
    private let vertexBuffer: MTLBuffer
    private let channelSampler: MTLSamplerState

    // MARK: - Current multi-pass config

    private var currentEnabledPasses: Set<PassType> = [.image]
    private var currentChannels: [PassType: [ChannelInput]] = [:]
    private var currentPassSources: [PassType: String] = [:]

    // MARK: - Compile-triggered reset

    private var needsReset = false

    // MARK: - Timing

    private var lastFrameTime: CFTimeInterval = 0
    private var startTime: CFTimeInterval = 0
    private var fpsAccumFrames = 0
    private var fpsAccumTime: CFTimeInterval = 0
    private static let calendar = Calendar(identifier: .gregorian)

    // MARK: - Init

    init?(mtkView: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.mtkView = mtkView
        self.textureLoader = MTKTextureLoader(device: device)

        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        desc.usage = [.shaderRead]
        guard let dummy = device.makeTexture(descriptor: desc) else { return nil }
        let black: [UInt8] = [0, 0, 0, 255]
        dummy.replace(region: MTLRegionMake2D(0, 0, 1, 1),
                      mipmapLevel: 0, withBytes: black, bytesPerRow: 4)
        self.dummyTexture = dummy

        let vertices: [SIMD2<Float>] = [
            SIMD2(-1, -1), SIMD2(1, -1), SIMD2(-1, 1), SIMD2(1, 1),
        ]
        guard let vbuf = device.makeBuffer(
            bytes: vertices,
            length: MemoryLayout<SIMD2<Float>>.stride * vertices.count,
            options: [.storageModeShared]
        ) else { return nil }
        vbuf.label = "FullscreenQuad"
        self.vertexBuffer = vbuf

        let samplerDesc = MTLSamplerDescriptor()
        samplerDesc.minFilter = .linear
        samplerDesc.magFilter = .linear
        samplerDesc.sAddressMode = .repeat
        samplerDesc.tAddressMode = .repeat
        guard let sampler = device.makeSamplerState(descriptor: samplerDesc) else { return nil }
        self.channelSampler = sampler

        super.init()

        mtkView.device = device
        mtkView.colorPixelFormat = .bgra8Unorm
        mtkView.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        mtkView.framebufferOnly = false
        mtkView.preferredFramesPerSecond = 60
        mtkView.enableSetNeedsDisplay = false
        mtkView.isPaused = false
        mtkView.delegate = self

        for _ in 0..<Self.maxInFlight {
            guard let buf = device.makeBuffer(
                length: MemoryLayout<Uniforms>.stride,
                options: [.storageModeShared]
            ) else { return nil }
            buf.label = "Uniforms"
            uniformBuffers.append(buf)
        }

        startTime = CACurrentMediaTime()
        lastFrameTime = startTime
    }

    // MARK: - Public controls

    func reset() {
        elapsed = 0
        frameIndex = 0
        startTime = CACurrentMediaTime()
        lastFrameTime = startTime
        clearBufferTextures()
    }

    func stepOneFrame() {
        guard isPaused else { return }
        elapsed += 1.0 / 60.0
        frameIndex += 1
        mtkView?.draw()
    }

    // MARK: - Multi-pass configuration

    func configureMultiPass(
        sources: [PassType: String],
        enabledPasses: Set<PassType>,
        channels: [PassType: [ChannelInput]]
    ) {
        currentEnabledPasses = enabledPasses
        currentChannels = channels

        for (pass, source) in sources {
            guard enabledPasses.contains(pass) else { continue }
            let oldSource = currentPassSources[pass]
            if source != oldSource {
                currentPassSources[pass] = source
                compilePass(pass, source: source)
            }
        }

        for pass in PassType.allCases where !enabledPasses.contains(pass) {
            passPipelines.removeValue(forKey: pass)
            currentPassSources.removeValue(forKey: pass)
        }

        rebuildBufferTexturesIfNeeded()
    }

    private func compilePass(_ pass: PassType, source: String) {
        let (msl, transpileError) = SPIRVTranslator.compileToMSL(source)
        guard let fullMSL = msl else {
            let message = transpileError ?? "GLSL transpilation failed"
            NSLog("MetalToy: transpile failed for %@: %@", pass.rawValue, message)
            onCompileResult?(.failure(NSError(domain: "MetalToy", code: 2, userInfo: [
                NSLocalizedDescriptionKey: message
            ])))
            return
        }

        let hash = fullMSL.hashValue
        if let cached = pipelineCache[hash] {
            passPipelines[pass] = cached
            needsReset = true
            onCompileResult?(.success(0))
            return
        }

        let pixelFormat = mtkView?.colorPixelFormat ?? .bgra8Unorm

        compileQueue.async { [weak self] in
            guard let self = self else { return }
            let started = CACurrentMediaTime()
            do {
                let lib = try self.device.makeLibrary(source: fullMSL, options: nil)
                guard let vfn = lib.makeFunction(name: "vertexShader"),
                      let ffn = lib.makeFunction(name: "fragmentShader") else {
                    throw NSError(domain: "MetalToy", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "vertexShader / fragmentShader missing in \(pass.rawValue)"
                    ])
                }
                let desc = MTLRenderPipelineDescriptor()
                desc.vertexFunction = vfn
                desc.fragmentFunction = ffn
                desc.colorAttachments[0].pixelFormat = pixelFormat

                let pipeline = try self.device.makeRenderPipelineState(descriptor: desc)
                let elapsedMs = (CACurrentMediaTime() - started) * 1000

                DispatchQueue.main.async {
                    self.pipelineCache[hash] = pipeline
                    self.passPipelines[pass] = pipeline
                    self.needsReset = true
                    self.onCompileResult?(.success(elapsedMs))
                }
            } catch {
                NSLog("MetalToy: Metal compile failed for %@: %@", pass.rawValue, "\(error)")
                DispatchQueue.main.async {
                    self.onCompileResult?(.failure(error))
                }
            }
        }
    }

    func compileSource(_ userSource: String) {
        configureMultiPass(
            sources: [.image: userSource],
            enabledPasses: [.image],
            channels: [.image: [.none, .none, .none, .none]]
        )
    }

    // MARK: - Buffer texture management

    private func rebuildBufferTexturesIfNeeded() {
        let neededPasses = Set(PassType.bufferPasses.filter { currentEnabledPasses.contains($0) })
        let existingPasses = Set(bufferTextures.keys)
        if neededPasses != existingPasses {
            for pass in existingPasses.subtracting(neededPasses) {
                bufferTextures.removeValue(forKey: pass)
                bufferTextureIndex.removeValue(forKey: pass)
            }
            lastBufferSize = .zero
        }
    }

    private func ensureBufferTextures(size: CGSize) {
        let w = max(Int(size.width), 1)
        let h = max(Int(size.height), 1)

        let neededPasses = PassType.bufferPasses.filter { currentEnabledPasses.contains($0) }
        let allPresent = neededPasses.allSatisfy { bufferTextures[$0] != nil }

        if lastBufferSize == size && allPresent { return }
        lastBufferSize = size

        for pass in neededPasses {
            if let existing = bufferTextures[pass],
               existing[0].width == w && existing[0].height == h { continue }

            let desc = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            desc.usage = [.shaderRead, .renderTarget]
            desc.storageMode = .private

            guard let t0 = device.makeTexture(descriptor: desc),
                  let t1 = device.makeTexture(descriptor: desc) else { continue }
            t0.label = "\(pass.rawValue) ping"
            t1.label = "\(pass.rawValue) pong"
            bufferTextures[pass] = [t0, t1]
            bufferTextureIndex[pass] = 0
        }
    }

    private func clearBufferTextures() {
        bufferTextures.removeAll()
        bufferTextureIndex.removeAll()
        lastBufferSize = .zero
    }

    private func renderTarget(_ pass: PassType) -> MTLTexture {
        guard let textures = bufferTextures[pass],
              let idx = bufferTextureIndex[pass] else { return dummyTexture }
        return textures[idx]
    }

    private func readableOutput(_ pass: PassType) -> MTLTexture {
        guard let textures = bufferTextures[pass],
              let idx = bufferTextureIndex[pass] else { return dummyTexture }
        return textures[1 - idx]
    }

    private func swapAllBufferTextures() {
        for pass in PassType.bufferPasses where bufferTextureIndex[pass] != nil {
            bufferTextureIndex[pass] = 1 - bufferTextureIndex[pass]!
        }
    }

    // MARK: - Texture loading for file-based channels

    func loadTexture(from url: URL) -> MTLTexture? {
        if let cached = loadedTextures[url] { return cached }
        let options: [MTKTextureLoader.Option: Any] = [
            .textureUsage: MTLTextureUsage.shaderRead.rawValue,
            .textureStorageMode: MTLStorageMode.private.rawValue,
            .SRGB: false,
            .origin: MTKTextureLoader.Origin.bottomLeft,
        ]
        guard let texture = try? textureLoader.newTexture(URL: url, options: options) else {
            return nil
        }
        loadedTextures[url] = texture
        return texture
    }

    // MARK: - Channel texture resolution

    private func textureForChannel(_ input: ChannelInput) -> MTLTexture {
        switch input {
        case .none:
            return dummyTexture
        case .buffer(let bufferPass):
            return readableOutput(bufferPass)
        case .texture(let url):
            return loadTexture(from: url) ?? dummyTexture
        }
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        _ = inFlightSemaphore.wait(timeout: .distantFuture)

        guard let drawable = view.currentDrawable,
              let cmd = queue.makeCommandBuffer() else {
            inFlightSemaphore.signal()
            return
        }

        if needsReset {
            needsReset = false
            elapsed = 0
            frameIndex = 0
            startTime = CACurrentMediaTime()
            lastFrameTime = startTime
            clearBufferTextures()
        }

        let now = CACurrentMediaTime()
        let dt = now - lastFrameTime
        lastFrameTime = now
        if !isPaused {
            elapsed += dt
            frameIndex += 1
        }

        fpsAccumFrames += 1
        fpsAccumTime += dt
        if fpsAccumTime >= 0.5 {
            let fps = Double(fpsAccumFrames) / fpsAccumTime
            onFPS?(fps)
            fpsAccumFrames = 0
            fpsAccumTime = 0
        }

        let size = view.drawableSize
        ensureBufferTextures(size: size)

        uniformIndex = (uniformIndex + 1) % Self.maxInFlight
        let ubuf = uniformBuffers[uniformIndex]
        var u = Uniforms()
        u.iResolution = (Float(size.width), Float(size.height), 1.0)
        u.iTime = Float(elapsed)
        u.iTimeDelta = Float(dt)
        u.iFrame = frameIndex
        u.iMouse = mouse
        u.iOffset = .zero
        u.iSampleRate = 44100
        u.iChannelTime = SIMD4(repeating: Float(elapsed))

        let comps = Self.calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let secondsInDay = Float((comps.hour ?? 0) * 3600 + (comps.minute ?? 0) * 60 + (comps.second ?? 0))
        u.iDate = SIMD4<Float>(
            Float(comps.year ?? 0),
            Float((comps.month ?? 1) - 1),
            Float(comps.day ?? 0),
            secondsInDay
        )

        for pass in PassType.renderOrder {
            guard currentEnabledPasses.contains(pass),
                  let pipeline = passPipelines[pass] else { continue }

            let channelInputs = currentChannels[pass] ?? [.none, .none, .none, .none]
            let channelTextures = (0..<4).map { i -> MTLTexture in
                let input = channelInputs.count > i ? channelInputs[i] : .none
                return textureForChannel(input)
            }

            u.iChannelResolution = (
                Uniforms.channelResolution(for: channelTextures[0]),
                Uniforms.channelResolution(for: channelTextures[1]),
                Uniforms.channelResolution(for: channelTextures[2]),
                Uniforms.channelResolution(for: channelTextures[3])
            )

            memcpy(ubuf.contents(), &u, MemoryLayout<Uniforms>.size)

            if pass == .image {
                guard let rpd = view.currentRenderPassDescriptor else { continue }
                guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { continue }
                encodePass(enc, pipeline: pipeline, ubuf: ubuf, textures: channelTextures)
                enc.endEncoding()
            } else {
                let target = renderTarget(pass)
                let rpd = MTLRenderPassDescriptor()
                rpd.colorAttachments[0].texture = target
                rpd.colorAttachments[0].loadAction = .clear
                rpd.colorAttachments[0].storeAction = .store
                rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)

                guard let enc = cmd.makeRenderCommandEncoder(descriptor: rpd) else { continue }
                encodePass(enc, pipeline: pipeline, ubuf: ubuf, textures: channelTextures)
                enc.endEncoding()
            }
        }

        swapAllBufferTextures()

        cmd.addCompletedHandler { [weak self] _ in
            self?.inFlightSemaphore.signal()
        }
        cmd.present(drawable)
        cmd.commit()
    }

    private func encodePass(
        _ enc: MTLRenderCommandEncoder,
        pipeline: MTLRenderPipelineState,
        ubuf: MTLBuffer,
        textures: [MTLTexture]
    ) {
        enc.setRenderPipelineState(pipeline)
        enc.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
        enc.setVertexBuffer(ubuf, offset: 0, index: 1)
        enc.setFragmentBuffer(ubuf, offset: 0, index: 0)
        for i in 0..<4 {
            enc.setFragmentTexture(textures[i], index: i)
            enc.setFragmentSamplerState(channelSampler, index: i)
        }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
