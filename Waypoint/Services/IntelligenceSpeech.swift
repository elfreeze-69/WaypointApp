import Foundation
import Speech
import AVFoundation
import Combine

@MainActor
final class IntelligenceSpeech: ObservableObject {
    @Published var active = false
    @Published var failure: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false

    func start(onText: @escaping (String) -> Void) async {
        stop()
        failure = nil
        let auth = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard auth == .authorized else { failure = "Permite el reconocimiento de voz en Ajustes."; return }
        let allowed = await AVAudioApplication.requestRecordPermission()
        guard allowed else { failure = "Permite el micrófono en Ajustes."; return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "es-ES")),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            failure = "El dictado local en español no está disponible."; return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.record, mode: .measurement, options: [])
            try AVAudioSession.sharedInstance().setActive(true)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate > 0 else { throw DeviceBridgeError.message("Micrófono no disponible") }
            let r = SFSpeechAudioBufferRecognitionRequest()
            r.requiresOnDeviceRecognition = true
            r.shouldReportPartialResults = true
            request = r
            input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in r.append(buffer) }
            tapInstalled = true
            engine.prepare()
            try engine.start()
            active = true
            task = recognizer.recognitionTask(with: r) { result, error in
                let spoken = result?.bestTranscription.formattedString
                let finished = result?.isFinal == true || error != nil
                Task { @MainActor in
                    if let spoken { onText(spoken) }
                    if finished { self.stop() }
                }
            }
        } catch { failure = error.localizedDescription; stop() }
    }
    func stop() {
        if engine.isRunning { engine.stop() }
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        if active { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        active = false
    }
}
