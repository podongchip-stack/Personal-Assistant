import AVFoundation
import Observation
import OSLog
import Speech

/// Turns Korean speech into text on the iPhone. The audio is neither stored nor sent anywhere.
@MainActor
@Observable
final class SpeechInput {
    private struct Update: Sendable {
        let text: String?
        let endsUtterance: Bool
        let isLast: Bool
        let error: String?
    }

    private(set) var isListening = false
    /// Also true while the last words are still being recognized after the microphone stopped.
    private(set) var isActive = false
    private(set) var problem: String?

    /// Identifies the current recording, so that late results of an earlier one are ignored.
    @ObservationIgnored private var session: UUID?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    @ObservationIgnored private var onText: ((String) -> Void)?
    /// After a silence, on-device recognition may start again with empty text, so finished parts are kept here.
    @ObservationIgnored private var finishedText = ""
    @ObservationIgnored private var utterance = ""
    @ObservationIgnored private var utteranceEnded = false
    @ObservationIgnored private let logger = Logger(subsystem: "PersonalAssistant", category: "Speech")

    /// Starts listening. `onText` gets everything heard since the start each time it changes.
    func start(onText: @escaping (String) -> Void) async {
        cancel()
        problem = nil
        let session = UUID()
        self.session = session
        isActive = true
        let isAllowed = await Self.requestAccess()
        guard self.session == session else { return }
        guard isAllowed else {
            fail("음성을 쓸 수 없어요. 설정에서 이 앱의 마이크와 음성 인식을 허용해 주세요.")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko_KR")),
              recognizer.supportsOnDeviceRecognition
        else {
            fail("이 iPhone에서는 한국어 음성을 기기 안에서 처리할 수 없어요. 설정 > 일반 > 키보드에서 받아쓰기를 켠 뒤 다시 해 보세요.")
            return
        }
        guard recognizer.isAvailable else {
            fail("지금은 음성 인식을 쓸 수 없어요. 잠시 뒤에 다시 해 보세요.")
            return
        }

        finishedText = ""
        utterance = ""
        utteranceEnded = false
        self.onText = onText
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        do {
            try startAudio(for: request)
        } catch {
            logger.error("Audio failed: \(error.localizedDescription)")
            fail("마이크를 켜지 못했어요. 다른 앱이 쓰고 있는지 확인해 주세요.")
            return
        }
        self.request = request
        isListening = true
        task = Self.recognize(request, with: recognizer) { [weak self] update in
            Task { @MainActor in self?.received(update, in: session) }
        }
    }

    /// Stops the microphone. The last words may still arrive.
    func stop() {
        guard isListening else { return }
        stopAudio()
        request?.endAudio()
    }

    /// Stops the microphone and ignores anything that has not arrived yet.
    func cancel() {
        session = nil
        isActive = false
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        onText = nil
    }

    private func fail(_ message: String) {
        cancel()
        problem = message
    }

    private func received(_ update: Update, in session: UUID) {
        guard self.session == session else { return }
        if let text = update.text, !text.isEmpty {
            if utteranceEnded, !text.hasPrefix(utterance) {
                finishedText += utterance + " "
            }
            utterance = text
            utteranceEnded = update.endsUtterance
            onText?(finishedText + utterance)
        }
        if let error = update.error {
            logger.error("Recognition failed: \(error)")
            let heardNothing = finishedText.isEmpty && utterance.isEmpty
            cancel()
            if heardNothing {
                problem = "말소리를 알아듣지 못했어요. 마이크를 누르고 다시 말해 주세요."
            }
        } else if update.isLast {
            cancel()
        }
    }

    // MARK: Audio

    private struct NoMicrophone: Error {}

    private func startAudio(for request: SFSpeechAudioBufferRecognitionRequest) throws {
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        let engine = AVAudioEngine()
        self.engine = engine
        let format = engine.inputNode.outputFormat(forBus: 0)
        // Installing a tap with an empty format would crash.
        guard format.sampleRate > 0, format.channelCount > 0 else { throw NoMicrophone() }
        Self.send(from: engine.inputNode, format: format, to: request)
        engine.prepare()
        try engine.start()
    }

    private func stopAudio() {
        isListening = false
        guard let engine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        self.engine = nil
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
            logger.error("Audio session did not stop: \(error.localizedDescription)")
        }
    }

    // The system calls the closures below on its own threads, so they must not belong to the main actor.

    private nonisolated static func requestAccess() async -> Bool {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    private nonisolated static func send(
        from node: AVAudioInputNode, format: AVAudioFormat, to request: SFSpeechAudioBufferRecognitionRequest
    ) {
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private nonisolated static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest,
        with recognizer: SFSpeechRecognizer,
        update: @escaping @Sendable (Update) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            update(Update(
                text: result?.bestTranscription.formattedString,
                endsUtterance: result?.speechRecognitionMetadata != nil,
                isLast: result?.isFinal ?? false,
                error: error?.localizedDescription
            ))
        }
    }
}
