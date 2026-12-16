import Foundation

/// Horizontal range, anchor and vertical gain belong to the same view.
/// A view change never changes the source, monitored gain or transport.
struct WaveformZoom: Equatable {
    let range: Range<Int>
    let amplitude: Double
    let anchor: Int?
    let held: Bool

    @MainActor init(_ session: EditorSession, range: Range<Int>? = nil) {
        self.range = range ?? session.visibleRange
        amplitude = session.navigation.amplitudeScale
        anchor = session.navigation.zoomAnchor
        held = session.navigation.isHoldingViewport
    }

    @MainActor func apply(to session: EditorSession) {
        let view = range.clamped(to: 0..<session.clip.frameCount)
        guard !view.isEmpty else { return }
        let current = WaveformZoom(session)
        session.setVisibleRange(view)
        session.navigation.amplitudeScale = amplitude
        session.navigation.isHoldingViewport = held
        session.navigation.zoomAnchor = anchor
        session.navigation.recordView(current)
    }
}

extension EditorNavigationState {
    func recordView(_ view: WaveformZoom) {
        previousZoom = view.range
        previousView = view
    }
}

extension EditorSession {
    var zoomCentre: Int {
        navigation.isHoldingViewport ? visibleRange.lowerBound + visibleRange.count / 2 : position
    }

    func restorePreviousZoom() {
        guard let range = navigation.previousZoom else { return }
        let previous = navigation.previousView
        let view = previous?.range == range ? previous : WaveformZoom(self, range: range)
        view?.apply(to: self)
    }

    /// Fit is a toggle. If the brackets or viewport change, begin a
    /// new fit rather than jumping back to an unrelated passage.
    func fitSelection() {
        guard !selection.isEmpty else { return }
        if let temporary = navigation.fitView, temporary.selection == selection, visibleRange == selection,
           temporary.revision == waveformRevision {
            navigation.fitView = nil
            temporary.view.apply(to: self)
        } else {
            let saved = WaveformZoom(self)
            setViewportByUser(selection)
            navigation.fitView = (selection, waveformRevision, saved)
            navigation.zoomAnchor = selection.lowerBound + selection.count / 2
        }
    }

    func changeAmplitude(to scale: Double) {
        let scale = min(64, max(1.0 / 64, scale))
        guard scale != navigation.amplitudeScale else { return }
        navigation.recordView(WaveformZoom(self))
        navigation.amplitudeScale = scale
    }
}
