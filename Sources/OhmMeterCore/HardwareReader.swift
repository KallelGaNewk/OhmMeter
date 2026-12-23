import Foundation
import IOKit
import CoreAudio

/// Reads live headphone jack, DCID, and CoreAudio output state (zero privileges required).
public enum HardwareReader {
    private static let candidateCodecClasses = [
        "AppleCS42L84Audio",
        "AppleCS42L85Audio",
        "AppleCS42L83Audio"
    ]

    public static func readHardwareState() -> CodecHardwareState? {
        guard let (className, codecProps) = findDCIDCodecProperties() else {
            return nil
        }

        let supportsDCID = boolValue(codecProps["Supports DCID"]) ?? false
        let hpDetect = boolValue(codecProps["HPDetect"]) ?? false
        let micDetect = boolValue(codecProps["MicDetect"]) ?? false
        let buttonDetect = boolValue(codecProps["ButtonDetect"]) ?? false
        let dcidModeRaw = codecProps["DCIDMode"] as? String
        let detectConfidence = codecProps["DetectConfidence"] as? String
        let detectTimeMs = intValue(codecProps["DetectTime"])

        let stage: DCIDStage
        if !hpDetect {
            stage = .unplugged
        } else {
            stage = DCIDStage(rawModeString: dcidModeRaw)
        }

        let outputInfo = readCodecOutputInfo()
        let liveAudio = readCoreAudioHeadphoneState()

        let micReversed = outputInfo.micConnectorReversed
        let multiBtn = outputInfo.multipleButtons
        let effectiveMic = micDetect || outputInfo.headsetMic
        let effectiveBtn = buttonDetect || outputInfo.headsetButton

        return CodecHardwareState(
            codecClassName: className,
            supportsDCID: supportsDCID,
            isHeadphonePlugged: hpDetect,
            dcidModeRaw: dcidModeRaw,
            stage: stage,
            hasMicrophone: effectiveMic,
            isMicConnectorReversed: micReversed,
            hasInlineButton: effectiveBtn,
            hasMultipleButtons: multiBtn,
            detectConfidence: detectConfidence,
            detectTimeMs: detectTimeMs,
            sampleRateHz: outputInfo.sampleRateHz,
            bitDepth: outputInfo.bitDepth,
            isStreaming: outputInfo.isStreaming,
            liveAudio: liveAudio
        )
    }

    /// Finds the CoreAudio AudioDeviceID for the built-in 3.5 mm headphone jack.
    public static func builtInHeadphoneDeviceID() -> AudioDeviceID? {
        var propSize: UInt32 = 0
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &propSize) == noErr,
              propSize > 0 else {
            return nil
        }
        let count = Int(propSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &propSize, &ids) == noErr else {
            return nil
        }

