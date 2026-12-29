import LocalAuthentication
import SwiftUI

/// Decides when the app is hidden and when it needs the passcode.
@MainActor @Observable
final class LockModel {
    enum State { case open, covered, locked }

    private(set) var state: State = Passcode.isSet ? .locked : .open
    private(set) var misses = 0
    /// Face ID was tried and did not let the user in, so the keys are offered.
    private(set) var faceFailed = false
    @ObservationIgnored private var phase = ScenePhase.inactive
    @ObservationIgnored private var leftAt: Date?
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var asking = false
    /// The Face ID prompt makes the app inactive for up to a second after it succeeds.
    /// The app is already unlocked then, so it must not be covered again.
    @ObservationIgnored private var justUnlocked = false
    @ObservationIgnored private var waitUntil = Date.distantPast

    private var usesBiometrics: Bool { UserDefaults.standard.object(forKey: "useBiometrics") as? Bool ?? true }

    func moved(to new: ScenePhase) {
        phase = new
        switch new {
        case .background:
            leftAt = Date()
            justUnlocked = false
            if state == .open, Passcode.isSet { state = .covered }
        case .inactive:
            lockIfAwayTooLong()
            if state == .open, !justUnlocked, Passcode.isSet { state = .covered }
        case .active:
            lockIfAwayTooLong()
            justUnlocked = false
            if state == .covered { state = .open }
            if state == .locked, usesBiometrics, !asked { askForFace() }
        @unknown default: break
        }
    }

    private func lockIfAwayTooLong() {
        guard let left = leftAt else { return }
        leftAt = nil
        // Coming back to the lock page offers Face ID again.
        if state == .locked {
            faceFailed = false
            return asked = false
        }
        guard Passcode.isSet, Date().timeIntervalSince(left) >= UserDefaults.standard.double(forKey: "lockDelay") else { return }
        asked = false
        faceFailed = false
        state = .locked
    }

    static var hasBiometrics: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) }

    func askForFace() {
        guard !asking else { return }
        asked = true
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return faceFailed = true }
        asking = true
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Unlock iRich") { ok, _ in
            Task { @MainActor in
                self.asking = false
                if ok { self.unlock() } else { self.faceFailed = true }
            }
        }
    }

    func check(_ code: String) async {
        guard Date() >= waitUntil else { return misses += 1 }
        // The check is slow on purpose, so it runs away from the screen's own work.
        if await Task.detached(priority: .userInitiated, operation: { Passcode.matches(code) }).value { return unlock() }
        misses += 1
        // Slow down guessing after a few misses.
        if misses >= 5 { waitUntil = Date().addingTimeInterval(Double(min(300, 15 * (misses - 4)))) }
    }

    private func unlock() {
        // If the app was left while Face ID was finishing, it has to be asked for again.
        guard state == .locked, phase != .background else { return }
        misses = 0
        waitUntil = .distantPast
        justUnlocked = phase != .active
        state = .open
    }
}

struct LockGate<Content: View>: View {
    var appearance: String
    @ViewBuilder var content: Content
    @Environment(\.scenePhase) private var phase
    @State private var model = LockModel()

    var body: some View {
        ZStack {
            // While locked the content stays in place, ready to show, but can't be seen, touched or read out.
            content.accessibilityHidden(model.state == .locked)
            if model.state != .open { Rectangle().fill(.background).ignoresSafeArea() }
        }
        .background(LockCover(model: model, state: model.state, appearance: appearance))
        .onChange(of: phase, initial: true) { _, new in model.moved(to: new) }
    }
}

/// Sheets sit above the main window, so the lock goes in a window of its own.
/// The window is made once and kept, which lets it appear at once and fade away over the finished screen.
struct LockCover: UIViewRepresentable {
    var model: LockModel
    var state: LockModel.State
    var appearance: String

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.cover = self
        anchor.apply()
    }

    final class Anchor: UIView {
        var cover: LockCover?
        private var lock: UIWindow?
        private var fade: UIViewPropertyAnimator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            guard let cover else { return }
            cover.state == .open ? hide() : show(cover)
        }

        private func show(_ cover: LockCover) {
            guard let scene = window?.windowScene else { return }
            fade?.stopAnimation(true)
            fade = nil
            let lock = self.lock ?? UIWindow(windowScene: scene)
            if self.lock == nil {
                lock.windowLevel = .alert + 1
                let page = UIHostingController(rootView: LockView(model: cover.model))
                page.view.backgroundColor = .systemBackground
                lock.rootViewController = page
                self.lock = lock
            }
            // Match the app's own light or dark setting, so unlocking doesn't flash from one to the other.
            lock.overrideUserInterfaceStyle = cover.appearance == "dark" ? .dark : cover.appearance == "light" ? .light : .unspecified
            lock.alpha = 1
            lock.transform = .identity
            lock.isUserInteractionEnabled = true
            lock.isHidden = false
        }

        private func hide() {
            guard let lock, !lock.isHidden, fade == nil else { return }
            lock.isUserInteractionEnabled = false
            let animator = UIViewPropertyAnimator(duration: 0.25, curve: .easeOut) {
                lock.alpha = 0
                if !UIAccessibility.isReduceMotionEnabled { lock.transform = CGAffineTransform(scaleX: 1.08, y: 1.08) }
            }
            animator.addCompletion { [weak self] _ in
                lock.isHidden = true
                self?.fade = nil
            }
            fade = animator
            animator.startAnimation()
        }
    }
}

