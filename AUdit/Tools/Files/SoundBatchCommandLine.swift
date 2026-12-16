import Darwin
import Foundation

enum SoundBatchCommandLine {
    private static let usage = """
    Usage: AUdit --batch --recipe PRESET.json --output DIRECTORY [--recursive] [--clipboard AUDIO] [--] FILE_OR_DIRECTORY ...
    In Tools → Batch Processing…, choose Save Recipe… to create a recipe. Existing output names receive numbered suffixes.
    """

    @MainActor static func runIfRequested() -> Int32? {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.first == "--batch" else { return nil }
        Task { exit(await run(Array(arguments.dropFirst()), report: { FileHandle.standardOutput.write(Data(($0 + "\n").utf8)) })) }
        dispatchMain()
    }

    @concurrent static func run(_ arguments: [String], report: @Sendable (String) -> Void) async -> Int32 {
        if arguments == ["--help"] { report(usage); return 0 }
        var options = arguments.makeIterator(), recipe: URL?, output: URL?, clipboard: URL?
        var recursive = false, names: [URL] = [], positional = false
        do {
            while let arg = options.next() {
                // After the argument separator, treat each token as a path even when the filename
                // begins with a dash.
                if positional { names.append(URL(filePath: arg)); continue }
                switch arg {
                case "--": positional = true
                case "--recursive": recursive = true
                case "--recipe", "--output", "--clipboard":
                    guard let value = options.next(), !value.isEmpty else { throw ToolFailure.problem("Missing path after " + arg) }
                    let url = URL(filePath: value)
                    switch arg { case "--recipe": recipe = url; case "--output": output = url; default: clipboard = url }
                default:
                    guard !arg.hasPrefix("-") else { throw ToolFailure.problem("Unknown option " + arg) }
                    names.append(URL(filePath: arg))
                }
            }
            guard let recipe, let output, !names.isEmpty else { report(usage); return 2 }
            guard try output.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw ToolFailure.problem("Choose an existing output directory.") }
            let (codec, steps, settings) = try await BatchRecipe.read(recipe)
            let profile = try clipboard.map(SoundFileTools.read)
            // Discover all inputs before writing anything. Otherwise a
            // recursive job could pick up its own outputs. Keep a missing
            // path local to that input, like an unreadable audio stream.
            var files = [URL](), seen = Set<URL>()
            var failed = false
            for url in names {
                try Task.checkCancellation()
                do {
                    let folder = try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
                    let inputs = folder ? try await BatchInputs.files(in: url, recursive: recursive) : [url]
                    for file in inputs where seen.insert(file.resolvingSymlinksInPath().standardizedFileURL).inserted {
                        files.append(file)
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    failed = true
                    report(url.path + " — " + error.localizedDescription)
                }
            }
            guard failed || !files.isEmpty else { throw ToolFailure.problem("No audio files were found.") }
            for file in files {
                try Task.checkCancellation()
                do { report(try await SoundFileTools.batch(input: file, folder: output, encoding: codec, steps: steps, clipboard: profile, settings: settings).path) }
                catch let skip as BatchSkip { report(file.path + " — " + skip.localizedDescription) }
                catch is CancellationError { throw CancellationError() }
                catch { failed = true; report(file.path + " — " + error.localizedDescription) }
            }
            return failed ? 1 : 0
        } catch { report(error.localizedDescription); return 2 }
    }
}
