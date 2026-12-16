import Foundation

extension ProjectEditReview.Decision {
    /// Translate a later decision back to its original recording coordinates.
    /// Reverse the descending ripple order. An interval across the lost audio
    /// cannot be represented by one continuous range, so keep the live mix
    /// untouched and let the editor reopen that smaller checkpoint instead.
    func preceding(_ decisions: [Self]) throws -> Self {
        var result = self
        let affected = linked.union([track])
        let cuts = decisions.filter {
            if case .cut = $0.treatment { return $0.included }
            return false
        }.sorted { $0.range.lowerBound < $1.range.lowerBound }
        for cut in cuts {
            let changed = cut.linked.union([cut.track])
            guard !affected.isDisjoint(with: changed) else { continue }
            func restoring(_ span: Range<Int>) throws -> Range<Int> {
                guard span.upperBound > cut.range.lowerBound else { return span }
                guard affected.isSubset(of: changed), span.lowerBound >= cut.range.lowerBound,
                      span.upperBound <= Int.max - cut.range.count else {
                    throw ToolFailure.problem("“\(title)” crosses a previous join or uses differently timed tracks. Restore a saved version to revise that join.")
                }
                return (span.lowerBound + cut.range.count)..<(span.upperBound + cut.range.count)
            }
            result.range = try restoring(result.range)
            result.original = try result.original.map(restoring)
            if case .roomTone(let donor) = result.treatment { result.treatment = .roomTone(try restoring(donor)) }
        }
        return result
    }
}

extension TimelineProject {
    /// The ordinary undo registration still represents one Apply. Its
    /// persistent counterpart also links to earlier compatible batches.
    mutating func recordApplication(from original: Self, entries: [StagedEdit], selected: UUID?) throws {
        var before = original
        before.review = try ProjectEditReview(entries, selected: selected)
        let checkpoint = ProjectEditReview.Version("Before applying edits", project: before)
        assets.merge(before.assets) { active, _ in active }
        reviewVersions.append(checkpoint)
        appliedReview = checkpoint.id
        review = nil
    }

    func reopeningEdits() throws -> Self {
        guard var cursor = appliedReview else { throw AudioEditError.invalidRange }
        var seen = Set<UUID>()
        var later = review?.decisions ?? []
        var selection = review?.selected
        var result = self
        repeat {
            guard seen.insert(cursor).inserted,
                  let version = reviewVersions.first(where: { $0.id == cursor }),
                  var list = version.review else { throw AudioEditError.invalidRange }
            // Restore only into the scratch value. Validation and media
            // resolution must finish before the editor changes state.
            result = try version.restored(in: self)
            later = try later.map { try $0.preceding(list.decisions) }
            list.decisions.append(contentsOf: later)
            selection = selection ?? list.selected
            list.selected = selection
            list.id = UUID()
            result.review = list
            later = list.decisions
            guard let previous = version.previousBatch else { break }
            cursor = previous
        } while true
        let rows = try result.review?.resolved(in: result, revision: UUID()) ?? []
        if let pair = StagedEdit.conflict(in: rows.filter(\.included)) {
            throw ToolFailure.problem("“\(pair.0.title)” and “\(pair.1.title)” use the same source passage. Restore their separate versions to revise them.")
        }
        result.reviewVersions.append(.init("Before reopening edits", project: self))
        result.appliedReview = nil
        return result
    }
}
