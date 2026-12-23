import AVFoundation

/// Pitidos y voz por encima de Google Maps y de la música.
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    private var busyUntil = Date.distantPast
    var enabled = true

    override init() {
        super.init()
        synth.delegate = self
        // Baja el volumen de la música y calla un momento la voz del navegador.
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .voicePrompt,
            options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
    }

    func say(_ text: String, urgent: Bool) {
        guard enabled else { return }
        if urgent {
            synth.stopSpeaking(at: .immediate)
            busyUntil = Date().addingTimeInterval(4)
        } else if Date() < busyUntil {
            return
        }
        try? AVAudioSession.sharedInstance().setActive(true)
        let u = AVSpeechUtterance(string: text)
        u.voice = AVSpeechSynthesisVoice(language: "es-ES")
        u.rate = 0.53
        // deja sonar antes el pitido
        u.preUtteranceDelay = (player?.isPlaying ?? false) ? 0.35 : 0
        synth.speak(u)
    }

    func beep(_ count: Int, _ freq: Double) {
        try? AVAudioSession.sharedInstance().setActive(true)
        player = try? AVAudioPlayer(data: Self.tone(count: count, freq: freq))
        player?.play()
        if !enabled { release(after: 1.5) }
    }

    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        release(after: 0.3)
    }

    /// Devuelve el sonido a las otras apps.
    private func release(after seconds: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, !self.synth.isSpeaking, !(self.player?.isPlaying ?? false) else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// WAV de pitidos cortos, creado al momento.
    private static func tone(count: Int, freq: Double) -> Data {
        let rate = 22050
        let on = rate * 13 / 100
        let off = rate * 4 / 100
        var pcm = Data()
        for _ in 0..<max(1, count) {
            for i in 0..<(on + off) {
                var sample: Int16 = 0
                if i < on {
                    let fade = min(1.0, Double(min(i, on - i)) / 200.0)
                    sample = Int16(sin(2 * Double.pi * freq * Double(i) / Double(rate)) * 24000 * fade)
                }
                withUnsafeBytes(of: sample.littleEndian) { pcm.append(contentsOf: $0) }
            }
        }
        var wav = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { wav.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); u32(36 + pcm.count)
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(rate); u32(rate * 2); u16(2); u16(16)
        wav.append(contentsOf: Array("data".utf8)); u32(pcm.count)
        wav.append(pcm)
        return wav
    }
}
