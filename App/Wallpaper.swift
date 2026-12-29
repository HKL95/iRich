import AVFoundation
import CoreImage.CIFilterBuiltins
import ImageIO
import IRichCore
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// What is drawn behind the pages, when that is more than a plain colour.
struct Wallpaper: Codable, Equatable {
    enum Effect: String, Codable, CaseIterable, Identifiable {
        case liquid, water, silk, glass, aurora, stardust
        var id: String { rawValue }
        var title: LocalizedStringKey {
            switch self {
            case .liquid: "Liquid"
            case .water: "Water"
            case .silk: "Silk"
            case .glass: "Fluted glass"
            case .aurora: "Aurora"
            case .stardust: "Stardust"
            }
        }
        /// Its number in the drawing code.
        var style: Int { Self.allCases.firstIndex(of: self)! }
        /// Points of light need more pixels than soft shapes.
        var sharpness: CGFloat { self == .stardust || self == .glass ? 1100 : 760 }
    }
    enum Movement: String, Codable, CaseIterable {
        case still, calm, lively
        var title: LocalizedStringKey { self == .still ? "Still" : self == .calm ? "Calm" : "Lively" }
        var speed: Double { self == .still ? 0 : self == .calm ? 0.35 : 0.9 }
    }

    var effect = Effect.liquid
    var colours = "accent"
    var movement = Movement.calm
    /// The chosen picture or video in the library.
    var picture: String?
    /// Moves over a picture.
    var overlay: Effect?
    var blur = 0.0
    /// On top of what text needs to stay readable.
    var dim = 0.0
    /// How solid the cards are. 1 hides the wallpaper behind them.
    var solid = 0.35
    /// Another picture each time iRich opens.
    var shuffles = false

    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ standard: T) -> T { (try? c.decodeIfPresent(T.self, forKey: key)) ?? standard }
        effect = read(.effect, effect)
        colours = read(.colours, colours)
        movement = read(.movement, movement)
        picture = try? c.decodeIfPresent(String.self, forKey: .picture)
        overlay = try? c.decodeIfPresent(Effect.self, forKey: .overlay)
        blur = read(.blur, blur)
        dim = read(.dim, dim)
        solid = read(.solid, solid)
        shuffles = read(.shuffles, shuffles)
    }

    // MARK: Colours

    static let palettes = ["accent", "midnight", "ocean", "forest", "amber", "sunset", "rose", "violet", "graphite"]

    /// From the deepest colour to the highlight.
    @MainActor static func colors(_ name: String, isDark: Bool) -> [SIMD3<Float>] {
        let deep: SIMD3<Float>, middle: SIMD3<Float>, light: SIMD3<Float>
        switch name {
        case "midnight": (deep, middle, light) = ([0.02, 0.04, 0.13], [0.11, 0.20, 0.54], [0.56, 0.74, 1.00])
        case "ocean": (deep, middle, light) = ([0.01, 0.06, 0.10], [0.03, 0.32, 0.46], [0.50, 0.92, 1.00])
        case "forest": (deep, middle, light) = ([0.01, 0.07, 0.05], [0.05, 0.33, 0.22], [0.60, 1.00, 0.76])
        case "amber": (deep, middle, light) = ([0.06, 0.04, 0.02], [0.40, 0.24, 0.07], [1.00, 0.80, 0.46])
        case "sunset": (deep, middle, light) = ([0.10, 0.03, 0.08], [0.55, 0.20, 0.16], [1.00, 0.72, 0.42])
        case "rose": (deep, middle, light) = ([0.09, 0.02, 0.07], [0.48, 0.13, 0.31], [1.00, 0.70, 0.78])
        case "violet": (deep, middle, light) = ([0.05, 0.02, 0.12], [0.30, 0.15, 0.56], [0.80, 0.68, 1.00])
        case "graphite": (deep, middle, light) = ([0.04, 0.045, 0.05], [0.22, 0.24, 0.27], [0.82, 0.86, 0.92])
        default:
            let c = Layout.shared.accentColor.resolve(in: EnvironmentValues())
            let mine = SIMD3<Float>(c.red, c.green, c.blue).clamped(lowerBound: .zero, upperBound: .one)
            (deep, middle, light) = (mine * 0.13, mine * 0.55, blend(mine, .one, 0.5))
        }
        return isDark ? [deep, middle, light] : [blend(light, .one, 0.78), blend(middle, light, 0.62), .one]
    }

    static func blend(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ share: Float) -> SIMD3<Float> {
        let step: SIMD3<Float> = (b - a) * share
        return a + step
    }

    static func name(_ palette: String) -> LocalizedStringKey {
        switch palette {
        case "midnight": "Midnight"
        case "ocean": "Ocean"
        case "forest": "Forest"
        case "amber": "Amber"
        case "sunset": "Sunset"
        case "rose": "Rose"
        case "violet": "Violet"
        case "graphite": "Graphite"
        default: "Same as the app's colour"
        }
    }
}

