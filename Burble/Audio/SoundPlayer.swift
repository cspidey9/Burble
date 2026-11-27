import AppKit
import BurbleCore

/// Plays the start/stop cues at the chosen volume.
@MainActor
enum SoundPlayer {
    private static var cache: [String: NSSound] = [:]

    static func play(_ sound: DictationSound, volume: Double) {
        guard let name = sound.systemSoundName, volume > 0, let player = player(named: name) else { return }
        if player.isPlaying { player.stop() } // restart if tapped quickly twice
        player.volume = Float(DictationSound.clampedVolume(volume))
        player.play()
    }

    private static func player(named name: String) -> NSSound? {
        if let cached = cache[name] { return cached }
        // Copy so changing volume doesn't affect the shared system instance.
        guard let sound = NSSound(named: NSSound.Name(name))?.copy() as? NSSound else { return nil }
        cache[name] = sound
        return sound
    }
}
