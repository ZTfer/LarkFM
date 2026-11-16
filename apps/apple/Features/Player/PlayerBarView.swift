import LarkFMCore
import LarkFMInfrastructure
import SwiftUI

struct PlayerBarView: View {
    @Bindable var playback: PlaybackController
    var artworkURL: String?

    @State private var isSeeking = false
    @State private var seekDraft: Double = 0

    var body: some View {
        if playback.current != nil {
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    PodcastArtworkView(urlString: artworkURL, size: 40, cornerRadius: 6)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleText)
                            .font(.headline)
                            .lineLimit(1)
                        Text(statusLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)
                    controlButtons
                }

                HStack(spacing: 8) {
                    Text(PlaybackFormatting.clockLabel(displayPositionMs))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, alignment: .leading)
                    Slider(
                        value: Binding(
                            get: { isSeeking ? seekDraft : Double(displayPositionMs) },
                            set: { seekDraft = $0 }
                        ),
                        in: 0...Double(max(sliderMax, 1)),
                        onEditingChanged: { editing in
                            if editing {
                                isSeeking = true
                                seekDraft = Double(displayPositionMs)
                            } else {
                                isSeeking = false
                                playback.seek(toMs: Int(seekDraft))
                            }
                        }
                    )
                    .disabled(durationMs == nil)
                    .accessibilityLabel("Playback position")
                    .accessibilityValue(PlaybackFormatting.clockLabel(displayPositionMs))
                    Text(durationMs.map(PlaybackFormatting.clockLabel) ?? "--:--")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, alignment: .trailing)
                }

                HStack {
                    rateMenu
                    sleepMenu
                    Spacer()
                    Toggle("Continuous play", isOn: Binding(
                        get: { playback.continuousPlay },
                        set: { playback.continuousPlay = $0 }
                    ))
                    .font(.caption)
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)
            .accessibilityElement(children: .contain)
        }
    }

    private var titleText: String {
        if playback.current?.title.isEmpty == false {
            return playback.current?.title ?? ""
        }
        return String(localized: "Untitled episode")
    }

    private var controlButtons: some View {
        HStack(spacing: 10) {
            Button { playback.skipBackward() } label: {
                Image(systemName: "gobackward.\(PlaybackSettings.skipBackSeconds())")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Skip back")

            Button { playback.togglePlayPause() } label: {
                Image(systemName: playPauseSymbol)
                    .font(.title2)
            }
            .buttonStyle(.borderless)
            .disabled(!canToggle)
            .accessibilityLabel(playPauseAccessibilityLabel)

            Button { playback.skipForward() } label: {
                Image(systemName: "goforward.\(PlaybackSettings.skipForwardSeconds())")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Skip forward")
        }
    }

    private var rateMenu: some View {
        Menu("×\(String(format: "%g", playback.rate))") {
            ForEach(PlaybackRateOption.allCases, id: \.rawValue) { option in
                Button("×\(String(format: "%g", option.rawValue))") {
                    playback.setRate(option.rawValue)
                }
            }
        }
        .font(.caption)
    }

    private var sleepMenu: some View {
        Menu(sleepLabel) {
            Button("Off") { playback.sleepTimer.setMode(.off) }
            Button("15 min") { playback.sleepTimer.setMode(.minutes(15)) }
            Button("30 min") { playback.sleepTimer.setMode(.minutes(30)) }
            Button("45 min") { playback.sleepTimer.setMode(.minutes(45)) }
            Button("60 min") { playback.sleepTimer.setMode(.minutes(60)) }
            Button("End of Episode") { playback.sleepTimer.setMode(.endOfEpisode) }
        }
        .font(.caption)
    }

    private var sleepLabel: String {
        switch playback.sleepTimer.state.mode {
        case .off: return "Sleep"
        case .minutes(let m): return "Sleep \(m)m"
        case .endOfEpisode: return "Sleep EOE"
        }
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
