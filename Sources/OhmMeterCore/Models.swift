import Foundation

/// Output voltage & impedance stage chosen by the Mac's CS42L84 DC Impedance Detection (DCID).
public enum DCIDStage: String, Codable, Sendable, Equatable {
    case unplugged = "Unplugged"
    case lowImpedance = "Low Impedance"
    case highImpedance = "High Impedance"
    case lineLevel = "1V RMS"
    case highCapacitance = "Hi Capacitance"
    case unknown = "Unknown"

    public init(rawModeString: String?) {
        guard let raw = rawModeString?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            self = .unknown
            return
        }
        let lower = raw.lowercased()
        if lower.contains("unplug") {
            self = .unplugged
        } else if lower.contains("high") && lower.contains("imp") {
            self = .highImpedance
        } else if lower.contains("low") && lower.contains("imp") {
            self = .lowImpedance
        } else if lower.contains("1v") || lower.contains("line") {
            self = .lineLevel
        } else if lower.contains("cap") {
            self = .highCapacitance
        } else {
            self = .unknown
        }
    }

    /// Maximum RMS output voltage ceiling for this stage, in Volts.
    public var maxVoltageRMS: Double? {
        switch self {
        case .lowImpedance: return 1.25
        case .highImpedance: return 3.0
        case .lineLevel, .highCapacitance: return 1.0
        case .unplugged, .unknown: return nil
        }
    }

    public var voltageLabel: String {
        switch self {
        case .lowImpedance: return "1.25 Vrms"
        case .highImpedance: return "3.0 Vrms"
        case .lineLevel, .highCapacitance: return "1.0 Vrms"
        case .unplugged: return "0 V"
        case .unknown: return "—"
        }
    }

    public var shortVoltageLabel: String {
        switch self {
        case .lowImpedance: return "1.25V"
        case .highImpedance: return "3V"
        case .lineLevel, .highCapacitance: return "1V"
        case .unplugged: return "—"
        case .unknown: return "?"
        }
    }

    public var rangeDescription: String {
        switch self {
        case .lowImpedance: return "< 150 Ω"
        case .highImpedance: return "150 – 1,000 Ω"
        case .lineLevel: return "> 1,000 Ω (Line-level)"
        case .highCapacitance: return "High Capacitance Load"
        case .unplugged: return "No load connected"
        case .unknown: return "Unknown load"
        }
    }

    public var isConnected: Bool {
        self != .unplugged && self != .unknown
    }
}

/// Live audio engine state from CoreAudio's BuiltInHeadphoneOutputDevice.
public struct LiveAudioOutputState: Codable, Sendable, Equatable {
    public let volumeScalar: Double?
    public let volumeDecibels: Double?
    public let isMuted: Bool
    public let sampleRateHz: Int?
    public let availableSampleRatesHz: [Int]
    public let latencyFrames: Int?
    public let safetyOffsetFrames: Int?

    public init(
        volumeScalar: Double?,
        volumeDecibels: Double?,
        isMuted: Bool,
        sampleRateHz: Int?,
        availableSampleRatesHz: [Int],
        latencyFrames: Int?,
        safetyOffsetFrames: Int?
    ) {
        self.volumeScalar = volumeScalar
        self.volumeDecibels = volumeDecibels
        self.isMuted = isMuted
        self.sampleRateHz = sampleRateHz
        self.availableSampleRatesHz = availableSampleRatesHz
        self.latencyFrames = latencyFrames
        self.safetyOffsetFrames = safetyOffsetFrames
    }

    /// Output latency in milliseconds (hardware latency frames / sample rate).
    public var latencyMs: Double? {
        guard let frames = latencyFrames, let rate = sampleRateHz, rate > 0 else { return nil }
        return (Double(frames) / Double(rate)) * 1000.0
    }

