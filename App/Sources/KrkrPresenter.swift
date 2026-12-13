// Ported from Shiori (https://github.com/OWCramer/shiori, MPL-2.0),
// App/Sources/Engines/ShioriKrkr/ShioriKrkrPresenter.swift. Changes: renamed, MetalFX is
// optional here too, and it presents only (input lives in KrkrGameViewController).
import AVFoundation
import Metal
import QuartzCore
import UIKit
#if !targetEnvironment(simulator)
import MetalFX
#endif

/// Shows ShioriKrkr's composed frames: the engine's own texture when it composes on the GPU
/// (waiting on its event), otherwise each new frame copied into a texture; then drawn
/// aspect-fitted into a CAMetalLayer.
@MainActor
final class KrkrPresenter {
    let view: UIView
    private let layer: CAMetalLayer
    private let device: MTLDevice?
    private let renderer: Renderer?
    private var frameTextures: [MTLTexture] = []
    private var frameIndex = 0
    private weak var lastEngineTexture: MTLTexture?

    private final class LayerView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        var onLayout: (() -> Void)?
        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    init(upscaling: Bool) {
        let view = LayerView()
        self.view = view
        let metalLayer = view.layer as! CAMetalLayer
        let metalDevice = MTLCreateSystemDefaultDevice()
        metalLayer.device = metalDevice
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.maximumDrawableCount = 3
        layer = metalLayer
        device = metalDevice
        renderer = metalDevice.flatMap { Renderer(device: $0, layer: metalLayer, upscaling: upscaling) }
        view.onLayout = { [weak self] in self?.resize() }
    }

    private func resize() {
        let scale = view.window?.screen.scale ?? view.traitCollection.displayScale
        layer.contentsScale = scale
        let size = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        guard size != layer.drawableSize else { return }
        layer.drawableSize = size
        renderer?.redraw()
    }

    /// `bgra`: the engine's frame is BGRA8 (SHIORIKRKR_FRAME_BGRA), not RGBA8.
    func present(pixels: UnsafePointer<UInt8>, width: Int, height: Int, pitch: Int, changed: Bool, bgra: Bool) {
        guard let device, let renderer, width > 0, height > 0 else { return }
        let format: MTLPixelFormat = bgra ? .bgra8Unorm : .rgba8Unorm
        if frameTextures.first?.width != width || frameTextures.first?.height != height
            || frameTextures.first?.pixelFormat != format {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height,
                                                                      mipmapped: false)
            descriptor.usage = [.shaderRead]
            descriptor.storageMode = .shared
            frameTextures = (0 ..< 3).compactMap { _ in device.makeTexture(descriptor: descriptor) }
        } else if !changed {
            renderer.repeatLast()
            return
        }
        guard frameTextures.count == 3 else { return }
        frameIndex = (frameIndex + 1) % 3
        let frameTexture = frameTextures[frameIndex]
        frameTexture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels,
                             bytesPerRow: pitch)
        renderer.submit(.init(texture: frameTexture, event: nil, value: 0, width: width, height: height))
    }

    func present(texture: MTLTexture, event: MTLSharedEvent?, value: UInt64, width: Int, height: Int,
                 changed: Bool) {
        guard let renderer, width > 0, height > 0 else { return }
        let fresh = changed || lastEngineTexture !== texture
        lastEngineTexture = texture
        guard fresh else {
            renderer.repeatLast()
            return
        }
        renderer.submit(.init(texture: texture, event: event, value: value, width: width, height: height))
    }
}

/// The presentation queue's side: everything here runs on `queue`, except `submit`, `redraw`
/// and `takeStatistics`, which hand over under `lock`.
private final class Renderer: @unchecked Sendable {
    struct Frame {
        let texture: MTLTexture
        let event: MTLSharedEvent?
        let value: UInt64
        let width: Int, height: Int
    }

    private let device: MTLDevice
    private let layer: CAMetalLayer
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let sampler: MTLSamplerState
    private let upscaling: Bool
    private let queue = DispatchQueue(label: "com.gahaglet.cocoplayer.krkr-presenter", qos: .userInteractive)

    private let lock = NSLock()
    private var pending: Frame?
    private var draining = false
    private var redrawWanted = false
    private var shown = 0, fresh = 0, dropped = 0
    private var drawableWait: CFTimeInterval = 0

    private var lastFrame: Frame?
    private var lastSource: MTLTexture?
    #if !targetEnvironment(simulator)
    private var scaler: MTLFXSpatialScaler?
    private var scaledTexture: MTLTexture?
    private var scalerSizes: (input: CGSize, output: CGSize) = (.zero, .zero)
    #endif

    private static let shaderSource = """
        #include <metal_stdlib>
        using namespace metal;
        struct Out { float4 position [[position]]; float2 uv; };
        vertex Out cocoplayerVertex(uint id [[vertex_id]], constant float4 &rect [[buffer(0)]]) {
            float2 corner = float2(id & 1, id >> 1);
            Out out;
            out.position = float4(mix(rect.x, rect.z, corner.x), mix(rect.y, rect.w, corner.y), 0, 1);
            out.uv = float2(corner.x, 1 - corner.y);
            return out;
        }
        fragment float4 cocoplayerFragment(Out in [[stage_in]], texture2d<float> frame [[texture(0)]],
                                           sampler linear [[sampler(0)]]) {
            return float4(frame.sample(linear, in.uv).rgb, 1);
        }
        """

