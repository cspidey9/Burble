import CoreAudio
import Foundation
import BurbleCore

/// Detects a live call by asking CoreAudio which processes currently have the
/// microphone open (macOS 14+). "Teams is capturing audio" is the signal that a
/// call is live; Teams merely being open is not. No screen-recording permission needed.
@MainActor
final class MeetingDetector {
    var watchedApps: [WatchedApp] = MeetingPolicy.defaultWatchedApps {
        didSet { poll() }
    }
    var onChange: ((WatchedApp?) -> Void)?
    private(set) var current: WatchedApp?
    private var timer: Timer?

    func start(interval: TimeInterval = 2) {
        poll()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    func poll() {
        let active = MeetingPolicy.activeMeetingApp(processes: Self.audioClientProcesses(),
                                                    watched: watchedApps)
        guard active != current else { return }
        current = active
        onChange?(active)
    }

    /// Every process CoreAudio knows about, with whether it is capturing input right now.
    nonisolated static func audioClientProcesses() -> [AudioClientProcess] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }

        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            guard let bundleID = stringProperty(id, kAudioProcessPropertyBundleID), !bundleID.isEmpty else {
                return nil
            }
            let running = uint32Property(id, kAudioProcessPropertyIsRunningInput) ?? 0
            return AudioClientProcess(bundleID: bundleID, isRunningInput: running != 0)
        }
    }

    private nonisolated static func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value.takeRetainedValue() as String
    }

    private nonisolated static func uint32Property(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }
}