        for id in ids {
            if let uid = deviceUID(for: id), uid == "BuiltInHeadphoneOutputDevice" {
                return id
            }
        }
        for id in ids {
            if let uid = deviceUID(for: id), uid.contains("Headphone") {
                return id
            }
        }
        return nil
    }

    /// Reads live volume (scalar & dB), mute, sample rate, available rates, and latency from CoreAudio.
    public static func readCoreAudioHeadphoneState() -> LiveAudioOutputState? {
        guard let deviceID = builtInHeadphoneDeviceID() else { return nil }

        // Volume scalar & dB (check main element 0 first, then channel 1)
        var volumeScalar: Double?
        var volumeDB: Double?
        var isMuted = false

        for ch: UInt32 in [kAudioObjectPropertyElementMain, 1] {
            var vol: Float32 = 0
            var sz = UInt32(MemoryLayout<Float32>.size)
            var vAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectGetPropertyData(deviceID, &vAddr, 0, nil, &sz, &vol) == noErr {
                volumeScalar = Double(vol)
            }

            var db: Float32 = 0
            var dAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeDecibels,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectGetPropertyData(deviceID, &dAddr, 0, nil, &sz, &db) == noErr {
                volumeDB = Double(db)
            }

            var mute: UInt32 = 0
            var mSz = UInt32(MemoryLayout<UInt32>.size)
            var mAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: ch
            )
            if AudioObjectGetPropertyData(deviceID, &mAddr, 0, nil, &mSz, &mute) == noErr {
                isMuted = (mute != 0)
            }

            if volumeScalar != nil || volumeDB != nil {
                break
            }
        }

        // Current sample rate
        var rate: Float64 = 0
        var rSz = UInt32(MemoryLayout<Float64>.size)
        var rAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let sampleRateHz: Int? = (AudioObjectGetPropertyData(deviceID, &rAddr, 0, nil, &rSz, &rate) == noErr && rate > 0)
            ? Int(rate.rounded())
            : nil

        // Available sample rates
        var srSize: UInt32 = 0
        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyAvailableNominalSampleRates,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var availableRates: [Int] = []
        if AudioObjectGetPropertyDataSize(deviceID, &srAddr, 0, nil, &srSize) == noErr, srSize > 0 {
            let count = Int(srSize) / MemoryLayout<AudioValueRange>.size
            var ranges = [AudioValueRange](repeating: AudioValueRange(), count: count)
            if AudioObjectGetPropertyData(deviceID, &srAddr, 0, nil, &srSize, &ranges) == noErr {
                availableRates = Array(Set(ranges.map { Int($0.mMinimum.rounded()) }.filter { $0 > 0 })).sorted()
            }
        }

        // Latency & safety offset (in frames)
        var latency: UInt32 = 0
        var lSz = UInt32(MemoryLayout<UInt32>.size)
        var lAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyLatency,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let latencyFrames: Int? = (AudioObjectGetPropertyData(deviceID, &lAddr, 0, nil, &lSz, &latency) == noErr)
            ? Int(latency)
            : nil

        var safety: UInt32 = 0
        var sAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertySafetyOffset,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        let safetyOffsetFrames: Int? = (AudioObjectGetPropertyData(deviceID, &sAddr, 0, nil, &lSz, &safety) == noErr)
            ? Int(safety)
            : nil

        return LiveAudioOutputState(
            volumeScalar: volumeScalar,
            volumeDecibels: volumeDB,
            isMuted: isMuted,
            sampleRateHz: sampleRateHz,
            availableSampleRatesHz: availableRates,
            latencyFrames: latencyFrames,
            safetyOffsetFrames: safetyOffsetFrames
        )
    }

    /// Switches the built-in headphone DAC's nominal sample rate (e.g. 44100, 48000, 88200, 96000 Hz).
    @discardableResult
    public static func setHeadphoneSampleRate(_ hz: Int) -> Bool {
        guard let deviceID = builtInHeadphoneDeviceID() else { return false }
        var rate = Float64(hz)
        let sz = UInt32(MemoryLayout<Float64>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, sz, &rate) == noErr
    }

    private static func deviceUID(for id: AudioDeviceID) -> String? {
        var uidRef: Unmanaged<CFString>?
        var sz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &sz, &uidRef) == noErr else {
            return nil
        }
        return uidRef?.takeRetainedValue() as String?
    }

    private static func findDCIDCodecProperties() -> (String, [String: Any])? {
        for className in candidateCodecClasses {
            if let props = readFirstMatchingService(className: className) {
                return (className, props)
            }
        }

        // Fallback: scan IOService plane for any service exposing "Supports DCID" or "DCIDMode"
        var iterator: io_iterator_t = 0
        guard IORegistryCreateIterator(kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            defer {
                IOObjectRelease(entry)
                entry = IOIteratorNext(iterator)
            }
            if IORegistryEntryCreateCFProperty(entry, "DCIDMode" as CFString, kCFAllocatorDefault, 0) != nil ||
               IORegistryEntryCreateCFProperty(entry, "Supports DCID" as CFString, kCFAllocatorDefault, 0) != nil {
                var propsUnmanaged: Unmanaged<CFMutableDictionary>?
                if IORegistryEntryCreateCFProperties(entry, &propsUnmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                   let dict = propsUnmanaged?.takeRetainedValue() as? [String: Any] {
                    let cls = (dict["IOClass"] as? String) ?? "AppleAudioCodec"
                    return (cls, dict)
                }
            }
        }
        return nil
    }

    private static func readFirstMatchingService(className: String) -> [String: Any]? {
        guard let matching = IOServiceMatching(className) else { return nil }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        let service = IOIteratorNext(iterator)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        var propsUnmanaged: Unmanaged<CFMutableDictionary>?
        guard IORegistryEntryCreateCFProperties(service, &propsUnmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
              let dict = propsUnmanaged?.takeRetainedValue() as? [String: Any] else {
            return nil
        }
        return dict
    }

    private struct CodecOutputInfo {
        var sampleRateHz: Int?
        var bitDepth: Int?
        var isStreaming: Bool = false
        var headsetMic: Bool = false
        var micConnectorReversed: Bool = false
        var headsetButton: Bool = false
        var multipleButtons: Bool = false
    }

    private static func readCodecOutputInfo() -> CodecOutputInfo {
        var info = CodecOutputInfo()
        guard let matching = IOServiceMatching("AppleEmbeddedAudioDevice") else {
            return info
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return info
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != 0 {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            var propsUnmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsUnmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsUnmanaged?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            let uid = dict["device UID"] as? String
            let name = dict["device name"] as? String
            guard uid == "Codec Output" || (name?.contains("CS42L84") == true && name?.contains("Output") == true) else {
                continue
            }

            info.isStreaming = boolValue(dict["is running"]) ?? false

            if let headsetInfo = dict["headset info"] as? [String: Any] {
                info.headsetMic = boolValue(headsetInfo["microphone"]) ?? false
                info.micConnectorReversed = boolValue(headsetInfo["mic connector reversed"]) ?? false
                info.headsetButton = boolValue(headsetInfo["button"]) ?? false
                info.multipleButtons = boolValue(headsetInfo["multiple buttons"]) ?? false
            }

            // Sample rate on AppleEmbeddedAudioDevice is stored as 32.32 fixed-point (value >> 32).
            if let rawRate = uint64Value(dict["sample rate"]), rawRate > 0 {
                let shifted = rawRate >> 32
                if shifted >= 8000 && shifted <= 768_000 {
                    info.sampleRateHz = Int(shifted)
                } else if rawRate >= 8000 && rawRate <= 768_000 {
                    info.sampleRateHz = Int(rawRate)
                }
            }

            if let streams = dict["output streams"] as? [[String: Any]],
               let firstStream = streams.first,
               let currentFormat = firstStream["current format"] as? [String: Any] {
                if let bits = intValue(currentFormat["bits per channel"]) {
                    info.bitDepth = bits
                }
                if info.sampleRateHz == nil, let fmtRate = uint64Value(currentFormat["sample rate"]) {
                    let shifted = fmtRate >> 32
                    if shifted >= 8000 && shifted <= 768_000 {
                        info.sampleRateHz = Int(shifted)
                    }
                }
            }

            return info
        }

        return info
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let b = value as? Bool { return b }
        if let n = value as? NSNumber { return n.boolValue }
        return nil
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let n = value as? NSNumber { return n.intValue }
        return nil
    }

    private static func uint64Value(_ value: Any?) -> UInt64? {
        if let u = value as? UInt64 { return u }
        if let n = value as? NSNumber { return n.uint64Value }
        return nil
    }
}
