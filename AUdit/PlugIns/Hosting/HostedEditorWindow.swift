import AppKit

/// A VST3 window lives in a separate process. Its editor instance, unlike
/// its insert, changes each time the user reopens the plug-in. Never replay
/// a window request from a previous instance or infer its owner from focus.
@MainActor final class HostedEditorWindow {
    struct Report: Codable, Sendable {
        let instance: UUID
        let x, y, width, height: Double
        let requestID: UUID?
        let command: String?

        var valid: Bool {
            [x, y, width, height].allSatisfy { $0.isFinite && abs($0) <= 1_000_000 }
                && width > 0 && height > 0
        }
    }

    struct Presentation: Codable, Equatable, Sendable {
        let instance: UUID
        let document: String
        let action: UUID?
        let x, y: Double?
        let front: Bool
        let close: Bool
    }

    private(set) weak var document: NSDocument?
    private(set) var frame: NSRect = .zero
    private(set) var instance: UUID?
    private var lastRequest: UUID?
    private var action: UUID?
    private var origin: NSPoint?
    private var front = false

    init?(_ document: NSDocument?) {
        guard let document else { return nil }
        self.document = document
    }

    func detach() {
        instance = nil
        lastRequest = nil
        action = nil
        origin = nil
        front = false
        frame = .zero
    }

    func close() { document = nil }

    func present(at origin: NSPoint? = nil, front: Bool) {
        action = UUID()
        self.origin = origin
        self.front = front
    }

    func receive(_ report: Report, registry: RelatedDocumentWindows = .shared) -> Presentation? {
        guard report.valid else { return nil }
        if instance != report.instance {
            detach()
            instance = report.instance
            registry.register(self)
        }
        frame = NSRect(x: report.x, y: report.y, width: report.width, height: report.height)
        if let token = report.requestID, token != lastRequest, let raw = report.command,
           let command = EditorCommand(rawValue: raw), command.managesRelatedWindows {
            lastRequest = token
            registry.perform(command, from: self)
        }
        let name = document.map { registry.label(for: $0) }
        return Presentation(instance: report.instance, document: name ?? "", action: action,
                            x: origin.map { Double($0.x) }, y: origin.map { Double($0.y) }, front: front, close: name == nil)
    }
}

/// The editor already exchanges shortcut inventories with the host. Keep
/// geometry on that same background task, away from both audio connections.
struct HostedEditorFiles {
    let status: URL
    let response: URL
    private var last: HostedEditorWindow.Presentation?

    init(state: URL) {
        status = state.appendingPathExtension("window")
        response = state.appendingPathExtension("document")
    }

    mutating func update(_ link: HostedEditorWindow) async {
        guard let size = try? status.resourceValues(forKeys: [.fileSizeKey]).fileSize, (1...4096).contains(size),
              let data = try? Data(contentsOf: status),
              let request = try? JSONDecoder().decode(HostedEditorWindow.Report.self, from: data),
              let reply = await link.receive(request) else {
            if last != nil {
                last = nil
                await link.detach()
            }
            return
        }
        guard reply != last else { return }
        do {
            try JSONEncoder().encode(reply).write(to: response, options: .atomic)
            last = reply
        } catch { last = nil }
    }

    func remove() {
        try? FileManager.default.removeItem(at: status)
        try? FileManager.default.removeItem(at: response)
    }
}
