import Foundation
import Combine
import OhmMeterCore

enum MenuBarLabelStyle: String, CaseIterable, Identifiable {
    case ohmsOnly = "ohms"
    case ohmsAndVoltage = "ohmsAndVoltage"
    case ohmsAndPower = "ohmsAndPower"
    case iconOnly = "iconOnly"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ohmsOnly: return "Ohms (80 Ω)"
        case .ohmsAndVoltage: return "Ohms & Stage (80 Ω · 1.25V)"
        case .ohmsAndPower: return "Ohms & Max Power (80 Ω · 20 mW)"
        case .iconOnly: return "Icon Only"
        }
    }
}

@MainActor
final class HeadphoneMonitor: ObservableObject {
    @Published private(set) var snapshot: HeadphoneSnapshot
    @Published private(set) var isScanningLogs: Bool = false
    @Published var profiles: [HeadphoneProfile] {
        didSet { saveProfiles() }
    }
    @Published var labelStyle: MenuBarLabelStyle {
        didSet {
            UserDefaults.standard.set(labelStyle.rawValue, forKey: "menuBarLabelStyle")
        }
    }

    private let jackObserver = AudioJackObserver()
    private var pollTimer: Timer?
    private var logScanTask: Task<Void, Never>?
    private var lastKnownHardware: CodecHardwareState?
    private var cachedHistory: [DCIDMeasurement] = []
    private var lastUnpluggedLogDate: Date?

    private static let profilesKey = "savedHeadphoneProfiles_v1"

    init() {
        let savedStyle = UserDefaults.standard.string(forKey: "menuBarLabelStyle")
        self.labelStyle = savedStyle.flatMap(MenuBarLabelStyle.init(rawValue:)) ?? .ohmsOnly
        self.profiles = Self.loadProfiles()

        let initialHW = HardwareReader.readHardwareState()
        self.lastKnownHardware = initialHW
        self.snapshot = HeadphoneSnapshot(
            hardware: initialHW,
            activeMeasurement: nil,
            history: []
        )

        startMonitoring()
    }

