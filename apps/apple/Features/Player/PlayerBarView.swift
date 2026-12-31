import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct PlayerBarView: View {
    @Bindable var playback: PlaybackController
    var artworkURL: String?
    var publishedAt: Date?
    var compact = false

    @State private var showingVolume = false
    @State private var isSeeking = false
    @State private var seekDraft: Double = 0
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if playback.current != nil {
            HStack(spacing: 8) {
                PodcastArtworkView(urlString: artworkURL, size: 40, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 2) {
                    if case .failed = playback.status {
                        Text(statusLabel)
                            .font(.system(size: 8))
                            .foregroundStyle(.red)
                            .lineLimit(1)
                    } else if playback.status == .loading || playback.status == .buffering {
                        Text(statusLabel)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let publishedAt {
                        Text(PlaybackFormatting.longDate(publishedAt))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(titleText)
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if compact {
                        thinProgress
                            .frame(maxWidth: 250, alignment: .leading)
                    } else {
                        HStack(spacing: 6) {
                            Text(PlaybackFormatting.clockLabel(displayPositionMs))
                            thinProgress
                            Text(durationMs.map(PlaybackFormatting.clockLabel) ?? "–:–")
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: 250, alignment: .leading)
                    }
                }

                controlButtons
                    .padding(.leading, compact ? 15 : 8)
                if !compact {
                    Button {
                        showingVolume.toggle()
                    } label: {
                        Image(systemName: playback.volume == 0 ? "speaker.slash" : "speaker.wave.2")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Playback Volume"))
                    .accessibilityIdentifier("larkfm.player.volume")
                    .accessibilityValue(Text(playback.volume, format: .percent.precision(.fractionLength(0))))
                }
            }
            .padding(.leading, 15)
            .padding(.trailing, 16)
            .frame(maxWidth: compact ? 431 : .infinity)
            .frame(height: 60)
            .background {
                Capsule()
                    .fill(.ultraThinMaterial)
                Capsule()
                    .fill(colorScheme == .dark ? Color.black.opacity(0.72) : Color.white.opacity(0.9))
            }
            .shadow(color: .black.opacity(0.1), radius: 9, y: 6)
            .contextMenu {
                Button("Playback Volume") { showingVolume = true }
            }
            .popover(isPresented: $showingVolume) {
                Slider(value: Binding(get: { playback.volume }, set: playback.setVolume), in: 0...1) {
                    Text("Playback Volume")
                }
                .frame(minWidth: 170)
                .padding()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("larkfm.player.bar")
        }
    }

    private var titleText: String {
        if playback.current?.title.isEmpty == false {
            return playback.current?.title ?? ""
        }
        return String(localized: "Untitled episode")
    }

    private var thinProgress: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let span = Double(max(sliderMax, 1))
            let fraction = min(max(Double(displayPositionMs) / span, 0), 1)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 2)
                Capsule()
                    .fill(Color.primary)
                    .frame(width: width * fraction, height: 2)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(seekGesture(width: width, span: span))
        }
        .frame(height: 12)
        .accessibilityElement()
        .accessibilityLabel(String(localized: "Playback position"))
        .accessibilityIdentifier("larkfm.player.position")
        .accessibilityValue(PlaybackFormatting.clockLabel(displayPositionMs))
        .accessibilityAdjustableAction { direction in
            let delta = direction == .increment ? 15_000 : -15_000
            playback.seek(toMs: min(max(displayPositionMs + delta, 0), sliderMax))
        }
    }

    private func seekGesture(width: CGFloat, span: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard durationMs != nil else { return }
                isSeeking = true
                let x = min(max(0, value.location.x), width)
                seekDraft = span * Double(x / width)
            }
            .onEnded { _ in
                guard durationMs != nil else { return }
                isSeeking = false
                playback.seek(toMs: Int(seekDraft))
            }
    }

    private var controlButtons: some View {
        HStack(spacing: 14) {
            Button { playback.skipBackward() } label: {
                Image(systemName: skipSymbol(seconds: PlaybackSettings.skipBackSeconds(), forward: false))
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Skip back"))
            .accessibilityIdentifier("larkfm.player.skipBack")

            Button { playback.togglePlayPause() } label: {
                Image(systemName: playPauseSymbol)
                    .font(.system(size: compact ? 24 : 22))
            }
            .buttonStyle(.plain)
            .disabled(!canToggle)
            .accessibilityLabel(playPauseAccessibilityLabel)
            .accessibilityIdentifier("larkfm.player.playPause")
            .help(playPauseAccessibilityLabel)

            Button { playback.skipForward() } label: {
                Image(systemName: skipSymbol(seconds: PlaybackSettings.skipForwardSeconds(), forward: true))
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Skip forward"))
            .accessibilityIdentifier("larkfm.player.skipForward")
        }
        .foregroundStyle(.primary)
    }

    private func skipSymbol(seconds: Int, forward: Bool) -> String {
        if #available(macOS 15, iOS 18, *) {
            return forward
                ? "\(seconds).arrow.trianglehead.clockwise"
                : "\(seconds).arrow.trianglehead.counterclockwise"
        }
        return forward ? "goforward.\(seconds)" : "gobackward.\(seconds)"
    }

    private var durationMs: Int? {
        playback.durationMs ?? playback.current?.durationMs
    }

    private var sliderMax: Int {
        durationMs ?? max(playback.positionMs, 1)
    }

    private var displayPositionMs: Int {
        if isSeeking {
            return min(max(Int(seekDraft), 0), max(sliderMax, 1))
        }
        return playback.positionMs
    }

    private var canToggle: Bool {
        switch playback.status {
        case .playing, .buffering, .loading, .paused, .ended, .failed:
            return true
        default:
            return false
        }
    }

    private var playbackIsActive: Bool {
        playback.status == .playing || playback.status == .buffering || playback.status == .loading
    }

    private var playPauseSymbol: String {
        if case .failed = playback.status { return "arrow.clockwise" }
        return playbackIsActive ? "pause.fill" : "play.fill"
    }

    private var playPauseAccessibilityLabel: String {
        if case .failed = playback.status { return String(localized: "Retry Playback") }
        return playbackIsActive ? String(localized: "Pause") : String(localized: "Play")
    }

    private var statusLabel: String {
        UserFacingText.playbackStatus(playback.status)
    }
}
