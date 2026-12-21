import CoreAudio
import Foundation

/// Reads and sets the macOS input level for the current microphone.
///
/// A Mac left with a low input level is the usual reason quiet speech does not carry —
/// often because a meeting app lowered it and never put it back. Workie Talkie raises
/// it when it finds it low, so nobody has to know the setting exists.
enum SystemAudio {

    /// Below this the microphone is raised automatically.
    static let lowThreshold: Float = 0.5
    /// What a low level is raised to.
    static let comfortableLevel: Float = 0.85

    private static func defaultInputDevice() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        var device = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                                &address, 0, nil, &size, &device)
        return (status == noErr && device != 0) ? device : nil
    }

    /// Element 0 is the master control; some devices only expose per-channel controls,
    /// so fall back to the first couple of channels.
    private static let elements: [AudioObjectPropertyElement] = [0, 1, 2]

    /// Current input level, 0…1, or nil if the device has no readable volume control
    /// (common for USB interfaces and some Bluetooth headsets).
    static func inputVolume() -> Float? {
        guard let device = defaultInputDevice() else { return nil }
        for element in elements {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            var value: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr {
                return Float(value)
            }
        }
        return nil
    }

    /// Set the input level. Returns false if the device exposes no settable control.
    @discardableResult
    static func setInputVolume(_ volume: Float) -> Bool {
        guard let device = defaultInputDevice() else { return false }
        var changed = false
        for element in elements {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: element)
            guard AudioObjectHasProperty(device, &address) else { continue }
            var settable: DarwinBoolean = false
            guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr,
                  settable.boolValue else { continue }
            var value = Float32(max(0, min(1, volume)))
            let size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectSetPropertyData(device, &address, 0, nil, size, &value) == noErr {
                changed = true
            }
        }
        return changed
    }
}