private extension Color {
    init(parts c: SIMD3<Float>) { self.init(red: Double(c.x), green: Double(c.y), blue: Double(c.z)) }
}

// MARK: - The user's own pictures and videos

/// Kept on this device only, smaller than the originals.
@MainActor @Observable
final class WallpaperLibrary {
    static let shared = WallpaperLibrary()

    struct Item: Codable, Identifiable, Hashable {
        var id = UUID().uuidString
        var isVideo = false
        /// Brightness from 0 to 1: the darkest and brightest parts, leaving out specks, and the middle.
        var low = 0.0, high = 1.0, mean = 0.5
    }

    private(set) var items: [Item]
    private(set) var small: [String: UIImage] = [:]
    @ObservationIgnored private var ready: [(key: String, image: UIImage)] = []

    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "iRich/Wallpapers", directoryHint: .isDirectory)
    nonisolated private static var list: URL { folder.appending(path: "pictures.json") }
    /// The picture itself, or the first moment of a video.
    nonisolated static func picture(_ id: String) -> URL { folder.appending(path: id + ".jpg") }
    nonisolated static func video(_ id: String) -> URL { folder.appending(path: id + ".mp4") }

    private init() {
        items = (try? Data(contentsOf: Self.list)).flatMap { try? JSONDecoder().decode([Item].self, from: $0) } ?? []
    }

    func item(_ id: String?) -> Item? { items.first { $0.id == id } }

    /// The picture in use, when there is one.
    var current: Item? { Layout.shared.backdrop == .picture ? item(Layout.shared.wallpaper.picture) : nil }

    /// Picks another picture, once, when the app starts.
    func shuffle() {
        let layout = Layout.shared
        guard layout.wallpaper.shuffles, layout.backdrop == .picture, let next = items.filter({ $0.id != layout.wallpaper.picture }).randomElement() else { return }
        layout.wallpaper.picture = next.id
    }

    // MARK: Adding and removing

    enum Problem: Error { case unreadable }

    func add(picture data: Data) async throws {
        let item = try await Task.detached(priority: .userInitiated) {
            guard let image = Self.read(CGImageSourceCreateWithData(data as CFData, nil), longest: 2000) else { throw Problem.unreadable }
            return try Self.save(image, isVideo: false, id: UUID().uuidString)
        }.value
        keep(item)
    }

    /// Keeps the first half minute, without its sound, so it never stops the user's music.
    func add(video url: URL) async throws {
        let id = UUID().uuidString
        let item = try await Task.detached(priority: .userInitiated) {
            let source = AVURLAsset(url: url)
            guard let track = try await source.loadTracks(withMediaType: .video).first else { throw Problem.unreadable }
            let (length, turn) = (try await source.load(.duration), try await track.load(.preferredTransform))
            let silent = AVMutableComposition()
            guard let copy = silent.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw Problem.unreadable }
            try copy.insertTimeRange(CMTimeRange(start: .zero, duration: min(length, CMTime(seconds: 30, preferredTimescale: 600))), of: track, at: .zero)
            copy.preferredTransform = turn
            let still = AVAssetImageGenerator(asset: silent)
            still.appliesPreferredTrackTransform = true
            still.maximumSize = CGSize(width: 1280, height: 1280)
            let first = try await still.image(at: .zero).image
            guard let export = AVAssetExportSession(asset: silent, presetName: AVAssetExportPreset1280x720) else { throw Problem.unreadable }
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try await export.export(to: Self.video(id), as: .mp4)
            return try Self.save(first, isVideo: true, id: id)
        }.value
        keep(item)
    }

    private func keep(_ item: Item) {
        items.append(item)
        save()
        Layout.shared.wallpaper.picture = item.id
        Layout.shared.backdrop = .picture
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        save()
        small[item.id] = nil
        ready.removeAll { $0.key.hasPrefix(item.id) }
        for file in [Self.picture(item.id), Self.video(item.id)] { try? FileManager.default.removeItem(at: file) }
        guard Layout.shared.wallpaper.picture == item.id else { return }
        Layout.shared.wallpaper.picture = items.first?.id
        if items.isEmpty, Layout.shared.backdrop == .picture { Layout.shared.backdrop = .standard }
    }

    private func save() { try? JSONEncoder().encode(items).write(to: Self.list, options: .atomic) }

    // MARK: Reading

    /// A small copy for the page where a wallpaper is chosen.
    func loadSmall(_ item: Item) async {
        guard small[item.id] == nil else { return }
        let image = await Task.detached { Self.read(CGImageSourceCreateWithURL(Self.picture(item.id) as CFURL, nil), longest: 480).map { UIImage(cgImage: $0) } }.value
        small[item.id] = image
    }

    nonisolated static func key(_ id: String, blur: Double) -> String { "\(id) \(Int((blur * 20).rounded()))" }

    /// The picture at screen size, if it was read before.
    func prepared(_ key: String) -> UIImage? { ready.first { $0.key == key }?.image }

    /// Reads and blurs the picture away from the main thread, so nothing waits for it.
    func prepare(_ id: String, blur: Double) async -> UIImage? {
        let key = Self.key(id, blur: blur)
        if let image = prepared(key) { return image }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            // A blurred picture needs far fewer pixels.
            guard let sharp = Self.read(CGImageSourceCreateWithURL(Self.picture(id) as CFURL, nil), longest: blur > 0.2 ? 900 : 2000) else { return nil }
            return UIImage(cgImage: blur > 0 ? Self.blurred(sharp, by: blur) ?? sharp : sharp)
        }.value
        guard let image, !Task.isCancelled else { return nil }
        ready.removeAll { $0.key == key }
        ready = ready.suffix(1) + [(key, image)]
        return image
    }

    /// Turned the right way up and in ordinary colours, no larger than asked.
    nonisolated private static func read(_ source: CGImageSource?, longest: Int) -> CGImage? {
        guard let source else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).flatMap(plain)
    }

    nonisolated private static func plain(_ image: CGImage) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        page.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return page.makeImage()
    }

    nonisolated private static func blurred(_ image: CGImage, by amount: Double) -> CGImage? {
        let input = CIImage(cgImage: image), filter = CIFilter.gaussianBlur()
        filter.inputImage = input.clampedToExtent()
        filter.radius = Float(amount * amount * 0.045) * Float(max(image.width, image.height))
        guard let output = filter.outputImage else { return nil }
        return CIContext().createCGImage(output, from: input.extent).flatMap(plain)
    }

    nonisolated private static func save(_ image: CGImage, isVideo: Bool, id: String) throws -> Item {
        guard let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.85) else { throw Problem.unreadable }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: picture(id), options: .atomic)
        let light = brightness(image)
        return Item(id: id, isVideo: isVideo, low: light.low, high: light.high, mean: light.mean)
    }

    nonisolated static func brightness(_ image: CGImage) -> (low: Double, high: Double, mean: Double) {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side)
        let drawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let page = CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
                                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            page.interpolationQuality = .medium
            page.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return (0, 1, 0.5) }
        let sorted = pixels.map { Double($0) / 255 }.sorted(), n = sorted.count
        return (sorted[n / 20], sorted[n - 1 - n / 20], sorted.reduce(0, +) / Double(n))
    }
}

