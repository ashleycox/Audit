import Foundation

extension ExportPlan {
    /// Item and format identify an output independently of late numbering,
    /// a changed sample rate or a different destination directory.
    struct OutputID: Hashable, Sendable {
        let item: Int
        let encoding: AudioEncoding
    }

    struct PublishedFile: Hashable, Sendable {
        let device: dev_t
        let inode: ino_t
    }
}

extension ExportPlan.File {
    var outputID: ExportPlan.OutputID { .init(item: itemIndex, encoding: settings.encoding) }
}

struct ExportOutcome: Sendable {
    let output: ExportWriter.Output
    let target: DeliverySpecification?
    let report: DeliveryVerification.Report?

    var failed: Bool {
        guard !output.skipped, target != nil else { return false }
        return report?.findings.isEmpty != true || report?.reading == nil
    }

    var status: String {
        if output.skipped { return "Skipped" }
        if let report { return report.status }
        return target == nil ? "Written" : "Verification incomplete"
    }

    var identity: ExportPlan.PublishedFile? {
        guard let identity = output.verification?.format.identity else { return nil }
        return .init(device: identity.device, inode: identity.inode)
    }
}
