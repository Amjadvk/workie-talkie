import Foundation
import AVFoundation

/// Captures the microphone, downsamples to 16 kHz mono Int16 (plenty for voice, small
/// on the wire) and hands each chunk to a sink for transmission.
///
/// The tricky part is Bluetooth. Opening the microphone makes macOS move a wireless
/// headset into its call profile, which tears the audio route down and rebuilds it —
/// taking anywhere from tens to hundreds of milliseconds, and swallowing any sound
/// playing at that moment. Closing the microphone switches it back. So:
///
///  * Starting capture is done off the main thread, because that switch blocks, and
///    blocking the main thread is what made the button feel erratic.
///  * `onReady` fires when the route is genuinely up, which is the only safe moment to
///    sound the local beep.
///  * The microphone is kept alive for a short grace period after you stop talking.
///    Conversation is bursty, so the next press almost always finds it already warm —
///    no switch, and an instant beep. Once the grace period lapses the microphone is
///    released properly, so a headset returns to full quality for everything else.
final class AudioSender {
    /// Target wire format: 16 kHz, mono, 16-bit signed, interleaved.
    private let wireFormat = AVAudioFormat(commonFormat: .pcmFormatInt16,
                                           sampleRate: 16_000,
                                           channels: 1,
                                           interleaved: true)!

    /// Called on main once capture is running and it is safe to play the local beep.
    var onReady: (() -> Void)?
    /// Called on main if the microphone could not be opened at all.
    var onFailure: (() -> Void)?
    /// Input level, 0…1, roughly ten times a second.
    var onLevel: ((Float) -> Void)?

    /// How long the microphone stays warm after a transmission.
    private let gracePeriod: TimeInterval = 6

    private let queue = DispatchQueue(label: "workietalkie.capture")
    private var engine: AVAudioEngine?
    private var converter: AVAudioConverter?
    /// Non-nil only while actually transmitting. The tap keeps running during the
    /// grace period; its buffers are simply dropped.
    private var sink: ((Data) -> Void)?
    private var releaseWork: DispatchWorkItem?
    private var lastLevelReport = Date.distantPast
    /// Counts tap callbacks, so we can tell an open microphone from a working one.
    private var buffersSeen = 0
    private var watchdog: DispatchWorkItem?
    /// One automatic rebuild per transmission, so a genuinely dead microphone cannot
    /// put us in a loop.
    private var rebuiltThisTurn = false
    private var configObserver: NSObjectProtocol?

