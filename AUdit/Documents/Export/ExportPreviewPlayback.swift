import Observation

@MainActor @Observable final class ExportPreviewPlayback {
    enum Mode {
        case original, encoded, downmix, delivery

        var isCodec: Bool { self == .original || self == .encoded }
    }

    private(set) var mode: Mode?
    private(set) var preparing = false
    private(set) var codecError: String?
    private(set) var downmixError: String?
    private(set) var deliveryError: String?
    @ObservationIgnored private let playback: AuditionPlayback
    @ObservationIgnored private let beforePlayback: () -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var cached: (ExportCodecPreview.Input.Choice, ExportCodecPreview)?

    init(player: any WaveformPlayback = AudioTransport(), beforePlayback: @escaping () -> Void = {}) {
        playback = AuditionPlayback(player)
        self.beforePlayback = beforePlayback
    }

    func play(_ target: Mode, input: ExportCodecPreview.Input) {
        // Resume from the same listening position when switching encodings of the same excerpt. A
        // change of excerpt starts a new audition.
        let elapsed = mode?.isCodec == true && cached?.0 == input.choice ? playback.position : nil
        launch(target, at: elapsed) { [weak self] in
            guard let self else { throw CancellationError() }
            let comparison: ExportCodecPreview
            if let cached, cached.0 == input.choice { comparison = cached.1 }
            else {
                comparison = try await ExportCodecPreview.prepare(input)
                try Task.checkCancellation()
                self.cached = (input.choice, comparison)
            }
            return target == .encoded ? comparison.encoded : comparison.original
        }
    }

    func playDownmix(_ input: DownmixInput, settings: EncoderSettings) {
        launch(.downmix, at: nil) { try await input.audition(settings) }
    }

    func playFlaggedPassage(_ report: DeliveryVerification.Report) {
        guard report.flaggedFrame != nil else { return }
        launch(.delivery, at: nil) { try await report.flaggedAudio() }
    }

    func resetCodec() {
        if mode?.isCodec == true { stop() }
        codecError = nil
        cached = nil
    }

    func resetDownmix() {
        if mode == .downmix { stop() }
        downmixError = nil
    }

    func resetDelivery() {
        if mode == .delivery { stop() }
        deliveryError = nil
    }

    func stop() {
        task?.cancel()
        task = nil
        playback.player.stop()
        mode = nil
        preparing = false
    }

    private func launch(_ target: Mode, at elapsed: Double?, prepare: @escaping @MainActor () async throws -> AudioClip) {
        stop()
        setError(nil, for: target)
        mode = target
        preparing = true
        task = Task { [weak self] in
            do {
                let audio = try await prepare()
                try Task.checkCancellation()
                guard let self else { return }
                beforePlayback()
                try playback.start(audio, continuing: elapsed != nil, loop: false, fallbackTime: elapsed)
                preparing = false
                while playback.player.isRunning { try await Task.sleep(for: .milliseconds(60)) }
                try Task.checkCancellation()
                if playback.player.interrupted { throw ToolFailure.problem("The preview lost its audio output device.") }
                stop()
            } catch {
                guard let self, !Task.isCancelled else { return }
                setError(error.localizedDescription, for: target)
                stop()
            }
        }
    }

    private func setError(_ error: String?, for target: Mode) {
        switch target {
        case .original, .encoded: codecError = error
        case .downmix: downmixError = error
        case .delivery: deliveryError = error
        }
    }
}
