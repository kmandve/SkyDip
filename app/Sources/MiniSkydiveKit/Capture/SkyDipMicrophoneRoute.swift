import AVFoundation
import AudioToolbox
import CoreAudio

/// Remember the device UID locally. Core Audio's numeric ID may be recycled
/// after reconnect, and different headsets can have the same displayed name.
package struct SkyDipMicrophoneRoute: Identifiable, Equatable, Sendable {
    package let id: String
    package let name: String
    let device: AudioDeviceID

    static func resolve(_ uid: String, in devices: [Self]) -> Self? {
        guard !uid.isEmpty else { return nil }
        let found = devices.filter { $0.id == uid }
        return found.count == 1 ? found[0] : nil
    }

    private static func property(_ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal)
        -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func string(_ selector: AudioObjectPropertySelector, _ device: AudioDeviceID) -> String? {
        var address = property(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, let value else { return nil }
        let text = value.takeRetainedValue() as String
        return text.isEmpty ? nil : text
    }

    /// Enumeration opens no input streams and changes no sound preferences.
    package static func sources() -> [Self] {
        var address = property(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        let stride = MemoryLayout<AudioDeviceID>.stride
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr,
              Int(size) >= stride, Int(size) <= 2048 * stride, Int(size) % stride == 0 else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / stride)
        let status = ids.withUnsafeMutableBytes {
            AudioObjectGetPropertyData(system, &address, 0, nil, &size, $0.baseAddress!)
        }
        guard status == noErr else { return [] }
        return ids.prefix(Int(size) / stride).compactMap { device -> Self? in
            var streams = property(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeInput)
            var bytes: UInt32 = 0
            guard device != kAudioObjectUnknown,
                  AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &bytes) == noErr, bytes > 0,
                  let uid = string(kAudioDevicePropertyDeviceUID, device),
                  let title = string(kAudioObjectPropertyName, device) else { return nil }
            return Self(id: uid, name: title, device: device)
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    package static func title(for uid: String) -> String {
        if !uid.isEmpty { return resolve(uid, in: sources())?.name ?? "Microphone disconnected" }
        var device = AudioDeviceID(kAudioObjectUnknown)
        var address = property(kAudioHardwarePropertyDefaultInputDevice)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return "No microphone selected" }
        return string(kAudioObjectPropertyName, device) ?? "Mac sound input"
    }

    /// Bind just this input node. Never change the system input or output.
    static func bind(_ uid: String, to node: AVAudioInputNode) -> Bool {
        guard !uid.isEmpty else { return true }
        guard let mic = resolve(uid, in: sources()), let unit = node.audioUnit else { return false }
        var selected = mic.device
        let size = UInt32(MemoryLayout.size(ofValue: selected))
        let key = kAudioOutputUnitProperty_CurrentDevice
        guard AudioUnitSetProperty(unit, key, kAudioUnitScope_Global, 0, &selected, size) == noErr else { return false }
        return matches(uid, on: node)
    }

    static func matches(_ uid: String, on node: AVAudioInputNode) -> Bool {
        guard !uid.isEmpty else { return true }
        guard let unit = node.audioUnit else { return false }
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        return AudioUnitGetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                    0, &device, &size) == noErr &&
            string(kAudioDevicePropertyDeviceUID, device) == uid
    }
}
