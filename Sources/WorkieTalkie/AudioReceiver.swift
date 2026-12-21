import Foundation
import AVFoundation

/// Plays incoming voice, plus the chirp/roger tones that bracket a transmission.
///
/// Signal path:  player → mixer → speakers. The voice is passed through untouched —
/// no EQ, no distortion, no added noise. The "walkie-talkie" character comes from the
/// bundled start/end sounds instead of colouring the speech.
///
/// The engine is built on demand and released once things go quiet, so the app never
/// holds the shared output device while it has nothing to say.
final class AudioReceiver {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()    // incoming voice
    private let fxPlayer = AVAudioPlayerNode()  // chirp / roger tones

    /// 16 kHz mono float — matches the sender's wire rate.
    private let playFormat = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!

    /// Which tone opens a transmission. `.signature` plays the bundled chirp
    /// recording via the player below; everything else renders to `chirpBuffer`.
    private var startTone: Tone = .signature
    private var chirpBuffer: AVAudioPCMBuffer?   // rendered start tone
    /// The end tick, synthesised. Only reached if roger.* is missing from the bundle —
    /// the recording is what normally plays, and the end sound is not a choice.
    private var rogerBuffer: AVAudioPCMBuffer?

    // Optional user-supplied sound files (bundled in Resources). If present, these
    // are used instead of the synthesized tones above.
    private var chirpPlayer: AVAudioPlayer?
    private var rogerPlayer: AVAudioPlayer?
    private var knockPlayer: AVAudioPlayer?
    private var knockBuffer: AVAudioPCMBuffer?

    // Jitter buffer: hold a few packets before playback starts so brief network
    // hiccups don't cause gaps. ~3 packets ≈ 60 ms of smoothing latency.
    private var pending: [AVAudioPCMBuffer] = []
    private var priming = true
    private let primeCount = 3
    private var lastPacket = Date.distantPast
    /// While set in the future, hold incoming audio in the jitter buffer instead of
    /// playing it. Used when the microphone has just been released: that flips a
    /// Bluetooth headset back to high quality, and the route is unusable for a moment.
    /// Buffering across it means the teammate's beep and first words survive.
    private var settleUntil = Date.distantPast

    /// Level of the voice coming out of the speakers, 0…1, reported on the main
    /// thread roughly every packet. Drives the equaliser on the "is talking" popup, so
    /// the bars move with the actual voice rather than being decorative.
    var onLevel: ((Float) -> Void)?
    private var outLevel: Float = 0

    /// Every engine/jitter-buffer touch happens here, so playback never waits on the
    /// main thread (UI redraws were starving it) and the state has no races.
    private let audioQueue = DispatchQueue(label: "workietalkie.playback")
    private var isRunning = false
    private var idleStop: DispatchWorkItem?
    private var graphBuilt = false
    /// Remembered until the players actually exist.
    private var desiredChirpVolume: Float = 1
    /// Let go of the output device after this much quiet. Holding it open kept the
    /// shared device configured for our 16 kHz voice stream, which wrecked the
    /// quality of every other app's audio — especially over Bluetooth headphones.
    private let idleTimeout: TimeInterval = 4

