import Foundation
import OhmMeterCore

@main
struct OhmMeterCLI {
    static func main() {
        let rawArgs = Array(CommandLine.arguments.dropFirst())
        let args = Set(rawArgs)
        if args.contains("-h") || args.contains("--help") {
            printUsage()
            return
        }

        if let idx = rawArgs.firstIndex(of: "--rate"), idx + 1 < rawArgs.count, let hz = Int(rawArgs[idx + 1]) {
            if HardwareReader.setHeadphoneSampleRate(hz) {
                print("Set Built-in Headphone DAC sample rate to \(CodecHardwareState.formatSampleRate(hz))")
            } else {
                fputs("Failed to set sample rate to \(hz) Hz (supported: 44100, 48000, 88200, 96000)\n", stderr)
                exit(1)
            }
            return
        }

        let jsonMode = args.contains("--json")
        let showHistory = args.contains("--history")
        let watchMode = args.contains("--watch")

        if watchMode {
            runWatchMode(jsonMode: jsonMode)
        } else {
            runOnce(jsonMode: jsonMode, showHistory: showHistory)
        }
    }

    private static func printUsage() {
        print("""
        ohms — Read MacBook 3.5 mm headphone jack impedance (DCID), output voltage & power

        USAGE:
          ohms                  Show impedance, voltage stage, live power, pinout & DAC format
          ohms --history        Include all measurements recorded since last boot
          ohms --watch          Watch live for headphone plug/unplug events
          ohms --rate <Hz>      Switch Built-in Headphone DAC sample rate (44100|48000|88200|96000)
          ohms --json           Output JSON
        """)
    }

    private static func runOnce(jsonMode: Bool, showHistory: Bool) {
        let hw = HardwareReader.readHardwareState()
        let sender = hw?.codecClassName ?? "AppleCS42L84Audio"

        var logResult: DCIDLogResult?
        var logErr: String?
        do {
            logResult = try DCIDLogReader.readDCIDLogs(codecSender: sender, scope: .sinceBoot)
        } catch {
            logErr = error.localizedDescription
        }

        let active = (hw?.isHeadphonePlugged == true) ? logResult?.activeMeasurement : nil
        let snap = HeadphoneSnapshot(
            hardware: hw,
            activeMeasurement: active,
            history: logResult?.measurements ?? [],
            logError: logErr
        )

        if jsonMode {
            printJSON(snap, includeHistory: showHistory)
        } else {
            printHuman(snap, includeHistory: showHistory)
        }
    }

    private static func runWatchMode(jsonMode: Bool) {
        if !jsonMode {
            print("Watching 3.5 mm headphone jack (Ctrl+C to stop)...")
        }
        var lastHW = HardwareReader.readHardwareState()
        var lastTimestamp: Date?

        runOnce(jsonMode: jsonMode, showHistory: false)
        if let res = try? DCIDLogReader.readDCIDLogs(codecSender: lastHW?.codecClassName ?? "AppleCS42L84Audio", scope: .recent(seconds: 60)) {
            lastTimestamp = res.measurements.first?.timestamp
        }

        while true {
            Thread.sleep(forTimeInterval: 0.75)
            let hw = HardwareReader.readHardwareState()
            if hw?.isHeadphonePlugged != lastHW?.isHeadphonePlugged || hw?.dcidModeRaw != lastHW?.dcidModeRaw || hw?.detectTimeMs != lastHW?.detectTimeMs {
                let wasPlugged = lastHW?.isHeadphonePlugged ?? false
                lastHW = hw
                if hw?.isHeadphonePlugged == true {
                    Thread.sleep(forTimeInterval: 1.0)
                    let sender = hw?.codecClassName ?? "AppleCS42L84Audio"
                    let res = try? DCIDLogReader.readDCIDLogs(codecSender: sender, scope: .recent(seconds: 20))
                    let active = res?.activeMeasurement
                    if let ts = active?.timestamp { lastTimestamp = ts }
                    let snap = HeadphoneSnapshot(hardware: hw, activeMeasurement: active, history: res?.measurements ?? [])
                    if !jsonMode { print("\n--- Plugged In ---") }
                    if jsonMode { printJSON(snap, includeHistory: false) } else { printHuman(snap, includeHistory: false) }
                } else if wasPlugged {
                    let snap = HeadphoneSnapshot(hardware: hw, activeMeasurement: nil, history: [])
                    if !jsonMode { print("\n--- Unplugged ---") }
                    if jsonMode { printJSON(snap, includeHistory: false) } else { printHuman(snap, includeHistory: false) }
                }
            } else if hw?.isHeadphonePlugged == true {
                let sender = hw?.codecClassName ?? "AppleCS42L84Audio"
                if let res = try? DCIDLogReader.readDCIDLogs(codecSender: sender, scope: .recent(seconds: 5)),
                   let newest = res.activeMeasurement,
                   lastTimestamp == nil || newest.timestamp > lastTimestamp! {
                    lastTimestamp = newest.timestamp
                    let snap = HeadphoneSnapshot(hardware: hw, activeMeasurement: newest, history: res.measurements)
                    if !jsonMode { print("\n--- Updated ---") }
                    if jsonMode { printJSON(snap, includeHistory: false) } else { printHuman(snap, includeHistory: false) }
                }
            }
        }
    }