// MARK: - Behind the pages

/// The wallpaper behind a page. It is always as tall as the window and lined up with one edge of it, so that two parts of a screen show one picture.
struct WallpaperBackground: View {
    var alignment = Alignment.bottom
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @State private var savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let layout = Layout.shared
        // While cards are being moved around, only they move.
        let isArranging = CardBoard.records.isArranging || CardBoard.statistics.isArranging || CardBoard.accounts.isArranging
        let moves = phase == .active && layout.animates && !reducesMotion && !savesPower && !isArranging
        GeometryReader { space in
            WallpaperArt(backdrop: layout.backdrop, look: layout.wallpaper, isMoving: moves, isStrip: alignment == .top)
                .frame(width: space.size.width, height: max(space.size.height, Self.windowHeight))
                .frame(width: space.size.width, height: space.size.height, alignment: alignment)
                .clipped()
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            savesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private static var windowHeight: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.coordinateSpace.bounds.height }.max() ?? 0
    }
}

/// One wallpaper, at any size.
struct WallpaperArt: View {
    var backdrop: Layout.Backdrop
    var look: Wallpaper
    var isMoving = false
    /// On the page where a wallpaper is chosen, where it is drawn small.
    var isTile = false
    /// A strip above the page. Only one place can show a video, so the strip shows it blurred and still.
    var isStrip = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let isDark = scheme == .dark, accent = Layout.shared.accentColor
        ZStack {
            Color(.systemGroupedBackground)
            switch backdrop {
            case .standard: EmptyView()
            case .tinted: accent.opacity(0.10)
            case .gradient: LinearGradient(colors: [accent.opacity(0.35), accent.opacity(0.04)], startPoint: .top, endPoint: .bottom)
            case .effect:
                effect(look.effect, isDark)
                shade(look.dim * 0.7, isDark)
            case .picture:
                if let item = WallpaperLibrary.shared.item(look.picture) {
                    PictureArt(item: item, look: look, overlay: look.overlay.map { drawing($0, isDark) }, isMoving: isMoving && look.movement != .still, isStrip: isStrip)
                    let need = Readability.veil(low: item.low, high: item.high, isDark: isDark)
                    shade(need + (1 - need) * look.dim * 0.7, isDark)
                }
            }
        }
    }

    private func shade(_ amount: Double, _ isDark: Bool) -> some View { (isDark ? Color.black : .white).opacity(amount) }

    private func drawing(_ effect: Wallpaper.Effect, _ isDark: Bool) -> EffectLook {
        EffectLook(style: effect.style, colors: Wallpaper.colors(look.colours, isDark: isDark), isDark: isDark,
                   speed: isMoving ? look.movement.speed : 0, sharpness: isTile ? 420 : backdrop == .picture ? 1280 : effect.sharpness)
    }

    @ViewBuilder private func effect(_ effect: Wallpaper.Effect, _ isDark: Bool) -> some View {
        let drawing = self.drawing(effect, isDark), deep = drawing.colors[0]
        // Shows until the effect is ready.
        LinearGradient(colors: [Color(parts: deep), Color(parts: Wallpaper.blend(deep, drawing.colors[1], 0.4))], startPoint: .top, endPoint: .bottom)
        EffectView(look: drawing)
    }
}

