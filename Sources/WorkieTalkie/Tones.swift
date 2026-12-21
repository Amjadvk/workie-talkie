import Foundation
import AVFoundation

/// The sounds that bracket a transmission, and how they are made.
///
/// Every tone here is synthesised rather than shipped as a file, so the set can grow
/// without the bundle doing the same. The one exception is `.signature`, which plays
/// the `chirp.*` / `roger.*` files bundled with the app — the Kerala police radio
/// sounds this app was built around, and still the default.
enum ToneKind: String {
    case start, end
}

enum Tone: String, CaseIterable, Identifiable {
    case signature      // the bundled chirp.mp3 — "tu-du-du-du-du"
    case chirp          // synthesised take on the same idea
    case ping
    case rise
    case trill
    case squelch
    case click
    case beep
    case doubleTick

    /// The sound that closes a transmission. Not offered as a choice — one recognisable
    /// "over" is worth more than a menu of them, and the same tick on everybody's
    /// machine is what makes it read as the end of a turn rather than as decoration.
    case signatureEnd

    var id: String { rawValue }

    /// Everything you can pick as your start sound. `signatureEnd` is deliberately
    /// absent: it is the fixed end tick, not an option.
    static var starts: [Tone] {
        [.signature, .chirp, .ping, .rise, .trill, .squelch, .click, .beep, .doubleTick]
    }

    var displayName: String {
        switch self {
        case .signature, .signatureEnd: return "Signature"
        case .chirp:      return "Chirp"
        case .ping:       return "Ping"
        case .rise:       return "Rise"
        case .trill:      return "Trill"
        case .squelch:    return "Squelch"
        case .click:      return "Click"
        case .beep:       return "Beep"
        case .doubleTick: return "Double"
        }
    }

    static func start(from raw: String?) -> Tone {
        guard let raw = raw, let t = Tone(rawValue: raw), starts.contains(t) else { return .signature }
        return t
    }

}

/// Renders a `Tone` into a PCM buffer. Pure maths — safe to call from anywhere,
/// including before the audio engine exists.
enum ToneFactory {

    /// Build `tone` at `gain` (0…1). Returns nil for the bundled-file tones, which
    /// are played by an `AVAudioPlayer` instead.
    static func buffer(_ tone: Tone, format: AVAudioFormat, gain: Float = 1) -> AVAudioPCMBuffer? {
        guard tone != .signature else { return nil }
        switch tone {
        case .chirp:      return pulses(format, [780, 1150, 1150, 1150, 1150], gain: gain)
        case .ping:       return pulses(format, [1_480], pulse: 0.075, decay: 9, gain: gain)
        case .rise:       return pulses(format, [700, 1_050, 1_400], pulse: 0.055, gap: 0.012,
                                        decay: 10, gain: gain)
        case .trill:      return pulses(format, [1_180, 1_560, 1_180, 1_560], pulse: 0.038,
                                        gap: 0.014, decay: 14, gain: gain)
        case .squelch:    return squelch(format, gain: gain)

        case .click:      return pulses(format, [2_600], pulse: 0.018, decay: 95, gain: gain, drive: 1.0)
        case .beep:       return pulses(format, [700], pulse: 0.14, decay: 16, gain: gain, drive: 1.0)
        case .doubleTick: return pulses(format, [1_700, 1_700], pulse: 0.026, gap: 0.045,
                                        decay: 60, gain: gain, drive: 1.0)

        // The fixed end tick, used only as a fallback if roger.* is missing from the
        // bundle — normally the recording plays instead.
        case .signatureEnd: return pulses(format, [1_900], pulse: 0.030, decay: 60,
                                          gain: gain, drive: 1.0)

        case .signature: return nil
        }
    }

    /// A run of enveloped sine pulses — the shape nearly every radio tone takes.
    /// `drive` above 1 soft-clips for the gritty two-way-radio timbre; at 1 the tone
    /// stays clean, which suits the end ticks.
    private static func pulses(_ format: AVAudioFormat,
                               _ freqs: [Double],
                               pulse: Double = 0.055,
                               gap: Double = 0.030,
                               decay: Double = 12,
                               gain: Float = 1,
                               drive: Double = 1.5) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        let pulseN = Int(sr * pulse), gapN = Int(sr * gap)
        let total = freqs.count * (pulseN + gapN)
        guard total > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(total)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(total)
        let ch = buffer.floatChannelData![0]
        for i in 0..<total { ch[i] = 0 }

        var idx = 0
        for f in freqs {
            for j in 0..<pulseN {
                guard idx < total else { break }
                let t = Double(j) / sr
                let attack = Float(min(1.0, t / 0.004))      // no click on the way in
                let env = attack * Float(exp(-t * decay))
                var s = sin(2 * .pi * f * t)
                if drive > 1 { s = tanh((s + 0.3 * sin(4 * .pi * f * t)) * drive) }
                ch[idx] = Float(s) * env * 0.28 * gain
                idx += 1
            }
            idx += gapN
            if idx >= total { break }
        }
        return buffer
    }

    /// A burst of filtered noise opening into a tone — the sound of a squelch tail.
    private static func squelch(_ format: AVAudioFormat, gain: Float) -> AVAudioPCMBuffer? {
        let sr = format.sampleRate
        let total = Int(sr * 0.20)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
                                            frameCapacity: AVAudioFrameCount(total)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(total)
        let ch = buffer.floatChannelData![0]

        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        var lowpass: Float = 0
        for i in 0..<total {
            let t = Double(i) / sr
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            let white = Float(Double((seed >> 33) & 0xFFFF) / 32767.5 - 1)
            lowpass += (white - lowpass) * 0.35              // take the fizz off
            // Noise leads, then hands over to a clean tone as the "carrier" locks.
            let noiseEnv = Float(exp(-t * 26.0))
            let toneEnv = Float(min(1, t / 0.05) * exp(-max(0, t - 0.05) * 14.0))
            let tone = Float(sin(2 * .pi * 1_240 * t))
            ch[i] = (lowpass * noiseEnv * 0.35 + tone * toneEnv * 0.30) * gain
        }
        return buffer
    }
}
