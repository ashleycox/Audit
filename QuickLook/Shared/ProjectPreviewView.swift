import AVFAudio
import SwiftUI

@MainActor @Observable final class ProjectPreviewPlayer: NSObject, AVAudioPlayerDelegate {
    private var player: AVAudioPlayer?
    private(set) var playing = false

    init(audio: Data?) {
        super.init()
        // Accept only the short listening excerpt expected in a project package. An invalid
        // excerpt still allows a text preview.
        guard let audio, let player = try? AVAudioPlayer(data: audio),
              player.duration > 0, player.duration <= 8.1 else { return }
        self.player = player
        player.delegate = self
    }

    var available: Bool { player != nil }

    func toggle() {
        guard let player else { return }
        if playing { stop() }
        else { playing = player.play() }
    }

    func stop() {
        player?.stop()
        player?.currentTime = 0
        playing = false
    }

    // AVAudioPlayer delegate callbacks can arrive outside the UI actor. Return to it before
    // changing the button's playback state.
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.stop() }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        Task { @MainActor [weak self] in self?.stop() }
    }
}

struct ProjectPreviewView: View {
    let summary: ProjectPreviewSummary
    let player: ProjectPreviewPlayer

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(summary.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("Duration", value: duration)
                    LabeledContent("Sample rate", value: summary.sampleRate.formatted(.number.precision(.fractionLength(0...2))) + " Hz")
                    LabeledContent("Tracks", value: summary.tracks.count.formatted())
                    LabeledContent("Clips", value: summary.clipCount.formatted())
                    LabeledContent("Media", value: summary.missingMediaCount == 0 ? "All files present" :
                                        "\(summary.missingMediaCount.formatted()) missing")
                }
                if player.available {
                    Button(player.playing ? "Stop Listening Preview" : "Play Listening Preview",
                           systemImage: player.playing ? "stop.fill" : "play.fill") { player.toggle() }
                        .accessibilityIdentifier("projectPreview.play")
                }
                if !summary.tracks.isEmpty {
                    Divider()
                    Text("Track names").font(.headline).accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(summary.tracks.prefix(40).enumerated()), id: \.offset) { _, track in
                            Text(track.name)
                        }
                        if summary.tracks.count > 40 {
                            Text("Open the project for the remaining tracks.").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear { player.stop() }
    }

    private var duration: String {
        guard summary.duration > 0 else { return "0 seconds" }
        return Duration.seconds(summary.duration)
            .formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide,
                              maximumUnitCount: 3, fractionalPart: .show(length: 1)))
    }
}
