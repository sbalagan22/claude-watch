import AVFoundation
import Observation
import Speech
import WatchLink

/// Turns speech into text on the phone itself. Nothing is sent to anyone, and
/// where that isn't possible it says so instead.
@MainActor
@Observable
final class Dictation {
    private(set) var isListening = false
    private(set) var problem: String?

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?

    /// `update` gets everything heard so far, again and again.
    func start(update: @escaping @MainActor (String) -> Void) async {
        guard !isListening else { return }
        problem = nil
        guard await Self.askForSpeech(), await AVAudioApplication.requestRecordPermission() else {
            problem = "Allow the microphone and speech recognition in Settings to talk to Claude."
            return
        }
        guard let recognizer = SFSpeechRecognizer(), recognizer.supportsOnDeviceRecognition else {
            problem = "This iPhone can’t turn speech into text by itself in your language."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let engine = AVAudioEngine(), request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            request.addsPunctuation = true
            Self.feed(request, from: engine.inputNode)
            engine.prepare()
            try engine.start()
            (self.engine, self.request, isListening) = (engine, request, true)
            task = Self.recognize(request, with: recognizer) { [weak self] text, isOver in
                guard let self, self.request === request else { return }
                if let text { update(text) }
                if isOver { self.stop() }
            }
        } catch {
            problem = "The microphone isn’t available right now."
            stop()
        }
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        request?.endAudio()
        task?.finish()
        (engine, request, task, isListening) = (nil, nil, nil, false)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // These call back on threads of their own, so they are kept off the main actor.

    nonisolated private static func askForSpeech() async -> Bool {
        await withCheckedContinuation { done in SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) } }
    }

    nonisolated private static func feed(_ request: SFSpeechAudioBufferRecognitionRequest, from input: AVAudioInputNode) {
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in request.append(buffer) }
    }

    nonisolated private static func recognize(_ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
                                              _ report: @escaping @MainActor (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString, isOver = error != nil || result?.isFinal == true
            Task { @MainActor in report(text, isOver) }
        }
    }
}

/// Reads Claude's replies aloud.
@MainActor
final class Speaker {
    private let voice = AVSpeechSynthesizer()

    func say(_ text: String) {
        let words = Markdown.spoken(text)
        guard !words.isEmpty else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
        voice.speak(AVSpeechUtterance(string: words))
    }

    func stop() { voice.stopSpeaking(at: .immediate) }
}