/// The same page covers the app in the app switcher and asks to unlock, so nothing jumps between the two.
/// With Face ID it is one button. The keys come only when they are needed.
struct LockView: View {
    var model: LockModel
    @State private var code = ""
    @State private var wantsKeys = false
    @State private var canUseFace = false
    @AppStorage("useBiometrics") private var biometrics = true

    private var showsKeys: Bool { !(biometrics && canUseFace) || wantsKeys || model.faceFailed || model.misses > 0 }

    var body: some View {
        let accent = Layout.shared.accentColor
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            VStack(spacing: 12) {
                AppIcon(size: showsKeys ? 56 : 92).shadow(color: accent.opacity(0.3), radius: 18, y: 8)
                Text(verbatim: "iRich").font(showsKeys ? .title3.weight(.bold) : .largeTitle.weight(.bold))
            }
            Spacer(minLength: 16)
            Group {
                if showsKeys {
                    VStack(spacing: 22) {
                        Text(model.misses == 0 ? "Enter your passcode" : "Wrong passcode")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(model.misses == 0 ? Color.secondary : Color.red)
                        PinPad(code: $code, misses: model.misses, face: biometrics && canUseFace ? { model.askForFace() } : nil) {
                            let entered = code
                            Task {
                                await model.check(entered)
                                code = ""
                            }
                        }
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                } else {
                    VStack(spacing: 18) {
                        Button { model.askForFace() } label: {
                            Image(systemName: "faceid").font(.system(size: 44))
                                .frame(width: 92, height: 92)
                                .foregroundStyle(.white)
                                .background(accent.gradient, in: Circle())
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityLabel("Use Face ID or Touch ID")
                        Button("Use passcode") { wantsKeys = true }.font(.subheadline.weight(.semibold))
                    }
                    .transition(.opacity)
                }
            }
            .opacity(model.state == .covered ? 0 : 1)
            Spacer(minLength: 24)
        }
        .animation(Layout.shared.motion, value: showsKeys)
        .animation(Layout.shared.motion, value: model.state)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if Layout.shared.backdrop == .standard {
                ZStack {
                    Color(.systemBackground)
                    LinearGradient(colors: [accent.opacity(0.22), accent.opacity(0.04), .clear], startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
            } else { WallpaperBackground() }
        }
        .tint(accent)
        .onAppear { canUseFace = LockModel.hasBiometrics }
        .onChange(of: model.state) { _, state in
            guard state == .locked else { return }
            code = ""
            wantsKeys = false
            canUseFace = LockModel.hasBiometrics
        }
    }
}

struct PinPad: View {
    @Binding var code: String
    var length = 6
    /// Counts wrong tries, so the dots shake each time it goes up.
    var misses = 0
    /// Shown as a key of its own, left of 0.
    var face: (() -> Void)?
    var done: () -> Void

    var body: some View {
        VStack(spacing: 24) {
            HStack(spacing: 14) {
                ForEach(0..<length, id: \.self) { i in
                    Circle().strokeBorder(Color.primary, lineWidth: 1.5)
                        .background(Circle().fill(i < code.count ? Color.primary : Color.clear))
                        .frame(width: 14, height: 14)
                        .scaleEffect(i < code.count ? 1.15 : 1)
                }
            }
            .animation(.snappy(duration: 0.15), value: code.count)
            .keyframeAnimator(initialValue: 0.0, trigger: misses) { dots, x in dots.offset(x: x) } keyframes: { _ in
                KeyframeTrack {
                    LinearKeyframe(-10.0, duration: 0.06)
                    LinearKeyframe(10.0, duration: 0.08)
                    LinearKeyframe(-6.0, duration: 0.08)
                    SpringKeyframe(0.0, duration: 0.2)
                }
            }
            .sensoryFeedback(.error, trigger: misses)
            .accessibilityLabel("\(code.count) of \(length) digits entered")
            Grid(horizontalSpacing: 22, verticalSpacing: 14) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow { ForEach(1..<4, id: \.self) { digit(String(row * 3 + $0)) } }
                }
                GridRow {
                    if let face {
                        Button(action: face) { Image(systemName: "faceid").font(.title).frame(width: 72, height: 72) }
                            .accessibilityLabel("Use Face ID or Touch ID")
                    } else { Color.clear.frame(width: 72, height: 72) }
                    digit("0")
                    Button { if !code.isEmpty { code.removeLast() } } label: {
                        Image(systemName: "delete.left").font(.title2).frame(width: 72, height: 72)
                    }
                    .accessibilityLabel("Delete")
                }
            }
            .buttonStyle(PressStyle())
        }
        .sensoryFeedback(.selection, trigger: code.count)
    }

    private func digit(_ value: String) -> some View {
        Button {
            guard code.count < length else { return }
            code += value
            // Let the last dot fill in before the answer is checked.
            if code.count == length { DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { done() } }
        } label: {
            Text(value).font(.title).frame(width: 72, height: 72).background(.regularMaterial, in: Circle())
        }
    }
}
