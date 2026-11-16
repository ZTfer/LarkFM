import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct PlaybackTopActions: View {
    @Bindable var playback: PlaybackController

    var body: some View {
        HStack(spacing: 12) {
            Menu("×\(String(format: "%g", playback.rate))") {
                ForEach(PlaybackRateOption.allCases, id: \.rawValue) { option in
                    Button("×\(String(format: "%g", option.rawValue))") {
                        playback.setRate(option.rawValue)
                    }
                }
            }
            .menuStyle(.borderlessButton)
            .font(.system(size: 12))

            Menu {
                Button("Off") { playback.sleepTimer.setMode(.off) }
                Button("15 min") { playback.sleepTimer.setMode(.minutes(15)) }
                Button("30 min") { playback.sleepTimer.setMode(.minutes(30)) }
                Button("45 min") { playback.sleepTimer.setMode(.minutes(45)) }
                Button("60 min") { playback.sleepTimer.setMode(.minutes(60)) }
                Button("End of Episode") { playback.sleepTimer.setMode(.endOfEpisode) }
            } label: {
                Image(systemName: "moon.zzz")
            }
            .menuStyle(.borderlessButton)
            .help(sleepLabel)
            .accessibilityLabel(sleepLabel)
        }
    }

    private var sleepLabel: String {
        switch playback.sleepTimer.state.mode {
        case .off: return "Sleep"
        case .minutes(let m): return "Sleep \(m)m"
        case .endOfEpisode: return "Sleep EOE"
        }
    }
}

struct PlayerBarView: View {
    @Bindable var playback: PlaybackController
    var artworkURL: String?
    var publishedAt: Date?

    @State private var isSeeking = false
    @State private var seekDraft: Double = 0

    var body: some View {
        if playback.current != nil {
            HStack(alignment: .center, spacing: 12) {
                PodcastArtworkView(urlString: artworkURL, size: 40, cornerRadius: 8)

                VStack(alignment: .leading, spacing: 4) {
                    if let publishedAt {
                        Text(publishedAt.formatted(date: .long, time: .omitted))
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(statusLabel)
                            .font(.system(size: 8))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Text(titleText)
                        .font(.system(size: 14))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    progressTrack
                }

                controlButtons
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: 520)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.1), radius: 18, y: 6)
            .accessibilityElement(children: .contain)
        }
    }

    private var titleText: String {
        if playback.current?.title.isEmpty == false {
            return playback.current?.title ?? ""
        }
        return String(localized: "Untitled episode")
    }

    private var progressTrack: some View {
        GeometryReader { geo in
            let maxMs = Double(max(sliderMax, 1))
            let value = isSeeking ? seekDraft : Double(displayPositionMs)
            let fraction = min(max(value / maxMs, 0), 1)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 2)
                Capsule()
                    .fill(Color.primary)
                    .frame(width: max(geo.size.width * fraction, 0), height: 2)
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        guard durationMs != nil else { return }
                        isSeeking = true
                        let ratio = min(max(drag.location.x / max(geo.size.width, 1), 0), 1)
                        seekDraft = ratio * maxMs
                    }
                    .onEnded { _ in
                        guard durationMs != nil else { return }
                        isSeeking = false
                        playback.seek(toMs: Int(seekDraft))
                    }
            )
            .disabled(durationMs == nil)
            .accessibilityLabel("Playback position")
            .accessibilityValue(PlaybackFormatting.clockLabel(displayPositionMs))
        }
        .frame(height: 12)
    }

    private var controlButtons: some View {
        HStack(spacing: 14) {
            Button { playback.skipBackward() } label: {
                Image(systemName: "gobackward.\(PlaybackSettings.skipBackSeconds())")
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Skip back")

            Button { playback.togglePlayPause() } label: {
                Image(systemName: playPauseSymbol)
                    .font(.system(size: 24))
            }
            .buttonStyle(.plain)
            .disabled(!canToggle)
            .accessibilityLabel(playPauseAccessibilityLabel)

            Button { playback.skipForward() } label: {
                Image(systemName: "goforward.\(PlaybackSettings.skipForwardSeconds())")
                    .font(.system(size: 14))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Skip forward")
        }
        .foregroundStyle(.primary)
    }

    private var durationMs: Int? {
        playback.durationMs ?? playback.current?.durationMs
    }

    private var sliderMax: Int {
        durationMs ?? max(playback.positionMs, 1)
    }

    private var displayPositionMs: Int {
        min(playback.positionMs, max(sliderMax, playback.positionMs))
    }

    private var canToggle: Bool {
        switch playback.status {
        case .playing, .paused, .ended, .failed:
            return true
        default:
            return false
        }
    }

    private var playPauseSymbol: String {
        if case .playing = playback.status { return "pause.fill" }
        return "play.fill"
    }

    private var playPauseAccessibilityLabel: String {
        if case .playing = playback.status { return "Pause" }
        return "Play"
    }

    private var statusLabel: String {
        switch playback.status {
        case .idle: return "Idle"
        case .loading: return "Loading…"
        case .buffering: return "Buffering…"
        case .playing: return "Playing"
        case .paused: return "Paused"
        case .ended: return "Ended"
        case .failed(message: let message): return message
        }
    }
}
