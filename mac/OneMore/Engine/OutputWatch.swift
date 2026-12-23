import CoreAudio
import Foundation

/// Наушники выдернули или устройство вывода пропало: пауза, как на iPhone.
final class OutputWatch {
    /// Пауза только когда прежнее устройство исчезло. Выбор другого в настройках звук не останавливает.
    static func lost(previous: AudioDeviceID, current: AudioDeviceID, available: [AudioDeviceID]) -> Bool {
        previous != kAudioObjectUnknown && current != previous && !available.contains(previous)
    }

    private var device = OutputWatch.defaultOutput()
    private var listener: AudioObjectPropertyListenerBlock?
    private static let system = AudioObjectID(kAudioObjectSystemObject)

    init(onLost: @escaping @MainActor () -> Void) {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            let previous = self.device
            self.device = Self.defaultOutput()
            if Self.lost(previous: previous, current: self.device, available: Self.devices()) {
                MainActor.assumeIsolated { onLost() }
            }
        }
        listener = block
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(Self.system, &address, .main, block)
    }

    deinit {
        guard let listener else { return }
        var address = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectRemovePropertyListenerBlock(Self.system, &address, .main, listener)
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutput() -> AudioDeviceID {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = AudioDeviceID(kAudioObjectUnknown), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, &id)
        return id
    }

    private static func devices() -> [AudioDeviceID] {
        var address = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }
}