    private static func printHuman(_ snap: HeadphoneSnapshot, includeHistory: Bool) {
        guard let hw = snap.hardware else {
            print("No DCID-capable Apple audio codec found on this Mac.")
            return
        }

        if !hw.isHeadphonePlugged {
            print("Status:     Unplugged")
            print("Codec:      \(hw.codecClassName) (DCID supported: \(hw.supportsDCID ? "Yes" : "No"))")
        } else {
            let stage = snap.effectiveStage
            if let m = snap.activeMeasurement {
                print("Impedance:  \(m.formattedOhms) (raw rload: \(m.rloadOhms) Ω, pulldown: \(m.pulldownROhms) Ω)")
            } else {
                print("Impedance:  \(stage.rangeDescription) (replug to capture exact Ω)")
            }
            print("Stage:      \(stage.voltageLabel) — \(stage.rawValue)")

            if let elec = snap.electricalMetrics {
                let volStr: String
                if elec.isMuted {
                    volStr = "Muted"
                } else if let db = elec.attenuationDB, let pct = hw.liveAudio?.volumeScalar {
                    volStr = String(format: "%.0f%% (%.1f dB)", pct * 100.0, db)
                } else {
                    volStr = "100%"
                }
                let curV = elec.isMuted ? "0 mV" : ElectricalMetrics.formatVoltage(elec.currentVoltageRMS)
                let curP = elec.currentPowerMilliwatts.map { elec.isMuted ? "0 mW" : ElectricalMetrics.formatPower($0) } ?? "—"
                let maxP = elec.maxPowerMilliwatts.map(ElectricalMetrics.formatPower) ?? "—"
                let maxI = elec.maxCurrentMilliamps.map(ElectricalMetrics.formatCurrent) ?? "—"
                print("Volume:     \(volStr) → \(curV) / \(curP) (max: \(maxP), \(maxI))")
            }

            print("Jack:       \(hw.plugDescription)")
            if let fmt = hw.audioFormatSummary {
                var line = fmt + (hw.isStreaming ? " (streaming)" : " (idle)")
                if let latMs = hw.liveAudio?.latencyMs, let latFr = hw.liveAudio?.latencyFrames {
                    line += String(format: " · %.2f ms (%d fr)", latMs, latFr)
                }
                print("DAC:        \(line)")
            }
            if let dt = hw.detectTimeMs {
                print("Detected:   \(dt) ms (\(hw.detectConfidence ?? "—"))")
            }
            if let m = snap.activeMeasurement {
                let df = DateFormatter()
                df.dateFormat = "yyyy-MM-dd HH:mm:ss"
                print("Measured:   \(df.string(from: m.timestamp))")
            }
        }

        if includeHistory && !snap.history.isEmpty {
            print("\nRecent measurements (since boot):")
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            for m in snap.history {
                print("  \(df.string(from: m.timestamp))  \(m.formattedOhms.padding(toLength: 8, withPad: " ", startingAt: 0))  \(m.stage.voltageLabel.padding(toLength: 9, withPad: " ", startingAt: 0))  \(m.stage.rawValue)")
            }
        }
    }

    private struct JSONOutput: Codable {
        let connected: Bool
        let impedanceOhms: Int?
        let rloadOhms: Int?
        let pulldownROhms: Int?
        let stage: String
        let voltage: String
        let range: String
        let liveVoltageRMS: Double?
        let livePowerMilliwatts: Double?
        let maxPowerMilliwatts: Double?
        let maxCurrentMilliamps: Double?
        let volumeScalar: Double?
        let volumeDecibels: Double?
        let isMuted: Bool?
        let codec: String?
        let plugDescription: String?
        let sampleRateHz: Int?
        let bitDepth: Int?
        let latencyFrames: Int?
        let latencyMs: Double?
        let isStreaming: Bool?
        let measuredAt: Date?
        let history: [DCIDMeasurement]?
    }

    private static func printJSON(_ snap: HeadphoneSnapshot, includeHistory: Bool) {
        let stage = snap.effectiveStage
        let elec = snap.electricalMetrics
        let payload = JSONOutput(
            connected: snap.isConnected,
            impedanceOhms: snap.activeMeasurement?.impedanceOhms,
            rloadOhms: snap.activeMeasurement?.rloadOhms,
            pulldownROhms: snap.activeMeasurement?.pulldownROhms,
            stage: stage.rawValue,
            voltage: stage.voltageLabel,
            range: stage.rangeDescription,
            liveVoltageRMS: elec?.currentVoltageRMS,
            livePowerMilliwatts: elec?.currentPowerMilliwatts,
            maxPowerMilliwatts: elec?.maxPowerMilliwatts,
            maxCurrentMilliamps: elec?.maxCurrentMilliamps,
            volumeScalar: snap.hardware?.liveAudio?.volumeScalar,
            volumeDecibels: snap.hardware?.liveAudio?.volumeDecibels,
            isMuted: snap.hardware?.liveAudio?.isMuted,
            codec: snap.hardware?.codecClassName,
            plugDescription: snap.hardware?.plugDescription,
            sampleRateHz: snap.hardware?.effectiveSampleRateHz,
            bitDepth: snap.hardware?.bitDepth,
            latencyFrames: snap.hardware?.liveAudio?.latencyFrames,
            latencyMs: snap.hardware?.liveAudio?.latencyMs,
            isStreaming: snap.hardware?.isStreaming,
            measuredAt: snap.activeMeasurement?.timestamp,
            history: includeHistory ? snap.history : nil
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(payload), let str = String(data: data, encoding: .utf8) {
            print(str)
        }
    }
}
