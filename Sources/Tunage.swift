import AppKit
import SwiftUI

@main
@MainActor
struct Tunage {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
private final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: 260)
    private let menuTitle = MenuBarTitle()
    private let popover = NSPopover()
    private let player = Player()

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        menuTitle.frame = button.bounds
        menuTitle.autoresizingMask = [.width, .height]
        button.addSubview(menuTitle)
        button.target = self
        button.action = #selector(togglePopover)

        popover.behavior = .transient
        popover.delegate = self
        player.onStateChange = { [weak self] in self?.updateMenuTitle() }
        updateMenuTitle()

        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(refresh(_:)), name: Spotify.playbackChanged,
            object: nil, suspensionBehavior: .coalesce
        )
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        // Notifications are hints; the timer also catches missed changes and volume edits in Spotify.
        let timer = Timer(timeInterval: 8, target: self, selector: #selector(refresh(_:)), userInfo: nil, repeats: true)
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        player.refresh()
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app.bundleIdentifier == Spotify.bundleID {
            player.refresh()
        }
    }

    @objc private func refresh(_ sender: Any) { player.refresh() }

    @objc private func togglePopover() {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        guard let button = item.button else { return }
        let host = NSHostingController(rootView: PlayerPopover(player: player, width: item.length))
        popover.contentViewController = host
        popover.contentSize = host.view.fittingSize
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        host.view.window?.makeKey()
        player.setTimelineVisible(popover.isShown)
    }

    func popoverDidClose(_ notification: Notification) {
        player.setTimelineVisible(false)
        popover.contentViewController = nil
    }

    private func updateMenuTitle() {
        guard let button = item.button else { return }
        let title = player.playback?.track?.menuTitle
        menuTitle.show(title ?? "Tunage")
        button.toolTip = title ?? "Tunage"
        button.setAccessibilityLabel(title.map { "Tunage, \($0)" } ?? "Tunage")
    }
}

@MainActor
@Observable
final class Player {
    private(set) var state: Spotify.State = .connecting
    private var requestedPlaying: Bool?
    private var requestedVolume: Int?
    private var requestedSeek: SeekTarget?
    @ObservationIgnored var onStateChange: (() -> Void)?
    @ObservationIgnored private var busy = false
    @ObservationIgnored private var needsRefresh = false
    @ObservationIgnored private var timelineVisible = false
    @ObservationIgnored private var commands: ArraySlice<Spotify.Command> = []
    @ObservationIgnored private var pendingPlaybackChanges = 0
    @ObservationIgnored private var pendingVolumeChanges = 0
    @ObservationIgnored private var pendingSeeks = 0
    @ObservationIgnored private var skipInProgress = false
    @ObservationIgnored private var playbackConfirmation: Confirmation?
    @ObservationIgnored private var volumeConfirmation: Confirmation?
    @ObservationIgnored private var seekConfirmation: Confirmation?

    private struct SeekTarget {
        let track: Track
        let timeline: PlaybackTimeline
    }

    private enum Confirmation {
        case waiting(Task<Void, Never>)
        case finalRead
    }

    var playback: Playback? {
        if case .ready(let playback) = state { return playback }
        return nil
    }

    var isPlaying: Bool { requestedPlaying ?? playback?.isPlaying ?? false }
    var volume: Int { requestedVolume ?? playback?.volume ?? 0 }

    func togglePlayback() { send(.setPlaying(!isPlaying)) }

    func adjustVolume(by step: Int) {
        send(.volume(min(max(0, volume + step), 100)))
    }

    func setTimelineVisible(_ visible: Bool) {
        timelineVisible = visible
        if visible { refresh() } else { clearSeekTarget() }
    }

    func position(at uptime: TimeInterval) -> TimeInterval? {
        guard let playback, let timeline = playback.timeline else { return nil }
        let displayed = if let requestedSeek, requestedSeek.track == playback.track {
            requestedSeek.timeline
        } else {
            timeline
        }
        return displayed.elapsed(at: uptime, isPlaying: playback.isPlaying)
    }

    func seek(to position: TimeInterval) {
        guard !skipInProgress, !commands.contains(where: isSkip),
              let playback, let track = playback.track, let timeline = playback.timeline else { return }
        let position = min(max(0, position), timeline.duration)
        clearSeekTarget()
        requestedSeek = SeekTarget(track: track, timeline: PlaybackTimeline(
            position: position, duration: timeline.duration, sampledAt: ProcessInfo.processInfo.systemUptime
        ))
        send(.seek(position, track: track))
    }

    func refresh() {
        needsRefresh = true
        processRequests()
    }

