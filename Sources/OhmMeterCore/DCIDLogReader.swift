import Foundation
import OSLog

/// Queries macOS Unified Logging natively via OSLogStore to read exact ohm measurements
/// logged by AppleCS42L84Audio whenever a 3.5 mm load is inserted.
public enum DCIDLogReader {
    public enum SearchScope: Sendable {
        /// Look back a fixed number of seconds from now (very fast, ideal for live plug-in events).
        case recent(seconds: TimeInterval)
        /// Scan from the most recent system boot (used on initial launch or deep refresh).
        case sinceBoot
        /// Scan from an explicit date.
        case since(Date)
    }

    private struct CalcTelemetry {
        let timestamp: Date
        let dacVal: Int
        let diff: Int
        let trimOffset: Int
        let grad: Int
        let hpPulldownMeas: Int
    }

    private struct RawImpedanceEvent {
        let timestamp: Date
        let rload: Int
        let pulldownR: Int
        let impedance: Int
        let modeCode: Int
        let hs4IsGnd: Int
    }

    public static func readDCIDLogs(
        codecSender: String = "AppleCS42L84Audio",
        scope: SearchScope
    ) throws -> DCIDLogResult {
        let store = try OSLogStore.local()
        let position: OSLogPosition
        switch scope {
        case .recent(let seconds):
            position = store.position(timeIntervalSinceEnd: -abs(seconds))
        case .sinceBoot:
            position = store.position(timeIntervalSinceLatestBoot: 0)
        case .since(let date):
            position = store.position(date: date)
        }

        let predicate = NSPredicate(
            format: "sender == %@ AND composedMessage CONTAINS %@",
            codecSender,
            "DCID"
        )
        let entries = try store.getEntries(at: position, matching: predicate)

        var calcEvents: [CalcTelemetry] = []
        var rawEvents: [RawImpedanceEvent] = []
        var detectedEvents: [(Date, String)] = []
        var lastUnpluggedDate: Date?

        for entry in entries {
            guard let logEntry = entry as? OSLogEntryLog else { continue }
            let msg = logEntry.composedMessage
            let date = logEntry.date

            if msg.contains("DCID Calc Impedance") {
                if let parsed = parseCalcLine(msg, timestamp: date) {
                    calcEvents.append(parsed)
                }
            } else if msg.contains("DCID rload:") && msg.contains("impedance:") {
                if let parsed = parseImpedanceLine(msg, timestamp: date) {
                    rawEvents.append(parsed)
                }
            } else if let range = msg.range(of: "DCID Detected :") {
                let modeStr = String(msg[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if modeStr.lowercased().contains("unplug") {
                    if lastUnpluggedDate == nil || date > lastUnpluggedDate! {
                        lastUnpluggedDate = date
                    }
                } else {
                    detectedEvents.append((date, modeStr))
                }
            }
        }

        // Correlate each impedance measurement with its nearby CalcTelemetry and Detected mode line.
        var measurements: [DCIDMeasurement] = []
        measurements.reserveCapacity(rawEvents.count)

        for raw in rawEvents {
            let matchingCalc = calcEvents.last {
                abs($0.timestamp.timeIntervalSince(raw.timestamp)) <= 2.0
            }
            let matchingDetected = detectedEvents.first {
                let dt = $0.0.timeIntervalSince(raw.timestamp)
                return dt >= -0.5 && dt <= 3.0
            }

            let stage: DCIDStage
            if let detectedMode = matchingDetected?.1 {
                stage = DCIDStage(rawModeString: detectedMode)
            } else {
                stage = inferStage(impedanceOhms: raw.impedance, modeCode: raw.modeCode)
            }

            let measurement = DCIDMeasurement(
                timestamp: raw.timestamp,
                impedanceOhms: raw.impedance,
                rloadOhms: raw.rload,
                pulldownROhms: raw.pulldownR,
                modeCode: raw.modeCode,
                hs4IsGnd: raw.hs4IsGnd,
                detectedModeRaw: matchingDetected?.1,
                stage: stage,
                dacVal: matchingCalc?.dacVal,
                diff: matchingCalc?.diff,
                trimOffset: matchingCalc?.trimOffset,
                grad: matchingCalc?.grad,
                hpPulldownMeas: matchingCalc?.hpPulldownMeas
            )
            measurements.append(measurement)
        }

        // Newest first
        measurements.sort { $0.timestamp > $1.timestamp }

        return DCIDLogResult(
            measurements: measurements,
            lastUnpluggedDate: lastUnpluggedDate
        )
    }

    private static func inferStage(impedanceOhms: Int, modeCode: Int) -> DCIDStage {
        if impedanceOhms > 1000 {
            return .lineLevel
        } else if impedanceOhms >= 150 {
            return .highImpedance
        } else if impedanceOhms >= 0 {
            return .lowImpedance
        }
        return .unknown
    }

    // Example: "DCID Calc Impedance with dacval:783 diff:6 Trim offset:117 grad:108 hp_pulldown_meas:126"
    private static func parseCalcLine(_ message: String, timestamp: Date) -> CalcTelemetry? {
        guard let dacVal = extractInt(after: "dacval:", in: message),
              let diff = extractInt(after: "diff:", in: message),
              let offset = extractInt(after: "offset:", in: message),
              let grad = extractInt(after: "grad:", in: message),
              let pulldown = extractInt(after: "hp_pulldown_meas:", in: message) else {
            return nil
        }
        return CalcTelemetry(
            timestamp: timestamp,
            dacVal: dacVal,
            diff: diff,
            trimOffset: offset,
            grad: grad,
            hpPulldownMeas: pulldown
        )
    }

    // Example: "DCID rload:87 pulldown_r:1104 impedance:81 mode:2 hs4IsGnd:0"
    private static func parseImpedanceLine(_ message: String, timestamp: Date) -> RawImpedanceEvent? {
        guard let rload = extractInt(after: "rload:", in: message),
              let pulldownR = extractInt(after: "pulldown_r:", in: message),
              let impedance = extractInt(after: "impedance:", in: message),
              let mode = extractInt(after: "mode:", in: message) else {
            return nil
        }
        let hs4IsGnd = extractInt(after: "hs4IsGnd:", in: message) ?? 0
        return RawImpedanceEvent(
            timestamp: timestamp,
            rload: rload,
            pulldownR: pulldownR,
            impedance: impedance,
            modeCode: mode,
            hs4IsGnd: hs4IsGnd
        )
    }

    private static func extractInt(after key: String, in text: String) -> Int? {
        guard let keyRange = text.range(of: key) else { return nil }
        let suffix = text[keyRange.upperBound...]
        var digits = ""
        for ch in suffix {
            if digits.isEmpty && (ch == "-" || ch == "+") {
                digits.append(ch)
            } else if ch.isNumber {
                digits.append(ch)
            } else if digits.isEmpty && ch == " " {
                continue
            } else {
                break
            }
        }
        return Int(digits)
    }
}