    func start() {
        // Only pure computation here. Nothing in this method may touch the audio
        // hardware: attaching nodes, querying outputNode/mainMixerNode formats or
        // preparing an AVAudioPlayer all claim the shared output device, and on a
        // Bluetooth headset that alone is enough to drop it out of high-quality
        // A2DP — which is why simply launching the app degraded other apps' sound.
        // The graph is built on the first sound and torn down again when idle.
        renderTones()
        knockBuffer = makeKnock()

        // Follow output-device changes (e.g. plugging in earphones).
        NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine, queue: nil
        ) { [weak self] _ in
            self?.audioQueue.async { self?.reconfigure() }
        }
    }

    /// Build the graph. This is the first thing that touches the audio device, so it
    /// only ever runs when there is genuinely something to play.
    private func buildGraph() {
        guard !graphBuilt else { return }
        engine.attach(player)
        engine.attach(fxPlayer)

        // Voice goes straight to the mixer — no EQ, no distortion, no added hiss.
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        engine.connect(fxPlayer, to: engine.mainMixerNode, format: playFormat)

        // Hand the mixer's output to the hardware in the hardware's OWN format. If we
        // pushed our 16 kHz voice format all the way to the output node, macOS could
        // reconfigure the shared device to 16 kHz and every other app would sound
        // mangled until this app quit.
        let hardware = engine.outputNode.inputFormat(forBus: 0)
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: hardware)

        loadSoundFiles()
        graphBuilt = true
    }

    /// Detach everything so the engine stops holding the output device.
    private func tearDownGraph() {
        guard graphBuilt else { return }
        engine.detach(player)
        engine.detach(fxPlayer)
        graphBuilt = false
    }

    /// Spin the engine up if it isn't already, and push back the idle shutdown.
    /// Must be called on `audioQueue`.
    private func ensureRunning() {
        if !isRunning {
            buildGraph()
            engine.prepare()
            do {
                try engine.start()
                player.play()
                fxPlayer.play()
                isRunning = true
            } catch {
                NSLog("Workie Talkie playback engine error: \(error)")
                return
            }
        }
        scheduleIdleStop()
    }

    /// Release the output device once nothing has played for a while.
    private func scheduleIdleStop() {
        idleStop?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stopEngine() }
        idleStop = work
        audioQueue.asyncAfter(deadline: .now() + idleTimeout, execute: work)
    }

    private func stopEngine() {
        guard isRunning else { return }
        // Releasing the hardware means releasing these too.
        chirpPlayer?.stop()
        rogerPlayer?.stop()
        knockPlayer?.stop()
        player.stop()
        fxPlayer.stop()
        engine.stop()
        engine.reset()
        tearDownGraph()
        isRunning = false
        pending.removeAll()
        priming = true
    }

    /// The audio hardware changed (headphones plugged in, output switched). Drop the
    /// old graph; if we were mid-transmission, rebuild against the new device.
    /// Called on `audioQueue`.
    private func reconfigure() {
        let wasRunning = isRunning
        stopEngine()
        if wasRunning { ensureRunning() }
    }


    /// Handle a control datagram (talk start/end) → chirp / roger tones.
    /// Uses a bundled sound file if one was supplied, else the synthesized tone.
    func control(_ type: UInt8) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.ensureRunning()
            if type == Networker.talkStart {
                let wait = max(0, self.settleUntil.timeIntervalSinceNow)
                let sound = { [weak self] in
                    guard let self = self else { return }
                    if self.startTone == .signature, let p = self.chirpPlayer {
                        self.playFile(p)
                    } else {
                        self.schedule(self.chirpBuffer)
                    }
                }
                if wait > 0 {
                    self.audioQueue.asyncAfter(deadline: .now() + wait, execute: sound)
                } else {
                    sound()
                }
            } else if type == Networker.talkEnd {
                self.flushPending()      // don't lose the tail of the transmission
                self.priming = true      // re-prime for the next one
                if let p = self.rogerPlayer { self.playFile(p) } else { self.schedule(self.rogerBuffer) }
            }
        }
    }

    /// Hold playback for a moment while the audio route re-establishes. Nothing is
    /// discarded — it queues up and plays as soon as the route is ready.
    func settle(for seconds: TimeInterval) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.settleUntil = Date().addingTimeInterval(seconds)
            self.priming = true
        }
    }

    /// Play a knock nudge (bundled knock.* if present, else a synthesized double-thud).
    func playKnock() {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.ensureRunning()
            if let p = self.knockPlayer { self.playFile(p) } else { self.schedule(self.knockBuffer) }
        }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer?) {
        guard let buffer = buffer else { return }
        fxPlayer.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
    }

    private func playFile(_ player: AVAudioPlayer) {
        DispatchQueue.main.async {
            player.currentTime = 0
            player.play()
        }
    }

    /// Volume of the transmission-start beep only (0…1). The end tick is fixed.
    func setChirpVolume(_ volume: Float) {
        let v = max(0, min(1, volume))
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.desiredChirpVolume = v
            self.chirpPlayer?.volume = v
            // A synthesised tone has no volume control of its own — the level is
            // baked in, so it is re-rendered instead. It costs a few thousand sine
            // evaluations and only happens when the slider moves.
            self.renderTones()
        }
    }

    /// Choose which sound plays when a transmission opens. The end tick is fixed.
    func setStartTone(_ tone: Tone) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.startTone = tone
            self.renderTones()
        }
    }

    /// Render whichever tones are synthesised. Pure computation — it never touches
    /// the audio hardware, so it is safe to call before the engine exists.
    private func renderTones() {
        chirpBuffer = ToneFactory.buffer(startTone, format: playFormat, gain: desiredChirpVolume)
        rogerBuffer = ToneFactory.buffer(.signatureEnd, format: playFormat)
    }

    /// Play one tone on its own, for the Settings preview.
    func preview(_ tone: Tone) {
        audioQueue.async { [weak self] in
            guard let self = self else { return }
            self.ensureRunning()
            if tone == .signature, let player = self.chirpPlayer {
                self.playFile(player)
            } else {
                self.schedule(ToneFactory.buffer(tone, format: self.playFormat,
                                                 gain: self.desiredChirpVolume))
            }
        }
    }

    /// Look for chirp.* / roger.* in the app bundle (wav, mp3, m4a, caf, aiff).
    private func loadSoundFiles() {
        guard chirpPlayer == nil, rogerPlayer == nil, knockPlayer == nil else { return }
        chirpPlayer = loadPlayer(named: "chirp")
        rogerPlayer = loadPlayer(named: "roger")
        knockPlayer = loadPlayer(named: "knock")
        chirpPlayer?.volume = desiredChirpVolume
        // Deliberately NOT prepareToPlay() here. That call acquires the audio
        // hardware and holds it for the lifetime of the player, which kept the
        // output route claimed even when the engine was idle — enough to force a
        // Bluetooth headset into its low-quality call mode and grain up every other
        // app's audio. They are prepared on demand and released again in stopEngine().
    }

    private func loadPlayer(named base: String) -> AVAudioPlayer? {
        for ext in ["wav", "mp3", "m4a", "caf", "aiff", "aif"] {
            if let url = Bundle.main.url(forResource: base, withExtension: ext),
               let player = try? AVAudioPlayer(contentsOf: url) {
                return player
            }
        }
        return nil
    }

    /// Feed a chunk of received Int16 LE mono 16 kHz audio through the jitter buffer.
    func play(_ pcm: Data) {
        audioQueue.async { [weak self] in self?.enqueue(pcm) }
    }

    /// Runs on `audioQueue`.
    private func enqueue(_ pcm: Data) {
        ensureRunning()
        guard let buffer = makeBuffer(from: pcm) else { return }
        report(buffer)

        // A gap since the last packet means a new transmission — re-prime.
        let now = Date()
        if now.timeIntervalSince(lastPacket) > 0.30 {
            priming = true
            pending.removeAll()
        }
        lastPacket = now

        if priming {
            pending.append(buffer)
            let settled = Date() >= settleUntil
            if settled && pending.count >= primeCount { flushPending(); priming = false }
        } else {
            player.scheduleBuffer(buffer, completionHandler: nil)
        }
    }

    private func flushPending() {
        for b in pending { player.scheduleBuffer(b, completionHandler: nil) }
        pending.removeAll()
    }

    /// Peak of one packet, smoothed so the bars settle instead of flickering.
    private func report(_ buffer: AVAudioPCMBuffer) {
        guard let onLevel = onLevel, let data = buffer.floatChannelData?[0] else { return }
        var peak: Float = 0
        for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) }
        // Quick to rise so a word starts the bars at once, slower to fall so they
        // ride the phrase rather than strobing between syllables.
        let target = min(1, peak * 2.2)
        outLevel += (target - outLevel) * (target > outLevel ? 0.7 : 0.18)
        let level = outLevel
        DispatchQueue.main.async { onLevel(level) }
    }

    private func makeBuffer(from pcm: Data) -> AVAudioPCMBuffer? {
        let count = pcm.count / 2
        guard count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(count))
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.withUnsafeBytes { raw in
            let src = raw.bindMemory(to: Int16.self)
            let dst = buffer.floatChannelData![0]
            for i in 0..<count {
                dst[i] = Float(src[i]) / 32_768.0
            }
        }
        return buffer
    }

    // MARK: - Synthesized tones

    /// A synthesized "knock knock" — two short low damped thuds.
    private func makeKnock() -> AVAudioPCMBuffer? {
        let sr = playFormat.sampleRate
        let thud = 0.09, gap = 0.11
        let thudN = Int(sr * thud), gapN = Int(sr * gap)
        let total = 2 * thudN + gapN
        guard let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(total)) else { return nil }
        buffer.frameLength = AVAudioFrameCount(total)
        let ch = buffer.floatChannelData![0]
        for i in 0..<total { ch[i] = 0 }

        var idx = 0
        for _ in 0..<2 {
            for j in 0..<thudN {
                let t = Double(j) / sr
                let env = Float(exp(-t * 45.0))              // fast, woody decay
                let body = Float(sin(2 * .pi * 150 * t))     // low knock tone
                let click = Float(sin(2 * .pi * 320 * t)) * 0.4
                if idx < total { ch[idx] = (body + click) * env * 0.5 }
                idx += 1
            }
            idx += gapN
        }
        return buffer
    }
}