    func send(_ command: Spotify.Command) {
        guard playback != nil else { return }
        switch command {
        case .setPlaying(let playing):
            cancelPlaybackConfirmation()
            requestedPlaying = playing
            pendingPlaybackChanges += 1
        case .volume(let volume):
            cancelVolumeConfirmation()
            requestedVolume = volume
            // Only the final value matters for adjacent volume edits.
            if case .volume? = commands.last { commands.removeLast() } else { pendingVolumeChanges += 1 }
        case .seek:
            if case .seek? = commands.last { commands.removeLast() } else { pendingSeeks += 1 }
        default: break
        }
        commands.append(command)
        processRequests()
    }

    private func isSkip(_ command: Spotify.Command?) -> Bool {
        switch command {
        case .previous?, .next?: true
        default: false
        }
    }

    private func processRequests() {
        guard !busy else { return }
        busy = true
        Task {
            repeat {
                needsRefresh = false
                let command = commands.popFirst()
                skipInProgress = isSkip(command)
                let isFinalPlaybackRead = if case .finalRead? = playbackConfirmation { true } else { false }
                let isFinalVolumeRead = if case .finalRead? = volumeConfirmation { true } else { false }
                let isFinalSeekRead = if case .finalRead? = seekConfirmation { true } else { false }
                // A queued skip can replace the track before a seek reaches Spotify.
                let applicableCommand = if case .seek(_, let track)? = command, track != playback?.track {
                    nil as Spotify.Command?
                } else {
                    command
                }
                let updated = await Spotify.read(after: applicableCommand, includeTimeline: timelineVisible)
                skipInProgress = false
                if state != updated {
                    let previousTrack = playback?.track
                    state = updated
                    if previousTrack != playback?.track { onStateChange?() }
                }
                switch command {
                case .setPlaying?:
                    pendingPlaybackChanges -= 1
                case .volume?:
                    pendingVolumeChanges -= 1
                case .seek?:
                    pendingSeeks -= 1
                default: break
                }
                reconcilePlayback(isFinalRead: isFinalPlaybackRead)
                reconcileVolume(isFinalRead: isFinalVolumeRead)
                reconcileSeek(isFinalRead: isFinalSeekRead)
            } while !commands.isEmpty || needsRefresh
            commands = []
            busy = false
        }
    }

    private func reconcileVolume(isFinalRead: Bool) {
        guard pendingVolumeChanges == 0, let requestedVolume else { return }
        if isFinalRead || playback == nil || playback?.volume == requestedVolume {
            self.requestedVolume = nil
            cancelVolumeConfirmation()
        } else if volumeConfirmation == nil {
            volumeConfirmation = awaitConfirmation { self.volumeConfirmation = .finalRead }
        }
    }

    private func cancelVolumeConfirmation() {
        if case .waiting(let task)? = volumeConfirmation { task.cancel() }
        volumeConfirmation = nil
    }

    private func reconcileSeek(isFinalRead: Bool) {
        guard let requestedSeek else { return }
        guard let playback, playback.track == requestedSeek.track, let actual = playback.timeline else {
            clearSeekTarget()
            return
        }
        guard pendingSeeks == 0 else { return }

        let target = requestedSeek.timeline
        let expected = target.elapsed(at: actual.sampledAt, isPlaying: playback.isPlaying)
        if isFinalRead || min(abs(actual.position - expected), abs(actual.position - target.position)) < 0.75 {
            clearSeekTarget()
        } else if seekConfirmation == nil {
            seekConfirmation = awaitConfirmation { self.seekConfirmation = .finalRead }
        }
    }

    private func awaitConfirmation(onDeadline: @escaping @MainActor () -> Void) -> Confirmation {
        // Spotify can acknowledge a write before reads reflect the new value.
        .waiting(Task {
            do {
                for delay in [120, 240, 480, 960] {
                    try await Task.sleep(for: .milliseconds(delay))
                    guard !Task.isCancelled else { return }
                    refresh()
                }
                try await Task.sleep(for: .milliseconds(1_200))
                guard !Task.isCancelled else { return }
                onDeadline()
                refresh()
            } catch { return }
        })
    }

    private func clearSeekTarget() {
        if case .waiting(let task)? = seekConfirmation { task.cancel() }
        seekConfirmation = nil
        requestedSeek = nil
    }

    private func reconcilePlayback(isFinalRead: Bool) {
        guard pendingPlaybackChanges == 0, let requestedPlaying else { return }
        if isFinalRead || playback == nil || playback?.isPlaying == requestedPlaying {
            self.requestedPlaying = nil
            cancelPlaybackConfirmation()
        } else if playbackConfirmation == nil {
            // An acknowledged command can precede Spotify's playback state update.
            // Keep the icon stable through notifications, then ask once more if none confirms it.
            playbackConfirmation = .waiting(Task {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard !Task.isCancelled else { return }
                playbackConfirmation = .finalRead
                refresh()
            })
        }
    }

    private func cancelPlaybackConfirmation() {
        if case .waiting(let task)? = playbackConfirmation { task.cancel() }
        playbackConfirmation = nil
    }
}
