import Foundation

struct QueuedAudio: Identifiable, Sendable {
    var id = UUID()
    let url: URL
    var folder: URL?
}

/// The queue is a snapshot of a recipe and its sources. A rehearsal follows
/// the full render and encoding path in a disposable directory. Only delivery
/// publishes an output and never replaces a file at the reviewed URL.
struct BatchReview: Sendable {
    struct Item: Identifiable, Sendable {
        enum State: String, Sendable {
            case waiting = "Waiting", ready = "Ready", rehearsed = "Rehearsed", skipped = "Skipped"
            case failed = "Failed", cancelled = "Cancelled", written = "Written"
        }
        let input: QueuedAudio
        var id: UUID { input.id }
        var state: State = .waiting
        var destination: URL?
        var revision: AudioFiles.WrittenFileIdentity?
        var conversion = ""
        var renamed = false
        var history: [String] = []
        var pending: Bool { state != .written && state != .skipped }
        var ready: Bool { state == .ready || state == .rehearsed }

        mutating func finish(_ next: State, _ message: String) {
            state = next
            history.append(next.rawValue + " · " + message)
        }
    }

    let directory: URL
    let steps: [BatchStep]
    let settings: EncoderSettings
    let clipboard: AudioClip?
    var items: [Item]

    init(inputs: [QueuedAudio], directory: URL, steps: [BatchStep], settings: EncoderSettings, clipboard: AudioClip?) {
        self.directory = directory
        self.steps = steps
        self.settings = settings
        self.clipboard = clipboard
        items = inputs.map { Item(input: $0) }
    }

    var operations: [String] {
        steps.map { step in
            let values = step.effect.parameters.map { parameter in
                parameter.label + " " + (step.values[parameter.id] ?? parameter.initial).formatted()
            }
            return ([step.effect.title] + values).joined(separator: " · ")
        } + ["Encode " + settings.encoding.displayName + " · " + settings.sampleType.rawValue]
    }

    /// Check the input and all conditions that can skip the entire file.
    /// Conditions after a transform must see the transformed duration, so run
    /// just the necessary prefix. The last render is still cancellable.
    @concurrent func prepare(_ original: Item, reserved: Set<String>) async throws -> Item {
        var item = original
        guard item.pending else { return item }
        let input = item.input
        let access = input.folder?.startAccessingSecurityScopedResource() == true
        defer { if access { input.folder?.stopAccessingSecurityScopedResource() } }
        do {
            try Task.checkCancellation()
            try BatchRecipe.validateOrder(steps)
            try settings.validate()
            let before = try AudioFiles.WrittenFileIdentity(at: input.url)
            let clip = try SoundFileTools.read(input.url)
            let prefix = steps.lastIndex { step in
                if case .logic(let condition) = step.effect { return !condition.requiresNext }
                return false
            }
            if let prefix {
                _ = try await SoundFileTools.process(clip, steps: Array(steps[...prefix]), clipboard: clipboard)
            }
            guard try AudioFiles.WrittenFileIdentity(at: input.url) == before else { throw Self.changed }
            item.revision = before
            let rate = settings.sampleRate == 0 ? clip.sampleRate : Double(settings.sampleRate)
            let channels = settings.channels == 0 ? clip.channelCount : settings.channels
            item.conversion = "\(clip.sampleRate.formatted()) Hz, \(clip.channelCount) ch → \(rate.formatted()) Hz, \(channels) ch"
            let base = input.url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "/", with: "-")
            let manager = FileManager.default
            var number = 1
            while true {
                try Task.checkCancellation()
                let name = number == 1 ? base : "\(base) (\(number))"
                let url = directory.appending(path: name).appendingPathExtension(settings.encoding.fileExtension)
                if !reserved.contains(url.lastPathComponent.lowercased()), !manager.fileExists(atPath: url.path) {
                    item.destination = url
                    item.renamed = number > 1
                    item.finish(.ready, (number > 1 ? "Numbered to avoid a collision · " : "") + url.lastPathComponent)
                    return item
                }
                number += 1
            }
        } catch is CancellationError { throw CancellationError() }
        catch let skip as BatchSkip { item.finish(.skipped, skip.reason) }
        catch { item.finish(.failed, error.localizedDescription) }
        return item
    }

    private static var changed: ToolFailure { .problem("The source changed. Check the remaining files again.") }

    @concurrent func process(_ original: Item, rehearse: Bool) async -> Item {
        var item = original
        guard item.ready, let destination = item.destination else { return item }
        let access = item.input.folder?.startAccessingSecurityScopedResource() == true
        defer { if access { item.input.folder?.stopAccessingSecurityScopedResource() } }
        do {
            try Task.checkCancellation()
            guard try AudioFiles.WrittenFileIdentity(at: item.input.url) == item.revision else { throw Self.changed }
            let input = try SoundFileTools.read(item.input.url)
            let clip = try await SoundFileTools.process(input, steps: steps, clipboard: clipboard)
            guard try AudioFiles.WrittenFileIdentity(at: item.input.url) == item.revision else { throw Self.changed }
            try Task.checkCancellation()
            if rehearse {
                let location = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
                try FileManager.default.createDirectory(at: location, withIntermediateDirectories: false)
                defer { try? FileManager.default.removeItem(at: location) }
                let sample = location.appending(path: destination.lastPathComponent)
                try AudioFiles.write(clip, to: sample, encoding: settings.encoding, settings: settings)
                let actual = try SoundFileTools.read(sample)
                try Task.checkCancellation()
                item.finish(.rehearsed, "\(actual.frameCount.formatted()) frames · \(actual.sampleRate.formatted()) Hz · \(actual.channelCount) ch. Test file removed.")
            } else {
                let name = destination.deletingPathExtension().lastPathComponent
                let output = try SoundFileTools.writeNew(clip, name: name, folder: directory, encoding: settings.encoding,
                                                         settings: settings, requireExactName: true)
                item.finish(.written, output.lastPathComponent)
            }
        } catch is CancellationError { item.finish(.cancelled, "No output written.") }
        catch let skip as BatchSkip { item.finish(.skipped, skip.reason) }
        catch { item.finish(.failed, error.localizedDescription) }
        return item
    }
}