    /// Total output path latency including safety offset, in milliseconds.
    public var totalLatencyMs: Double? {
        guard let frames = latencyFrames, let rate = sampleRateHz, rate > 0 else { return nil }
        let total = frames + (safetyOffsetFrames ?? 0)
        return (Double(total) / Double(rate)) * 1000.0
    }
}

/// Derived electrical output metrics (0 dBFS ceiling at current volume vs. 100% volume).
public struct ElectricalMetrics: Sendable, Equatable {
    public let maxVoltageRMS: Double      // Volts at 0 dB (100% volume)
    public let currentVoltageRMS: Double  // Volts at current volume slider (0 if muted)
    public let maxPowerMilliwatts: Double?
    public let currentPowerMilliwatts: Double?
    public let maxCurrentMilliamps: Double?
    public let currentCurrentMilliamps: Double?
    public let attenuationDB: Double?
    public let isMuted: Bool

    public func estimatedMaxSPL(sensitivityDBPerMW: Double) -> Double? {
        guard let maxMW = maxPowerMilliwatts, maxMW > 0 else { return nil }
        return sensitivityDBPerMW + 10.0 * log10(maxMW)
    }

    public func estimatedCurrentSPL(sensitivityDBPerMW: Double) -> Double? {
        guard !isMuted, let curMW = currentPowerMilliwatts, curMW > 0 else { return nil }
        return sensitivityDBPerMW + 10.0 * log10(curMW)
    }

    public static func formatVoltage(_ volts: Double) -> String {
        if volts <= 0.0001 { return "0 mV" }
        if volts < 1.0 {
            return String(format: "%.0f mV", volts * 1000.0)
        }
        return String(format: "%.2f V", volts)
    }

    public static func formatPower(_ mw: Double) -> String {
        if mw <= 0.0005 { return "0 mW" }
        if mw < 0.1 {
            return String(format: "%.2f mW", mw)
        } else if mw < 10.0 {
            return String(format: "%.1f mW", mw)
        }
        return String(format: "%.1f mW", mw)
    }

    public static func formatCurrent(_ ma: Double) -> String {
        if ma <= 0.005 { return "0 mA" }
        if ma < 10.0 {
            return String(format: "%.1f mA", ma)
        }
        return String(format: "%.1f mA", ma)
    }
}

/// Live hardware state read directly from IOKit (AppleCS42L84Audio + Codec Output) & CoreAudio.
public struct CodecHardwareState: Codable, Sendable, Equatable {
    public let codecClassName: String
    public let supportsDCID: Bool
    public let isHeadphonePlugged: Bool
    public let dcidModeRaw: String?
    public let stage: DCIDStage
    public let hasMicrophone: Bool
    public let isMicConnectorReversed: Bool
    public let hasInlineButton: Bool
    public let hasMultipleButtons: Bool
    public let detectConfidence: String?
    public let detectTimeMs: Int?
    public let sampleRateHz: Int?
    public let bitDepth: Int?
    public let isStreaming: Bool
    public let liveAudio: LiveAudioOutputState?

    public init(
        codecClassName: String,
        supportsDCID: Bool,
        isHeadphonePlugged: Bool,
        dcidModeRaw: String?,
        stage: DCIDStage,
        hasMicrophone: Bool,
        isMicConnectorReversed: Bool = false,
        hasInlineButton: Bool,
        hasMultipleButtons: Bool = false,
        detectConfidence: String?,
        detectTimeMs: Int?,
        sampleRateHz: Int?,
        bitDepth: Int?,
        isStreaming: Bool,
        liveAudio: LiveAudioOutputState? = nil
    ) {
        self.codecClassName = codecClassName
        self.supportsDCID = supportsDCID
        self.isHeadphonePlugged = isHeadphonePlugged
        self.dcidModeRaw = dcidModeRaw
        self.stage = stage
        self.hasMicrophone = hasMicrophone
        self.isMicConnectorReversed = isMicConnectorReversed
        self.hasInlineButton = hasInlineButton
        self.hasMultipleButtons = hasMultipleButtons
        self.detectConfidence = detectConfidence
        self.detectTimeMs = detectTimeMs
        self.sampleRateHz = sampleRateHz
        self.bitDepth = bitDepth
        self.isStreaming = isStreaming
        self.liveAudio = liveAudio
    }