    init?(device: MTLDevice, layer: CAMetalLayer, upscaling: Bool) {
        guard let commandQueue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shaderSource, options: nil) else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "cocoplayerVertex")
        descriptor.fragmentFunction = library.makeFunction(name: "cocoplayerFragment")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor),
              let sampler = device.makeSamplerState(descriptor: samplerDescriptor) else { return nil }
        self.device = device
        self.layer = layer
        self.commandQueue = commandQueue
        self.pipeline = pipeline
        self.sampler = sampler
        self.upscaling = upscaling
    }

    func submit(_ frame: Frame) {
        lock.lock()
        if pending != nil { dropped += 1 }
        pending = frame
        let start = !draining
        draining = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    func repeatLast() {
        lock.lock()
        guard !draining, pending == nil else {
            lock.unlock()
            return
        }
        redrawWanted = true
        draining = true
        lock.unlock()
        queue.async { self.drain() }
    }

    func redraw() {
        lock.lock()
        redrawWanted = true
        let start = !draining
        draining = true
        lock.unlock()
        if start { queue.async { self.drain() } }
    }

    func takeStatistics() -> (shown: Int, new: Int, drawableWait: CFTimeInterval, skipped: Int) {
        lock.lock()
        defer { shown = 0; fresh = 0; dropped = 0; drawableWait = 0; lock.unlock() }
        return (shown, fresh, drawableWait, dropped)
    }

    private func drain() {
        while true {
            lock.lock()
            let frame = pending
            let again = redrawWanted
            pending = nil
            redrawWanted = false
            if frame == nil && !again {
                draining = false
                lock.unlock()
                return
            }
            lock.unlock()
            if let frame {
                lastFrame = frame
                draw(frame, fresh: true)
            } else if let lastFrame {
                draw(lastFrame, fresh: false)
            }
        }
    }

    private func draw(_ frame: Frame, fresh: Bool) {
        guard layer.drawableSize.width > 0, let commands = commandQueue.makeCommandBuffer() else { return }
        if fresh, let event = frame.event { commands.encodeWaitForEvent(event, value: frame.value) }
        let waitStart = CACurrentMediaTime()
        guard let drawable = layer.nextDrawable() else { return }
        let waited = CACurrentMediaTime() - waitStart

        let target = CGSize(width: drawable.texture.width, height: drawable.texture.height)
        let fitted = AVMakeRect(aspectRatio: CGSize(width: frame.width, height: frame.height),
                                insideRect: CGRect(origin: .zero, size: target)).integral
        var source: MTLTexture = frame.texture
        if !fresh, let last = lastSource {
            source = last
        } else {
            #if !targetEnvironment(simulator)
            if upscaling, let scaled = upscale(frame.texture, to: fitted.size, commands: commands) { source = scaled }
            #endif
            lastSource = source
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        var rect = SIMD4<Float>(Float(fitted.minX / target.width * 2 - 1), Float(1 - fitted.maxY / target.height * 2),
                                Float(fitted.maxX / target.width * 2 - 1), Float(1 - fitted.minY / target.height * 2))
        encoder.setRenderPipelineState(pipeline)
        encoder.setVertexBytes(&rect, length: MemoryLayout<SIMD4<Float>>.size, index: 0)
        encoder.setFragmentTexture(source, index: 0)
        encoder.setFragmentSamplerState(sampler, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        lock.lock()
        shown += 1
        if fresh { self.fresh += 1 }
        drawableWait += waited
        lock.unlock()
    }

    #if !targetEnvironment(simulator)
    private func upscale(_ input: MTLTexture, to size: CGSize, commands: MTLCommandBuffer) -> MTLTexture? {
        guard size.width > CGFloat(input.width) else { return nil }
        let inputSize = CGSize(width: input.width, height: input.height)
        if scaler == nil || scalerSizes.input != inputSize || scalerSizes.output != size {
            let descriptor = MTLFXSpatialScalerDescriptor()
            descriptor.inputWidth = input.width
            descriptor.inputHeight = input.height
            descriptor.outputWidth = Int(size.width)
            descriptor.outputHeight = Int(size.height)
            descriptor.colorTextureFormat = input.pixelFormat
            descriptor.outputTextureFormat = .rgba8Unorm
            descriptor.colorProcessingMode = .perceptual
            guard MTLFXSpatialScalerDescriptor.supportsDevice(device),
                  let made = descriptor.makeSpatialScaler(device: device)
            else { return nil }
            let output = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: Int(size.width),
                                                                  height: Int(size.height), mipmapped: false)
            output.usage = made.outputTextureUsage
            output.storageMode = .private
            scaledTexture = device.makeTexture(descriptor: output)
            scaler = made
            scalerSizes = (inputSize, size)
        }
        guard let scaler, let scaledTexture else { return nil }
        scaler.colorTexture = input
        scaler.outputTexture = scaledTexture
        scaler.inputContentWidth = input.width
        scaler.inputContentHeight = input.height
        scaler.encode(commandBuffer: commands)
        return scaledTexture
    }
    #endif
}
