import Foundation

enum TimelineClipAdjustment: CaseIterable, Equatable {
    case trimStart, trimFinish, fadeIn, fadeOut

    func frame(in clip: TimelineRegion) -> Int {
        switch self {
        case .trimStart: clip.start
        case .trimFinish: clip.end
        case .fadeIn: clip.start + clip.fadeIn
        case .fadeOut: clip.end - clip.fadeOut
        }
    }

    var trims: Bool { self == .trimStart || self == .trimFinish }

    var action: String {
        switch self {
        case .trimStart, .trimFinish: "Trim Clip"
        case .fadeIn: "Edit Clip Fade In"
        case .fadeOut: "Edit Clip Fade Out"
        }
    }

    func applying(_ delta: Int, to clip: TimelineRegion, mediaFrames: Int) -> TimelineRegion? {
        let source = clip.source
        var start = clip.start
        var lower = source.lowerBound, upper = source.upperBound
        var fadeIn = clip.fadeIn, fadeOut = clip.fadeOut
        switch self {
        case .trimStart:
            let shift = min(source.count - 1, max(-min(lower, start), delta))
            start += shift
            lower += shift
        case .trimFinish:
            let limit = min(mediaFrames - upper, Int.max - clip.end)
            upper += min(limit, max(1 - source.count, delta))
        case .fadeIn:
            fadeIn += min(source.count - fadeIn, max(-fadeIn, delta))
        case .fadeOut:
            fadeOut -= min(fadeOut, max(fadeOut - source.count, delta))
        }
        // Resolve an adjustment into proposed timeline and source coordinates, then validate the
        // complete region against the media length.
        return clip.editing(start: start, lower: lower, upper: upper, fadeIn: fadeIn, fadeOut: fadeOut,
                            gainDB: clip.gainDB, mediaFrames: mediaFrames)
    }

    func value(in clip: TimelineRegion) -> String {
        switch self {
        case .trimStart: "Source start · \(clip.source.lowerBound.formatted()) frames"
        case .trimFinish: "Source finish · \(clip.source.upperBound.formatted()) frames"
        case .fadeIn: "Fade in · \(clip.fadeIn.formatted()) frames"
        case .fadeOut: "Fade out · \(clip.fadeOut.formatted()) frames"
        }
    }
}
