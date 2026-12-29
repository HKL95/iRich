import MetalKit
import SwiftUI

/// The moving effects, drawn by the graphics chip at a low resolution, so they cost very little.
/// The code is compiled when it is first needed, once for the whole app.
@MainActor
final class EffectKit {
    /// nil where there is no graphics chip to use. The plain gradient behind the effect shows instead.
    static let shared = MTLCreateSystemDefaultDevice().flatMap(EffectKit.init)

    let device: MTLDevice
    let queue: MTLCommandQueue
    private(set) var pipeline: MTLRenderPipelineState?
    private(set) var problem: String?
    private var waiting: [() -> Void] = []
    private var isCompiling = false
    private var picture: (key: String, texture: MTLTexture)?

    private init?(device: MTLDevice) {
        guard let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
    }

    /// Calls back when effects can be drawn: at once, or after compiling away from the main thread.
    func whenReady(_ done: @escaping () -> Void) {
        if pipeline != nil { return done() }
        waiting.append(done)
        guard !isCompiling else { return }
        isCompiling = true
        let device = device
        Task.detached(priority: .userInitiated) {
            let made = Result { () throws -> MTLRenderPipelineState in
                let library = try device.makeLibrary(source: EffectKit.source, options: nil)
                let plan = MTLRenderPipelineDescriptor()
                plan.vertexFunction = library.makeFunction(name: "wp_vertex")
                plan.fragmentFunction = library.makeFunction(name: "wp_fragment")
                plan.colorAttachments[0].pixelFormat = .bgra8Unorm
                return try device.makeRenderPipelineState(descriptor: plan)
            }
            await MainActor.run {
                switch made {
                case .success(let pipeline): self.pipeline = pipeline
                case .failure(let error): self.problem = "\(error)"
                }
                let list = self.waiting
                self.waiting = []
                list.forEach { $0() }
            }
        }
    }

    /// The picture as the graphics chip reads it. Only the last one is kept.
    func texture(_ key: String, _ image: CGImage) async -> MTLTexture? {
        if let picture, picture.key == key { return picture.texture }
        guard let texture = try? await MTKTextureLoader(device: device).newTexture(cgImage: image, options: [.SRGB: false, .textureStorageMode: MTLStorageMode.private.rawValue]) else { return nil }
        picture = (key, texture)
        return texture
    }

    // MARK: Time

    private static var last = 0.0
    private static var time = 40.0
    /// One clock for every place an effect is drawn, so they all show the same moment. It stands still while nothing moves.
    static func tick(_ speed: Double) -> Double {
        let now = CACurrentMediaTime()
        if speed > 0 { time += min(max(now - last, 0), 0.1) * speed }
        last = now
        return time
    }
}

/// What an effect should draw.
struct EffectLook: Equatable {
    /// 0 to 5, as numbered in the drawing code below.
    var style: Int
    /// From the deepest colour to the highlight.
    var colors: [SIMD3<Float>]
    var isDark: Bool
    /// 0 stands still.
    var speed: Double
    /// The longest side in pixels.
    var sharpness: CGFloat
}

struct EffectView: UIViewRepresentable {
    var look: EffectLook
    /// A picture that moves with the effect, and a name that tells it apart from others.
    var picture: CGImage?
    var pictureKey = ""

    func makeUIView(context: Context) -> EffectSurface { EffectSurface(frame: .zero, device: EffectKit.shared?.device) }
    func updateUIView(_ view: EffectSurface, context: Context) { view.show(look, picture, pictureKey) }
    static func dismantleUIView(_ view: EffectSurface, coordinator: ()) { view.isPaused = true }
}

final class EffectSurface: MTKView {
    private var look: EffectLook?
    private var key = ""
    private var picture: MTLTexture?
    private var isWaiting = false

    override init(frame: CGRect, device: MTLDevice?) {
        super.init(frame: frame, device: device)
        colorPixelFormat = .bgra8Unorm
        autoResizeDrawable = false
        preferredFramesPerSecond = 30
        isPaused = true
        enableSetNeedsDisplay = true
        isUserInteractionEnabled = false
        // A frame appears together with the page it is on, so pages slide in with their wallpaper already there.
        presentsWithTransaction = true
        alpha = 0 // Until there is something to see.
    }
    required init(coder: NSCoder) { fatalError("Not used") }

    func show(_ new: EffectLook, _ image: CGImage?, _ name: String) {
        guard device != nil else { return }
        let isNew = new != look
        look = new
        if name != key {
            key = name
            if let image {
                Task { [weak self] in
                    let texture = await EffectKit.shared?.texture(name, image)
                    guard let self, self.key == name else { return }
                    self.picture = texture
                    self.pace()
                }
            } else { picture = nil }
        } else if !isNew { return }
        setNeedsLayout()
        pace()
    }

