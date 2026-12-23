<p align="center">
  <img src="Resources/AppIcon.png" alt="OhmMeter App Icon" width="128" height="128" />
</p>

<h1 align="center">OhmMeter</h1>

<p align="center">
  A lightweight, native macOS menu bar app and CLI tool that reads your Apple Silicon Mac's built-in 3.5 mm <strong>DC Impedance Detection (DCID)</strong> hardware to display the exact measured impedance (in <strong>Ω</strong>) of your plugged-in headphones and the active adaptive output stage (<strong>1.25 Vrms</strong>, <strong>3.0 Vrms</strong>, or <strong>1.0 Vrms</strong>)—with no <code>sudo</code> required.
</p>

## Features

- **Exact Impedance Readout (Ω):** Reads the DC resistance calculated by `AppleCS42L84Audio` whenever headphones are plugged in, shown right in the menu bar and on a logarithmic scale relative to Apple's `150 Ω` and `1 kΩ` thresholds.
- **Adaptive Voltage Stage:** Shows whether the built-in jack is driving **1.25 Vrms** (`< 150 Ω`), **3.0 Vrms** (`150 – 1,000 Ω`), or **1.0 Vrms** (`> 1,000 Ω` line-level).
- **Live Output Power & Voltage:** Combines the active Vrms ceiling, real-time CoreAudio volume attenuation (dB) and mute state, and measured Ω to display live 0 dBFS output **voltage (mV/V)**, **power (mW)**, and **current (mA)** (or **estimated SPL** if you add optional `dB/mW` sensitivity).
- **Quick DAC Sample-Rate Switcher:** Switch the built-in headphone DAC between `44.1`, `48`, `88.2`, and `96 kHz` directly from the popover or CLI, with live streaming state, bit depth, and hardware latency (`ms` / frames).
- **Jack & Pinout Detection:** Displays TRS vs. TRRS, CTIA vs. OMTP reversed-mic pinout, and 1-button / 3-button inline remote detection.
- **Saved Headphone Profiles & Plug-in History:** Label headphones by their measured Ω (e.g., *Sony MDR-7506*, *DT 770 Pro*) for automatic recognition across plug-ins and quick A/B comparison.
- **Native macOS UI & Liquid Glass Icon:** Pure Swift/SwiftUI with zero third-party dependencies, built against the native macOS SDK for Liquid Glass menu bar styling, with a layered vector Icon Composer bundle (`Resources/AppIcon.icon` compiled into `Assets.car` via `actool`) that adapts to Default, Dark, Clear, and Tinted icon styles.

## How It Works

Apple Silicon Macs equipped with the high-impedance 3.5 mm headphone jack (2021+ MacBook Pro, 2022+ MacBook Air, Mac Studio, M2+ Mac mini) use a Cirrus Logic `CS42L84` audio codec that runs a DC load detection test on insertion:

| Measured Load | Mode | Output Ceiling |
| :--- | :--- | :--- |
| `< 150 Ω` | Low Impedance | `1.25 Vrms` |
| `150 – 1,000 Ω` | High Impedance | `3.0 Vrms` |
| `> 1,000 Ω` | Line-Level | `1.0 Vrms` |

OhmMeter combines two native macOS APIs without elevated privileges:
1. **IOKit & CoreAudio (`AppleCS42L84Audio`, `Codec Output`, `BuiltInHeadphoneOutputDevice`)** — instant live jack status (`HPDetect`, `DCIDMode`, pinout, detection time, sample rate, latency, volume in dB, mute).
2. **Unified Logging (`OSLogStore.local()`)** — parses the exact DC impedance measurement logged by `AppleCS42L84Audio` on plug-in (`impedance`, `rload`, `pulldown_r`, `dacval`, factory trim).

> **Note:** DCID measures **DC resistance (0 Hz)** rather than nominal AC impedance (typically rated at 1 kHz), so readings naturally differ slightly from box specs (e.g., ~220 Ω for 250 Ω dynamic headphones, ~80 Ω for 63 Ω headphones with a coiled cable).

## Requirements

- Apple Silicon Mac with the adaptive high-impedance 3.5 mm headphone jack (`AppleCS42L84Audio` / DCID)
- macOS 15.0+
- Xcode / Swift toolchain to build from source

## Build & Run

```bash
git clone https://github.com/KallelGaNewk/OhmMeter.git
cd OhmMeter
./scripts/build-app.sh
```

This outputs:
- **Menu Bar App:** `build/OhmMeter.app` — launch with `open build/OhmMeter.app` or drag into `/Applications`.
- **CLI Tool:** `build/ohms`

### CLI Usage

```bash
./build/ohms               # Current impedance, stage, live volume/power, pinout & DAC info
./build/ohms --history     # Include all DCID measurements since last boot
./build/ohms --watch       # Watch live for plug/unplug events
./build/ohms --rate 96000  # Switch built-in headphone DAC sample rate (44100|48000|88200|96000)
./build/ohms --json        # Output JSON
```

## License

MIT