private struct PictureArt: View {
    var item: WallpaperLibrary.Item
    var look: Wallpaper
    var overlay: EffectLook?
    var isMoving: Bool
    var isStrip: Bool
    @State private var loaded: (key: String, image: UIImage)?

    var body: some View {
        let library = WallpaperLibrary.shared, blur = item.isVideo ? (isStrip ? 0.6 : 0) : look.blur
        let key = WallpaperLibrary.key(item.id, blur: blur)
        // While another blur is worked out, the last picture stays.
        let shown = library.prepared(key).map { (key: key, image: $0) } ?? loaded
        Color.clear
            .overlay {
                // The still picture stays underneath, so there is never a gap while the moving one gets ready.
                if let shown { Image(uiImage: shown.image).resizable().scaledToFill() }
            }
            .overlay {
                if let shown, let overlay, !item.isVideo, let picture = shown.image.cgImage {
                    EffectView(look: overlay, picture: picture, pictureKey: shown.key)
                }
            }
            .overlay { if item.isVideo, !isStrip { VideoSurface(id: item.id, isPlaying: isMoving) } }
            .clipped()
            .task(id: key) {
                if let image = await library.prepare(item.id, blur: blur), !Task.isCancelled { loaded = (key, image) }
            }
    }
}

// MARK: Video