    init() {
        // A headset connecting or disconnecting changes the audio hardware
        // configuration, and AVAudioEngine responds by stopping itself. The playback
        // side has always watched for this; capture did not, which is why plugging in
        // a headset could leave somebody's voice reaching nobody while their own
        // playback followed the new device perfectly — output adapted, input did not.
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    deinit {
        if let configObserver = configObserver {
            NotificationCenter.default.removeObserver(configObserver)
        }
    }

    // Automatic gain. A Mac's system input level is often left low — by the user, or by
    // a meeting app that adjusts it — and quiet speech then arrives too faint to carry.
    // Rather than reaching into that system-wide setting, the level is corrected here.
    //
    // Crucially this happens on the FLOAT samples straight from the microphone, before
    // they are reduced to 16-bit. Boosting at this point costs essentially nothing in
    // quality; boosting an already-quantised signal would amplify its noise instead.
    private var currentGain: Float = 1
    /// How loud we aim to make speech peak.
    private let targetPeak: Float = 0.55
    private let maxGain: Float = 14
    /// Quieter than this is treated as a gap between words, not speech, so the gain is
    /// held rather than winding up to amplify room noise.
    private let speechFloor: Float = 0.004

    /// Whether the microphone is currently open — readable from any thread, because the
    /// app needs to know whether releasing it will cost a route switch.
    private let warmLock = NSLock()
    private var warm = false
    var isWarm: Bool {
        warmLock.lock(); defer { warmLock.unlock() }
        return warm
    }
    private func setWarm(_ value: Bool) {
        warmLock.lock(); warm = value; warmLock.unlock()
    }

    /// Begin transmitting. Returns immediately; `onReady` follows.
    func start(sink: @escaping (Data) -> Void) {
        queue.async { [weak self] in
            guard let self = self else { return }

            self.releaseWork?.cancel()
            self.releaseWork = nil
            self.sink = sink
            self.rebuiltThisTurn = false
            self.ensureEngine(announce: true)
        }
    }

    /// Make sure there is a *running* capture engine. Runs on `queue`.
    ///
    /// The warm path used to check only that the engine object existed. An engine that
    /// macOS had stopped underneath us — which is what a device change does — passed
    /// that check happily, so the beep sounded, the button lit up, and not one sample
    /// was ever captured.
    private func ensureEngine(announce: Bool) {
        if let engine = engine, engine.isRunning {
            self.notifyReady(announce)
            armWatchdog()
            return
        }
        if engine != nil { releaseMicrophone() }    // stale — rebuild from scratch
        buildEngine(attempt: 1, announce: announce)
    }

    private func buildEngine(attempt: Int, announce: Bool) {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let inputFormat = input.inputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0,
              let converter = AVAudioConverter(from: inputFormat, to: self.wireFormat) else {
            // A Bluetooth headset reports no usable format at all for a moment while it
            // changes profile. That is something to wait out, not to give up on — the
            // old code failed outright, which meant the first press after connecting a
            // headset simply did nothing.
            return retryOrFail(attempt: attempt, announce: announce,
                               reason: "no usable microphone format")
        }
        self.converter = converter

        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) { [weak self] buffer, _ in
            self?.queue.async {
                guard let self = self else { return }
                self.buffersSeen &+= 1
                self.process(buffer)
            }
        }

        engine.prepare()
        do {
            // Blocks while a Bluetooth headset changes profile. That is exactly why
            // this whole method runs off the main thread.
            try engine.start()
            self.engine = engine
            self.setWarm(true)
            self.notifyReady(announce)
            self.armWatchdog()
        } catch {
            self.converter = nil
            retryOrFail(attempt: attempt, announce: announce,
                        reason: "engine error: \(error)")
        }
    }