    func startMonitoring() {
        performLogScan(progressiveStartup: true)

        jackObserver.start(
            onDeviceChange: { [weak self] in
                Task { @MainActor in
                    self?.handleHardwareEvent()
                }
            },
            onAudioStateChange: { [weak self] in
                Task { @MainActor in
                    self?.refreshHardwareOnly()
                }
            }
        )

        // Lightweight 1.5s fallback poll (~0.5ms per read)
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollHardware()
            }
        }
    }

    func manualRefresh() {
        jackObserver.reattachDeviceListenersIfNeeded()
        let hw = HardwareReader.readHardwareState()
        lastKnownHardware = hw
        updateSnapshot(hardware: hw)
        performLogScan(progressiveStartup: false, fullBootScan: true)
    }

    func setSampleRate(_ hz: Int) {
        if HardwareReader.setHeadphoneSampleRate(hz) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.refreshHardwareOnly()
            }
        }
    }

    // MARK: - Headphone Profiles

    func matchingProfile(for ohms: Int?) -> HeadphoneProfile? {
        guard let ohms else { return nil }
        let matches = profiles.filter { $0.matches(ohms: ohms) }
        return matches.min(by: { abs($0.measuredOhms - ohms) < abs($1.measuredOhms - ohms) })
    }

    var activeProfile: HeadphoneProfile? {
        matchingProfile(for: snapshot.activeMeasurement?.impedanceOhms)
    }

    func saveProfile(name: String, ohms: Int, sensitivityDBPerMW: Double?) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if let existingIdx = profiles.firstIndex(where: { $0.matches(ohms: ohms) && $0.name.lowercased() == trimmed.lowercased() }) {
            profiles[existingIdx].measuredOhms = ohms
            profiles[existingIdx].sensitivityDBPerMW = sensitivityDBPerMW
        } else if let existingIdx = profiles.firstIndex(where: { $0.matches(ohms: ohms) }) {
            profiles[existingIdx].name = trimmed
            profiles[existingIdx].measuredOhms = ohms
            profiles[existingIdx].sensitivityDBPerMW = sensitivityDBPerMW
        } else {
            profiles.append(HeadphoneProfile(name: trimmed, measuredOhms: ohms, sensitivityDBPerMW: sensitivityDBPerMW))
        }
        profiles.sort { $0.measuredOhms < $1.measuredOhms }
    }

    func deleteProfile(_ profile: HeadphoneProfile) {
        profiles.removeAll { $0.id == profile.id }
    }

    private func saveProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: Self.profilesKey)
        }
    }

    private static func loadProfiles() -> [HeadphoneProfile] {
        guard let data = UserDefaults.standard.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([HeadphoneProfile].self, from: data) else {
            return []
        }
        return decoded
    }

    // MARK: - Hardware Monitoring

    private func refreshHardwareOnly() {
        let hw = HardwareReader.readHardwareState()
        lastKnownHardware = hw
        updateSnapshot(hardware: hw)
    }

    private func pollHardware() {
        jackObserver.reattachDeviceListenersIfNeeded()
        let hw = HardwareReader.readHardwareState()
        guard hw != lastKnownHardware else { return }
        handleHardwareTransition(from: lastKnownHardware, to: hw)
    }

    private func handleHardwareEvent() {
        let hw = HardwareReader.readHardwareState()
        handleHardwareTransition(from: lastKnownHardware, to: hw)
    }

    private func handleHardwareTransition(from old: CodecHardwareState?, to new: CodecHardwareState?) {
        let wasPlugged = old?.isHeadphonePlugged ?? false
        let isPlugged = new?.isHeadphonePlugged ?? false
        let modeChanged = old?.dcidModeRaw != new?.dcidModeRaw
        let detectTimeChanged = old?.detectTimeMs != new?.detectTimeMs
        let confidenceChanged = old?.detectConfidence != new?.detectConfidence

        lastKnownHardware = new
        updateSnapshot(hardware: new)

        if !isPlugged && wasPlugged {
            lastUnpluggedLogDate = Date()
            updateSnapshot(hardware: new)
        } else if isPlugged && (!wasPlugged || modeChanged || detectTimeChanged || confidenceChanged) {
            performHotplugLogCapture()
        }
    }

    private func performHotplugLogCapture() {
        logScanTask?.cancel()
        let sender = lastKnownHardware?.codecClassName ?? "AppleCS42L84Audio"

        logScanTask = Task { [weak self] in
            guard let self else { return }
            self.isScanningLogs = true
            defer { self.isScanningLogs = false }

            let delaysNs: [UInt64] = [250_000_000, 650_000_000, 1_100_000_000]
            let prevLatestDate = self.cachedHistory.first?.timestamp

            for delay in delaysNs {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: delay)
                if Task.isCancelled { return }

                let hw = HardwareReader.readHardwareState()
                self.lastKnownHardware = hw

                do {
                    let result = try await Task.detached(priority: .userInitiated) {
                        try DCIDLogReader.readDCIDLogs(codecSender: sender, scope: .recent(seconds: 30))
                    }.value

                    self.mergeLogResult(result)
                    self.updateSnapshot(hardware: hw)

                    if let newest = self.cachedHistory.first?.timestamp,
                       prevLatestDate == nil || newest > prevLatestDate! {
                        return
                    }
                } catch {
                    self.updateSnapshot(hardware: hw, logError: error.localizedDescription)
                }
            }
        }
    }

    private func performLogScan(progressiveStartup: Bool, fullBootScan: Bool = false) {
        logScanTask?.cancel()
        let sender = lastKnownHardware?.codecClassName ?? "AppleCS42L84Audio"

        logScanTask = Task { [weak self] in
            guard let self else { return }
            self.isScanningLogs = true
            defer { self.isScanningLogs = false }

            if progressiveStartup {
                do {
                    let quick = try await Task.detached(priority: .userInitiated) {
                        try DCIDLogReader.readDCIDLogs(codecSender: sender, scope: .recent(seconds: 7200))
                    }.value
                    if Task.isCancelled { return }
                    self.mergeLogResult(quick)
                    self.updateSnapshot(hardware: self.lastKnownHardware)
                } catch {
                    // Fallback to full boot scan below
                }
            }

            if fullBootScan || progressiveStartup {
                do {
                    let full = try await Task.detached(priority: .utility) {
                        try DCIDLogReader.readDCIDLogs(codecSender: sender, scope: .sinceBoot)
                    }.value
                    if Task.isCancelled { return }
                    self.cachedHistory = full.measurements
                    self.lastUnpluggedLogDate = full.lastUnpluggedDate
                    self.updateSnapshot(hardware: HardwareReader.readHardwareState())
                } catch {
                    if Task.isCancelled { return }
                    self.updateSnapshot(hardware: self.lastKnownHardware, logError: error.localizedDescription)
                }
            }
        }
    }

    private func mergeLogResult(_ result: DCIDLogResult) {
        if let unplugged = result.lastUnpluggedDate {
            if lastUnpluggedLogDate == nil || unplugged > lastUnpluggedLogDate! {
                lastUnpluggedLogDate = unplugged
            }
        }
        guard !result.measurements.isEmpty else { return }

        var byTime: [TimeInterval: DCIDMeasurement] = [:]
        for m in cachedHistory {
            byTime[m.timestamp.timeIntervalSince1970.rounded()] = m
        }
        for m in result.measurements {
            byTime[m.timestamp.timeIntervalSince1970.rounded()] = m
        }
        cachedHistory = byTime.values.sorted { $0.timestamp > $1.timestamp }
    }

    private func updateSnapshot(hardware: CodecHardwareState?, logError: String? = nil) {
        let active: DCIDMeasurement?
        if hardware?.isHeadphonePlugged == true {
            let logResult = DCIDLogResult(
                measurements: cachedHistory,
                lastUnpluggedDate: lastUnpluggedLogDate
            )
            active = logResult.activeMeasurement
        } else {
            active = nil
        }

        snapshot = HeadphoneSnapshot(
            hardware: hardware,
            activeMeasurement: active,
            history: cachedHistory,
            lastUpdated: Date(),
            logError: logError
        )
    }

    // MARK: - Display Strings

    var menuBarText: String? {
        guard labelStyle != .iconOnly else { return nil }
        guard snapshot.isConnected else { return nil }

        if let m = snapshot.activeMeasurement {
            switch labelStyle {
            case .ohmsOnly:
                return m.formattedOhms
            case .ohmsAndVoltage:
                return "\(m.formattedOhms) · \(snapshot.effectiveStage.shortVoltageLabel)"
            case .ohmsAndPower:
                if let maxMW = snapshot.electricalMetrics?.maxPowerMilliwatts {
                    return "\(m.formattedOhms) · \(ElectricalMetrics.formatPower(maxMW))"
                }
                return m.formattedOhms
            case .iconOnly:
                return nil
            }
        } else {
            return snapshot.effectiveStage.shortVoltageLabel
        }
    }

    var copyableSummary: String {
        guard snapshot.isConnected else {
            return "Headphone Jack: Unplugged"
        }
        let stage = snapshot.effectiveStage
        var parts: [String] = []
        if let profile = activeProfile {
            parts.append(profile.name)
        }
        if let m = snapshot.activeMeasurement {
            parts.append("\(m.formattedOhms) — \(stage.rawValue) (\(stage.voltageLabel))")
        } else {
            parts.append("\(stage.rawValue) (\(stage.voltageLabel), \(stage.rangeDescription))")
        }
        if let elec = snapshot.electricalMetrics, let maxMW = elec.maxPowerMilliwatts {
            let curV = ElectricalMetrics.formatVoltage(elec.currentVoltageRMS)
            let curP = elec.currentPowerMilliwatts.map(ElectricalMetrics.formatPower) ?? "—"
            parts.append("Live: \(curV) / \(curP) (Max: \(ElectricalMetrics.formatPower(maxMW)))")
        }
        if let fmt = snapshot.hardware?.audioFormatSummary {
            parts.append(fmt)
        }
        return parts.joined(separator: " | ")
    }
}