/// One silent player for the whole app. The page on screen borrows it.
@MainActor
final class WallpaperPlayer {
    static let shared = WallpaperPlayer()
    let player = AVQueuePlayer()
    private var loop: AVPlayerLooper?
    private var id = ""

    private init() {
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        player.allowsExternalPlayback = false
    }

    func load(_ new: String) {
        guard new != id else { return }
        id = new
        loop?.disableLooping()
        player.removeAllItems()
        loop = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: WallpaperLibrary.video(new)))
    }
}

private struct VideoSurface: UIViewRepresentable {
    var id: String
    var isPlaying: Bool

    func makeUIView(context: Context) -> VideoLayerView { VideoLayerView() }
    func updateUIView(_ view: VideoLayerView, context: Context) { view.show(id, isPlaying) }
    static func dismantleUIView(_ view: VideoLayerView, coordinator: ()) { view.release() }
}

private final class VideoLayerView: UIView {
    private struct Weak { weak var view: VideoLayerView? }
    /// The views on screen, the newest last. Only one layer can show the player, and that is the newest one's.
    private static var onScreen: [Weak] = []
    private var id = ""
    private var isPlaying = false

    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var video: AVPlayerLayer { layer as! AVPlayerLayer }

    func show(_ id: String, _ isPlaying: Bool) {
        guard id != self.id || isPlaying != self.isPlaying else { return }
        self.id = id
        self.isPlaying = isPlaying
        follow()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        follow()
    }

    private func follow() {
        guard window != nil, !id.isEmpty else { return release() }
        if !Self.onScreen.contains(where: { $0.view === self }) { Self.onScreen.append(Weak(view: self)) }
        Self.showNewest()
    }

    func release() {
        video.player = nil
        Self.onScreen.removeAll { $0.view === self }
        Self.showNewest()
    }

    private static func showNewest() {
        onScreen.removeAll { $0.view == nil }
        let shared = WallpaperPlayer.shared
        guard let top = onScreen.last?.view else { return shared.player.pause() }
        for other in onScreen.dropLast() { other.view?.video.player = nil }
        shared.load(top.id)
        top.video.videoGravity = .resizeAspectFill
        if top.video.player == nil { top.video.player = shared.player }
        if top.isPlaying { shared.player.play() } else { shared.player.pause() }
    }
}

// MARK: - Settings page

