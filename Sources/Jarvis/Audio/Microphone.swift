import CoreAudio
import Foundation

struct Microphone: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    static var systemID: AudioDeviceID {
        var address = property(kAudioHardwarePropertyDefaultInputDevice)
        var value = AudioDeviceID(0)
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private static func property(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    static func inputs() -> [Microphone] {
        var address = property(kAudioHardwarePropertyDevices)
        let system = AudioObjectID(kAudioObjectSystemObject)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return devices.compactMap { id in
            var streams = property(kAudioDevicePropertyStreams)
            streams.mScope = kAudioDevicePropertyScopeInput
            var bytes: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(id, &streams, 0, nil, &bytes) == noErr, bytes > 0 else { return nil }
            func string(_ selector: AudioObjectPropertySelector) -> String? {
                var key = property(selector)
                var value: Unmanaged<CFString>?
                var length = UInt32(MemoryLayout.size(ofValue: value))
                guard AudioObjectGetPropertyData(id, &key, 0, nil, &length, &value) == noErr,
                      let result = value?.takeRetainedValue() else { return nil }
                return result as String
            }
            guard let uid = string(kAudioDevicePropertyDeviceUID), let name = string(kAudioObjectPropertyName) else { return nil }
            return Microphone(id: id, uid: uid, name: name)
        }
    }
}

struct MicrophoneGain {
    private(set) var gain: Float = 1

    mutating func update(rms: Float, peak: Float, floor: Float, count: Int, enabled: Bool, far: Bool) -> Float {
        guard enabled, rms > 0, peak > 0 else {
            gain = 1
            return gain
        }
        let contrast = min(1, max(0, (rms / max(floor, 0.0006) - 1.35) / 1.65))
        let limit: Float = far ? 5 : 3
        let target = 1 + contrast * (max(1, min(limit, 0.035 / rms, 0.008 / max(floor, 0.0006))) - 1)
        let rate = 1 - exp(-Float(count) / (target > gain ? 640 : 1600))
        gain = min(max(1, 0.92 / peak), gain + rate * (target - gain))
        return gain
    }

    static func noiseFloor(_ samples: [Float]) -> Float? {
        guard samples.count >= 10 else { return nil }
        let median = samples.sorted()[samples.count / 2]
        guard median > 0, median <= WakeAndSTTManager.maxAmbientFloorRMS else { return nil }
        return max(0.0006, median)
    }
}
