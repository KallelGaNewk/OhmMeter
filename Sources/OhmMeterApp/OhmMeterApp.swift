import SwiftUI
import AppKit
import OhmMeterCore

@main
struct OhmMeterApp: App {
    @StateObject private var monitor = HeadphoneMonitor()

    var body: some Scene {
        MenuBarExtra {
            PopoverView(monitor: monitor)
        } label: {
            MenuBarLabel(monitor: monitor)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    @ObservedObject var monitor: HeadphoneMonitor

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
                .symbolRenderingMode(.hierarchical)
            if let text = monitor.menuBarText {
                Text(text)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
            }
        }
    }

    private var iconName: String {
        if !monitor.snapshot.isConnected {
            return "headphones"
        }
        switch monitor.snapshot.effectiveStage {
        case .highImpedance:
            return "headphones.circle.fill"
        default:
            return "headphones"
        }
    }
}
