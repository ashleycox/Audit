import AVFAudio
import Speech
import SwiftUI
import UniformTypeIdentifiers

struct SpeechToolView: View {
    @State private var recognize: Bool
    @State private var text = ""
    @State private var voice = ""
    @State private var rate = Double(AVSpeechUtteranceDefaultSpeechRate)
    @State private var language = Locale.current.identifier
    @State private var languages: [Locale] = []
    @State private var voices: [AVSpeechSynthesisVoice] = []
    @State private var entireFile: Bool
    let clip: AudioClip?
    let selection: Range<Int>
    let job: ToolWork

    init(editor: EditorSession?, transcribe: Bool, job: ToolWork) {
        self.job = job
        clip = editor?.clip
        selection = editor?.selection ?? 0..<0
        _entireFile = State(initialValue: selection.isEmpty)
        _recognize = State(initialValue: transcribe)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Conversion", selection: $recognize) {
                Text("Text to Speech").tag(false)
                Text("Audio to Text").tag(true).disabled((clip?.frameCount ?? 0) == 0)
            }.pickerStyle(.segmented).disabled(job.running)
            if recognize {
                Picker("Audio", selection: $entireFile) {
                    Text("Selection").tag(false).disabled(selection.isEmpty)
                    Text("Entire File").tag(true)
                }.disabled(job.running)
                Picker("Language", selection: $language) {
                    ForEach(languages, id: \.identifier) { locale in
                        Text(Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier).tag(locale.identifier)
                    }
                }.disabled(job.running)
            } else {
                Picker("Voice", selection: $voice) {
                    Text("System Default").tag("")
                    ForEach(voices, id: \.identifier) { item in Text(item.name + " · " + item.language).tag(item.identifier) }
                }.disabled(job.running)
                Slider(value: $rate, in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate)) { Text("Speaking rate") }
                    .disabled(job.running)
            }
            Text(recognize ? "Transcript" : "Text to speak").font(.headline)
            TextEditor(text: $text).accessibilityLabel(recognize ? "Transcript" : "Text to speak")
                .accessibilityIdentifier("speech.text").border(.quaternary).disabled(job.running)
            ToolResults(job: job)
            HStack {
                if recognize {
                    Button("Copy Transcript") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
                        .disabled(text.isEmpty || job.running)
                    Button("Save Text…") { saveText() }.disabled(text.isEmpty || job.running)
                }
                Spacer()
                Button(recognize ? "Transcribe" : "Create Sound") { convert() }
                    .keyboardShortcut(.defaultAction).disabled(job.running || (recognize ? languages.isEmpty : text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }
        }.padding(16).frame(minWidth: 360, minHeight: 300)
            .task {
                voices = AVSpeechSynthesisVoice.speechVoices().sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                let modern = SpeechTranscriber.isAvailable ? await SpeechTranscriber.supportedLocales : []
                let fallback = SFSpeechRecognizer.supportedLocales().filter { SFSpeechRecognizer(locale: $0)?.supportsOnDeviceRecognition == true }
                languages = Array(Set(modern + fallback)).sorted { (Locale.current.localizedString(forIdentifier: $0.identifier) ?? $0.identifier)
                    < (Locale.current.localizedString(forIdentifier: $1.identifier) ?? $1.identifier) }
                language = modern.first { $0.identifier == language }?.identifier ?? languages.first {
                    $0.language.languageCode == Locale.current.language.languageCode
                }?.identifier ?? languages.first?.identifier ?? ""
                // An empty locale list makes transcription unavailable. Give the user that status
                // before they start a job.
                if languages.isEmpty && recognize { job.outputs = [.init(text: "No supported on-device transcription language is available on this Mac.")] }
            }
    }

    private func convert() {
        if recognize {
            guard let clip else { return }
            let part = entireFile ? clip : clip.sliced(selection), locale = Locale(identifier: language)
            job.run(count: 1) { job in
                job.activity = "Preparing language and transcribing"
                let result = try await SpeechAudio.transcribe(part, locale: locale)
                try Task.checkCancellation()
                text = result
                job.outputs.append(.init(text: result.isEmpty ? "No speech was recognized." : "Transcription complete."))
            }
        } else {
            let words = text, voiceID = voice, speed = Float(rate)
            job.run(count: 1) { work in
                work.activity = "Creating speech"
                let result = try await SpeechAudio.synthesize(words, voiceID: voiceID, rate: speed)
                try Task.checkCancellation()
                try ToolDocuments.open(result, name: "Speech")
            }
        }
    }

    private func saveText() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Transcript.txt"
        let content = text
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            job.run(count: 1) { work in
                try await Self.writeTranscript(content, to: url)
                work.outputs = [.init(text: url.lastPathComponent, file: url)]
            }
        }
    }
    @concurrent private static func writeTranscript(_ text: String, to url: URL) async throws {
        try Task.checkCancellation()
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
