import AppKit
import SwiftUI

struct PlayerPopover: View {
    let player: Player
    let width: CGFloat
    private let inset: CGFloat = 14

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            artwork

            VStack(alignment: .leading, spacing: 4) {
                if let track = player.playback?.track {
                    TrackMarquee(text: track.title, font: .systemFont(ofSize: 15, weight: .semibold), color: .labelColor)
                    if !track.artist.isEmpty {
                        TrackMarquee(text: track.artist, font: .systemFont(ofSize: 13), color: .secondaryLabelColor)
                    }
                } else {
                    Text(heading).font(.title3.weight(.semibold)).lineLimit(1).help(heading)
                    if let detail {
                        Text(detail).font(.subheadline).foregroundStyle(.secondary).lineLimit(3).help(detail)
                    }
                }
            }
            .frame(width: width - 2 * inset, alignment: .leading)
            .frame(height: player.playback == nil ? nil : 39, alignment: .topLeading)

            TrackTimeline(player: player)

            VStack(spacing: 4) {
                HStack(spacing: 14) {
                    IconButton(image: IconButton.previous) { player.send(.previous) }
                    IconButton(image: player.isPlaying ? IconButton.pause : IconButton.play,
                               action: player.togglePlayback)
                    IconButton(image: IconButton.next) { player.send(.next) }
                }
                .frame(maxWidth: .infinity)

                HStack(spacing: 5) {
                    IconButton(image: IconButton.volumeDown, size: CGSize(width: 24, height: 24)) {
                        player.adjustVolume(by: -5)
                    }
                    .disabled(player.volume == 0)
                    PlayerSlider(value: Double(player.volume), upperBound: 100, label: "Spotify volume") {
                        player.send(.volume(Int($0.rounded())))
                    }
                    IconButton(image: IconButton.volumeUp, size: CGSize(width: 24, height: 24)) {
                        player.adjustVolume(by: 5)
                    }
                    .disabled(player.volume == 100)
                }
            }
            .disabled(player.playback == nil)

            Divider()

