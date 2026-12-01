import Foundation

extension EditorSession {
    var spectrogramChannel: Int {
        if let channel = navigation.spectrogramChannel, (0..<clip.channelCount).contains(channel) { return channel }
        return selectedChannels.first ?? 0
    }

    var spectrogramProbe: SpectrogramProbe? {
        // Remember the probe by sample identity so an undo or replacement cannot display a point
        // from different audio.
        guard let entry = navigation.spectrogramProbe, entry.clip == clip.sampleIdentity else { return nil }
        return entry.probe
    }

    @discardableResult
    func setSpectrogramProbe(_ probe: SpectrogramProbe) -> Bool {
        // A probe needs an actual sample and a frequency through Nyquist. End-of-file is a valid
        // bracket position but has no sample to inspect.
        guard (0..<clip.frameCount).contains(probe.frame), probe.frequency.isFinite,
              (0...(clip.sampleRate / 2)).contains(probe.frequency) else { return false }
        navigation.spectrogramProbe = (clip.sampleIdentity, probe)
        return true
    }

    @discardableResult
    func showSpectrogramPoint(_ probe: SpectrogramProbe, for sampleIdentity: UUID) -> Bool {
        guard clip.sampleIdentity == sampleIdentity, canPerform(.inspectSpectrogram), setSpectrogramProbe(probe) else { return false }
        if !visibleRange.contains(probe.frame) {
            let width = visibleRange.count
            let lower = min(clip.frameCount - width, max(0, probe.frame - width / 2))
            setVisibleRange(lower..<(lower + width))
        }
        return true
    }

    func spectrogramPositionText(_ probe: SpectrogramProbe) -> String {
        let time = EditorTime.string(frame: probe.frame, rate: clip.sampleRate)
        let frequency = probe.frequency.formatted(.number.precision(.fractionLength(0...1)))
        return "\(time) · \(frequency) Hz"
    }

    var spectralSelection: SpectralSelection? {
        guard let entry = navigation.spectralSelection, entry.clip == clip.sampleIdentity,
              entry.selection.isValid(in: clip) else { return nil }
        return entry.selection
    }

    @discardableResult
    func selectSpectrum(_ selection: SpectralSelection, for sampleIdentity: UUID) -> Bool {
        guard clip.sampleIdentity == sampleIdentity, canPerform(.setSpectralSelection), selection.isValid(in: clip) else { return false }
        navigation.spectralSelection = (clip.sampleIdentity, selection)
        select(selection.frames)
        return true
    }

    @discardableResult
    func setSpectrogramChannel(_ channel: Int?, for sampleIdentity: UUID) -> Bool {
        guard clip.sampleIdentity == sampleIdentity, canPerform(.chooseSpectrogramChannel),
              channel.map({ (0..<clip.channelCount).contains($0) }) ?? true else { return false }
        navigation.spectrogramChannel = channel
        return true
    }

    func setSpectrogramHeight(_ height: CGFloat) {
        guard navigation.showSpectrogram, !isBusy, height.isFinite, let layout = navigation.spectrogramLayout else { return }
        navigation.spectrogramHeight = layout.height(for: height)
    }

    @discardableResult
    func applySpectralAttenuation(_ request: SpectralAttenuation, for sampleIdentity: UUID) -> Bool {
        guard canPerform(.attenuateSpectralSelection), clip.sampleIdentity == sampleIdentity, request.selection == spectralSelection,
              request.channel == spectrogramChannel, request.isValid(in: clip) else { return false }
        let source = clip
        runSelectionJob { [weak self] in
            var updated = try await request.apply(to: source)
            try Task.checkCancellation()
            guard let self, self.clip.sampleIdentity == sampleIdentity, self.documentAllowsEdits() else { return }
            updated.cuePoints = self.clip.cuePoints
            updated.sourceFormat = self.clip.sourceFormat
            let view = self.visibleRange
            let previousZoom = self.navigation.previousZoom
            self.change(to: updated, playhead: self.position, selected: self.selection, name: "Attenuate Spectral Selection")
            self.setVisibleRange(view)
            self.navigation.previousZoom = previousZoom
            self.navigation.spectralSelection = (updated.sampleIdentity, request.selection)
        }
        return true
    }
}
