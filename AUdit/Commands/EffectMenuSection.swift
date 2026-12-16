/// Group effects by purpose. Older preset files store shortcuts to
/// submenu headings by their original title, independent of the commands.
struct EffectMenuSection {
    let title: String
    let previousTitle: String?
    let commands: [EditorCommand]

    private init(_ title: String, previously: String? = nil, _ commands: [EditorCommand]) {
        self.title = title
        self.previousTitle = previously
        self.commands = commands
    }

    static let all: [Self] = [
        .init("Volume and Fades", previously: "Volume", [
            .waveFadeIn, .waveFadeOut, .processorShapeVolume, .processorMatchVolume, .processorLoudness, .processorAutoGain]),
        .init("Dynamics", [
            .waveCompressor, .processorCompression, .processorMultiband, .processorDynamics, .waveGate]),
        .init("Filters and EQ", previously: "Filter", [
            .processorEqualizer, .processorParametric, .waveHighpass, .waveLowpass, .processorBandpass,
            .processorBandstop, .processorSpectrum, .processorFrequencyBlend, .processorSmoother]),
        .init("Restoration", previously: "Restoration", [
            .adaptiveDenoise, .humRemoval, .mouthClicks, .processorPopClick, .reduceReverb,
            .restoreGaps, .processorInterpolate, .waveOffset]),
        .init("Time and Pitch", [
            .processorTime, .processorPitch, .processorPlaybackRate, .processorResample, .waveReverse]),
        .init("Channels and Stereo", previously: "Stereo", [
            .wavePan, .processorChannelMixer, .processorMultichannel, .processorStereoCenter,
            .waveReduceVocals, .processorMaxMatch, .waveInvert, .processorOffset]),
        .init("Silence", previously: "Trim", [.trimSilence, .processorSilenceReduction]),
        .init("Delay and Modulation", previously: "More Effects", [
            .waveEcho, .waveReverb, .processorFlanger, .processorDoppler, .processorMechanize]),
        .init("Voice and Censoring", previously: "Processing", [.processorVoiceOver, .processorCensor])
    ]
}