            HStack {
                Button("Open Spotify") {
                    let workspace = NSWorkspace.shared
                    guard let url = workspace.urlForApplication(withBundleIdentifier: Spotify.bundleID) else { return }
                    workspace.openApplication(at: url, configuration: .init(), completionHandler: nil)
                }
                Spacer()
                Button("Quit Tunage") { NSApp.terminate(nil) }
            }
            .controlSize(.small)
        }
        .padding([.top, .horizontal], inset)
        .padding(.bottom, 8)
        .frame(width: width)
    }

    private var heading: String {
        switch player.state {
        case .ready: "Nothing playing"
        case .connecting: "Connecting to Spotify…"
        case .closed: "Spotify is not open"
        case .denied: "Automation access is off"
        case .unavailable: "Spotify is not responding"
        }
    }

    private var detail: String? {
        switch player.state {
        case .ready: nil
        case .connecting: nil
        case .closed: "Open Spotify to see what is playing."
        case .denied: "Allow Tunage to control Spotify in System Settings → Privacy & Security → Automation."
        case .unavailable: "Tunage will check again in a moment."
        }
    }

    private var artwork: some View {
        let url = player.playback?.track?.artworkURL
        let size = width - 2 * inset
        return AsyncImage(url: url) { phase in
            if let image = phase.image {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 48, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
        .id(url)
        .frame(width: size, height: size)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .accessibilityHidden(true)
    }
}

private struct TrackMarquee: NSViewRepresentable {
    let text: String
    let font: NSFont
    let color: NSColor

    func makeNSView(context: Context) -> MarqueeText { MarqueeText(font: font, color: color) }
    func updateNSView(_ view: MarqueeText, context: Context) { view.show(text) }
}

private struct TrackTimeline: View {
    let player: Player

    var body: some View {
        let duration = player.playback?.timeline?.duration
        TimelineView(.animation(minimumInterval: 0.1, paused: duration == nil || player.playback?.isPlaying != true)) { _ in
            let position = player.position(at: ProcessInfo.processInfo.systemUptime)
            VStack(spacing: 0) {
                PlayerSlider(value: position ?? 0, upperBound: duration ?? 1,
                             label: "Playback position", onCommit: player.seek)
                    .disabled(duration == nil)
                Times(elapsed: position.map { Int($0) }, total: duration.map { Int($0) }).equatable()
            }
        }
    }

    private struct Times: View, Equatable {
        let elapsed: Int?
        let total: Int?

        var body: some View {
            HStack {
                Text(format(elapsed))
                Spacer()
                Text(format(total))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }

        private func format(_ seconds: Int?) -> String {
            guard let seconds else { return "–:––" }
            let pattern: Duration.TimeFormatStyle.Pattern = seconds >= 3_600 ? .hourMinuteSecond : .minuteSecond
            return Duration.seconds(seconds).formatted(.time(pattern: pattern))
        }
    }
}

@MainActor
private struct IconButton: NSViewRepresentable {
    static let previous = symbol("backward.fill", label: "Previous track", size: 22)
    static let play = symbol("play.fill", label: "Play", size: 30)
    static let pause = symbol("pause.fill", label: "Pause", size: 30)
    static let next = symbol("forward.fill", label: "Next track", size: 22)
    static let volumeDown = symbol("speaker.fill", label: "Decrease volume", size: 13)
    static let volumeUp = symbol("speaker.wave.3.fill", label: "Increase volume", size: 13)

    let image: NSImage
    var size = CGSize(width: 48, height: 38)
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeNSView(context: Context) -> NSButton {
        let button = NSButton(image: image, target: context.coordinator, action: #selector(Coordinator.pressed))
        button.isBordered = false
        button.imageScaling = .scaleNone
        button.contentTintColor = .labelColor
        return button
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSButton, context: Context) -> CGSize? {
        size
    }

    private static func symbol(_ name: String, label: String, size: CGFloat) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: label)!
            .withSymbolConfiguration(.init(pointSize: size, weight: .semibold))!
    }

    func updateNSView(_ button: NSButton, context: Context) {
        if button.isEnabled != isEnabled { button.isEnabled = isEnabled }
        if button.image !== image { button.image = image }
        if button.toolTip != image.accessibilityDescription {
            button.toolTip = image.accessibilityDescription
            button.setAccessibilityLabel(image.accessibilityDescription)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let action: () -> Void

        init(action: @escaping () -> Void) { self.action = action }

        @objc func pressed() { action() }
    }
}

private struct PlayerSlider: NSViewRepresentable {
    let value: Double
    let upperBound: Double
    let label: String
    let onCommit: (Double) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeCoordinator() -> Coordinator { Coordinator(onCommit: onCommit) }

    func makeNSView(context: Context) -> TrackingSlider {
        let slider = TrackingSlider(frame: .zero)
        slider.cell = ThinBarCell()
        slider.minValue = 0
        slider.maxValue = upperBound
        slider.doubleValue = value
        slider.target = context.coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.isContinuous = false
        slider.setAccessibilityLabel(label)
        return slider
    }

    func updateNSView(_ slider: TrackingSlider, context: Context) {
        if slider.isEnabled != isEnabled { slider.isEnabled = isEnabled }
        guard !slider.isTrackingMouse else { return }
        if slider.maxValue != upperBound { slider.maxValue = upperBound }
        if slider.doubleValue != value { slider.doubleValue = value }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: TrackingSlider, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: 16)
    }

    private final class ThinBarCell: NSSliderCell {
        override func draw(withFrame frame: NSRect, in controlView: NSView) {
            let track = NSRect(x: frame.minX, y: frame.midY - 1.5, width: frame.width, height: 3)
            // White on dark popovers, with enough contrast in light appearance.
            let color = NSColor.labelColor
            color.withAlphaComponent(0.18).setFill()
            NSBezierPath(roundedRect: track, xRadius: 1.5, yRadius: 1.5).fill()
            guard isEnabled else { return }
            let filled = NSRect(x: track.minX, y: track.minY,
                                width: track.width * CGFloat(doubleValue / maxValue), height: track.height)
            color.setFill()
            NSBezierPath(roundedRect: filled, xRadius: 1.5, yRadius: 1.5).fill()
        }

        override func drawFocusRingMask(withFrame cellFrame: NSRect, in controlView: NSView) {
            NSBezierPath(roundedRect: cellFrame.insetBy(dx: 0, dy: 4), xRadius: 4, yRadius: 4).fill()
        }
    }

    final class TrackingSlider: NSSlider {
        private(set) var isTrackingMouse = false

        override func mouseDown(with event: NSEvent) {
            isTrackingMouse = true
            defer { isTrackingMouse = false }
            super.mouseDown(with: event)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        let onCommit: (Double) -> Void

        init(onCommit: @escaping (Double) -> Void) { self.onCommit = onCommit }

        @objc func changed(_ slider: NSSlider) { onCommit(slider.doubleValue) }
    }
}
