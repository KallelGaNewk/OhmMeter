import Foundation
import CoreAudio

/// Listens to CoreAudio hardware device changes AND BuiltInHeadphoneOutputDevice
/// volume, mute, and sample-rate changes so the UI updates instantly as you press
/// volume keys, switch sample rates, or plug/unplug headphones.
public final class AudioJackObserver {
    private var onDeviceChange: (() -> Void)?
    private var onAudioStateChange: (() -> Void)?
    private var isObserving = false

    private var systemBlock: AudioObjectPropertyListenerBlock?
    private var deviceBlock: AudioObjectPropertyListenerBlock?
    private var observedDeviceID: AudioDeviceID?

    private let devicesAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDevices,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private let defaultOutputAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private let deviceAddresses: [AudioObjectPropertyAddress] = [
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeDecibels,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        ),
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    ]

    public init() {}

    public func start(
        onDeviceChange: @escaping () -> Void,
        onAudioStateChange: @escaping () -> Void
    ) {
        guard !isObserving else { return }
        self.onDeviceChange = onDeviceChange
        self.onAudioStateChange = onAudioStateChange

        let sysBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.reattachDeviceListenersIfNeeded()
            self.onDeviceChange?()
        }
        self.systemBlock = sysBlock

        var addr1 = devicesAddress
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr1,
            DispatchQueue.main,
            sysBlock
        )

        var addr2 = defaultOutputAddress
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr2,
            DispatchQueue.main,
            sysBlock
        )

        reattachDeviceListenersIfNeeded()
        isObserving = true
    }

    public func reattachDeviceListenersIfNeeded() {
        let currentID = HardwareReader.builtInHeadphoneDeviceID()
        guard currentID != observedDeviceID else { return }

        detachDeviceListeners()
        guard let devID = currentID else { return }

        let devBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.onAudioStateChange?()
        }
        self.deviceBlock = devBlock
        self.observedDeviceID = devID

        for address in deviceAddresses {
            var addr = address
            if AudioObjectHasProperty(devID, &addr) {
                AudioObjectAddPropertyListenerBlock(devID, &addr, DispatchQueue.main, devBlock)
            }
        }
    }

    private func detachDeviceListeners() {
        guard let devID = observedDeviceID, let block = deviceBlock else {
            observedDeviceID = nil
            deviceBlock = nil
            return
        }
        for address in deviceAddresses {
            var addr = address
            AudioObjectRemovePropertyListenerBlock(devID, &addr, DispatchQueue.main, block)
        }
        observedDeviceID = nil
        deviceBlock = nil
    }

    public func stop() {
        guard isObserving else { return }
        detachDeviceListeners()

        if let block = systemBlock {
            var addr1 = devicesAddress
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr1,
                DispatchQueue.main,
                block
            )
            var addr2 = defaultOutputAddress
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr2,
                DispatchQueue.main,
                block
            )
        }
        isObserving = false
        systemBlock = nil
        onDeviceChange = nil
        onAudioStateChange = nil
    }

    deinit {
        stop()
    }
}
