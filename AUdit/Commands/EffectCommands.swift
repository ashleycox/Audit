import Foundation

extension EditorCommand {
    var soundTool: SoundToolID? {
        switch self {
        case .expressionEvaluator: .expression
        case .measureSpeed: .speedMeasurement
        case .speechConverter: .speech
        case .transcribeAudio: .transcribe
        case .openURL: .openURL
        case .fileInformation: .information
        case .saveAllDocuments: .saveAll
        case .openRecentDocument: .recent
        case .clearRecentDocuments: .clearRecent
        case .batchFiles: .batch
        case .batchSplitFiles: .batchSplit
        case .mergeFiles: .merge
        case .albumAssembly: .album
        case .compareFiles: .compare
        case .soundStatistics: .stats
        case .splitCues: .split
        case .readCD: .cd
        default: nil
        }
    }

    var effectDefinition: EffectDefinition? {
        switch self {
        case .waveFadeIn: .basic(.fadeIn)
        case .waveFadeOut: .basic(.fadeOut)
        case .waveInvert: .basic(.invert)
        case .waveReverse: .basic(.reverse)
        case .waveOffset: .basic(.offset)
        case .waveLowpass: .basic(.lowpass)
        case .waveHighpass: .basic(.highpass)
        case .waveGate: .basic(.gate)
        case .waveCompressor: .basic(.compressor)
        case .waveEcho: .basic(.echo)
        case .waveReverb: .basic(.reverb)
        case .wavePan: .basic(.pan)
        case .waveReduceVocals: .basic(.reduceVocals)
        case .processorDynamics: .catalog(.dynamics)
        case .processorMultiband: .catalog(.multiband)
        case .processorMultichannel: .catalog(.multichannel)
        case .processorStereoCenter: .catalog(.stereoCenter)
        case .processorFrequencyBlend: .catalog(.frequencyBlend)
        case .processorVoiceOver: .catalog(.voiceOver)
        case .processorPlaybackRate: .catalog(.playbackRate)
        case .processorDoppler: .catalog(.doppler)
        case .processorAutoGain: .catalog(.autoGain)
        case .processorShapeVolume: .catalog(.shapeVolume)
        case .processorMaxMatch: .catalog(.maxMatch)
        case .processorSpectrum: .catalog(.spectrum)
        case .processorInterpolate: .catalog(.interpolate)
        case .processorOffset: .catalog(.offset)
        case .processorSmoother: .catalog(.smoother)
        case .processorMatchVolume: .catalog(.matchVolume)
        case .processorLoudness: .catalog(.loudness)
        case .processorEqualizer: .catalog(.equalizer)
        case .processorParametric: .catalog(.parametric)
        case .processorBandpass: .catalog(.bandpass)
        case .processorBandstop: .catalog(.bandstop)
        case .processorCompression: .catalog(.compression)
        case .processorChannelMixer: .catalog(.channelMixer)
        case .processorFlanger: .catalog(.flanger)
        case .processorCensor: .catalog(.censor)
        case .processorMechanize: .catalog(.mechanize)
        case .adaptiveDenoise: .catalog(.adaptiveDenoise)
        case .humRemoval: .catalog(.humRemoval)
        case .reduceReverb: .catalog(.reduceReverb)
        case .mouthClicks: .catalog(.mouthClicks)
        case .restoreGaps: .catalog(.restoreGaps)
        case .processorPopClick: .catalog(.popClick)
        case .processorSilenceReduction: .catalog(.silenceReduction)
        case .processorPitch: .catalog(.pitch)
        case .processorTime: .catalog(.time)
        case .processorResample: .catalog(.resample)
        default: nil
        }
    }

    // Most effects have a definition on their menu command. Trim Silence has a dedicated
    // editor command and must be recognized before the reverse search.
    static func command(for effect: EffectDefinition) -> Self? {
        if case .catalog(.trimSilence) = effect { return .trimSilence }
        return allCases.first { $0.effectDefinition?.title == effect.title }
    }
}