    public var effectiveSampleRateHz: Int? {
        liveAudio?.sampleRateHz ?? sampleRateHz
    }

    public var audioFormatSummary: String? {
        guard let rate = effectiveSampleRateHz, rate > 0 else { return nil }
        let khz = Self.formatSampleRate(rate)
        if let bits = bitDepth, bits > 0 {
            return "\(khz) · \(bits)-bit"
        }
        return khz
    }

    public static func formatSampleRate(_ hz: Int) -> String {
        if hz % 1000 == 0 {
            return "\(hz / 1000) kHz"
        }
        return String(format: "%.1f kHz", Double(hz) / 1000.0)
    }

    public var plugDescription: String {
        guard isHeadphonePlugged else { return "Empty" }
        if hasMicrophone {
            let pinout = isMicConnectorReversed ? "OMTP" : "CTIA"
            if hasMultipleButtons {
                return "TRRS (\(pinout)) · 3-Btn"
            } else if hasInlineButton {
                return "TRRS (\(pinout)) · 1-Btn"
            }
            return "TRRS · Mic (\(pinout))"
        }
        if hasMultipleButtons {
            return "TRS · 3-Btn Remote"
        } else if hasInlineButton {
            return "TRS · 1-Btn Remote"
        }
        return "TRS Stereo"
    }
}

/// Exact DC impedance measurement logged by the AppleCS42L84Audio kernel driver on plug-in.
public struct DCIDMeasurement: Codable, Sendable, Equatable, Identifiable {
    public var id: Date { timestamp }
    public let timestamp: Date
    public let impedanceOhms: Int
    public let rloadOhms: Int
    public let pulldownROhms: Int
    public let modeCode: Int
    public let hs4IsGnd: Int
    public let detectedModeRaw: String?
    public let stage: DCIDStage

    // Optional raw calibration/DAC telemetry from the preceding "DCID Calc Impedance" log line
    public let dacVal: Int?
    public let diff: Int?
    public let trimOffset: Int?
    public let grad: Int?
    public let hpPulldownMeas: Int?

    public init(
        timestamp: Date,
        impedanceOhms: Int,
        rloadOhms: Int,
        pulldownROhms: Int,
        modeCode: Int,
        hs4IsGnd: Int,
        detectedModeRaw: String?,
        stage: DCIDStage,
        dacVal: Int? = nil,
        diff: Int? = nil,
        trimOffset: Int? = nil,
        grad: Int? = nil,
        hpPulldownMeas: Int? = nil
    ) {
        self.timestamp = timestamp
        self.impedanceOhms = impedanceOhms
        self.rloadOhms = rloadOhms
        self.pulldownROhms = pulldownROhms
        self.modeCode = modeCode
        self.hs4IsGnd = hs4IsGnd
        self.detectedModeRaw = detectedModeRaw
        self.stage = stage
        self.dacVal = dacVal
        self.diff = diff
        self.trimOffset = trimOffset
        self.grad = grad
        self.hpPulldownMeas = hpPulldownMeas
    }

    public var formattedOhms: String {
        if impedanceOhms >= 1000 {
            let k = Double(impedanceOhms) / 1000.0
            if impedanceOhms % 1000 == 0 {
                return "\(impedanceOhms / 1000) kΩ"
            }
            return String(format: "%.2f kΩ", k)
        }
        return "\(impedanceOhms) Ω"
    }
}

