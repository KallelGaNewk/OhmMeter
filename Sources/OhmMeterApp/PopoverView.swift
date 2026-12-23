import SwiftUI
import AppKit
import OhmMeterCore

struct PopoverView: View {
    @ObservedObject var monitor: HeadphoneMonitor
    @State private var showTelemetry = false
    @State private var showHistory = false
    @State private var showProfiles = false
    @State private var isEditingProfile = false
    @State private var draftName = ""
    @State private var draftSensitivity = ""
    @State private var copiedFeedback = false

    private var snap: HeadphoneSnapshot { monitor.snapshot }
    private var stage: DCIDStage { snap.effectiveStage }
    private var activeProfile: HeadphoneProfile? { monitor.activeProfile }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !snap.isSupportedMac && snap.hardware == nil {
                unsupportedView
                    .padding(16)
            } else {
                // 1. Hero section (matches native Weather top header)
                heroSection
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 12)

                if isEditingProfile, let m = snap.activeMeasurement {
                    Divider().opacity(0.45).padding(.horizontal, 16)
                    profileEditorSection(for: m.impedanceOhms)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                }

                // 2. Slim impedance scale directly on the glass
                if snap.isConnected {
                    Divider().opacity(0.45).padding(.horizontal, 16)
                    ImpedanceScaleBar(
                        ohms: snap.activeMeasurement?.impedanceOhms,
                        stage: stage,
                        isConnected: snap.isConnected
                    )
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }

