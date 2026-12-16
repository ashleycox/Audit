import Foundation

/// Macros are a small set of deterministic editor commands. They do not send
/// keystrokes, interact with modal windows or grant access to a scripting shell.
struct EditMacro: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var script: String

    enum Command: Equatable, Sendable {
        case all, marked, named(String), exclude(String), range(Range<Int>), expand(Int)
        case gain(Double), normalize(Double), mute, invert, reverse, fadeIn, fadeOut, chain(String)
        case cut, stageCut, stageGain(Double)

        init(_ line: String, number: Int) throws {
            let words = line.split(whereSeparator: \.isWhitespace)
            let argument = words.dropFirst().joined(separator: " ")
            let error = ToolFailure.problem("Check the command and its arguments on line " + String(number) + ".")
            switch line.lowercased() {
            case "all": self = .all
            case "selection": self = .marked
            case "named": self = .named("")
            case "mute": self = .mute
            case "invert": self = .invert
            case "reverse": self = .reverse
            case "fade in": self = .fadeIn
            case "fade out": self = .fadeOut
            case "cut": self = .cut
            case "stage cut": self = .stageCut
            default:
                guard !argument.isEmpty else { throw error }
                switch words.first?.lowercased() {
                case "range":
                    guard words.count == 3, let lo = Int(words[1]), let hi = Int(words[2]), lo >= 0, hi > lo else { throw error }
                    self = .range(lo..<hi)
                case "named": self = .named(argument)
                case "exclude": self = .exclude(argument)
                case "expand":
                    guard let count = Int(argument), count >= 0 else { throw error }
                    self = .expand(count)
                case "chain": self = .chain(argument)
                case "gain", "normalize":
                    guard let db = Double(argument), (-96...24).contains(db) else { throw error }
                    self = words[0].lowercased() == "gain" ? .gain(db) : .normalize(db)
                case "stage":
                    guard words.count == 3, words[1].lowercased() == "gain", let db = Double(words[2]),
                          (-96...24).contains(db) else { throw error }
                    self = .stageGain(db)
                default: throw error
                }
            }
        }

        var staged: Bool {
            switch self { case .stageGain, .stageCut: true; default: false }
        }
        var processes: Bool {
            switch self {
            case .all, .marked, .named, .exclude, .range, .expand: false
            default: true
            }
        }

        func transform(_ clip: AudioClip, chains: [String: [BuiltInStep]]) async throws -> AudioClip {
            switch self {
            case .gain(let db): return try AudioEffects.gain(clip, decibels: db)
            case .normalize(let db): return try AudioEffects.normalize(clip, peakDB: db)
            case .mute: return try .silence(frames: clip.frameCount, sampleRate: clip.sampleRate, channels: clip.channelCount)
            case .invert: return try AudioEffects.invert(clip)
            case .reverse: return try AudioEffects.reverse(clip)
            case .fadeIn, .fadeOut: return try AudioEffects.fade(clip, fadeIn: self == .fadeIn)
            case .chain(let name):
                guard let chain = chains[name], chain.contains(where: { !$0.bypassed }) else {
                    throw ToolFailure.problem("Save an active effect chain called “" + name + "” first.")
                }
                let output = try await EffectChainWindow.render(clip, chain: chain, clipboard: nil)
                guard output.frameCount == clip.frameCount, output.sampleRate == clip.sampleRate,
                      output.channelCount == clip.channelCount else {
                    throw ToolFailure.problem("Use a chain that keeps duration, sample rate and channel count.")
                }
                return output
            default: throw AudioEditError.invalidParameter
            }
        }
    }

    func commands() throws -> [Command] {
        var result = [Command]()
        for (index, raw) in script.components(separatedBy: .newlines).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            let step = try Command(line, number: index + 1)
            if result.last?.staged == true || result.last == .cut || (step.staged && result.contains(where: \.processes)) {
                throw ToolFailure.problem("Finish with Cut, Stage Cut or Stage Gain. Only selection commands can precede a staged edit.")
            }
            result.append(step)
        }
        guard !result.isEmpty else { throw ToolFailure.problem("Enter at least one command.") }
        return result
    }

    struct Scope: Sendable {
        var source: EditComparison.Candidate
        let selection: Range<Int>
        let tracks: Set<UUID>
        let channels: [Int]
        let revision: UUID
        let chains: [String: [BuiltInStep]]

        var named: [TimelineNamedRange] {
            switch source {
            case .project(let project): project.namedRanges
            case .waveform(let clip): clip.namedRanges
            }
        }

        func decision(_ range: Range<Int>, action: StagedEdit.Action, title: String) throws -> StagedEdit {
            let track: UUID?, target: String
            switch source {
            case .waveform:
                guard !channels.isEmpty else { throw AudioEditError.invalidRange }
                target = "Channels " + channels.map { String($0 + 1) }.joined(separator: ", ")
                track = nil
            case .project(let project):
                let chosen = project.tracks.filter { tracks.contains($0.id) }
                guard !chosen.isEmpty, tracks.count == chosen.count else { throw ToolFailure.problem("Select the tracks to edit.") }
                if let locked = chosen.first(where: \.locked) { throw ToolFailure.problem("Unlock " + locked.name + " first.") }
                let others = project.tracks.filter { !tracks.contains($0.id) }.map(\.name)
                target = chosen.map(\.name).joined(separator: ", ") +
                    (others.isEmpty ? "" : " · Unchanged " + others.joined(separator: ", "))
                track = chosen.first?.id
            }
            return StagedEdit(findingID: UUID(), title: title, revision: revision, range: range, track: track,
                              target: target, channels: channels, clip: nil, action: action, linkedTracks: tracks,
                              originalRange: range)
        }
    }

    struct Result: Sendable {
        var audio: EditComparison.Candidate?
        var mark: Range<Int>?
        var staged = [StagedEdit]()
    }

    /// Validate each step on its own revision. Work on copies until the last
    /// command succeeds. A cancellation or invalid late step publishes nothing.
    @concurrent func execute(_ scope: Scope, progress: (@MainActor @Sendable (Int) -> Void)? = nil) async throws -> Result {
        var audio = scope.source
        var ranges = [scope.selection]
        var output = Result()
        for (index, step) in try commands().enumerated() {
            try Task.checkCancellation()
            if let progress { await progress(index) }
            switch step {
            case .all: ranges = [0..<audio.duration]
            case .range(let interval): ranges = [interval]
            case .marked: ranges = [scope.selection]
            case .named(let prefix):
                ranges = scope.named.filter { prefix.isEmpty || $0.name.lowercased().hasPrefix(prefix.lowercased()) }.map(\.frames)
            case .exclude(let title):
                let excluded = Set(scope.named.filter { $0.name.caseInsensitiveCompare(title) == .orderedSame }.map(\.frames))
                guard ranges.contains(where: excluded.contains) else { throw ToolFailure.problem("No selected range is named “" + title + "”.") }
                ranges.removeAll(where: excluded.contains)
            case .expand(let count):
                ranges = ranges.map { span in
                    let start = span.lowerBound - min(count, span.lowerBound)
                    let end = span.upperBound + min(count, max(0, audio.duration - span.upperBound))
                    return start..<end
                }
            default: break
            }
            ranges.sort { $0.lowerBound < $1.lowerBound }
            guard !ranges.isEmpty, ranges.allSatisfy({ !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= audio.duration }) else {
                throw ToolFailure.problem("Select audio or check the macro’s range names and frame bounds.")
            }
            if !step.processes { output.mark = ranges.first; continue }
            guard !zip(ranges, ranges.dropFirst()).contains(where: { $0.overlaps($1) }) else {
                throw ToolFailure.problem("The selected ranges overlap. Exclude a range or reduce the expansion.")
            }
            if step == .cut || step == .stageCut, ranges.reduce(0, { $0 + $1.count }) >= audio.duration {
                throw ToolFailure.problem("A cut must leave audio in the document.")
            }
            let action: StagedEdit.Action
            switch step {
            case .gain(let value), .stageGain(let value): action = .gain(value)
            default: action = .cut
            }
            let edits = try ranges.map { span in
                try scope.decision(span, action: action, title: scope.named.first { $0.frames == span }?.name ?? name)
            }
            if step.staged { return Result(staged: edits) }
            switch step {
            case .gain, .cut:
                audio = try await StagedEditRender.build(audio, applying: edits)
            default:
                for span in ranges {
                    try Task.checkCancellation()
                    switch audio {
                    case .waveform(let original):
                        let fragment = original.sliced(span)
                        let modified = try await step.transform(fragment.selectingChannels(scope.channels), chains: scope.chains)
                        let replacement = try fragment.replacingChannels(scope.channels, with: modified)
                        var result = try original.replacing(span, with: replacement, includingEndCue: true)
                        result.cuePoints = original.cuePoints
                        result.namedRanges = original.namedRanges
                        audio = .waveform(result)
                    case .project(let original):
                        let passage = TimelinePassage(project: original, trackIDs: scope.tracks, range: span, channel: .both)
                        let result = try await passage.applying(name: name) { clip in
                            try await step.transform(clip, chains: scope.chains)
                        }
                        audio = .project(result.project)
                    }
                }
            }
            output.audio = audio
            if step == .cut, let first = ranges.first {
                let frame = min(audio.duration, first.lowerBound)
                output.mark = frame..<frame
            } else { output.mark = ranges.first }
        }
        return output
    }
}