/// User-saved headphone label matched automatically by measured Ω.
public struct HeadphoneProfile: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var measuredOhms: Int
    /// Optional sensitivity in dB SPL / 1 mW (for estimated live SPL readout).
    public var sensitivityDBPerMW: Double?

    public init(id: UUID = UUID(), name: String, measuredOhms: Int, sensitivityDBPerMW: Double? = nil) {
        self.id = id
        self.name = name
        self.measuredOhms = measuredOhms
        self.sensitivityDBPerMW = sensitivityDBPerMW
    }

    /// Tolerance window for recognizing the same headphone across plug-ins (±12% or ±8 Ω).
    public func matches(ohms: Int) -> Bool {
        let tolerance = max(8.0, Double(measuredOhms) * 0.12)
        return abs(Double(ohms - measuredOhms)) <= tolerance
    }
}

/// Result of parsing unified logs for DCID events.
public struct DCIDLogResult: Sendable, Equatable {
    public let measurements: [DCIDMeasurement]
    public let lastUnpluggedDate: Date?

    public init(measurements: [DCIDMeasurement], lastUnpluggedDate: Date?) {
        self.measurements = measurements
        self.lastUnpluggedDate = lastUnpluggedDate
    }

    public var activeMeasurement: DCIDMeasurement? {
        guard let latest = measurements.first else { return nil }
        if let unplugged = lastUnpluggedDate, unplugged > latest.timestamp.addingTimeInterval(0.5) {
            return nil
        }
        return latest
    }
}

/// Complete snapshot combining live IOKit/CoreAudio state and unified log impedance measurement.
public struct HeadphoneSnapshot: Sendable, Equatable {
    public let hardware: CodecHardwareState?
    public let activeMeasurement: DCIDMeasurement?
    public let history: [DCIDMeasurement]
    public let lastUpdated: Date
    public let logError: String?

    public init(
        hardware: CodecHardwareState?,
        activeMeasurement: DCIDMeasurement?,
        history: [DCIDMeasurement],
        lastUpdated: Date = Date(),
        logError: String? = nil
    ) {
        self.hardware = hardware
        self.activeMeasurement = activeMeasurement
        self.history = history
        self.lastUpdated = lastUpdated
        self.logError = logError
    }

    public var isSupportedMac: Bool {
        hardware?.supportsDCID == true
    }

    public var isConnected: Bool {
        hardware?.isHeadphonePlugged == true
    }

    public var effectiveStage: DCIDStage {
        if let hw = hardware {
            if !hw.isHeadphonePlugged { return .unplugged }
            if hw.stage != .unknown { return hw.stage }
        }
        return activeMeasurement?.stage ?? .unplugged
    }

    /// Calculates max and live output voltage, power (mW), and current (mA) into the plugged load.
    public var electricalMetrics: ElectricalMetrics? {
        guard isConnected, let vMax = effectiveStage.maxVoltageRMS else { return nil }

        let isMuted = hardware?.liveAudio?.isMuted ?? false
        let attenDB = hardware?.liveAudio?.volumeDecibels
        let vNow: Double
        if isMuted {
            vNow = 0.0
        } else if let db = attenDB {
            vNow = vMax * pow(10.0, db / 20.0)
        } else if let scalar = hardware?.liveAudio?.volumeScalar {
            vNow = vMax * max(0.0, min(1.0, scalar))
        } else {
            vNow = vMax
        }

        let ohms = activeMeasurement?.impedanceOhms
        let r = (ohms != nil && ohms! > 0) ? Double(ohms!) : nil

        let maxMW = r.map { (vMax * vMax / $0) * 1000.0 }
        let curMW = r.map { (vNow * vNow / $0) * 1000.0 }
        let maxMA = r.map { (vMax / $0) * 1000.0 }
        let curMA = r.map { (vNow / $0) * 1000.0 }

        return ElectricalMetrics(
            maxVoltageRMS: vMax,
            currentVoltageRMS: vNow,
            maxPowerMilliwatts: maxMW,
            currentPowerMilliwatts: curMW,
            maxCurrentMilliamps: maxMA,
            currentCurrentMilliamps: curMA,
            attenuationDB: attenDB,
            isMuted: isMuted
        )
    }
}