struct WallpaperView: View {
    @Environment(Store.self) private var store
    @State private var chosen: [PhotosPickerItem] = []
    @State private var adding = 0
    @State private var failed = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)

    var body: some View {
        @Bindable var layout = Layout.shared
        let library = WallpaperLibrary.shared, kind = layout.backdrop
        List { Group {
            if let sample = store.db.transactions.max(by: { $0.date < $1.date }) {
                Section("Preview") { TransactionRow(t: sample) }.listRowBackground(Color.cardRow)
            }
            Section("Backgrounds") {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach([Layout.Backdrop.standard, .tinted, .gradient], id: \.self) { one in
                        tile(one.title, id: one.rawValue, isChosen: kind == one) { layout.backdrop = one } art: { WallpaperArt(backdrop: one, look: layout.wallpaper) }
                    }
                    ForEach(Wallpaper.Effect.allCases) { one in
                        let look = with(layout.wallpaper) { $0.effect = one; $0.dim = 0 }
                        tile(one.title, id: one.rawValue, isChosen: kind == .effect && layout.wallpaper.effect == one) {
                            layout.wallpaper.effect = one
                            layout.backdrop = .effect
                        } art: { WallpaperArt(backdrop: .effect, look: look, isTile: true) }
                    }
                }
                .bare()
            }
            Section {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(library.items) { item in
                        tile(item.isVideo ? "Video" : "Picture", id: "picture", isChosen: kind == .picture && layout.wallpaper.picture == item.id) {
                            layout.wallpaper.picture = item.id
                            layout.backdrop = .picture
                        } art: {
                            Color(.tertiarySystemFill)
                                .overlay { if let image = library.small[item.id] { Image(uiImage: image).resizable().scaledToFill() } }
                                .overlay(alignment: .topLeading) { if item.isVideo { Image(systemName: "play.fill").font(.caption).foregroundStyle(.white).shadow(radius: 3).padding(9) } }
                                .task { await library.loadSmall(item) }
                        }
                        .contextMenu { Button("Remove", systemImage: "trash", role: .destructive) { layout.animate { library.remove(item) } } }
                    }
                    PhotosPicker(selection: $chosen, maxSelectionCount: 10, matching: .any(of: [.images, .videos])) {
                        VStack(spacing: 6) {
                            if adding > 0 { ProgressView() } else { Image(systemName: "plus").font(.title3.weight(.semibold)) }
                            Text(adding > 0 ? "Adding…" : "Add").font(.caption)
                        }
                        .frame(maxWidth: .infinity, minHeight: 130)
                        .background(Color.cardFill, in: RoundedRectangle(cornerRadius: 18))
                    }
                    .buttonStyle(PressStyle())
                    .disabled(adding > 0)
                    .accessibilityIdentifier("add-wallpaper")
                }
                .bare()
            } header: { Text("Your pictures and videos") } footer: {
                Text("They stay on this iPhone. Videos play without sound, up to 30 seconds. Touch and hold one to remove it.")
            }
            if kind == .effect || kind == .picture { options(layout, isVideo: library.current?.isVideo == true).listRowBackground(Color.cardRow) }
        }.listRowBackground(Color.cardRow) }
        .listLook()
        .navigationTitle("Wallpaper")
        .onChange(of: chosen) { _, new in
            guard !new.isEmpty, adding == 0 else { return }
            Task {
                await add(new)
                // Not before: the chooser may stop handing over what is no longer chosen.
                chosen = []
            }
        }
        .alert("That picture or video could not be added.", isPresented: $failed) { Button("OK") {} }
        .sensoryFeedback(.selection, trigger: layout.backdrop)
        .sensoryFeedback(.selection, trigger: layout.wallpaper.effect)
    }

    @ViewBuilder private func options(_ layout: Layout, isVideo: Bool) -> some View {
        @Bindable var layout = layout
        let isPicture = layout.backdrop == .picture, hasEffect = !isPicture || layout.wallpaper.overlay != nil && !isVideo
        Section {
            if isPicture, WallpaperLibrary.shared.items.count > 1 { Toggle("A different one each time iRich opens", isOn: $layout.wallpaper.shuffles) }
            if isPicture, !isVideo {
                Picker("Moving effect", selection: $layout.wallpaper.overlay) {
                    Text("None").tag(Wallpaper.Effect?.none)
                    ForEach(Wallpaper.Effect.allCases) { Text($0.title).tag(Wallpaper.Effect?.some($0)) }
                }
            }
            if hasEffect { PaletteRow(selection: $layout.wallpaper.colours) }
            if hasEffect || isVideo {
                Picker("Movement", selection: $layout.wallpaper.movement) { ForEach(Wallpaper.Movement.allCases, id: \.self) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented)
            }
            if isPicture, !isVideo { slider("Blur", $layout.wallpaper.blur, 0...1) }
            slider("Dim", $layout.wallpaper.dim, 0...1)
            slider("Solid cards", $layout.wallpaper.solid, 0...1)
        } header: { Text("Adjust") } footer: {
            Text("iRich always dims a wallpaper as much as its text needs. Movement stops in Low Power Mode, and when Animations or the iPhone's own motion is turned off.")
        }
    }

    private func slider(_ title: LocalizedStringKey, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 14) {
            Text(title).frame(width: 92, alignment: .leading)
            Slider(value: value, in: range, step: 0.05) { Text(title) }
        }
    }

    private func tile<Art: View>(_ title: LocalizedStringKey, id: String, isChosen: Bool, choose: @escaping () -> Void, @ViewBuilder art: () -> Art) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18), picture = art()
        return Button(action: choose) {
            Color.clear.frame(height: 130)
                .overlay { picture }
                .overlay(alignment: .bottom) {
                    Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color(.systemBackground).opacity(0.8), in: Capsule())
                        .padding(8)
                }
                .overlay(alignment: .topTrailing) {
                    if isChosen { Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.white, Layout.shared.accentColor).padding(7) }
                }
                .clipShape(shape)
                .overlay { shape.strokeBorder(isChosen ? Layout.shared.accentColor : Color(.separator), lineWidth: isChosen ? 3 : 0.5) }
                .contentShape(shape)
        }
        .buttonStyle(PressStyle())
        .contentShape(.contextMenuPreview, shape)
        .accessibilityLabel(title)
        .accessibilityIdentifier("wallpaper-\(id)")
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }

    private func with(_ look: Wallpaper, _ change: (inout Wallpaper) -> Void) -> Wallpaper {
        var copy = look
        change(&copy)
        return copy
    }

    private func add(_ list: [PhotosPickerItem]) async {
        adding = list.count
        for item in list {
            do {
                let types = item.supportedContentTypes
                if types.contains(where: { $0.conforms(to: .movie) }), !types.contains(where: { $0.conforms(to: .image) }) {
                    guard let file = try await item.loadTransferable(type: PickedVideo.self) else { throw WallpaperLibrary.Problem.unreadable }
                    defer { try? FileManager.default.removeItem(at: file.url) }
                    try await WallpaperLibrary.shared.add(video: file.url)
                } else {
                    guard let data = try await item.loadTransferable(type: Data.self) else { throw WallpaperLibrary.Problem.unreadable }
                    try await WallpaperLibrary.shared.add(picture: data)
                }
            } catch { failed = true }
            adding -= 1
        }
        adding = 0
    }
}

private extension View {
    /// A row without a card behind it.
    func bare() -> some View { listRowInsets(EdgeInsets()).listRowBackground(Color.clear).listRowSeparator(.hidden) }
}

private struct PickedVideo: Transferable {
    var url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            // The file is gone once this returns, so keep a copy.
            let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + received.file.pathExtension)
            try FileManager.default.copyItem(at: received.file, to: copy)
            return PickedVideo(url: copy)
        }
    }
}

private struct PaletteRow: View {
    @Binding var selection: String
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Wallpaper.palettes, id: \.self) { name in
                    let colors = Wallpaper.colors(name, isDark: true)
                    Button { selection = name } label: {
                        Circle().fill(LinearGradient(colors: [Color(parts: colors[2]), Color(parts: colors[1]), Color(parts: colors[0])], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 34, height: 34)
                            .overlay { if selection == name { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.white) } }
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel(Wallpaper.name(name))
                    .accessibilityIdentifier("palette-\(name)")
                    .accessibilityAddTraits(selection == name ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }
}
