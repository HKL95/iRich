import AVFoundation
import IRichCore
import PhotosUI
import Speech
import SwiftUI
import Vision

/// Fills in a record from typed words, speech, or a picture of a receipt. All of it runs on the phone.
struct SmartView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var photo: PhotosPickerItem?
    @State private var request: EntryRequest?
    @State private var message: String?
    @State private var busy = false
    @State private var listener = Listener()
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("Lunch 12.50 yesterday with Cash", text: $text, axis: .vertical).lineLimit(3...6).focused($focused)
                    Button("Fill in the record") { read() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: { Text("Say what it was, how much, and if you like when and which account.") }
                Section {
                    Button { toggleListening() } label: {
                        Label(listener.isOn ? "Stop and fill in" : "Speak", systemImage: listener.isOn ? "stop.circle.fill" : "mic")
                    }
                    PhotosPicker(selection: $photo, matching: .images) { Label("Read a receipt or screenshot", systemImage: "doc.text.viewfinder") }
                    if busy { ProgressView() }
                }
                if let message { Section { Text(message).foregroundStyle(.secondary) } }
            }.listRowBackground(Color.cardRow) }
            .listLook()
            .navigationTitle("Smart entry")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .onChange(of: listener.words) { _, words in if !words.isEmpty { text = words } }
            .onChange(of: photo) { _, item in if let item { scan(item) } }
            .onDisappear { listener.stop() }
            .sheet(item: $request, onDismiss: { dismiss() }) { EntryView(request: $0) }
        }
    }

    private func read() {
        focused = false
        guard let t = SmartEntry.parse(text, in: store.db) else { return message = String(localized: "No amount was found. Try adding one, such as 12.50.") }
        request = EntryRequest(transaction: t, isNew: true)
    }

    private func toggleListening() {
        message = nil
        if listener.isOn {
            listener.stop()
            read()
        } else {
            focused = false
            Task { if let problem = await listener.start() { message = problem } }
        }
    }

    private func scan(_ item: PhotosPickerItem) {
        photo = nil
        busy = true
        message = nil
        Task {
            defer { busy = false }
            guard let data = try? await item.loadTransferable(type: Data.self) else { return message = String(localized: "That picture could not be opened.") }
            let lines = await TextReader.lines(in: data)
            guard var t = SmartEntry.parseReceipt(lines, in: store.db) else { return message = String(localized: "No amount was found in that picture.") }
            if let name = store.addPhoto(data) { t.photos = [name] }
            request = EntryRequest(transaction: t, isNew: true)
        }
    }
}

enum TextReader {
    static func lines(in data: Data) async -> [String] {
        await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.recognitionLanguages = ["en-US", "zh-Hans"]
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(data: data).perform([request])
            let found = (request.results ?? []).compactMap { r in r.topCandidates(1).first.map { (box: r.boundingBox, text: $0.string) } }
            return rows(found)
        }.value
    }

    /// Joins pieces that sit on the same printed row, so a label stays with its price.
    private static func rows(_ found: [(box: CGRect, text: String)]) -> [String] {
        var rows: [[(box: CGRect, text: String)]] = []
        for piece in found.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = rows.last?.first, abs(last.box.midY - piece.box.midY) < last.box.height * 0.5 { rows[rows.count - 1].append(piece) } else { rows.append([piece]) }
        }
        return rows.map { $0.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: "  ") }
    }
}

@MainActor @Observable
final class Listener {
    private(set) var isOn = false
    private(set) var words = ""
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?

    /// Kept off the main actor because the answer arrives on another thread.
    nonisolated private static func askForSpeech() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
    }

    /// Returns a message to show when listening can't start.
    func start() async -> String? {
        let speech = await Self.askForSpeech()
        guard speech == .authorized, await AVAudioApplication.requestRecordPermission() else {
            return String(localized: "Allow the microphone and speech recognition for iRich in the iPhone's Settings app.")
        }
        guard let recognizer = SFSpeechRecognizer() ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")), recognizer.isAvailable else {
            return String(localized: "Speech recognition isn't available right now.")
        }
        words = ""
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            // Keep the recording on the phone whenever the language allows it.
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            Self.tap(engine.inputNode, into: request)
            engine.prepare()
            try engine.start()
            self.request = request
            isOn = true
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let heard = result?.bestTranscription.formattedString
                let ended = error != nil || result?.isFinal == true
                Task { @MainActor in
                    guard let self, self.isOn else { return }
                    if let heard { self.words = heard }
                    if ended { self.stop() }
                }
            }
            return nil
        } catch {
            stop()
            return String(localized: "Listening could not start: \(error.localizedDescription)")
        }
    }

    /// Kept off the main actor because audio arrives on its own thread.
    nonisolated private static func tap(_ node: AVAudioInputNode, into request: SFSpeechAudioBufferRecognitionRequest) {
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: node.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
    }

    func stop() {
        guard isOn || engine.isRunning else { return }
        isOn = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        task?.finish()
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