    /// Draws all the time only while it moves and can be seen.
    private func pace() {
        guard let look, window != nil else { isPaused = true; return }
        guard EffectKit.shared?.pipeline != nil else {
            guard !isWaiting else { return }
            isWaiting = true
            EffectKit.shared?.whenReady { [weak self] in
                self?.isWaiting = false
                if EffectKit.shared?.pipeline != nil { self?.pace() }
            }
            return
        }
        let moves = look.speed > 0
        enableSetNeedsDisplay = !moves
        isPaused = !moves
        if !moves { setNeedsDisplay() }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        setNeedsLayout()
        pace()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let look, bounds.width > 0, bounds.height > 0 else { return }
        let longest = max(bounds.width, bounds.height), scale = min(look.sharpness / longest, traitCollection.displayScale)
        let size = CGSize(width: max(1, (bounds.width * scale).rounded()), height: max(1, (bounds.height * scale).rounded()))
        if size != drawableSize {
            drawableSize = size
            if look.speed == 0 { setNeedsDisplay() }
        }
        // The first frame is drawn at once, not at the next tick.
        if alpha == 0, window != nil, EffectKit.shared?.pipeline != nil { draw() }
    }

    override func draw(_ rect: CGRect) {
        guard let look, let kit = EffectKit.shared, drawableSize.width > 1, key.isEmpty || picture != nil,
              let drawable = currentDrawable, let pass = currentRenderPassDescriptor, let buffer = kit.queue.makeCommandBuffer(),
              kit.draw(look, picture, shape: Float(drawableSize.width / drawableSize.height), time: EffectKit.tick(look.speed), pass, buffer) else { return }
        buffer.commit()
        buffer.waitUntilScheduled()
        drawable.present()
        alpha = 1
    }
}

extension EffectKit {
    /// - Parameter shape: The width of the space against its height.
    func draw(_ look: EffectLook, _ picture: MTLTexture?, shape: Float, time: Double, _ pass: MTLRenderPassDescriptor, _ buffer: MTLCommandBuffer) -> Bool {
        guard let pipeline, let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        let pictureShape = picture.map { Float($0.width) / Float(max($0.height, 1)) } ?? 1
        var values: [SIMD4<Float>] = [
            SIMD4(look.colors[0], shape),
            SIMD4(look.colors[1], Float(time)),
            SIMD4(look.colors[2], look.isDark ? 1 : 0),
            SIMD4(Float(look.style), picture == nil ? 0 : 1, pictureShape, 0),
        ]
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&values, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 0)
        if let picture { encoder.setFragmentTexture(picture, index: 0) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return true
    }