    private func retryOrFail(attempt: Int, announce: Bool, reason: String) {
        guard attempt < 4 else {
            NSLog("Workie Talkie: microphone unavailable (%@)", reason)
            sink = nil
            notify(onFailure)
            return
        }
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self, self.sink != nil else { return }
            self.buildEngine(attempt: attempt + 1, announce: announce)
        }
    }

    private func notifyReady(_ announce: Bool) {
        if announce { notify(onReady) }
    }

    /// An open microphone is not the same as a working one. If nothing arrives shortly
    /// after starting, rebuild once — this is the last line of defence for the case
    /// where the route came up but the device underneath it had already moved on.
    private func armWatchdog() {
        watchdog?.cancel()
        let mark = buffersSeen
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.sink != nil else { return }
            guard self.buffersSeen == mark, !self.rebuiltThisTurn else { return }
            self.rebuiltThisTurn = true
            NSLog("Workie Talkie: microphone opened but captured nothing — rebuilding")
            self.releaseMicrophone()
            self.buildEngine(attempt: 1, announce: false)
        }
        watchdog = work
        queue.asyncAfter(deadline: .now() + 0.7, execute: work)
    }

    /// The audio hardware changed. The engine has stopped itself, so throw it away —
    /// and if we are mid-sentence, build a replacement immediately rather than leaving
    /// the rest of what is being said to fall on the floor.
    private func handleConfigurationChange() {
        queue.async { [weak self] in
            guard let self = self, self.engine != nil else { return }
            let talking = self.sink != nil
            self.releaseMicrophone()
            if talking {
                self.rebuiltThisTurn = false
                self.buildEngine(attempt: 1, announce: false)
            }
        }
    }

    /// Stop transmitting. The microphone is released a few seconds later unless another
    /// transmission starts first.
    func stop() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.sink = nil
            self.notify { self.onLevel?(0) }

            self.releaseWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.releaseMicrophone() }
            self.releaseWork = work
            self.queue.asyncAfter(deadline: .now() + self.gracePeriod, execute: work)
        }
    }

    /// Hand the microphone back to the system. Must run on `queue`.
    private func releaseMicrophone() {
        watchdog?.cancel()
        watchdog = nil
        guard let engine = engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        engine.reset()
        // Dropping the last reference is the part that actually frees the device and
        // lets a Bluetooth headset return to high quality.
        self.engine = nil
        converter = nil
        currentGain = 1
        setWarm(false)
        lastLevelReport = .distantPast
    }

    /// Release the microphone right now — used when the app is shutting down.
    func releaseNow() {
        queue.async { [weak self] in
            self?.releaseWork?.cancel()
            self?.releaseWork = nil
            self?.sink = nil
            self?.releaseMicrophone()
        }
    }

    private func notify(_ block: (() -> Void)?) {
        guard let block = block else { return }
        DispatchQueue.main.async(execute: block)
    }

    // MARK: - Capture

    /// Runs on `queue`.
    private func process(_ buffer: AVAudioPCMBuffer) {
        // Between transmissions the tap keeps running so the route stays up; those
        // buffers are not wanted.
        guard let sink = sink, let converter = converter else { return }

        let buffer = boosted(buffer)
        reportLevel(of: buffer)

        let ratio = wireFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: wireFormat, frameCapacity: capacity) else { return }

        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        if let error = error {
            NSLog("Workie Talkie convert error: \(error)")
            return
        }

        guard let channel = out.int16ChannelData, out.frameLength > 0 else { return }
        let count = Int(out.frameLength)

        // Packet: [0x10][Int16 LE samples…]
        var data = Data(count: 1 + count * 2)
        data[0] = Networker.audio
        data.withUnsafeMutableBytes { raw in
            let dst = raw.baseAddress!.advanced(by: 1)
            memcpy(dst, channel[0], count * 2)
        }
        sink(data)
    }

    /// Return a gain-corrected copy of the captured audio. The tap's buffer belongs to
    /// the engine, so it is never written to directly.
    private func boosted(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        let frames = Int(buffer.frameLength)
        guard frames > 0,
              let source = buffer.floatChannelData,
              let copy = AVAudioPCMBuffer(pcmFormat: buffer.format,
                                          frameCapacity: buffer.frameCapacity),
              let destination = copy.floatChannelData
        else { return buffer }
        copy.frameLength = buffer.frameLength

        let channels = Int(buffer.format.channelCount)
        var peak: Float = 0
        for channel in 0..<channels {
            for frame in 0..<frames { peak = max(peak, abs(source[channel][frame])) }
        }
        updateGain(forPeak: peak)

        let gain = currentGain
        for channel in 0..<channels {
            for frame in 0..<frames {
                destination[channel][frame] = softLimit(source[channel][frame] * gain)
            }
        }
        return copy
    }

    /// Move towards the gain this buffer wants: quickly when it needs to come down, so
    /// a sudden loud word cannot clip, and slowly when coming up, so the level does not
    /// audibly pump between words.
    private func updateGain(forPeak peak: Float) {
        guard peak > speechFloor else { return }   // silence — hold the current gain
        let desired = min(max(targetPeak / peak, 1), maxGain)
        let rate: Float = desired < currentGain ? 0.4 : 0.03
        currentGain += (desired - currentGain) * rate
    }

    /// Round off anything approaching full scale instead of clipping it flat.
    @inline(__always)
    private func softLimit(_ x: Float) -> Float {
        let knee: Float = 0.8
        if x > knee { return knee + (1 - knee) * tanh((x - knee) / (1 - knee)) }
        if x < -knee { return -knee + (1 - knee) * tanh((x + knee) / (1 - knee)) }
        return x
    }

    /// Peak level, throttled to about ten reports a second.
    private func reportLevel(of buffer: AVAudioPCMBuffer) {
        guard let onLevel = onLevel, let channel = buffer.floatChannelData?[0] else { return }
        let now = Date()
        guard now.timeIntervalSince(lastLevelReport) > 0.1 else { return }
        lastLevelReport = now

        var peak: Float = 0
        for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(channel[i])) }
        let level = min(1, peak * 1.15)   // already gain-corrected — just a little headroom
        DispatchQueue.main.async { onLevel(level) }
    }
}