extension EditMacro {
    static let storage = "editingMacros.v1"

    @MainActor static func load(_ defaults: UserDefaults) -> [Self] {
        guard let data = defaults.data(forKey: storage) else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }

    @MainActor func saved(in library: [Self]) throws -> [Self] {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title.count <= 100, !title.contains(where: \.isNewline),
              !library.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(title) == .orderedSame }) else {
            throw ToolFailure.problem("Choose a unique name of 1 to 100 characters.")
        }
        _ = try commands()
        let updated = Self(id: id, name: title, script: script)
        return (library.filter { $0.id != id } + [updated]).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @MainActor func canStart(in model: AnalysisWorkspace) -> Bool {
        let source = model.source
        guard !model.busy, !model.stagedEdits.isReviewing, source.ready else { return false }
        if let timeline = source.timeline {
            let selected = timeline.project.tracks.filter { timeline.selectedTracks.contains($0.id) }
            return !selected.isEmpty && !selected.contains(where: \.locked) && timeline.passageChannel == .both
        }
        return source.waveform?.documentAllowsEdits() == true
    }

    /// Capture the same document, channels, selected tracks and effect
    /// library for both a rehearsal and a real edit. Only run publishes it.
    @MainActor func snapshot(in model: AnalysisWorkspace) -> Scope? {
        let source = model.source
        guard canStart(in: model), let revision = source.revision else { return nil }
        let original: EditComparison.Candidate
        if let project = source.timeline?.project { original = .project(project) }
        else if let clip = source.waveform?.clip { original = .waveform(clip) }
        else { return nil }
        let chains = ProjectEffectLibrary.chains(in: model.defaults)
        return Scope(source: original, selection: source.selection, tracks: source.timeline?.selectedTracks ?? [],
                          channels: source.waveform?.selectedChannels ?? [], revision: revision, chains: chains)
    }

    @MainActor func run(in model: AnalysisWorkspace) {
        model.synchronize()
        guard let scope = snapshot(in: model) else { return }
        let source = model.source, revision = scope.revision, original = scope.source
        source.stop()
        model.stopPreview()
        model.work(name) {
            do {
                let result = try await execute(scope)
                try model.validateOperation()
                guard source.revision == revision, source.selection == scope.selection,
                      source.timeline?.selectedTracks ?? [] == scope.tracks,
                      source.waveform?.selectedChannels ?? [] == scope.channels,
                      !model.stagedEdits.isReviewing else {
                    throw ToolFailure.problem("The selection or source changed while running the macro.")
                }
                if let waveform = source.waveform, case .waveform(let saved) = original {
                    guard waveform.documentAllowsEdits(), saved.cuePoints == waveform.clip.cuePoints,
                          saved.namedRanges == waveform.clip.namedRanges else {
                        throw ToolFailure.problem("The document or markers changed while running the macro.")
                    }
                }
                if let audio = result.audio {
                    guard model.stagedEdits.entries.isEmpty else {
                        throw ToolFailure.problem("Review pending edits before running an audio macro.")
                    }
                    let mark = result.mark ?? scope.selection
                    switch audio {
                    case .waveform(let clip):
                        guard let editor = source.waveform else { throw AudioEditError.invalidRange }
                        editor.change(to: clip, playhead: mark.lowerBound, selected: mark, name: name)
                    case .project(var project):
                        guard let editor = source.timeline, editor.passageChannel == .both,
                              editor.project.review == nil else { throw AudioEditError.invalidRange }
                        project.reviewVersions = editor.project.reviewVersions
                        project.reviewVersions.append(.init("Before " + name, project: editor.project))
                        project.assets.merge(editor.project.assets) { active, _ in active }
                        guard editor.commit(project, action: name) else { throw AudioEditError.invalidRange }
                        editor.selection = mark
                    }
                } else if !result.staged.isEmpty {
                    model.stagedEdits.entries += result.staged
                    model.stagedEdits.selectedID = result.staged.first?.id
                    model.saveReview()
                } else if let mark = result.mark {
                    source.setSelection(mark, track: nil)
                }
                // A rehearsal is read-only. Attach only the chain definitions
                // used by the macro after a successful run in a project.
                if source.timeline != nil, let steps = try? commands() {
                    for case .chain(let name) in steps {
                        if let chain = scope.chains[name] {
                            ProjectEffectLibrary.saveChain(chain, named: name, in: model.defaults)
                        }
                    }
                }
                model.status = result.staged.isEmpty ? name + " complete." : "Staged " + String(result.staged.count) + " edits."
                (source.waveform?.speech ?? source.timeline?.speech)?.speak(model.status)
            } catch {
                if !Task.isCancelled {
                    (source.waveform?.speech ?? source.timeline?.speech)?.speak(error.localizedDescription)
                    source.timeline?.errorMessage = error.localizedDescription
                }
                throw error
            }
        }
    }
}
