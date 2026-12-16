import Foundation
import Observation

@MainActor @Observable
final class TimelineBrowserState {
    static let filterKey = "timelineBrowser.filter"
    static let orderKey = "timelineBrowser.order"
    static let timeKey = "timelineBrowser.time"
    static let searchFocusKey = "timelineBrowser.focusSearch"
    static let rotorKey = "timelineBrowser.voiceOverRotors"
    static let sideBySideKey = "timelineBrowser.sideBySide"
    static let cueSecondsKey = "timelineBrowser.cueSeconds"
    static let defaultCueSeconds = 3

    enum Focus {
        case search, list
    }

    var visible = false
    var query = ""
    var filter = TimelineBrowserFilter.all
    var selectedID: TimelineBrowserEntry.ID?
    var focus = Focus.search
    var focusRequest = UUID()
    var retainsFocus = false
    var restoresFocusAfterSheet = false

    func requestFocus(_ focus: Focus) {
        self.focus = focus
        focusRequest = UUID()
    }

    func reset() {
        visible = false
        query = ""
        selectedID = nil
        retainsFocus = false
        restoresFocusAfterSheet = false
    }
}

extension TimelineSession {
    var canOpenBrowser: Bool {
        !busy && !captureStarting && !recording && !checkingInputs && trackDialog == nil && navigationDialog == nil && documentAllowsEdits()
            && (!project.projectCues.isEmpty || project.tracks.contains { !$0.regions.isEmpty })
    }

    @discardableResult func openBrowser() -> Bool {
        guard canOpenBrowser else { return false }
        // Opening an already visible browser can request focus without resetting the drawing
        // layout.
        if !browser.visible {
            browser.filter = TimelineBrowserFilter(rawValue: defaults.string(forKey: TimelineBrowserState.filterKey) ?? "") ?? .all
        }
        // Resizing can put the lanes back beside the browser. Let search
        // retain focus until the user explicitly returns to the timeline.
        setTrackCommandTarget(keyboardFocusTrack)
        browser.visible = true
        browser.retainsFocus = true
        let search = defaults.object(forKey: TimelineBrowserState.searchFocusKey) as? Bool ?? true
        browser.requestFocus(search ? .search : .list)
        return true
    }

    func closeBrowser(restoreEditorFocus: Bool = true) {
        guard browser.visible else { return }
        browser.visible = false
        browser.retainsFocus = false
        stopBrowserAudition()
        if restoreEditorFocus {
            requestTrackFocus(keyboardFocusTrack ?? selectedTrack?.id ?? visibleTrackIDs.first, preservingSelectionAnchor: true)
        }
    }

    func canGoToBrowserEntry(_ entry: TimelineBrowserEntry) -> Bool {
        canPerform(.goToTime) && browserEntry(entry.id) == entry
    }

    @discardableResult func goToBrowserEntry(_ entry: TimelineBrowserEntry) -> Bool {
        guard canGoToBrowserEntry(entry) else { return false }
        seek(entry.start)
        return true
    }

    func canSelectBrowserEntry(_ entry: TimelineBrowserEntry) -> Bool {
        entry.isClip && entry.trackID != nil && canPerform(.setSelection) && browserEntry(entry.id) == entry
    }

    @discardableResult func selectBrowserEntry(_ entry: TimelineBrowserEntry) -> Bool {
        guard canSelectBrowserEntry(entry), let span = entry.span, let track = entry.trackID else { return false }
        selectedTracks = [track]
        setTrackCommandTarget(track)
        trackSelectionAnchor = track
        selectedRegion = entry.regionID
        passageChannel = .both
        selection = span
        speech.speak("Selected clip range. " + entry.nameAndLocation + ", " +
            speech.positionText("start", frame: span.lowerBound, rate: rate) + ", " +
            speech.positionText("finish", frame: span.upperBound, rate: rate))
        return true
    }

    func browserClipSettingsTarget(_ entry: TimelineBrowserEntry) -> TrackDialog? {
        guard editingAvailable, trackDialog == nil, entry.isClip, !entry.locked, !entry.missing,
              browserEntry(entry.id) == entry,
              let trackID = entry.trackID, let regionID = entry.regionID,
              let track = project.tracks.first(where: { $0.id == trackID }), !track.locked,
              let region = track.regions.first(where: { $0.id == regionID }), project.assets[region.asset] != nil else { return nil }
        return .clipSettings(track: trackID, region: region)
    }

    @discardableResult func openBrowserClipSettings(_ entry: TimelineBrowserEntry) -> Bool {
        guard let target = browserClipSettingsTarget(entry) else { return false }
        if auditioningBrowserEntry { stopBrowserAudition() }
        browser.restoresFocusAfterSheet = true
        trackDialog = target
        return true
    }

    func restoreBrowserFocusAfterSheet() {
        guard browser.restoresFocusAfterSheet else { return }
        browser.restoresFocusAfterSheet = false
        if browser.visible { browser.requestFocus(.list) }
    }

    var auditioningBrowserEntry: Bool {
        guard status == "Preparing playback" || status == "Auditioning clip or marker" else { return false }
        if case .browserAudition = playbackPurpose { return true }
        return false
    }

    func canAuditionBrowserEntry(_ entry: TimelineBrowserEntry) -> Bool {
        editingAvailable && !entry.missing && duration > 0 && browserEntry(entry.id) == entry
    }

    func auditionBrowserEntry(_ entry: TimelineBrowserEntry) {
        guard canAuditionBrowserEntry(entry) else { return }
        var snapshot = project
        let available: Range<Int>
        if let trackID = entry.trackID, let regionID = entry.regionID {
            guard var track = project.tracks.first(where: { $0.id == trackID }),
                  let region = track.regions.first(where: { $0.id == regionID }) else { return }
            available = region.start..<region.end
            track.regions = [region]
            track.retainedEnd = 0
            track.muted = false
            track.solo = false
            track.isolateOutput()
            snapshot.tracks = [track]
        } else {
            available = 0..<duration
        }
        let span: Range<Int>
        if entry.isClip {
            span = available
        } else {
            let seconds = defaults.object(forKey: TimelineBrowserState.cueSecondsKey) as? Int ?? TimelineBrowserState.defaultCueSeconds
            let length = Int((Double(min(30, max(1, seconds))) * rate).rounded())
            let frames = max(1, min(available.count, length))
            let start = entry.start < available.upperBound ? entry.start : available.upperBound - frames
            span = start..<(start + min(frames, available.upperBound - start))
        }
        play(1, from: span.lowerBound, until: span.upperBound, purpose: .browserAudition(snapshot))
    }

    func stopBrowserAudition() {
        guard auditioningBrowserEntry else { return }
        halt()
        status = "Stopped"
    }
}
