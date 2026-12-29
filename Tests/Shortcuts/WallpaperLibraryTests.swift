import AVFoundation
import IRichCore
import Metal
import UIKit
import XCTest
@testable import iRich

/// Adds pictures and videos as wallpapers, and draws every effect for real.
@MainActor
final class WallpaperLibraryTests: XCTestCase {
    private var library: WallpaperLibrary { .shared }

    override func setUp() async throws { Layout.shared.reset() }

    override func tearDown() async throws {
        for item in library.items { library.remove(item) }
        Layout.shared.reset()
    }

    private func picture(_ gray: CGFloat, size: CGSize = CGSize(width: 3000, height: 2000)) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { page in
            UIColor(white: gray, alpha: 1).setFill()
            page.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testPicturesAreKeptSmallerAndRemoved() async throws {
        try await library.add(picture: picture(0.1))
        let dark = try XCTUnwrap(library.items.last)
        XCTAssertEqual(Layout.shared.backdrop, .picture)
        XCTAssertEqual(Layout.shared.wallpaper.picture, dark.id)
        XCTAssertEqual(dark.mean, 0.1, accuracy: 0.03)
        XCTAssertEqual(Layout.shared.appearance("system"), "dark", "A dark picture turns the app dark")
        XCTAssertEqual(Layout.shared.appearance("light"), "light")
        XCTAssertNotNil(Layout.shared.wash, "Cards let the picture through")
        let sharp = await library.prepare(dark.id, blur: 0), soft = await library.prepare(dark.id, blur: 0.5)
        XCTAssertEqual(sharp?.cgImage?.width, 2000)
        XCTAssertEqual(soft?.cgImage?.width, 900)

        try await library.add(picture: picture(0.9))
        XCTAssertEqual(Layout.shared.appearance("system"), "system")
        Layout.shared.wallpaper.shuffles = true
        library.shuffle()
        XCTAssertEqual(Layout.shared.wallpaper.picture, dark.id, "The other one of the two")

        library.remove(dark)
        XCTAssertFalse(FileManager.default.fileExists(atPath: WallpaperLibrary.picture(dark.id).path))
        XCTAssertEqual(Layout.shared.wallpaper.picture, library.items.first?.id)
        library.remove(try XCTUnwrap(library.items.first))
        XCTAssertEqual(Layout.shared.backdrop, .standard)
    }

    func testSomethingElseIsRefused() async {
        do {
            try await library.add(picture: Data("not a picture".utf8))
            XCTFail("Should not be accepted")
        } catch {}
        XCTAssertTrue(library.items.isEmpty)
    }

    func testAVideoIsKeptWithoutSound() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: file) }
        let writer = try AVAssetWriter(outputURL: file, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 640, AVVideoHeightKey: 480])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 640, kCVPixelBufferHeightKey as String: 480])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for i in 0..<20 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 640, 480, kCVPixelFormatType_32BGRA, nil, &buffer)
            let frame = try XCTUnwrap(buffer)
            CVPixelBufferLockBaseAddress(frame, [])
            memset(CVPixelBufferGetBaseAddress(frame), 200, CVPixelBufferGetDataSize(frame))
            CVPixelBufferUnlockBaseAddress(frame, [])
            frames.append(frame, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()

        try await library.add(video: file)
        let item = try XCTUnwrap(library.items.last)
        XCTAssertTrue(item.isVideo)
        XCTAssertEqual(item.mean, 0.78, accuracy: 0.08)
        let kept = AVURLAsset(url: WallpaperLibrary.video(item.id))
        let sound = try await kept.loadTracks(withMediaType: .audio), sight = try await kept.loadTracks(withMediaType: .video)
        XCTAssertTrue(sound.isEmpty)
        XCTAssertEqual(sight.count, 1)
    }

    /// Text has to stay readable on every effect in every colour, so this measures what is really drawn.
    func testEveryEffectStaysWithinWhatTextNeeds() async throws {
        guard let kit = EffectKit.shared else { throw XCTSkip("No graphics chip here") }
        await withCheckedContinuation { done in kit.whenReady { done.resume() } }
        XCTAssertNil(kit.problem)
        let width = 90, height = 195
        let plan = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        plan.usage = [.renderTarget, .shaderRead]
        plan.storageMode = .shared
        let page = try XCTUnwrap(kit.device.makeTexture(descriptor: plan))
        for isDark in [true, false] {
            for palette in Wallpaper.palettes {
                for effect in Wallpaper.Effect.allCases {
                    let look = EffectLook(style: effect.style, colors: Wallpaper.colors(palette, isDark: isDark), isDark: isDark, speed: 0, sharpness: 195)
                    let pass = MTLRenderPassDescriptor()
                    pass.colorAttachments[0].texture = page
                    pass.colorAttachments[0].loadAction = .clear
                    pass.colorAttachments[0].storeAction = .store
                    let buffer = try XCTUnwrap(kit.queue.makeCommandBuffer())
                    XCTAssertTrue(kit.draw(look, nil, shape: Float(width) / Float(height), time: 45, pass, buffer))
                    buffer.commit()
                    await buffer.completed()
                    var bytes = [UInt8](repeating: 0, count: width * height * 4)
                    page.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
                    let shades = stride(from: 0, to: bytes.count, by: 4).map { i in (0.114 * Double(bytes[i]) + 0.587 * Double(bytes[i + 1]) + 0.299 * Double(bytes[i + 2])) / 255 }.sorted()
                    let low = shades[shades.count / 20], high = shades[shades.count * 19 / 20]
                    XCTAssertGreaterThan(shades.last! - shades.first!, 0.02, "\(effect) in \(palette) shows nothing")
                    if isDark { XCTAssertLessThan(high, 0.36, "\(effect) in \(palette) is too bright") } else { XCTAssertGreaterThan(low, 0.82, "\(effect) in \(palette) is too dark") }
                }
            }
        }
    }

    func testChoicesSurviveAndOldOnesStillLoad() throws {
        let old = try JSONDecoder().decode(Wallpaper.self, from: Data(#"{"effect":"aurora","overlay":"nonsense","dim":0.4}"#.utf8))
        XCTAssertEqual(old.effect, .aurora)
        XCTAssertNil(old.overlay)
        XCTAssertEqual(old.dim, 0.4)
        XCTAssertEqual(old.solid, 0.35)
        XCTAssertEqual(try JSONDecoder().decode(Wallpaper.self, from: JSONEncoder().encode(old)), old)
    }
}
