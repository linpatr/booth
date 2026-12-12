import CoreImage
import MetalKit
import SwiftUI

/// Draws the newest frame from a `FrameHub` with Metal.
///
/// Two of these show the same feed: the stage, sharp and at full size, and the backdrop, a small blurred copy
/// that fills the window behind the glass.
final class FrameView: MTKView, MTKViewDelegate {
    enum Role {
        case stage
        case backdrop
    }

    private let hub: FrameHub
    private let role: Role
    private let commandQueue: MTLCommandQueue
    private let ciContext: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var lastSequence: UInt64 = .max
    private var lastSize: CGSize = .zero

    init?(hub: FrameHub, role: Role) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.hub = hub
        self.role = role
        commandQueue = queue
        ciContext = CIContext(mtlCommandQueue: queue, options: [.cacheIntermediates: false, .name: "Booth.\(role)"])
        super.init(frame: .zero, device: device)

        delegate = self
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        isPaused = false
        enableSetNeedsDisplay = false
        preferredFramesPerSecond = role == .stage ? 60 : 24
        // The backdrop is drawn small and stretched by the layer, which is cheap and hides nothing once blurred.
        autoResizeDrawable = role == .stage
        wantsLayer = true
        layer?.isOpaque = false
        (layer as? CAMetalLayer)?.colorspace = colorSpace
        if role == .backdrop {
            layer?.magnificationFilter = .linear
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var cornerRadius: CGFloat = 0 {
        didSet {
            layer?.cornerRadius = cornerRadius
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = cornerRadius > 0
        }
    }

    override func layout() {
        super.layout()
        guard role == .backdrop else { return }
        let size = CGSize(width: max(16, (bounds.width / 6).rounded()), height: max(16, (bounds.height / 6).rounded()))
        if drawableSize != size { drawableSize = size }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        let snapshot = hub.snapshot()
        let size = drawableSize
        guard let image = snapshot.image, size.width >= 1, size.height >= 1 else { return }
        // Nothing new to show, so keep what is already on screen.
        if snapshot.sequence == lastSequence, size == lastSize { return }
        guard let drawable = currentDrawable, let buffer = commandQueue.makeCommandBuffer() else { return }
        lastSequence = snapshot.sequence
        lastSize = size

        let target = CGRect(origin: .zero, size: size)
        var output = image.filling(target)
        if role == .backdrop {
            output = output
                .clampedToExtent()
                .applyingGaussianBlur(sigma: Double(min(size.width, size.height)) / 9)
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.5, kCIInputBrightnessKey: -0.04])
                .cropped(to: target)
        }

        let destination = CIRenderDestination(
            width: Int(size.width),
            height: Int(size.height),
            pixelFormat: colorPixelFormat,
            commandBuffer: buffer,
            mtlTextureProvider: { drawable.texture }
        )
        destination.colorSpace = colorSpace
        _ = try? ciContext.startTask(toRender: output, from: target, to: destination, at: .zero)
        buffer.present(drawable)
        buffer.commit()
    }
}

/// The SwiftUI wrapper for `FrameView`.
struct FrameSurface: NSViewRepresentable {
    let hub: FrameHub
    let role: FrameView.Role
    var cornerRadius: CGFloat = 0
    var isActive = true

    func makeNSView(context: Context) -> NSView {
        guard let view = FrameView(hub: hub, role: role) else { return NSView() }
        view.cornerRadius = cornerRadius
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let view = nsView as? FrameView else { return }
        if view.cornerRadius != cornerRadius { view.cornerRadius = cornerRadius }
        if view.isPaused == isActive { view.isPaused = !isActive }
    }
}
