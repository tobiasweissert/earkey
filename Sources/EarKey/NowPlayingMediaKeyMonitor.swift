import AppKit
import MediaPlayer

/// Claims macOS's Now Playing route so `rcd`/`mediaremoted` sends headset
/// play/pause commands to EarKey instead of launching Music.
final class NowPlayingMediaKeyMonitor {
    var onCommand: ((HIDControl) -> Void)?

    private var targets: [(MPRemoteCommand, Any)] = []
    private var refreshTimer: Timer?
    private var wakeObserver: NSObjectProtocol?
    private let claimStart = Date()

    func start() {
        guard targets.isEmpty else {
            reassertClaim()
            return
        }

        let center = MPRemoteCommandCenter.shared()
        register(center.togglePlayPauseCommand)
        register(center.playCommand)
        register(center.pauseCommand)
        reassertClaim()

        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.reassertClaim()
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.reassertClaim()
        }
    }

    func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        for (command, target) in targets { command.removeTarget(target) }
        targets.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    func reassertClaim() {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: "EarKey",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Date().timeIntervalSince(claimStart),
            MPMediaItemPropertyPlaybackDuration: 0,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0,
        ]
        center.playbackState = .playing
    }

    private func register(_ command: MPRemoteCommand) {
        command.isEnabled = true
        let target = command.addTarget { [weak self] _ in
            DispatchQueue.main.async {
                self?.onCommand?(HIDControl(usagePage: 0x0C, usage: 0xCD))
            }
            return .success
        }
        targets.append((command, target))
    }
}