    nonisolated static let source = """
#include <metal_stdlib>
using namespace metal;

float wp_hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
float wp_noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    return mix(mix(wp_hash(i), wp_hash(i + float2(1.0, 0.0)), f.x), mix(wp_hash(i + float2(0.0, 1.0)), wp_hash(i + float2(1.0, 1.0)), f.x), f.y);
}
float wp_cloud(float2 p) { return 0.55 * wp_noise(p) + 0.29 * wp_noise(p * 2.03 + 17.0) + 0.16 * wp_noise(p * 4.1 + 5.0); }

// Where a picture is read from, so it moves with the effect.
float2 wp_warp(int style, float2 uv, float aspect, float t) {
    float2 p = float2(uv.x * aspect, uv.y);
    if (style == 1) return uv + 0.010 * float2(sin(p.y * 21.0 + t * 1.1) + sin(p.y * 9.0 - t * 0.7), cos(p.x * 17.0 + t * 0.9) + cos(p.x * 8.0 - t * 0.6));
    if (style == 2) return uv + 0.028 * float2(sin(p.y * 4.0 + t * 0.45), sin(p.x * 5.0 + t * 0.35));
    if (style == 3) { float w = fract(uv.x * 14.0) - 0.5; return uv + float2(w * -0.055 + 0.006 * sin(t * 0.4), 0.0); }
    return uv + 0.022 * float2(wp_cloud(p * 2.0 + t * 0.07) - 0.5, wp_cloud(p * 2.0 + 9.0 - t * 0.06) - 0.5);
}

// How much of the middle colour (x) and of the highlight (y) shows at a point.
float2 wp_shape(int style, float2 uv, float aspect, float t) {
    float2 p = float2(uv.x * aspect, uv.y);
    if (style == 1) {
        float2 q = p * 5.0;
        float a = sin(q.x + sin(q.y * 1.3 + t * 0.7) + t * 0.4), b = sin(q.y * 1.4 + sin(q.x * 1.7 - t * 0.5) - t * 0.3);
        float c = sin((q.x + q.y) * 1.1 + sin(q.x * 0.9 + t * 0.6) + t * 0.5);
        float line = 1.0 - abs(a + b + c) / 3.0;
        return float2(0.35 + 0.4 * wp_cloud(p * 1.6 + t * 0.05), 0.55 * pow(line, 7.0));
    }
    if (style == 2) {
        float fold = sin(p.x * 3.2 + p.y * 4.6 + 1.9 * sin(p.y * 2.1 + t * 0.32) + 1.3 * sin(p.x * 2.7 - t * 0.25));
        float s = 0.5 + 0.5 * fold;
        return float2(0.15 + 0.85 * s * s, 0.42 * pow(s, 9.0));
    }
    if (style == 3) {
        float w = fract(uv.x * 14.0), bend = (w - 0.5) * 0.22;
        float g = wp_cloud(float2(p.x + bend, p.y) * 1.9 + float2(t * 0.09, -t * 0.06));
        float edge = smoothstep(0.80, 1.0, w) * 0.20;
        return float2(smoothstep(0.22, 0.75, g), 0.35 * smoothstep(0.55, 0.85, g) + edge);
    }
    if (style == 4) {
        float glow = 0.0, top = 0.0;
        for (int i = 0; i < 3; i++) {
            float k = float(i);
            float y = 0.20 + 0.15 * k + 0.09 * sin(p.x * (2.2 + k) + t * (0.22 + 0.06 * k) + k * 2.0) + 0.10 * (wp_noise(float2(p.x * 2.6 + t * 0.10, k * 7.0)) - 0.5);
            float d = uv.y - y;
            float rays = 0.65 + 0.35 * wp_noise(float2(p.x * 22.0 + k * 9.0, t * 0.25));
            float band = (d < 0.0 ? exp(d * 9.0) : exp(-d * 26.0)) * rays;
            glow += band * (0.75 - 0.14 * k);
            top += band * band * 0.28;
        }
        return float2(min(1.0, glow + 0.10), min(0.6, top));
    }
    if (style == 5) {
        float light = 0.0;
        for (int i = 0; i < 3; i++) {
            float k = float(i), scale = 7.0 + 5.0 * k;
            float2 q = p * scale + float2(t * (0.05 + 0.03 * k), t * (0.09 - 0.02 * k)) + k * 31.7;
            float2 cell = floor(q);
            float seed = wp_hash(cell + k * 3.1);
            float2 spot = float2(0.25 + 0.5 * wp_hash(cell + 4.7), 0.25 + 0.5 * wp_hash(cell + 9.2));
            float r = 0.045 + 0.075 * seed;
            float on = step(0.45, seed) * (0.45 + 0.55 * sin(t * (0.5 + seed) + seed * 40.0));
            light += max(0.0, on) * (1.0 - smoothstep(r * 0.25, r, length(fract(q) - spot))) * (1.0 - 0.22 * k);
        }
        return float2(0.15 + 0.6 * wp_cloud(p * 1.5 + t * 0.03) * (1.0 - 0.5 * uv.y), min(1.0, light) * 0.9);
    }
    float2 q = p * 1.5;
    float2 r = float2(wp_cloud(q + float2(t * 0.06, 0.0)), wp_cloud(q + float2(4.0, -t * 0.05)));
    float g = wp_cloud(q + 2.2 * r + float2(-t * 0.04, t * 0.05));
    return float2(smoothstep(0.28, 0.62, g), 0.45 * smoothstep(0.42, 0.72, g * 0.55 + r.x * 0.45));
}

// Keeps the picture within the brightness that text stays readable on.
float3 wp_calm(float3 c, float isDark) {
    float b = dot(c, float3(0.299, 0.587, 0.114));
    if (isDark > 0.5) { float top = 0.24 + 0.11 * (1.0 - exp(-max(0.0, b - 0.24) / 0.11)); return b > 0.24 ? c * (top / b) : c; }
    float low = 0.94 - 0.10 * (1.0 - exp(-max(0.0, 0.94 - b) / 0.10));
    return b < 0.94 ? mix(c, float3(1.0), clamp((low - b) / max(0.001, 1.0 - b), 0.0, 1.0)) : c;
}

struct WPPoint { float4 position [[position]]; float2 uv; };

vertex WPPoint wp_vertex(uint id [[vertex_id]]) {
    float2 p = float2(float((id << 1) & 2), float(id & 2));
    WPPoint out;
    out.position = float4(p.x * 2.0 - 1.0, 1.0 - p.y * 2.0, 0.0, 1.0);
    out.uv = p;
    return out;
}

// u: three colours, with the width against the height, the time, and whether the app is dark. Then the style, whether there is a picture, and its shape.
fragment float4 wp_fragment(WPPoint in [[stage_in]], constant float4 *u [[buffer(0)]], texture2d<float> picture [[texture(0)]]) {
    constexpr sampler smooth(filter::linear, address::mirrored_repeat);
    int style = int(u[3].x + 0.5);
    float aspect = u[0].w, t = u[1].w;
    float2 m = wp_shape(style, in.uv, aspect, t);
    if (u[3].y > 0.5) {
        float2 uv = wp_warp(style, in.uv, aspect, t);
        float2 fill = aspect > u[3].z ? float2(1.0, u[3].z / aspect) : float2(aspect / u[3].z, 1.0);
        float3 c = picture.sample(smooth, (uv - 0.5) * fill + 0.5).rgb;
        return float4(c + (1.0 - c) * u[2].rgb * m.y * 0.35, 1.0);
    }
    float3 c = mix(mix(u[0].rgb, u[1].rgb, m.x), u[2].rgb, m.y);
    return float4(wp_calm(c, u[2].w), 1.0);
}
"""
}