                // 3. Columnar live electrical readout (matches Weather hourly row)
                if let elec = snap.electricalMetrics {
                    Divider().opacity(0.45).padding(.horizontal, 16)
                    liveMetricsRow(elec)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 11)
                }

                // 4. Clean native rows (matches Weather city list)
                Divider().opacity(0.45).padding(.horizontal, 16)
                nativeRowsSection
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }

            // 5. Native bottom action bar (matches "Open Weather")
            Divider().opacity(0.45).padding(.horizontal, 16)
            footerSection
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .frame(width: 304)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 1. Hero Section

    private var heroSection: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(heroTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    if snap.isConnected, snap.activeMeasurement != nil {
                        Button {
                            toggleProfileEditor()
                        } label: {
                            Image(systemName: activeProfile == nil ? "tag" : "pencil")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help(activeProfile == nil ? "Name these headphones" : "Edit headphone profile")
                    }
                    if monitor.isScanningLogs {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.75)
                    }
                }

                if !snap.isConnected {
                    Text("Unplugged")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                        .padding(.top, 2)
                } else if let m = snap.activeMeasurement {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(m.impedanceOhms >= 1000
                             ? String(format: "%.2f", Double(m.impedanceOhms) / 1000.0)
                             : "\(m.impedanceOhms)")
                            .font(.system(size: 40, weight: .light).monospacedDigit())
                        Text(m.impedanceOhms >= 1000 ? "kΩ" : "Ω")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(stage.rangeDescription)
                        .font(.system(size: 26, weight: .light))
                        .padding(.top, 2)
                }
            }

            Spacer(minLength: 4)

            VStack(alignment: .trailing, spacing: 3) {
                Image(systemName: stageSymbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(stageSymbolColor)
                    .padding(.bottom, 1)

                Text(snap.isConnected ? stage.rawValue : "Standby")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                if snap.isConnected {
                    Text("\(stage.voltageLabel) · \(compactRange)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("3.5 mm DCID")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var heroTitle: String {
        if !snap.isConnected { return "Headphone Jack" }
        if let profile = activeProfile { return profile.name }
        return "External Headphones"
    }

    private var stageSymbol: String {
        if !snap.isConnected { return "headphones" }
        switch stage {
        case .highImpedance: return "bolt.fill"
        case .lineLevel, .highCapacitance: return "cable.connector"
        default: return "headphones"
        }
    }

    private var stageSymbolColor: Color {
        if !snap.isConnected { return .secondary }
        switch stage {
        case .highImpedance: return .orange
        default: return .primary
        }
    }

    private var compactRange: String {
        switch stage {
        case .lowImpedance: return "<150 Ω"
        case .highImpedance: return "150–1k Ω"
        case .lineLevel: return ">1k Ω"
        case .highCapacitance: return "Hi-Cap"
        default: return "—"
        }
    }

    private func toggleProfileEditor() {
        if isEditingProfile {
            isEditingProfile = false
        } else {
            draftName = activeProfile?.name ?? ""
            draftSensitivity = activeProfile?.sensitivityDBPerMW.map { String(format: "%.0f", $0) } ?? ""
            isEditingProfile = true
        }
    }

    // MARK: - Inline Profile Editor

    private func profileEditorSection(for ohms: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Label for ~\(ohms) Ω")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                TextField("e.g. Sony MDR-7506", text: $draftName)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))

                TextField("dB/mW", text: $draftSensitivity)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12).monospacedDigit())
                    .frame(width: 64)
                    .help("Optional sensitivity in dB/mW for live SPL estimate")
            }

            HStack {
                Text("dB/mW optional (for SPL)")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    isEditingProfile = false
                }
                .font(.system(size: 11.5))
                .buttonStyle(.borderless)

                Button("Save") {
                    let sens = Double(draftSensitivity.trimmingCharacters(in: .whitespaces))
                    monitor.saveProfile(name: draftName, ohms: ohms, sensitivityDBPerMW: sens)
                    isEditingProfile = false
                }
                .font(.system(size: 11.5, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(draftName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    // MARK: - 3. Columnar Live Metrics Row (Weather Hourly Style)

    private func liveMetricsRow(_ elec: ElectricalMetrics) -> some View {
        let volPct = Int(((snap.hardware?.liveAudio?.volumeScalar ?? (elec.isMuted ? 0 : 1)) * 100).rounded())
        let dbSub = elec.isMuted ? "Muted" : (elec.attenuationDB.map { String(format: "%.1f dB", $0) } ?? "0.0 dB")
        let sens = activeProfile?.sensitivityDBPerMW

        return HStack(spacing: 0) {
            WeatherStyleColumn(
                top: "Vol",
                symbol: elec.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                value: elec.isMuted ? "Mute" : "\(volPct)%",
                sub: dbSub
            )

            WeatherStyleColumn(
                top: "Output",
                symbol: "bolt.fill",
                value: elec.isMuted ? "0 mV" : ElectricalMetrics.formatVoltage(elec.currentVoltageRMS),
                sub: ElectricalMetrics.formatVoltage(elec.maxVoltageRMS)
            )

            WeatherStyleColumn(
                top: "Power",
                symbol: "gauge.medium",
                value: elec.currentPowerMilliwatts.map { elec.isMuted ? "0 mW" : ElectricalMetrics.formatPower($0) } ?? "—",
                sub: elec.maxPowerMilliwatts.map(ElectricalMetrics.formatPower) ?? "—"
            )

            if let sens, let maxSPL = elec.estimatedMaxSPL(sensitivityDBPerMW: sens) {
                let curSPL = elec.estimatedCurrentSPL(sensitivityDBPerMW: sens).map { String(format: "%.0f dB", $0) } ?? "—"
                WeatherStyleColumn(
                    top: "SPL",
                    symbol: "ear.and.waveform",
                    value: curSPL,
                    sub: String(format: "Max %.0f", maxSPL)
                )
            } else {
                WeatherStyleColumn(
                    top: "Current",
                    symbol: "waveform.path.ecg",
                    value: elec.currentCurrentMilliamps.map { elec.isMuted ? "0 mA" : ElectricalMetrics.formatCurrent($0) } ?? "—",
                    sub: elec.maxCurrentMilliamps.map(ElectricalMetrics.formatCurrent) ?? "—"
                )
            }
        }
    }

    // MARK: - 4. Native Menu Rows (Weather City List Style)

    private var nativeRowsSection: some View {
        VStack(alignment: .leading, spacing: 2) {
            // DAC Sample Rate row
            if snap.isConnected, let rates = snap.hardware?.liveAudio?.availableSampleRatesHz, !rates.isEmpty {
                let currentRate = snap.hardware?.effectiveSampleRateHz
                HStack(spacing: 6) {
                    Text("DAC")
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                    Spacer()
                    HStack(spacing: 2) {
                        ForEach(rates, id: \.self) { hz in
                            let selected = (hz == currentRate)
                            Button {
                                monitor.setSampleRate(hz)
                            } label: {
                                Text(shortRateLabel(hz))
                                    .font(.system(size: 11, weight: selected ? .semibold : .regular).monospacedDigit())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(
                                        Capsule()
                                            .fill(selected ? Color.primary.opacity(0.16) : Color.clear)
                                    )
                                    .foregroundStyle(selected ? .primary : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if let bits = snap.hardware?.bitDepth {
                        Text("\(bits)b")
                            .font(.system(size: 11).monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }

            // Jack & Pinout
            NativeDetailRow(
                title: "Jack",
                value: snap.hardware?.plugDescription ?? "Empty"
            )

            // Latency
            if let live = snap.hardware?.liveAudio, let ms = live.latencyMs {
                let frText = live.latencyFrames.map { " · \($0) fr" } ?? ""
                NativeDetailRow(
                    title: "Latency",
                    value: String(format: "%.2f ms%@", ms, frText)
                )
            }

            // Stream state
            if snap.isConnected {
                HStack {
                    Text("Audio")
                        .font(.system(size: 13))
                    Spacer()
                    HStack(spacing: 5) {
                        Circle()
                            .fill(snap.hardware?.isStreaming == true ? Color.green : Color.secondary.opacity(0.45))
                            .frame(width: 6, height: 6)
                        Text(snap.hardware?.isStreaming == true ? "Streaming" : "Idle")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }

            // Recent Plug-ins (clean flat disclosure directly on the glass)
            if !snap.history.isEmpty {
                NativeDisclosureRow(
                    title: "Recent Plug-ins",
                    trailing: "\(snap.history.count)",
                    isExpanded: $showHistory
                ) {
                    VStack(spacing: 3) {
                        ForEach(snap.history.prefix(6)) { item in
                            HStack(spacing: 8) {
                                Text(monitor.matchingProfile(for: item.impedanceOhms)?.name ?? item.stage.rawValue)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Text(item.stage.shortVoltageLabel)
                                    .font(.system(size: 11).monospacedDigit())
                                    .foregroundStyle(.secondary.opacity(0.8))
                                Text(item.formattedOhms)
                                    .font(.system(size: 12.5, weight: .medium).monospacedDigit())
                                    .frame(width: 48, alignment: .trailing)
                            }
                            .padding(.vertical, 1.5)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            }

            // Driver Telemetry (clean flat disclosure directly on the glass)
            if let m = snap.activeMeasurement {
                NativeDisclosureRow(
                    title: "Driver Telemetry",
                    trailing: snap.hardware?.codecClassName
                        .replacingOccurrences(of: "Apple", with: "")
                        .replacingOccurrences(of: "Audio", with: "") ?? "CS42L84",
                    isExpanded: $showTelemetry
                ) {
                    VStack(spacing: 3) {
                        telemetryRow("Impedance / rload", "\(m.impedanceOhms) Ω / \(m.rloadOhms) Ω")
                        telemetryRow("Pulldown R", "\(m.pulldownROhms) Ω")
                        if let dac = m.dacVal, let diff = m.diff {
                            telemetryRow("DAC / Diff", "\(dac) / \(diff)")
                        }
                        if let off = m.trimOffset, let grad = m.grad {
                            telemetryRow("Trim Offset / Grad", "\(off) / \(grad)")
                        }
                        if let dt = snap.hardware?.detectTimeMs {
                            telemetryRow("Detect Time", "\(dt) ms")
                        }
                        if let safety = snap.hardware?.liveAudio?.safetyOffsetFrames,
                           let total = snap.hardware?.liveAudio?.totalLatencyMs {
                            telemetryRow("Safety Offset", "\(safety) fr (\(String(format: "%.2f ms", total)))")
                        }
                        telemetryRow("Measured", clockTime(m.timestamp))
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            }

            // Saved Headphones (only if user saved any)
            if !monitor.profiles.isEmpty {
                NativeDisclosureRow(
                    title: "Saved Headphones",
                    trailing: "\(monitor.profiles.count)",
                    isExpanded: $showProfiles
                ) {
                    VStack(spacing: 3) {
                        ForEach(monitor.profiles) { profile in
                            HStack(spacing: 6) {
                                Text(profile.name)
                                    .font(.system(size: 12))
                                    .lineLimit(1)
                                Spacer()
                                Text("~\(profile.measuredOhms) Ω")
                                    .font(.system(size: 11.5).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                if let sens = profile.sensitivityDBPerMW {
                                    Text("\(Int(sens)) dB")
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Button {
                                    monitor.deleteProfile(profile)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 1.5)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            }
        }
    }

    private func telemetryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.9))
        }
        .padding(.vertical, 1)
    }

    private func shortRateLabel(_ hz: Int) -> String {
        if hz % 1000 == 0 { return "\(hz / 1000)k" }
        return String(format: "%.1fk", Double(hz) / 1000.0)
    }

    // MARK: - 5. Footer Section (Native Menu Action Bar)

    private var footerSection: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(MenuBarLabelStyle.allCases) { style in
                    Button {
                        monitor.labelStyle = style
                    } label: {
                        if monitor.labelStyle == style {
                            Label(style.title, systemImage: "checkmark")
                        } else {
                            Text(style.title)
                        }
                    }
                }
            } label: {
                Text("Menu Bar")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary.opacity(0.9))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Button {
                monitor.manualRefresh()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Refresh readings")

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(monitor.copyableSummary, forType: .string)
                copiedFeedback = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                    copiedFeedback = false
                }
            } label: {
                Text(copiedFeedback ? "Copied" : "Copy")
                    .font(.system(size: 12.5))
                    .foregroundStyle(snap.isConnected ? Color.primary.opacity(0.9) : Color.secondary.opacity(0.5))
            }
            .buttonStyle(.plain)
            .disabled(!snap.isConnected)

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("Quit")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.primary.opacity(0.9))
            }
            .buttonStyle(.plain)
            .keyboardShortcut("q")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
    }

    // MARK: - Unsupported Fallback

    private var unsupportedView: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 22))
                .foregroundStyle(.secondary)
            Text("DCID Headphone Jack Not Found")
                .font(.system(size: 13, weight: .semibold))
            Text("Requires an Apple Silicon Mac with the adaptive 1.25V / 3V headphone jack (2021+ MacBook Pro, 2022+ MacBook Air, Mac Studio, M2+ Mac mini).")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

// MARK: - Native Flat Components

private struct WeatherStyleColumn: View {
    let top: String
    let symbol: String
    let value: String
    let sub: String

    var body: some View {
        VStack(spacing: 6) {
            Text(top)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)

            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.9))
                .frame(height: 16)

            VStack(spacing: 1) {
                Text(value)
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Text(sub)
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct NativeDetailRow: View {
    let title: String
    let value: String

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
            Spacer()
            Text(value)
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }
}

private struct NativeDisclosureRow<Content: View>: View {
    let title: String
    let trailing: String
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content
    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 10)
                    Text(title)
                        .font(.system(size: 13))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(trailing)
                        .font(.system(size: 12).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if isExpanded {
                content()
            }
        }
    }
}

// MARK: - Minimal Glass Impedance Scale Bar

private struct ImpedanceScaleBar: View {
    let ohms: Int?
    let stage: DCIDStage
    let isConnected: Bool

    private let minLog = log10(8.0)
    private let maxLog = log10(2000.0)

    private func fraction(for ohmValue: Double) -> CGFloat {
        let clamped = max(8.0, min(2000.0, ohmValue))
        return CGFloat((log10(clamped) - minLog) / (maxLog - minLog))
    }

    var body: some View {
        let f150 = fraction(for: 150.0)
        let f1000 = fraction(for: 1000.0)

        VStack(spacing: 5) {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Text("1.25V")
                        .font(.system(size: 10, weight: stage == .lowImpedance ? .semibold : .regular))
                        .foregroundStyle(stage == .lowImpedance ? Color.blue : Color.secondary.opacity(0.75))
                        .frame(width: w * f150, alignment: .center)

                    Text("3.0V")
                        .font(.system(size: 10, weight: stage == .highImpedance ? .semibold : .regular))
                        .foregroundStyle(stage == .highImpedance ? Color.orange : Color.secondary.opacity(0.75))
                        .frame(width: w * (f1000 - f150), alignment: .center)
                        .offset(x: w * f150)

                    Text("1V")
                        .font(.system(size: 10, weight: stage == .lineLevel ? .semibold : .regular))
                        .foregroundStyle(stage == .lineLevel ? Color.purple : Color.secondary.opacity(0.75))
                        .frame(width: w * (1.0 - f1000), alignment: .center)
                        .offset(x: w * f1000)
                }
            }
            .frame(height: 12)

            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.blue.opacity(stage == .lowImpedance ? 0.80 : 0.28))
                        .frame(width: max(0, w * f150 - 3), height: 5)

                    Capsule()
                        .fill(Color.orange.opacity(stage == .highImpedance ? 0.85 : 0.28))
                        .frame(width: max(0, w * (f1000 - f150) - 3), height: 5)
                        .offset(x: w * f150 + 1.5)

                    Capsule()
                        .fill(Color.purple.opacity(stage == .lineLevel ? 0.80 : 0.28))
                        .frame(width: max(0, w * (1.0 - f1000) - 1.5), height: 5)
                        .offset(x: w * f1000 + 1.5)

                    if isConnected, let ohms {
                        let pos = fraction(for: Double(max(1, ohms))) * w
                        Circle()
                            .fill(Color.white)
                            .frame(width: 11, height: 11)
                            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                            .overlay(
                                Circle()
                                    .strokeBorder(markerColor, lineWidth: 2.5)
                            )
                            .position(x: max(5.5, min(w - 5.5, pos)), y: 5.5)
                            .animation(.spring(response: 0.32, dampingFraction: 0.8), value: ohms)
                    }
                }
            }
            .frame(height: 11)

            GeometryReader { geo in
                let w = geo.size.width
                let ticks: [(Double, String)] = [
                    (16, "16"), (32, "32"), (80, "80"), (150, "150"), (300, "300"), (600, "600"), (1000, "1k")
                ]
                ZStack(alignment: .leading) {
                    ForEach(ticks, id: \.0) { val, label in
                        Text(label)
                            .font(.system(size: 9.5).monospacedDigit())
                            .foregroundStyle(val == 150 || val == 1000 ? Color.primary.opacity(0.7) : Color.secondary.opacity(0.65))
                            .position(x: fraction(for: val) * w, y: 5)
                    }
                }
            }
            .frame(height: 10)
        }
    }

    private var markerColor: Color {
        switch stage {
        case .lowImpedance: return .blue
        case .highImpedance: return .orange
        case .lineLevel, .highCapacitance: return .purple
        default: return .primary
        }
    }
}
